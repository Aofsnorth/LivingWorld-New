#!/usr/bin/env python3
"""Live headless Cross-Edition E2E verifier for LivingWorld-New.

Connects a Java 26.3 (Protocol 777) bot and a Bedrock 26.66 (Protocol 2225) bot
simultaneously to the same running LivingWorld instance and verifies:
  1. Simultaneous login (Java 26.3 + Bedrock 26.66)
  2. Movement + mutual visibility (Java sees Bedrock spawn/move, Bedrock sees Java spawn/move)
  3. Block break & place (bidirectional cross-edition propagation)
  4. Opening chest & furnace (container open/close & state sync)
  5. Persistence reload (graceful /stop -> world save -> restart on same world dir ->
     reconnect both bots -> verify placed blocks, chest, and furnace persist)

Usage:
  python tools/difftest/crossplay_e2e_fixture.py \
      --lw-bin .cache/tmp/W5-BEDROCK-02/livingworld.exe \
      --java-port 22500 --bedrock-port 22501 \
      --out .cache/tmp/W5-BEDROCK-02/e2e_report.json
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import struct
import subprocess
import sys
import time
from pathlib import Path

_SCRIPT_DIR = Path(__file__).resolve().parent
if str(_SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(_SCRIPT_DIR))

from bedrock_bot import (  # noqa: E402
    BEDROCK_PROTOCOL,
    BEDROCK_VERSION,
    Bedrock2666Bot,
    PK_ADD_PLAYER,
    PK_CONTAINER_CLOSE,
    PK_CONTAINER_OPEN,
    PK_INVENTORY_CONTENT,
    PK_MOVE_PLAYER,
    decode_string,
    decode_varuint32,
    decode_varuint64,
    decode_zigzag32,
)
from difftest import (  # noqa: E402
    JAVA_PROTOCOL,
    JAVA_VERSION,
    Java263Bot,
    _prepare_lw_workdir,
    _wait_for_tcp_port,
    decode_varint_from_buf,
    encode_varint,
)

# Protocol 777 (Java 26.3) Play packet IDs
CB_JAVA_CONTAINER_CLOSE = 17
CB_JAVA_ENTITY_POS_SYNC = 35
CB_JAVA_SYSTEM_CHAT = 124
SB_JAVA_CONTAINER_CLOSE = 19

# Protocol 2225 (Bedrock 26.66) Play packet IDs
PK_BEDROCK_CONTAINER_SET_DATA = 0x33
PK_BEDROCK_INVENTORY_SLOT = 0x32


class CrossplayJavaBot(Java263Bot):
    """Java 26.3 bot extended with entity movement, container close, and system chat capture."""

    def __init__(self, host: str, port: int, username: str = "JavaE2E", timeout: float = 10.0):
        super().__init__(host, port, username=username, timeout=timeout)
        self.entity_moves: dict[str, list[dict]] = {}
        self.closed_windows: list[int] = []
        self.system_chat_raw: list[str] = []

    def _handle_play_packet(self, pid: int, data: bytes):
        super()._handle_play_packet(pid, data)
        if pid == CB_JAVA_ENTITY_POS_SYNC:
            try:
                eid, pos = decode_varint_from_buf(data, 0)
                _path_type, pos = decode_varint_from_buf(data, pos)
                if pos + 33 <= len(data):
                    x, y, z, yaw, pitch, on_ground = struct.unpack_from(">dddffB", data, pos)
                    rec = {
                        "pos": [round(x, 3), round(y, 3), round(z, 3)],
                        "yaw": round(yaw, 2),
                        "pitch": round(pitch, 2),
                        "on_ground": bool(on_ground),
                    }
                    self.entity_moves.setdefault(str(eid), []).append(rec)
                    if str(eid) in self.entities:
                        self.entities[str(eid)]["pos"] = rec["pos"]
            except Exception:
                pass
        elif pid == CB_JAVA_CONTAINER_CLOSE:
            try:
                wid, _ = decode_varint_from_buf(data, 0)
                self.closed_windows.append(wid)
            except Exception:
                pass
        elif pid == CB_JAVA_SYSTEM_CHAT:
            try:
                text = data.decode("utf-8", "ignore")
                self.system_chat_raw.append(text)
            except Exception:
                pass

    def close_container(self, window_id: int):
        self.send_packet(SB_JAVA_CONTAINER_CLOSE, encode_varint(window_id))


class CrossplayBedrockBot(Bedrock2666Bot):
    """Bedrock 26.66 bot extended with AddPlayer, MovePlayer, ContainerClose, and ContainerSetData."""

    def __init__(self, host: str, port: int, username: str = "BedrockE2E", timeout: float = 5.0):
        super().__init__(host, port, username=username, timeout=timeout)
        self.remote_players: dict[str, dict] = {}
        self.player_moves: dict[str, list[dict]] = {}
        self.closed_windows: list[dict] = []
        self.container_data: list[dict] = []
        self.inventory_slot_updates: int = 0

    def _handle_game_packet(self, pid: int, body: bytes):
        super()._handle_game_packet(pid, body)
        if pid == PK_ADD_PLAYER:
            try:
                pos = 16  # 16-byte Bedrock UUID
                uname, pos = decode_string(body, pos)
                rid, pos = decode_varuint64(body, pos)
                _platform_chat_id, pos = decode_string(body, pos)
                if pos + 12 <= len(body):
                    x, y, z = struct.unpack_from("<fff", body, pos)
                    self.remote_players[str(rid)] = {
                        "username": uname,
                        "runtime_id": rid,
                        "pos": [round(x, 3), round(y, 3), round(z, 3)],
                    }
            except Exception:
                pass
        elif pid == PK_MOVE_PLAYER:
            try:
                rid, pos = decode_varuint64(body, 0)
                if pos + 26 <= len(body):
                    x, y, z, pitch, yaw, _head_yaw, mode, on_ground = struct.unpack_from("<ffffffBB", body, pos)
                    rec = {
                        "pos": [round(x, 3), round(y, 3), round(z, 3)],
                        "pitch": round(pitch, 2),
                        "yaw": round(yaw, 2),
                        "mode": mode,
                        "on_ground": bool(on_ground),
                    }
                    self.player_moves.setdefault(str(rid), []).append(rec)
                    if str(rid) in self.remote_players:
                        self.remote_players[str(rid)]["pos"] = rec["pos"]
            except Exception:
                pass
        elif pid == PK_CONTAINER_CLOSE and len(body) >= 2:
            self.closed_windows.append({
                "window_id": body[0],
                "type": body[1],
                "server_side": bool(body[2]) if len(body) >= 3 else False,
            })
        elif pid == PK_BEDROCK_CONTAINER_SET_DATA and len(body) >= 3:
            try:
                wid = body[0]
                key, pos = decode_zigzag32(body, 1)
                val, _ = decode_zigzag32(body, pos)
                self.container_data.append({"window_id": wid, "key": key, "value": val})
            except Exception:
                pass
        elif pid == PK_BEDROCK_INVENTORY_SLOT:
            self.inventory_slot_updates += 1

    def close_container(self, window_id: int, container_type: int):
        body = bytes([window_id & 0xFF, container_type & 0xFF, 0])
        self.send_game_packet(PK_CONTAINER_CLOSE, body)


def pump_both(jbot: CrossplayJavaBot, bbot: CrossplayBedrockBot, duration_sec: float = 0.6):
    """Interleave polling both bots so network ticks and cross-edition broadcasts drain smoothly."""
    deadline = time.monotonic() + duration_sec
    while time.monotonic() < deadline:
        jbot.pump(0.05)
        bbot.pump(0.05)


def wait_for_sync_probe(
    jbot: CrossplayJavaBot,
    bbot: CrossplayBedrockBot,
    token: str,
    timeout: float = 12.0,
) -> tuple[bool, float]:
    """Send a /say probe from Java and wait until the tick loop responds (absorbs synchronous SkinBridge stalls)."""
    jbot.system_chat_raw.clear()
    bbot.chat_messages.clear()
    t0 = time.monotonic()
    jbot.send_command(f"say {token}")
    deadline = t0 + timeout
    while time.monotonic() < deadline:
        jbot.pump(0.05)
        bbot.pump(0.05)
        if any(token in m for m in jbot.system_chat_raw) or any(token in m for m in bbot.chat_messages):
            return True, round(time.monotonic() - t0, 3)
    return False, round(time.monotonic() - t0, 3)


def _start_lw(lw_bin: str, work_dir: str, log_path: str, host: str, java_port: int) -> tuple[subprocess.Popen, object]:
    log_f = open(log_path, "w", encoding="utf-8", errors="replace")
    proc = subprocess.Popen(
        [os.path.abspath(lw_bin), "--no-tui"],
        cwd=work_dir,
        stdout=log_f,
        stderr=subprocess.STDOUT,
    )
    if not _wait_for_tcp_port(host, java_port, timeout=30.0):
        proc.terminate()
        log_f.close()
        raise RuntimeError(f"LivingWorld did not listen on {host}:{java_port}")
    return proc, log_f


def _stop_lw_gracefully(
    proc: subprocess.Popen,
    log_f: object,
    jbot: CrossplayJavaBot | None,
    timeout: float = 20.0,
) -> tuple[bool, int | None]:
    """Request graceful server shutdown via /stop from op Java bot so world & containers persist."""
    if jbot is not None and jbot.state == "play":
        try:
            jbot.send_command("stop")
            jbot.pump(0.4)
        except Exception:
            pass
    try:
        rc = proc.wait(timeout=timeout)
        log_f.close()
        return rc == 0, rc
    except subprocess.TimeoutExpired:
        proc.terminate()
        try:
            rc = proc.wait(timeout=5.0)
        except subprocess.TimeoutExpired:
            proc.kill()
            rc = proc.wait(timeout=5.0)
        log_f.close()
        return False, rc


def _pos_near(actual: list[float], target: tuple[float, float, float], tol: float = 0.25) -> bool:
    return (
        abs(actual[0] - target[0]) <= tol
        and abs(actual[1] - target[1]) <= tol
        and abs(actual[2] - target[2]) <= tol
    )


def run_crossplay_e2e(
    lw_bin: str,
    host: str = "127.0.0.1",
    java_port: int = 22500,
    bedrock_port: int = 22501,
    work_dir: str | None = None,
    keep_work_dir: bool = False,
) -> dict:
    created_temp = work_dir is None
    if work_dir is None:
        work_dir = _prepare_lw_workdir(
            seed=12345,
            host=host,
            lw_port=java_port,
            bedrock_port=bedrock_port,
            level_type="minecraft:flat",
            gamemode="creative",
            extra_ops=["JavaE2E", "BedrockE2E"],
        )
    else:
        os.makedirs(work_dir, exist_ok=True)
        # Write config into specified work_dir
        tmp_cfg = _prepare_lw_workdir(
            seed=12345,
            host=host,
            lw_port=java_port,
            bedrock_port=bedrock_port,
            level_type="minecraft:flat",
            gamemode="creative",
            extra_ops=["JavaE2E", "BedrockE2E"],
        )
        shutil.copytree(os.path.join(tmp_cfg, "config"), os.path.join(work_dir, "config"), dirs_exist_ok=True)
        shutil.rmtree(tmp_cfg, ignore_errors=True)

    report: dict = {
        "lw_bin": os.path.abspath(lw_bin),
        "host": host,
        "java_port": java_port,
        "bedrock_port": bedrock_port,
        "java_version": JAVA_VERSION,
        "java_protocol": JAVA_PROTOCOL,
        "bedrock_version": BEDROCK_VERSION,
        "bedrock_protocol": BEDROCK_PROTOCOL,
        "steps": {},
        "all_passed": False,
    }

    log1_path = os.path.join(work_dir, "server_run1.log")
    log2_path = os.path.join(work_dir, "server_run2.log")
    proc: subprocess.Popen | None = None
    log_f = None
    jbot: CrossplayJavaBot | None = None
    bbot: CrossplayBedrockBot | None = None

    try:
        # ------------------------------------------------------------------
        # Boot #1
        # ------------------------------------------------------------------
        proc, log_f = _start_lw(lw_bin, work_dir, log1_path, host, java_port)
        time.sleep(0.4)

        # ------------------------------------------------------------------
        # Step 1: Simultaneous login (Java 26.3 + Bedrock 26.66)
        # ------------------------------------------------------------------
        jbot = CrossplayJavaBot(host, java_port, username="JavaE2E", timeout=10.0)
        bbot = CrossplayBedrockBot(host, bedrock_port, username="BedrockE2E", timeout=5.0)
        j_ok = jbot.login()
        jbot.pump(0.5)
        b_ok = bbot.login()
        pump_both(jbot, bbot, 0.5)
        probe1_ok, probe1_sec = wait_for_sync_probe(jbot, bbot, "E2E_BOOT1_READY", timeout=12.0)

        s1_pass = bool(
            j_ok
            and b_ok
            and probe1_ok
            and jbot.state == "play"
            and jbot.disconnected_reason is None
            and jbot.chunks_received > 0
            and bbot.logged_in
            and bbot.spawned
            and bbot.disconnected_reason is None
            and bbot.chunks_received > 0
            and bbot.motd_info.get("protocol") == BEDROCK_PROTOCOL
            and bbot.motd_info.get("version") == BEDROCK_VERSION
        )
        report["steps"]["1_simultaneous_login"] = {
            "passed": s1_pass,
            "sync_probe_ok": probe1_ok,
            "sync_probe_latency_sec": probe1_sec,
            "java": {
                "login_ok": j_ok,
                "state": jbot.state,
                "player_eid": jbot.player_eid,
                "chunks_received": jbot.chunks_received,
                "disconnected_reason": jbot.disconnected_reason,
            },
            "bedrock": {
                "login_ok": b_ok,
                "spawned": bbot.spawned,
                "runtime_id": bbot.runtime_id,
                "chunks_received": bbot.chunks_received,
                "motd": bbot.motd_info,
                "disconnected_reason": bbot.disconnected_reason,
            },
        }

        # ------------------------------------------------------------------
        # Step 2: Movement + mutual visibility
        # ------------------------------------------------------------------
        jbot.move_to(4.5, 64.0, 4.5, on_ground=True)
        bbot.move_to(2.5, 64.0, 4.5)
        pump_both(jbot, bbot, 0.8)

        # Second movement step to verify live delta/sync updates
        jbot.move_to(6.5, 64.0, 4.5, on_ground=True)
        bbot.move_to(2.5, 64.0, 7.5)
        pump_both(jbot, bbot, 0.8)

        # Check Java saw Bedrock spawn (AddEntity) and move (EntityPositionSync)
        bedrock_eid_str = str(bbot.runtime_id)
        java_saw_bedrock_spawn = bedrock_eid_str in jbot.entities
        java_bedrock_moves = jbot.entity_moves.get(bedrock_eid_str, [])
        java_saw_bedrock_move = any(
            _pos_near(m["pos"], (2.5, 64.0, 7.5), tol=0.3)
            or _pos_near(m["pos"], (2.5, 64.0 - 1.62, 7.5), tol=0.3)
            for m in java_bedrock_moves
        )

        # Check Bedrock saw Java spawn (AddPlayer) and move (MovePlayer)
        java_eid_str = str(jbot.player_eid)
        bedrock_saw_java_spawn = (
            java_eid_str in bbot.remote_players
            and bbot.remote_players[java_eid_str].get("username") == "JavaE2E"
        )
        bedrock_java_moves = bbot.player_moves.get(java_eid_str, [])
        bedrock_saw_java_move = any(
            _pos_near(m["pos"], (6.5, 64.0 + 1.62, 4.5), tol=0.3)
            or _pos_near(m["pos"], (6.5, 64.0, 4.5), tol=0.3)
            for m in bedrock_java_moves
        )

        s2_pass = bool(
            java_saw_bedrock_spawn
            and java_saw_bedrock_move
            and bedrock_saw_java_spawn
            and bedrock_saw_java_move
        )
        report["steps"]["2_movement_mutual_visibility"] = {
            "passed": s2_pass,
            "java_saw_bedrock_spawn": java_saw_bedrock_spawn,
            "java_saw_bedrock_move": java_saw_bedrock_move,
            "java_entities": jbot.entities,
            "java_bedrock_move_count": len(java_bedrock_moves),
            "java_bedrock_last_move": java_bedrock_moves[-1] if java_bedrock_moves else None,
            "bedrock_saw_java_spawn": bedrock_saw_java_spawn,
            "bedrock_saw_java_move": bedrock_saw_java_move,
            "bedrock_remote_players": bbot.remote_players,
            "bedrock_java_move_count": len(bedrock_java_moves),
            "bedrock_java_last_move": bedrock_java_moves[-1] if bedrock_java_moves else None,
        }

        # ------------------------------------------------------------------
        # Step 3: Block break & place (cross-edition propagation)
        # ------------------------------------------------------------------
        # Move both players near (5, 64, 4) and clear test area
        jbot.move_to(4.5, 64.0, 4.5, on_ground=True)
        bbot.move_to(4.5, 64.0, 6.5)
        jbot.send_command("setblock 5 64 4 minecraft:air")
        jbot.send_command("setblock 6 64 4 minecraft:air")
        jbot.send_command("setblock 5 63 4 minecraft:stone")
        jbot.send_command("setblock 6 63 4 minecraft:stone")
        jbot.send_command("give JavaE2E cobblestone 16")
        jbot.send_command("give BedrockE2E cobblestone 16")
        pump_both(jbot, bbot, 0.7)

        jbot.block_updates.clear()
        bbot.block_updates.clear()

        # 3a. Java places cobblestone at (5, 64, 4) by clicking top of (5, 63, 4)
        jbot.select_hotbar_slot(0)
        jbot.place_or_interact(5, 63, 4, face=1, hand=0, seq=1)
        pump_both(jbot, bbot, 0.6)
        j_placed_5 = jbot.block_updates.get("5,64,4")
        b_saw_j_place_5 = bbot.block_updates.get("5,64,4")

        # 3b. Bedrock breaks (5, 64, 4)
        jbot.block_updates.clear()
        bbot.block_updates.clear()
        bbot.dig_block(5, 64, 4, face=1, slot=0)
        pump_both(jbot, bbot, 0.6)
        j_saw_b_break_5 = jbot.block_updates.get("5,64,4")
        b_broke_5 = bbot.block_updates.get("5,64,4")

        # 3c. Bedrock places cobblestone at (6, 64, 4) by clicking top of (6, 63, 4)
        jbot.block_updates.clear()
        bbot.block_updates.clear()
        bbot.place_or_interact(6, 63, 4, face=1, slot=0)
        pump_both(jbot, bbot, 0.6)
        j_saw_b_place_6 = jbot.block_updates.get("6,64,4")
        b_placed_6 = bbot.block_updates.get("6,64,4")

        # 3d. Java breaks (6, 64, 4)
        jbot.block_updates.clear()
        bbot.block_updates.clear()
        jbot.dig_block(6, 64, 4, status=0, face=1, seq=2)
        jbot.dig_block(6, 64, 4, status=2, face=1, seq=3)
        pump_both(jbot, bbot, 0.6)
        j_broke_6 = jbot.block_updates.get("6,64,4")
        b_saw_j_break_6 = bbot.block_updates.get("6,64,4")

        # Re-place persistent marker blocks for Step 5: Java at (5,64,4), Bedrock at (6,64,4)
        jbot.select_hotbar_slot(0)
        jbot.place_or_interact(5, 63, 4, face=1, hand=0, seq=4)
        bbot.place_or_interact(6, 63, 4, face=1, slot=0)
        pump_both(jbot, bbot, 0.6)

        s3_pass = bool(
            (j_placed_5 is not None and j_placed_5 > 0)
            and (b_saw_j_place_5 is not None)
            and (j_saw_b_break_5 == 0)
            and (b_broke_5 is not None and b_broke_5 != b_saw_j_place_5)
            and (j_saw_b_place_6 is not None and j_saw_b_place_6 > 0)
            and (b_placed_6 is not None)
            and (j_broke_6 == 0)
            and (b_saw_j_break_6 is not None and b_saw_j_break_6 != b_placed_6)
            and (len(bbot.animate_decode_errors) == 0)
            and (len(bbot.animate_packets) >= 1)
            and (len(bbot.cereal_decode_errors) == 0)
        )
        report["steps"]["3_block_break_place_crossplay"] = {
            "passed": s3_pass,
            "java_place_5_64_4": {"java_state": j_placed_5, "bedrock_rid": b_saw_j_place_5},
            "bedrock_break_5_64_4": {"java_state": j_saw_b_break_5, "bedrock_rid": b_broke_5},
            "bedrock_place_6_64_4": {"java_state": j_saw_b_place_6, "bedrock_rid": b_placed_6},
            "java_break_6_64_4": {"java_state": j_broke_6, "bedrock_rid": b_saw_j_break_6},
            "bedrock_animate_packets": len(bbot.animate_packets),
            "bedrock_animate_decode_errors": list(bbot.animate_decode_errors),
            "bedrock_cereal_decode_errors": list(bbot.cereal_decode_errors),
        }

        # ------------------------------------------------------------------
        # Step 4: Opening chest & furnace (container open/close & state sync)
        # ------------------------------------------------------------------
        jbot.send_command("setblock 4 64 5 minecraft:chest")
        jbot.send_command("setblock 5 64 5 minecraft:furnace")
        pump_both(jbot, bbot, 0.6)

        jbot.open_windows.clear()
        jbot.containers.clear()
        jbot.closed_windows.clear()
        bbot.open_windows.clear()
        bbot.containers.clear()
        bbot.closed_windows.clear()
        bbot.container_data.clear()

        # 4a. Chest open on Java + Bedrock
        jbot.place_or_interact(4, 64, 5, face=1, hand=0, seq=5)
        pump_both(jbot, bbot, 0.5)
        j_chest_open = list(jbot.open_windows)
        j_chest_content = dict(jbot.containers)

        bbot.place_or_interact(4, 64, 5, face=1, slot=0)
        pump_both(jbot, bbot, 0.5)
        b_chest_open = list(bbot.open_windows)
        b_chest_content = dict(bbot.containers)

        # Close chest on both editions
        if j_chest_open:
            jbot.close_container(j_chest_open[-1]["window_id"])
        if b_chest_open:
            bbot.close_container(b_chest_open[-1]["window_id"], b_chest_open[-1]["type"])
        pump_both(jbot, bbot, 0.4)
        b_chest_closed = list(bbot.closed_windows)

        # 4b. Furnace open on Java + Bedrock
        jbot.open_windows.clear()
        jbot.containers.clear()
        bbot.open_windows.clear()
        bbot.containers.clear()
        bbot.closed_windows.clear()
        bbot.container_data.clear()

        jbot.place_or_interact(5, 64, 5, face=1, hand=0, seq=6)
        pump_both(jbot, bbot, 0.5)
        j_furnace_open = list(jbot.open_windows)
        j_furnace_content = dict(jbot.containers)

        bbot.place_or_interact(5, 64, 5, face=1, slot=0)
        pump_both(jbot, bbot, 0.5)
        b_furnace_open = list(bbot.open_windows)
        b_furnace_content = dict(bbot.containers)
        b_furnace_data = list(bbot.container_data)

        if j_furnace_open:
            jbot.close_container(j_furnace_open[-1]["window_id"])
        if b_furnace_open:
            bbot.close_container(b_furnace_open[-1]["window_id"], b_furnace_open[-1]["type"])
        pump_both(jbot, bbot, 0.4)
        b_furnace_closed = list(bbot.closed_windows)

        s4_pass = bool(
            len(j_chest_open) >= 1
            and len(j_chest_content) >= 1
            and any(w.get("type") == 0 for w in b_chest_open)
            and len(b_chest_content) >= 1
            and len(b_chest_closed) >= 1
            and len(j_furnace_open) >= 1
            and len(j_furnace_content) >= 1
            and any(w.get("type") == 2 for w in b_furnace_open)
            and len(b_furnace_content) >= 1
            and len(b_furnace_data) >= 3
            and len(b_furnace_closed) >= 1
        )
        report["steps"]["4_chest_furnace_containers"] = {
            "passed": s4_pass,
            "chest": {
                "java_open": j_chest_open,
                "java_content_slots": j_chest_content,
                "bedrock_open": b_chest_open,
                "bedrock_content_slots": b_chest_content,
                "bedrock_close_ack": b_chest_closed,
            },
            "furnace": {
                "java_open": j_furnace_open,
                "java_content_slots": j_furnace_content,
                "bedrock_open": b_furnace_open,
                "bedrock_content_slots": b_furnace_content,
                "bedrock_set_data": b_furnace_data,
                "bedrock_close_ack": b_furnace_closed,
            },
        }

        # ------------------------------------------------------------------
        # Step 5: Persistence reload (graceful stop -> restart -> reconnect)
        # ------------------------------------------------------------------
        graceful_ok, exit_code_1 = _stop_lw_gracefully(proc, log_f, jbot)
        proc = None
        log_f = None
        jbot.close()
        bbot.close()
        jbot = None
        bbot = None

        log1_text = Path(log1_path).read_text(encoding="utf-8", errors="replace") if os.path.isfile(log1_path) else ""
        saved_chunks_logged = "Shutdown complete (saved " in log1_text
        world_files = sorted(
            str(p.relative_to(work_dir))
            for p in Path(work_dir, "worlds").rglob("*")
            if p.is_file()
        ) if os.path.isdir(os.path.join(work_dir, "worlds")) else []

        # Restart server on the exact same world directory
        time.sleep(0.5)
        proc, log_f = _start_lw(lw_bin, work_dir, log2_path, host, java_port)
        time.sleep(0.4)

        jbot = CrossplayJavaBot(host, java_port, username="JavaE2E", timeout=10.0)
        bbot = CrossplayBedrockBot(host, bedrock_port, username="BedrockE2E", timeout=5.0)
        j2_ok = jbot.login()
        jbot.pump(0.5)
        b2_ok = bbot.login()
        pump_both(jbot, bbot, 0.5)
        probe2_ok, probe2_sec = wait_for_sync_probe(jbot, bbot, "E2E_BOOT2_READY", timeout=12.0)

        jbot.move_to(4.5, 64.0, 4.5, on_ground=True)
        bbot.move_to(4.5, 64.0, 6.5)
        pump_both(jbot, bbot, 0.5)

        # Verify persisted blocks via /execute if block ... run say <TOKEN>
        jbot.system_chat_raw.clear()
        bbot.chat_messages.clear()
        jbot.send_command("execute if block 5 64 4 minecraft:cobblestone run say PERSIST_COBBLE_5_OK")
        jbot.send_command("execute if block 6 64 4 minecraft:cobblestone run say PERSIST_COBBLE_6_OK")
        jbot.send_command("execute if block 4 64 5 minecraft:chest run say PERSIST_CHEST_OK")
        jbot.send_command("execute if block 5 64 5 minecraft:furnace run say PERSIST_FURNACE_OK")
        pump_both(jbot, bbot, 0.8)

        all_chat = "\n".join(jbot.system_chat_raw + bbot.chat_messages)
        persist_cobble_5 = "PERSIST_COBBLE_5_OK" in all_chat
        persist_cobble_6 = "PERSIST_COBBLE_6_OK" in all_chat
        persist_chest_block = "PERSIST_CHEST_OK" in all_chat
        persist_furnace_block = "PERSIST_FURNACE_OK" in all_chat

        # Also re-open persisted chest & furnace on both editions
        jbot.open_windows.clear()
        jbot.containers.clear()
        bbot.open_windows.clear()
        bbot.containers.clear()

        jbot.place_or_interact(4, 64, 5, face=1, hand=0, seq=1)
        bbot.place_or_interact(4, 64, 5, face=1, slot=0)
        pump_both(jbot, bbot, 0.5)
        reopen_j_chest = list(jbot.open_windows)
        reopen_b_chest = list(bbot.open_windows)

        if reopen_j_chest:
            jbot.close_container(reopen_j_chest[-1]["window_id"])
        if reopen_b_chest:
            bbot.close_container(reopen_b_chest[-1]["window_id"], reopen_b_chest[-1]["type"])
        pump_both(jbot, bbot, 0.3)

        jbot.open_windows.clear()
        bbot.open_windows.clear()
        jbot.place_or_interact(5, 64, 5, face=1, hand=0, seq=2)
        bbot.place_or_interact(5, 64, 5, face=1, slot=0)
        pump_both(jbot, bbot, 0.5)
        reopen_j_furnace = list(jbot.open_windows)
        reopen_b_furnace = list(bbot.open_windows)

        s5_pass = bool(
            graceful_ok
            and saved_chunks_logged
            and len(world_files) > 0
            and j2_ok
            and b2_ok
            and persist_cobble_5
            and persist_cobble_6
            and persist_chest_block
            and persist_furnace_block
            and len(reopen_j_chest) >= 1
            and any(w.get("type") == 0 for w in reopen_b_chest)
            and len(reopen_j_furnace) >= 1
            and any(w.get("type") == 2 for w in reopen_b_furnace)
        )
        report["steps"]["5_persistence_reload"] = {
            "passed": s5_pass,
            "graceful_stop_ok": graceful_ok,
            "exit_code_run1": exit_code_1,
            "saved_chunks_logged": saved_chunks_logged,
            "world_files": world_files,
            "reconnect_java_ok": j2_ok,
            "reconnect_bedrock_ok": b2_ok,
            "reconnect_sync_probe_ok": probe2_ok,
            "reconnect_sync_probe_latency_sec": probe2_sec,
            "persist_cobble_5_64_4": persist_cobble_5,
            "persist_cobble_6_64_4": persist_cobble_6,
            "persist_chest_4_64_5": persist_chest_block,
            "persist_furnace_5_64_5": persist_furnace_block,
            "reopen_chest_java": reopen_j_chest,
            "reopen_chest_bedrock": reopen_b_chest,
            "reopen_furnace_java": reopen_j_furnace,
            "reopen_furnace_bedrock": reopen_b_furnace,
        }

        # Clean shutdown of run #2
        _stop_lw_gracefully(proc, log_f, jbot)
        proc = None
        log_f = None

        report["all_passed"] = all(step["passed"] for step in report["steps"].values())
        return report
    finally:
        if jbot is not None:
            jbot.close()
        if bbot is not None:
            bbot.close()
        if proc is not None and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5.0)
            except subprocess.TimeoutExpired:
                proc.kill()
        if log_f is not None:
            try:
                log_f.close()
            except Exception:
                pass
        if created_temp and not keep_work_dir:
            shutil.rmtree(work_dir, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser(description="LivingWorld-New Live Headless Cross-Edition E2E Verifier")
    ap.add_argument("--lw-bin", required=True, help="Path to livingworld.exe")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--java-port", type=int, default=22500)
    ap.add_argument("--bedrock-port", type=int, default=22501)
    ap.add_argument("--work-dir", default="", help="Optional server working dir (default: temp dir)")
    ap.add_argument("--keep-work-dir", action="store_true", help="Keep working dir after run")
    ap.add_argument("--out", default="", help="Optional JSON report output path")
    args = ap.parse_args()

    report = run_crossplay_e2e(
        lw_bin=args.lw_bin,
        host=args.host,
        java_port=args.java_port,
        bedrock_port=args.bedrock_port,
        work_dir=args.work_dir or None,
        keep_work_dir=args.keep_work_dir,
    )
    if args.out:
        os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(report, f, indent=2)
    print(json.dumps(report, indent=2))
    sys.exit(0 if report.get("all_passed") else 1)


if __name__ == "__main__":
    main()
