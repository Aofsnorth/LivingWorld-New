#!/usr/bin/env python3
"""Focused Java 26.3 lava contact motion gate over saved TSV + raw JSON.

Example:
  python -B tools/difftest/contact_motion.py \
      .cache/lava-vanilla-state.tsv .cache/lava-candidate-state-after-r2.tsv \
      --oracle-json .cache/lava-vanilla-state.json \
      --candidate-json .cache/lava-candidate-state-after-r2.json

The focused gate matches each capture's actual victim entity ID, then compares
the untouched motion vector body, per-hit enqueue offset and recipients.
Full payloads (including original IDs) are separately compared byte-for-byte;
no ID rewriting, and neither result is a claim of whole-protocol parity.
State is separate: vanilla deltaMovement is NOT candidate push_v. Missing
comparable state is reported as unavailable, never converted to zero.
No server launch, inferred physics, or wall-window-to-tick conversion.

Next independent fixture (not executed by this tool):
  Use fresh victim/observer sessions, equal position and input schedules,
  no heals, no nearby mobs, and a stone-supported, stationary dry control
  plus enclosed lava. Record creative no-hit settlement before survival.
  Use identical position/onGround packets and ClientTickEnd in each case,
  including a dry magma-contact case; do not periodically move only magma.
  Confirm teleport acknowledgments and log actual server onGround, mode,
  flight, fluid membership/height, position, deltaMovement, and packet
  enqueue at tick/doTick boundaries. Observe one nonlethal hit and T+1,
  then fixed creative settlement. Optionally compare dry /damage lava
  separately (different damage path). Capture original wire payloads on
  both recipients. Derive expected vectors from the new oracle captures,
  not from these fixture-specific numbers. This four-hit lava gate does
  not validate those new scenarios.
"""
import argparse
import json
import math
from pathlib import Path
import re
import sys


DAMAGE = "minecraft:damage_event"
MOTION = "minecraft:set_entity_motion"
ROLES = ("victim", "observer")


def packet_names():
    report = json.loads(Path(".cache/mc-26.3/generated/reports/packets.json").read_text(encoding="utf-8"))
    return {entry["protocol_id"]: name for name, entry in report["play"]["clientbound"].items()
            if name in (DAMAGE, MOTION)}


def fields(value, separator=";"):
    result = {}
    for part in value.split(separator):
        key, val = part.split("=", 1)
        if key in result:
            raise ValueError(f"Duplicate field {key}")
        result[key] = val
    return result


def varint(data, start=0):
    value = 0
    for i in range(5):
        if start + i >= len(data):
            raise ValueError("Truncated VarInt")
        b = data[start + i]
        if i == 4 and b > 15:
            raise ValueError("VarInt overflow")
        value |= (b & 127) << (7 * i)
        if not b & 128:
            if i and b == 0:
                raise ValueError("Noncanonical VarInt")
            return value, start + i + 1
    raise ValueError("Invalid VarInt")


def vector(raw):
    values = tuple(float(v) for v in raw.split(","))
    if len(values) != 3 or not all(math.isfinite(v) for v in values):
        raise ValueError(f"Invalid vector {raw}")
    return values


def motion_vector(body):
    """Decode the observed 26.3 LpVec3 layout, not a physics model.

    Layout source: src/protocol/java_packets/entities.goose:470-512,
    with official codec test vectors in tests/test_area01_java_protocol.goose.
    Return decoded vector and quantization step for TSV/JSON consistency.
    """
    if body == b"\x00":
        return (0., 0., 0.), 2. / 32766
    if len(body) < 6:
        raise ValueError("Truncated motion vector body")
    packed = int.from_bytes(body[:2], "little") | (int.from_bytes(body[2:6], "big") << 16)
    scale = packed & 3
    end = 6
    if packed & 4:
        high, end = varint(body, end)
        scale |= high << 2
    if not scale or end != len(body):
        raise ValueError("Invalid motion scale or trailing bytes")
    q = [(packed >> shift) & 32767 for shift in (3, 18, 33)]
    if any(v > 32766 for v in q):
        raise ValueError("Invalid quantized motion component")
    return tuple((2. * v / 32766 - 1.) * scale for v in q), 2. * scale / 32766


def raw_packet(payload):
    data = bytes.fromhex(payload)
    eid, end = varint(data)
    if end == len(data):
        raise ValueError("Missing packet body")
    return eid, data[end:]


def parse_trace(lines, eid, names, ids):
    packets = {role: [] for role in ROLES}
    states = []
    for line_number, line in enumerate(lines, 1):
        if line.startswith("ERROR\t"):
            raise ValueError(f"Oracle trace error at line {line_number}: {line}")
        if line.startswith("STATE\t"):
            _, tick, who, phase, details = line.split("\t", 4)
            state = fields(details)
        elif line.startswith("LW_DAMAGE_STATE "):
            state = fields(line.removeprefix("LW_DAMAGE_STATE "), " ")
            tick, who, phase = (state.pop(k) for k in ("tick", "player", "phase"))
        else:
            state = None
        if state is not None:
            if who == names["victim"] and int(state["entity"]) == eid:
                vector(state["pos"])
                for key in ("motion", "push"):
                    if key in state:
                        vector(state[key])
                states.append({"tick": int(tick), "phase": phase, "line": line_number, **state})
            continue
        match = re.fullmatch(r"(\d+)\t(\w+)\t(minecraft:\w+)\t(.*)", line)
        if match:
            tick, who, packet, details = match.groups()
            if packet not in (DAMAGE, MOTION) or who not in names.values():
                continue
            record = fields(details)
            if int(record["entity"]) != eid:
                continue
            if packet == MOTION:
                vector(record["motion"])
        else:
            match = re.fullmatch(r"LW_DAMAGE_PACKET tick=(\d+) player=(\w+) packet=(\d+) payload=([0-9a-f]*)", line)
            if not match:
                if line.startswith("LW_DAMAGE_PACKET "):
                    raise ValueError(f"Malformed candidate packet trace at line {line_number}")
                continue
            tick, who, pid, payload = match.groups()
            packet = ids.get(int(pid))
            if packet is None or who not in names.values():
                continue
            target, body = raw_packet(payload)
            if target != eid:
                continue
            record = {"entity": str(target), "payload": payload, "body": body.hex()}
        role = next(role for role, name in names.items() if name == who)
        packets[role].append({"tick": int(tick), "packet": packet, "line": line_number, **record})
    return packets, states


def read_wire(capture):
    if capture["hazard"] != "lava" or capture["windows"][-1]["victim_health"] != 4.0:
        raise ValueError("Expected the nonlethal four-hit lava capture ending at 4 HP")
    eid = capture["victim_eid"]
    if not isinstance(eid, int) or eid < 0 or eid == capture["observer_eid"]:
        raise ValueError("Invalid victim/observer entity IDs")
    result = {role: [] for role in ROLES}
    for window in capture["windows"]:
        for role in ROLES:
            for packet in window[role]:
                if packet["packet"] not in (DAMAGE, MOTION):
                    continue
                target, body = raw_packet(packet["payload"])
                if target == eid:
                    result[role].append({"packet": packet["packet"], "payload": packet["payload"],
                                         "body": body.hex(), "window": window["window"]})
    return eid, result


def profile(enqueue, wire):
    # The independent sources must agree on the entire target packet order.
    if [p["packet"] for p in enqueue] != [p["packet"] for p in wire]:
        raise ValueError("Target damage/motion sequence differs between enqueue trace and raw capture")
    events = []
    for packet, raw in zip(enqueue, wire):
        if "payload" in packet and bytes.fromhex(packet["payload"]) != bytes.fromhex(raw["payload"]):
            raise ValueError("Candidate enqueue payload differs from raw capture")
        if packet["packet"] == MOTION:
            decoded, step = motion_vector(bytes.fromhex(raw["body"]))
            if "motion" in packet and any(abs(a - b) > step / 2 + 1e-12
                                          for a, b in zip(vector(packet["motion"]), decoded)):
                raise ValueError("Oracle enqueue motion inconsistent with raw vector body")
        events.append({**packet, **raw})
    if [p["tick"] for p in events] != sorted(p["tick"] for p in events):
        raise ValueError("Nonmonotonic target packet enqueue ticks")
    hits = [p["tick"] for p in events if p["packet"] == DAMAGE]
    if len(hits) != 4 or hits != sorted(set(hits)):
        raise ValueError(f"Expected four distinct ordered target hits, observed {hits}")
    motion = [p for p in events if p["packet"] == MOTION]
    # Do not silently discard early, late, duplicate or post-settlement motion.
    windows = [{"hit_tick": hit, "motion": [p for p in motion if hit <= p["tick"] < end]}
               for hit, end in zip(hits, hits[1:] + [math.inf])]
    return {"hit_ticks": hits, "events": events, "per_hit": windows,
            "unassigned_motion": [p for p in motion if p["tick"] < hits[0]]}


def state_profile(states, hits):
    """Keep actual state fields and phases; never alias push to motion."""
    phases = ("doTick:before", "doTick:after") if any(
        s["phase"] == "doTick:before" for s in states) else ("environment:before", "environment:after")
    windows = []
    for hit in hits:
        snapshots = {}
        for offset in (-1, 0, 1):
            for phase in phases:
                matches = [s for s in states if s["tick"] == hit + offset and s["phase"] == phase]
                snapshots[f"{offset:+d}:{phase.split(':')[-1]}"] = matches
        windows.append({"hit_tick": hit, "snapshots": snapshots})
    return {"phases": phases, "per_hit": windows,
            "motion_available": bool(states) and all("motion" in s for s in states),
            "push_available": bool(states) and all("push" in s for s in states)}


def capture_profile(tsv, capture, names):
    eid, wire = read_wire(capture)
    packets, states = parse_trace(Path(tsv).read_text(encoding="utf-8").splitlines(), eid, names, packet_names())
    roles = {role: profile(packets[role], wire[role]) for role in ROLES}
    if roles["victim"]["hit_ticks"] != roles["observer"]["hit_ticks"]:
        raise ValueError("Victim and observer target hit enqueue ticks differ")
    return {"tsv": str(tsv), "victim_eid": eid,
            "observer_eid": capture["observer_eid"], "roles": roles,
            "state": state_profile(states, roles["victim"]["hit_ticks"])}


def load_capture(tsv, raw, names):
    capture = json.loads(Path(raw).read_text(encoding="utf-8"))
    return {**capture_profile(tsv, capture, names), "json": str(raw)}


def compare(reference, candidate):
    failures = []
    strict_failures = []
    for role in ROLES:
        expected, actual = reference["roles"][role], candidate["roles"][role]
        for label, capture in (("oracle", expected), ("candidate", actual)):
            if capture["unassigned_motion"]:
                failures.append(f"{role} {label}: unexpected pre-hit target motion")
            for i, window in enumerate(capture["per_hit"], 1):
                offsets = [p["tick"] - window["hit_tick"] for p in window["motion"]]
                if offsets != [1]:
                    failures.append(f"{role} {label} hit {i}: motion offsets {offsets}, expected [1]")
        ref_ticks, got_ticks = expected["hit_ticks"], actual["hit_ticks"]
        if [t - ref_ticks[0] for t in ref_ticks] != [t - got_ticks[0] for t in got_ticks]:
            failures.append(f"{role}: hit cadence differs")
        for i, (ref, got) in enumerate(zip(expected["per_hit"], actual["per_hit"]), 1):
            if [bytes.fromhex(p["body"]) for p in ref["motion"]] != [
                    bytes.fromhex(p["body"]) for p in got["motion"]]:
                failures.append(f"{role} hit {i}: target motion body differs")
        # Compare actual original full motion payloads, never rewrite IDs.
        ref_full = [bytes.fromhex(p["payload"]) for p in expected["events"] if p["packet"] == MOTION]
        got_full = [bytes.fromhex(p["payload"]) for p in actual["events"] if p["packet"] == MOTION]
        if ref_full != got_full:
            strict_failures.append(f"{role}: original full motion payload sequence differs")

    state_ref, state_got = reference["state"], candidate["state"]
    state_failures = []
    position_failures = []
    for i, (ref, got) in enumerate(zip(state_ref["per_hit"], state_got["per_hit"]), 1):
        for key, snapshots in ref["snapshots"].items():
            other = got["snapshots"][key]
            if len(snapshots) != 1 or len(other) != 1:
                state_failures.append(f"hit {i} {key}: missing or ambiguous phase snapshot")
                position_failures.append(f"hit {i} {key}: missing or ambiguous phase snapshot")
                continue
            a, b = snapshots[0], other[0]
            if vector(a["pos"]) != vector(b["pos"]):
                position_failures.append(f"hit {i} {key}: position differs")
            if "motion" in a and "motion" in b and vector(a["motion"]) != vector(b["motion"]):
                state_failures.append(f"hit {i} {key}: observed motion differs")
    available = state_ref["motion_available"] and state_got["motion_available"]
    return {"focused_packet_pass": not failures, "focused_failures": failures,
            "strict_original_motion_payload_pass": not strict_failures,
            "strict_original_motion_payload_failures": strict_failures,
            "state_comparison": {"status": ("pass" if not state_failures else "fail") if available else "unavailable",
                                 "reason": None if available else "Comparable motion state missing; push is not deltaMovement",
                                 "failures": state_failures, "position_failures": position_failures,
                                 "scope": "hit-relative before/after snapshots; doTick vs environment phases are not identical"},
            "scope": "Focused actual target EID matching, exact motion body and hit-relative enqueue timing; "
                     "strict original motion payloads compared without ID normalization; not whole-wire or physics parity",
            "oracle": reference, "candidate": candidate}


def self_test():
    # The official captured fixture bodies exercise the actual quantizer.
    body = "f9ff7ffefadd"
    decoded, step = motion_vector(bytes.fromhex(body))
    assert abs(decoded[1] + .02) <= step / 2 and decoded[0] == decoded[2] == 0
    names = {"victim": "DiffBot", "observer": "Steve"}
    ids = {25: DAMAGE, 103: MOTION}  # IDs in the saved 26.3 test fixture.
    def fixture(eid, candidate=False, offset=1, omit_observer=False, wrong_body=False):
        lines, wire = [], {role: [] for role in ROLES}
        eid_hex = bytes([eid]).hex()
        for t in (10, 20, 30, 40):
            for role, name in names.items():
                for packet, pid, tick, payload in (
                    (DAMAGE, 25, t, eid_hex + "18000000"),
                    (MOTION, 103, t + offset, eid_hex + ("f9ff7ffeebed" if wrong_body else body))):
                    if role == "observer" and omit_observer and packet == MOTION:
                        continue
                    if candidate:
                        lines.append(f"LW_DAMAGE_PACKET tick={tick} player={name} packet={pid} payload={payload}")
                    else:
                        details = "cause=-1;direct=-1" if packet == DAMAGE else "motion=0.0,-0.02,0.0"
                        lines.append(f"{tick}\t{name}\t{packet}\tentity={eid};{details}")
                    wire[role].append({"packet": packet, "payload": payload,
                                       "body": payload[2:], "window": t})
            for n in (t - 1, t, t + 1):
                for phase in ("before", "after"):
                    if candidate:
                        lines.append(f"LW_DAMAGE_STATE tick={n} player=DiffBot phase=environment:{phase} "
                                     f"entity={eid} pos=0.5,100,0.5 push=0,0,0")
                    else:
                        lines.append(f"STATE\t{n}\tDiffBot\tdoTick:{phase}\tentity={eid};"
                                     "pos=0.5,100,0.5;motion=0,-0.02,0")
        # Unrelated mob motion must not enter the target gate.
        lines.append("9\tDiffBot\tminecraft:set_entity_motion\tentity=99;motion=0,1,0")
        packets, states = parse_trace(lines, eid, names, ids)
        roles = {role: profile(packets[role], wire[role]) for role in ROLES}
        return {"victim_eid": eid, "roles": roles, "state": state_profile(states, roles["victim"]["hit_ticks"])}
    oracle = fixture(1)
    assert compare(oracle, oracle)["focused_packet_pass"]
    result = compare(oracle, fixture(100, candidate=True))
    assert result["focused_packet_pass"] and not result["strict_original_motion_payload_pass"]
    assert result["state_comparison"]["status"] == "unavailable"
    assert not compare(oracle, fixture(100, True, offset=2))["focused_packet_pass"]
    assert not compare(oracle, fixture(100, True, omit_observer=True))["focused_packet_pass"]
    assert not compare(oracle, fixture(100, True, wrong_body=True))["focused_packet_pass"]
    for invalid in (lambda: varint(b"\x80"), lambda: motion_vector(b"\x01"),
                    lambda: profile([], [{"packet": DAMAGE}]),
                    lambda: parse_trace(["ERROR\tbroken"], 1, names, ids)):
        try:
            invalid()
        except ValueError:
            pass
        else:
            raise AssertionError("Invalid input accepted")
    print("PASS: contact motion parsing, exact body, timing, recipients, strict IDs and state scope")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("oracle", nargs="?")
    parser.add_argument("candidate", nargs="?")
    parser.add_argument("--oracle-json")
    parser.add_argument("--candidate-json")
    parser.add_argument("--victim", default="DiffBot")
    parser.add_argument("--observer", default="Steve")
    parser.add_argument("--strict", action="store_true",
                        help="Also require original full motion payload equality and comparable matching motion state")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return 0
    if not all((args.oracle, args.candidate, args.oracle_json, args.candidate_json)):
        parser.error("Both TSV and JSON captures are required")
    if args.victim == args.observer:
        parser.error("Victim and observer must be distinct")
    names = {"victim": args.victim, "observer": args.observer}
    try:
        report = compare(load_capture(args.oracle, args.oracle_json, names),
                         load_capture(args.candidate, args.candidate_json, names))
    except (OSError, ValueError, KeyError, TypeError, IndexError) as exc:
        print(json.dumps({"error": str(exc), "focused_packet_pass": False}, indent=2))
        return 2
    print(json.dumps(report, indent=2))
    strict_pass = report["strict_original_motion_payload_pass"] and report["state_comparison"]["status"] == "pass"
    return int(not report["focused_packet_pass"] or (args.strict and not strict_pass))


if __name__ == "__main__":
    sys.exit(main())
