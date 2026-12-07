#!/usr/bin/env python3
"""
LivingWorld-New Deterministic Seeded Differential Fuzzer (Java 26.3 / Protocol 777).

Generates seeded, deterministic randomized action sequences covering:
  - movement (walk/strafe)
  - sprint / sneak toggles
  - jump arcs
  - block break / place
  - item use
  - hotbar slot switching
  - container open / click / close
  - chat / slash commands
  - entity interactions (attack / interact)

Supports:
  - LivingWorld-only fuzzing (crash / disconnect / invariant checks)
  - Differential fuzzing against official Vanilla Java 26.3 (`--use-oracle`)
  - Automatic divergence minimization via prefix binary search + delta-debugging (`--shrink`)
  - Regression JSON export compatible with `tools/difftest/difftest.py`
  - Markdown summary report (`--report docs/FUZZ_REPORT.md`)
  - Offline dry-run validation (`--dry-run`) that verifies generator determinism and shrinker

Usage:
  python tools/difftest/fuzzer.py --scenarios 1000 --ticks 5000 --seed 42 --lw-bin ./livingworld.exe --shrink
  python tools/difftest/fuzzer.py --scenarios 3 --ticks 50 --seed 42 --lw-bin ./livingworld.exe
  python tools/difftest/fuzzer.py --scenarios 10 --ticks 100 --seed 42 --use-oracle --shrink
  python tools/difftest/fuzzer.py --scenarios 3 --ticks 50 --seed 42 --dry-run --shrink
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import math
import os
import random
import select
import shutil
import socket
import struct
import subprocess
import sys
import time
from collections import Counter
from typing import Callable

# Reuse existing difftest and oracle primitives without duplicating code
_SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
_ORACLE_DIR = os.path.join(os.path.dirname(_SCRIPT_DIR), "oracle")
for _p in (_SCRIPT_DIR, _ORACLE_DIR):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from difftest import (  # noqa: E402
    JAVA_ORACLE_SHA1,
    JAVA_PROTOCOL,
    JAVA_VERSION,
    Java263Bot,
    _configure_oracle_isolation,
    _prepare_lw_workdir,
    _wait_for_tcp_port,
    check_expectations,
    compute_scenario_bounds,
    diff_snapshots,
    encode_string,
    encode_varint,
)
from run_java_oracle import DEFAULT_JAR as DEFAULT_ORACLE_JAR, JavaOracleServer  # noqa: E402


# Protocol 777 Serverbound Play packet IDs (verified against src/protocol/java_packets/constants.goose)
SB_PLAY_ATTACK = 0x01
SB_PLAY_CHAT_CMD = 0x07
SB_PLAY_CHAT_MSG = 0x09
SB_PLAY_CONTAINER_CLICK = 0x12
SB_PLAY_CONTAINER_CLOSE = 0x13
SB_PLAY_INTERACT = 0x1A
SB_PLAY_MOVE_POS = 0x1E
SB_PLAY_MOVE_POS_ROT = 0x1F
SB_PLAY_PLAYER_ACTION = 0x29
SB_PLAY_PLAYER_COMMAND = 0x2A
SB_PLAY_PLAYER_INPUT = 0x2B
SB_PLAY_SET_HELD = 0x36
SB_PLAY_USE_ITEM_ON = 0x42
SB_PLAY_USE_ITEM = 0x43

# Canonical action categories required for fuzz coverage
ACTION_CATEGORIES = (
    "movement",
    "sprint_sneak",
    "jump",
    "block_break_place",
    "item_use",
    "hotbar_switch",
    "container",
    "chat_commands",
    "entity_interaction",
)

ACTION_TO_CATEGORY = {
    "move": "movement",
    "sprint": "sprint_sneak",
    "sneak": "sprint_sneak",
    "jump": "jump",
    "dig": "block_break_place",
    "place": "block_break_place",
    "use_item": "item_use",
    "slot": "hotbar_switch",
    "interact": "container",
    "container_open": "container",
    "container_click": "container",
    "container_close": "container",
    "chat": "chat_commands",
    "command": "chat_commands",
    "attack": "entity_interaction",
    "interact_entity": "entity_interaction",
}

DEFAULT_BASE_Y = 64

SAFE_COMMANDS = (
    "time set day",
    "time set noon",
    "weather clear",
    "give @s cobblestone 4",
    "give @s oak_planks 4",
    "give @s apple 2",
    "xp add @s 5",
    "setblock 3 {y} 3 minecraft:chest",
    "setblock 4 {y} 3 minecraft:furnace",
    "setblock 5 {y} 3 minecraft:stone",
    "setblock 5 {y} 4 minecraft:redstone_wire",
    "setblock 6 {y} 4 minecraft:piston[facing=east]",
    "setblock 5 {y} 5 minecraft:sand",
    "summon zombie 3 {y} 2",
    "summon cow 4 {y} 2",
)

_LOG_ERROR_TOKENS = (
    "panic",
    "fatal",
    "segmentation fault",
    "assertion failed",
    "sigsegv",
    "sigabrt",
    "traceback",
)


def _scan_log_for_errors(log_text: str) -> list[str]:
    """Return lines from server stdout/stderr that indicate a panic, crash, or assertion failure."""
    hits: list[str] = []
    for raw_line in log_text.splitlines():
        low = raw_line.lower()
        if any(tok in low for tok in _LOG_ERROR_TOKENS):
            hits.append(raw_line.strip()[:240])
    return hits


def _rebase_command_y(cmd: str, dy: int) -> str:
    """Shift integer Y coordinates in generated setblock/summon commands by dy."""
    if dy == 0:
        return cmd
    parts = cmd.split()
    if len(parts) >= 5 and parts[0] == "setblock":
        try:
            parts[2] = str(int(parts[2]) + dy)
            return " ".join(parts)
        except ValueError:
            return cmd
    if len(parts) >= 5 and parts[0] == "summon":
        try:
            parts[3] = str(int(parts[3]) + dy)
            return " ".join(parts)
        except ValueError:
            return cmd
    return cmd


def _rebase_step_y(step: dict, base_y: int, target_y: float) -> dict:
    """Rebase a scenario step's Y coordinates from base_y to post-spawn target_y."""
    dy_f = float(target_y) - float(base_y)
    dy_i = int(round(target_y)) - int(base_y)
    st = dict(step)
    if dy_i == 0 and abs(dy_f) < 1e-6:
        return st
    act = st.get("action")
    if act in ("move", "jump") and "y" in st:
        st["y"] = round(float(st["y"]) + dy_f, 3)
    elif act in ("dig", "place", "interact", "container_open") and "y" in st:
        st["y"] = int(st["y"]) + dy_i
    elif act == "command" and "cmd" in st:
        st["cmd"] = _rebase_command_y(str(st["cmd"]), dy_i)
    return st


def _rebase_steps_y(steps: list[dict], base_y: int, target_y: float) -> list[dict]:
    """Rebase all steps in a scenario to align with the post-spawn player Y."""
    return [_rebase_step_y(st, base_y, target_y) for st in steps]

CHAT_MESSAGES = (
    "fuzz hello",
    "testing parity",
    "ping 123",
    "lw difftest",
)


class FuzzJava263Bot(Java263Bot):
    """Extends Java263Bot with additional Protocol 777 play actions for fuzzing."""

    def __init__(self, host: str, port: int, username: str = "FuzzBot", timeout: float = 10.0):
        super().__init__(host, port, username=username, timeout=timeout)
        self.sprinting = False
        self.sneaking = False
        self.socket_closed_unexpectedly = False
        self.spawn_y: float | None = None
        self.active_window_id: int | None = None

    def close(self):
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        super().close()

    def _handle_play_packet(self, pid: int, data: bytes):
        # Capture CB Disconnect in Play state (0x1D / 0x20 depending on minor build; also check Login/Config)
        prev_windows = len(self.open_windows)
        super()._handle_play_packet(pid, data)
        if pid == 0x49 and self.spawn_y is None:  # PlayerPosition (73): capture post-spawn Y
            self.spawn_y = float(self.pos[1])
        if pid == 0x3C and len(self.open_windows) > prev_windows:  # OpenScreen (60)
            self.active_window_id = int(self.open_windows[-1]["window_id"])
        if pid == 0x20 and self.disconnected_reason is None:  # CB Play Disconnect (Protocol 777)
            self.disconnected_reason = data[:120].decode("utf-8", "ignore")

    def pump(self, duration_sec: float = 0.05):
        if duration_sec <= 0.0:
            self.sock.settimeout(0.5)
            for _ in range(64):
                try:
                    ready, _, _ = select.select([self.sock], [], [], 0.0)
                except OSError:
                    self.socket_closed_unexpectedly = True
                    break
                if not ready:
                    break
                try:
                    pid, data = self.recv_packet()
                except socket.timeout:
                    break
                except (EOFError, OSError):
                    self.socket_closed_unexpectedly = True
                    break
                self._handle_play_packet(pid, data)
            self.sock.settimeout(10.0)
            return
        end = time.monotonic() + duration_sec
        self.sock.settimeout(min(0.05, max(0.001, duration_sec)))
        while time.monotonic() < end:
            try:
                pid, data = self.recv_packet()
            except socket.timeout:
                continue
            except (EOFError, OSError):
                self.socket_closed_unexpectedly = True
                break
            self._handle_play_packet(pid, data)
        self.sock.settimeout(10.0)

    def set_sprint(self, sprinting: bool):
        # SB PlayerCommand (42 = 0x2A): entity_id(VarInt), action(VarInt: 1=START_SPRINTING, 2=STOP_SPRINTING), boost(VarInt)
        action = 1 if sprinting else 2
        eid = self.player_eid if self.player_eid >= 0 else 0
        payload = encode_varint(eid) + encode_varint(action) + encode_varint(0)
        self.send_packet(SB_PLAY_PLAYER_COMMAND, payload)
        self.sprinting = sprinting

    def set_sneak(self, sneaking: bool):
        # SB PlayerInput (43 = 0x2B): flags(u8), bit 0x20 = shift/sneak
        flags = 0x20 if sneaking else 0x00
        if self.sprinting:
            flags |= 0x40
        self.send_packet(SB_PLAY_PLAYER_INPUT, bytes([flags]))
        self.sneaking = sneaking

    def move_pos_rot(self, x: float, y: float, z: float, yaw: float, pitch: float, on_ground: bool = True):
        # SB MovePlayerPosRot (31 = 0x1F in 777)
        flags = 1 if on_ground else 0
        self.send_packet(SB_PLAY_MOVE_POS_ROT, struct.pack(">dddffB", x, y, z, yaw, pitch, flags))
        self.send_packet(0x0D)  # minecraft:client_tick_end (13)
        self.pos = [round(x, 3), round(y, 3), round(z, 3)]

    def jump(self, x: float, y: float, z: float):
        flags = 0x10 | (0x20 if self.sneaking else 0x00) | (0x40 if self.sprinting else 0x00)
        self.send_packet(SB_PLAY_PLAYER_INPUT, bytes([flags]))
        # Parabolic per-tick jump arc (vy0=0.42, gravity=-0.08, drag=0.98)
        cur_y = y
        vy = 0.42
        for _ in range(12):
            cur_y += vy
            vy = (vy - 0.08) * 0.98
            if cur_y <= y:
                break
            self.move_to(x, round(cur_y, 3), z, on_ground=False)
        self.move_to(x, y, z, on_ground=True)
        self.send_packet(SB_PLAY_PLAYER_INPUT, bytes([flags & ~0x10]))

    def send_malformed_wire(self, kind: str = "truncated_varint"):
        """Send a bounded malformed wire packet to test server resilience (opt-in via --malformed-wire)."""
        if kind == "truncated_varint":
            self.send_packet(SB_PLAY_USE_ITEM, b"\x80\x80")
        elif kind == "invalid_pid":
            self.send_packet(0x7F, b"\x00\x01\x02")
        elif kind == "nan_move":
            self.send_packet(SB_PLAY_MOVE_POS, struct.pack(">dddB", float("nan"), 64.0, 0.0, 1))
        else:
            self.send_packet(SB_PLAY_CONTAINER_CLICK, b"\xff\xff")

    def use_item(self, hand: int = 0, seq: int = 1, yaw: float = 0.0, pitch: float = 0.0):
        # SB UseItem (67 = 0x43): hand(VarInt), sequence(VarInt), yaw(f32), pitch(f32)
        payload = encode_varint(hand) + encode_varint(seq) + struct.pack(">ff", yaw, pitch)
        self.send_packet(SB_PLAY_USE_ITEM, payload)

    def close_container(self, window_id: int = 1):
        # SB ContainerClose (19 = 0x13): window_id(VarInt)
        self.send_packet(SB_PLAY_CONTAINER_CLOSE, encode_varint(window_id))
        if self.active_window_id == window_id:
            self.active_window_id = None

    def send_chat(self, message: str):
        # SB ChatMessage (9 = 0x09): msg(String), timestamp(i64), salt(i64), has_sig(bool=0), msg_count(VarInt=0), ack(3 bytes), checksum(u8)
        ts_ms = int(time.time() * 1000)
        payload = (
            encode_string(message[:256])
            + struct.pack(">qqB", ts_ms, 0, 0)
            + encode_varint(0)
            + b"\x00\x00\x00\x00"
        )
        self.send_packet(SB_PLAY_CHAT_MSG, payload)

    def interact_entity(self, entity_id: int, hand: int = 0, sneaking: bool = False):
        # SB Interact (26 = 0x1A): entityId(VarInt), type(VarInt=0 interact), hand(VarInt), sneaking(bool)
        payload = (
            encode_varint(entity_id)
            + encode_varint(0)
            + encode_varint(hand)
            + bytes([1 if sneaking else 0])
        )
        self.send_packet(SB_PLAY_INTERACT, payload)


def _port_is_open(host: str, port: int, timeout: float = 0.4) -> bool:
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except OSError:
        return False


def generate_fuzz_scenario(
    scenario_index: int,
    seed: int,
    target_ticks: int,
    actions_per_scenario: int = 0,
    base_y: int = DEFAULT_BASE_Y,
    malformed_wire: bool = False,
) -> dict:
    """Deterministically generate a fuzz scenario covering all action categories."""
    rng = random.Random(seed)
    if actions_per_scenario > 0:
        num_actions = actions_per_scenario
    else:
        # Scale action count reasonably with tick budget while ensuring all 9 categories appear
        num_actions = max(12, min(200, target_ticks // 3 if target_ticks >= 36 else 12))

    x, y, z = 0.5, float(base_y), 0.5
    sprinting = False
    sneaking = False
    container_open = False
    window_id = 1
    steps: list[dict] = []

    # First ensure every required category is exercised at least once in a deterministic shuffled order
    mandatory_ops = [
        "move",
        "sprint",
        "sneak",
        "jump",
        "dig",
        "place",
        "use_item",
        "slot",
        "container_cycle",
        "chat",
        "command",
        "entity_op",
    ]
    rng.shuffle(mandatory_ops)

    weighted_ops = [
        "move", "move", "move",
        "sprint", "sneak", "jump",
        "dig", "place",
        "use_item", "slot",
        "container_open", "container_click", "container_close",
        "chat", "command",
        "attack", "interact_entity",
    ]

    def _clamp(v: float, lo: float, hi: float) -> float:
        return max(lo, min(hi, v))

    def _append_op(op: str) -> None:
        nonlocal x, y, z, sprinting, sneaking, container_open, window_id
        if op == "move":
            dx = rng.choice([-1.5, -0.75, -0.5, 0.5, 0.75, 1.5])
            dz = rng.choice([-1.5, -0.75, -0.5, 0.5, 0.75, 1.5])
            x = round(_clamp(x + dx, -10.5, 10.5), 2)
            z = round(_clamp(z + dz, -10.5, 10.5), 2)
            st_move: dict = {"action": "move", "x": x, "y": y, "z": z, "on_ground": True}
            if rng.random() < 0.35:
                st_move["yaw"] = round(rng.uniform(-180.0, 180.0), 1)
                st_move["pitch"] = round(rng.uniform(-60.0, 60.0), 1)
            steps.append(st_move)
        elif op == "sprint":
            sprinting = not sprinting
            steps.append({"action": "sprint", "active": sprinting})
        elif op == "sneak":
            sneaking = not sneaking
            steps.append({"action": "sneak", "active": sneaking})
        elif op == "jump":
            steps.append({"action": "jump", "x": x, "y": y, "z": z})
        elif op == "dig":
            bx = int(round(x)) + rng.randint(-2, 2)
            by = base_y + rng.choice([-1, 0, 1])
            bz = int(round(z)) + rng.randint(-2, 2)
            dig_mode = rng.choice(["break", "break", "abort", "drop_item", "swap_offhand"])
            steps.append({"action": "dig", "x": bx, "y": by, "z": bz, "face": rng.randint(0, 5), "dig_mode": dig_mode})
        elif op == "place":
            bx = int(round(x)) + rng.randint(-2, 2)
            by = base_y + rng.choice([-1, 0])
            bz = int(round(z)) + rng.randint(-2, 2)
            steps.append({
                "action": "place",
                "x": bx,
                "y": by,
                "z": bz,
                "face": rng.randint(0, 5),
                "slot": rng.randint(0, 8),
            })
        elif op == "use_item":
            steps.append({
                "action": "use_item",
                "hand": rng.choice([0, 1]),
                "yaw": round(rng.uniform(-180.0, 180.0), 1),
                "pitch": round(rng.uniform(-45.0, 45.0), 1),
            })
        elif op == "slot":
            steps.append({"action": "slot", "slot": rng.randint(0, 8)})
        elif op == "container_cycle":
            cx, cy, cz = 3, base_y, 3
            block = rng.choice(["minecraft:chest", "minecraft:furnace", "minecraft:crafting_table", "minecraft:anvil"])
            steps.append({"action": "command", "cmd": f"setblock {cx} {cy} {cz} {block}"})
            steps.append({"action": "container_open", "x": cx, "y": cy, "z": cz, "face": 1})
            c_mode = rng.choice([0, 1, 2, 4, 6])
            c_slot = -999 if (c_mode == 0 and rng.random() < 0.2) else rng.randint(0, 8)
            steps.append({
                "action": "container_click",
                "window_id": window_id,
                "slot": c_slot,
                "button": rng.choice([0, 1]),
                "mode": c_mode,
            })
            steps.append({"action": "container_close", "window_id": window_id})
            container_open = False
        elif op == "container_open":
            cx, cy, cz = rng.choice([(3, base_y, 3), (4, base_y, 3)])
            steps.append({"action": "container_open", "x": cx, "y": cy, "z": cz, "face": 1})
            container_open = True
        elif op == "container_click":
            c_mode = rng.choice([0, 1, 2, 3, 4, 5, 6])
            c_slot = -999 if (c_mode in (0, 4) and rng.random() < 0.25) else rng.randint(0, 26)
            steps.append({
                "action": "container_click",
                "window_id": window_id,
                "slot": c_slot,
                "button": rng.choice([0, 1]),
                "mode": c_mode,
            })
        elif op == "container_close":
            steps.append({"action": "container_close", "window_id": window_id})
            container_open = False
        elif op == "chat":
            steps.append({"action": "chat", "message": rng.choice(CHAT_MESSAGES)})
        elif op == "command":
            steps.append({"action": "command", "cmd": rng.choice(SAFE_COMMANDS).format(y=base_y)})
        elif op == "entity_op":
            steps.append({"action": "command", "cmd": f"summon zombie 3 {base_y} 2"})
            if rng.random() < 0.5:
                steps.append({"action": "attack", "entity_id": 0})
            else:
                steps.append({"action": "interact_entity", "entity_id": 0, "hand": rng.choice([0, 1])})
        elif op == "attack":
            steps.append({"action": "attack", "entity_id": 0})
        elif op == "interact_entity":
            steps.append({"action": "interact_entity", "entity_id": 0, "hand": rng.choice([0, 1])})

    for op in mandatory_ops:
        _append_op(op)

    while len(steps) < num_actions:
        _append_op(rng.choice(weighted_ops))

    if malformed_wire:
        steps.append({
            "action": "malformed_wire",
            "kind": rng.choice(["truncated_varint", "invalid_pid", "nan_move", "bad_click"]),
        })

    # Distribute target_ticks deterministically across steps so sum(step["ticks"]) == target_ticks
    n = len(steps)
    base_ticks = max(1, target_ticks // n)
    rem = max(0, target_ticks - base_ticks * n)
    for i, st in enumerate(steps):
        st["ticks"] = base_ticks + (1 if i < rem else 0)
    if target_ticks < n:
        # Cap total ticks exactly if target_ticks is very small
        for i, st in enumerate(steps):
            st["ticks"] = 1 if i < target_ticks else 0

    return {
        "name": f"fuzz_sc{scenario_index:04d}_seed{seed}",
        "area": "fuzz_differential",
        "seed": seed,
        "base_y": base_y,
        "target_ticks": target_ticks,
        "username": f"Fuzz{(scenario_index % 900) + 100}",
        "steps": steps,
        "expect": {"logged_in": True},
    }


def _build_isolation_reset_commands(spawn_y: int) -> list[str]:
    """Build deterministic pre-scenario reset commands to eliminate FLK-02 shared-world carryover."""
    return [
        "clear @s",
        "xp set @s 0 levels",
        "xp set @s 0 points",
        f"tp @s 0.5 {spawn_y} 0.5",
        f"fill -12 {spawn_y} -12 12 {spawn_y + 8} 12 minecraft:air",
        f"fill -12 {spawn_y - 1} -12 12 {spawn_y - 1} 12 minecraft:grass_block",
        f"fill -12 {spawn_y - 2} -12 12 {spawn_y - 2} 12 minecraft:dirt",
        "kill @e[type=!player,distance=..32]",
        "time set day",
        "weather clear",
    ]


def run_fuzz_scenario_on_bot(
    bot: FuzzJava263Bot,
    scenario: dict,
    oracle: JavaOracleServer | None = None,
    oracle_step_ticks: int = 0,
    step_delay: float = 0.02,
    initial_pump: bool = True,
    isolate_state: bool = False,
) -> dict:
    """Execute a fuzz scenario on an already-logged-in FuzzJava263Bot."""
    def _advance(default_sec: float, explicit_ticks: int | None = None, force_step: bool = False):
        if oracle is not None and (oracle_step_ticks > 0 or (force_step and explicit_ticks is not None and explicit_ticks > 0)):
            ticks = explicit_ticks if (force_step and explicit_ticks is not None) else max(1, oracle_step_ticks)
            if ticks > 0:
                oracle.tick_step(ticks)
            bot.pump(min(0.10, max(0.02, default_sec)))
        else:
            bot.pump(default_sec)

    try:
        if initial_pump:
            bot.pump(max(0.25, step_delay * 5))
            if bot.spawn_y is None and bot.state == "play" and not bot.socket_closed_unexpectedly:
                deadline = time.monotonic() + 1.0
                while (
                    bot.spawn_y is None
                    and time.monotonic() < deadline
                    and bot.state == "play"
                    and not bot.socket_closed_unexpectedly
                ):
                    bot.pump(0.05)
            if bot.spawn_y is None:
                bot.spawn_y = float(bot.pos[1])
        spawn_y = float(bot.spawn_y) if bot.spawn_y is not None else float(bot.pos[1])
        if isolate_state and bot.state == "play" and not bot.socket_closed_unexpectedly:
            if bot.active_window_id is not None:
                bot.close_container(bot.active_window_id)
            if bot.sprinting:
                bot.set_sprint(False)
            if bot.sneaking:
                bot.set_sneak(False)
            sy_i = int(round(spawn_y))
            for reset_cmd in _build_isolation_reset_commands(sy_i):
                bot.send_command(reset_cmd)
            bot.select_hotbar_slot(0)
            _advance(max(0.15, step_delay * 5), explicit_ticks=4, force_step=(oracle is not None))
            bot.block_updates.clear()
            bot.open_windows.clear()
            bot.containers.clear()
            bot.entities.clear()
            bot.chat_messages.clear()
            bot.active_window_id = None
        base_y = int(scenario.get("base_y", DEFAULT_BASE_Y))
        steps_to_run = _rebase_steps_y(scenario.get("steps", []), base_y, spawn_y)
        seq = 1
        for step in steps_to_run:
            act = step["action"]
            step_ticks = int(step["ticks"]) if "ticks" in step else None
            if act == "wait":
                bot.pump(float(step.get("seconds", step_delay)))
            elif act == "tick_step":
                ticks = step_ticks if step_ticks is not None else max(1, oracle_step_ticks or 1)
                _advance(min(0.25, ticks * 0.01), explicit_ticks=ticks, force_step=True)
            elif act == "move":
                if "yaw" in step and "pitch" in step:
                    bot.move_pos_rot(
                        float(step["x"]), float(step["y"]), float(step["z"]),
                        float(step["yaw"]), float(step["pitch"]),
                        bool(step.get("on_ground", True)),
                    )
                else:
                    bot.move_to(float(step["x"]), float(step["y"]), float(step["z"]), bool(step.get("on_ground", True)))
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "sprint":
                bot.set_sprint(bool(step.get("active", True)))
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "sneak":
                bot.set_sneak(bool(step.get("active", True)))
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "jump":
                bot.jump(float(step.get("x", bot.pos[0])), float(step.get("y", bot.pos[1])), float(step.get("z", bot.pos[2])))
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "slot":
                bot.select_hotbar_slot(int(step.get("slot", 0)))
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "dig":
                bx, by, bz = int(step["x"]), int(step["y"]), int(step["z"])
                face = int(step.get("face", 1))
                dig_mode = str(step.get("dig_mode", "break"))
                if dig_mode == "abort":
                    bot.dig_block(bx, by, bz, status=0, face=face, seq=seq)
                    seq += 1
                    bot.dig_block(bx, by, bz, status=1, face=face, seq=seq)
                    seq += 1
                elif dig_mode == "drop_item":
                    bot.dig_block(bx, by, bz, status=4, face=face, seq=seq)
                    seq += 1
                elif dig_mode == "swap_offhand":
                    bot.dig_block(bx, by, bz, status=6, face=face, seq=seq)
                    seq += 1
                else:
                    bot.dig_block(bx, by, bz, status=0, face=face, seq=seq)
                    seq += 1
                    bot.dig_block(bx, by, bz, status=2, face=face, seq=seq)
                    seq += 1
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "malformed_wire":
                bot.send_malformed_wire(str(step.get("kind", "truncated_varint")))
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act in ("place", "interact", "container_open"):
                if "slot" in step:
                    bot.select_hotbar_slot(int(step["slot"]))
                bot.place_or_interact(int(step["x"]), int(step["y"]), int(step["z"]), face=int(step.get("face", 1)), seq=seq)
                seq += 1
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "use_item":
                bot.use_item(
                    hand=int(step.get("hand", 0)),
                    seq=seq,
                    yaw=float(step.get("yaw", 0.0)),
                    pitch=float(step.get("pitch", 0.0)),
                )
                seq += 1
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "container_click":
                wid = _resolve_active_window_id(bot, step)
                bot.container_click(
                    wid,
                    int(step.get("slot", 0)),
                    button=int(step.get("button", 0)),
                    mode=int(step.get("mode", 0)),
                )
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "container_close":
                bot.close_container(_resolve_active_window_id(bot, step))
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "chat":
                bot.send_chat(str(step.get("message", "fuzz")))
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "command":
                bot.send_command(str(step["cmd"]))
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "attack":
                eid = _pick_target_entity_id(bot, step)
                if eid > 0:
                    bot.attack_entity(eid)
                _advance(step_delay, explicit_ticks=step_ticks)
            elif act == "interact_entity":
                eid = _pick_target_entity_id(bot, step)
                if eid > 0:
                    bot.interact_entity(eid, hand=int(step.get("hand", 0)), sneaking=bot.sneaking)
                _advance(step_delay, explicit_ticks=step_ticks)

            if bot.disconnected_reason or bot.socket_closed_unexpectedly:
                break

        tail_pump = max(0.10, step_delay * 3) if initial_pump else max(0.005, step_delay * 2)
        bot.pump(tail_pump)
        snap = bot.snapshot()
        snap["socket_closed_unexpectedly"] = bot.socket_closed_unexpectedly
        ok = (
            bot.state == "play"
            and bot.disconnected_reason is None
            and not bot.socket_closed_unexpectedly
        )
        err = None
        if bot.disconnected_reason:
            err = f"Disconnected: {bot.disconnected_reason}"
        elif bot.socket_closed_unexpectedly:
            err = "Server closed socket unexpectedly"
        return {"ok": ok, "error": err, "snapshot": snap, "spawn_y": spawn_y}
    except (OSError, EOFError, ValueError, struct.error) as exc:
        return {"ok": False, "error": f"Protocol/socket error: {exc}", "snapshot": bot.snapshot()}


def run_fuzz_scenario_on_port(
    port: int,
    scenario: dict,
    host: str = "127.0.0.1",
    oracle: JavaOracleServer | None = None,
    oracle_step_ticks: int = 0,
    step_delay: float = 0.02,
    isolate_state: bool = False,
) -> dict:
    """Execute a fuzz scenario using FuzzJava263Bot (reusing Java263Bot protocol core)."""
    try:
        bot = FuzzJava263Bot(host, port, username=scenario.get("username", "FuzzBot"), timeout=10.0)
    except OSError as exc:
        return {"ok": False, "error": f"Connection failed: {exc}", "snapshot": {"logged_in": False}}

    try:
        if not bot.login():
            return {
                "ok": False,
                "error": f"Login failed: {bot.disconnected_reason}",
                "snapshot": bot.snapshot(),
            }
        if oracle is not None:
            try:
                oracle.send_command(f"op {bot.username}")
            except Exception:
                pass
            if oracle_step_ticks > 0:
                if not oracle.frozen:
                    oracle.tick_freeze()
                oracle.tick_step(max(2, oracle_step_ticks))

        return run_fuzz_scenario_on_bot(
            bot,
            scenario,
            oracle=oracle,
            oracle_step_ticks=oracle_step_ticks,
            step_delay=step_delay,
            initial_pump=True,
            isolate_state=isolate_state,
        )
    except (OSError, EOFError, ValueError, struct.error) as exc:
        return {"ok": False, "error": f"Protocol/socket error: {exc}", "snapshot": bot.snapshot()}
    finally:
        bot.close()
        time.sleep(0.05 if oracle is not None else 0.02)


def _resolve_active_window_id(bot: FuzzJava263Bot, step: dict) -> int:
    """Resolve the active container window ID so multi-open scenarios track server increments."""
    req_wid = int(step.get("window_id", 1))
    if bot.active_window_id is not None and req_wid <= 1:
        return bot.active_window_id
    return req_wid


def _pick_target_entity_id(bot: FuzzJava263Bot, step: dict) -> int:
    """Deterministically pick a non-self target entity ID when step['entity_id'] == 0."""
    eid = int(step.get("entity_id", 0))
    if eid > 0:
        return eid
    if not bot.entities:
        return 0
    candidates: list[int] = []
    for raw_eid in bot.entities.keys():
        try:
            cand = int(raw_eid)
        except (TypeError, ValueError):
            continue
        if cand > 0 and cand != bot.player_eid:
            candidates.append(cand)
    return min(candidates) if candidates else 0


def _issue_signature(issues: list[dict]) -> frozenset[str]:
    """Extract specific issue signatures (field + kind/detail) to prevent drift during shrinking."""
    sigs: set[str] = set()
    for it in issues:
        field = str(it.get("field", ""))
        if not field:
            continue
        if "returncode" in it:
            sigs.add(f"{field}:rc={it['returncode']}")
        elif "error" in it and it["error"]:
            sigs.add(f"{field}:err={str(it['error'])[:48]}")
        elif "reference" in it or "candidate" in it:
            sigs.add(f"{field}:ref={it.get('reference')!r}:cand={it.get('candidate')!r}")
        else:
            sigs.add(f"{field}:exp={it.get('expected')!r}:act={it.get('actual')!r}")
    return frozenset(sigs)


def _resolve_lw_connection_mode(
    host: str,
    lw_port: int,
    lw_bin: str | None,
    connect_existing: bool,
    port_open_fn: Callable[[str, int], bool] | None = None,
) -> str:
    """Resolve LivingWorld target mode fail-closed (VP-QA09 P0-1).

    When ``lw_bin`` is provided without ``connect_existing``, refuse to silently
    attach to a pre-existing listener on ``host:lw_port`` (which would bypass
    ``lw_bin``, crash checks, and panic-log scanning).
    """
    check_open = port_open_fn if port_open_fn is not None else _port_is_open
    if connect_existing:
        if not check_open(host, lw_port):
            raise RuntimeError(
                f"--connect-existing specified, but no server is listening on {host}:{lw_port}"
            )
        return "connect_existing"
    if lw_bin:
        if check_open(host, lw_port):
            raise RuntimeError(
                f"Port {host}:{lw_port} is already in use; refusing to silently attach when "
                f"--lw-bin={lw_bin!r} is set (pass --connect-existing to attach explicitly or use a free --lw-port)"
            )
        return "spawn_lw_bin"
    raise RuntimeError("No LivingWorld target specified: pass --lw-bin, --connect-existing, or --dry-run")


def _verify_oracle_jar_sha1(jar_path: str, expected_sha1: str = JAVA_ORACLE_SHA1) -> str:
    """Verify official Vanilla Java 26.3 oracle JAR SHA-1 before launching (VP-QA09 P0-2)."""
    if not os.path.isfile(jar_path):
        raise FileNotFoundError(f"Oracle server JAR not found: {jar_path}")
    h = hashlib.sha1()
    with open(jar_path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    actual = h.hexdigest().lower()
    if expected_sha1 and actual != expected_sha1.lower():
        raise RuntimeError(
            f"Oracle JAR SHA-1 mismatch for {jar_path}: expected {expected_sha1}, got {actual}"
        )
    return actual


def check_livingworld_invariants(
    scenario: dict,
    lw_result: dict,
    lw_proc: subprocess.Popen | None = None,
    server_log_errors: list[str] | None = None,
) -> list[dict]:
    """Check runtime invariants on a LivingWorld-only fuzz run."""
    has_malformed = bool(scenario.get("malformed_wire")) or any(
        st.get("action") == "malformed_wire" for st in scenario.get("steps", [])
    )
    issues = [] if has_malformed else list(check_expectations(scenario, lw_result))
    if not has_malformed and not lw_result.get("ok"):
        issues.append({"field": "run_ok", "expected": True, "actual": False, "error": lw_result.get("error")})
    snap = lw_result.get("snapshot", {})
    if not has_malformed and snap.get("disconnected_reason"):
        issues.append({"field": "disconnected_reason", "expected": None, "actual": snap.get("disconnected_reason")})
    if not has_malformed and snap.get("socket_closed_unexpectedly"):
        issues.append({"field": "socket_closed_unexpectedly", "expected": False, "actual": True})
    if not has_malformed and snap.get("logged_in") and not snap.get("chunks_received_gt0"):
        issues.append({"field": "chunks_received_gt0", "expected": True, "actual": False})
    hp = snap.get("health", 20.0)
    if not isinstance(hp, (int, float)) or not math.isfinite(hp) or hp < 0.0 or hp > 1024.0:
        issues.append({"field": "health_valid", "expected": "0..1024", "actual": hp})
    pos = snap.get("pos")
    if pos is not None:
        if (
            not isinstance(pos, (list, tuple))
            or len(pos) != 3
            or not all(isinstance(v, (int, float)) and math.isfinite(v) and abs(v) <= 30_000_000.0 for v in pos)
        ):
            issues.append({"field": "pos_valid", "expected": "finite [x, y, z] within +-30000000", "actual": pos})
    food = snap.get("food")
    if food is not None and (not isinstance(food, (int, float)) or not math.isfinite(food) or food < 0 or food > 20):
        issues.append({"field": "food_valid", "expected": "0..20", "actual": food})
    xp_level = snap.get("xp_level")
    if xp_level is not None and (not isinstance(xp_level, (int, float)) or not math.isfinite(xp_level) or xp_level < 0 or xp_level > 21863):
        issues.append({"field": "xp_level_valid", "expected": "0..21863", "actual": xp_level})
    if lw_proc is not None and lw_proc.poll() is not None:
        issues.append({"field": "server_alive", "expected": True, "actual": False, "returncode": lw_proc.returncode})
    if server_log_errors:
        issues.append({"field": "server_log_error", "expected": [], "actual": server_log_errors[:5]})
    return issues


def minimize_steps(
    steps: list[dict],
    reproduces_fn: Callable[[list[dict]], bool],
    max_evals: int = 64,
) -> tuple[list[dict], int]:
    """
    Minimize a failing/divergent action sequence using:
      1. Prefix binary search (O(log N) reduction to earliest failing prefix)
      2. Zeller's ddmin delta-debugging (1-minimal subset reduction) with memoization

    Returns (minimized_steps, evaluations_used).
    """
    if len(steps) <= 1:
        return list(steps), 0

    evals = 0
    cache: dict[str, bool] = {}

    def _test(candidate: list[dict]) -> bool:
        nonlocal evals
        key = json.dumps(candidate, sort_keys=True, separators=(",", ":"))
        if key in cache:
            return cache[key]
        if evals >= max_evals:
            return False
        evals += 1
        res = bool(reproduces_fn(candidate))
        cache[key] = res
        return res

    # Phase 1: Binary search for shortest reproducing prefix
    lo, hi = 1, len(steps)
    best = list(steps)
    while lo < hi and evals < max_evals:
        mid = (lo + hi) // 2
        prefix = best[:mid]
        if _test(prefix):
            best = prefix
            hi = mid
        else:
            lo = mid + 1

    # Phase 2: Zeller's ddmin delta-debugging on the reduced prefix
    n = 2
    while len(best) >= 2 and evals < max_evals:
        chunk_size = max(1, (len(best) + n - 1) // n)
        chunks = [best[i:i + chunk_size] for i in range(0, len(best), chunk_size)]
        reduced = False

        # Try individual chunks first (aggressive reduction)
        if len(chunks) > 1:
            for chunk in chunks:
                if evals >= max_evals:
                    break
                if chunk and _test(chunk):
                    best = chunk
                    n = 2
                    reduced = True
                    break
            if reduced:
                continue

        # Try complements (removing one chunk at a time); skip when len(chunks) <= 2 since
        # 2-chunk complements are identical to the individual chunks already tested above.
        if len(chunks) > 2:
            for idx in range(len(chunks)):
                if evals >= max_evals:
                    break
                complement = [item for j, ch in enumerate(chunks) if j != idx for item in ch]
                if complement and _test(complement):
                    best = complement
                    n = max(n - 1, 2)
                    reduced = True
                    break

        if not reduced:
            if n >= len(best):
                break
            n = min(len(best), n * 2)

    return best, evals


def save_regression_scenario(
    out_dir: str,
    scenario: dict,
    minimal_steps: list[dict],
    issues: list[dict],
    shrink_evals: int,
    resolved_y: float | None = None,
) -> str:
    os.makedirs(out_dir, exist_ok=True)
    fname = f"{scenario['name']}_min.json"
    out_path = os.path.join(out_dir, fname)
    base_y = int(scenario.get("base_y", DEFAULT_BASE_Y))
    if resolved_y is not None:
        saved_steps = _rebase_steps_y(minimal_steps, base_y, resolved_y)
        saved_base_y = int(round(resolved_y))
    else:
        saved_steps = minimal_steps
        saved_base_y = base_y
    payload = [
        {
            "name": f"{scenario['name']}_regression",
            "area": "fuzz_regression",
            "seed": scenario["seed"],
            "base_y": saved_base_y,
            "username": scenario.get("username", "FuzzBot"),
            "original_step_count": len(scenario.get("steps", [])),
            "minimized_step_count": len(saved_steps),
            "shrink_evaluations": shrink_evals,
            "divergence": issues,
            "steps": saved_steps,
            "expect": scenario.get("expect", {"logged_in": True}),
        }
    ]
    with open(out_path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(payload, f, indent=2)
    return out_path


def write_markdown_report(report_path: str, summary: dict) -> None:
    parent = os.path.dirname(os.path.abspath(report_path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    cfg = summary["config"]
    lines = [
        "# LivingWorld-New Differential Fuzzing Report",
        "",
        f"- **Generated (UTC):** {summary['timestamp_utc']}",
        f"- **Mode:** `{summary['mode']}`",
        f"- **Protocol:** Java {JAVA_VERSION} (Protocol {JAVA_PROTOCOL})",
        f"- **Seed:** `{cfg['seed']}`",
        f"- **Scenarios:** `{summary['scenarios_run']}` / `{cfg['scenarios']}`",
        f"- **Ticks per Scenario:** `{cfg['ticks']}` (Total ticks: `{summary['total_ticks']}`)",
        f"- **Total Actions Executed:** `{summary['total_actions']}`",
        f"- **Shrink Enabled:** `{cfg['shrink']}`",
        f"- **Elapsed:** `{summary['elapsed_seconds']:.2f}s`",
        "",
        "## Summary",
        "",
        "| Metric | Value |",
        "| --- | ---: |",
        f"| Scenarios Passed | {summary['passed']} |",
        f"| Scenarios Failed / Divergent | {summary['failed']} |",
        f"| Regressions Saved | {len(summary['regressions'])} |",
        f"| Action Categories Covered | {len(summary['category_counts'])} / {len(ACTION_CATEGORIES)} |",
        "",
        "## Action Coverage",
        "",
        "| Category | Count |",
        "| --- | ---: |",
    ]
    for cat in ACTION_CATEGORIES:
        lines.append(f"| `{cat}` | {summary['category_counts'].get(cat, 0)} |")

    if summary.get("dry_run_shrink_check"):
        chk = summary["dry_run_shrink_check"]
        lines.extend([
            "",
            "## Dry-Run Shrinker Verification",
            "",
            f"- Original steps: `{chk['original_steps']}` -> Minimized steps: `{chk['minimized_steps']}` "
            f"(evaluations: `{chk['evaluations']}`, verified: `{chk['verified']}`)",
        ])

    lines.extend(["", "## Divergences & Regressions", ""])
    if not summary["failures"]:
        lines.append("No crashes, disconnects, or oracle divergences detected.")
    else:
        for fail in summary["failures"]:
            lines.append(f"### `{fail['name']}` (seed `{fail['seed']}`)")
            lines.append(f"- **Issues:** `{json.dumps(fail['issues'])}`")
            if fail.get("regression_file"):
                lines.append(
                    f"- **Minimized Regression:** `{fail['regression_file']}` "
                    f"({fail['original_steps']} -> {fail['minimized_steps']} steps in {fail['shrink_evals']} evals)"
                )
            lines.append("")

    with open(report_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines).rstrip() + "\n")


def main() -> None:
    ap = argparse.ArgumentParser(
        description="LivingWorld-New Deterministic Seeded Differential Fuzzer (Java 26.3 / Protocol 777)"
    )
    ap.add_argument("--scenarios", type=int, default=1000, help="Number of randomized scenarios to run (default: 1000)")
    ap.add_argument("--ticks", type=int, default=5000, help="Target tick budget per scenario (default: 5000)")
    ap.add_argument("--seed", type=int, default=42, help="Master deterministic PRNG seed (default: 42)")
    ap.add_argument("--lw-bin", default="./livingworld.exe", help="Path to LivingWorld server binary")
    ap.add_argument("--host", default="127.0.0.1", help="Target host (default: 127.0.0.1)")
    ap.add_argument("--lw-port", type=int, default=25565, help="LivingWorld Java port (default: 25565)")
    ap.add_argument(
        "--bedrock-port",
        type=int,
        default=None,
        help="LivingWorld Bedrock UDP port (default: 19132, or lw_port+1 when --lw-port != 25565)",
    )
    ap.add_argument("--vanilla-port", type=int, default=25566, help="Vanilla Java 26.3 oracle port (default: 25566)")
    ap.add_argument("--use-oracle", action="store_true", help="Launch Vanilla Java 26.3 oracle and diff snapshots")
    ap.add_argument("--oracle-jar", default=DEFAULT_ORACLE_JAR, help="Path to Vanilla 26.3 server.jar")
    ap.add_argument("--oracle-step", type=int, default=0, help="Deterministic /tick step per action when using oracle")
    ap.add_argument("--oracle-memory", default="1G", help="JVM heap size for Vanilla oracle (default: 1G)")
    ap.add_argument("--shrink", action="store_true", help="Minimize failing/divergent scenarios via delta-debugging")
    ap.add_argument("--max-shrink-steps", type=int, default=64, help="Max evaluations during shrinking (default: 64)")
    ap.add_argument("--step-delay", type=float, default=0.02, help="Per-action socket pump delay in seconds (default: 0.02)")
    ap.add_argument("--actions-per-scenario", type=int, default=0, help="Override action count per scenario (0 = auto)")
    ap.add_argument("--connect-existing", action="store_true", help="Connect to an already-running LivingWorld server")
    ap.add_argument("--reuse-session", action="store_true", help="Reuse a persistent Play session across scenarios (auto-reconnects on failure)")
    ap.add_argument("--no-isolate-state", action="store_true", help="Disable per-scenario world/inventory/position reset commands when sharing servers")
    ap.add_argument("--malformed-wire", action="store_true", help="Inject bounded malformed wire packets to fuzz server parser resilience")
    ap.add_argument("--dry-run", action="store_true", help="Validate deterministic generation and shrinker without a server")
    ap.add_argument(
        "--out-dir",
        default="tools/difftest/scenarios/fuzz_regressions",
        help="Directory to save minimized failing regression scenarios",
    )
    ap.add_argument("--report", default="docs/FUZZ_REPORT.md", help="Markdown report output path")
    args = ap.parse_args()

    t0 = time.monotonic()
    master_rng = random.Random(args.seed)
    scenarios = [
        generate_fuzz_scenario(
            scenario_index=i,
            seed=master_rng.randrange(0, 2**32),
            target_ticks=args.ticks,
            actions_per_scenario=args.actions_per_scenario,
            malformed_wire=args.malformed_wire,
        )
        for i in range(args.scenarios)
    ]

    category_counts: Counter[str] = Counter()
    total_actions = 0
    total_ticks = 0
    for sc in scenarios:
        for st in sc["steps"]:
            total_actions += 1
            total_ticks += int(st.get("ticks", 0))
            cat = ACTION_TO_CATEGORY.get(st["action"], "other")
            category_counts[cat] += 1

    oracle: JavaOracleServer | None = None
    lw_proc: subprocess.Popen | None = None
    lw_work_dir: str | None = None
    reused_existing_lw = False
    server_restarts = 0
    passed = 0
    failures: list[dict] = []
    regressions: list[str] = []
    dry_run_shrink_check: dict | None = None

    mode = "dry-run" if args.dry_run else ("oracle-diff" if args.use_oracle else "livingworld-only")

    try:
        if args.dry_run:
            # Verify determinism by regenerating scenario 0 with the same master seed
            verify_rng = random.Random(args.seed)
            sc0_again = generate_fuzz_scenario(
                0,
                verify_rng.randrange(0, 2**32),
                args.ticks,
                args.actions_per_scenario,
                malformed_wire=args.malformed_wire,
            )
            if scenarios and sc0_again != scenarios[0]:
                raise RuntimeError("Determinism self-check failed: regenerated scenario 0 differed")
            reset_cmds = _build_isolation_reset_commands(-60)
            if (
                len(reset_cmds) < 6
                or "clear @s" not in reset_cmds
                or "fill -12 -60 -12 12 -52 12 minecraft:air" not in reset_cmds
                or "fill -12 -61 -12 12 -61 12 minecraft:grass_block" not in reset_cmds
                or "fill -12 -62 -12 12 -62 12 minecraft:dirt" not in reset_cmds
            ):
                raise RuntimeError("Isolation reset command self-check failed")
            passed = len(scenarios)
            if args.shrink and scenarios:
                # Exercise delta-debugging shrinker on a synthetic 2-action trigger
                sample_steps = scenarios[0]["steps"]
                trigger_actions = {sample_steps[0]["action"], sample_steps[-1]["action"]}

                def _synthetic_bug(cand: list[dict]) -> bool:
                    present = {s["action"] for s in cand}
                    return trigger_actions.issubset(present)

                min_steps, evals = minimize_steps(sample_steps, _synthetic_bug, max_evals=args.max_shrink_steps)
                dry_run_shrink_check = {
                    "original_steps": len(sample_steps),
                    "minimized_steps": len(min_steps),
                    "evaluations": evals,
                    "verified": _synthetic_bug(min_steps) and len(min_steps) <= len(trigger_actions),
                }
        else:
            if args.use_oracle:
                _verify_oracle_jar_sha1(args.oracle_jar)
                oracle = JavaOracleServer(
                    jar_path=args.oracle_jar,
                    seed=str(args.seed),
                    port=args.vanilla_port,
                    memory=args.oracle_memory,
                )
                oracle.start()
                _configure_oracle_isolation(oracle, scenarios)
                if args.oracle_step > 0:
                    oracle.tick_freeze()

            lw_log_path: str | None = None
            lw_log_fh = None
            lw_log_offset = 0

            def _start_lw_server() -> None:
                nonlocal lw_proc, lw_work_dir, lw_log_path, lw_log_fh, lw_log_offset
                if lw_proc is not None and lw_proc.poll() is None:
                    lw_proc.terminate()
                    try:
                        lw_proc.wait(timeout=5.0)
                    except subprocess.TimeoutExpired:
                        lw_proc.kill()
                if lw_log_fh is not None:
                    try:
                        lw_log_fh.close()
                    except OSError:
                        pass
                if lw_work_dir is not None:
                    shutil.rmtree(lw_work_dir, ignore_errors=True)
                bedrock_port = (
                    args.bedrock_port
                    if args.bedrock_port is not None
                    else (args.lw_port + 1 if args.lw_port != 25565 else 19132)
                )
                extra_ops = [str(sc.get("username", "FuzzBot")) for sc in scenarios]
                lw_work_dir = _prepare_lw_workdir(
                    seed=str(args.seed),
                    host=args.host,
                    lw_port=args.lw_port,
                    bedrock_port=bedrock_port,
                    level_type="minecraft:flat",
                    gamemode="creative",
                    extra_ops=extra_ops,
                )
                lw_log_path = os.path.join(lw_work_dir, "lw_server.log")
                lw_log_fh = open(lw_log_path, "w", encoding="utf-8", errors="replace")
                lw_log_offset = 0
                lw_cmd = [os.path.abspath(args.lw_bin), "--no-tui"]
                lw_proc = subprocess.Popen(
                    lw_cmd,
                    cwd=lw_work_dir,
                    stdout=lw_log_fh,
                    stderr=subprocess.STDOUT,
                )
                if not _wait_for_tcp_port(args.host, args.lw_port, timeout=30.0):
                    raise RuntimeError(f"LivingWorld ({args.lw_bin}) did not listen on {args.host}:{args.lw_port}")

            def _drain_lw_log_errors() -> list[str]:
                nonlocal lw_log_offset
                if not lw_log_path or not os.path.isfile(lw_log_path):
                    return []
                try:
                    with open(lw_log_path, "r", encoding="utf-8", errors="replace") as rf:
                        rf.seek(lw_log_offset)
                        chunk = rf.read()
                        lw_log_offset = rf.tell()
                    return _scan_log_for_errors(chunk)
                except OSError:
                    return []

            conn_mode = _resolve_lw_connection_mode(
                args.host, args.lw_port, args.lw_bin, args.connect_existing
            )
            if conn_mode == "connect_existing":
                reused_existing_lw = True
            else:
                if not os.path.isfile(args.lw_bin):
                    raise FileNotFoundError(f"LivingWorld binary not found: {args.lw_bin}")
                _start_lw_server()

            shared_bot: FuzzJava263Bot | None = None

            def _ensure_shared_bot(username: str) -> FuzzJava263Bot | None:
                nonlocal shared_bot
                if (
                    shared_bot is not None
                    and shared_bot.state == "play"
                    and shared_bot.disconnected_reason is None
                    and not shared_bot.socket_closed_unexpectedly
                ):
                    return shared_bot
                if shared_bot is not None:
                    shared_bot.close()
                    shared_bot = None
                try:
                    bot = FuzzJava263Bot(args.host, args.lw_port, username=username, timeout=10.0)
                    if not bot.login():
                        bot.close()
                        return None
                    bot.pump(0.5)
                    shared_bot = bot
                    return shared_bot
                except OSError:
                    return None

            isolate_state = not args.no_isolate_state

            def _evaluate(sc_template: dict, cand_steps: list[dict], allow_reuse: bool = False) -> tuple[list[dict], dict, dict | None]:
                nonlocal shared_bot, server_restarts
                if lw_proc is not None and lw_proc.poll() is not None and args.lw_bin and not reused_existing_lw:
                    if shared_bot is not None:
                        shared_bot.close()
                        shared_bot = None
                    server_restarts += 1
                    _start_lw_server()
                cand_sc = dict(sc_template)
                cand_sc["steps"] = cand_steps
                if allow_reuse and args.reuse_session and not args.use_oracle:
                    bot = _ensure_shared_bot(cand_sc.get("username", "FuzzBot"))
                    if bot is not None:
                        lw_res = run_fuzz_scenario_on_bot(
                            bot,
                            cand_sc,
                            step_delay=args.step_delay,
                            initial_pump=False,
                            isolate_state=isolate_state,
                        )
                    else:
                        lw_res = run_fuzz_scenario_on_port(
                            args.lw_port,
                            cand_sc,
                            host=args.host,
                            step_delay=args.step_delay,
                            isolate_state=isolate_state,
                        )
                else:
                    lw_res = run_fuzz_scenario_on_port(
                        args.lw_port,
                        cand_sc,
                        host=args.host,
                        step_delay=args.step_delay,
                        isolate_state=isolate_state,
                    )
                log_errs = _drain_lw_log_errors()
                issues = check_livingworld_invariants(
                    cand_sc, lw_res, lw_proc=lw_proc, server_log_errors=log_errs
                )
                if issues and allow_reuse and shared_bot is not None:
                    shared_bot.close()
                    shared_bot = None
                if lw_proc is not None and lw_proc.poll() is not None and args.lw_bin and not reused_existing_lw:
                    server_restarts += 1
                    _start_lw_server()
                van_res = None
                if args.use_oracle:
                    van_res = run_fuzz_scenario_on_port(
                        args.vanilla_port,
                        cand_sc,
                        host=args.host,
                        oracle=oracle,
                        oracle_step_ticks=args.oracle_step,
                        step_delay=args.step_delay,
                        isolate_state=isolate_state,
                    )
                    if not van_res.get("ok"):
                        issues.append({
                            "field": "oracle_ok",
                            "expected": True,
                            "actual": False,
                            "error": van_res.get("error"),
                        })
                    resolved_y = lw_res.get("spawn_y")
                    if resolved_y is None:
                        resolved_y = van_res.get("spawn_y")
                    bounds_sc = cand_sc
                    if resolved_y is not None:
                        base_y = int(cand_sc.get("base_y", DEFAULT_BASE_Y))
                        bounds_sc = dict(cand_sc)
                        bounds_sc["steps"] = _rebase_steps_y(cand_steps, base_y, float(resolved_y))
                    bounds = compute_scenario_bounds(bounds_sc)
                    issues.extend(diff_snapshots(van_res, lw_res, scenario_bounds=bounds))
                return issues, lw_res, van_res

            try:
                for sc in scenarios:
                    issues, lw_res, _van_res = _evaluate(sc, sc["steps"], allow_reuse=True)
                    if not issues:
                        passed += 1
                        continue

                    entry = {
                        "name": sc["name"],
                        "seed": sc["seed"],
                        "issues": issues,
                        "original_steps": len(sc["steps"]),
                        "minimized_steps": len(sc["steps"]),
                        "shrink_evals": 0,
                        "regression_file": None,
                    }
                    if args.shrink:
                        min_issues_holder: list[list[dict]] = [issues]
                        target_sig = _issue_signature(issues)

                        def _shrink_reproduces(cand: list[dict]) -> bool:
                            cand_issues, _lw_r, _van_r = _evaluate(sc, cand, allow_reuse=False)
                            if not cand_issues:
                                return False
                            if target_sig and not target_sig.issubset(_issue_signature(cand_issues)):
                                return False
                            min_issues_holder[0] = cand_issues
                            return True

                        min_steps, evals = minimize_steps(
                            sc["steps"],
                            _shrink_reproduces,
                            max_evals=args.max_shrink_steps,
                        )
                        resolved_y = lw_res.get("spawn_y")
                        if resolved_y is None and _van_res is not None:
                            resolved_y = _van_res.get("spawn_y")
                        reg_path = save_regression_scenario(
                            args.out_dir,
                            sc,
                            min_steps,
                            min_issues_holder[0],
                            evals,
                            resolved_y=resolved_y,
                        )
                        regressions.append(reg_path)
                        entry["minimized_steps"] = len(min_steps)
                        entry["shrink_evals"] = evals
                        entry["regression_file"] = reg_path
                    failures.append(entry)
            finally:
                if shared_bot is not None:
                    shared_bot.close()
                if lw_log_fh is not None:
                    try:
                        lw_log_fh.close()
                    except OSError:
                        pass
    finally:
        if oracle is not None:
            oracle.stop()
        if lw_proc is not None and lw_proc.poll() is None:
            lw_proc.terminate()
            try:
                lw_proc.wait(timeout=5.0)
            except subprocess.TimeoutExpired:
                lw_proc.kill()
        if lw_work_dir is not None:
            shutil.rmtree(lw_work_dir, ignore_errors=True)

    elapsed = round(time.monotonic() - t0, 3)
    summary = {
        "timestamp_utc": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "mode": mode,
        "reused_existing_lw": reused_existing_lw,
        "config": {
            "scenarios": args.scenarios,
            "ticks": args.ticks,
            "seed": args.seed,
            "lw_bin": args.lw_bin,
            "use_oracle": args.use_oracle,
            "reuse_session": args.reuse_session,
            "shrink": args.shrink,
            "out_dir": args.out_dir,
            "report": args.report,
        },
        "scenarios_run": len(scenarios),
        "total_ticks": total_ticks,
        "total_actions": total_actions,
        "passed": passed,
        "failed": len(failures),
        "server_restarts": server_restarts,
        "category_counts": dict(category_counts),
        "regressions": regressions,
        "failures": failures,
        "dry_run_shrink_check": dry_run_shrink_check,
        "elapsed_seconds": elapsed,
    }

    if args.report:
        write_markdown_report(args.report, summary)

    print(json.dumps(summary, indent=2))
    shrink_ok = dry_run_shrink_check is None or bool(dry_run_shrink_check.get("verified"))
    sys.exit(0 if len(failures) == 0 and shrink_ok else 1)


if __name__ == "__main__":
    main()
