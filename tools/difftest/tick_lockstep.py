#!/usr/bin/env python3
"""Deterministic /tick freeze + /tick step lockstep controller for LivingWorld difftest (W17-T03 / FLK-01).

Synchronizes Vanilla Java 26.3 oracle and LivingWorld tick progression by freezing
simulation ticks on both servers via `/tick freeze` and advancing identical integer
tick counts via `/tick step <N>` after each scenario step.

Design invariants:
  - Opt-in only (activated via `--tick-lockstep` in `difftest.py`).
  - Does NOT weaken any snapshot/trace comparator or expand `NORMALIZER_WHITELIST_KEYS`.
  - Uses Java 26.3 Protocol 777 wire packets `ticking_state` (0x82 / 130) and
    `ticking_step` (0x83 / 131) for deterministic wire-level ACK on bot-driven servers.
"""
from __future__ import annotations

import math
import re
import struct
import time
from dataclasses import dataclass, field
from typing import Any, Protocol

TICKS_PER_SECOND: int = 20
DEFAULT_LOCKSTEP_ACTION_TICKS: int = 2
DEFAULT_MAX_STEP_CHUNK: int = 200

# Java 26.3 (Protocol 777) Play clientbound packet IDs (verified against reports/packets.json)
CB_PLAY_TICKING_STATE: int = 0x82  # 130: float32 tick_rate + bool is_frozen
CB_PLAY_TICKING_STEP: int = 0x83   # 131: VarInt tick_steps

_RE_FROZEN = re.compile(r"\bThe game is(?: now)? frozen\b", re.IGNORECASE)
_RE_RUNNING = re.compile(r"\bThe game is running normally\b", re.IGNORECASE)
_RE_STEPPING = re.compile(r"\bStepping\s+(\d+)\s+tick(?:\(s\)|s)?\b", re.IGNORECASE)
_RE_STEPPED = re.compile(r"\bStepped\s+(\d+)\s+tick(?:\(s\)|s)?\b", re.IGNORECASE)
_RE_STOPPED = re.compile(r"\bStopped stepping\b", re.IGNORECASE)
_RE_RATE = re.compile(r"target tick rate:\s*([0-9]+(?:\.[0-9]+)?)", re.IGNORECASE)
_RE_ERROR = re.compile(
    r"(?:must be frozen|not stepping|invalid tick duration|usage:\s*/tick)",
    re.IGNORECASE,
)


@dataclass(frozen=True)
class TickCommandReply:
    """Parsed result of a `/tick` command response from Vanilla 26.3 or LivingWorld."""

    kind: str  # "frozen" | "unfrozen" | "stepping" | "stepped" | "query" | "error" | "unknown"
    frozen: bool | None = None
    ticks: int = 0
    tick_rate: float | None = None
    raw: str = ""


def parse_tick_command_output(text: str) -> TickCommandReply:
    """Parse `/tick` response text emitted by Vanilla Java 26.3 or LivingWorld."""
    raw = (text or "").strip()
    if not raw:
        return TickCommandReply(kind="unknown", raw=raw)

    if _RE_ERROR.search(raw):
        return TickCommandReply(kind="error", raw=raw)

    rate_match = _RE_RATE.search(raw)
    rate_val = float(rate_match.group(1)) if rate_match else None

    if rate_val is not None and _RE_FROZEN.search(raw):
        return TickCommandReply(kind="query", frozen=True, tick_rate=rate_val, raw=raw)
    if rate_val is not None and _RE_RUNNING.search(raw):
        return TickCommandReply(kind="query", frozen=False, tick_rate=rate_val, raw=raw)

    stepped_m = _RE_STEPPED.search(raw)
    if stepped_m:
        return TickCommandReply(kind="stepped", frozen=True, ticks=int(stepped_m.group(1)), raw=raw)

    if _RE_STOPPED.search(raw):
        return TickCommandReply(kind="stepped", frozen=True, ticks=0, raw=raw)

    stepping_m = _RE_STEPPING.search(raw)
    if stepping_m:
        return TickCommandReply(kind="stepping", frozen=True, ticks=int(stepping_m.group(1)), raw=raw)

    if _RE_FROZEN.search(raw):
        return TickCommandReply(kind="frozen", frozen=True, raw=raw)

    if _RE_RUNNING.search(raw):
        return TickCommandReply(kind="unfrozen", frozen=False, raw=raw)

    return TickCommandReply(kind="unknown", raw=raw)


def _decode_varint(data: bytes, offset: int = 0) -> tuple[int, int]:
    val = 0
    shift = 0
    pos = offset
    while pos < len(data):
        b = data[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            if val & (1 << 31):
                val -= 1 << 32
            return val, pos
        shift += 7
        if shift > 35:
            raise ValueError("VarInt too long")
    raise ValueError("Truncated VarInt")


def decode_ticking_state_packet(data: bytes) -> tuple[float, bool]:
    """Decode Java 26.3 ClientboundTickingStatePacket (0x82): (tick_rate, is_frozen)."""
    if len(data) < 5:
        raise ValueError(f"ticking_state payload too short: {len(data)} bytes")
    tick_rate, is_frozen = struct.unpack_from(">f?", data, 0)
    rate = float(tick_rate)
    if not math.isfinite(rate) or rate < 0.0:
        raise ValueError(f"ticking_state invalid tick_rate: {rate!r}")
    return rate, bool(is_frozen)


def decode_ticking_step_packet(data: bytes) -> int:
    """Decode Java 26.3 ClientboundTickingStepPacket (0x83): step_ticks."""
    if not data:
        raise ValueError("ticking_step payload is empty")
    ticks, _ = _decode_varint(data, 0)
    if ticks < 0:
        raise ValueError(f"ticking_step must be non-negative, got {ticks}")
    return int(ticks)


def seconds_to_ticks(seconds: float, *, minimum: int = 1, tps: int = TICKS_PER_SECOND) -> int:
    """Convert a wall-clock duration in seconds to a deterministic integer tick count."""
    if seconds <= 0.0:
        return max(0, int(minimum))
    if tps <= 0:
        raise ValueError(f"tps must be positive, got {tps}")
    return max(int(minimum), int(round(float(seconds) * float(tps))))


def compute_step_ticks(step: dict[str, Any], default_action_ticks: int = DEFAULT_LOCKSTEP_ACTION_TICKS) -> int:
    """Compute the deterministic tick step count for a difftest scenario step.

    Both Vanilla Java 26.3 oracle and LivingWorld use this exact function so
    their simulation clocks advance by identical tick counts on every step.
    """
    action_ticks = max(1, int(default_action_ticks))
    if "ticks" in step and step["ticks"] is not None:
        return max(0, int(step["ticks"]))

    act = str(step.get("action", "")).strip()
    if act == "wait":
        wait_sec = float(step.get("seconds", 0.25))
        return seconds_to_ticks(wait_sec, minimum=1)
    if act == "tick_step":
        return action_ticks
    return action_ticks


def chunk_step_ticks(ticks: int, max_chunk: int = DEFAULT_MAX_STEP_CHUNK) -> list[int]:
    """Split a large tick step count into bounded positive chunks."""
    total = int(ticks)
    if total <= 0:
        return []
    limit = max(1, int(max_chunk))
    chunks: list[int] = []
    remaining = total
    while remaining > 0:
        part = min(remaining, limit)
        chunks.append(part)
        remaining -= part
    return chunks


class _LockstepBot(Protocol):
    state: str
    tick_frozen: bool
    tick_step_events: list[int]

    def send_command(self, cmd: str) -> None: ...
    def pump(self, duration_sec: float = 0.5) -> None: ...
    def drain(self, max_packets: int = 256) -> int: ...


class _OracleControl(Protocol):
    frozen: bool

    def tick_freeze(self, timeout: float = 10.0) -> str: ...
    def tick_unfreeze(self, timeout: float = 10.0) -> str: ...
    def tick_step(self, ticks: int, timeout: float = 30.0) -> str: ...


@dataclass
class TickLockstepDriver:
    """Drives deterministic `/tick freeze` + `/tick step <N>` on a server target.

    When `oracle` is provided (Vanilla Java 26.3), freeze/step/unfreeze commands are
    issued over the oracle console channel (`JavaOracleServer`). When `oracle` is None
    (LivingWorld), commands are issued via the op bot's `ChatCommand` packet and
    acknowledged via `CB_PLAY_TICKING_STATE` (0x82) / `CB_PLAY_TICKING_STEP` (0x83).
    """

    bot: Any
    oracle: Any | None = None
    action_ticks: int = DEFAULT_LOCKSTEP_ACTION_TICKS
    max_chunk: int = DEFAULT_MAX_STEP_CHUNK
    ack_timeout: float = 2.0
    settle_sec: float = 0.12
    tick_period_sec: float = 0.055
    frozen: bool = False
    freeze_count: int = 0
    unfreeze_count: int = 0
    total_steps: int = 0
    total_ticks_stepped: int = 0
    ack_timeouts: int = 0
    step_history: list[int] = field(default_factory=list)

    def _wait_for_bot_frozen(self, expected: bool) -> bool:
        deadline = time.monotonic() + max(0.1, self.ack_timeout)
        while time.monotonic() < deadline and getattr(self.bot, "state", "play") == "play":
            if bool(getattr(self.bot, "tick_frozen", False)) is expected:
                return True
            self.bot.pump(0.05)
        return bool(getattr(self.bot, "tick_frozen", False)) is expected

    def _has_positive_step_ack(self, prev_event_count: int, expected_ticks: int | None = None) -> bool:
        events = getattr(self.bot, "tick_step_events", None)
        if events is None or len(events) <= prev_event_count:
            return False
        new_events = events[prev_event_count:]
        if expected_ticks is not None and expected_ticks > 0:
            if any(int(v) == expected_ticks for v in new_events):
                return True
        return any(int(v) > 0 for v in new_events)

    def _wait_for_bot_step_ack(self, prev_event_count: int, expected_ticks: int | None = None) -> bool:
        deadline = time.monotonic() + max(0.1, self.ack_timeout)
        while time.monotonic() < deadline and getattr(self.bot, "state", "play") == "play":
            if self._has_positive_step_ack(prev_event_count, expected_ticks):
                return True
            self.bot.pump(0.05)
        return self._has_positive_step_ack(prev_event_count, expected_ticks)

    def _wait_for_bot_step_complete(self) -> bool:
        if self.tick_period_sec <= 0.0:
            return True
        deadline = time.monotonic() + max(0.1, self.ack_timeout)
        while time.monotonic() < deadline and getattr(self.bot, "state", "play") == "play":
            if int(getattr(self.bot, "tick_step_remaining", 0)) <= 0:
                return True
            self.bot.pump(0.05)
        return int(getattr(self.bot, "tick_step_remaining", 0)) <= 0

    def freeze(self) -> None:
        if self.oracle is not None:
            already_frozen = self.frozen and bool(getattr(self.oracle, "frozen", False))
            if not getattr(self.oracle, "frozen", False):
                self.oracle.tick_freeze()
            if not already_frozen:
                self.frozen = True
                self.freeze_count += 1
            if getattr(self.bot, "state", "play") == "play":
                self.bot.pump(0.05)
            return

        if getattr(self.bot, "state", "play") != "play":
            return
        if not self.frozen:
            self.bot.send_command("tick freeze")
            acked = self._wait_for_bot_frozen(True)
            if getattr(self.bot, "state", "play") != "play":
                return
            if not acked:
                self.ack_timeouts += 1
            self.frozen = True
            self.freeze_count += 1

    def unfreeze(self) -> None:
        if self.oracle is not None:
            was_frozen = self.frozen or bool(getattr(self.oracle, "frozen", False))
            if was_frozen:
                try:
                    self.oracle.tick_unfreeze()
                except Exception:
                    pass
                self.frozen = False
                self.unfreeze_count += 1
            return

        if getattr(self.bot, "state", "play") != "play":
            self.frozen = False
            return
        if self.frozen:
            acked = True
            try:
                self.bot.send_command("tick unfreeze")
                acked = self._wait_for_bot_frozen(False)
            except Exception:
                pass
            if not acked and getattr(self.bot, "state", "play") == "play":
                self.ack_timeouts += 1
            self.frozen = False
            self.unfreeze_count += 1

    def step(self, ticks: int) -> int:
        """Advance the frozen server by exactly `ticks` simulation ticks."""
        target = int(ticks)
        if target <= 0 or getattr(self.bot, "state", "play") != "play":
            return 0
        if not self.frozen:
            self.freeze()
            if getattr(self.bot, "state", "play") != "play":
                return 0

        stepped = 0
        for part in chunk_step_ticks(target, max_chunk=self.max_chunk):
            if getattr(self.bot, "state", "play") != "play":
                break
            if self.oracle is not None:
                self.oracle.tick_step(part)
                self.bot.pump(self.settle_sec)
            else:
                drain_fn = getattr(self.bot, "drain", None)
                if callable(drain_fn):
                    drain_fn()
                events = getattr(self.bot, "tick_step_events", None)
                prev_len = len(events) if events is not None else 0
                self.bot.send_command(f"tick step {part}")
                acked = self._wait_for_bot_step_ack(prev_len, expected_ticks=part)
                if not acked and getattr(self.bot, "state", "play") == "play":
                    self.ack_timeouts += 1
                # Wait long enough for `part` ticks at 20 TPS plus network flush margin.
                pump_sec = max(self.settle_sec, part * self.tick_period_sec + self.settle_sec)
                self.bot.pump(pump_sec)
                if not self._wait_for_bot_step_complete() and getattr(self.bot, "state", "play") == "play":
                    self.ack_timeouts += 1
            if getattr(self.bot, "state", "play") != "play":
                break
            stepped += part
            self.total_steps += 1
            self.total_ticks_stepped += part
            self.step_history.append(part)
        return stepped

    def summary(self) -> dict[str, Any]:
        return {
            "enabled": True,
            "backend": "oracle" if self.oracle is not None else "bot_command",
            "action_ticks": self.action_ticks,
            "freeze_count": self.freeze_count,
            "unfreeze_count": self.unfreeze_count,
            "total_steps": self.total_steps,
            "total_ticks_stepped": self.total_ticks_stepped,
            "ack_timeouts": self.ack_timeouts,
        }
