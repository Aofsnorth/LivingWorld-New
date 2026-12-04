#!/usr/bin/env python3
"""Reference IPC sidecar protocol codec & self-test harness for LivingWorld ABI v1.

Matches `src/native/lw_ext_bridge.h` / `lw_ext_bridge.c`: 4-byte `<I` length prefix +
UTF-8 compact JSON envelope payload capped at `LW_EXT_MAX_FRAME_BYTES` (16384).
"""

from __future__ import annotations

import argparse
import json
import struct
import sys
from typing import Any

# Mirror of src/native/lw_ext_bridge.h constants
LW_EXT_ABI_VERSION = 1
LW_EXT_MAX_HOSTS = 16
LW_EXT_RING_CAP = 64
LW_EXT_MAX_FRAME_BYTES = 16384
LW_EXT_FRAME_HEADER_BYTES = 4
LW_EXT_CIRCUIT_FAIL_THRESHOLD = 3
LW_EXT_CIRCUIT_COOLDOWN_MS = 30000

LW_EXT_STATE_STOPPED = 0
LW_EXT_STATE_STARTING = 1
LW_EXT_STATE_READY = 2
LW_EXT_STATE_CIRCUIT_OPEN = 3

VALID_MESSAGE_TYPES = frozenset({
    "hello", "discover", "lifecycle",
    "event_dispatch", "event_result", "host_action", "heartbeat",
})
VALID_LIFECYCLE_ACTIONS = frozenset({"load", "enable", "disable", "reload"})


class FrameError(ValueError):
    """Raised when an IPC frame violates ABI v1 framing or size bounds."""


class EnvelopeError(ValueError):
    """Raised when a JSON envelope violates ABI v1 schema or version checks."""


def encode_frame(payload: bytes) -> bytes:
    """Wrap raw payload bytes in a 4-byte little-endian length-prefixed frame."""
    if not isinstance(payload, (bytes, bytearray)):
        raise FrameError("payload must be bytes")
    length = len(payload)
    if length == 0:
        raise FrameError("payload must be non-empty")
    if length > LW_EXT_MAX_FRAME_BYTES:
        raise FrameError(f"frame payload {length} exceeds LW_EXT_MAX_FRAME_BYTES ({LW_EXT_MAX_FRAME_BYTES})")
    return struct.pack("<I", length) + bytes(payload)


def decode_frame(buf: bytes | bytearray | memoryview, offset: int = 0) -> tuple[bytes, int]:
    """Decode one length-prefixed frame from `buf[offset:]` -> `(payload_bytes, next_offset)`."""
    view = memoryview(buf)
    avail = len(view) - offset
    if avail < LW_EXT_FRAME_HEADER_BYTES:
        raise FrameError(f"truncated frame header: need {LW_EXT_FRAME_HEADER_BYTES}, got {avail}")
    (length,) = struct.unpack_from("<I", view, offset)
    if length == 0:
        raise FrameError("invalid zero-length frame")
    if length > LW_EXT_MAX_FRAME_BYTES:
        raise FrameError(f"frame length {length} exceeds LW_EXT_MAX_FRAME_BYTES ({LW_EXT_MAX_FRAME_BYTES})")
    start = offset + LW_EXT_FRAME_HEADER_BYTES
    end = start + length
    if end > len(view):
        raise FrameError(f"truncated frame body: need {length}, got {len(view) - start}")
    return bytes(view[start:end]), end


def encode_envelope(msg_type: str, body: dict[str, Any], seq: int = 0) -> bytes:
    """Serialize a typed ABI v1 JSON envelope into a length-prefixed frame."""
    if msg_type not in VALID_MESSAGE_TYPES:
        raise EnvelopeError(f"unsupported message type: {msg_type!r}")
    if not isinstance(body, dict):
        raise EnvelopeError("envelope body must be a dict")
    if not isinstance(seq, int) or seq < 0:
        raise EnvelopeError("seq must be a non-negative int")
    envelope = {"abi": LW_EXT_ABI_VERSION, "type": msg_type, "seq": seq, "body": body}
    return encode_frame(json.dumps(envelope, separators=(",", ":"), ensure_ascii=True).encode("utf-8"))


def decode_envelope(frame: bytes, offset: int = 0) -> tuple[dict[str, Any], int]:
    """Decode and validate an ABI v1 JSON envelope frame."""
    payload, next_off = decode_frame(frame, offset)
    try:
        obj = json.loads(payload.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise EnvelopeError(f"invalid UTF-8 JSON envelope: {exc}") from exc
    if not isinstance(obj, dict):
        raise EnvelopeError("envelope root must be a JSON object")
    if obj.get("abi") != LW_EXT_ABI_VERSION:
        raise EnvelopeError(f"ABI version mismatch: expected {LW_EXT_ABI_VERSION}, got {obj.get('abi')!r}")
    if obj.get("type") not in VALID_MESSAGE_TYPES:
        raise EnvelopeError(f"unsupported message type: {obj.get('type')!r}")
    if not isinstance(obj.get("seq"), int) or obj["seq"] < 0:
        raise EnvelopeError("envelope seq must be a non-negative int")
    if not isinstance(obj.get("body"), dict):
        raise EnvelopeError("envelope body must be a JSON object")
    return obj, next_off


# Typed ABI v1 envelope constructors
def make_hello(provider: str, host_version: str, capabilities: list[str], seq: int = 1) -> bytes:
    return encode_envelope("hello", {"provider": provider, "host_version": host_version, "capabilities": capabilities}, seq=seq)


def make_discover(plugins: list[dict[str, Any]], seq: int = 2) -> bytes:
    return encode_envelope("discover", {"plugins": plugins}, seq=seq)


def make_lifecycle(plugin_id: str, action: str, ok: bool = True, seq: int = 3) -> bytes:
    if action not in VALID_LIFECYCLE_ACTIONS:
        raise EnvelopeError(f"invalid lifecycle action: {action!r}")
    return encode_envelope("lifecycle", {"plugin_id": plugin_id, "action": action, "ok": ok}, seq=seq)


def make_event_dispatch(event_id: int, event_type: str, cancellable: bool, data: dict[str, Any], seq: int = 4) -> bytes:
    return encode_envelope(
        "event_dispatch",
        {"event_id": event_id, "event_type": event_type, "cancellable": cancellable, "data": data},
        seq=seq,
    )


def make_event_result(event_id: int, cancelled: bool, mutations: dict[str, Any] | None = None, seq: int = 5) -> bytes:
    return encode_envelope("event_result", {"event_id": event_id, "cancelled": bool(cancelled), "mutations": mutations or {}}, seq=seq)


def make_host_action(plugin_id: str, action: str, params: dict[str, Any], seq: int = 6) -> bytes:
    return encode_envelope("host_action", {"plugin_id": plugin_id, "action": action, "params": params}, seq=seq)


def make_heartbeat(nonce: int, timestamp_ms: int, state: int = LW_EXT_STATE_READY, seq: int = 7) -> bytes:
    return encode_envelope("heartbeat", {"nonce": nonce, "timestamp_ms": timestamp_ms, "state": state}, seq=seq)


class MockBukkitSidecarHost:
    """Minimal in-memory mock Bukkit sidecar host for protocol self-testing."""

    def __init__(self) -> None:
        self.state = LW_EXT_STATE_STOPPED
        self.plugins: dict[str, str] = {"com.example.greeter": "discovered"}
        self.actions: list[dict[str, Any]] = []

    def handle_frame(self, frame: bytes) -> bytes:
        env, _ = decode_envelope(frame)
        msg_type, seq, body = env["type"], env["seq"], env["body"]
        if msg_type == "hello":
            self.state = LW_EXT_STATE_READY
            return make_hello("bukkit", "1.0.0-ref", ["event.mutate", "command.register"], seq=seq)
        if msg_type == "discover":
            items = [{"id": pid, "version": "1.0.0", "state": st} for pid, st in self.plugins.items()]
            return make_discover(items, seq=seq)
        if msg_type == "lifecycle":
            pid, action = body["plugin_id"], body["action"]
            if pid not in self.plugins or action not in VALID_LIFECYCLE_ACTIONS:
                return make_lifecycle(pid, action if action in VALID_LIFECYCLE_ACTIONS else "disable", ok=False, seq=seq)
            self.plugins[pid] = f"{action}d"
            return make_lifecycle(pid, action, ok=True, seq=seq)
        if msg_type == "event_dispatch":
            ev_id, ev_type = body["event_id"], body["event_type"]
            if ev_type == "player_chat" and body.get("cancellable") and "forbidden" in str(body.get("data", {}).get("message", "")):
                return make_event_result(ev_id, cancelled=True, mutations={"reason": "blocked_word"}, seq=seq)
            return make_event_result(ev_id, cancelled=False, mutations={}, seq=seq)
        if msg_type == "host_action":
            self.actions.append(body)
            return make_host_action(body["plugin_id"], body["action"], {"accepted": True}, seq=seq)
        if msg_type == "heartbeat":
            return make_heartbeat(body["nonce"], body["timestamp_ms"], state=self.state, seq=seq)
        raise EnvelopeError(f"unhandled message type: {msg_type!r}")


def run_self_test() -> None:
    """Verify framing roundtrip, oversize rejection, event cancellation, and mock Bukkit lifecycle."""
    # 1. Roundtrip all 7 envelope types + exact 16384-byte payload boundary
    stream = b"".join([
        make_hello("bukkit", "1.0.0", ["event.observe"], seq=1),
        make_discover([{"id": "demo", "version": "0.1.0"}], seq=2),
        make_lifecycle("demo", "enable", True, seq=3),
        make_event_dispatch(101, "block_break", True, {"x": 1, "y": 64, "z": -2}, seq=4),
        make_event_result(101, True, {"drop_items": False}, seq=5),
        make_host_action("demo", "send_message", {"player": "Alex", "text": "hi"}, seq=6),
        make_heartbeat(42, 1700000000000, LW_EXT_STATE_READY, seq=7),
    ])
    off, seen_types = 0, []
    while off < len(stream):
        env, off = decode_envelope(stream, off)
        seen_types.append(env["type"])
    assert seen_types == ["hello", "discover", "lifecycle", "event_dispatch", "event_result", "host_action", "heartbeat"]

    exact_max = b"x" * LW_EXT_MAX_FRAME_BYTES
    decoded_max, next_off = decode_frame(encode_frame(exact_max))
    assert decoded_max == exact_max and next_off == LW_EXT_FRAME_HEADER_BYTES + LW_EXT_MAX_FRAME_BYTES

    # 2. Oversized, truncated, zero-length, and ABI-mismatch rejection
    for bad_fn in (
        lambda: encode_frame(b"x" * (LW_EXT_MAX_FRAME_BYTES + 1)),
        lambda: decode_frame(struct.pack("<I", LW_EXT_MAX_FRAME_BYTES + 1) + b"a"),
        lambda: decode_frame(b"\x04\x00"),
        lambda: decode_frame(struct.pack("<I", 0)),
        lambda: decode_frame(struct.pack("<I", 10) + b"short"),
    ):
        try:
            bad_fn()
            raise AssertionError("expected FrameError")
        except FrameError:
            pass

    bad_abi = encode_frame(json.dumps({"abi": 99, "type": "heartbeat", "seq": 1, "body": {}}).encode())
    try:
        decode_envelope(bad_abi)
        raise AssertionError("expected EnvelopeError on ABI mismatch")
    except EnvelopeError:
        pass

    # 3 & 4. Mock Bukkit plugin lifecycle + event cancellation roundtrip
    host = MockBukkitSidecarHost()
    resp, _ = decode_envelope(host.handle_frame(make_hello("livingworld", "0.1.0", [], seq=10)))
    assert resp["type"] == "hello" and resp["body"]["provider"] == "bukkit" and host.state == LW_EXT_STATE_READY

    resp, _ = decode_envelope(host.handle_frame(make_discover([], seq=11)))
    assert resp["body"]["plugins"][0]["id"] == "com.example.greeter"

    for action in ("load", "enable"):
        resp, _ = decode_envelope(host.handle_frame(make_lifecycle("com.example.greeter", action, seq=12)))
        assert resp["body"]["ok"] is True

    cancel_res, _ = decode_envelope(
        host.handle_frame(make_event_dispatch(77, "player_chat", True, {"player": "Steve", "message": "forbidden word"}, seq=13))
    )
    assert cancel_res["type"] == "event_result" and cancel_res["body"]["event_id"] == 77
    assert cancel_res["body"]["cancelled"] is True and cancel_res["body"]["mutations"]["reason"] == "blocked_word"

    allow_res, _ = decode_envelope(
        host.handle_frame(make_event_dispatch(78, "player_chat", True, {"player": "Steve", "message": "hello"}, seq=14))
    )
    assert allow_res["body"]["cancelled"] is False

    act_res, _ = decode_envelope(
        host.handle_frame(make_host_action("com.example.greeter", "send_message", {"text": "welcome"}, seq=15))
    )
    assert act_res["body"]["params"]["accepted"] is True and len(host.actions) == 1

    hb_res, _ = decode_envelope(host.handle_frame(make_heartbeat(99, 1700000001000, seq=16)))
    assert hb_res["body"]["nonce"] == 99 and hb_res["body"]["state"] == LW_EXT_STATE_READY

    dis_res, _ = decode_envelope(host.handle_frame(make_lifecycle("com.example.greeter", "disable", seq=17)))
    assert dis_res["body"]["ok"] is True and host.plugins["com.example.greeter"] == "disabled"
    print("PASS: LivingWorld ABI v1 sidecar bridge_protocol self-test (all checks passed)")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="LivingWorld ABI v1 sidecar IPC protocol reference")
    parser.add_argument("--self-test", action="store_true", help="Run protocol & mock Bukkit lifecycle self-tests")
    args = parser.parse_args(argv)
    if args.self_test:
        run_self_test()
        return 0
    parser.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
