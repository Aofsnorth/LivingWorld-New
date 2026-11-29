#!/usr/bin/env python3
"""Focused tick-offset gate using real server enqueue traces, not wall windows."""
import argparse
import json
import re
from pathlib import Path
from damage_feedback import load_feedback_registry


def read_trace(path, names):
    rows = []
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        match = re.fullmatch(r"(\d+)\t(\w+)\t(minecraft:\w+)(?:\t.*)?", line)
        if match:
            tick, player, packet = match.groups()
            rows.append((int(tick), player, packet))
        match = re.fullmatch(r"LW_DAMAGE_PACKET tick=(\d+) player=(\w+) packet=(\d+) payload=([0-9a-f]*)", line)
        if match:
            tick, player, pid, _ = match.groups()
            rows.append((int(tick), player, names[int(pid)]))
    if not rows:
        raise ValueError(f"No packet enqueue records: {path}")
    return rows


def timing(rows):
    result = {}
    for player, immediate in (("DiffBot", "minecraft:set_health"), ("Steve", "minecraft:sound")):
        events = [(t, p) for t, who, p in rows if who == player]
        hits = [i for i, (_, p) in enumerate(events) if p == "minecraft:damage_event"]
        if len(hits) < 2:
            raise ValueError(f"{player}: need at least two damage events")
        profiles = []
        for a, b in zip(hits, hits[1:] + [len(events)]):
            start = events[a][0]
            subset = events[a+1:b]
            profiles.append({"immediate": [t-start for t,p in subset if p == immediate],
                             "metadata": [t-start for t,p in subset if p == "minecraft:set_entity_data"],
                             "motion": [t-start for t,p in subset if p == "minecraft:set_entity_motion"]})
        result[player] = {"intervals": [events[b][0]-events[a][0] for a,b in zip(hits,hits[1:])],
                          "profiles": profiles}
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("oracle")
    parser.add_argument("candidate")
    parser.add_argument("--out")
    args = parser.parse_args()
    names, _, _ = load_feedback_registry()
    oracle = timing(read_trace(args.oracle, names))
    candidate = timing(read_trace(args.candidate, names))
    failures = []
    for role in oracle:
        # Compare only the observed contact feedback timing. Motion and raw
        # payloads remain in evidence and are explicitly outside this gate.
        ref = oracle[role]
        got = candidate[role]
        for key in ("immediate", "metadata"):
            expected = {tuple(p[key]) for p in ref["profiles"]}
            actual = {tuple(p[key]) for p in got["profiles"]}
            if len(expected) != 1 or actual != expected:
                failures.append(f"{role} {key}: oracle {expected}, candidate {actual}")
        if len(set(ref["intervals"])) != 1 or set(got["intervals"]) != set(ref["intervals"]):
            failures.append(f"{role} hit intervals differ")
    report = {"oracle": oracle, "candidate": candidate, "failures": failures,
              "scope": "contact timing only; motion and complete payload parity not gated"}
    if args.out:
        Path(args.out).write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(json.dumps(report, indent=2))
    return bool(failures)


if __name__ == "__main__":
    raise SystemExit(main())
