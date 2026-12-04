#!/usr/bin/env python3
"""LivingWorld M6 Fabric/Quilt & Forge/NeoForge Sidecar Host (ABI v1, stdlib only)."""
from __future__ import annotations

import argparse
import io
import json
import struct
import sys
import time
from dataclasses import dataclass, field
from typing import Any, BinaryIO

# Mirror of src/native/lw_ext_bridge.h & src/plugin/types.goose constants
LW_EXT_ABI_VERSION = 1
LW_EXT_MAX_FRAME_BYTES = 16384
LW_EXT_FRAME_HEADER_BYTES = 4
LW_EXT_CIRCUIT_FAIL_THRESHOLD = 3
LW_EXT_CIRCUIT_COOLDOWN_MS = 30000
LW_EXT_STATE_STOPPED, LW_EXT_STATE_STARTING, LW_EXT_STATE_READY, LW_EXT_STATE_CIRCUIT_OPEN = 0, 1, 2, 3

HOST_KIND_FABRIC, HOST_KIND_FORGE = 2, 3
LOADER_TO_HOST_KIND = {"fabric": HOST_KIND_FABRIC, "quilt": HOST_KIND_FABRIC, "forge": HOST_KIND_FORGE, "neoforge": HOST_KIND_FORGE}
LOADER_INIT_PHASE = {"fabric": "onInitializeServer", "quilt": "onInitializeServer", "forge": "FMLCommonSetupEvent", "neoforge": "FMLCommonSetupEvent"}

CAP_COMMANDS, CAP_EVENTS, CAP_WORLD_READ, CAP_WORLD_WRITE = 1, 2, 4, 8
CAP_ENTITIES, CAP_INVENTORY, CAP_CUSTOM_CONTENT, CAP_SCHEDULER = 16, 32, 128, 1024
DEFAULT_MOD_CAPS = CAP_COMMANDS | CAP_EVENTS | CAP_WORLD_READ | CAP_WORLD_WRITE | CAP_ENTITIES | CAP_CUSTOM_CONTENT | CAP_SCHEDULER
UNSAFE_MIXIN_PREFIXES = ("net.minecraft.server.", "org.spongepowered.asm.", "com.mojang.blaze3d.")
VALID_REGISTRY_KINDS = frozenset({"block", "item", "entity", "command"})
VALID_MESSAGE_TYPES = frozenset({
    "hello", "discover", "negotiate", "lifecycle", "registry_sync",
    "event_dispatch", "event_result", "command_dispatch", "command_result", "host_action", "heartbeat",
})


class FrameError(ValueError):
    """ABI v1 framing or payload size violation."""


class EnvelopeError(ValueError):
    """ABI v1 JSON envelope schema or version violation."""


def encode_frame(payload: bytes) -> bytes:
    if not isinstance(payload, (bytes, bytearray)):
        raise FrameError("payload must be bytes")
    n = len(payload)
    if n == 0 or n > LW_EXT_MAX_FRAME_BYTES:
        raise FrameError(f"invalid frame length {n} (max {LW_EXT_MAX_FRAME_BYTES})")
    return struct.pack("<I", n) + bytes(payload)


def decode_frame(buf: bytes | bytearray | memoryview, offset: int = 0) -> tuple[bytes, int]:
    view = memoryview(buf)
    if len(view) - offset < LW_EXT_FRAME_HEADER_BYTES:
        raise FrameError("truncated frame header")
    (n,) = struct.unpack_from("<I", view, offset)
    if n == 0 or n > LW_EXT_MAX_FRAME_BYTES:
        raise FrameError(f"invalid frame length {n} (max {LW_EXT_MAX_FRAME_BYTES})")
    start, end = offset + LW_EXT_FRAME_HEADER_BYTES, offset + LW_EXT_FRAME_HEADER_BYTES + n
    if end > len(view):
        raise FrameError("truncated frame body")
    return bytes(view[start:end]), end


def encode_envelope(msg_type: str, body: dict[str, Any], seq: int = 0) -> bytes:
    if msg_type not in VALID_MESSAGE_TYPES or not isinstance(body, dict):
        raise EnvelopeError(f"invalid message type/body: {msg_type!r}")
    raw = json.dumps({"abi": LW_EXT_ABI_VERSION, "type": msg_type, "seq": int(seq), "body": body},
                     separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return encode_frame(raw)


def decode_envelope(frame_bytes: bytes) -> dict[str, Any]:
    payload, next_off = decode_frame(frame_bytes, 0)
    if next_off != len(frame_bytes):
        raise FrameError("trailing bytes after frame")
    try:
        env = json.loads(payload.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise EnvelopeError(f"invalid JSON payload: {exc}") from exc
    if not isinstance(env, dict) or env.get("abi") != LW_EXT_ABI_VERSION:
        raise EnvelopeError(f"invalid envelope or ABI version: {env!r}")
    if env.get("type") not in VALID_MESSAGE_TYPES or not isinstance(env.get("body"), dict):
        raise EnvelopeError(f"invalid envelope type/body: {env.get('type')!r}")
    return env


def read_frame_stream(stream: BinaryIO) -> bytes | None:
    hdr = stream.read(LW_EXT_FRAME_HEADER_BYTES)
    if not hdr:
        return None
    if len(hdr) < LW_EXT_FRAME_HEADER_BYTES:
        raise FrameError("truncated stream header")
    (n,) = struct.unpack("<I", hdr)
    if n == 0 or n > LW_EXT_MAX_FRAME_BYTES:
        raise FrameError(f"invalid stream frame length {n}")
    body = stream.read(n)
    if len(body) < n:
        raise FrameError("truncated stream body")
    return hdr + body


@dataclass
class CircuitBreaker:
    threshold: int = LW_EXT_CIRCUIT_FAIL_THRESHOLD
    cooldown_ms: int = LW_EXT_CIRCUIT_COOLDOWN_MS
    failures: int = 0
    opened_at_ms: int = 0
    state: int = LW_EXT_STATE_STOPPED

    def record_failure(self, now_ms: int) -> int:
        self.failures += 1
        if self.failures >= self.threshold:
            self.state, self.opened_at_ms = LW_EXT_STATE_CIRCUIT_OPEN, now_ms
        return self.state

    def record_success(self) -> int:
        self.failures, self.opened_at_ms, self.state = 0, 0, LW_EXT_STATE_READY
        return self.state

    def is_healthy(self, now_ms: int) -> bool:
        if self.state != LW_EXT_STATE_CIRCUIT_OPEN:
            return self.state == LW_EXT_STATE_READY
        if now_ms - self.opened_at_ms >= self.cooldown_ms:
            self.state, self.failures = LW_EXT_STATE_READY, 0
            return True
        return False


@dataclass
class ModRecord:
    mod_id: str
    version: str
    loader: str
    entrypoint: str
    granted_caps: int
    initialized: bool = False


@dataclass
class ModLoaderHost:
    loader: str = "fabric"
    granted_caps: int = DEFAULT_MOD_CAPS
    breaker: CircuitBreaker = field(default_factory=CircuitBreaker)
    mods: dict[str, ModRecord] = field(default_factory=dict)
    registry: dict[str, set[str]] = field(default_factory=lambda: {k: set() for k in VALID_REGISTRY_KINDS})
    seq: int = 0

    def __post_init__(self) -> None:
        self.loader = self.loader.lower()
        if self.loader not in LOADER_TO_HOST_KIND:
            raise ValueError(f"unsupported mod loader: {self.loader!r}")
        self.host_kind = LOADER_TO_HOST_KIND[self.loader]
        self.init_phase = LOADER_INIT_PHASE[self.loader]
        self.breaker.state = LW_EXT_STATE_STARTING

    def _next_seq(self) -> int:
        self.seq += 1
        return self.seq

    def negotiate_mod(self, spec: dict[str, Any]) -> dict[str, Any]:
        mod_id = str(spec.get("mod_id", "")).strip()
        version = str(spec.get("version", "0.1.0")).strip() or "0.1.0"
        loader = str(spec.get("loader", self.loader)).lower()
        if not mod_id or loader not in LOADER_TO_HOST_KIND:
            return {"accepted": False, "mod_id": mod_id, "reason": "missing mod_id or unsupported loader"}
        if bool(spec.get("mixin_bytecode_patch", False)):
            return {"accepted": False, "mod_id": mod_id, "reason": "rejected: raw bytecode mixin patching unsupported"}
        for target in spec.get("mixins", []) if isinstance(spec.get("mixins", []), list) else []:
            t = str(target)
            if any(t.startswith(p) for p in UNSAFE_MIXIN_PREFIXES):
                return {"accepted": False, "mod_id": mod_id, "reason": f"rejected: internal mixin target {t!r}"}
        effective_caps = int(spec.get("requested_caps", CAP_EVENTS | CAP_COMMANDS)) & self.granted_caps
        if effective_caps == 0:
            return {"accepted": False, "mod_id": mod_id, "reason": "rejected: no intersecting capabilities"}
        entry = str(spec.get("entrypoint", LOADER_INIT_PHASE[loader]))
        self.mods[mod_id] = ModRecord(mod_id, version, loader, entry, effective_caps)
        return {"accepted": True, "mod_id": mod_id, "loader": loader, "granted_caps": effective_caps, "init_phase": LOADER_INIT_PHASE[loader]}

    def handle_lifecycle(self, body: dict[str, Any], now_ms: int) -> dict[str, Any]:
        phase, mod_id = str(body.get("phase", "")), str(body.get("mod_id", ""))
        if phase == "shutdown":
            self.breaker.state = LW_EXT_STATE_STOPPED
            return {"ok": True, "phase": phase, "state": self.breaker.state}
        if phase not in ("onInitializeServer", "FMLCommonSetupEvent"):
            self.breaker.record_failure(now_ms)
            return {"ok": False, "phase": phase, "error": f"unsupported lifecycle phase {phase!r}"}
        if mod_id:
            rec = self.mods.get(mod_id)
            if rec is None:
                self.breaker.record_failure(now_ms)
                return {"ok": False, "phase": phase, "error": f"unknown mod {mod_id!r}"}
            rec.initialized = True
        else:
            for rec in self.mods.values():
                if LOADER_INIT_PHASE[rec.loader] == phase:
                    rec.initialized = True
        self.breaker.record_success()
        return {"ok": True, "phase": phase, "state": self.breaker.state,
                "initialized_mods": [m.mod_id for m in self.mods.values() if m.initialized]}

    def handle_registry_sync(self, body: dict[str, Any]) -> dict[str, Any]:
        mod_id = str(body.get("mod_id", ""))
        rec = self.mods.get(mod_id)
        if rec is None or not (rec.granted_caps & CAP_CUSTOM_CONTENT):
            return {"ok": False, "mod_id": mod_id, "error": "CAP_CUSTOM_CONTENT not granted"}
        added, rejected = 0, []
        for entry in body.get("entries", []):
            if not isinstance(entry, dict):
                continue
            kind, key = str(entry.get("kind", "")), str(entry.get("id", ""))
            if kind in VALID_REGISTRY_KINDS and ":" in key and not key.startswith(":") and not key.endswith(":"):
                self.registry[kind].add(key)
                added += 1
            else:
                rejected.append(f"{kind}:{key}")
        return {"ok": not rejected, "mod_id": mod_id, "added": added, "rejected": rejected}

    def handle_envelope(self, env: dict[str, Any], now_ms: int | None = None) -> bytes:
        ts = int(time.monotonic() * 1000) if now_ms is None else now_ms
        mtype, body, seq = env["type"], env["body"], int(env.get("seq", self._next_seq()))
        if mtype == "hello":
            return encode_envelope("hello", {"host_kind": self.host_kind, "loader": self.loader,
                                             "init_phase": self.init_phase, "abi": LW_EXT_ABI_VERSION, "caps": self.granted_caps}, seq)
        if mtype == "discover":
            return encode_envelope("discover", {"mods": [
                {"mod_id": m.mod_id, "version": m.version, "loader": m.loader, "initialized": m.initialized}
                for m in self.mods.values()]}, seq)
        if mtype == "negotiate":
            return encode_envelope("negotiate", self.negotiate_mod(body), seq)
        if mtype == "lifecycle":
            return encode_envelope("lifecycle", self.handle_lifecycle(body, ts), seq)
        if mtype == "registry_sync":
            return encode_envelope("registry_sync", self.handle_registry_sync(body), seq)
        if mtype == "heartbeat":
            return encode_envelope("heartbeat", {"healthy": self.breaker.is_healthy(ts), "state": self.breaker.state}, seq)
        if mtype == "event_dispatch":
            return encode_envelope("event_result", {"cancelled": False, "event": body.get("event", "")}, seq)
        if mtype == "command_dispatch":
            return encode_envelope("command_result", {"handled": True, "command": body.get("command", "")}, seq)
        return encode_envelope("host_action", {"ok": True}, seq)


def serve_stdio(host: ModLoaderHost, stdin_bin: BinaryIO, stdout_bin: BinaryIO) -> int:
    while (frame := read_frame_stream(stdin_bin)) is not None:
        stdout_bin.write(host.handle_envelope(decode_envelope(frame)))
        stdout_bin.flush()
    return 0


def run_self_test() -> int:
    env = decode_envelope(encode_envelope("hello", {"ping": 1}, seq=7))
    assert env["abi"] == LW_EXT_ABI_VERSION and env["seq"] == 7 and env["body"]["ping"] == 1
    for bad in (b"", b"\x00" * (LW_EXT_MAX_FRAME_BYTES + 1)):
        try:
            encode_frame(bad)
            raise AssertionError("expected FrameError")
        except FrameError:
            pass
    fab = ModLoaderHost(loader="fabric")
    call = lambda h, t, b, s=1, ms=100: decode_envelope(h.handle_envelope(decode_envelope(encode_envelope(t, b, s)), now_ms=ms))["body"]
    assert call(fab, "hello", {})["host_kind"] == HOST_KIND_FABRIC
    assert call(fab, "negotiate", {"mod_id": "lw_fab", "loader": "fabric", "requested_caps": CAP_EVENTS | CAP_CUSTOM_CONTENT})["init_phase"] == "onInitializeServer"
    assert call(fab, "negotiate", {"mod_id": "bad", "loader": "quilt", "mixins": ["net.minecraft.server.MinecraftServer"]})["accepted"] is False
    assert "lw_fab" in call(fab, "lifecycle", {"phase": "onInitializeServer", "mod_id": "lw_fab"})["initialized_mods"]
    assert call(fab, "registry_sync", {"mod_id": "lw_fab", "entries": [{"kind": "block", "id": "lw_demo:ruby_ore"}]})["added"] == 1
    neo = ModLoaderHost(loader="neoforge")
    assert neo.host_kind == HOST_KIND_FORGE and neo.init_phase == "FMLCommonSetupEvent"
    in_b = io.BytesIO(encode_envelope("negotiate", {"mod_id": "lw_neo", "loader": "neoforge", "requested_caps": CAP_COMMANDS}, 1)
                      + encode_envelope("lifecycle", {"phase": "FMLCommonSetupEvent", "mod_id": "lw_neo"}, 2))
    out_b = io.BytesIO()
    assert serve_stdio(neo, in_b, out_b) == 0
    out_b.seek(0)
    assert decode_envelope(read_frame_stream(out_b) or b"")["body"]["accepted"] is True
    assert decode_envelope(read_frame_stream(out_b) or b"")["body"]["ok"] is True
    for t in (1000, 1010, 1020):
        call(neo, "lifecycle", {"phase": "bad_phase"}, 9, t)
    assert neo.breaker.state == LW_EXT_STATE_CIRCUIT_OPEN and not neo.breaker.is_healthy(2020)
    assert neo.breaker.is_healthy(1020 + LW_EXT_CIRCUIT_COOLDOWN_MS) is True and neo.breaker.state == LW_EXT_STATE_READY
    print("mod_host self-test: PASS (ABI v1, Fabric/Quilt, Forge/NeoForge, mixin gate, registry sync, circuit breaker)")
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="LivingWorld Mod Loader Sidecar Host (ABI v1)")
    ap.add_argument("--loader", choices=sorted(LOADER_TO_HOST_KIND), default="fabric")
    ap.add_argument("--self-test", action="store_true", help="Run built-in verification suite")
    ap.add_argument("--stdio", action="store_true", help="Serve ABI v1 frames over binary stdin/stdout")
    args = ap.parse_args(argv)
    if args.self_test:
        return run_self_test()
    if args.stdio:
        return serve_stdio(ModLoaderHost(loader=args.loader), sys.stdin.buffer, sys.stdout.buffer)
    ap.print_help()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
