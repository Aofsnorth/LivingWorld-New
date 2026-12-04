#!/usr/bin/env python3
"""Multi-provider coexistence & fault-injection test harness for LivingWorld ABI v1.

Simulates concurrent Bukkit, Nukkit, PocketMine-MP, Endstone, and Fabric sidecar
hosts over `<I` length-prefixed JSON ABI v1 frames, verifying priority ordering,
command collision disambiguation, 3-fault circuit breaking, and 30s cooldown recovery.
"""

from __future__ import annotations

import argparse
from collections import deque
from dataclasses import dataclass, field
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

PROVIDER_IDS: dict[str, int] = {"bukkit": 1, "fabric": 2, "nukkit": 4, "pocketmine": 5, "endstone": 7}
VALID_MESSAGE_TYPES = frozenset({
    "hello", "discover", "lifecycle", "event_dispatch", "event_result", "host_action", "heartbeat",
})


class FrameError(ValueError):
    pass


class EnvelopeError(ValueError):
    pass


def encode_frame(payload: bytes) -> bytes:
    length = len(payload)
    if length == 0 or length > LW_EXT_MAX_FRAME_BYTES:
        raise FrameError(f"invalid ABI v1 frame length: {length}")
    return struct.pack("<I", length) + payload


def decode_frame(buf: bytes) -> bytes:
    if len(buf) < LW_EXT_FRAME_HEADER_BYTES:
        raise FrameError("truncated ABI v1 frame header")
    (length,) = struct.unpack_from("<I", buf, 0)
    if length == 0 or length > LW_EXT_MAX_FRAME_BYTES:
        raise FrameError(f"out-of-bounds ABI v1 frame length: {length}")
    if len(buf) != LW_EXT_FRAME_HEADER_BYTES + length:
        raise FrameError(f"frame size mismatch: expected {length}, got {len(buf) - 4}")
    return buf[LW_EXT_FRAME_HEADER_BYTES:]


def encode_envelope(msg_type: str, seq: int, provider: str, body: dict[str, Any]) -> bytes:
    if msg_type not in VALID_MESSAGE_TYPES:
        raise EnvelopeError(f"unknown ABI v1 message type: {msg_type}")
    env = {"abi": LW_EXT_ABI_VERSION, "type": msg_type, "seq": seq, "provider": provider, "body": body}
    return encode_frame(json.dumps(env, separators=(",", ":"), sort_keys=True).encode("utf-8"))


def decode_envelope(frame: bytes) -> dict[str, Any]:
    raw = decode_frame(frame)
    try:
        env = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise EnvelopeError(f"invalid JSON payload: {exc}") from exc
    if not isinstance(env, dict) or env.get("abi") != LW_EXT_ABI_VERSION:
        raise EnvelopeError("missing or mismatched ABI v1 version")
    if env.get("type") not in VALID_MESSAGE_TYPES:
        raise EnvelopeError(f"invalid envelope type: {env.get('type')}")
    return env


@dataclass
class SimulatedSidecarHost:
    """In-memory sidecar host implementing lw_ext_bridge ring & circuit rules."""

    host_id: str
    provider: str
    priority: int
    state: int = LW_EXT_STATE_READY
    consecutive_faults: int = 0
    opened_at_ms: int = 0
    inject_fault_count: int = 0
    cancel_events: set[str] = field(default_factory=set)
    outbound_ring: deque[bytes] = field(default_factory=lambda: deque(maxlen=LW_EXT_RING_CAP))
    inbound_ring: deque[bytes] = field(default_factory=lambda: deque(maxlen=LW_EXT_RING_CAP))
    handled_events: list[str] = field(default_factory=list)
    handled_commands: list[str] = field(default_factory=list)

    @property
    def provider_kind(self) -> int:
        return PROVIDER_IDS[self.provider]

    def is_healthy(self, now_ms: int) -> bool:
        if self.state == LW_EXT_STATE_CIRCUIT_OPEN:
            if now_ms >= self.opened_at_ms and (now_ms - self.opened_at_ms) >= LW_EXT_CIRCUIT_COOLDOWN_MS:
                self.state = LW_EXT_STATE_READY
                self.consecutive_faults = 0
                return True
            return False
        return self.state == LW_EXT_STATE_READY

    def record_failure(self, now_ms: int) -> int:
        self.consecutive_faults += 1
        if self.consecutive_faults >= LW_EXT_CIRCUIT_FAIL_THRESHOLD:
            self.state = LW_EXT_STATE_CIRCUIT_OPEN
            self.opened_at_ms = now_ms
        return self.state

    def record_success(self) -> None:
        self.consecutive_faults = 0
        self.state = LW_EXT_STATE_READY

    def handle_frame(self, frame: bytes, now_ms: int) -> bytes | None:
        if not self.is_healthy(now_ms):
            return None
        self.outbound_ring.append(frame)
        env = decode_envelope(self.outbound_ring.popleft())
        if self.inject_fault_count > 0:
            self.inject_fault_count -= 1
            self.record_failure(now_ms)
            return None

        msg_type, seq, body = env["type"], int(env["seq"]), env.get("body", {})
        if msg_type == "event_dispatch":
            ev = str(body["event"])
            self.handled_events.append(ev)
            reply = encode_envelope(
                "event_result", seq, self.provider,
                {"host": self.host_id, "event": ev, "cancelled": ev in self.cancel_events},
            )
        elif msg_type == "host_action" and body.get("action") == "command":
            cmd = str(body["command"])
            self.handled_commands.append(cmd)
            reply = encode_envelope(
                "host_action", seq, self.provider, {"host": self.host_id, "command": cmd, "ok": True},
            )
        else:
            reply = encode_envelope("heartbeat", seq, self.provider, {"host": self.host_id, "ok": True})

        self.record_success()
        self.inbound_ring.append(reply)
        return self.inbound_ring.popleft()


class MultiRuntimeCoordinator:
    """Routes ABI v1 events and commands across concurrent multi-provider hosts."""

    def __init__(self) -> None:
        self.hosts: dict[str, SimulatedSidecarHost] = {}
        self.commands_by_bare: dict[str, list[str]] = {}
        self.commands_by_ns: dict[str, str] = {}
        self._seq = 0

    def add_host(self, host: SimulatedSidecarHost) -> None:
        if len(self.hosts) >= LW_EXT_MAX_HOSTS:
            raise RuntimeError("LW_EXT_MAX_HOSTS exceeded")
        self.hosts[host.host_id] = host

    def ordered_hosts(self) -> list[SimulatedSidecarHost]:
        return sorted(self.hosts.values(), key=lambda h: (h.priority, h.provider_kind, h.host_id))

    def register_command(self, host_id: str, command: str) -> str:
        host = self.hosts[host_id]
        bare = command.lower().lstrip("/")
        namespaced = f"{host.provider}:{bare}"
        self.commands_by_ns[namespaced] = host_id
        owners = self.commands_by_bare.setdefault(bare, [])
        if host_id not in owners:
            owners.append(host_id)
            owners.sort(key=lambda hid: (self.hosts[hid].priority, self.hosts[hid].provider_kind, hid))
        return namespaced

    def resolve_command(self, raw_command: str) -> tuple[str, str, bool]:
        token = raw_command.lower().lstrip("/")
        if ":" in token:
            if token not in self.commands_by_ns:
                raise KeyError(f"unknown namespaced command: {token}")
            return self.commands_by_ns[token], token, False
        owners = self.commands_by_bare.get(token)
        if not owners:
            raise KeyError(f"unknown command: {token}")
        winner = owners[0]
        return winner, f"{self.hosts[winner].provider}:{token}", len(owners) > 1

    def dispatch_command(self, raw_command: str, now_ms: int) -> dict[str, Any]:
        host_id, canonical, had_collision = self.resolve_command(raw_command)
        host = self.hosts[host_id]
        self._seq += 1
        frame = encode_envelope("host_action", self._seq, host.provider, {"action": "command", "command": canonical})
        reply = host.handle_frame(frame, now_ms)
        if reply is None:
            raise RuntimeError(f"host {host_id} unavailable for command {canonical}")
        env = decode_envelope(reply)
        env["body"]["had_collision"] = had_collision
        return env

    def dispatch_event(self, event_name: str, now_ms: int, stop_on_cancel: bool = True) -> list[dict[str, Any]]:
        results: list[dict[str, Any]] = []
        for host in self.ordered_hosts():
            if not host.is_healthy(now_ms):
                continue
            self._seq += 1
            reply = host.handle_frame(
                encode_envelope("event_dispatch", self._seq, host.provider, {"event": event_name}), now_ms,
            )
            if reply is None:
                continue
            env = decode_envelope(reply)
            results.append(env)
            if stop_on_cancel and env["body"].get("cancelled"):
                break
        return results


def run_self_test() -> None:
    sample = encode_envelope("hello", 1, "bukkit", {"version": "1.0"})
    assert decode_envelope(sample)["type"] == "hello"
    for bad in (b"", b"x" * (LW_EXT_MAX_FRAME_BYTES + 1)):
        try:
            encode_frame(bad)
            raise AssertionError("expected FrameError")
        except FrameError:
            pass

    coord = MultiRuntimeCoordinator()
    specs = [("fabric-host", "fabric", 10), ("bukkit-host", "bukkit", 20), ("nukkit-host", "nukkit", 30), ("pmmp-host", "pocketmine", 40), ("endstone-host", "endstone", 50)]
    for hid, prov, prio in specs:
        coord.add_host(SimulatedSidecarHost(host_id=hid, provider=prov, priority=prio))
        coord.register_command(hid, "home")

    # Priority event ordering + cancellation propagation
    res = coord.dispatch_event("player_join", now_ms=1000)
    assert [r["body"]["host"] for r in res] == ["fabric-host", "bukkit-host", "nukkit-host", "pmmp-host", "endstone-host"]
    coord.hosts["nukkit-host"].cancel_events.add("block_break")
    cancel_res = coord.dispatch_event("block_break", now_ms=1010)
    assert [r["body"]["host"] for r in cancel_res] == ["fabric-host", "bukkit-host", "nukkit-host"]
    assert cancel_res[-1]["body"]["cancelled"] is True

    # Command collision disambiguation (bare -> priority winner; provider:cmd -> exact host)
    bare = coord.dispatch_command("home", now_ms=1020)
    assert bare["body"]["host"] == "fabric-host" and bare["body"]["command"] == "fabric:home"
    assert bare["body"]["had_collision"] is True
    for hid, prov, _ in specs:
        ns = coord.dispatch_command(f"{prov}:home", now_ms=1030)
        assert ns["body"]["host"] == hid and ns["body"]["command"] == f"{prov}:home"
        assert ns["body"]["had_collision"] is False

    # Fault injection: circuit breaker trips at 3 consecutive faults
    bukkit = coord.hosts["bukkit-host"]
    bukkit.inject_fault_count = 3
    coord.dispatch_event("chat", now_ms=2000)
    assert bukkit.consecutive_faults == 1 and bukkit.state == LW_EXT_STATE_READY
    coord.dispatch_event("chat", now_ms=2100)
    assert bukkit.consecutive_faults == 2 and bukkit.state == LW_EXT_STATE_READY
    coord.dispatch_event("chat", now_ms=2200)
    assert bukkit.consecutive_faults == 3 and bukkit.state == LW_EXT_STATE_CIRCUIT_OPEN

    # Open circuit skips bukkit-host while remaining 4 providers stay healthy
    mid = coord.dispatch_event("player_move", now_ms=2200 + LW_EXT_CIRCUIT_COOLDOWN_MS - 1)
    assert [r["body"]["host"] for r in mid] == ["fabric-host", "nukkit-host", "pmmp-host", "endstone-host"]
    assert bukkit.state == LW_EXT_STATE_CIRCUIT_OPEN

    # Cooldown recovery at +30000ms restores bukkit-host and resets fault counter
    rec = coord.dispatch_event("player_move", now_ms=2200 + LW_EXT_CIRCUIT_COOLDOWN_MS)
    assert [r["body"]["host"] for r in rec] == ["fabric-host", "bukkit-host", "nukkit-host", "pmmp-host", "endstone-host"]
    assert bukkit.state == LW_EXT_STATE_READY and bukkit.consecutive_faults == 0
    print("[PASS] multi_runtime_bridge host_harness self-test (5 providers, ABI v1, priority, collisions, circuit-breaker)")


def main() -> int:
    parser = argparse.ArgumentParser(description="LivingWorld Multi-Runtime ABI v1 Coexistence Harness")
    parser.add_argument("--self-test", action="store_true", help="Run built-in multi-provider coexistence tests")
    args = parser.parse_args()
    if args.self_test:
        run_self_test()
        return 0
    parser.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
