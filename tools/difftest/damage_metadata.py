#!/usr/bin/env python3
"""Field-aware lava metadata timing regression using actual enqueue traces.

This is a focused gate, not strict wire parity. Raw IDs/ticks are retained in
the report. The extinguish command arrives at a different wall-clock tick in
each session, so its metadata latency is compared against the observed state
transition, not an invented fixed offset from the last lava hit.
"""
import argparse
import json
from pathlib import Path
import re
import struct

from damage_feedback import load_feedback_registry
from difftest import decode_varint_from_buf


def parse_details(value, separator=";"):
    return dict(part.split("=", 1) for part in value.split(separator) if part)


def decode_metadata(body, target, entity_effect_id=None):
    entity, off = decode_varint_from_buf(body)
    if entity != target:
        return None
    fields = []
    while off < len(body):
        index = body[off]
        off += 1
        if index == 255:
            if off != len(body):
                raise ValueError("Trailing metadata bytes")
            return fields
        serializer, off = decode_varint_from_buf(body, off)
        if serializer == 0:
            value = struct.unpack_from(">b", body, off)[0]
            off += 1
        elif serializer in (1, 20, 42):
            value, off = decode_varint_from_buf(body, off)
        elif serializer == 3:
            value = struct.unpack_from(">f", body, off)[0]
            off += 4
        elif serializer == 17:
            # Contact fixtures may include a setup heal before the first hit.
            # Decode the observed entity_effect color list; fail on any other
            # particle layout rather than silently dropping a metadata field.
            count, off = decode_varint_from_buf(body, off)
            if count < 0 or count > (len(body) - off) // 5:
                raise ValueError("Invalid particle metadata list length")
            particles = []
            for _ in range(count):
                particle, off = decode_varint_from_buf(body, off)
                if particle != entity_effect_id:
                    raise ValueError(f"Unsupported particle metadata type {particle}")
                color, = struct.unpack_from(">I", body, off)
                off += 4
                particles.append(f"ColorParticleOption:{color:08x}")
            value = "[" + ", ".join(particles) + "]"
        else:
            raise ValueError(f"Unsupported target metadata serializer {serializer}")
        fields.append([index, value])
    raise ValueError("Missing metadata terminator")


def number_or_text(value):
    try:
        return int(value)
    except ValueError:
        try:
            return float(value)
        except ValueError:
            return value


def read_trace(path, target, victim, names):
    packets = []
    states = []
    registries = json.loads(Path(".cache/mc-26.3/generated/reports/registries.json").read_text(encoding="utf-8"))
    entity_effect_id = registries["minecraft:particle_type"]["entries"]["minecraft:entity_effect"]["protocol_id"]
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        if line.startswith("ERROR\t"):
            raise ValueError(f"Oracle trace error: {line}")
        if line.startswith("STATE\t"):
            _, tick, who, phase, details = line.split("\t", 4)
            data = parse_details(details)
            if who == victim and int(data["entity"]) == target:
                states.append({"tick": int(tick), "phase": phase, **data})
            continue
        if line.startswith("LW_DAMAGE_STATE "):
            data = parse_details(line[len("LW_DAMAGE_STATE "):], " ")
            if data["player"] == victim and int(data["entity"]) == target:
                data["tick"] = int(data["tick"])
                states.append(data)
            continue
        match = re.fullmatch(r"(\d+)\t(\w+)\t(minecraft:\w+)\t(.*)", line)
        if match:
            tick, who, packet, details = match.groups()
            if packet not in ("minecraft:damage_event", "minecraft:set_entity_data"):
                continue
            data = parse_details(details)
            if int(data["entity"]) != target:
                continue
            fields = [[int(i), number_or_text(v)] for i, v in
                      (f.split(":", 1) for f in data.get("fields", "").split(",") if f)]
        else:
            match = re.fullmatch(r"LW_DAMAGE_PACKET tick=(\d+) player=(\w+) packet=(\d+) payload=([0-9a-f]*)", line)
            if not match:
                continue
            tick, who, pid, payload = match.groups()
            packet = names[int(pid)]
            if packet not in ("minecraft:damage_event", "minecraft:set_entity_data"):
                continue
            body = bytes.fromhex(payload)
            entity, _ = decode_varint_from_buf(body)
            if entity != target:
                continue
            fields = decode_metadata(body, target, entity_effect_id) if packet == "minecraft:set_entity_data" else []
        packets.append({"tick": int(tick), "who": who, "packet": packet, "fields": fields})
    if not packets:
        raise ValueError(f"No target packet records in {path}")
    return packets, states


def profile(packets, states, victim, observer):
    result = {}
    for who in (victim, observer):
        events = [p for p in packets if p["who"] == who]
        hits = [p["tick"] for p in events if p["packet"] == "minecraft:damage_event"]
        if not hits:
            raise ValueError(f"No target damage events for {who}")
        start = hits[0]
        metadata = [p for p in events if p["packet"] == "minecraft:set_entity_data" and p["tick"] >= start]
        clear = [p for p in metadata if any(i == 0 and isinstance(v, int) and not v & 1 for i, v in p["fields"])]
        # Compare every target field/order, including extra full metadata packets.
        # A clear packet still participates, but its timing is anchored to the
        # measured fire-state transition rather than an unrelated last-hit tick.
        sequence = [{"offset": None if p in clear else p["tick"] - start,
                     "fields": p["fields"]} for p in metadata]
        transitions = []
        previous = None
        for s in states:
            if s["tick"] < start - 1:
                continue
            # In this enclosed-lava fixture vanilla creative has fireTicks=1
            # and isOnFire=true even though its tracked visual flag is clear.
            # Anchor the latency to the sustained burn timer transition, not
            # to isOnFire (which is not the tracked visual flag).
            burning = int(s["fireTicks"]) > 1
            if previous is not None and burning != previous:
                transitions.append({"tick": s["tick"], "sustainedBurn": burning,
                                    "fireTicks": int(s["fireTicks"]), "onFire": s["onFire"],
                                    "phase": s["phase"]})
            previous = burning
        extinguished = [s["tick"] for s in transitions if not s["sustainedBurn"]]
        clear_latency = None
        if len(clear) == 1 and len(extinguished) == 1:
            clear_latency = clear[0]["tick"] - extinguished[0]
        result[who] = {"hit_ticks": hits, "hit_offsets": [t - start for t in hits],
                       "metadata": metadata, "sequence": sequence, "fire_transitions": transitions,
                       "clear_latency": clear_latency}
    return result


def compare(reference, candidate):
    failures = []
    for who, expected in reference.items():
        actual = candidate[who]
        if len(expected["hit_ticks"]) != 4 or actual["hit_offsets"] != expected["hit_offsets"]:
            failures.append(f"{who}: nonlethal hit schedule differs")
        if actual["sequence"] != expected["sequence"]:
            failures.append(f"{who}: metadata fields/order/timing differs")
        if expected["clear_latency"] is None or actual["clear_latency"] != expected["clear_latency"]:
            failures.append(f"{who}: extinguish state-to-packet latency differs or missing")
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("oracle")
    parser.add_argument("candidate")
    parser.add_argument("--oracle-json", required=True)
    parser.add_argument("--candidate-json", required=True)
    parser.add_argument("--victim", default="DiffBot")
    parser.add_argument("--observer", default="Steve")
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    names, _, _ = load_feedback_registry("lava")
    profiles = []
    for trace, capture in ((args.oracle, args.oracle_json), (args.candidate, args.candidate_json)):
        data = json.loads(Path(capture).read_text(encoding="utf-8"))
        if data["hazard"] != "lava" or data["windows"][-1]["victim_health"] != 4.0:
            raise ValueError("Expected the nonlethal four-hit lava fixture")
        packets, states = read_trace(trace, data["victim_eid"], args.victim, names)
        profiles.append(profile(packets, states, args.victim, args.observer))
    failures = compare(*profiles)
    report = {"oracle": profiles[0], "candidate": profiles[1], "failures": failures,
              "scope": "focused lava target metadata; strict raw wire/state parity remains separate"}
    Path(args.out).write_text(json.dumps(report, indent=2), encoding="utf-8")
    print("PASS" if not failures else "\n".join(failures))
    return bool(failures)


if __name__ == "__main__":
    raise SystemExit(main())
