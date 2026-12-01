#!/usr/bin/env python3
"""Isolated Java 26.3 command/effect regression; retain both clients' raw packets.

Run only after the benchmark window is released. Command mode deliberately
fails if /damage is unavailable. Cactus mode separately prepares damaged health
via contact so an unsupported command cannot mask the instant-health bug.
"""
import argparse
import hashlib
import json
import re
import select
import shutil
import struct
import subprocess
import time
from pathlib import Path

from damage_feedback import TraceBot
from difftest import (DEFAULT_ORACLE_JAR, JavaOracleServer, JAVA_PROTOCOL,
                      _prepare_lw_workdir, _wait_for_tcp_port, decode_varint_from_buf)

ORACLE_SHA1 = "33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c"
OWNER = "EffectOwner"
OBSERVER = "EffectObserver"
REPORTS = Path(".cache/mc-26.3/generated/reports")
HEALTH_INDEX = 9
FLOAT_SERIALIZER = 3


def packet_health(packet):
    data = bytes.fromhex(packet["payload"])
    if packet["packet"] != "minecraft:set_health":
        raise ValueError("Not SetHealth")
    health, = struct.unpack_from(">f", data)
    food, offset = decode_varint_from_buf(data, 4)
    if len(data) != offset + 4:
        raise ValueError("Malformed SetHealth")
    saturation, = struct.unpack_from(">f", data, offset)
    return {"health": health, "food": food, "saturation": saturation}


def health_metadata(packet, eid):
    """Parse simple metadata entries; unknown serializers are not guessed."""
    if packet["packet"] != "minecraft:set_entity_data":
        return None
    data = bytes.fromhex(packet["payload"])
    target, offset = decode_varint_from_buf(data)
    if target != eid:
        return None
    health = None
    while offset < len(data):
        index = data[offset]
        offset += 1
        if index == 255:
            if offset != len(data):
                raise ValueError("Trailing metadata bytes")
            return health
        serializer, offset = decode_varint_from_buf(data, offset)
        if index == HEALTH_INDEX and serializer == FLOAT_SERIALIZER:
            health, = struct.unpack_from(">f", data, offset)
        if serializer in (0, 8):  # byte, boolean
            offset += 1
        elif serializer in (1, 20, 42):  # VarInt, pose, humanoid arm
            _, offset = decode_varint_from_buf(data, offset)
        elif serializer == FLOAT_SERIALIZER:
            offset += 4
        else:
            # A combined update can contain arbitrary serializers. The raw
            # packet is retained; don't claim that health metadata was absent.
            return health
    raise ValueError("Missing metadata terminator")


def summarize(window, eid):
    for role in ("owner", "observer"):
        health = []
        metadata = []
        effects = []
        damage_events = []
        hurt_animations = []
        attributes = []
        errors = []
        for packet in window[role]:
            try:
                if packet["packet"] == "minecraft:set_health":
                    health.append(packet_health(packet))
                value = health_metadata(packet, eid)
                if value is not None:
                    metadata.append(value)
                name = packet["packet"]
                if name in ("minecraft:update_mob_effect", "minecraft:remove_mob_effect",
                            "minecraft:damage_event", "minecraft:hurt_animation", "minecraft:update_attributes"):
                    body = bytes.fromhex(packet["payload"])
                    target, offset = decode_varint_from_buf(body)
                    if target != eid:
                        continue
                    if name in ("minecraft:update_mob_effect", "minecraft:remove_mob_effect"):
                        effect, _ = decode_varint_from_buf(body, offset)
                        effects.append({"packet": name, "effect_id": effect, "payload": packet["payload"]})
                    elif name == "minecraft:damage_event":
                        damage_events.append(packet["payload"])
                    elif name == "minecraft:hurt_animation":
                        hurt_animations.append(packet["payload"])
                    else:
                        attributes.append(packet["payload"])
            except (ValueError, EOFError, struct.error) as exc:
                errors.append(str(exc))
        window[role + "_decoded"] = {"set_health": health, "victim_health_metadata": metadata,
                                     "victim_effects": effects, "victim_damage_events": damage_events,
                                     "victim_hurt_animations": hurt_animations,
                                     "victim_attributes_raw": attributes,
                                     "decode_errors": errors}


def capture(port, names, result, oracle=None, mode="command", absorption=False, origin_x=0):
    owner = observer = None
    try:
        owner = TraceBot(port, OWNER, names)
        if not owner.login():
            raise RuntimeError("Owner login failed")
        owner.pump(2)
        observer = TraceBot(port, OBSERVER, names)
        if not observer.login():
            raise RuntimeError("Observer login failed")
        observer.pump(2)

        def drain(seconds):
            deadline = time.monotonic() + seconds
            clients = (owner, observer)
            while time.monotonic() < deadline:
                for bot in clients:
                    if bot.state != "play" or bot.disconnected_reason:
                        raise RuntimeError(f"{bot.username}: {bot.disconnected_reason}")
                ready, _, _ = select.select([bot.sock for bot in clients], [], [],
                                            max(0, deadline - time.monotonic()))
                for bot in clients:
                    if bot.rx_buf or bot.sock in ready:
                        bot.pump(0.001)
            for bot in clients:
                if bot.state != "play" or bot.disconnected_reason:
                    raise RuntimeError(f"{bot.username}: {bot.disconnected_reason}")

        def command(cmd, actor=owner, settle=.35):
            response = oracle.send_command(cmd) if oracle else actor.send_command(cmd)
            drain(settle)
            return response

        drain(.5)
        result.update(owner_eid=owner.player_eid, observer_eid=observer.player_eid,
                      clock="wall_clock_command_windows")
        if owner.player_eid < 0 or observer.player_eid < 0 or owner.player_eid == observer.player_eid:
            raise RuntimeError("Missing distinct player entity IDs")
        baseline = [packet_health(p) for p in owner.trace if p["packet"] == "minecraft:set_health"]
        if not baseline or baseline[-1]["health"] != 20.0:
            raise RuntimeError(f"Missing explicit full-health baseline: {baseline}")
        result["initial_owner_health_packets"] = baseline
        result["initial_owner_health_raw"] = [p for p in owner.trace if p["packet"] == "minecraft:set_health"]
        result["setup"] = []
        for cmd, actor in (
            ("gamerule natural_health_regeneration false", owner),
            (f"gamemode creative {OWNER}", owner),
            (f"gamemode creative {OBSERVER}", observer),
            (f"effect clear {OWNER}", owner),
            (f"setblock {origin_x} 98 0 minecraft:stone", owner),
            (f"setblock {origin_x} 99 0 minecraft:stone", owner),
            (f"setblock {origin_x+2} 99 0 minecraft:stone", owner),
            (f"setblock {origin_x} 100 0 minecraft:air", owner),
            (f"tp {OWNER} {origin_x+0.5} 100 0.5", owner),
            (f"tp {OBSERVER} {origin_x+2.5} 100 0.5", observer),
            (f"gamemode survival {OWNER}", owner),
        ):
            result["setup"].append({"command": cmd, "response": command(cmd, actor)})
        drain(1.0)
        if str(owner.player_eid) not in observer.entities:
            raise RuntimeError("Observer has not received owner AddEntity")
        result["setup_positions"] = {"owner": owner.pos[:], "observer": observer.pos[:]}
        if owner.pos != [origin_x+0.5, 100.0, 0.5] or observer.pos != [origin_x+2.5, 100.0, 0.5]:
            raise RuntimeError(f"Unexpected setup positions: {result['setup_positions']}")
        if owner.health != 20.0:
            raise RuntimeError(f"Health changed during setup: {owner.health}")

        def window(label, cmd, action=None):
            owner.trace.clear()
            observer.trace.clear()
            entry = {"window": label, "command": cmd, "health_before": owner.health}
            result["windows"].append(entry)
            try:
                entry["response"] = command(cmd, settle=.75) if action is None else action()
            finally:
                entry.update(health_after=owner.health, owner=owner.trace[:], observer=observer.trace[:])
                summarize(entry, owner.player_eid)
            return entry

        def contact_damage():
            # Separate explicit mode: never silently substitute physical damage
            # for an unsupported /damage command. No observer is in the hazard.
            command(f"setblock {origin_x} 99 0 minecraft:sand")
            command(f"setblock {origin_x} 100 0 minecraft:cactus", settle=.05)
            deadline = time.monotonic() + 8
            while owner.health > 14 and time.monotonic() < deadline:
                drain(.04)
            command(f"setblock {origin_x} 100 0 minecraft:air")
            drain(.5)
            return "physical cactus preparation"

        damage = window("damage", f"damage {OWNER} 6 minecraft:generic" if mode == "command"
                        else "physical cactus contact", None if mode == "command" else contact_damage)
        heal = window("instant_health", f"effect give {OWNER} minecraft:instant_health 1 0")
        # Do not conceal a failed prerequisite; continue capturing the healing
        # window but do not run absorption on an invalid health trajectory.
        if absorption and mode == "command" and damage["health_after"] == 14:
            window("absorption_grant", f"effect give {OWNER} minecraft:absorption 30 0")
            drain(1.0)
            window("absorption_damage_2", f"damage {OWNER} 2 minecraft:generic")
            drain(1.0)
            window("absorption_damage_4", f"damage {OWNER} 4 minecraft:generic")
            drain(1.0)
            window("absorption_clear", f"effect clear {OWNER}")
        result["complete"] = True
    finally:
        if owner:
            owner.close()
        if observer:
            observer.close()


def check(result):
    failures = []
    if not result.get("complete") or result.get("error"):
        failures.append("Incomplete capture: " + str(result.get("error", "unknown")))
    windows = {w["window"]: w for w in result["windows"]}
    damage, heal = windows.get("damage"), windows.get("instant_health")
    if not damage or not heal:
        return failures + ["Missing damage or instant_health window"]
    if not 0 < damage["health_after"] < damage["health_before"] == 20:
        failures.append("Damage prerequisite did not reduce owner health")
    if result["damage_mode"] == "command" and damage["health_after"] != 14:
        failures.append("/damage did not produce the expected 14 HP")
    expected = min(20.0, damage["health_after"] + 4)
    if heal["health_before"] != damage["health_after"] or heal["health_after"] != expected:
        failures.append(f"Instant-health trajectory differs: expected {expected}")
    for label, expected_health in (("damage", damage["health_after"]), ("instant_health", expected)):
        w = windows[label]
        if not any(x["health"] == expected_health for x in w["owner_decoded"]["set_health"]):
            failures.append(f"{label}: missing owner SetHealth {expected_health}")
        for role in ("owner", "observer"):
            if expected_health not in w[role + "_decoded"]["victim_health_metadata"]:
                failures.append(f"{label}: {role} missing decoded victim health metadata {expected_health}")
            if w[role + "_decoded"]["decode_errors"]:
                failures.append(f"{label}: {role} malformed packet")
    if heal["observer_decoded"]["set_health"]:
        failures.append("Healing unexpectedly changed observer's own HUD")
    # Official 26.3 captures (both command and cactus) show the owner-only
    # one-tick instant-health effect lifecycle before the final health update.
    instant_packets = []
    for p in heal["owner_decoded"]["victim_effects"]:
        raw = bytes.fromhex(p["payload"])
        _, offset = decode_varint_from_buf(raw)
        instant_packets.append((p["packet"], raw[offset:].hex()))
    if instant_packets != [("minecraft:update_mob_effect", "0500010e"),
                           ("minecraft:remove_mob_effect", "05")]:
        failures.append("instant_health: owner missing exact one-tick effect lifecycle")
    if heal["observer_decoded"]["victim_effects"]:
        failures.append("instant_health: unexpected observer victim effect packet")
    # The official physical cactus and command traces both contain a particle
    # list start followed by a combined health + empty-list update. Match the
    # actual target metadata bodies without weakening the separate raw diff.
    start_fields = bytes.fromhex("0a11011cfff82423ff")
    end_fields = bytes.fromhex("0903") + struct.pack(">f", expected) + bytes.fromhex("0a1100ff")
    for role in ("owner", "observer"):
        target_metadata = []
        for packet in heal[role]:
            if packet["packet"] != "minecraft:set_entity_data":
                continue
            body = bytes.fromhex(packet["payload"])
            eid, offset = decode_varint_from_buf(body)
            if eid == result["owner_eid"]:
                target_metadata.append(body[offset:])
        if target_metadata != [start_fields, end_fields]:
            failures.append(f"instant_health: {role} target particle/health metadata differs")
        if not damage[role + "_decoded"]["victim_damage_events"]:
            failures.append(f"damage: {role} missing victim damage event")
        if heal[role + "_decoded"]["victim_damage_events"] or heal[role + "_decoded"]["victim_hurt_animations"]:
            failures.append(f"instant_health: {role} received damage feedback during healing")
    if result["absorption_requested"]:
        for label, delta in (("absorption_grant", 0), ("absorption_damage_2", 0),
                             ("absorption_damage_4", -2), ("absorption_clear", 0)):
            w = windows.get(label)
            if w is None or w["health_after"] - w["health_before"] != delta:
                failures.append(f"{label}: missing or incorrect health delta {delta}")
        effect_id = result.get("absorption_effect_id")
        for label, packet_name in (("absorption_grant", "minecraft:update_mob_effect"),
                                   ("absorption_damage_4", "minecraft:remove_mob_effect")):
            w = windows.get(label)
            if effect_id is None or not w or not any(
                p["packet"] == packet_name and p["effect_id"] == effect_id
                for p in w["owner_decoded"]["victim_effects"]
            ):
                failures.append(f"{label}: missing owner {packet_name} for registry absorption ID")
        # Oracle shows immediate removal on depletion, not on later clear.
        # Metadata index 17 is the actual absorption float; the grant also
        # carries effect particles, so match its exact suffix independently.
        for label, shield in (("absorption_grant", 4.0), ("absorption_damage_2", 2.0),
                              ("absorption_damage_4", 0.0)):
            w = windows.get(label)
            if not w:
                continue
            suffix = b"\x11\x03" + struct.pack(">f", shield) + b"\xff"
            for role in ("owner", "observer"):
                matched = False
                for p in w[role]:
                    if p["packet"] != "minecraft:set_entity_data":
                        continue
                    raw = bytes.fromhex(p["payload"])
                    eid, _ = decode_varint_from_buf(raw)
                    if eid == result["owner_eid"] and raw.endswith(suffix):
                        matched = True
                if not matched:
                    failures.append(f"{label}: {role} missing absorption metadata {shield}")
                if label != "absorption_grant" and not w[role + "_decoded"]["victim_damage_events"]:
                    failures.append(f"{label}: {role} missing victim damage event")
                if label in ("absorption_grant", "absorption_damage_4") and not w[role + "_decoded"]["victim_attributes_raw"]:
                    failures.append(f"{label}: {role} missing victim attribute update")
            if label == "absorption_damage_2" and w["owner_decoded"]["set_health"]:
                failures.append(f"{label}: fully absorbed damage unexpectedly sent SetHealth")
        clear = windows.get("absorption_clear")
        if clear and clear["owner_decoded"]["victim_effects"]:
            failures.append("absorption_clear: effect should already have been removed on depletion")
    return failures


def compare(reference, candidate):
    """Strict raw comparison retains differences in IDs, timing and payloads."""
    differences = []
    for key in ("damage_mode", "absorption_requested", "clock"):
        if reference.get(key) != candidate.get(key):
            differences.append(key)
    if len(reference["windows"]) != len(candidate["windows"]):
        differences.append("window_count")
    for left, right in zip(reference["windows"], candidate["windows"]):
        for key in ("window", "health_before", "health_after", "owner", "observer"):
            if left.get(key) != right.get(key):
                differences.append(f"{left['window']}.{key}")
    return differences


def tick_evidence(path, names, result):
    """Keep real enqueue order and state observations; never infer a command tick."""
    lines = Path(path).read_text(encoding="utf-8", errors="replace").splitlines()
    rows, failures = [], []
    official = result["implementation"] == "official_java_26.3"
    if official:
        for marker in ("READY", "PLAYER_READY", "EFFECT_COMMAND_READY"):
            if marker not in lines:
                failures.append(f"missing agent readiness: {marker}")
        failures.extend(line for line in lines if line.startswith("ERROR\t"))
    for i, line in enumerate(lines):
        parts = line.split("\t", 4)
        row = None
        if len(parts) == 5 and parts[0] in ("STATE", "EFFECT_COMMAND") and parts[1].isdigit():
            row = dict(kind="state" if parts[0] == "STATE" else "command", tick=int(parts[1]),
                       player=parts[2], phase=parts[3], details=parts[4])
        elif len(parts) >= 3 and parts[0].isdigit() and parts[2].startswith("minecraft:"):
            row = dict(kind="packet", tick=int(parts[0]), player=parts[1], packet=parts[2],
                       details=parts[3] if len(parts) > 3 else "")
        else:
            m = re.fullmatch(r"LW_DAMAGE_PACKET tick=(\d+) player=(\w+) packet=(\d+) payload=([0-9a-f]*)", line)
            if m:
                tick, player, pid, payload = m.groups()
                row = dict(kind="packet", tick=int(tick), player=player,
                           packet=names.get(int(pid), f"unknown:{pid}"), payload=payload)
            m = re.fullmatch(r"LW_DAMAGE_STATE tick=(\d+) player=(\w+) phase=(\S+) (.*)", line)
            if m:
                tick, player, phase, details = m.groups()
                row = dict(kind="state", tick=int(tick), player=player, phase=phase, details=details)
            # Candidate dispatch runs in poll, potentially outside tick_once;
            # this is its recorded tick boundary, not a guessed vanilla phase.
            m = re.fullmatch(r"LW_DAMAGE_COMMAND tick=(\d+) player=(\w+) phase=(before|after) command=(.*)", line)
            if m:
                tick, player, phase, details = m.groups()
                row = dict(kind="command", tick=int(tick), player=player, phase=phase, details=details)
        if row and row["player"] in (OWNER, OBSERVER):
            row.update(line=i+1, raw=line)
            rows.append(row)
    if not rows:
        failures.append("no server trace rows for probe players")

    def health(row):
        m = re.search(r"(?:^|[; ])health=(-?[\d.]+)(?:$|[; ])", row.get("details", ""))
        return float(m.group(1)) if m else None

    commands = [r for r in rows if r["kind"] == "command" and r["player"] == OWNER
                and "instant_health" in r["details"]]
    starts = [r for r in commands if r["phase"] == "before"]
    ends = [r for r in commands if r["phase"] == "after"]
    if len(starts) != 1 or len(ends) != 1 or starts[0]["line"] >= ends[0]["line"]:
        failures.append("missing unique instant-health command entry/exit; no exact command-relative timing")
        start = None
    else:
        start = starts[0]
    # Even without a command hook, retain the measured health-state bracket.
    heal = next((w for w in result["windows"] if w["window"] == "instant_health"), None)
    before = heal["health_before"] if heal else None
    expected = min(20.0, before + 4) if before is not None else None
    states = [r for r in rows if r["kind"] == "state" and r["player"] == OWNER]
    bracket = None
    for left, right in zip(states, states[1:]):
        if health(left) == before and health(right) == expected and before != expected:
            bracket = [left, right]
    if not bracket:
        failures.append("missing authoritative before/after health-state transition")
    selected = []
    if start:
        if health(start) is not None and health(ends[0]) != before:
            failures.append("Instant health changed inside the command instead of the next player tick")
        entry_health = health(start)
        if not official:
            command_states = [r for r in states if r["tick"] == start["tick"]
                              and r["phase"] == "command:before"]
            if len(command_states) == 1:
                entry_health = health(command_states[0])
            command_exit_states = [r for r in states if r["tick"] == ends[0]["tick"]
                                   and r["phase"] == "command:after"]
            if len(command_exit_states) != 1 or health(command_exit_states[0]) != before:
                failures.append("Instant health changed inside the command instead of the next player tick")
        if entry_health != before:
            failures.append("missing or incorrect command entry health state")
        if bracket and bracket[1]["tick"] - start["tick"] != 1:
            failures.append("Heal state transition is not T+1 relative to recorded command tick")
        next_command = next((r["line"] for r in rows if r["kind"] == "command"
                             and r["phase"] == "before" and r["line"] > start["line"]), len(lines)+1)
        for row in rows:
            if start["line"] <= row["line"] < next_command:
                if row["kind"] != "packet" or row["packet"] in (
                    "minecraft:update_mob_effect", "minecraft:remove_mob_effect", "minecraft:set_health",
                    "minecraft:set_entity_data", "minecraft:update_attributes", "minecraft:damage_event",
                    "minecraft:hurt_animation"):
                    selected.append(dict(row, offset=row["tick"]-start["tick"]))
        for who, packet in ((OWNER, "minecraft:update_mob_effect"), (OWNER, "minecraft:remove_mob_effect"),
                            (OWNER, "minecraft:set_health"), (OWNER, "minecraft:set_entity_data"),
                            (OBSERVER, "minecraft:set_entity_data")):
            if not any(r.get("packet") == packet and r["player"] == who for r in selected):
                failures.append(f"missing enqueue trace: {who} {packet}")
    profile = [{"offset": r["offset"], "player": r["player"], "packet": r["packet"]}
               for r in selected if r["kind"] == "packet"] if start else None
    return {"path": str(path), "command_tick": start["tick"] if start else None,
            "command_entry_exit": commands, "health_state_bracket": bracket,
            "command_relative_rows": selected, "enqueue_profile": profile,
            "rows": rows, "failures": failures,
            "clock_semantics": ("official server getTickCount at command and enqueue" if official else
                                "candidate recorded tick boundary; adaptive poll may run outside tick_once"),
            "scope": "enqueue order, not wire delivery; no inferred command anchor"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", help="Candidate binary; omit for official oracle")
    parser.add_argument("--port", type=int, default=39780)
    parser.add_argument("--out", required=True)
    parser.add_argument("--damage-mode", choices=("command", "cactus"), default="command")
    parser.add_argument("--absorption", action="store_true")
    parser.add_argument("--compare", nargs=2, metavar=("ORACLE", "CANDIDATE"))
    parser.add_argument("--tick-trace", help="Passive server enqueue/state trace output (oracle requires JDK 25)")
    args = parser.parse_args()
    if args.compare:
        reference, candidate = [json.loads(Path(p).read_text(encoding="utf-8")) for p in args.compare]
        result = {"oracle_failures": check(reference), "candidate_failures": check(candidate),
                  "strict_differences": compare(reference, candidate)}
        if reference.get("implementation") != "official_java_26.3" or reference.get("jar_sha1") != ORACLE_SHA1:
            result["oracle_failures"].append("Missing verified official oracle provenance")
        if candidate.get("implementation") != "candidate":
            result["candidate_failures"].append("Missing candidate provenance")
        if any(capture.get("tick_trace_requested") or "tick_evidence" in capture
               for capture in (reference, candidate)):
            for label, source in (("oracle", reference), ("candidate", candidate)):
                timing = source.get("tick_evidence")
                result[label + "_failures"].extend(timing["failures"] if timing else ["missing tick evidence"])
            # Raw order/offsets remain separate from the wall-window payload gate.
            # Do not silently treat two missing timing profiles as equal.
            result["tick_evidence"] = {label: capture.get("tick_evidence") for label, capture in
                                       (("oracle", reference), ("candidate", candidate))}
            profiles = [capture.get("tick_evidence", {}).get("enqueue_profile")
                        for capture in (reference, candidate)]
            if any(profile is None for profile in profiles):
                result["strict_differences"].append("missing exact command-relative enqueue profile")
            elif profiles[0] != profiles[1]:
                result["strict_differences"].append("command-relative enqueue profile differs")
        result["ok"] = not any(result[key] for key in ("oracle_failures", "candidate_failures", "strict_differences"))
    else:
        if not 39780 <= args.port < 65535 or (args.absorption and args.damage_mode != "command"):
            parser.error("Use isolated port >=39780; absorption requires command mode")
        packet_report = json.loads((REPORTS / "packets.json").read_text(encoding="utf-8"))
        names = {v["protocol_id"]: k for k, v in packet_report["play"]["clientbound"].items()}
        result = {"implementation": "candidate" if args.binary else "official_java_26.3",
                  "protocol": JAVA_PROTOCOL, "damage_mode": args.damage_mode,
                  "absorption_requested": args.absorption, "windows": [], "complete": False,
                  "tick_trace_requested": bool(args.tick_trace)}
        if args.absorption:
            registries = json.loads((REPORTS / "registries.json").read_text(encoding="utf-8"))
            result["absorption_effect_id"] = registries["minecraft:mob_effect"]["entries"]["minecraft:absorption"]["protocol_id"]
        oracle = proc = directory = log = None
        trace_path = Path(args.tick_trace).resolve() if args.tick_trace else None
        if trace_path:
            if trace_path.exists() or trace_path == Path(args.out).resolve():
                parser.error("Tick trace must be a fresh path distinct from --out")
            trace_path.parent.mkdir(parents=True, exist_ok=True)
        try:
            if args.binary:
                binary = Path(args.binary).resolve(strict=True)
                result["binary_sha256"] = hashlib.sha256(binary.read_bytes()).hexdigest()
                directory = _prepare_lw_workdir(12345, "127.0.0.1", args.port, args.port + 1,
                                                extra_ops=[OWNER, OBSERVER])
                log = open(Path(directory) / "effect-probe.log", "w+", encoding="utf-8")
                flags = ["--trace-damage"] if trace_path else []
                proc = subprocess.Popen([str(binary), "--no-tui", *flags], cwd=directory,
                                        stdout=log, stderr=subprocess.STDOUT)
                if not _wait_for_tcp_port("127.0.0.1", args.port):
                    raise RuntimeError("Candidate did not listen")
            else:
                result["jar_sha1"] = hashlib.sha1(Path(DEFAULT_ORACLE_JAR).read_bytes()).hexdigest()
                if result["jar_sha1"] != ORACLE_SHA1:
                    raise RuntimeError("Official Java 26.3 server.jar SHA1 mismatch")
                jvm_args = []
                if trace_path:
                    from build_tick_agent import build_tick_agent
                    jvm_args.append(f"-javaagent:{build_tick_agent(Path('.cache/java-effect-tick-agent'))}={trace_path}")
                oracle = JavaOracleServer(port=args.port, jvm_args=jvm_args)
                oracle.start()
            capture(args.port, names, result, oracle, args.damage_mode, args.absorption)
        except Exception as exc:
            result["error"] = repr(exc)
        finally:
            if oracle:
                oracle.stop()
                result["server_log"] = oracle.logs
            if proc:
                proc.terminate()
                try:
                    proc.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
            if log:
                log.seek(0)
                result["server_log"] = log.read()
                log.close()
            if directory:
                shutil.rmtree(directory, ignore_errors=True)
        result["failures"] = check(result)
        if trace_path:
            if args.binary and "server_log" in result:
                trace_path.write_text(result["server_log"], encoding="utf-8")
            if trace_path.exists():
                result["tick_evidence"] = tick_evidence(trace_path, names, result)
                result["failures"].extend(result["tick_evidence"]["failures"])
            else:
                result["failures"].append("missing requested tick trace")
        result["ok"] = not result["failures"]
    Path(args.out).write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(json.dumps({k: v for k, v in result.items() if k in (
        "ok", "failures", "error", "oracle_failures", "candidate_failures", "strict_differences")}, indent=2))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
