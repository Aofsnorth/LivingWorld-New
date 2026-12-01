#!/usr/bin/env python3
"""Oracle-only movement transition probe for authoritative Java deltaMovement.

Uses actual serverbound PlayerInput and position packets, then records their
main-thread handler boundaries plus per-tick ServerPlayer deltaMovement,
ground/fluid/abilities and syncVelocity. It never integrates position itself.
"""
import argparse
import json
from pathlib import Path
import socket
import time

from difftest import DEFAULT_ORACLE_JAR, JavaOracleServer
from contact_motion_fixture import CaptureBot, TraceTail, drain, next_boundary, packet_ids


START = {"DiffBot": (0.5, 100.0, 0.5), "Steve": (2.5, 100.0, 0.5)}
INPUT_ID = 43
FORWARD, BACKWARD, LEFT, RIGHT, JUMP, SHIFT, SPRINT = (1, 2, 4, 8, 16, 32, 64)


def schedule():
    rows = []

    def add(phase, pos, on_ground=True, flags=0, count=1):
        for _ in range(count):
            rows.append({"phase": phase, "position": pos, "on_ground": on_ground,
                         "input_flags": flags})

    add("stationary_ground", START["DiffBot"], count=4)
    for x in (0.65, 0.8, 0.95, 1.1, 1.25, 1.4):
        add("horizontal_forward", (x, 100.0, 0.5), flags=FORWARD)
    add("horizontal_settle", (1.4, 100.0, 0.5), count=3)
    add("position_rise_small_without_jump", (1.4, 100.1, 0.5), on_ground=False)
    add("airborne_wait_small", None, on_ground=False, count=16)
    add("jump_input_only", None, on_ground=True, flags=JUMP)
    add("input_only_wait", None, on_ground=True, count=2)
    add("position_rise_without_jump", (1.4, 100.42, 0.5), on_ground=False)
    add("airborne_wait_large", None, on_ground=False, count=16)
    add("final_settle", None, on_ground=True, count=4)
    return rows


class InputCaptureBot(CaptureBot):
    def send_player_input(self, flags):
        payload = bytes((flags,))
        self.send_packet(INPUT_ID, payload)
        self.record["sent"].append({"ns": time.perf_counter_ns(), "id": INPUT_ID,
                                    "payload": payload.hex()})


def fixture_commands():
    return [
        "gamerule spawnMobs false", "gamerule naturalHealthRegeneration false",
        "gamerule randomTickSpeed 0", "gamemode survival DiffBot", "gamemode survival Steve",
        "kill @e[type=!minecraft:player]", "fill -4 99 -4 5 99 4 minecraft:stone",
        "op DiffBot", "op Steve", "tp DiffBot 0.5 100 0.5", "tp Steve 2.5 100 0.5",
    ]


def run(args):
    names = packet_ids()
    serverbound = json.loads(Path(".cache/mc-26.3/generated/reports/packets.json").read_text(encoding="utf-8"))["play"]["serverbound"]
    if serverbound.get("minecraft:player_input", {}).get("protocol_id") != INPUT_ID:
        raise ValueError("Official serverbound PlayerInput packet id mismatch")
    out = Path(args.out_dir)
    out.mkdir(parents=True, exist_ok=True)
    trace = out / "motion-transition-oracle.tsv"
    report = {"implementation": "official_java_26.3", "port": args.port,
              "agent": str(Path(args.agent).resolve()), "jar": str(Path(args.jar).resolve()),
              "schedule": schedule(), "dispatches": [], "commands": [], "clients": {},
              "input_processing_tick_verified": False, "complete": False}
    oracle = JavaOracleServer(jar_path=str(args.jar), port=args.port, echo_logs=False,
                              jvm_args=[f"-javaagent:{Path(args.agent).resolve()}={trace.resolve()}"])
    bots = []
    tail = TraceTail(trace)
    try:
        oracle.start()
        for name in START:
            record = {"sent": [], "received": []}
            report["clients"][name] = record
            bot = InputCaptureBot(args.port, name, names, record)
            bots.append(bot)
            if not bot.login():
                raise RuntimeError(f"{name} failed login")
            bot.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            drain(bots, 1.0)
            record["entity_id"] = bot.player_eid
        for command in fixture_commands():
            response = oracle.send_command(command)
            report["commands"].append({"command": command, "response": response})
            drain(bots, 0.12)
        for bot in bots:
            if bot.player_eid < 0 or not bot._sent_player_loaded or not bot.chunks_received:
                raise RuntimeError(f"{bot.username}: login/chunks incomplete")
        if bots[0].player_eid == bots[1].player_eid:
            raise RuntimeError("Duplicate client entity IDs")
        drain(bots, 0.2)
        old = tail.boundaries()
        tick, observed_ns = next_boundary(tail, bots, old[-1] if old else None)
        report["initial_state"] = [s for s in tail.states if s["tick"] == tick and s["phase"] == "doTick:after"]
        for i, action in enumerate(report["schedule"]):
            record = {"step": i, "phase": action["phase"], "after_tick": tick,
                      "boundary_observed_ns": observed_ns, "moves": []}
            report["dispatches"].append(record)
            victim, observer = bots
            victim.send_player_input(action["input_flags"])
            observer.send_player_input(0)
            if action["position"] is None:
                victim.send_packet(13, b"")
            else:
                victim.move_to(*action["position"], on_ground=action["on_ground"])
            observer.move_to(*START["Steve"], on_ground=True)
            record["moves"].append({"player": "DiffBot", **action,
                                    "sent_ns": time.perf_counter_ns()})
            record["moves"].append({"player": "Steve", "position": START["Steve"],
                                    "on_ground": True, "input_flags": 0,
                                    "sent_ns": time.perf_counter_ns()})
            tick, observed_ns = next_boundary(tail, bots, tick)
            record["following_boundary"] = tick
            record["following_boundary_observed_ns"] = observed_ns
        report["final_boundary"] = tick
        drain(bots, 0.25)
        tail.poll()
        report["observed_states"] = tail.states
        lines = trace.read_text(encoding="utf-8", errors="replace").splitlines()
        report["input_handlers"] = [line for line in lines if line.startswith("INPUT\t")]
        report["hurt_handlers"] = [line for line in lines if line.startswith("HURT_DETAIL\t")]
        report["motion_packets"] = [line for line in lines if "\tminecraft:set_entity_motion\t" in line]
        report["trace_errors"] = [line for line in lines if line.startswith("ERROR")]
        if tail.ready != {"READY", "PLAYER_READY"}:
            raise RuntimeError(f"Trace agent readiness incomplete: {sorted(tail.ready)}")
        if report["trace_errors"]:
            raise RuntimeError(f"Trace errors: {report['trace_errors'][:3]}")
        expected_ticks = list(range(report["dispatches"][0]["after_tick"], tick + 1))
        for name in START:
            for phase in ("doTick:before", "doTick:after"):
                got = [s["tick"] for s in tail.states if s["name"] == name and s["phase"] == phase
                       and expected_ticks[0] <= s["tick"] <= expected_ticks[-1]]
                if got != expected_ticks:
                    raise RuntimeError(f"Incomplete {name} {phase}: {got[:3]}…{got[-3:]}")
        input_after = [line for line in report["input_handlers"]
                       if "\thandlePlayerInput:after\t" in line and "\tDiffBot\t" in line]
        expected_flags = [action["input_flags"] for action in report["schedule"]]
        processed = []
        for line in input_after:
            _, input_tick, _, _, details = line.split("\t", 4)
            values = dict(part.split("=", 1) for part in details.split(";") if "=" in part)
            processed.append((int(input_tick), values.get("packetInput", "")))
        def input_text(flags):
            return ",".join(f"{name}:{str(bool(flags & bit)).lower()}" for name, bit in (
                ("forward", FORWARD), ("backward", BACKWARD), ("left", LEFT), ("right", RIGHT),
                ("jump", JUMP), ("shift", SHIFT), ("sprint", SPRINT)))
        if [state for _, state in processed] != [input_text(flags) for flags in expected_flags]:
            raise RuntimeError("Processed PlayerInput flag sequence differs from the offered sequence")
        if len(processed) != len(report["schedule"]):
            raise RuntimeError(f"Only {len(processed)} processed PlayerInput handlers")
        for i, (input_tick, _) in enumerate(processed):
            if not report["dispatches"][i]["after_tick"] <= input_tick <= report["dispatches"][i]["following_boundary"]:
                raise RuntimeError(f"PlayerInput step {i} processed outside its observed tick interval")
        report["processed_inputs"] = [
            {"step": i, "tick": input_tick, "flags": expected_flags[i], "decoded": state}
            for i, (input_tick, state) in enumerate(processed)]
        report["input_processing_tick_verified"] = True
        report["complete"] = True
    finally:
        for bot in bots:
            bot.close()
        oracle.stop()
    (out / "motion-transition.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--agent", type=Path, required=True)
    parser.add_argument("--jar", type=Path, default=DEFAULT_ORACLE_JAR)
    parser.add_argument("--port", type=int, default=39980)
    parser.add_argument("--out-dir", type=Path, required=True)
    args = parser.parse_args()
    result = run(args)
    print(json.dumps({"complete": result["complete"],
                      "input_handlers": len(result["input_handlers"]),
                      "motion_packets": len(result["motion_packets"]),
                      "states": len(result["observed_states"]),
                      "trace_errors": result["trace_errors"]}, indent=2))


if __name__ == "__main__":
    main()
