#!/usr/bin/env python3
"""Physical fall damage evidence acquisition and comparison, Java protocol 777.

Runs three independent physical fall cases (safe_3 = 3.0m, small_5 = 5.0m,
big_9 = 9.0m) on either official vanilla Java 26.3 (with tick-agent.jar) or
LivingWorld, using identical vanilla-gravity movement steps and ClientTickEnd
pairs for both victim (DiffBot) and observer (Steve).
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import socket
import struct
import subprocess
import time

from contact_motion import raw_packet, varint, parse_trace
from contact_motion_fixture import CaptureBot, TraceTail, drain, next_boundary, packet_ids
from difftest import (JavaOracleServer, DEFAULT_ORACLE_JAR, _prepare_lw_workdir,
                      _wait_for_tcp_port)


REPORTS = Path(".cache/mc-26.3/generated/reports")
ORACLE_SHA1 = "33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c"
VICTIM, OBSERVER = "DiffBot", "Steve"
CASES = (("safe_3", 3.0), ("small_5", 5.0), ("big_9", 9.0))
PRE_TICKS = 4
SETTLE_TICKS = 8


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
    cmds.extend([
        (VICTIM, "setblock 2 100 0 minecraft:air"),
        (VICTIM, "setblock 2 101 0 minecraft:air"),
        (OBSERVER, "tp Steve 2.5 100 0.5"),
        (VICTIM, f"tp DiffBot 0.5 {start_y:.1f} 0.5"),
        (VICTIM, "gamemode survival DiffBot"),
    ])
    return cmds


def decode_sound(payload_hex, sound_names):
    raw = bytes.fromhex(payload_hex)
    sid_plus1, off = varint(raw, 0)
    if sid_plus1 == 0:
        slen, off = varint(raw, off)
        name = raw[off:off + slen].decode("utf-8", errors="replace")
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
    x, y, z, vol, pitch, seed = struct.unpack_from(">iiiffq", raw, off)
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
    return {"entity_id": eid, "damage_type_id": dtype,
            "damage_type": damage_names.get(dtype, f"id:{dtype}")}


def decode_set_health(payload_hex):
    raw = bytes.fromhex(payload_hex)
    hp, = struct.unpack_from(">f", raw, 0)
    food, off = varint(raw, 4)
    sat, = struct.unpack_from(">f", raw, off)
    return {"health": hp, "food": food, "saturation": sat}


def load_registries():
    regs = json.loads((REPORTS / "registries.json").read_text(encoding="utf-8"))
    sound_names = {v["protocol_id"]: k for k, v in regs["minecraft:sound_event"]["entries"].items()}
    damage_list = [p.stem for p in sorted((REPORTS.parent / "data/minecraft/damage_type").glob("*.json"))]
    damage_names = {i: name for i, name in enumerate(damage_list)}
    return sound_names, damage_names


def run_case(case_name, drop_height, out_dir, port, agent=None, binary=None):
    candidate = binary is not None
    case_dir = out_dir / case_name
    if case_dir.exists():
        shutil.rmtree(case_dir)
    case_dir.mkdir(parents=True)
    trace_path = case_dir / "trace.log"
    names = packet_ids()
    sound_names, damage_names = load_registries()
    steps = fall_trajectory(drop_height)

    oracle = proc = None
    workdir = log_file = None
    bots = {}
    records = {n: {"sent": [], "received": []} for n in (VICTIM, OBSERVER)}
    try:
        if candidate:
            workdir = _prepare_lw_workdir(12345, "127.0.0.1", port, port + 1,
                                          gamemode="creative", extra_ops=[VICTIM, OBSERVER])
            log_file = trace_path.open("wb")
            proc = subprocess.Popen(
                [str(Path(binary).resolve()), "--no-tui", "--trace-damage"],
                cwd=workdir, stdout=log_file, stderr=subprocess.STDOUT,
            )
            if not _wait_for_tcp_port("127.0.0.1", port):
                raise RuntimeError("Candidate server failed to bind port")
        else:
            agent_path = Path(agent).resolve()
            oracle = JavaOracleServer(
                jar_path=str(DEFAULT_ORACLE_JAR), port=port, echo_logs=False,
                jvm_args=[f"-javaagent:{agent_path}={trace_path.resolve()}"],
            )
            oracle.start()

        tail = TraceTail(trace_path, candidate=candidate)
        for name in (VICTIM, OBSERVER):
            bot = CaptureBot(port, name, names, records[name], candidate=candidate)
            if not bot.login():
                raise RuntimeError(f"{name} login failed")
            bots[name] = bot
            drain(list(bots.values()), 0.4)

        bot_list = [bots[VICTIM], bots[OBSERVER]]
        for actor, cmd in setup_commands(drop_height, candidate):
            if oracle:
                oracle.send_command(cmd)
            else:
                bots[actor].send_command(cmd)
            drain(bot_list, 0.15)
        drain(bot_list, 0.5)

        # Wait for trace boundary and clear setup packets.
        start_tick, _ = next_boundary(tail, bot_list, None)
        for rec in records.values():
            rec["sent"].clear()
            rec["received"].clear()
        start_ns = time.perf_counter_ns()

        last_tick = start_tick
        for idx, (y, on_ground) in enumerate(steps):
            last_tick, _ = next_boundary(tail, bot_list, last_tick)
            # Victim falls along trajectory; observer stays stationary on stone.
            bots[VICTIM].send_packet(30, struct.pack(">dddB", 0.5, y, 0.5, 1 if on_ground else 0))
            bots[VICTIM].send_packet(13, b"")
            bots[OBSERVER].send_packet(30, struct.pack(">dddB", 2.5, 100.0, 0.5, 1))
            bots[OBSERVER].send_packet(13, b"")
            drain(bot_list, 0.005)
        end_ns = time.perf_counter_ns()
        drain(bot_list, 0.3)
        tail.poll()

        victim_eid = bots[VICTIM].player_eid
        summary = {
            "case": case_name,
            "drop_height": drop_height,
            "implementation": "livingworld" if candidate else "official_java_26.3",
            "victim_eid": victim_eid,
            "observer_eid": bots[OBSERVER].player_eid,
            "victim_final_health": bots[VICTIM].health,
            "steps": len(steps),
            "start_tick": start_tick,
            "end_tick": last_tick,
        }
        for role, name in (("owner", VICTIM), ("observer", OBSERVER)):
            damage_events = []
            hurt_anims = []
            set_health = []
            sounds = []
            victim_meta = []
            victim_motion = []
            for p in records[name]["received"]:
                pname = p["packet"]
                if pname == "minecraft:damage_event":
                    d = decode_damage_event(p["payload"], damage_names)
                    if d["entity_id"] == victim_eid:
                        damage_events.append(d)
                elif pname == "minecraft:hurt_animation":
                    eid, _ = raw_packet(p["payload"])
                    if eid == victim_eid:
                        hurt_anims.append(p["payload"])
                elif pname == "minecraft:set_health":
                    set_health.append(decode_set_health(p["payload"]))
                elif pname == "minecraft:sound":
                    sounds.append(decode_sound(p["payload"], sound_names))
                elif pname == "minecraft:set_entity_data":
                    eid, body = raw_packet(p["payload"])
                    if eid == victim_eid:
                        victim_meta.append(body.hex())
                elif pname == "minecraft:set_entity_motion":
                    eid, body = raw_packet(p["payload"])
                    if eid == victim_eid:
                        victim_motion.append(body.hex())
            summary[role] = {
                "damage_events": damage_events,
                "hurt_animations": hurt_anims,
                "set_health": set_health,
                "sounds": sounds,
                "victim_metadata": victim_meta,
                "victim_motion": victim_motion,
            }
        (case_dir / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--agent", help="Path to tick-agent.jar for official Java 26.3 oracle")
    ap.add_argument("--binary", help="Path to livingworld.exe candidate")
    ap.add_argument("--port", type=int, default=39960)
    ap.add_argument("--out-dir", required=True)
    args = ap.parse_args()
    if bool(args.agent) == bool(args.binary):
        raise SystemExit("Specify exactly one of --agent or --binary")
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    results = {}
    for i, (case_name, drop_height) in enumerate(CASES):
        res = run_case(case_name, drop_height, out_dir, args.port + i * 2, agent=args.agent, binary=args.binary)
        results[case_name] = res
        print(f"{case_name}: final_hp={res['victim_final_health']} "
              f"owner_dmg={len(res['owner']['damage_events'])} "
              f"owner_hurt_anim={len(res['owner']['hurt_animations'])} "
              f"owner_sounds={[s['name'] for s in res['owner']['sounds']]} "
              f"obs_sounds={[s['name'] for s in res['observer']['sounds']]} "
              f"owner_meta={res['owner']['victim_metadata']} "
              f"owner_motion={len(res['owner']['victim_motion'])}")
    (out_dir / "all_results.json").write_text(json.dumps(results, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
