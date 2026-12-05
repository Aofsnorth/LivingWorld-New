#!/usr/bin/env python3
"""Physical two-player Java 26.3 Death-to-Respawn Lifecycle differential fixture.

Runs a lethal 25.0m physical fall onto stone near spawn for victim (DiffBot)
observed by a second connected player (DiffObs), waits 25 ticks for death poof
(ENTITY_EVENT 60) and observer remove_entities to complete, then sends
SB_PLAY_CLIENT_COMMAND (packet 12, action=0 Perform Respawn) from DiffBot and
captures 20 post-respawn ticks for both owner (DiffBot) and observer (DiffObs).

Usage:
  python -B tools/difftest/respawn_lifecycle_fixture.py --agent .cache/java-tick-agent/tick-agent.jar --port 25685 --out-dir .cache/respawn-lifecycle-oracle
  python -B tools/difftest/respawn_lifecycle_fixture.py --binary livingworld.exe --port 25686 --out-dir .cache/respawn-lifecycle-candidate-before
  python -B tools/difftest/respawn_lifecycle_fixture.py --compare .cache/respawn-lifecycle-oracle .cache/respawn-lifecycle-candidate-before
"""
import argparse
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import time
import uuid as uuid_mod

from contact_motion import varint
from contact_motion_fixture import (
    CaptureBot,
    TraceTail,
    drain,
    next_boundary,
    packet_ids,
)
from difftest import (
    DEFAULT_ORACLE_JAR,
    JavaOracleServer,
    _prepare_lw_workdir,
    _wait_for_tcp_port,
)
from fatal_fall_fixture import (
    POSE_NAMES,
    decode_damage_event,
    decode_entity_event,
    decode_hurt_animation,
    decode_player_combat_kill,
    decode_remove_entities,
    decode_set_entity_data,
    decode_set_entity_motion,
    decode_set_health,
    decode_sound,
    decode_system_chat,
    fall_trajectory,
    load_registries,
)

CASE_NAME = "death_to_respawn"
VICTIM = "DiffBot"
OBSERVER = "DiffObs"
DROP_HEIGHT = 25.0
POST_RESPAWN_TICKS = 20

# Verified from .cache/mc-26.3/generated/reports/packets.json (Protocol 777)
SB_PLAY_CLIENT_COMMAND = 12
SB_PLAY_CLIENT_TICK_END = 13
SB_PLAY_MOVE_PLAYER_POS = 30

# Packets whose payloads are large/noisy and omitted from hex storage (names still tracked)
OMIT_PAYLOAD_PACKETS = {
    "minecraft:level_chunk_with_light",
    "minecraft:light_update",
    "minecraft:forget_level_chunk",
    "minecraft:chunk_batch_start",
    "minecraft:chunk_batch_finished",
    "minecraft:keep_alive",
    "minecraft:ping",
    "minecraft:bundle_delimiter",
    "minecraft:update_recipes",
    "minecraft:recipe_book_add",
    "minecraft:recipe_book_settings",
    "minecraft:update_advancements",
}

# Key lifecycle packets for structured decoding & timeline comparison
LIFECYCLE_PACKETS = {
    "minecraft:respawn",
    "minecraft:change_difficulty",
    "minecraft:player_abilities",
    "minecraft:game_event",
    "minecraft:set_default_spawn_position",
    "minecraft:set_chunk_cache_center",
    "minecraft:player_position",
    "minecraft:set_health",
    "minecraft:set_experience",
    "minecraft:set_held_slot",
    "minecraft:set_entity_data",
    "minecraft:entity_event",
    "minecraft:add_entity",
    "minecraft:remove_entities",
    "minecraft:set_equipment",
    "minecraft:rotate_head",
    "minecraft:update_attributes",
    "minecraft:player_combat_enter",
    "minecraft:player_combat_kill",
    "minecraft:damage_event",
    "minecraft:hurt_animation",
    "minecraft:set_entity_motion",
    "minecraft:system_chat",
    "minecraft:player_info_update",
    "minecraft:player_info_remove",
    "minecraft:container_set_content",
    "minecraft:set_time",
    "minecraft:move_entity_pos",
    "minecraft:move_entity_pos_rot",
    "minecraft:move_entity_rot",
    "minecraft:entity_position_sync",
    "minecraft:teleport_entity",
    "minecraft:sound",
    "minecraft:sound_entity",
}


class PlayerTraceTail(TraceTail):
    """TraceTail parameterized by player names instead of hardcoded POSITIONS."""

    def __init__(self, path, players, candidate=False):
        super().__init__(path, candidate=candidate)
        self.players = set(players)
        self.buf = b""

    def poll(self):
        if not self.path.exists():
            return
        with self.path.open("rb") as f:
            f.seek(self.offset)
            chunk = f.read()
            self.offset = f.tell()
        if not chunk:
            return
        self.buf += chunk
        while b"\n" in self.buf:
            raw, self.buf = self.buf.split(b"\n", 1)
            line = raw.decode("utf-8", errors="replace").strip()
            if not self.candidate and line in ("READY", "PLAYER_READY"):
                self.ready.add(line)
            if self.candidate:
                if not line.startswith("LW_DAMAGE_STATE "):
                    continue
                data = dict(part.split("=", 1) for part in line.removeprefix("LW_DAMAGE_STATE ").split())
                tick, name, phase = (data.pop(k) for k in ("tick", "player", "phase"))
                if phase not in ("environment:before", "environment:after"):
                    continue
                required = ("entity", "health", "air", "pos", "push")
            else:
                if not line.startswith("STATE\t"):
                    continue
                _, tick, name, phase, details = line.split("\t", 4)
                data = dict(part.split("=", 1) for part in details.split(";"))
                required = ("entity", "health", "inLava", "pos", "motion")
            if name not in self.players:
                continue
            for key in required:
                if key not in data:
                    raise ValueError(f"Missing actual state field {key}")
            tick = int(tick)
            self.states.append({"tick": tick, "name": name, "phase": phase, **data})
            if phase == self.phase + ":after":
                roles = self.complete.setdefault(tick, {})
                if name in roles:
                    raise RuntimeError(f"Duplicate {name} {phase} at tick {tick}")
                roles[name] = time.perf_counter_ns()

    def boundaries(self, after=-1):
        self.poll()
        return sorted(t for t, roles in self.complete.items()
                      if t > after and set(roles) == self.players)


class RespawnCaptureBot(CaptureBot):
    """CaptureBot recording all play packets (omitting bulky chunk hex) and tracking respawn."""

    def __init__(self, port, username, names, record, candidate=False):
        super().__init__(port, username, names, record, candidate=candidate)
        self.respawn_packets_seen = 0
        self.position_updates_after_respawn = 0
        self._watching_respawn = False

    def _handle_play_packet(self, pid, data):
        name = self.names.get(pid, f"unknown:{pid}")
        payload_hex = "" if name in OMIT_PAYLOAD_PACKETS else data.hex()
        row = {
            "ns": time.perf_counter_ns(),
            "packet": name,
            "id": pid,
            "size": len(data),
            "payload": payload_hex,
        }
        if name == "minecraft:level_chunk_with_light":
            row["chunk"] = list(struct.unpack_from(">ii", data))
        self.record["received"].append(row)
        if name == "minecraft:respawn":
            self.respawn_packets_seen += 1
        elif name == "minecraft:player_position" and self._watching_respawn:
            self.position_updates_after_respawn += 1
        # Delegate to Java263Bot (grandparent) to avoid duplicate append in CaptureBot.
        super(CaptureBot, self)._handle_play_packet(pid, data)


def setup_commands(drop_height, candidate):
    start_y = 100.0 + drop_height
    cmds = [
        (VICTIM, "gamerule " + ("doMobSpawning" if candidate else "spawn_mobs") + " false"),
        (VICTIM, "gamerule natural_health_regeneration false"),
        (VICTIM, "gamerule " + ("spawnRadius" if candidate else "respawn_radius") + " 0"),
        (VICTIM, "gamerule " + ("randomTickSpeed" if candidate else "random_tick_speed") + " 0"),
        (VICTIM, f"gamemode creative {VICTIM}"),
        (OBSERVER, f"gamemode creative {OBSERVER}"),
        (VICTIM, "setblock 0 98 0 minecraft:stone"),
        (VICTIM, "setblock 0 99 0 minecraft:stone"),
        (VICTIM, "setblock 2 99 0 minecraft:stone"),
    ]
    for y in range(100, int(start_y) + 4):
        cmds.append((VICTIM, f"setblock 0 {y} 0 minecraft:air"))
    cmds.extend(
        [
            (VICTIM, "setblock 2 100 0 minecraft:air"),
            (VICTIM, "setblock 2 101 0 minecraft:air"),
            (OBSERVER, f"tp {OBSERVER} 2.5 100 0.5"),
            (VICTIM, f"tp {VICTIM} 0.5 {start_y:.1f} 0.5"),
            (VICTIM, f"gamemode survival {VICTIM}"),
        ]
    )
    return cmds


def _read_string(raw, off):
    slen, off = varint(raw, off)
    s = raw[off : off + slen].decode("utf-8", errors="replace")
    return s, off + slen


def decode_respawn(payload_hex):
    """Decode Java 26.3 ClientboundRespawnPacket (ID 84)."""
    raw = bytes.fromhex(payload_hex)
    res = {"raw_hex": payload_hex, "size": len(raw)}
    try:
        dim_type_id, off = varint(raw, 0)
        dim_name, off = _read_string(raw, off)
        (hashed_seed,) = struct.unpack_from(">q", raw, off)
        off += 8
        gamemode, off = varint(raw, off)
        prev_gamemode_opt, off = varint(raw, off)
        is_debug = bool(raw[off])
        off += 1
        is_flat = bool(raw[off])
        off += 1
        has_death_loc = bool(raw[off])
        off += 1
        death_location = None
        if has_death_loc:
            death_dim, off = _read_string(raw, off)
            (packed_pos,) = struct.unpack_from(">Q", raw, off)
            off += 8
            dx = packed_pos >> 38
            dz = (packed_pos >> 12) & 0x3FFFFFF
            dy = packed_pos & 0xFFF
            if dx >= (1 << 25):
                dx -= 1 << 26
            if dz >= (1 << 25):
                dz -= 1 << 26
            if dy >= (1 << 11):
                dy -= 1 << 12
            death_location = {"dimension": death_dim, "pos": [dx, dy, dz]}
        portal_cooldown, off = varint(raw, off)
        sea_level, off = varint(raw, off)
        data_kept = raw[off] if off < len(raw) else None
        if off < len(raw):
            off += 1
        res.update(
            {
                "dimension_type_id": dim_type_id,
                "dimension_name": dim_name,
                "hashed_seed": hashed_seed,
                "gamemode": gamemode,
                "previous_gamemode_opt": prev_gamemode_opt,
                "is_debug": is_debug,
                "is_flat": is_flat,
                "has_death_location": has_death_loc,
                "death_location": death_location,
                "portal_cooldown": portal_cooldown,
                "sea_level": sea_level,
                "data_kept": data_kept,
                "trailing_bytes": len(raw) - off,
            }
        )
    except Exception as exc:
        res["parse_error"] = str(exc)
    return res


def decode_player_position(payload_hex):
    raw = bytes.fromhex(payload_hex)
    res = {"raw_hex": payload_hex}
    try:
        tid, off = varint(raw, 0)
        x, y, z, vx, vy, vz, yrot, xrot = struct.unpack_from(">ddddddff", raw, off)
        off += 56
        rel_flags = struct.unpack_from(">i", raw, off)[0] if off + 4 <= len(raw) else None
        res.update(
            {
                "teleport_id": tid,
                "pos": [round(x, 4), round(y, 4), round(z, 4)],
                "vel": [round(vx, 4), round(vy, 4), round(vz, 4)],
                "yaw": round(yrot, 4),
                "pitch": round(xrot, 4),
                "relative_flags": rel_flags,
            }
        )
    except Exception as exc:
        res["parse_error"] = str(exc)
    return res


def decode_player_abilities(payload_hex):
    raw = bytes.fromhex(payload_hex)
    flags = raw[0]
    fly_speed, walk_speed = struct.unpack_from(">ff", raw, 1)
    return {
        "flags": flags,
        "invulnerable": bool(flags & 0x01),
        "flying": bool(flags & 0x02),
        "allow_flying": bool(flags & 0x04),
        "instabuild": bool(flags & 0x08),
        "flying_speed": round(fly_speed, 4),
        "walking_speed": round(walk_speed, 4),
    }


def decode_set_experience(payload_hex):
    raw = bytes.fromhex(payload_hex)
    (progress,) = struct.unpack_from(">f", raw, 0)
    level, off = varint(raw, 4)
    total_xp, _ = varint(raw, off)
    return {
        "progress": round(progress, 4),
        "level": level,
        "total_xp": total_xp,
    }


def decode_add_entity(payload_hex):
    raw = bytes.fromhex(payload_hex)
    res = {"raw_hex": payload_hex}
    try:
        eid, off = varint(raw, 0)
        ent_uuid = str(uuid_mod.UUID(bytes=raw[off : off + 16]))
        off += 16
        etype, off = varint(raw, off)
        x, y, z = struct.unpack_from(">ddd", raw, off)
        res.update(
            {
                "entity_id": eid,
                "uuid": ent_uuid,
                "entity_type": etype,
                "pos": [round(x, 4), round(y, 4), round(z, 4)],
            }
        )
    except Exception as exc:
        res["parse_error"] = str(exc)
    return res


def decode_set_equipment(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    first_slot = raw[off] & 0x7F if off < len(raw) else None
    return {
        "entity_id": eid,
        "first_slot": first_slot,
        "size": len(raw),
        "raw_hex": payload_hex,
    }


def decode_rotate_head(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    yaw_byte = struct.unpack_from(">b", raw, off)[0] if off < len(raw) else 0
    return {
        "entity_id": eid,
        "yaw_byte": yaw_byte,
        "yaw_deg": round(yaw_byte * 360.0 / 256.0, 2),
    }


def decode_game_event(payload_hex):
    raw = bytes.fromhex(payload_hex)
    ev = raw[0]
    (param,) = struct.unpack_from(">f", raw, 1)
    return {"event": ev, "param": round(param, 4)}


def decode_change_difficulty(payload_hex):
    raw = bytes.fromhex(payload_hex)
    return {"difficulty": raw[0], "locked": bool(raw[1]) if len(raw) > 1 else None}


def decode_set_chunk_cache_center(payload_hex):
    raw = bytes.fromhex(payload_hex)
    cx, off = varint(raw, 0)
    cz, _ = varint(raw, off)
    return {"cx": cx, "cz": cz}


def decode_set_held_slot(payload_hex):
    raw = bytes.fromhex(payload_hex)
    slot, _ = varint(raw, 0)
    return {"slot": slot}


def decode_update_attributes(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    count, _ = varint(raw, off)
    return {"entity_id": eid, "attribute_count": count, "size": len(raw)}


def decode_entity_pos_packet(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, _ = varint(raw, 0)
    return {"entity_id": eid, "size": len(raw)}


def decode_phase_packets(raw_received, victim_eid, sound_names, damage_names, include_all_order=True):
    """Decode key lifecycle packets from a slice of received records."""
    buckets = {
        "respawn": [],
        "change_difficulty": [],
        "player_abilities": [],
        "game_event": [],
        "set_default_spawn_position": [],
        "set_chunk_cache_center": [],
        "player_position": [],
        "set_health": [],
        "set_experience": [],
        "set_held_slot": [],
        "set_entity_data": [],
        "entity_event": [],
        "add_entity": [],
        "remove_entities": [],
        "set_equipment": [],
        "rotate_head": [],
        "update_attributes": [],
        "damage_event": [],
        "hurt_animation": [],
        "player_combat_kill": [],
        "set_entity_motion": [],
        "system_chat": [],
        "sound": [],
    }
    timeline = []
    all_packet_names = []

    for p in raw_received:
        pname = p["packet"]
        payload = p["payload"]
        if include_all_order and pname not in OMIT_PAYLOAD_PACKETS:
            all_packet_names.append(pname)

        if pname == "minecraft:respawn":
            d = decode_respawn(payload)
            buckets["respawn"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:change_difficulty":
            d = decode_change_difficulty(payload)
            buckets["change_difficulty"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:player_abilities":
            d = decode_player_abilities(payload)
            buckets["player_abilities"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:game_event":
            d = decode_game_event(payload)
            buckets["game_event"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_default_spawn_position":
            d = {"size": p["size"], "raw_hex": payload}
            buckets["set_default_spawn_position"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_chunk_cache_center":
            d = decode_set_chunk_cache_center(payload)
            buckets["set_chunk_cache_center"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:player_position":
            d = decode_player_position(payload)
            buckets["player_position"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_health":
            d = decode_set_health(payload)
            buckets["set_health"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_experience":
            d = decode_set_experience(payload)
            buckets["set_experience"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_held_slot":
            d = decode_set_held_slot(payload)
            buckets["set_held_slot"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_entity_data":
            d = decode_set_entity_data(payload)
            if d["entity_id"] == victim_eid:
                buckets["set_entity_data"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:entity_event":
            d = decode_entity_event(payload)
            if d["entity_id"] == victim_eid:
                buckets["entity_event"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:add_entity":
            d = decode_add_entity(payload)
            if d.get("entity_id") == victim_eid or d.get("entity_type") == 159:
                buckets["add_entity"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:remove_entities":
            d = decode_remove_entities(payload)
            if victim_eid in d["entity_ids"]:
                buckets["remove_entities"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_equipment":
            d = decode_set_equipment(payload)
            if d["entity_id"] == victim_eid:
                buckets["set_equipment"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:rotate_head":
            d = decode_rotate_head(payload)
            if d["entity_id"] == victim_eid:
                buckets["rotate_head"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:update_attributes":
            d = decode_update_attributes(payload)
            if d["entity_id"] == victim_eid:
                buckets["update_attributes"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:damage_event":
            d = decode_damage_event(payload, damage_names)
            if d["entity_id"] == victim_eid:
                buckets["damage_event"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:hurt_animation":
            d = decode_hurt_animation(payload)
            if d["entity_id"] == victim_eid:
                buckets["hurt_animation"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:player_combat_kill":
            d = decode_player_combat_kill(payload)
            buckets["player_combat_kill"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_entity_motion":
            d = decode_set_entity_motion(payload)
            if d["entity_id"] == victim_eid:
                buckets["set_entity_motion"].append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:system_chat":
            d = decode_system_chat(payload)
            buckets["system_chat"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:sound":
            d = decode_sound(payload, sound_names)
            buckets["sound"].append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname in (
            "minecraft:move_entity_pos",
            "minecraft:move_entity_pos_rot",
            "minecraft:move_entity_rot",
            "minecraft:entity_position_sync",
            "minecraft:teleport_entity",
        ):
            d = decode_entity_pos_packet(payload)
            if d["entity_id"] == victim_eid:
                timeline.append({"packet": pname, "data": d})
        elif pname in (
            "minecraft:player_info_update",
            "minecraft:player_info_remove",
            "minecraft:container_set_content",
            "minecraft:set_time",
            "minecraft:initialize_border",
        ):
            timeline.append({"packet": pname, "data": {"size": p["size"]}})

    buckets["timeline"] = timeline
    buckets["all_non_chunk_packets"] = all_packet_names
    return buckets


def sync_live_boundary(tail, bots, timeout=10.0):
    """Advance past any buffered trace backlog and lock onto a fresh single-tick boundary."""
    deadline = time.perf_counter() + timeout
    prev = None
    while time.perf_counter() < deadline:
        ticks = tail.boundaries(-1 if prev is None else prev)
        if ticks:
            if prev is not None and ticks == [prev + 1]:
                tick = ticks[-1]
                return tick, max(tail.complete[tick].values())
            prev = ticks[-1]
        drain(bots, 0.003)
    raise RuntimeError(f"No live single-tick player {tail.phase} boundary")


def run_case(out_dir, port, agent=None, binary=None):
    candidate = binary is not None
    case_dir = out_dir / CASE_NAME
    if case_dir.exists():
        shutil.rmtree(case_dir)
    case_dir.mkdir(parents=True)
    trace_path = case_dir / "trace.log"
    names = packet_ids()
    sound_names, damage_names = load_registries()
    death_steps = fall_trajectory(DROP_HEIGHT)

    oracle = proc = None
    workdir = log_file = None
    bots = {}
    records = {n: {"sent": [], "received": []} for n in (VICTIM, OBSERVER)}
    try:
        if candidate:
            workdir = _prepare_lw_workdir(
                12345,
                "127.0.0.1",
                port,
                port + 1,
                gamemode="creative",
                base_ops=(),
            )
            log_file = trace_path.open("wb")
            proc = subprocess.Popen(
                [str(Path(binary).resolve()), "--no-tui", "--trace-damage"],
                cwd=workdir,
                stdin=subprocess.PIPE,
                stdout=log_file,
                stderr=subprocess.STDOUT,
            )
            if not _wait_for_tcp_port("127.0.0.1", port):
                raise RuntimeError("Candidate server failed to bind port")
        else:
            agent_path = Path(agent).resolve()
            oracle = JavaOracleServer(
                jar_path=str(DEFAULT_ORACLE_JAR),
                port=port,
                echo_logs=False,
                jvm_args=[f"-javaagent:{agent_path}={trace_path.resolve()}"],
            )
            oracle.start()

        # The dead victim has no environment tick in LivingWorld. The
        # observer provides one uninterrupted clock throughout the fixture.
        tail = PlayerTraceTail(trace_path, (OBSERVER,), candidate=candidate)
        for name in (VICTIM, OBSERVER):
            bot = RespawnCaptureBot(port, name, names, records[name], candidate=candidate)
            if not bot.login():
                raise RuntimeError(f"{name} login failed")
            bots[name] = bot
            drain(list(bots.values()), 0.4)

        initial_spawn_pos = list(bots[VICTIM].pos)
        bot_list = [bots[VICTIM], bots[OBSERVER]]
        for _, cmd in setup_commands(DROP_HEIGHT, candidate):
            if oracle:
                oracle.send_command(cmd)
            else:
                # Vanilla uses its console for setup. Keep both clients at the
                # same permission level when comparing respawn and commands.
                proc.stdin.write((cmd + "\n").encode("utf-8"))
                proc.stdin.flush()
            drain(bot_list, 0.15)
        drain(bot_list, 0.5)

        start_tick, _ = sync_live_boundary(tail, bot_list)
        for rec in records.values():
            rec["sent"].clear()
            rec["received"].clear()

        # Phase 1: Physical 25.0m fatal fall + 25 settle ticks (poof + remove_entities)
        last_tick = start_tick
        for y, on_ground in death_steps:
            last_tick, _ = next_boundary(tail, bot_list, last_tick)
            bots[VICTIM].send_packet(
                SB_PLAY_MOVE_PLAYER_POS,
                struct.pack(">dddB", 0.5, y, 0.5, 1 if on_ground else 0),
            )
            bots[VICTIM].send_packet(SB_PLAY_CLIENT_TICK_END, b"")
            bots[OBSERVER].send_packet(
                SB_PLAY_MOVE_PLAYER_POS,
                struct.pack(">dddB", 2.5, 100.0, 0.5, 1),
            )
            bots[OBSERVER].send_packet(SB_PLAY_CLIENT_TICK_END, b"")
            drain(bot_list, 0.005)
        # Align respawn after the next periodic time broadcast. Its placement
        # otherwise varies even between two vanilla runs of the same inputs.
        last_observer_packet = len(records[OBSERVER]["received"])
        deadline = time.monotonic() + 3.0
        while time.monotonic() < deadline:
            drain(bot_list, 0.003)
            new_observer_packets = records[OBSERVER]["received"][last_observer_packet:]
            if any(row["packet"] == "minecraft:set_time" for row in new_observer_packets):
                break
        else:
            raise RuntimeError("No periodic time broadcast before respawn")

        death_cutoff = {n: len(records[n]["received"]) for n in (VICTIM, OBSERVER)}
        health_after_death = bots[VICTIM].health
        if health_after_death != 0 or not any(
            row["packet"] == "minecraft:remove_entities" for row in records[OBSERVER]["received"]
        ):
            raise RuntimeError("Victim death and observer removal were not captured")

        # Phase 2: Send SB_PLAY_CLIENT_COMMAND (12, action=0 Perform Respawn) + 20 ticks.
        last_tick, _ = sync_live_boundary(tail, bot_list)
        bots[VICTIM]._watching_respawn = True
        bots[VICTIM].send_packet(SB_PLAY_CLIENT_COMMAND, b"\x00")
        records[VICTIM]["sent"].append(
            {
                "ns": time.perf_counter_ns(),
                "packet": "minecraft:client_command",
                "id": SB_PLAY_CLIENT_COMMAND,
                "payload": "00",
            }
        )
        for _ in range(POST_RESPAWN_TICKS):
            last_tick, _ = next_boundary(tail, bot_list, last_tick)
            if bots[VICTIM].position_updates_after_respawn > 0:
                vx, vy, vz = bots[VICTIM].pos
                bots[VICTIM].send_packet(
                    SB_PLAY_MOVE_PLAYER_POS,
                    struct.pack(">dddB", vx, vy, vz, 1),
                )
            bots[VICTIM].send_packet(SB_PLAY_CLIENT_TICK_END, b"")
            bots[OBSERVER].send_packet(
                SB_PLAY_MOVE_PLAYER_POS,
                struct.pack(">dddB", 2.5, 100.0, 0.5, 1),
            )
            bots[OBSERVER].send_packet(SB_PLAY_CLIENT_TICK_END, b"")
            drain(bot_list, 0.01)
        last_tick, _ = next_boundary(tail, bot_list, last_tick)
        drain(bot_list, 0.008)
        tail.poll()

        victim_eid = bots[VICTIM].player_eid
        observer_eid = bots[OBSERVER].player_eid
        summary = {
            "case": CASE_NAME,
            "implementation": "livingworld" if candidate else "official_java_26.3",
            "victim_eid": victim_eid,
            "observer_eid": observer_eid,
            "initial_spawn_pos": initial_spawn_pos,
            "health_after_death": health_after_death,
            "health_after_respawn": bots[VICTIM].health,
            "food_after_respawn": bots[VICTIM].food,
            "saturation_after_respawn": bots[VICTIM].saturation,
            "pos_after_respawn": list(bots[VICTIM].pos),
            "respawn_radius": 0,
            "victim_disconnected": bots[VICTIM].disconnected_reason,
            "observer_disconnected": bots[OBSERVER].disconnected_reason,
            "death_steps": len(death_steps),
            "post_respawn_ticks": POST_RESPAWN_TICKS,
            "start_tick": start_tick,
            "end_tick": last_tick,
            "phases": {
                "death": {},
                "respawn": {},
            },
        }

        for role, name in (("owner", VICTIM), ("observer", OBSERVER)):
            cut = death_cutoff[name]
            death_slice = records[name]["received"][:cut]
            respawn_slice = records[name]["received"][cut:]
            summary["phases"]["death"][role] = decode_phase_packets(
                death_slice, victim_eid, sound_names, damage_names
            )
            summary["phases"]["respawn"][role] = decode_phase_packets(
                respawn_slice, victim_eid, sound_names, damage_names
            )

        (case_dir / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
        (case_dir / "raw_records.json").write_text(json.dumps(records, indent=2), encoding="utf-8")
        return summary
    finally:
        for bot in bots.values():
            try:
                bot.close()
            except Exception:
                pass
        if oracle:
            oracle.stop()
        if proc:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
        if log_file:
            try:
                log_file.close()
            except Exception:
                pass


def _load_summary(run_dir):
    p = Path(run_dir) / CASE_NAME / "summary.json"
    if not p.exists():
        p = Path(run_dir) / "summary.json"
    return json.loads(p.read_text(encoding="utf-8"))


def _load_raw_records(run_dir):
    case_dir = Path(run_dir) / CASE_NAME
    path = (case_dir if case_dir.is_dir() else Path(run_dir)) / "raw_records.json"
    return json.loads(path.read_text(encoding="utf-8"))


def player_pairing_groups(rows, entity_id):
    """Return each pairing's packet names in order, including framing violations."""
    groups = []
    bundle = None
    has_pairing = False
    for row in rows:
        name = row["packet"]
        if name == "minecraft:bundle_delimiter":
            if row["size"] != 0:
                raise ValueError("Java bundle delimiter has a payload")
            if bundle is None:
                bundle = []
            else:
                if has_pairing:
                    groups.append(bundle)
                bundle = None
                has_pairing = False
            continue
        if bundle is not None:
            bundle.append(name)
        if name == "minecraft:add_entity" and varint(bytes.fromhex(row["payload"]), 0)[0] == entity_id:
            if bundle is None:
                groups.append(["unbundled_add_entity"])
            else:
                has_pairing = True
    if has_pairing:
        groups.append(["unterminated_bundle", *bundle])
    return groups


def respawn_dispatch_ns(raw):
    dispatch = [
        row["ns"]
        for row in raw[VICTIM]["sent"]
        if row.get("packet") == "minecraft:client_command" and row.get("payload") == "00"
    ]
    if len(dispatch) != 1:
        raise ValueError("Expected one recorded client respawn command")
    return dispatch[0]


def respawn_pairings(raw, summary):
    dispatch = respawn_dispatch_ns(raw)
    return {
        role: player_pairing_groups(
            (row for row in raw[receiver]["received"] if row["ns"] >= dispatch), entity
        )
        for role, receiver, entity in (
            ("owner", VICTIM, summary["observer_eid"]),
            ("observer", OBSERVER, summary["victim_eid"]),
        )
    }


def waypoint_window(rows, victim_eid, dispatch, role):
    """Keep complete waypoint bodies and the relevant wire order around death and respawn."""
    death = []
    respawn = []
    for row in rows:
        name = row["packet"].removeprefix("minecraft:")
        if row["ns"] < dispatch:
            if name == "entity_event" and bytes.fromhex(row["payload"]) == struct.pack(">iB", victim_eid, 60):
                death = ["death_poof"]
            elif death and role == "observer" and name == "remove_entities":
                if victim_eid in decode_remove_entities(row["payload"])["entity_ids"]:
                    death.append(name)
            elif death and name == "waypoint":
                death.append((name, row["payload"]))
            elif death and name == "set_time" and "set_time" not in death:
                death.append(name)
            continue

        if name == "waypoint":
            respawn.append((name, row["payload"]))
        elif role == "owner" and name in ("set_chunk_cache_center", "container_set_content"):
            respawn.append(name)
        elif role == "observer" and name in ("update_attributes", "entity_position_sync"):
            if varint(bytes.fromhex(row["payload"]), 0)[0] == victim_eid:
                respawn.append(name)
    return death, respawn


def _timeline_names(phase_role):
    return [e["packet"] for e in phase_role["timeline"]]


def compare_runs(oracle_dir, candidate_dir):
    o = _load_summary(oracle_dir)
    c = _load_summary(candidate_dir)
    diffs = []

    # High-level post-respawn state
    for field in ("health_after_death", "health_after_respawn", "food_after_respawn", "saturation_after_respawn"):
        if o.get(field) != c.get(field):
            diffs.append(f"state.{field}: oracle={o.get(field)} candidate={c.get(field)}")

    if o.get("respawn_radius") == c.get("respawn_radius") == 0:
        if o["pos_after_respawn"] != c["pos_after_respawn"]:
            diffs.append(
                f"state.pos_after_respawn: oracle={o['pos_after_respawn']} candidate={c['pos_after_respawn']}"
            )

    if c.get("victim_disconnected") or c.get("observer_disconnected"):
        diffs.append(
            f"disconnect: victim={c.get('victim_disconnected')} observer={c.get('observer_disconnected')}"
        )

    # Death phase sanity
    for role in ("owner", "observer"):
        o_ee = [e["status"] for e in o["phases"]["death"][role]["entity_event"]]
        c_ee = [e["status"] for e in c["phases"]["death"][role]["entity_event"]]
        if o_ee != c_ee:
            diffs.append(f"death.{role}.entity_event_statuses: oracle={o_ee} candidate={c_ee}")

    o_rem_death = len(o["phases"]["death"]["observer"]["remove_entities"])
    c_rem_death = len(c["phases"]["death"]["observer"]["remove_entities"])
    if o_rem_death != c_rem_death:
        diffs.append(f"death.observer.remove_entities_count: oracle={o_rem_death} candidate={c_rem_death}")

    # Respawn phase — Owner
    or_own = o["phases"]["respawn"]["owner"]
    cr_own = c["phases"]["respawn"]["owner"]

    o_own_seq = _timeline_names(or_own)
    c_own_seq = _timeline_names(cr_own)
    if o_own_seq != c_own_seq:
        diffs.append(f"respawn.owner.timeline_order:\n    oracle   ={o_own_seq}\n    candidate={c_own_seq}")

    o_own_all = or_own.get("all_non_chunk_packets", [])
    c_own_all = cr_own.get("all_non_chunk_packets", [])
    o_own_set = set(o_own_all)
    c_own_set = set(c_own_all)
    missing_own = sorted(o_own_set - c_own_set)
    extra_own = sorted(c_own_set - o_own_set)
    if missing_own:
        diffs.append(f"respawn.owner.missing_packet_types: {missing_own}")
    if extra_own:
        diffs.append(f"respawn.owner.extra_packet_types: {extra_own}")

    # Respawn packet decoded fields
    if len(or_own["respawn"]) != len(cr_own["respawn"]):
        diffs.append(f"respawn.owner.respawn_count: oracle={len(or_own['respawn'])} candidate={len(cr_own['respawn'])}")
    elif or_own["respawn"]:
        ore = or_own["respawn"][0]
        cre = cr_own["respawn"][0]
        for k in (
            "dimension_type_id",
            "dimension_name",
            "hashed_seed",
            "gamemode",
            "previous_gamemode_opt",
            "is_debug",
            "is_flat",
            "has_death_location",
            "death_location",
            "portal_cooldown",
            "sea_level",
            "data_kept",
            "trailing_bytes",
        ):
            if ore.get(k) != cre.get(k):
                diffs.append(f"respawn.owner.respawn.{k}: oracle={ore.get(k)} candidate={cre.get(k)}")

    # Owner set_health, player_abilities, set_experience, set_entity_data, game_event, change_difficulty
    for bucket in ("set_health", "player_abilities", "set_experience", "game_event", "change_difficulty", "set_held_slot"):
        if or_own[bucket] != cr_own[bucket]:
            diffs.append(f"respawn.owner.{bucket}: oracle={or_own[bucket]} candidate={cr_own[bucket]}")

    o_own_ee = [e["status"] for e in or_own["entity_event"]]
    c_own_ee = [e["status"] for e in cr_own["entity_event"]]
    if o_own_ee != c_own_ee:
        diffs.append(f"respawn.owner.entity_event_statuses: oracle={o_own_ee} candidate={c_own_ee}")

    o_own_meta = [(m.get("health"), m.get("pose"), len(m.get("entries", []))) for m in or_own["set_entity_data"]]
    c_own_meta = [(m.get("health"), m.get("pose"), len(m.get("entries", []))) for m in cr_own["set_entity_data"]]
    if o_own_meta != c_own_meta:
        diffs.append(f"respawn.owner.set_entity_data(hp,pose,entries): oracle={o_own_meta} candidate={c_own_meta}")

    if len(or_own["player_position"]) != len(cr_own["player_position"]):
        diffs.append(
            f"respawn.owner.player_position_count: oracle={len(or_own['player_position'])} candidate={len(cr_own['player_position'])}"
        )

    # Respawn phase — Observer
    or_obs = o["phases"]["respawn"]["observer"]
    cr_obs = c["phases"]["respawn"]["observer"]

    o_obs_seq = _timeline_names(or_obs)
    c_obs_seq = _timeline_names(cr_obs)
    if o_obs_seq != c_obs_seq:
        diffs.append(f"respawn.observer.timeline_order:\n    oracle   ={o_obs_seq}\n    candidate={c_obs_seq}")

    for bucket in ("remove_entities", "add_entity", "set_equipment", "rotate_head", "update_attributes"):
        o_cnt = len(or_obs[bucket])
        c_cnt = len(cr_obs[bucket])
        if o_cnt != c_cnt:
            diffs.append(f"respawn.observer.{bucket}_count: oracle={o_cnt} candidate={c_cnt}")

    o_obs_add_types = [a.get("entity_type") for a in or_obs["add_entity"]]
    c_obs_add_types = [a.get("entity_type") for a in cr_obs["add_entity"]]
    if o_obs_add_types != c_obs_add_types:
        diffs.append(f"respawn.observer.add_entity_types: oracle={o_obs_add_types} candidate={c_obs_add_types}")

    o_obs_meta = [(m.get("health"), m.get("pose"), len(m.get("entries", []))) for m in or_obs["set_entity_data"]]
    c_obs_meta = [(m.get("health"), m.get("pose"), len(m.get("entries", []))) for m in cr_obs["set_entity_data"]]
    if o_obs_meta != c_obs_meta:
        diffs.append(f"respawn.observer.set_entity_data(hp,pose,entries): oracle={o_obs_meta} candidate={c_obs_meta}")

    # Keep the decoded lifecycle checks and verify bundle boundaries against the raw captures.
    oracle_raw = _load_raw_records(oracle_dir)
    candidate_raw = _load_raw_records(candidate_dir)
    oracle_groups = respawn_pairings(oracle_raw, o)
    candidate_groups = respawn_pairings(candidate_raw, c)
    for role in ("owner", "observer"):
        expected = oracle_groups[role]
        actual = candidate_groups[role]
        if not expected or any(
            group[0] in ("unbundled_add_entity", "unterminated_bundle") for group in expected
        ):
            diffs.append(f"respawn.{role}.oracle_pairing_incomplete: {expected}")
        elif expected != actual:
            diffs.append(f"respawn.{role}.pairing_bundles: oracle={expected} candidate={actual}")

    oracle_dispatch = respawn_dispatch_ns(oracle_raw)
    candidate_dispatch = respawn_dispatch_ns(candidate_raw)
    for role, name in (("owner", VICTIM), ("observer", OBSERVER)):
        expected = waypoint_window(oracle_raw[name]["received"], o["victim_eid"], oracle_dispatch, role)
        actual = waypoint_window(candidate_raw[name]["received"], c["victim_eid"], candidate_dispatch, role)
        for phase, want, got in zip(("death", "respawn"), expected, actual):
            operation = "01" if phase == "death" else "00"
            bodies = [entry[1] for entry in want if isinstance(entry, tuple)]
            if len(bodies) != 1 or not bodies[0].startswith(operation):
                diffs.append(f"{phase}.{role}.oracle_waypoint_incomplete: {want}")
            elif want != got:
                diffs.append(f"{phase}.{role}.waypoint_order_and_body: oracle={want} candidate={got}")

    return o, c, diffs


def print_summary(s):
    print(
        f"[{s['implementation']}] victim_eid={s['victim_eid']} observer_eid={s['observer_eid']} "
        f"hp: {s['health_after_death']} -> {s['health_after_respawn']} "
        f"food={s['food_after_respawn']} sat={s['saturation_after_respawn']} "
        f"pos_after_respawn={s['pos_after_respawn']}"
    )
    print(f"  death.owner    : {_timeline_names(s['phases']['death']['owner'])}")
    print(f"  death.observer : {_timeline_names(s['phases']['death']['observer'])}")
    print(f"  respawn.owner  : {_timeline_names(s['phases']['respawn']['owner'])}")
    print(f"  respawn.obs    : {_timeline_names(s['phases']['respawn']['observer'])}")
    print(f"  respawn.owner all_non_chunk: {s['phases']['respawn']['owner']['all_non_chunk_packets']}")
    print(f"  respawn.obs   all_non_chunk: {s['phases']['respawn']['observer']['all_non_chunk_packets']}")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--agent", help="Path to tick-agent.jar for official Java 26.3 oracle")
    ap.add_argument("--binary", help="Path to livingworld.exe candidate")
    ap.add_argument("--port", type=int, default=25685)
    ap.add_argument("--out-dir", help="Output directory")
    ap.add_argument(
        "--compare",
        nargs=2,
        metavar=("ORACLE_DIR", "CANDIDATE_DIR"),
        help="Compare oracle and candidate capture directories",
    )
    args = ap.parse_args()

    if args.compare:
        o, c, diffs = compare_runs(args.compare[0], args.compare[1])
        print("=== ORACLE ===")
        print_summary(o)
        print("=== CANDIDATE ===")
        print_summary(c)
        print("=== PARITY DIFFS ===")
        if diffs:
            for d in diffs:
                print(f"  - {d}")
            sys.exit(1)
        print("COMPARISON PASSED: 0 divergences.")
        return

    if bool(args.agent) == bool(args.binary):
        raise SystemExit("Specify exactly one of --agent or --binary (or use --compare)")
    if not args.out_dir:
        raise SystemExit("--out-dir is required when capturing")

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    res = run_case(out_dir, args.port, agent=args.agent, binary=args.binary)
    (out_dir / "all_results.json").write_text(
        json.dumps({CASE_NAME: res}, indent=2), encoding="utf-8"
    )
    print_summary(res)


if __name__ == "__main__":
    main()
