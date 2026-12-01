#!/usr/bin/env python3
"""Physical fire block -> dry residual burn -> water extinguish, Java protocol 777.

Use existing artifacts only; no builds. Fixed observation windows are fixture
inputs, NOT expected damage counts, burn duration or physics constants.
Commands configure rules, blocks, mode and position, never /damage or effect grants.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import shutil
import socket
import struct
import subprocess
import time

from contact_motion import DAMAGE, MOTION, raw_packet, varint, vector, parse_trace, packet_names
from contact_motion_fixture import CaptureBot, TraceTail, drain, next_boundary, packet_ids, POSITIONS
from contact_motion_matched import packet_profile, require
from difftest import (JavaOracleServer, DEFAULT_ORACLE_JAR, _prepare_lw_workdir,
                      _wait_for_tcp_port, unpack_section_pos)


REPORTS = Path(".cache/mc-26.3/generated/reports")
ORACLE_SHA1 = "33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c"
VICTIM, OBSERVER = "DiffBot", "Steve"
NAMES = {"victim": VICTIM, "observer": OBSERVER}
# Bounded exposure windows. Do not interpret lengths as vanilla timer values.
PHASES = (("baseline", 6, None), ("contact", 24, "fire"),
          ("residual", 30, "air"), ("extinguish", 24, "water"))
INTERRUPTED_PHASES = (("baseline", 6, None), ("precontact", 8, "fire"),
                      ("gap", 6, "air"), ("contact", 24, "fire"),
                      ("residual", 30, "air"), ("extinguish", 24, "water"))
RESISTANT_PHASES = (("baseline", 6, None), ("contact", 20, "fire"),
                    ("residual", 30, "air"), ("extinguish", 24, "water"))
TOTAL = sum(n for _, n, _ in PHASES)
LIMITATIONS = [
    "Physical exposure is established by block update wire and sampled position, not direct collision-volume instrumentation.",
    "Block command offer/received update is not an authoritative command processing tick.",
    "Oracle doTick and candidate environment phases are not identical; candidate push is not deltaMovement.",
    "Fixed observation windows do not measure full natural burn expiry or establish a general timer formula.",
    "Headless stationary packets are not full client physics. No real-time synchronization barrier.",
    "Strict original wire comparison retains entity IDs and random sound seeds; normalized target-body diagnostic is separate.",
    "All measured sounds are retained, including unrelated ambient sounds; their equality is a strict diagnostic, not attribution.",
    "The candidate randomTickSpeed rule is not proof that world random ticks are suppressed.",
]


def registry():
    blocks = json.loads((REPORTS / "blocks.json").read_text(encoding="utf-8"))
    block_ids = {name: {s["id"] for s in blocks["minecraft:" + name]["states"]}
                 for name in ("fire", "air", "water", "netherrack", "stone")}
    damage = [p.stem for p in sorted((REPORTS.parent / "data/minecraft/damage_type").glob("*.json"))]
    require("in_fire" in damage and "on_fire" in damage, "missing official fire damage types")
    return block_ids, {i: name for i, name in enumerate(damage)}


def schedule(phases=PHASES):
    steps = []
    for phase, count, block in phases:
        for i in range(count):
            steps.append({"step": len(steps), "phase": phase,
                          "command": f"setblock 0 100 0 minecraft:{block}" if block and i == 0 else None})
    return steps


def setup(candidate, resistant=False):
    # Netherrack keeps physical fire present; solid containment limits water.
    commands = [("DiffBot", "gamerule " + ("doMobSpawning" if candidate else "spawn_mobs") + " false"),
                ("DiffBot", "gamerule natural_health_regeneration false"),
                ("DiffBot", "gamerule " + ("randomTickSpeed" if candidate else "random_tick_speed") + " 0"),
                ("DiffBot", "gamemode creative DiffBot"), ("Steve", "gamemode creative Steve")]
    commands += [(VICTIM, f"setblock {x} {y} {z} minecraft:stone")
                 for y in (100, 101) for x, z in ((-1, 0), (1, 0), (0, -1), (0, 1))]
    commands += [(VICTIM, "setblock 0 99 0 minecraft:netherrack"),
                 (VICTIM, "setblock 0 100 0 minecraft:stone"),
                 (VICTIM, "setblock 0 100 0 minecraft:air"),
                 (VICTIM, "setblock 0 101 0 minecraft:air"),
                 (VICTIM, "setblock 2 99 0 minecraft:stone"),
                 (VICTIM, "setblock 2 100 0 minecraft:air"),
                 (VICTIM, "setblock 2 101 0 minecraft:air"),
                 (OBSERVER, "tp Steve 2.5 100 0.5"),
                 (VICTIM, "tp DiffBot 0.5 100 0.5"),
                 (VICTIM, "gamemode survival DiffBot")]
    if resistant:
        commands.append((VICTIM, "effect give DiffBot minecraft:fire_resistance 60 0 true"))
    return commands


def block_update(packet):
    raw = bytes.fromhex(packet["payload"])
    require(len(raw) >= 9, "truncated block update")
    packed, = struct.unpack_from(">Q", raw)
    def signed(n, bits):
        return n - (1 << bits) if n & (1 << (bits - 1)) else n
    xyz = (signed(packed >> 38, 26), signed(packed & 4095, 12),
           signed((packed >> 12) & 0x3ffffff, 26))
    state, end = varint(raw, 8)
    require(end == len(raw), "trailing block update bytes")
    return xyz, state


def block_updates(packet):
    if packet["packet"] == "minecraft:block_update":
        return [block_update(packet)]
    raw = bytes.fromhex(packet["payload"])
    require(len(raw) >= 9, "truncated section update")
    sx, sy, sz = unpack_section_pos(struct.unpack_from(">Q", raw)[0])
    count, off = varint(raw, 8)
    require(count <= len(raw) - off, "invalid section update count")
    rows = []
    for _ in range(count):
        # A packed section state is a nonnegative VarLong.
        value = 0
        for shift in range(0, 63, 7):
            require(off < len(raw), "truncated section state")
            byte = raw[off]
            off += 1
            value |= (byte & 127) << shift
            if not byte & 128:
                require(shift == 0 or byte != 0, "noncanonical section state")
                break
        else:
            raise ValueError("section state overflow")
        local = value & 4095
        rows.append(((sx * 16 + (local >> 8), sy * 16 + (local & 15),
                      sz * 16 + ((local >> 4) & 15)), value >> 12))
    require(off == len(raw), "trailing section update bytes")
    return rows


def feedback_wire(received, identities, start, end):
    """Retain measured raw HUD, target metadata/events and sounds.

    Sounds are not attributed to a player by guessing their seed or source.
    All received sounds inside the measured window are kept.
    """
    rows = []
    for p in received:
        if not start <= p["ns"] <= end:
            continue
        packet = p["packet"]
        target = None
        if packet in ("minecraft:set_entity_data", "minecraft:hurt_animation"):
            target, _ = raw_packet(p["payload"])
        elif packet == "minecraft:entity_event":
            target, _ = struct.unpack(">iB", bytes.fromhex(p["payload"]))
        elif packet not in ("minecraft:set_health", "minecraft:sound", "minecraft:sound_entity"):
            continue
        if target is not None and target not in identities.values():
            continue
        rows.append({"packet": packet, "target_id": target, "payload": p["payload"], "ns": p["ns"]})
    return rows


def command_text(packet):
    raw = bytes.fromhex(packet["payload"])
    size, off = varint(raw)
    require(off + size == len(raw), "invalid offered command")
    return raw[off:].decode("utf-8")


def observed(report, tail, block_ids, damage_names, phases=PHASES):
    """Acquisition checks; candidate lack of ignition is a behavior failure,
    not a reason to discard its otherwise complete raw capture."""
    total = sum(n for _, n, _ in phases)
    resistant = phases == RESISTANT_PHASES
    require(len(report["dispatches"]) == total, "incomplete phase schedule")
    candidate = report["implementation"] == "candidate"
    require(candidate or {"READY", "PLAYER_READY"} <= tail.ready, "oracle trace not ready")
    first = report["dispatches"][0]["after_tick"]
    last = first + total
    require(report["final_boundary"] == last, "wrong final boundary")
    actions = schedule(phases)
    require(report["schedule"] == actions, "saved plan mismatch")
    for row, action in zip(report["dispatches"], actions):
        require(all(row[k] == v for k, v in action.items()), "phase dispatch mismatch")
        require(row["after_tick"] == first + action["step"] and row["following_boundary"] == first + action["step"] + 1,
                "missed phase boundary")
    identities = {name: report["clients"][name]["entity_id"] for name in POSITIONS}
    require(all(type(e) is int and e >= 0 for e in identities.values()) and len(set(identities.values())) == 2,
            "invalid fixture entity identities")
    require(any(p["packet"] == "minecraft:add_entity" and raw_packet(p["payload"])[0] == identities[VICTIM]
                and p["ns"] < report["dispatches"][0]["boundary_observed_ns"]
                for p in report["clients"][OBSERVER]["received"]),
            "observer lacks victim spawn evidence before exposure")
    states = [s for s in tail.states if first <= s["tick"] <= last]
    profiles = {}
    for name, pos in POSITIONS.items():
        phases = {}
        for when in ("before", "after"):
            rows = [s for s in states if s["name"] == name and s["phase"] == tail.phase + ":" + when]
            require([s["tick"] for s in rows] == list(range(first, last + 1)), "missing/duplicate state phase")
            for row in rows:
                require(int(row["entity"]) == identities[name] and vector(row["pos"]) == pos,
                        "fixture position or entity changed")
                require(math.isfinite(float(row["health"])) and float(row["health"]) > 0,
                        "nonlethal fixture invalid")
                require(row["onFire"] in ("true", "false"), "invalid fire state")
                int(row["fireTicks"])
            phases[when] = rows
        require(float(phases["after"][0]["health"]) == 20 and phases["after"][0]["onFire"] == "false",
                "fixture did not start healthy and unburned")
        profiles[name] = phases
        sent = report["clients"][name]["sent"]
        expected = [(30, struct.pack(">dddB", *pos, 1).hex()), (13, "")] * total
        require([(p["id"], p["payload"]) for p in sent if p["id"] in (30, 13)] == expected,
                "offered movement mismatch")
        commands = [command_text(p) for p in sent if p["id"] == 7]
        planned = [cmd for sender, cmd in setup(candidate, resistant) if sender == name]
        planned += [a["command"] for a in actions if a["command"] and name == VICTIM]
        require(commands == planned, "unexpected/missing offered command (no damage substitution allowed)")
    # Independent block update evidence for each transition, on BOTH clients.
    updates = {}
    starts = [r for r in report["dispatches"] if r["command"]]
    for name in POSITIONS:
        received = report["clients"][name]["received"]
        blocks = [(p, xyz, sid) for p in received
                  if p["packet"] in ("minecraft:block_update", "minecraft:section_blocks_update")
                  for xyz, sid in block_updates(p)]
        setup_end = report["dispatches"][0]["boundary_observed_ns"]
        initial = [(p, xyz, sid) for p, xyz, sid in blocks if p["ns"] < setup_end]
        geometry = [((0, 99, 0), "netherrack"), ((0, 100, 0), "air"), ((2, 99, 0), "stone")]
        geometry += [((x, y, z), "stone")
                     for y in (100, 101) for x, z in ((-1, 0), (1, 0), (0, -1), (0, 1))]
        for xyz, expected in geometry:
            seen = [sid for _, at, sid in initial if at == xyz]
            require(seen and seen[-1] in block_ids[expected], f"{name}: missing setup {xyz} {expected} update")
        updates[name] = []
        for i, start in enumerate(starts):
            expected = start["command"].split(":")[-1]
            lo = start["command_send_ns"]
            hi = starts[i+1]["command_send_ns"] if i+1 < len(starts) else report["settled_ns"]
            matching = [(p, sid) for p, xyz, sid in blocks if xyz == (0, 100, 0) and lo <= p["ns"] < hi]
            require(matching and all(sid in block_ids[expected] for _, sid in matching),
                    f"{name}: missing/wrong {expected} block transition wire")
            updates[name].append({"phase": start["phase"], "updates": [p for p, _ in matching]})
    # Validate actual mode feedback; not a substitute for authoritative mode.
    modes = [p for p in report["clients"][VICTIM]["received"]
             if p["packet"] == "minecraft:game_event" and p["payload"] == "0300000000"]
    require(modes, "missing victim survival mode feedback")
    lines = tail.path.read_text(encoding="utf-8").splitlines()
    enqueue, _ = parse_trace(lines, identities[VICTIM], NAMES, packet_names())
    packets, feedback = {}, {}
    for role, name in NAMES.items():
        received = [p for p in report["clients"][name]["received"]
                    if p["packet"] in (DAMAGE, MOTION) and raw_packet(p["payload"])[0] == identities[VICTIM]]
        events = packet_profile(enqueue[role], received, first)
        require(all(0 <= e["offset"] <= total + 1 for e in events), "target event outside measured window")
        for e in events:
            if e["packet"] == DAMAGE:
                body = bytes.fromhex(e["body"])
                cause, end = varint(body)
                _, end = varint(body, end)
                _, end = varint(body, end)
                require(cause in damage_names and body[end:] != b"" and
                        (body[end:] == b"\x00" or (body[end] == 1 and len(body) == end + 25)),
                        "unknown/truncated damage cause or source")
                e["damage_type"] = damage_names[cause]
        packets[role] = events
        feedback[role] = feedback_wire(report["clients"][name]["received"], identities,
                                       report["dispatches"][0]["boundary_observed_ns"], report["settled_ns"])
    boundaries = {r["phase"]: r["step"] for r in starts}
    after = profiles[VICTIM]["after"]
    failures = resistant_behavior(after, packets, first, boundaries) if resistant else behavior(after, packets, first, boundaries, updates)
    if any(s["onFire"] == "true" or float(s["health"]) != 20 for s in profiles[OBSERVER]["after"]):
        failures.append("dry observer was burned or damaged")
    return {"first_boundary": first, "identities": identities, "states": states, "block_transitions": updates,
            "packets": packets, "feedback": feedback, "phase_boundaries": boundaries, "behavior_failures": failures,
            "motion_state_available": bool(profiles[VICTIM]["after"])
                and all("motion" in row for row in profiles[VICTIM]["after"]),
            "extinguish_observed_offset": first_clear_offset(after, first, boundaries["extinguish"])}


def first_clear_offset(after, first, water):
    return next((s["tick"] - first for s in after[water+1:]
                 if s["onFire"] == "false" and int(s["fireTicks"]) <= 0), None)


def behavior(after, packets, first, boundaries, updates):
    """Evidence requirements, not numeric damage/timer expectations."""
    failures = []
    c, r, w = (boundaries[k] for k in ("contact", "residual", "extinguish"))
    cleared = first_clear_offset(after, first, w)
    for role, events in packets.items():
        hits = [e for e in events if e["packet"] == DAMAGE]
        transitions = dict(zip(boundaries, updates[NAMES[role]], strict=True))
        contact_ns, residual_ns, water_ns = (
            transitions[phase]["updates"][0]["ns"] for phase in ("contact", "residual", "extinguish"))
        if "precontact" in boundaries:
            pc, gap = boundaries["precontact"], boundaries["gap"]
            pre_ns, gap_ns = (transitions[phase]["updates"][0]["ns"] for phase in ("precontact", "gap"))
            if not any(pc < e["offset"] <= gap and pre_ns <= e["wire_ns"] < gap_ns
                       and e["damage_type"] == "in_fire" for e in hits):
                failures.append(f"{role}: no first physical contact damage")
        if not any(c < e["offset"] <= r and contact_ns <= e["wire_ns"] < residual_ns
                   and e["damage_type"] == "in_fire" for e in hits):
            failures.append(f"{role}: no physical in_fire contact damage")
        if not any(r < e["offset"] <= w and residual_ns <= e["wire_ns"] < water_ns
                   and e["damage_type"] == "on_fire" for e in hits):
            failures.append(f"{role}: no residual on_fire damage on dry block")
        if cleared is not None and any(e["offset"] > cleared for e in hits):
            failures.append(f"{role}: damage after observed extinguish")
    burning = lambda s: s["onFire"] == "true"
    if not any(burning(s) for s in after if c < s["tick"] - first <= r):
        failures.append("no actual ignition during fire contact")
    if not any(burning(s) for s in after if r < s["tick"] - first <= w):
        failures.append("no actual residual burn after fire removal")
    # Must still be burning just before the water is offered; otherwise a
    # naturally expired fire timer could be mistaken for extinguishing.
    if not burning(after[w]) or int(after[w]["fireTicks"]) <= 0:
        failures.append("not burning at water offer; cannot establish extinguish")
    if cleared is None or any(burning(s) or int(s["fireTicks"]) > 0 for s in after[cleared:]):
        failures.append("no sustained extinguish observed in water")
    for label, lo, hi in (("contact", c, r), ("residual", r, w)):
        if not any(float(b["health"]) < float(a["health"]) for a, b in zip(after[lo:hi], after[lo+1:hi+1])):
            failures.append(f"no measured victim HP loss during {label}")
    if cleared is not None and any(float(b["health"]) < float(a["health"])
                                   for a, b in zip(after[cleared:], after[cleared+1:])):
        failures.append("victim HP loss after observed extinguish")
    if [(e["offset"], e["damage_type"]) for e in packets["victim"] if e["packet"] == DAMAGE] != [
            (e["offset"], e["damage_type"]) for e in packets["observer"] if e["packet"] == DAMAGE]:
        failures.append("victim/observer damage enqueue evidence differs")
    return failures


def resistant_behavior(after, packets, first, boundaries):
    failures = []
    if any(float(s["health"]) != 20 for s in after):
        failures.append("fire-resistant victim lost health")
    if any(e["packet"] == DAMAGE for events in packets.values() for e in events):
        failures.append("fire-resistant victim received damage packet")
    # The state and wire comparator decides ignition/extinguish parity; do not
    # infer the timer from the effect description.
    return failures


def capture(args, directory, block_ids, damage_names, phases=PHASES):
    candidate = bool(args.binary)
    trace = directory / ("candidate.log" if candidate else "oracle.tsv")
    report = {"implementation": "candidate" if candidate else "official_java_26.3",
              "complete": False, "dispatches": [], "clients": {}, "commands": [],
              "limitations": LIMITATIONS, "trace": trace.name, "schedule": schedule(phases)}
    tail = TraceTail(trace, candidate)
    oracle = proc = workdir = log = None
    bots = []
    try:
        with socket.socket() as check:
            check.bind(("127.0.0.1", args.port))
        if candidate:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as check:
                check.bind(("127.0.0.1", args.port + 1))
            binary = args.binary.resolve(strict=True)
            report["binary_sha256"] = hashlib.sha256(binary.read_bytes()).hexdigest()
            workdir = _prepare_lw_workdir(12345, "127.0.0.1", args.port, args.port+1, gamemode="creative")
            log = trace.open("wb")
            proc = subprocess.Popen([str(binary), "--no-tui", "--trace-damage"], cwd=workdir,
                                    stdout=log, stderr=subprocess.STDOUT)
            require(_wait_for_tcp_port("127.0.0.1", args.port), "candidate did not listen")
        else:
            jar, agent = args.jar.resolve(strict=True), args.agent.resolve(strict=True)
            report["jar_sha1"] = hashlib.sha1(jar.read_bytes()).hexdigest()
            require(report["jar_sha1"] == ORACLE_SHA1, "wrong official jar")
            report["agent_sha256"] = {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                                      for p in (agent, agent.with_name("tick-sink.jar"))}
            oracle = JavaOracleServer(jar_path=str(jar), port=args.port, echo_logs=False,
                                      jvm_args=[f"-javaagent:{agent}={trace.resolve()}"])
            oracle.start()
        names = packet_ids()
        for name in POSITIONS:
            record = {"sent": [], "received": []}
            report["clients"][name] = record
            # candidate=True requests raw block updates on either implementation.
            bot = CaptureBot(args.port, name, names, record, candidate=True)
            bots.append(bot)
            require(bot.login(), f"{name} failed login")
            bot.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            drain(bots, 2)
            record["entity_id"] = bot.player_eid
            if oracle:
                report["commands"].append({"console": f"op {name}", "response": oracle.send_command(f"op {name}")})
        by_name = {b.username: b for b in bots}
        for name, cmd in setup(candidate, phases == RESISTANT_PHASES):
            report["commands"].append({"sender": name, "command": cmd})
            by_name[name].send_command(cmd)
            drain(bots, .15)
        require(all(b._sent_player_loaded and b.chunks_received and tuple(b.pos) == POSITIONS[b.username]
                    for b in bots), "login/teleport confirmation missing")
        old = tail.boundaries()
        tick, seen = next_boundary(tail, bots, old[-1] if old else None)
        for action in schedule(phases):
            row = {**action, "after_tick": tick, "boundary_observed_ns": seen}
            report["dispatches"].append(row)
            if action["command"]:
                row["command_send_ns"] = time.perf_counter_ns()
                bots[0].send_command(action["command"])
            for bot in bots:
                bot.move_to(*POSITIONS[bot.username], on_ground=True)
            row["complete_ns"] = time.perf_counter_ns()
            require(row["complete_ns"] - seen <= 15_000_000, "late offered dispatch")
            tick, seen = next_boundary(tail, bots, tick)
            row["following_boundary"] = tick
        report["final_boundary"] = tick
        drain(bots, .2)
        report["settled_ns"] = time.perf_counter_ns()
        tail.poll()
        report["profile"] = observed(report, tail, block_ids, damage_names, phases)
        report["complete"] = True
    except Exception as exc:
        report["error"] = f"{type(exc).__name__}: {exc}"
    finally:
        for bot in bots:
            bot.close()
        try:
            if oracle:
                oracle.stop()
            if proc:
                proc.terminate()
                try:
                    proc.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
        finally:
            if oracle:
                (directory / "oracle.log").write_text("\n".join(oracle.logs), encoding="utf-8")
            if log:
                log.close()
            if workdir:
                shutil.rmtree(workdir, ignore_errors=True)
            report["observed_states"] = tail.states
            if trace.exists():
                report["trace_sha256"] = hashlib.sha256(trace.read_bytes()).hexdigest()
            (directory / "capture.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    return report


def compare(a, b):
    focused_failures = [f"oracle: {x}" for x in a["behavior_failures"]]
    focused_failures += [f"candidate: {x}" for x in b["behavior_failures"]]
    strict_failures = []
    motion_available = a["motion_state_available"] and b["motion_state_available"]
    if not motion_available:
        focused_failures.append("comparable internal motion state unavailable")
    states = {}
    for name in POSITIONS:
        def projection(p):
            return [(s["tick"] - p["first_boundary"], s["phase"].split(":")[-1],
                     s["pos"], s.get("onGround"), float(s["health"]), int(s["fireTicks"]), s["onFire"],
                     int(s["air"]) if "air" in s else None,
                     vector(s["motion"]) if motion_available else None)
                    for s in p["states"] if s["name"] == name and s["phase"] in
                    ("doTick:before", "doTick:after", "environment:before", "environment:after")]
        states[name] = {"oracle": projection(a), "candidate": projection(b)}
        if states[name]["oracle"] != states[name]["candidate"]:
            focused_failures.append(f"{name}: relative fire/health/position/motion state differs")
    packets, feedback = {}, {}
    for role in NAMES:
        def project(p, full):
            return [(e["offset"], e["packet"], e["payload" if full else "body"]) for e in p["packets"][role]]
        packets[role] = {"original_match": project(a, True) == project(b, True),
                         "body_match": project(a, False) == project(b, False),
                         "oracle": a["packets"][role], "candidate": b["packets"][role]}
        if not packets[role]["original_match"]:
            strict_failures.append(f"{role}: original damage/motion wire differs")
        if not packets[role]["body_match"]:
            focused_failures.append(f"{role}: focused damage/motion packet body or order differs")
        aa, bb = a["feedback"][role], b["feedback"][role]
        match = [(p["packet"], p["payload"]) for p in aa] == [(p["packet"], p["payload"]) for p in bb]
        def semantic(events):
            result, random_sound_fields = [], []
            for event in events:
                packet, payload = event["packet"], bytes.fromhex(event["payload"])
                if packet == "minecraft:set_entity_data":
                    _, end = varint(payload)
                    result.append((packet, payload[end:]))
                elif packet == "minecraft:sound":
                    holder, end = varint(payload)
                    category, end = varint(payload, end)
                    xyz = struct.unpack_from(">iii", payload, end)
                    end += 12
                    volume, pitch = struct.unpack_from(">ff", payload, end)
                    end += 8
                    seed = struct.unpack_from(">q", payload, end)[0]
                    require(end + 8 == len(payload), "malformed sound feedback payload")
                    result.append((packet, holder, category, xyz, volume))
                    random_sound_fields.append({"holder": holder, "pitch": pitch, "seed": seed})
                else:
                    result.append((packet, payload))
            return result, random_sound_fields
        semantic_a, random_a = semantic(aa)
        semantic_b, random_b = semantic(bb)
        semantic_match = semantic_a == semantic_b
        feedback[role] = {"original_match": match, "semantic_match": semantic_match,
                          "oracle_random_sound_fields": random_a, "candidate_random_sound_fields": random_b,
                          "oracle": aa, "candidate": bb}
        if not match:
            strict_failures.append(f"{role}: measured HUD/metadata/events/sounds raw wire differs")
        if not semantic_match:
            focused_failures.append(f"{role}: HUD/metadata/sound identity, recipient or order differs")
    def block_projection(transitions):
        return {name: [(entry["phase"], [(p["packet"], p["payload"]) for p in entry["updates"]])
                       for entry in rows] for name, rows in transitions.items()}
    block_match = block_projection(a["block_transitions"]) == block_projection(b["block_transitions"])
    if not block_match:
        focused_failures.append("block transition state/update evidence differs")
    extinguish_match = a["extinguish_observed_offset"] == b["extinguish_observed_offset"]
    if not extinguish_match:
        focused_failures.append("water extinguish transition tick differs")
    # Separate deterministic prefix gate: after ignition the actual level
    # RNG is not shared across implementations. Do not relax the full gate.
    def ignition_prefix(p):
        rows = sorted((s for s in p["states"] if s["name"] == VICTIM
                       and s["phase"] in ("doTick:after", "environment:after")),
                      key=lambda s: s["tick"])
        ignition = next((s["tick"] - p["first_boundary"] for s in rows if s["onFire"] == "true"), None)
        if ignition is None:
            return None
        prefix = [(s["tick"] - p["first_boundary"], int(s["fireTicks"]),
                   s["onFire"], float(s["health"]), s["pos"])
                  for s in rows if s["tick"] - p["first_boundary"] <= ignition]
        packets = {role: [(e["offset"], e["packet"], e["body"]) for e in p["packets"][role]
                          if e["offset"] <= ignition] for role in NAMES}
        return {"ignition_offset": ignition, "states": prefix, "packets": packets}

    prefix_a, prefix_b = ignition_prefix(a), ignition_prefix(b)
    prefix_match = prefix_a is not None and prefix_a == prefix_b
    failures = focused_failures + strict_failures
    return {"ok": not failures, "focused_ok": not focused_failures, "strict_ok": not strict_failures,
            "focused_failures": focused_failures, "strict_failures": strict_failures,
            "failures": failures, "states": states, "packets": packets,
            "feedback": feedback, "identities": {"oracle": a["identities"], "candidate": b["identities"]},
            "extinguish_offsets": {"oracle": a["extinguish_observed_offset"], "candidate": b["extinguish_observed_offset"]},
            "block_transitions": {"oracle": a["block_transitions"], "candidate": b["block_transitions"]},
            "motion_state": "compared" if motion_available else "unavailable",
            "deterministic_ignition_prefix": {"ok": prefix_match, "oracle": prefix_a, "candidate": prefix_b},
            "focused_sound_scope": "event holder/category/position/volume/recipient/order; random pitch and seed remain strict raw differences and are not certified by focused_ok",
            "unverified": ["random sound pitch/seed distribution", "fatal/mixed-source fire", "fire resistance and other hot blocks"],
            "limitations": LIMITATIONS, "scope": "physical fire/residual/water state, damage/motion and measured raw HUD/metadata/events/sounds"}


def load_profile(path, candidate, block_ids, damage_names, phases=PHASES):
    report = json.loads((path / "capture.json").read_text(encoding="utf-8"))
    require(report["complete"] is True and not report.get("error"), "incomplete capture")
    require(report["implementation"] == ("candidate" if candidate else "official_java_26.3"), "wrong capture kind")
    require(bool(report.get("binary_sha256")) if candidate else report.get("jar_sha1") == ORACLE_SHA1, "missing provenance")
    trace = path / report["trace"]
    require(hashlib.sha256(trace.read_bytes()).hexdigest() == report["trace_sha256"], "trace hash mismatch")
    tail = TraceTail(trace, candidate)
    tail.poll()
    return observed(report, tail, block_ids, damage_names, phases)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--agent", type=Path)
    group.add_argument("--binary", type=Path)
    group.add_argument("--compare", nargs=2, type=Path)
    parser.add_argument("--jar", type=Path, default=Path(DEFAULT_ORACLE_JAR))
    parser.add_argument("--port", type=int, default=39960)
    parser.add_argument("--scenario", choices=("continuous", "interrupted", "resistant"), default="continuous")
    parser.add_argument("--out", type=Path, required=True, help="fresh capture directory or comparison JSON")
    args = parser.parse_args()
    phases = {"continuous": PHASES, "interrupted": INTERRUPTED_PHASES, "resistant": RESISTANT_PHASES}[args.scenario]
    block_ids, damage_names = registry()
    if args.compare:
        try:
            result = compare(load_profile(args.compare[0], False, block_ids, damage_names, phases),
                             load_profile(args.compare[1], True, block_ids, damage_names, phases))
            result["scenario"] = args.scenario
        except (OSError, RuntimeError, ValueError, KeyError, TypeError, IndexError, struct.error) as exc:
            result = {"ok": False, "acquisition_error": str(exc), "limitations": LIMITATIONS}
        args.out.write_text(json.dumps(result, indent=2), encoding="utf-8")
        print(result["acquisition_error"] if "acquisition_error" in result else
              f"FOCUSED {'PASS' if result['focused_ok'] else 'FAIL'}; "
              f"STRICT {'PASS' if result['strict_ok'] else 'FAIL'}: " + "; ".join(result["failures"]))
        return 2 if "acquisition_error" in result else int(not result["ok"])
    if not 39800 <= args.port < 65535:
        parser.error("use isolated ports >=39800")
    args.out.mkdir(parents=True, exist_ok=False)
    report = capture(args, args.out.resolve(), block_ids, damage_names, phases)
    print(report.get("error", "; ".join(report.get("profile", {}).get("behavior_failures", [])) or "PASS"))
    return 2 if not report["complete"] else int(bool(report["profile"]["behavior_failures"]))


if __name__ == "__main__":
    raise SystemExit(main())
