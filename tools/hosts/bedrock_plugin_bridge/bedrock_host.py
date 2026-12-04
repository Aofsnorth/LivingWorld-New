#!/usr/bin/env python3
"""LivingWorld M5 Bedrock Plugin Sidecar Host (ABI v1, stdlib only).

Reference host for Nukkit/PowerNukkitX, PocketMine-MP (API 5.x), Dragonfly,
and LeviLamina plugin lifecycles, event translation, and permission checks.
"""
from __future__ import annotations

import argparse
import io
import json
import struct
import sys
import time
from dataclasses import dataclass, field
from typing import Any, BinaryIO, Callable

LW_EXT_ABI_VERSION, LW_EXT_MAX_FRAME_BYTES, LW_EXT_FRAME_HEADER_BYTES = 1, 16384, 4
LW_EXT_CIRCUIT_FAIL_THRESHOLD, LW_EXT_CIRCUIT_COOLDOWN_MS = 3, 30000
LW_EXT_STATE_STOPPED, LW_EXT_STATE_STARTING, LW_EXT_STATE_READY, LW_EXT_STATE_CIRCUIT_OPEN = 0, 1, 2, 3

PROVIDER_IDS: dict[str, int] = {"nukkit": 4, "pocketmine": 5, "dragonfly": 6, "levilamina": 8}
VALID_MESSAGE_TYPES = frozenset({
    "hello", "discover", "lifecycle", "event_dispatch", "event_result",
    "command_dispatch", "command_result", "host_action", "heartbeat",
})
LIFECYCLE_HOOKS: dict[str, dict[str, str]] = {
    "nukkit": {"load": "onLoad", "enable": "onEnable", "disable": "onDisable", "unload": "onDisable"},
    "pocketmine": {"load": "onLoad", "enable": "onEnable", "disable": "onDisable", "unload": "onDisable"},
    "dragonfly": {"load": "NewHandler", "enable": "Attach", "disable": "Detach", "unload": "Close"},
    "levilamina": {"load": "load", "enable": "enable", "disable": "disable", "unload": "unload"},
}
_EVENT_KEYS = ("player_join", "player_quit", "player_chat", "block_break", "block_place", "entity_damage", "server_tick")
_PROVIDER_EVENTS: dict[str, tuple[str, ...]] = {
    "nukkit": (
        "cn.nukkit.event.player.PlayerJoinEvent", "cn.nukkit.event.player.PlayerQuitEvent",
        "cn.nukkit.event.player.PlayerChatEvent", "cn.nukkit.event.block.BlockBreakEvent",
        "cn.nukkit.event.block.BlockPlaceEvent", "cn.nukkit.event.entity.EntityDamageEvent",
        "cn.nukkit.event.server.ServerTickEvent",
    ),
    "pocketmine": (
        "pocketmine\\event\\player\\PlayerJoinEvent", "pocketmine\\event\\player\\PlayerQuitEvent",
        "pocketmine\\event\\player\\PlayerChatEvent", "pocketmine\\event\\block\\BlockBreakEvent",
        "pocketmine\\event\\block\\BlockPlaceEvent", "pocketmine\\event\\entity\\EntityDamageEvent",
        "pocketmine\\event\\server\\ServerTickEvent",
    ),
    "dragonfly": (
        "player.Handler.HandleJoin", "player.Handler.HandleQuit", "player.Handler.HandleChat",
        "player.Handler.HandleBlockBreak", "player.Handler.HandleBlockPlace",
        "player.Handler.HandleHurt", "world.Handler.HandleTick",
    ),
    "levilamina": (
        "ll::event::player::PlayerJoinEvent", "ll::event::player::PlayerLeaveEvent",
        "ll::event::player::PlayerChatEvent", "ll::event::player::PlayerDestroyBlockEvent",
        "ll::event::player::PlayerPlaceBlockEvent", "ll::event::entity::ActorHurtEvent",
        "ll::event::world::ServerTickEvent",
    ),
}
EVENT_MAP: dict[str, dict[str, str]] = {p: dict(zip(_EVENT_KEYS, vals)) for p, vals in _PROVIDER_EVENTS.items()}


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
        raise EnvelopeError(f"invalid message type or body: {msg_type!r}")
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


def translate_bedrock_event(provider: str, lw_event: str, payload: dict[str, Any]) -> dict[str, Any]:
    if provider not in EVENT_MAP:
        raise ValueError(f"unknown bedrock provider: {provider!r}")
    return {
        "provider": provider, "provider_id": PROVIDER_IDS[provider], "lw_event": lw_event,
        "native_event": EVENT_MAP[provider].get(lw_event, f"{provider}.custom.{lw_event}"),
        "cancelled": bool(payload.get("cancelled", False)), "data": dict(payload),
    }


def check_permission(actor_perms: set[str] | list[str], required_perm: str, is_op: bool = False) -> tuple[bool, str]:
    if not required_perm:
        return True, "no_permission_required"
    perms = set(actor_perms)
    if f"-{required_perm}" in perms:
        return False, f"explicit_deny:-{required_perm}"
    if is_op or "*" in perms or required_perm in perms:
        return True, "granted_op" if is_op else "granted"
    parts = required_perm.split(".")
    for idx in range(len(parts) - 1, 0, -1):
        prefix = ".".join(parts[:idx]) + ".*"
        if f"-{prefix}" in perms:
            return False, f"explicit_deny:-{prefix}"
        if prefix in perms:
            return True, f"granted_wildcard:{prefix}"
    return False, f"missing:{required_perm}"


@dataclass
class BedrockPluginRecord:
    plugin_id: str
    provider: str
    version: str = "1.0.0"
    api_version: str = "5.0.0"
    state: str = "discovered"
    faults: int = 0
    hooks_called: list[str] = field(default_factory=list)
    commands: dict[str, str] = field(default_factory=dict)
    event_handler: Callable[[dict[str, Any]], dict[str, Any]] | None = None


class BedrockPluginHost:
    def __init__(self, default_provider: str = "nukkit") -> None:
        if default_provider not in PROVIDER_IDS:
            raise ValueError(f"unsupported provider: {default_provider!r}")
        self.default_provider, self.state = default_provider, LW_EXT_STATE_READY
        self.plugins: dict[str, BedrockPluginRecord] = {}
        self.consecutive_faults = self.circuit_opened_ms = 0

    def register_plugin(self, rec: BedrockPluginRecord) -> None:
        if rec.provider not in PROVIDER_IDS:
            raise ValueError(f"unsupported provider: {rec.provider!r}")
        if rec.provider == "pocketmine" and not rec.api_version.startswith("5."):
            raise ValueError(f"PocketMine-MP requires API 5.x, got {rec.api_version!r}")
        self.plugins[rec.plugin_id] = rec

    def transition(self, plugin_id: str, action: str) -> dict[str, Any]:
        rec = self.plugins.get(plugin_id)
        if rec is None:
            return {"ok": False, "error": f"unknown plugin: {plugin_id}"}
        hook = LIFECYCLE_HOOKS[rec.provider].get(action)
        if hook is None:
            return {"ok": False, "error": f"unsupported action: {action}"}
        rec.state = {"load": "loaded", "enable": "enabled", "disable": "disabled", "unload": "unloaded"}[action]
        rec.hooks_called.append(hook)
        return {"ok": True, "plugin_id": plugin_id, "provider": rec.provider, "hook": hook, "state": rec.state}

    def record_fault(self, plugin_id: str) -> None:
        self.consecutive_faults += 1
        if plugin_id in self.plugins:
            self.plugins[plugin_id].faults += 1
            if self.plugins[plugin_id].faults >= LW_EXT_CIRCUIT_FAIL_THRESHOLD:
                self.plugins[plugin_id].state = "failed"
        if self.consecutive_faults >= LW_EXT_CIRCUIT_FAIL_THRESHOLD:
            self.state, self.circuit_opened_ms = LW_EXT_STATE_CIRCUIT_OPEN, int(time.time() * 1000)

    def handle_envelope(self, env: dict[str, Any]) -> tuple[str, dict[str, Any]]:
        msg_type, body = env["type"], env["body"]
        if msg_type == "hello":
            return "hello", {"host": "bedrock_plugin_bridge", "abi": LW_EXT_ABI_VERSION,
                "provider": self.default_provider, "provider_id": PROVIDER_IDS[self.default_provider],
                "supported_providers": sorted(PROVIDER_IDS.keys()), "state": self.state}
        if msg_type == "heartbeat":
            return "heartbeat", {"ok": self.state == LW_EXT_STATE_READY, "state": self.state, "plugins": len(self.plugins)}
        if msg_type == "discover":
            return "discover", {"plugins": [
                {"id": p.plugin_id, "provider": p.provider, "provider_id": PROVIDER_IDS[p.provider], "state": p.state}
                for p in self.plugins.values()
            ]}
        if msg_type == "lifecycle":
            return "lifecycle", self.transition(str(body.get("plugin_id", "")), str(body.get("action", "")))
        if msg_type == "event_dispatch":
            lw_event, payload = str(body.get("event", "")), dict(body.get("payload", {}))
            cancelled, dispatched = bool(payload.get("cancelled", False)), []
            for rec in self.plugins.values():
                if rec.state != "enabled":
                    continue
                ev = translate_bedrock_event(rec.provider, lw_event, payload)
                ev["cancelled"] = cancelled
                if rec.event_handler is not None:
                    try:
                        ev = rec.event_handler(ev)
                    except Exception:
                        self.record_fault(rec.plugin_id)
                        continue
                cancelled = bool(ev.get("cancelled", cancelled))
                dispatched.append({"plugin_id": rec.plugin_id, "native_event": ev["native_event"], "cancelled": cancelled})
            return "event_result", {"event": lw_event, "cancelled": cancelled, "dispatched": dispatched}
        if msg_type == "command_dispatch":
            cmd = str(body.get("command", "")).lstrip("/")
            perms, is_op = body.get("permissions", []), bool(body.get("is_op", False))
            for rec in self.plugins.values():
                if rec.state == "enabled" and cmd in rec.commands:
                    allowed, reason = check_permission(perms, rec.commands[cmd], is_op=is_op)
                    return "command_result", {"ok": allowed, "command": cmd, "plugin_id": rec.plugin_id, "reason": reason}
            return "command_result", {"ok": False, "command": cmd, "reason": "unknown_command"}
        return "host_action", {"ok": False, "error": f"unhandled type: {msg_type}"}


def serve_stdio(host: BedrockPluginHost) -> int:
    in_s, out_s = sys.stdin.buffer, sys.stdout.buffer
    while (raw := read_frame_stream(in_s)) is not None:
        env = decode_envelope(raw)
        resp_type, resp_body = host.handle_envelope(env)
        out_s.write(encode_envelope(resp_type, resp_body, seq=int(env.get("seq", 0))))
        out_s.flush()
    return 0


def run_self_test() -> int:
    frame = encode_envelope("hello", {"provider": "nukkit"}, seq=7)
    assert read_frame_stream(io.BytesIO(frame)) == frame and decode_envelope(frame)["seq"] == 7
    for bad in (b"", b"x" * (LW_EXT_MAX_FRAME_BYTES + 1)):
        try:
            encode_frame(bad)
            raise AssertionError("expected FrameError")
        except FrameError:
            pass
    host = BedrockPluginHost("nukkit")
    try:
        host.register_plugin(BedrockPluginRecord("old_pm", "pocketmine", api_version="4.0.0"))
        raise AssertionError("expected PocketMine API 4.x rejection")
    except ValueError:
        pass
    def cancel_chat(ev: dict[str, Any]) -> dict[str, Any]:
        if ev["lw_event"] == "player_chat" and "blocked" in str(ev["data"].get("message", "")):
            ev["cancelled"] = True
        return ev
    specs = [
        ("nk_core", "nukkit", "1.2.0", "1.0.0", {"fly": "nukkit.command.fly"}, None),
        ("pm_guard", "pocketmine", "2.0.0", "5.12.0", {"ban": "pmmp.admin.ban"}, cancel_chat),
        ("df_warp", "dragonfly", "0.9.0", "0.9.0", {"warp": "df.warp.use"}, None),
        ("ll_econ", "levilamina", "1.1.0", "1.0.0", {"pay": "ll.econ.pay"}, None),
    ]
    for pid, prov, ver, api_v, cmds, handler in specs:
        host.register_plugin(BedrockPluginRecord(pid, prov, ver, api_v, commands=cmds, event_handler=handler))
        assert host.transition(pid, "load")["state"] == "loaded" and host.transition(pid, "enable")["state"] == "enabled"
    r_type, r_body = host.handle_envelope({"abi": 1, "type": "event_dispatch", "seq": 2,
        "body": {"event": "player_chat", "payload": {"player": "Alex", "message": "blocked word"}}})
    assert r_type == "event_result" and r_body["cancelled"] is True and len(r_body["dispatched"]) == 4
    natives = {item["plugin_id"]: item["native_event"] for item in r_body["dispatched"]}
    assert natives["nk_core"].endswith("PlayerChatEvent") and natives["pm_guard"].endswith("PlayerChatEvent")
    assert natives["df_warp"] == "player.Handler.HandleChat" and natives["ll_econ"] == "ll::event::player::PlayerChatEvent"
    assert check_permission(["df.warp.*"], "df.warp.use")[0] and not check_permission(["df.warp.*", "-df.warp.use"], "df.warp.use")[0]
    _, cmd_deny = host.handle_envelope({"abi": 1, "type": "command_dispatch", "seq": 3,
        "body": {"command": "/ban", "permissions": ["pmmp.admin.*", "-pmmp.admin.ban"], "is_op": False}})
    _, cmd_ok = host.handle_envelope({"abi": 1, "type": "command_dispatch", "seq": 4,
        "body": {"command": "fly", "permissions": [], "is_op": True}})
    assert not cmd_deny["ok"] and "explicit_deny" in cmd_deny["reason"] and cmd_ok["ok"] and cmd_ok["reason"] == "granted_op"
    for pid, *_ in specs:
        assert host.transition(pid, "disable")["state"] == "disabled" and host.transition(pid, "unload")["state"] == "unloaded"
    for _ in range(LW_EXT_CIRCUIT_FAIL_THRESHOLD):
        host.record_fault("nk_core")
    assert host.state == LW_EXT_STATE_CIRCUIT_OPEN and host.plugins["nk_core"].state == "failed"
    print("bedrock_host.py --self-test: OK (4 providers, framing, events, permissions, circuit-breaker)")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="LivingWorld M5 Bedrock Plugin Sidecar Host (ABI v1)")
    parser.add_argument("--provider", default="nukkit", choices=sorted(PROVIDER_IDS.keys()))
    parser.add_argument("--self-test", action="store_true", help="Run built-in verification suite and exit")
    args = parser.parse_args()
    return run_self_test() if args.self_test else serve_stdio(BedrockPluginHost(args.provider))


if __name__ == "__main__":
    raise SystemExit(main())
