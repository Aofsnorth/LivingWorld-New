#!/usr/bin/env python3
"""Physical fatal fall death evidence acquisition, Java protocol 777.

Runs a lethal 25.0m physical fall (22.0 fall damage on 20 HP survival player)
on either official vanilla Java 26.3 (with tick-agent.jar) or LivingWorld,
using identical vanilla-gravity movement steps and ClientTickEnd pairs for both
victim (DiffBot) and observer (Steve).
"""
import argparse
import json
from pathlib import Path
import shutil
import struct
import subprocess
import time

from contact_motion import motion_vector, raw_packet, varint
from contact_motion_fixture import (
    CaptureBot,
    PACKETS as BASE_PACKETS,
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


REPORTS = Path(".cache/mc-26.3/generated/reports")
VICTIM, OBSERVER = "DiffBot", "Steve"
CASE_NAME = "fatal_25"
DROP_HEIGHT = 25.0
PRE_TICKS = 4
SETTLE_TICKS = 25

CAPTURE_PACKETS = set(BASE_PACKETS) | {
    "minecraft:remove_entities",
    "minecraft:player_combat_enter",
    "minecraft:player_combat_end",
    "minecraft:player_combat_kill",
    "minecraft:entity_event",
    "minecraft:system_chat",
    "minecraft:set_health",
    "minecraft:set_entity_data",
    "minecraft:set_entity_motion",
    "minecraft:damage_event",
    "minecraft:hurt_animation",
    "minecraft:sound",
    "minecraft:sound_entity",
    "minecraft:respawn",
    "minecraft:game_event",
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
    8: "CROAKING",
    9: "USING_TONGUE",
    10: "SITTING",
    11: "ROARING",
    12: "SNIFFING",
    13: "EMERGING",
    14: "DIGGING",
    15: "SLIDING",
    16: "SHOOTING",
    17: "INHALING",
}


class FatalFallCaptureBot(CaptureBot):
    """CaptureBot extended to record remove_entities and combat/death packets."""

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
        # Delegate to Java263Bot (grandparent) to avoid duplicate append in CaptureBot.
        super(CaptureBot, self)._handle_play_packet(pid, data)


def fall_trajectory(drop_height, floor_y=100.0):
    """Return list of (y, on_ground) using vanilla air-drag gravity."""
    start_y = floor_y + drop_height
    steps = [(start_y, False) for _ in range(PRE_TICKS)]
    y = start_y
    vy = 0.0
    while True:
        vy = (vy - 0.08) * 0.98
        ny = y + vy
        if ny <= floor_y:
            steps.append((floor_y, True))
            break
        steps.append((ny, False))
        y = ny
    steps.extend((floor_y, True) for _ in range(SETTLE_TICKS))
    return steps


def setup_commands(drop_height, candidate):
    start_y = 100.0 + drop_height
    cmds = [
        (VICTIM, "gamerule " + ("doMobSpawning" if candidate else "spawn_mobs") + " false"),
        (VICTIM, "gamerule natural_health_regeneration false"),
        (VICTIM, "gamerule " + ("randomTickSpeed" if candidate else "random_tick_speed") + " 0"),
        (VICTIM, "gamemode creative DiffBot"),
        (OBSERVER, "gamemode creative Steve"),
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
            (OBSERVER, "tp Steve 2.5 100 0.5"),
            (VICTIM, f"tp DiffBot 0.5 {start_y:.1f} 0.5"),
            (VICTIM, "gamemode survival DiffBot"),
        ]
    )
    return cmds


def _read_nbt_payload(raw, off, tag_type):
    if tag_type == 1:  # Byte
        return struct.unpack_from(">b", raw, off)[0], off + 1
    if tag_type == 2:  # Short
        return struct.unpack_from(">h", raw, off)[0], off + 2
    if tag_type == 3:  # Int
        return struct.unpack_from(">i", raw, off)[0], off + 4
    if tag_type == 4:  # Long
        return struct.unpack_from(">q", raw, off)[0], off + 8
    if tag_type == 5:  # Float
        return struct.unpack_from(">f", raw, off)[0], off + 4
    if tag_type == 6:  # Double
        return struct.unpack_from(">d", raw, off)[0], off + 8
    if tag_type == 7:  # Byte Array
        length = struct.unpack_from(">i", raw, off)[0]
        off += 4
        return list(raw[off : off + length]), off + length
    if tag_type == 8:  # String
        length = struct.unpack_from(">H", raw, off)[0]
        off += 2
        return raw[off : off + length].decode("utf-8", errors="replace"), off + length
    if tag_type == 9:  # List
        elem_type = raw[off]
        off += 1
        length = struct.unpack_from(">i", raw, off)[0]
        off += 4
        items = []
        for _ in range(length):
            val, off = _read_nbt_payload(raw, off, elem_type)
            items.append(val)
        return items, off
    if tag_type == 10:  # Compound
        obj = {}
        while off < len(raw):
            child_type = raw[off]
            off += 1
            if child_type == 0:
                break
            name_len = struct.unpack_from(">H", raw, off)[0]
            off += 2
            name = raw[off : off + name_len].decode("utf-8", errors="replace")
            off += name_len
            val, off = _read_nbt_payload(raw, off, child_type)
            obj[name] = val
        return obj, off
    if tag_type == 11:  # Int Array
        length = struct.unpack_from(">i", raw, off)[0]
        off += 4
        return list(struct.unpack_from(f">{length}i", raw, off)), off + 4 * length
    if tag_type == 12:  # Long Array
        length = struct.unpack_from(">i", raw, off)[0]
        off += 4
        return list(struct.unpack_from(f">{length}q", raw, off)), off + 8 * length
    raise ValueError(f"Unsupported NBT tag type {tag_type}")


def decode_network_nbt(raw, off=0):
    """Decode Java 1.20.2+ nameless root network NBT."""
    if off >= len(raw):
        return None, off
    tag_type = raw[off]
    off += 1
    if tag_type == 0:
        return None, off
    return _read_nbt_payload(raw, off, tag_type)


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
        "pos": [x / 8.0, y / 8.0, z / 8.0],
        "volume": round(vol, 4),
        "pitch": round(pitch, 4),
    }


def decode_damage_event(payload_hex, damage_names):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    dtype, off = varint(raw, off)
    return {
        "entity_id": eid,
        "damage_type_id": dtype,
        "damage_type": damage_names.get(dtype, f"id:{dtype}"),
    }


def decode_hurt_animation(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    yaw = struct.unpack_from(">f", raw, off)[0] if off + 4 <= len(raw) else None
    return {
        "entity_id": eid,
        "yaw": round(yaw, 4) if yaw is not None else None,
        "raw_hex": payload_hex,
    }


def decode_set_health(payload_hex):
    raw = bytes.fromhex(payload_hex)
    (hp,) = struct.unpack_from(">f", raw, 0)
    food, off = varint(raw, 4)
    (sat,) = struct.unpack_from(">f", raw, off)
    return {"health": round(hp, 4), "food": food, "saturation": round(sat, 4)}


def decode_set_entity_data(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    body = raw[off:]
    entries = []
    health = None
    pose = None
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
            elif serializer in (1, 20, 42):  # VarInt / Pose / etc.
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

    res = {
        "entity_id": eid,
        "raw_hex": body.hex(),
        "entries": entries,
    }
    if health is not None:
        res["health"] = health
    if pose is not None:
        res["pose"] = pose
    if parse_error is not None:
        res["parse_error"] = parse_error
    return res


def decode_entity_event(payload_hex):
    raw = bytes.fromhex(payload_hex)
    eid, status = struct.unpack_from(">iB", raw, 0)
    return {"entity_id": eid, "status": status, "raw_hex": payload_hex}


def decode_player_combat_kill(payload_hex):
    raw = bytes.fromhex(payload_hex)
    player_id, off = varint(raw, 0)
    message = None
    parse_error = None
    try:
        message, _ = decode_network_nbt(raw, off)
    except Exception as exc:
        parse_error = str(exc)
    res = {
        "player_id": player_id,
        "raw_hex": payload_hex,
        "message": message,
    }
    if parse_error is not None:
        res["parse_error"] = parse_error
    return res


def decode_set_entity_motion(payload_hex):
    eid, body = raw_packet(payload_hex)
    vec = None
    try:
        v, _ = motion_vector(body)
        vec = [round(c, 6) for c in v]
    except Exception:
        pass
    return {
        "entity_id": eid,
        "raw_hex": body.hex(),
        "vector": vec,
    }


def decode_system_chat(payload_hex):
    raw = bytes.fromhex(payload_hex)
    message = None
    overlay = None
    parse_error = None
    try:
        message, off = decode_network_nbt(raw, 0)
        if off < len(raw):
            overlay = bool(raw[off])
    except Exception as exc:
        parse_error = str(exc)
    res = {
        "message": message,
        "overlay": overlay,
        "raw_hex": payload_hex,
    }
    if parse_error is not None:
        res["parse_error"] = parse_error
    return res


def decode_remove_entities(payload_hex):
    raw = bytes.fromhex(payload_hex)
    count, off = varint(raw, 0)
    eids = []
    for _ in range(count):
        eid, off = varint(raw, off)
        eids.append(eid)
    return {"entity_ids": eids, "raw_hex": payload_hex}


def load_registries():
    regs = json.loads((REPORTS / "registries.json").read_text(encoding="utf-8"))
    sound_names = {
        v["protocol_id"]: k for k, v in regs["minecraft:sound_event"]["entries"].items()
    }
    damage_list = [
        p.stem for p in sorted((REPORTS.parent / "data/minecraft/damage_type").glob("*.json"))
    ]
    damage_names = {i: name for i, name in enumerate(damage_list)}
    return sound_names, damage_names


def run_case(out_dir, port, agent=None, binary=None):
    candidate = binary is not None
    case_dir = out_dir / CASE_NAME
    if case_dir.exists():
        shutil.rmtree(case_dir)
    case_dir.mkdir(parents=True)
    trace_path = case_dir / "trace.log"
    names = packet_ids()
    sound_names, damage_names = load_registries()
    steps = fall_trajectory(DROP_HEIGHT)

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
                extra_ops=[VICTIM, OBSERVER],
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

        tail = TraceTail(trace_path, candidate=candidate)
        for name in (VICTIM, OBSERVER):
            bot = FatalFallCaptureBot(port, name, names, records[name], candidate=candidate)
            if not bot.login():
                raise RuntimeError(f"{name} login failed")
            bots[name] = bot
            drain(list(bots.values()), 0.4)

        bot_list = [bots[VICTIM], bots[OBSERVER]]
        for actor, cmd in setup_commands(DROP_HEIGHT, candidate):
            if oracle:
                oracle.send_command(cmd)
            else:
                bots[actor].send_command(cmd)
            drain(bot_list, 0.15)
        drain(bot_list, 0.5)

        start_tick, _ = next_boundary(tail, bot_list, None)
        for rec in records.values():
            rec["sent"].clear()
            rec["received"].clear()

        last_tick = start_tick
        boundary_note = None
        for idx, (y, on_ground) in enumerate(steps):
            try:
                last_tick, _ = next_boundary(tail, bot_list, last_tick)
            except RuntimeError as exc:
                # If dead victim stops emitting trace boundaries during settle ticks,
                # continue draining at 50ms/tick so post-death packets are still captured.
                boundary_note = f"step {idx}: {exc}"
                drain(bot_list, 0.05)
            bots[VICTIM].send_packet(
                30, struct.pack(">dddB", 0.5, y, 0.5, 1 if on_ground else 0)
            )
            bots[VICTIM].send_packet(13, b"")
            bots[OBSERVER].send_packet(30, struct.pack(">dddB", 2.5, 100.0, 0.5, 1))
            bots[OBSERVER].send_packet(13, b"")
            drain(bot_list, 0.005)
        drain(bot_list, 0.4)
        tail.poll()

        victim_eid = bots[VICTIM].player_eid
        observer_eid = bots[OBSERVER].player_eid
        summary = {
            "case": CASE_NAME,
            "drop_height": DROP_HEIGHT,
            "implementation": "livingworld" if candidate else "official_java_26.3",
            "victim_eid": victim_eid,
            "observer_eid": observer_eid,
            "victim_final_health": bots[VICTIM].health,
            "steps": len(steps),
            "start_tick": start_tick,
            "end_tick": last_tick,
        }
        if boundary_note:
            summary["boundary_note"] = boundary_note

        for role, name in (("owner", VICTIM), ("observer", OBSERVER)):
            damage_events = []
            hurt_anims = []
            set_health = []
            sounds = []
            set_entity_data = []
            entity_events = []
            player_combat_kill = []
            set_entity_motion = []
            system_chat = []
            remove_entities = []
            timeline = []

            for p in records[name]["received"]:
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
                elif pname == "minecraft:set_entity_data":
                    d = decode_set_entity_data(payload)
                    if d["entity_id"] == victim_eid:
                        set_entity_data.append(d)
                        timeline.append({"packet": pname, "data": d})
                elif pname == "minecraft:entity_event":
                    d = decode_entity_event(payload)
                    if d["entity_id"] == victim_eid:
                        entity_events.append(d)
                        timeline.append({"packet": pname, "data": d})
                elif pname == "minecraft:player_combat_kill":
                    d = decode_player_combat_kill(payload)
                    player_combat_kill.append(d)
                    timeline.append({"packet": pname, "data": d})
                elif pname == "minecraft:set_entity_motion":
                    d = decode_set_entity_motion(payload)
                    if d["entity_id"] == victim_eid:
                        set_entity_motion.append(d)
                        timeline.append({"packet": pname, "data": d})
                elif pname == "minecraft:system_chat":
                    d = decode_system_chat(payload)
                    system_chat.append(d)
                    timeline.append({"packet": pname, "data": d})
                elif pname == "minecraft:remove_entities":
                    d = decode_remove_entities(payload)
                    if victim_eid in d["entity_ids"]:
                        remove_entities.append(d)
                        timeline.append({"packet": pname, "data": d})

            summary[role] = {
                "damage_event": damage_events,
                "hurt_animation": hurt_anims,
                "set_health": set_health,
                "sound": sounds,
                "set_entity_data": set_entity_data,
                "entity_event": entity_events,
                "player_combat_kill": player_combat_kill,
                "set_entity_motion": set_entity_motion,
                "system_chat": system_chat,
                "remove_entities": remove_entities,
                "timeline": timeline,
            }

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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--agent", help="Path to tick-agent.jar for official Java 26.3 oracle")
    ap.add_argument("--binary", help="Path to livingworld.exe candidate")
    ap.add_argument("--port", type=int, default=39992)
    ap.add_argument("--out-dir", required=True)
    args = ap.parse_args()
    if bool(args.agent) == bool(args.binary):
        raise SystemExit("Specify exactly one of --agent or --binary")
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    res = run_case(out_dir, args.port, agent=args.agent, binary=args.binary)
    (out_dir / "all_results.json").write_text(
        json.dumps({CASE_NAME: res}, indent=2), encoding="utf-8"
    )
    print(
        f"{CASE_NAME} ({res['implementation']}): final_hp={res['victim_final_health']} "
        f"owner_packets={[e['packet'] for e in res['owner']['timeline']]} "
        f"observer_packets={[e['packet'] for e in res['observer']['timeline']]}"
    )


if __name__ == "__main__":
    main()
