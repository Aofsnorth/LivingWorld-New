#!/usr/bin/env python3
"""Offline comparison of the 36-step dry/magma/lava contact fixtures.

The four-hit gate remains separate. Relative ticks use each capture's first
observed completion boundary, not inferred input processing time. Original
payloads and both entity IDs are retained; body-only comparisons are explicitly
diagnostic. Candidate push must never substitute for vanilla deltaMovement.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct

from contact_motion import DAMAGE, MOTION, motion_vector, packet_names, parse_trace, raw_packet, vector
from contact_motion_fixture import CASES, POSITIONS, TOTAL, schedule


NAMES = {"victim": "DiffBot", "observer": "Steve"}
LIMITATIONS = [
    "Matching offered movement and observed boundaries does not prove matching input processing ticks.",
    "Oracle doTick and candidate environment phases are not equivalent simulation phases.",
    "Candidate push is not deltaMovement; comparable motion state is unavailable.",
    "Candidate setup block feedback is not direct world-state verification.",
    "Only damage/motion packets targeting the two fixture players are compared, not whole wire or mob traffic.",
    "Body-only diagnostic strips the target VarInt; strict compares original full payload and relative enqueue order.",
    "No live execution, timing barrier, flight/ground/fluid-height equivalence or general physics parity established.",
]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def load_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def expected_schedule():
    return json.loads(json.dumps(schedule()))


def offered(report):
    """Validate planned and actual offered packets independently of report flags."""
    plan = expected_schedule()
    require(report["schedule"] == plan, "schedule differs from 36-step fixture")
    dispatches = report["dispatches"]
    require(len(dispatches) == TOTAL, "incomplete dispatch schedule")
    first = dispatches[0]["after_tick"]
    require(isinstance(first, int) and report["final_boundary"] == first + TOTAL,
            "incorrect final observed boundary")
    for step, action in zip(dispatches, plan):
        i = action["step"]
        require(step["step"] == i and step["after_tick"] == first + i
                and step["following_boundary"] == first + i + 1
                and step["command"] == action["command"], "dispatch schedule mismatch")
        require([{k: v for k, v in move.items() if k != "sent_ns"}
                 for move in step["moves"]] == action["moves"], "offered move mismatch")
    wire = {}
    for name, pos in POSITIONS.items():
        sent = report["clients"][name]["sent"]
        actual = [(p["id"], p["payload"]) for p in sent if p["id"] in (30, 13)]
        expected = [(30, struct.pack(">dddB", *pos, 1).hex()), (13, "")] * TOTAL
        require(actual == expected, f"{name}: offered movement wire mismatch")
        # Mode commands must be actually present on the victim wire within the
        # measured schedule. Setup commands outside that interval are irrelevant.
        start, end = dispatches[0]["boundary_observed_ns"], dispatches[-1]["complete_ns"]
        commands = [p["payload"] for p in sent if p["id"] == 7 and start <= p["ns"] <= end]
        expected_commands = [bytes([len(a["command"])]).hex() + a["command"].encode().hex()
                             for a in plan if a["command"] and name == NAMES["victim"]]
        require(commands == expected_commands, f"{name}: offered mode command wire mismatch")
        wire[name] = {"movement_pairs": len(actual) // 2, "movement_wire": actual,
                      "mode_command_wire": commands}
    return first, wire


def state_profile(report, raw_states, name, first, candidate):
    phase = "environment" if candidate else "doTick"
    expected_ticks = list(range(first, first + TOTAL + 1))
    snapshots = {}
    for when in ("before", "after"):
        key = phase + ":" + when
        rows = [s for s in report["observed_states"] if s["name"] == name and s["phase"] == key]
        require([s["tick"] for s in rows] == expected_ticks, f"{name}: incomplete {key} snapshots")
        raw = [s for s in raw_states if s["phase"] == key and first <= s["tick"] <= first + TOTAL]
        # parse_trace adds line numbers, JSON adds names; everything else must agree.
        require([{k: v for k, v in s.items() if k != "name"} for s in rows]
                == [{k: v for k, v in s.items() if k != "line"} for s in raw],
                f"{name}: JSON state differs from actual trace")
        for s in rows:
            require(int(s["entity"]) == report["clients"][name]["entity_id"], "state identity mismatch")
            require(math.isfinite(float(s["health"])), "invalid health")
            vector(s["pos"])
            vector(s["push" if candidate else "motion"])
            if candidate and "motion" in s:
                vector(s["motion"])
        snapshots[when] = rows
    after = snapshots["after"]
    changes = [{"offset": b["tick"] - first, "health_before": float(a["health"]),
                "health_after": float(b["health"])}
               for a, b in zip(after, after[1:]) if float(a["health"]) != float(b["health"])]
    has_motion = (not candidate) or all("motion" in s for rows in snapshots.values() for s in rows)
    return {"phase": phase, "entity_id": report["clients"][name]["entity_id"],
            "positions": {when: [vector(s["pos"]) for s in rows] for when, rows in snapshots.items()},
            "health": [float(s["health"]) for s in after], "health_changes": changes,
            "motion_available": has_motion,
            "motion": {when: [vector(s["motion"]) for s in rows]
                       for when, rows in snapshots.items()} if has_motion else None,
            "push": {when: [vector(s["push"]) for s in rows] for when, rows in snapshots.items()}
                    if candidate else None}


def packet_profile(enqueue, wire, first):
    """Join actual target packet order from independent enqueue and wire sources."""
    require([p["packet"] for p in enqueue] == [p["packet"] for p in wire],
            "target enqueue/wire sequence differs")
    events = []
    for e, w in zip(enqueue, wire):
        eid, body = raw_packet(w["payload"])
        require(eid == int(e["entity"]), "wire/trace target identity mismatch")
        if "payload" in e:
            require(bytes.fromhex(e["payload"]) == bytes.fromhex(w["payload"]), "trace/wire payload mismatch")
        item = {"packet": e["packet"], "target_id": eid, "tick": e["tick"],
                "offset": e["tick"] - first, "line": e["line"], "wire_ns": w["ns"],
                "payload": w["payload"], "body": body.hex()}
        if e["packet"] == MOTION:
            decoded, step = motion_vector(body)
            item["decoded_motion"] = decoded
            if "motion" in e:
                actual = vector(e["motion"])
                require(all(abs(a - b) <= step / 2 + 1e-12 for a, b in zip(actual, decoded)),
                        "oracle motion packet inconsistent with actual enqueue vector")
                item["enqueue_motion"] = actual
        events.append(item)
    return events


def capture(directory, case, candidate, manifest, ids):
    path = directory / (case + ".json")
    report = load_json(path)
    require(report["case"] == case and report["ok"] is True, f"{path}: failed acquisition")
    require(set(report["clients"]) == set(POSITIONS), "missing fixture client")
    identities = {name: report["clients"][name]["entity_id"] for name in POSITIONS}
    require(all(type(eid) is int and eid >= 0 for eid in identities.values())
            and len(set(identities.values())) == 2, "invalid identities")
    require(report["schedule"] == manifest["schedule"], "manifest schedule mismatch")
    entry = [e for e in manifest["cases"] if e["case"] == case]
    require(len(entry) == 1 and entry[0]["ok"] is True, "manifest acquisition failed")
    first, wire = offered(report)
    trace = directory / (case + (".log" if candidate else ".tsv"))
    lines = trace.read_text(encoding="utf-8").splitlines()
    if not candidate:
        require("READY" in lines and "PLAYER_READY" in lines, "missing oracle readiness")
    profiles, packets = {}, {}
    for target_role, target_name in NAMES.items():
        target_id = identities[target_name]
        # parse_trace filters state to names['victim']; swap roles for the second
        # target to retain its authoritative snapshots without changing IDs.
        trace_names = NAMES if target_role == "victim" else {"victim": target_name, "observer": NAMES["victim"]}
        enqueue, raw_states = parse_trace(lines, target_id, trace_names, ids)
        profiles[target_name] = state_profile(report, raw_states, target_name, first, candidate)
        for recipient_role, recipient_name in NAMES.items():
            key = f"{target_role}->{recipient_role}"
            source_role = next(role for role, name in trace_names.items() if name == recipient_name)
            received = []
            for p in report["clients"][recipient_name]["received"]:
                if p["packet"] in (DAMAGE, MOTION):
                    require(ids.get(p["id"]) == p["packet"], "wire packet registry mismatch")
                    if raw_packet(p["payload"])[0] == target_id:
                        received.append(p)
            packets[key] = packet_profile(enqueue[source_role], received, first)
    order = sorted((e["line"], key, e["packet"], e["offset"])
                   for key, events in packets.items() for e in events)
    return {"case": case, "json": str(path), "trace": str(trace),
            "sha256": {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in (path, trace)},
            "first_boundary": first, "final_boundary": first + TOTAL,
            "identities": identities, "offered": wire, "state": profiles, "packets": packets,
            "enqueue_order": [(key, packet, offset) for _, key, packet, offset in order],
            "acquisition_limitations": report["instrumentation_gaps"],
            "input_processing_tick_verified": report.get("input_processing_tick_verified", False),
            "setup_geometry_verified": report.get("setup_geometry_verified")}


def compare(reference, candidate):
    failures = []
    offered_match = reference["offered"] == candidate["offered"]
    if not offered_match:
        failures.append("offered schedule/wire differs")
    states = {}
    missing_motion = False
    for name in POSITIONS:
        a, b = reference["state"][name], candidate["state"][name]
        position = a["positions"] == b["positions"]
        hp = a["health"] == b["health"] and a["health_changes"] == b["health_changes"]
        has_motion = bool(a.get("motion_available") and b.get("motion_available")
                          and a.get("motion") is not None and b.get("motion") is not None)
        if has_motion:
            motion_match = a["motion"] == b["motion"]
            states[name] = {"position_match": position, "relative_health_match": hp,
                            "oracle_health_changes": a["health_changes"], "candidate_health_changes": b["health_changes"],
                            "motion_state": "compared", "motion_match": motion_match}
            if not motion_match:
                failures.append(f"{name}: relative motion differs")
        else:
            missing_motion = True
            states[name] = {"position_match": position, "relative_health_match": hp,
                            "oracle_health_changes": a["health_changes"], "candidate_health_changes": b["health_changes"],
                            "motion_state": "unavailable", "reason": "candidate push is not deltaMovement"}
        if not position:
            failures.append(f"{name}: relative position differs")
        if not hp:
            failures.append(f"{name}: relative health differs")
    packets = {}
    for key, a in reference["packets"].items():
        b = candidate["packets"][key]
        checks = {}
        for packet in (DAMAGE, MOTION):
            x, y = ([e for e in events if e["packet"] == packet] for events in (a, b))
            checks[packet] = {"oracle_count": len(x), "candidate_count": len(y),
                              "relative_enqueue_match": [e["offset"] for e in x] == [e["offset"] for e in y],
                              "body_match": [e["body"] for e in x] == [e["body"] for e in y],
                              "original_payload_match": [e["payload"] for e in x] == [e["payload"] for e in y]}
            for field in ("relative_enqueue_match", "body_match", "original_payload_match"):
                if not checks[packet][field]:
                    failures.append(f"{key} {packet}: {field} failed")
        packets[key] = checks
    order_match = reference["enqueue_order"] == candidate["enqueue_order"]
    if not order_match:
        failures.append("cross-recipient relative enqueue order differs")
    if missing_motion:
        failures.append("comparable candidate deltaMovement unavailable")
    focused_failures = [f for f in failures if not f.endswith(": original_payload_match failed")]
    return {"offered_match": offered_match, "state": states, "packets": packets,
            "relative_enqueue_order_match": order_match,
            "focused_pass": not focused_failures, "focused_failures": focused_failures,
            "strict_pass": not failures, "strict_failures": failures,
            "oracle": reference, "candidate": candidate}


def run(oracle_dir, candidate_dir):
    manifests = [load_json(d / "manifest.json") for d in (oracle_dir, candidate_dir)]
    for m in manifests:
        require([e["case"] for e in m["cases"]] == list(CASES), "manifest cases incomplete")
        require(bool(m["sha256"]), "manifest artifact provenance missing")
    ids = packet_names()
    results = {}
    for case in CASES:
        a = capture(oracle_dir, case, False, manifests[0], ids)
        b = capture(candidate_dir, case, True, manifests[1], ids)
        results[case] = compare(a, b)
    return {"strict_pass": all(r["strict_pass"] for r in results.values()),
            "scope": "matched 36-step fixture; observational comparison, not full parity",
            "limitations": LIMITATIONS, "artifact_provenance": [m["sha256"] for m in manifests],
            "cases": results}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("oracle", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    try:
        result = run(args.oracle, args.candidate)
    except (OSError, ValueError, KeyError, TypeError, IndexError) as exc:
        result = {"strict_pass": False, "acquisition_error": str(exc), "limitations": LIMITATIONS}
    args.out.write_text(json.dumps(result, indent=2, allow_nan=False), encoding="utf-8")
    if "acquisition_error" in result:
        print(result["acquisition_error"])
        return 2
    for name, case in result["cases"].items():
        print(f"{name}: offered={case['offered_match']}, strict={case['strict_pass']}, "
              f"failures={len(case['strict_failures'])}")
    return int(not result["strict_pass"])


if __name__ == "__main__":
    raise SystemExit(main())
