#!/usr/bin/env python3
"""Physical two-player Java 26.3 Melee Combat & Knockback differential fixture.

Runs three sequential physical melee combat cases between AttackerBot and
VictimBot standing 2.0 blocks apart on flat stone ground on either official
vanilla Java 26.3 (with tick-agent.jar) or LivingWorld (livingworld.exe):
  1. unarmed_full:    AttackerBot hits VictimBot unarmed after full cooldown (>25 ticks).
  2. iron_sword_full: AttackerBot holds minecraft:iron_sword (slot 0), waits >25 ticks,
                      and hits VictimBot at full cooldown.
  3. iron_sword_weak: After healing VictimBot and waiting >25 ticks, AttackerBot resets
                      cooldown via hotbar swap (slot 0 -> 1 -> 0) and hits VictimBot 2
                      ticks later with partial cooldown.

Usage:
  python -B tools/difftest/melee_combat_fixture.py --target oracle --out-dir .cache/melee-oracle
  python -B tools/difftest/melee_combat_fixture.py --target candidate --out-dir .cache/melee-candidate
  python -B tools/difftest/melee_combat_fixture.py --compare .cache/melee-oracle .cache/melee-candidate
"""
import argparse
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import time

from contact_motion import motion_vector, varint
from contact_motion_fixture import (
    CaptureBot,
    PACKETS as BASE_PACKETS,
    drain,
    next_boundary,
)
from difftest import (
    DEFAULT_ORACLE_JAR,
    JavaOracleServer,
    _prepare_lw_workdir,
    _wait_for_tcp_port,
    encode_varint,
)


REPORTS = Path(".cache/mc-26.3/generated/reports")
DEFAULT_AGENT = Path(".cache/java-tick-agent/tick-agent.jar")
DEFAULT_BINARY = Path("livingworld.exe")

ATTACKER = "AttackerBot"
VICTIM = "VictimBot"
PLAYERS = (ATTACKER, VICTIM)

# AttackerBot at (0.5, 100.0, 0.5) facing East (yaw=-90) toward VictimBot at (2.5, 100.0, 0.5).
ATTACKER_POS = (0.5, 100.0, 0.5)
VICTIM_POS = (2.5, 100.0, 0.5)
ATTACKER_YAW = -90.0
VICTIM_YAW = 90.0

# Java 26.3 (Protocol 777) Serverbound Play Packet IDs (verified in packets.json)
SB_PLAY_ATTACK = 1
SB_PLAY_CLIENT_TICK_END = 13
SB_PLAY_MOVE_PLAYER_POS_ROT = 31
SB_PLAY_PLAYER_COMMAND = 42
SB_PLAY_PUNCH = 46
SB_PLAY_SET_CARRIED_ITEM = 54

COOLDOWN_RESET_TICKS = 28
SETTLE_TICKS = 10
WEAK_DELAY_TICKS = 2

CAPTURE_PACKETS = set(BASE_PACKETS) | {
    "minecraft:animate",
    "minecraft:damage_event",
    "minecraft:entity_event",
    "minecraft:hurt_animation",
    "minecraft:level_particles",
    "minecraft:set_entity_data",
    "minecraft:set_entity_motion",
    "minecraft:set_equipment",
    "minecraft:set_health",
    "minecraft:sound",
    "minecraft:sound_entity",
    "minecraft:swing_animation",
    "minecraft:container_set_slot",
}

POSE_NAMES = {
    0: "STANDING",
    1: "FALL_FLYING",
    2: "SLEEPING",
    3: "SWIMMING",
    4: "SPIN_ATTACK",
    5: "CROUCHING",
    6: "LONG_JUMPING",
    7: "DYING",
}


def load_packet_names():
    report = json.loads((REPORTS / "packets.json").read_text(encoding="utf-8"))["play"]
    cb = {v["protocol_id"]: k for k, v in report["clientbound"].items()}
    sb = {k: v["protocol_id"] for k, v in report["serverbound"].items()}
    expected_sb = {
        "minecraft:attack": SB_PLAY_ATTACK,
        "minecraft:client_tick_end": SB_PLAY_CLIENT_TICK_END,
        "minecraft:move_player_pos_rot": SB_PLAY_MOVE_PLAYER_POS_ROT,
        "minecraft:player_command": SB_PLAY_PLAYER_COMMAND,
        "minecraft:punch": SB_PLAY_PUNCH,
        "minecraft:set_carried_item": SB_PLAY_SET_CARRIED_ITEM,
    }
    for name, exp_id in expected_sb.items():
        if sb.get(name) != exp_id:
            raise ValueError(f"Java 26.3 serverbound packet mismatch: {name}={sb.get(name)} (expected {exp_id})")
    return cb


def load_registries():
    regs = json.loads((REPORTS / "registries.json").read_text(encoding="utf-8"))
    sound_names = {
        v["protocol_id"]: k for k, v in regs["minecraft:sound_event"]["entries"].items()
    }
    particle_names = {
        v["protocol_id"]: k for k, v in regs["minecraft:particle_type"]["entries"].items()
    }
    damage_list = [
        p.stem for p in sorted((REPORTS.parent / "data/minecraft/damage_type").glob("*.json"))
    ]
    damage_names = {i: name for i, name in enumerate(damage_list)}
    return sound_names, particle_names, damage_names


class MeleeCaptureBot(CaptureBot):
    """CaptureBot extended to capture melee combat packets and outbound actions."""

    def send_packet(self, pid, payload=b""):
        super(CaptureBot, self).send_packet(pid, payload)
        if self.state == "play" and pid in (
            0,
            SB_PLAY_ATTACK,
            7,
            SB_PLAY_CLIENT_TICK_END,
            30,
            SB_PLAY_MOVE_PLAYER_POS_ROT,
            SB_PLAY_PLAYER_COMMAND,
            44,
            SB_PLAY_PUNCH,
            SB_PLAY_SET_CARRIED_ITEM,
        ):
            self.record["sent"].append(
                {
                    "ns": time.perf_counter_ns(),
                    "id": pid,
                    "payload": payload.hex(),
                }
            )

    def _handle_play_packet(self, pid, data):
        name = self.names.get(pid, str(pid))
        if name in CAPTURE_PACKETS:
            self.record["received"].append(
                {
                    "ns": time.perf_counter_ns(),
                    "packet": name,
                    "id": pid,
                    "payload": data.hex(),
                }
            )
        super(CaptureBot, self)._handle_play_packet(pid, data)


class MeleeTraceTail:
    """TraceTail scoped to AttackerBot and VictimBot."""

    def __init__(self, path, candidate=False):
        self.path = path
        self.candidate = candidate
        self.phase = "environment" if candidate else "doTick"
        self.offset = 0
        self.partial = b""
        self.states = []
        self.complete = {}
        self.ready = set()
        self.players = set(PLAYERS)

    def poll(self):
        if not self.path.exists():
            return
        with self.path.open("rb") as stream:
            stream.seek(self.offset)
            chunk = stream.read()
            self.offset += len(chunk)
        lines = (self.partial + chunk).split(b"\n")
        self.partial = lines.pop()
        for raw in lines:
            line = raw.decode("utf-8", errors="replace").rstrip("\r")
            if line.startswith("ERROR"):
                raise RuntimeError(f"Trace agent error: {line}")
            if line in ("READY", "PLAYER_READY"):
                self.ready.add(line)
            if self.candidate:
                if not line.startswith("LW_DAMAGE_STATE "):
                    continue
                data = dict(part.split("=", 1) for part in line.removeprefix("LW_DAMAGE_STATE ").split())
                tick, name, phase = (data.pop(k) for k in ("tick", "player", "phase"))
                if phase not in ("environment:before", "environment:after"):
                    continue
            else:
                if not line.startswith("STATE\t"):
                    continue
                _, tick, name, phase, details = line.split("\t", 4)
                data = dict(part.split("=", 1) for part in details.split(";"))
            if name not in self.players:
                continue
            tick = int(tick)
            self.states.append({"tick": tick, "name": name, "phase": phase, **data})
            if phase == self.phase + ":after":
                roles = self.complete.setdefault(tick, {})
                roles[name] = time.perf_counter_ns()

    def boundaries(self, after=-1):
        self.poll()
        return sorted(
            t for t, roles in self.complete.items()
            if t > after and set(roles) == self.players
        )


def decode_damage_event(payload_hex, damage_names):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    dtype, off = varint(raw, off)
    cause_id_plus1, off = varint(raw, off)
    direct_id_plus1, off = varint(raw, off)
    has_pos = bool(raw[off]) if off < len(raw) else False
    off += 1
    source_pos = None
    if has_pos and off + 24 <= len(raw):
        sx, sy, sz = struct.unpack_from(">ddd", raw, off)
        source_pos = [round(sx, 4), round(sy, 4), round(sz, 4)]
    return {
        "entity_id": eid,
        "damage_type_id": dtype,
        "damage_type": damage_names.get(dtype, f"id:{dtype}"),
        "source_cause_id": cause_id_plus1 - 1 if cause_id_plus1 > 0 else None,
        "source_direct_id": direct_id_plus1 - 1 if direct_id_plus1 > 0 else None,
        "has_source_pos": has_pos,
        "source_pos": source_pos,
    }


def decode_set_entity_motion(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    body = raw[off:]
    vec = None
    try:
        v, _ = motion_vector(body)
        vec = [round(c, 6) for c in v]
    except Exception:
        pass
    return {"entity_id": eid, "vector": vec, "raw_hex": body.hex()}


def decode_set_health(payload_hex):
    raw = bytes.fromhex(payload_hex)
    (hp,) = struct.unpack_from(">f", raw, 0)
    food, off = varint(raw, 4)
    (sat,) = struct.unpack_from(">f", raw, off)
    return {"health": round(hp, 4), "food": food, "saturation": round(sat, 4)}


def decode_hurt_animation(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    yaw = struct.unpack_from(">f", raw, off)[0] if off + 4 <= len(raw) else None
    return {"entity_id": eid, "yaw": round(yaw, 4) if yaw is not None else None}


def decode_animate(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    action = raw[off] if off < len(raw) else None
    return {"entity_id": eid, "action": action}


def decode_swing_animation(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    hand, off = varint(raw, off)
    anim_type, off = varint(raw, off)
    duration, off = varint(raw, off)
    return {"entity_id": eid, "hand": hand, "type": anim_type, "duration": duration}


def decode_sound(payload_hex, sound_names):
    raw = bytes.fromhex(payload_hex)
    sid_plus1, off = varint(raw, 0)
    if sid_plus1 == 0:
        slen, off = varint(raw, off)
        name = raw[off : off + slen].decode("utf-8", errors="replace")
        off += slen
        has_range = raw[off]
        off += 1 + (4 if has_range else 0)
        registered = False
        sound_id = None
    else:
        sound_id = sid_plus1 - 1
        name = sound_names.get(sound_id, f"id:{sound_id}")
        registered = True
    cat, off = varint(raw, off)
    x, y, z, vol, pitch, _seed = struct.unpack_from(">iiiffq", raw, off)
    return {
        "registered": registered,
        "sound_id": sound_id,
        "name": name,
        "category": cat,
        "pos": [round(x / 8.0, 3), round(y / 8.0, 3), round(z / 8.0, 3)],
        "volume": round(vol, 4),
        "pitch": round(pitch, 4),
    }


def decode_sound_entity(payload_hex, sound_names):
    raw = bytes.fromhex(payload_hex)
    sid_plus1, off = varint(raw, 0)
    if sid_plus1 == 0:
        slen, off = varint(raw, off)
        name = raw[off : off + slen].decode("utf-8", errors="replace")
        off += slen
        has_range = raw[off]
        off += 1 + (4 if has_range else 0)
        registered = False
        sound_id = None
    else:
        sound_id = sid_plus1 - 1
        name = sound_names.get(sound_id, f"id:{sound_id}")
        registered = True
    cat, off = varint(raw, off)
    eid, off = varint(raw, off)
    vol, pitch, _seed = struct.unpack_from(">ffq", raw, off)
    return {
        "registered": registered,
        "sound_id": sound_id,
        "name": name,
        "category": cat,
        "entity_id": eid,
        "volume": round(vol, 4),
        "pitch": round(pitch, 4),
    }


def decode_level_particles(payload_hex, particle_names):
    # Java 26.3 ClientboundLevelParticlesPacket.STREAM_CODEC:
    #   particle(VarInt + options), overrideLimiter(bool), alwaysShow(bool),
    #   x,y,z(3*f64), xDist,yDist,zDist(3*f32), xMaxSpeed,yMaxSpeed,zMaxSpeed(3*f32),
    #   count(VarInt), randomizationType(VarInt)
    raw = bytes.fromhex(payload_hex)
    ptype, off = varint(raw, 0)
    pname = particle_names.get(ptype, f"id:{ptype}")
    res = {
        "particle_type_id": ptype,
        "particle_name": pname,
        "raw_hex": payload_hex,
    }
    if off + 50 <= len(raw):
        override_limiter = bool(raw[off])
        always_show = bool(raw[off + 1])
        x, y, z, dx, dy, dz, sx, sy, sz = struct.unpack_from(">dddffffff", raw, off + 2)
        off2 = off + 2 + 48
        count, off2 = varint(raw, off2)
        rand_type, _ = varint(raw, off2) if off2 < len(raw) else (None, off2)
        res.update({
            "override_limiter": override_limiter,
            "always_show": always_show,
            "pos": [round(x, 3), round(y, 3), round(z, 3)],
            "offset": [round(dx, 3), round(dy, 3), round(dz, 3)],
            "max_speed": [round(sx, 4), round(sy, 4), round(sz, 4)],
            "count": count,
            "randomization_type": rand_type,
        })
    return res


def decode_set_entity_data(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    body = raw[off:]
    entries = []
    health = None
    pose = None
    flags = None
    parse_error = None
    boff = 0
    try:
        while boff < len(body):
            index = body[boff]
            boff += 1
            if index == 255:
                break
            serializer, boff = varint(body, boff)
            if serializer == 0:  # Byte
                val = struct.unpack_from(">b", body, boff)[0]
                boff += 1
                if index == 0:
                    flags = val
            elif serializer in (1, 20, 42):  # VarInt / Pose
                val, boff = varint(body, boff)
                if index == 6:
                    pose = POSE_NAMES.get(val, f"pose:{val}")
            elif serializer == 2:  # VarLong
                val, boff = varint(body, boff)
            elif serializer == 3:  # Float
                val = round(struct.unpack_from(">f", body, boff)[0], 4)
                boff += 4
                if index == 9:
                    health = val
            elif serializer == 8:  # Boolean
                val = bool(body[boff])
                boff += 1
            else:
                parse_error = f"unhandled_serializer:{serializer}@index:{index}"
                break
            entries.append({"index": index, "serializer": serializer, "value": val})
    except Exception as exc:
        parse_error = str(exc)

    res = {"entity_id": eid, "raw_hex": body.hex(), "entries": entries}
    if health is not None:
        res["health"] = health
    if pose is not None:
        res["pose"] = pose
    if flags is not None:
        res["flags"] = flags
    if parse_error is not None:
        res["parse_error"] = parse_error
    return res


def setup_commands(candidate):
    cmds = [
        (ATTACKER, "gamerule " + ("doMobSpawning" if candidate else "spawn_mobs") + " false"),
        (ATTACKER, "gamerule natural_health_regeneration false"),
        (ATTACKER, "gamerule " + ("randomTickSpeed" if candidate else "random_tick_speed") + " 0"),
        (ATTACKER, f"gamemode creative {ATTACKER}"),
        (VICTIM, f"gamemode creative {VICTIM}"),
    ]
    # Build a flat 5x3 stone platform at y=98..99 with clear air at y=100..101.
    for x in range(-1, 6):
        for z in (-1, 0, 1):
            cmds.append((ATTACKER, f"setblock {x} 99 {z} minecraft:stone"))
            cmds.append((ATTACKER, f"setblock {x} 100 {z} minecraft:air"))
            cmds.append((ATTACKER, f"setblock {x} 101 {z} minecraft:air"))
    cmds.extend([
        (ATTACKER, f"tp {ATTACKER} {ATTACKER_POS[0]} {ATTACKER_POS[1]} {ATTACKER_POS[2]}"),
        (VICTIM, f"tp {VICTIM} {VICTIM_POS[0]} {VICTIM_POS[1]} {VICTIM_POS[2]}"),
        (ATTACKER, f"gamemode survival {ATTACKER}"),
        (VICTIM, f"gamemode survival {VICTIM}"),
    ])
    return cmds


def send_station_ticks(bots, bot_list, tail, last_tick, count, attacker_yaw):
    """Advance `count` server ticks while keeping both bots stationary and facing each other."""
    for _ in range(count):
        try:
            last_tick, _ = next_boundary(tail, bot_list, last_tick)
        except RuntimeError:
            drain(bot_list, 0.05)
            ticks = tail.boundaries(-1)
            if ticks:
                last_tick = ticks[-1]
        bots[ATTACKER].send_packet(
            SB_PLAY_MOVE_PLAYER_POS_ROT,
            struct.pack(">dddffB", *ATTACKER_POS, attacker_yaw, 0.0, 1),
        )
        bots[ATTACKER].send_packet(SB_PLAY_CLIENT_TICK_END, b"")
        bots[VICTIM].send_packet(
            SB_PLAY_MOVE_PLAYER_POS_ROT,
            struct.pack(">dddffB", *VICTIM_POS, VICTIM_YAW, 0.0, 1),
        )
        bots[VICTIM].send_packet(SB_PLAY_CLIENT_TICK_END, b"")
        drain(bot_list, 0.005)
    return last_tick


def extract_role_timeline(records_list, victim_eid, attacker_eid, sound_names, particle_names, damage_names):
    damage_events = []
    hurt_anims = []
    set_health = []
    sounds = []
    sound_entities = []
    set_entity_data = []
    set_entity_motion = []
    animates = []
    swing_anims = []
    level_particles = []
    timeline = []

    for p in records_list:
        pname = p["packet"]
        payload = p["payload"]
        if pname == "minecraft:damage_event":
            d = decode_damage_event(payload, damage_names)
            if d["entity_id"] == victim_eid:
                damage_events.append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:hurt_animation":
            d = decode_hurt_animation(payload)
            if d["entity_id"] == victim_eid:
                hurt_anims.append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_health":
            d = decode_set_health(payload)
            set_health.append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:sound":
            d = decode_sound(payload, sound_names)
            sounds.append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:sound_entity":
            d = decode_sound_entity(payload, sound_names)
            sound_entities.append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_entity_data":
            d = decode_set_entity_data(payload)
            if d["entity_id"] in (victim_eid, attacker_eid):
                set_entity_data.append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:set_entity_motion":
            d = decode_set_entity_motion(payload)
            if d["entity_id"] == victim_eid:
                set_entity_motion.append(d)
                timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:animate":
            d = decode_animate(payload)
            animates.append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:swing_animation":
            d = decode_swing_animation(payload)
            swing_anims.append(d)
            timeline.append({"packet": pname, "data": d})
        elif pname == "minecraft:level_particles":
            d = decode_level_particles(payload, particle_names)
            level_particles.append(d)
            timeline.append({"packet": pname, "data": d})

    return {
        "damage_events": damage_events,
        "hurt_animations": hurt_anims,
        "set_health": set_health,
        "sounds": sounds,
        "sound_entities": sound_entities,
        "set_entity_data": set_entity_data,
        "set_entity_motion": set_entity_motion,
        "animates": animates,
        "swing_animations": swing_anims,
        "level_particles": level_particles,
        "timeline": timeline,
    }


def issue_cmd(oracle, bots, actor, cmd, bot_list, delay=0.15):
    if oracle:
        oracle.send_command(cmd)
    else:
        bots[actor].send_command(cmd)
    drain(bot_list, delay)


def run_capture(out_dir, port, agent=None, binary=None, attacker_yaw=ATTACKER_YAW, punch_before_attack=False, missing_target_before_attack=False):
    candidate = binary is not None
    if out_dir.exists():
        shutil.rmtree(out_dir)
    out_dir.mkdir(parents=True)
    trace_path = out_dir / "trace.log"
    names = load_packet_names()
    sound_names, particle_names, damage_names = load_registries()

    oracle = proc = None
    workdir = log_file = None
    bots = {}
    records = {n: {"sent": [], "received": []} for n in PLAYERS}

    try:
        if candidate:
            workdir = _prepare_lw_workdir(
                12345,
                "127.0.0.1",
                port,
                port + 1,
                gamemode="creative",
                extra_ops=list(PLAYERS),
            )
            log_file = trace_path.open("wb")
            proc = subprocess.Popen(
                [str(Path(binary).resolve()), "--no-tui", "--trace-damage"],
                cwd=workdir,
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

        tail = MeleeTraceTail(trace_path, candidate=candidate)
        for name in PLAYERS:
            bot = MeleeCaptureBot(port, name, names, records[name], candidate=candidate)
            if not bot.login():
                raise RuntimeError(f"{name} login failed")
            bots[name] = bot
            drain(list(bots.values()), 0.4)

        bot_list = [bots[ATTACKER], bots[VICTIM]]
        for actor, cmd in setup_commands(candidate):
            issue_cmd(oracle, bots, actor, cmd, bot_list, delay=0.06)
        drain(bot_list, 0.5)

        attacker_eid = bots[ATTACKER].player_eid
        victim_eid = bots[VICTIM].player_eid

        # Wait for initial tick boundary and stabilize positions/facing.
        last_tick, _ = next_boundary(tail, bot_list, None)
        bots[ATTACKER].send_packet(SB_PLAY_SET_CARRIED_ITEM, struct.pack(">h", 0))
        last_tick = send_station_ticks(bots, bot_list, tail, last_tick, COOLDOWN_RESET_TICKS, attacker_yaw)

        cases_out = {}

        def capture_attack_case(case_name):
            nonlocal last_tick
            for rec in records.values():
                rec["sent"].clear()
                rec["received"].clear()
            hp_before = round(bots[VICTIM].health, 4)

            # Align to next tick boundary, send attack + movement + tick end.
            try:
                last_tick, _ = next_boundary(tail, bot_list, last_tick)
            except RuntimeError:
                drain(bot_list, 0.05)
                ticks = tail.boundaries(-1)
                if ticks:
                    last_tick = ticks[-1]
            attack_tick = last_tick

            bots[ATTACKER].send_packet(
                SB_PLAY_MOVE_PLAYER_POS_ROT,
                struct.pack(">dddffB", *ATTACKER_POS, attacker_yaw, 0.0, 1),
            )
            if punch_before_attack:
                bots[ATTACKER].send_packet(SB_PLAY_PUNCH, b"")
            if missing_target_before_attack:
                bots[ATTACKER].send_packet(SB_PLAY_ATTACK, encode_varint(1000000))
            bots[ATTACKER].send_packet(SB_PLAY_ATTACK, encode_varint(victim_eid))
            bots[ATTACKER].send_packet(SB_PLAY_CLIENT_TICK_END, b"")
            bots[VICTIM].send_packet(
                SB_PLAY_MOVE_PLAYER_POS_ROT,
                struct.pack(">dddffB", *VICTIM_POS, VICTIM_YAW, 0.0, 1),
            )
            bots[VICTIM].send_packet(SB_PLAY_CLIENT_TICK_END, b"")
            drain(bot_list, 0.005)

            last_tick = send_station_ticks(bots, bot_list, tail, last_tick, SETTLE_TICKS, attacker_yaw)
            drain(bot_list, 0.2)
            tail.poll()

            hp_after = round(bots[VICTIM].health, 4)
            cases_out[case_name] = {
                "case": case_name,
                "attack_tick": attack_tick,
                "victim_health_before": hp_before,
                "victim_health_after": hp_after,
                "victim_damage_taken": round(hp_before - hp_after, 4),
                "victim": extract_role_timeline(
                    records[VICTIM]["received"],
                    victim_eid,
                    attacker_eid,
                    sound_names,
                    particle_names,
                    damage_names,
                ),
                "attacker": extract_role_timeline(
                    records[ATTACKER]["received"],
                    victim_eid,
                    attacker_eid,
                    sound_names,
                    particle_names,
                    damage_names,
                ),
            }

        # Case 1: unarmed_full
        capture_attack_case("unarmed_full")

        # Reset between Case 1 and Case 2: heal VictimBot, give iron_sword to AttackerBot, wait >25 ticks
        issue_cmd(oracle, bots, VICTIM, f"effect give {VICTIM} minecraft:instant_health 1 10 true", bot_list, delay=0.15)
        issue_cmd(oracle, bots, ATTACKER, f"give {ATTACKER} minecraft:iron_sword 1", bot_list, delay=0.15)
        bots[ATTACKER].send_packet(SB_PLAY_SET_CARRIED_ITEM, struct.pack(">h", 0))
        # Re-sync VictimBot position after knockback
        issue_cmd(oracle, bots, VICTIM, f"tp {VICTIM} {VICTIM_POS[0]} {VICTIM_POS[1]} {VICTIM_POS[2]}", bot_list, delay=0.15)
        last_tick = send_station_ticks(bots, bot_list, tail, last_tick, COOLDOWN_RESET_TICKS, attacker_yaw)

        # Case 2: iron_sword_full
        capture_attack_case("iron_sword_full")

        # Reset between Case 2 and Case 3: heal VictimBot, re-sync position, wait >25 ticks
        issue_cmd(oracle, bots, VICTIM, f"effect give {VICTIM} minecraft:instant_health 1 10 true", bot_list, delay=0.15)
        issue_cmd(oracle, bots, VICTIM, f"tp {VICTIM} {VICTIM_POS[0]} {VICTIM_POS[1]} {VICTIM_POS[2]}", bot_list, delay=0.15)
        last_tick = send_station_ticks(bots, bot_list, tail, last_tick, COOLDOWN_RESET_TICKS, attacker_yaw)

        # Trigger partial cooldown: swap hotbar 0 -> 1 -> 0, then wait WEAK_DELAY_TICKS (2 ticks) before hitting
        bots[ATTACKER].send_packet(SB_PLAY_SET_CARRIED_ITEM, struct.pack(">h", 1))
        last_tick = send_station_ticks(bots, bot_list, tail, last_tick, 1, attacker_yaw)
        bots[ATTACKER].send_packet(SB_PLAY_SET_CARRIED_ITEM, struct.pack(">h", 0))
        last_tick = send_station_ticks(bots, bot_list, tail, last_tick, WEAK_DELAY_TICKS, attacker_yaw)

        # Case 3: iron_sword_weak
        capture_attack_case("iron_sword_weak")

        summary = {
            "implementation": "livingworld" if candidate else "official_java_26.3",
            "attacker_eid": attacker_eid,
            "victim_eid": victim_eid,
            "attacker_yaw": attacker_yaw,
            "punch_before_attack": punch_before_attack,
            "missing_target_before_attack": missing_target_before_attack,
            "positions": {
                "attacker": list(ATTACKER_POS),
                "victim": list(VICTIM_POS),
            },
            "cases": cases_out,
        }
        (out_dir / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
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


def print_summary(summary):
    print(
        f"Implementation: {summary['implementation']} "
        f"(attacker_eid={summary['attacker_eid']}, victim_eid={summary['victim_eid']})"
    )
    for cname in ("unarmed_full", "iron_sword_full", "iron_sword_weak"):
        c = summary["cases"][cname]
        v = c["victim"]
        a = c["attacker"]
        v_dmg = [(d["damage_type"], d["source_cause_id"], d["source_direct_id"]) for d in v["damage_events"]]
        a_dmg = [(d["damage_type"], d["source_cause_id"], d["source_direct_id"]) for d in a["damage_events"]]
        v_kb = [m["vector"] for m in v["set_entity_motion"]]
        a_kb = [m["vector"] for m in a["set_entity_motion"]]
        v_snd = [s["name"] for s in v["sounds"]]
        a_snd = [s["name"] for s in a["sounds"]]
        v_hurt = [h["yaw"] for h in v["hurt_animations"]]
        a_hurt = [h["yaw"] for h in a["hurt_animations"]]
        v_part = [(p["particle_name"], p["count"]) for p in v["level_particles"]]
        a_part = [(p["particle_name"], p["count"]) for p in a["level_particles"]]
        print(
            f"  {cname}: hp={c['victim_health_before']}->{c['victim_health_after']} "
            f"(dmg={c['victim_damage_taken']})\n"
            f"    victim:   dmg_ev={v_dmg} hurt={v_hurt} kb={v_kb} sounds={v_snd} particles={v_part}\n"
            f"    attacker: dmg_ev={a_dmg} hurt={a_hurt} kb={a_kb} sounds={a_snd} particles={a_part}"
        )


def motion_signature(timeline):
    """Compare encoded victim motion and its order relative to damage and health."""
    signature = []
    for row in timeline:
        packet = row["packet"]
        if packet == "minecraft:set_entity_motion":
            signature.append((packet, row["data"]["raw_hex"]))
        elif packet in ("minecraft:damage_event", "minecraft:set_health"):
            signature.append((packet, None))
        elif packet == "minecraft:set_entity_data" and "health" in row["data"]:
            signature.append((packet, None))
    return signature


def compare_runs(oracle_dir, candidate_dir):
    o = json.loads((Path(oracle_dir) / "summary.json").read_text(encoding="utf-8"))
    c = json.loads((Path(candidate_dir) / "summary.json").read_text(encoding="utf-8"))
    diffs = []
    for key in ("punch_before_attack", "missing_target_before_attack"):
        if o.get(key, False) != c.get(key, False):
            diffs.append(f"{key}: mismatched offered action")
    if "attacker_yaw" in o and "attacker_yaw" in c and o["attacker_yaw"] != c["attacker_yaw"]:
        diffs.append(f"attacker_yaw: oracle={o['attacker_yaw']} candidate={c['attacker_yaw']}")
    for cname in ("unarmed_full", "iron_sword_full", "iron_sword_weak"):
        oc = o["cases"][cname]
        cc = c["cases"][cname]
        if abs(oc["victim_damage_taken"] - cc["victim_damage_taken"]) > 0.05:
            diffs.append(
                f"{cname}.damage_taken: oracle={oc['victim_damage_taken']} candidate={cc['victim_damage_taken']}"
            )
        for role in ("victim", "attacker"):
            orole = oc[role]
            crole = cc[role]
            o_dtypes = [d["damage_type"] for d in orole["damage_events"]]
            c_dtypes = [d["damage_type"] for d in crole["damage_events"]]
            if o_dtypes != c_dtypes:
                diffs.append(f"{cname}.{role}.damage_events: oracle={o_dtypes} candidate={c_dtypes}")

            o_has_cause = [d["source_cause_id"] is not None for d in orole["damage_events"]]
            c_has_cause = [d["source_cause_id"] is not None for d in crole["damage_events"]]
            if o_has_cause != c_has_cause:
                diffs.append(f"{cname}.{role}.damage_event_cause_present: oracle={o_has_cause} candidate={c_has_cause}")

            o_hurt = len(orole["hurt_animations"])
            c_hurt = len(crole["hurt_animations"])
            if o_hurt != c_hurt:
                diffs.append(f"{cname}.{role}.hurt_animations_count: oracle={o_hurt} candidate={c_hurt}")

            o_motion = motion_signature(orole["timeline"])
            c_motion = motion_signature(crole["timeline"])
            if o_motion != c_motion:
                diffs.append(
                    f"{cname}.{role}.motion_timeline: oracle={o_motion} candidate={c_motion}"
                )

            o_snd = [s["name"] for s in orole["sounds"]]
            c_snd = [s["name"] for s in crole["sounds"]]
            if o_snd != c_snd:
                diffs.append(f"{cname}.{role}.sounds: oracle={o_snd} candidate={c_snd}")

            o_part = [(p["particle_name"], p["count"], p["raw_hex"]) for p in orole["level_particles"]]
            c_part = [(p["particle_name"], p["count"], p["raw_hex"]) for p in crole["level_particles"]]
            if o_part != c_part:
                diffs.append(f"{cname}.{role}.level_particles: oracle={o_part} candidate={c_part}")

            o_sh = [x["health"] for x in orole["set_health"]]
            c_sh = [x["health"] for x in crole["set_health"]]
            if len(o_sh) != len(c_sh) or any(abs(a - b) > 0.05 for a, b in zip(o_sh, c_sh)):
                diffs.append(f"{cname}.{role}.set_health: oracle={o_sh} candidate={c_sh}")
    return diffs


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--target", choices=("oracle", "candidate"), help="Target server to test")
    ap.add_argument("--agent", help="Path to tick-agent.jar for official Java 26.3 oracle")
    ap.add_argument("--binary", help="Path to livingworld.exe candidate")
    ap.add_argument("--port", type=int, default=39980)
    ap.add_argument("--attacker-yaw", type=float, default=ATTACKER_YAW, help="Attacker yaw in degrees")
    ap.add_argument("--punch-before-attack", action="store_true", help="Send an arm swing immediately before each attack")
    ap.add_argument("--missing-target-before-attack", action="store_true", help="Send an attack against a nonexistent entity immediately before each real attack")
    ap.add_argument("--out-dir", help="Output directory for captured trace and summary.json")
    ap.add_argument("--compare", nargs=2, metavar=("ORACLE_DIR", "CANDIDATE_DIR"))
    args = ap.parse_args()

    if args.compare:
        diffs = compare_runs(args.compare[0], args.compare[1])
        if diffs:
            print(f"COMPARISON FOUND {len(diffs)} DIFFERENCE(S):")
            for d in diffs:
                print(f"  - {d}")
            sys.exit(1)
        print("COMPARISON PASSED: oracle and candidate match across all 3 melee cases.")
        return

    agent = args.agent
    binary = args.binary
    if args.target == "oracle":
        agent = agent or str(DEFAULT_AGENT)
    elif args.target == "candidate":
        binary = binary or str(DEFAULT_BINARY)

    if bool(agent) == bool(binary):
        raise SystemExit("Specify --target oracle|candidate (or exactly one of --agent / --binary, or --compare)")
    if not args.out_dir:
        raise SystemExit("--out-dir is required when capturing")

    summary = run_capture(
        Path(args.out_dir), args.port, agent=agent, binary=binary, attacker_yaw=args.attacker_yaw,
        punch_before_attack=args.punch_before_attack,
        missing_target_before_attack=args.missing_target_before_attack,
    )
    print_summary(summary)


if __name__ == "__main__":
    main()
