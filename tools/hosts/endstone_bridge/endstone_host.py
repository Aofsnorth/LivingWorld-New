#!/usr/bin/env python3
"""LivingWorld M5 Endstone Python Sidecar Host (ABI v1, stdlib only)."""
from __future__ import annotations

import argparse
import json
import struct
import sys
import time
from typing import Any, BinaryIO, Callable

# Mirror of src/native/lw_ext_bridge.h & src/plugin/types.goose constants
LW_EXT_ABI_VERSION = 1
LW_EXT_MAX_FRAME_BYTES = 16384
LW_EXT_FRAME_HEADER_BYTES = 4
LW_EXT_CIRCUIT_FAIL_THRESHOLD = 3
LW_EXT_CIRCUIT_COOLDOWN_MS = 30000
LW_EXT_STATE_STOPPED, LW_EXT_STATE_STARTING, LW_EXT_STATE_READY, LW_EXT_STATE_CIRCUIT_OPEN = 0, 1, 2, 3
HOST_KIND_ENDSTONE = 7
VALID_MESSAGE_TYPES = frozenset({
    "hello", "discover", "lifecycle", "event_dispatch", "event_result",
    "command_dispatch", "command_result", "host_action", "heartbeat",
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
    start = offset + LW_EXT_FRAME_HEADER_BYTES
    end = start + n
    if end > len(view):
        raise FrameError("truncated frame body")
    return bytes(view[start:end]), end


def encode_envelope(msg_type: str, body: dict[str, Any], seq: int = 0) -> bytes:
    if msg_type not in VALID_MESSAGE_TYPES:
        raise EnvelopeError(f"unsupported message type: {msg_type!r}")
    if not isinstance(body, dict):
        raise EnvelopeError("envelope body must be a dict")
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


class CircuitBreaker:
    """Per-host circuit breaker matching `src/native/lw_ext_bridge.c`."""

    def __init__(self) -> None:
        self.state = LW_EXT_STATE_READY
        self.failure_count = 0
        self.cooldown_until_ms = 0

    def record_failure(self, now_ms: int) -> int:
        self.failure_count += 1
        if self.failure_count >= LW_EXT_CIRCUIT_FAIL_THRESHOLD:
            self.state = LW_EXT_STATE_CIRCUIT_OPEN
            self.cooldown_until_ms = now_ms + LW_EXT_CIRCUIT_COOLDOWN_MS
        return self.state

    def record_success(self) -> None:
        self.failure_count, self.cooldown_until_ms, self.state = 0, 0, LW_EXT_STATE_READY

    def allow_request(self, now_ms: int) -> bool:
        if self.state != LW_EXT_STATE_CIRCUIT_OPEN:
            return True
        if now_ms >= self.cooldown_until_ms:
            self.record_success()
            return True
        return False


class EndstonePlugin:
    """Base interface for Python plugins hosted by EndstoneHost."""

    name, version, api_version = "unnamed", "0.1.0", "0.5"

    def __init__(self) -> None:
        self.state = "registered"

    def on_load(self, host: "EndstoneHost") -> None:
        self.state = "loaded"

    def on_enable(self, host: "EndstoneHost") -> None:
        self.state = "enabled"

    def on_disable(self, host: "EndstoneHost") -> None:
        self.state = "disabled"


class EndstoneHost:
    """ABI v1 sidecar host for Endstone (Bedrock Python) plugins."""

    def __init__(self, host_id: int = 0, clock_ms: Callable[[], int] | None = None) -> None:
        self.host_id, self.host_kind = host_id, HOST_KIND_ENDSTONE
        self._clock_ms = clock_ms or (lambda: int(time.monotonic() * 1000))
        self.breaker = CircuitBreaker()
        self.plugins: dict[str, EndstonePlugin] = {}
        self.events: dict[str, list[tuple[str, Callable[[dict[str, Any]], dict[str, Any] | None]]]] = {}
        self.commands: dict[str, tuple[str, Callable[[str, list[str]], dict[str, Any]]]] = {}
        self.outbox_actions: list[dict[str, Any]] = []

    def register_plugin(self, plugin: EndstonePlugin) -> None:
        self.plugins[plugin.name] = plugin

    def subscribe_event(self, plugin_name: str, event_name: str, cb: Callable[[dict[str, Any]], dict[str, Any] | None]) -> None:
        self.events.setdefault(event_name, []).append((plugin_name, cb))

    def register_command(self, plugin_name: str, command: str, cb: Callable[[str, list[str]], dict[str, Any]]) -> None:
        self.commands[command.lstrip("/").lower()] = (plugin_name, cb)

    def emit_host_action(self, action: str, payload: dict[str, Any]) -> None:
        self.outbox_actions.append({"action": action, "payload": payload})

    def _run_guarded(self, fn: Callable[[], dict[str, Any]]) -> dict[str, Any]:
        now = self._clock_ms()
        if not self.breaker.allow_request(now):
            return {"ok": False, "error": "circuit_open", "state": self.breaker.state}
        try:
            res = fn()
            self.breaker.record_success()
            return res
        except Exception as exc:
            st = self.breaker.record_failure(now)
            return {"ok": False, "error": str(exc), "state": st, "failures": self.breaker.failure_count}

    def handle_envelope(self, env: dict[str, Any]) -> tuple[str, dict[str, Any]]:
        mtype, body = env["type"], env["body"]
        if mtype == "hello":
            return "hello", {
                "host_id": self.host_id, "host_kind": self.host_kind, "abi": LW_EXT_ABI_VERSION,
                "state": self.breaker.state, "runtime": "endstone-python", "max_frame_bytes": LW_EXT_MAX_FRAME_BYTES,
            }
        if mtype == "discover":
            return "discover", {
                "host_kind": self.host_kind,
                "plugins": [{"name": p.name, "version": p.version, "api_version": p.api_version, "state": p.state} for p in self.plugins.values()],
                "events": sorted(self.events.keys()), "commands": sorted(self.commands.keys()),
            }
        if mtype == "lifecycle":
            op, target = body.get("op", ""), body.get("plugin")
            targets = [self.plugins[target]] if target in self.plugins else (list(self.plugins.values()) if target is None else [])
            if not targets:
                return "lifecycle", {"ok": False, "error": f"unknown plugin: {target!r}"}
            def _apply() -> dict[str, Any]:
                for p in targets:
                    if op == "load": p.on_load(self)
                    elif op == "enable": p.on_enable(self)
                    elif op == "disable": p.on_disable(self)
                    elif op == "reload": p.on_disable(self); p.on_load(self); p.on_enable(self)
                    else: raise ValueError(f"unsupported lifecycle op: {op!r}")
                return {"ok": True, "op": op, "plugins": [p.name for p in targets]}
            return "lifecycle", self._run_guarded(_apply)
        if mtype == "event_dispatch":
            ev_name, ev_data = str(body.get("event", "")), dict(body.get("data", {}))
            def _dispatch() -> dict[str, Any]:
                cancelled, handled = False, []
                for pname, cb in self.events.get(ev_name, []):
                    out = cb(ev_data) or {}
                    handled.append(pname)
                    cancelled = cancelled or bool(out.get("cancelled"))
                return {"ok": True, "event": ev_name, "cancelled": cancelled, "handlers": handled}
            return "event_result", self._run_guarded(_dispatch)
        if mtype == "command_dispatch":
            cmd = str(body.get("command", "")).lstrip("/").lower()
            sender, args = str(body.get("sender", "console")), list(body.get("args", []))
            if cmd not in self.commands:
                return "command_result", {"ok": False, "command": cmd, "error": "unknown_command"}
            pname, cb = self.commands[cmd]
            return "command_result", self._run_guarded(lambda: {"ok": True, "plugin": pname, "command": cmd, **cb(sender, args)})
        if mtype == "host_action":
            drained = list(self.outbox_actions); self.outbox_actions.clear()
            return "host_action", {"ok": True, "actions": drained}
        if mtype == "heartbeat":
            return "heartbeat", {"ok": True, "host_kind": self.host_kind, "state": self.breaker.state, "failures": self.breaker.failure_count}
        raise EnvelopeError(f"unhandled message type: {mtype!r}")

    def process_frame(self, frame_bytes: bytes) -> bytes:
        env = decode_envelope(frame_bytes)
        resp_type, resp_body = self.handle_envelope(env)
        return encode_envelope(resp_type, resp_body, seq=int(env.get("seq", 0)))

    def serve_stdio(self, inp: BinaryIO, out: BinaryIO) -> None:
        while (frame := read_frame_stream(inp)) is not None:
            out.write(self.process_frame(frame))
            out.flush()


class _DemoEndstonePlugin(EndstonePlugin):
    name, version = "lw_bedrock_demo", "1.0.0"

    def on_enable(self, host: EndstoneHost) -> None:
        super().on_enable(host)
        host.subscribe_event(self.name, "PlayerJoinEvent", lambda d: {"cancelled": d.get("ban", False)})
        host.register_command(self.name, "lwping", lambda sender, args: {"reply": f"pong:{sender}:{','.join(args)}"})
        host.emit_host_action("broadcast", {"text": "lw_bedrock_demo enabled"})


def run_self_test() -> int:
    now, seq = [1000], 0
    host = EndstoneHost(host_id=1, clock_ms=lambda: now[0])
    host.register_plugin(_DemoEndstonePlugin())
    def rpc(t: str, b: dict[str, Any]) -> dict[str, Any]:
        nonlocal seq
        seq += 1
        return decode_envelope(host.process_frame(encode_envelope(t, b, seq=seq)))

    h = rpc("hello", {})
    assert h["abi"] == LW_EXT_ABI_VERSION and h["body"]["host_kind"] == HOST_KIND_ENDSTONE
    assert rpc("lifecycle", {"op": "load"})["body"]["ok"] and rpc("lifecycle", {"op": "enable"})["body"]["ok"]
    assert "PlayerJoinEvent" in rpc("discover", {})["body"]["events"]
    assert rpc("event_dispatch", {"event": "PlayerJoinEvent", "data": {"ban": True}})["body"]["cancelled"] is True
    assert rpc("command_dispatch", {"command": "/lwping", "sender": "Steve", "args": ["be"]})["body"]["reply"] == "pong:Steve:be"
    assert len(rpc("host_action", {})["body"]["actions"]) == 1
    assert rpc("heartbeat", {})["body"]["state"] == LW_EXT_STATE_READY
    host.register_command("faulty", "boom", lambda _s, _a: (_ for _ in ()).throw(RuntimeError("boom")))
    for _ in range(LW_EXT_CIRCUIT_FAIL_THRESHOLD):
        assert rpc("command_dispatch", {"command": "boom"})["body"]["ok"] is False
    assert rpc("command_dispatch", {"command": "lwping"})["body"]["error"] == "circuit_open"
    now[0] += LW_EXT_CIRCUIT_COOLDOWN_MS + 1
    assert rpc("command_dispatch", {"command": "lwping", "sender": "Alex", "args": []})["body"]["ok"] is True
    assert rpc("lifecycle", {"op": "disable"})["body"]["ok"]
    print("endstone_host self-test PASSED (ABI v1, lifecycle, events, commands, circuit breaker)")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="LivingWorld Endstone Python sidecar host (ABI v1)")
    parser.add_argument("--self-test", action="store_true", help="Run built-in ABI v1 & lifecycle self-test")
    parser.add_argument("--host-id", type=int, default=0, help="Host slot ID assigned by lw_ext_bridge")
    args = parser.parse_args(argv)
    if args.self_test:
        return run_self_test()
    EndstoneHost(host_id=args.host_id).serve_stdio(sys.stdin.buffer, sys.stdout.buffer)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
