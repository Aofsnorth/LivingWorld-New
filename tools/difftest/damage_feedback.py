#!/usr/bin/env python3
"""Capture ordered Java damage feedback from a real server, including raw payloads.

The contact probe uses a cactus on sand at a fixed position, with a second
client watching. Only the vanilla server supports deterministic tick stepping
here. Candidate wall-clock samples are explicitly marked as such.
"""
import argparse
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
import select
import zipfile

from difftest import (
    Java263Bot, JavaOracleServer, _prepare_lw_workdir, _wait_for_tcp_port,
    decode_varint_from_buf, encode_varint,
)
import difftest_core
import math
import struct


class TraceBot(Java263Bot):
    def __init__(self, port, name, packet_names, host="127.0.0.1"):
        super().__init__(host, port, name)
        self.packet_names = packet_names
        self.trace = []

    def _handle_play_packet(self, pid, data):
        name = self.packet_names.get(pid, str(pid))
        self.trace.append({"packet": name, "payload": data.hex()})
        super()._handle_play_packet(pid, data)


def probe(port, packet_names, oracle=None, host="127.0.0.1", damage_types=None,
          hazard="cactus", samples=21, wall_clock=False, victim_name="DiffBot", observer_name="Steve",
          stop_health=None):
    victim = TraceBot(port, victim_name, packet_names, host)
    observer = None
    try:
        if not victim.login():
            raise RuntimeError(f"victim login failed: {victim.disconnected_reason}")
        victim.pump(2)
        observer = TraceBot(port, observer_name, packet_names, host)
        if not observer.login():
            raise RuntimeError(f"observer login failed: {observer.disconnected_reason}")
        observer.pump(2)
        victim.pump(1)

        def drain(seconds=0.2):
            deadline = time.monotonic() + seconds
            clients = (victim, observer)
            # Service both connections during the same observation interval.
            # Serial pumping doubles the duration and can hide disconnects.
            while time.monotonic() < deadline:
                for bot in clients:
                    if bot.state != "play" or bot.disconnected_reason:
                        raise RuntimeError(f"{bot.username}: {bot.disconnected_reason}")
                ready, _, _ = select.select([bot.sock for bot in clients], [], [],
                                            max(0, deadline - time.monotonic()))
                for bot in clients:
                    if bot.rx_buf or bot.sock in ready:
                        bot.pump(0.001)

        def command(cmd):
            # Standalone traces keep stable role names; suites use distinct
            # accounts so earlier scenarios cannot leak persisted health.
            cmd = cmd.replace("DiffBot", victim_name).replace("Steve", observer_name)
            if oracle:
                print(cmd, oracle.send_command(cmd), flush=True)
            else:
                victim.send_command(cmd)
            drain()

        if oracle and not wall_clock:
            oracle.tick_freeze()
        elif oracle and oracle.frozen:
            oracle.tick_unfreeze()
        if oracle:
            command("gamerule natural_health_regeneration false")
            command("gamerule random_tick_speed 0")
        else:
            command("gamerule natural_health_regeneration false")
        command("gamemode creative DiffBot")
        command("gamemode creative Steve")
        command("effect clear DiffBot")
        command("effect give DiffBot minecraft:instant_health 1 4")
        command("setblock 0 98 0 minecraft:stone")
        command("setblock 0 100 0 minecraft:air")
        command("setblock 0 101 0 minecraft:air")
        if hazard not in ("lava", "water"):
            for y in (100, 101):
                for x, z in ((-1, 0), (1, 0), (0, -1), (0, 1)):
                    command(f"setblock {x} {y} {z} minecraft:air")
        command("setblock 0 99 0 minecraft:sand" if hazard == "cactus" else
                "setblock 0 99 0 minecraft:magma_block" if hazard == "magma" else
                "setblock 0 99 0 minecraft:stone")
        if hazard == "cactus":
            command("setblock 0 100 0 minecraft:cactus")
        elif hazard in ("lava", "water"):
            for y in (100, 101):
                for x, z in ((-1, 0), (1, 0), (0, -1), (0, 1)):
                    command(f"setblock {x} {y} {z} minecraft:stone")
            command(f"setblock 0 100 0 minecraft:{hazard}")
            if hazard == "water":
                command("setblock 0 101 0 minecraft:water")
        elif hazard == "fire":
            command("setblock 0 100 0 minecraft:fire")
        command("setblock 2 99 0 minecraft:stone")
        command("tp Steve 2 100 0.5")
        if damage_types:
            command("setblock 4 99 0 minecraft:stone")
            command("tp DiffBot 4.5 100 0.5")
            command("gamemode survival DiffBot")
            windows = []
            for damage_type in damage_types:
                # Isolate each hit from the previous invulnerability interval.
                drain(0.6)
                victim.trace.clear()
                observer.trace.clear()
                health_before = victim.health
                command(f"damage DiffBot 1 minecraft:{damage_type}")
                windows.append({"window": damage_type, "health_before": health_before,
                                "victim_health": victim.health, "victim": victim.trace[:],
                                "observer": observer.trace[:]})
            return {"victim_eid": victim.player_eid, "observer_eid": observer.player_eid,
                    "clock": "wall_clock_command_probe", "windows": windows}
        command("tp DiffBot 0.5 100 0.5")
        drain()
        if victim.health != 20.0:
            raise RuntimeError(f"Contact probe needs full health, got {victim.health}")
        victim.trace.clear()
        observer.trace.clear()
        command("gamemode survival DiffBot")
        windows = []

        def capture(label):
            windows.append({
                "window": label, "victim_health": victim.health,
                "victim": victim.trace[:], "observer": observer.trace[:],
            })
            victim.trace.clear()
            observer.trace.clear()

        capture("survival_transition")
        for tick in range(1, samples + 1):
            if stop_health is not None and victim.health <= stop_health:
                break
            if oracle and not wall_clock:
                oracle.tick_step(1)
            if hazard == "magma":
                victim.move_to(0.5, 100, 0.5, on_ground=True)
            drain(0.05)
            capture(tick)
            if victim.health <= 0:
                break
        if stop_health is not None and victim.health != stop_health:
            raise RuntimeError(f"Expected nonlethal health endpoint {stop_health}, got {victim.health}")
        if victim.health > 0:
            command("gamemode creative DiffBot")
            drain(0.25)
            capture("settled")
            if stop_health is not None and victim.health != stop_health:
                raise RuntimeError(f"Damage during settlement: expected {stop_health}, got {victim.health}")
        return {"victim_eid": victim.player_eid, "observer_eid": observer.player_eid,
                "hazard": hazard,
                "clock": "oracle_step_with_player_ticks" if oracle and not wall_clock else "wall_clock",
                "windows": windows}
    finally:
        victim.close()
        if observer:
            observer.close()


_HAZARD_DAMAGE_TYPES = {
    "cactus": "cactus",
    "magma": "hot_floor",
    "lava": "lava",
    "fire": "in_fire",
    "water": "drown",
}

_HAZARD_HURT_SOUNDS = {
    "cactus": "minecraft:entity.player.hurt",
    "magma": "minecraft:entity.player.hurt_on_fire",
    "lava": "minecraft:entity.player.hurt_on_fire",
    "fire": "minecraft:entity.player.hurt_on_fire",
    "water": "minecraft:entity.player.hurt_drown",
}


def _resolve_reports_dir(reports_dir: Path | None = None) -> Path:
    if reports_dir is not None:
        return Path(reports_dir)
    return Path(__file__).resolve().parents[2] / ".cache/mc-26.3/generated/reports"


def _decode_set_health_packet(body: bytes) -> tuple[float | None, int | None, float | None, str | None]:
    """Decode `minecraft:set_health` (f32 health, VarInt food, f32 saturation) with exact length check."""
    if len(body) < 9:
        return None, None, None, f"truncated SetHealth ({len(body)}B)"
    health_val = struct.unpack_from(">f", body, 0)[0]
    try:
        food_val, off = decode_varint_from_buf(body, 4)
    except Exception as exc:
        return None, None, None, f"invalid SetHealth food varint: {exc}"
    if len(body) - off != 4:
        return None, None, None, f"invalid SetHealth trailing/missing bytes (rem={len(body) - off})"
    sat_val = struct.unpack_from(">f", body, off)[0]
    if math.isnan(health_val) or math.isnan(sat_val):
        return health_val, food_val, sat_val, "NaN in SetHealth"
    if not (0 <= food_val <= 20):
        return health_val, food_val, sat_val, f"SetHealth food out of range: {food_val}"
    if not (0.0 <= sat_val <= 20.0):
        return health_val, food_val, sat_val, f"SetHealth saturation out of range: {sat_val}"
    return health_val, food_val, sat_val, None


def _extract_metadata_health(body: bytes, victim_eid: int) -> tuple[bool, float | None, str | None]:
    """Parse multi-field Java 26.3 `set_entity_data` TLV stream for `victim_eid`.

    Returns `(matches_victim, health_float_or_None, error_or_None)`.
    Supports bundled multi-field packets (e.g. health index 0x09 + effect particle list 0x0a).
    """
    try:
        entity, off = decode_varint_from_buf(body, 0)
    except Exception as exc:
        return False, None, f"invalid metadata entity varint: {exc}"
    if entity != victim_eid:
        return False, None, None
    health_val: float | None = None
    while off < len(body):
        index = body[off]
        off += 1
        if index == 255:
            if off != len(body):
                return True, health_val, "trailing metadata bytes"
            return True, health_val, None
        try:
            serializer, off = decode_varint_from_buf(body, off)
            if serializer == 0:
                if off + 1 > len(body):
                    return True, health_val, "truncated byte metadata"
                off += 1
            elif serializer in (1, 2, 20, 42):
                _, off = decode_varint_from_buf(body, off)
            elif serializer == 3:
                if off + 4 > len(body):
                    return True, health_val, "truncated float metadata"
                val = struct.unpack_from(">f", body, off)[0]
                off += 4
                if index == 9:
                    health_val = val
            elif serializer == 8:
                if off + 1 > len(body):
                    return True, health_val, "truncated bool metadata"
                off += 1
            elif serializer == 17:
                count, off = decode_varint_from_buf(body, off)
                if count < 0 or count > (len(body) - off) // 5:
                    return True, health_val, "invalid particle metadata list length"
                for _ in range(count):
                    _, off = decode_varint_from_buf(body, off)
                    if off + 4 > len(body):
                        return True, health_val, "truncated particle metadata color"
                    off += 4
            else:
                return True, health_val, f"unsupported metadata serializer {serializer}"
        except Exception as exc:
            return True, health_val, f"metadata decode error: {exc}"
    return True, health_val, "missing metadata terminator"


def check_contact_feedback(trace, damage_id, sound_id, reports_dir: Path | None = None):
    """Check the oracle-observed feedback contract, not complete wire parity.

    Raw traces retain all packet fields, including entity IDs and sound seeds.
    The assertions address the actual victim ID in each independent session.
    """
    failures = []
    hazard = trace.get("hazard")
    lava = hazard == "lava"
    damage_per_hit = 4.0 if lava else 2.0 if hazard == "water" else 1.0
    burn_id = None
    if lava:
        reports = _resolve_reports_dir(reports_dir)
        registries = json.loads((reports / "registries.json").read_text(encoding="utf-8"))
        burn_id = registries["minecraft:sound_event"]["entries"]["minecraft:entity.generic.burn"]["protocol_id"] + 1
    victim_eid = trace["victim_eid"]
    eid = encode_varint(victim_eid)
    damage_payload = eid + encode_varint(damage_id) + b"\0\0\0"
    for role in ("victim", "observer"):
        packets = [(p["packet"], bytes.fromhex(p["payload"]))
                   for w in trace["windows"] for p in w[role]]
        events = [i for i, (name, body) in enumerate(packets)
                  if name == "minecraft:damage_event" and body.startswith(eid)]
        if not events:
            failures.append(f"{role}: no damage event for victim")
        for i in events:
            if packets[i][1] != damage_payload:
                failures.append(f"{role}: unexpected damage event payload")
        animations = [body for name, body in packets
                      if name == "minecraft:hurt_animation" and body.startswith(eid)]
        if animations:
            failures.append(f"{role}: {len(animations)} unexpected hurt animations")
        sounds = []
        burns = []
        for i, (name, body) in enumerate(packets):
            if name == "minecraft:sound":
                try:
                    holder, off = decode_varint_from_buf(body)
                except Exception:
                    failures.append(f"{role}: malformed sound holder varint")
                    continue
                if holder == 0:
                    failures.append(f"{role}: unexpected inline direct sound")
                    continue
                if holder == sound_id + 1:
                    sounds.append(i)
                    try:
                        category, off = decode_varint_from_buf(body, off)
                    except Exception:
                        failures.append(f"{role}: malformed hurt sound category")
                        continue
                    if len(body) - off != 28:
                        failures.append(f"{role}: invalid hurt sound size")
                    else:
                        sx, sy, sz, volume, pitch, _seed = struct.unpack_from(">iiiffq", body, off)
                        if category != 7 or abs(volume - 1.0) > 1e-6 or not (0.8 <= pitch <= 1.2):
                            failures.append(f"{role}: incorrect hurt sound fields")
                        if not (abs(sx - 4) <= 12 and abs(sy - 800) <= 16 and abs(sz - 4) <= 12):
                            failures.append(f"{role}: hurt sound position out of bounds ({sx},{sy},{sz})")
                elif lava and holder == burn_id:
                    burns.append(i)
                    try:
                        category, off = decode_varint_from_buf(body, off)
                    except Exception:
                        failures.append(f"{role}: malformed generic burn sound category")
                        continue
                    if len(body) - off != 28:
                        failures.append(f"{role}: invalid generic burn sound size")
                    else:
                        sx, sy, sz, volume, pitch, _seed = struct.unpack_from(">iiiffq", body, off)
                        if category != 7 or abs(volume - 0.4) > 1e-6 or not 2.0 <= pitch <= 2.4:
                            failures.append(f"{role}: incorrect generic burn sound fields")
                        if not (abs(sx - 4) <= 12 and abs(sy - 800) <= 16 and abs(sz - 4) <= 12):
                            failures.append(f"{role}: generic burn sound position out of bounds ({sx},{sy},{sz})")
        expected = 0 if role == "victim" else len(events)
        if len(sounds) != expected:
            failures.append(f"{role}: {len(sounds)} explicit hurt sounds, expected {expected}")
        # Every accepted nonlethal hit must have the corresponding
        # health update and metadata. Ignore unrelated entities.
        for hit, (first, end) in enumerate(zip(events, events[1:] + [len(packets)]), 1):
            expected_hp = max(0.0, 20.0 - hit * damage_per_hit)
            matching_meta = []
            matching_set_health = []
            for idx in range(first + 1, end):
                name, body = packets[idx]
                if name == "minecraft:set_entity_data":
                    matches, hp_val, err = _extract_metadata_health(body, victim_eid)
                    if matches and err:
                        failures.append(f"{role}: hit {hit} malformed metadata: {err}")
                    elif matches and hp_val is not None:
                        if abs(hp_val - expected_hp) <= 1e-6:
                            matching_meta.append(body)
                        else:
                            failures.append(
                                f"{role}: hit {hit} unexpected metadata health {hp_val}, expected {expected_hp}"
                            )
                elif name == "minecraft:set_health" and role == "victim":
                    hp_val, food_val, sat_val, err = _decode_set_health_packet(body)
                    if err:
                        failures.append(f"{role}: hit {hit} invalid SetHealth: {err}")
                    elif hp_val is not None:
                        if abs(hp_val - expected_hp) <= 1e-6:
                            matching_set_health.append((idx, hp_val, food_val, sat_val))
                        else:
                            failures.append(
                                f"{role}: hit {hit} unexpected SetHealth {hp_val}, expected {expected_hp}"
                            )
            if len(matching_meta) != 1:
                failures.append(f"{role}: hit {hit} health metadata count {len(matching_meta)}, expected 1")
            if role == "victim":
                if len(matching_set_health) != 1:
                    failures.append(f"{role}: hit {hit} SetHealth count {len(matching_set_health)}, expected 1")
            elif sum(first < i < end for i in sounds) != 1:
                failures.append(f"{role}: hit {hit} sound order/count differs")
            if lava:
                hit_burns = [i for i in burns if first < i < end]
                if len(hit_burns) != 1:
                    failures.append(f"{role}: hit {hit} generic burn count {len(hit_burns)}, expected 1")
                elif role == "observer" and not any(first < i < hit_burns[0] for i in sounds):
                    failures.append(f"{role}: hit {hit} generic burn precedes hurt sound")
                elif role == "victim" and not any(idx > hit_burns[0] for idx, _, _, _ in matching_set_health):
                    failures.append(f"{role}: hit {hit} generic burn must precede health")
    return failures


def _load_damage_type_names(reports):
    damage_dir = reports.parent / "data/minecraft/damage_type"
    damage_files = sorted(damage_dir.glob("*.json"))
    if damage_files:
        return [p.stem for p in damage_files]
    jar_path = reports.parents[1] / "server.jar"
    if not jar_path.is_file():
        raise FileNotFoundError(
            f"Missing damage_type data under {damage_dir} and fallback jar {jar_path}"
        )
    prefix = "data/minecraft/damage_type/"
    with zipfile.ZipFile(jar_path) as outer:
        names = [
            Path(n).stem
            for n in outer.namelist()
            if n.startswith(prefix) and n.endswith(".json")
        ]
        if names:
            return sorted(names)
        inner_candidates = [
            n for n in outer.namelist()
            if n.startswith("META-INF/versions/") and n.endswith(".jar")
        ]
        for inner_name in sorted(inner_candidates):
            with zipfile.ZipFile(io.BytesIO(outer.read(inner_name))) as inner:
                inner_names = [
                    Path(n).stem
                    for n in inner.namelist()
                    if n.startswith(prefix) and n.endswith(".json")
                ]
                if inner_names:
                    return sorted(inner_names)
    raise ValueError(f"No {prefix}*.json entries found in {jar_path}")


def load_feedback_registry(hazard="cactus", reports_dir: Path | None = None):
    if hazard not in _HAZARD_DAMAGE_TYPES:
        raise ValueError(f"Unsupported hazard {hazard!r}; expected one of {sorted(_HAZARD_DAMAGE_TYPES)}")
    reports = _resolve_reports_dir(reports_dir)
    packets = json.loads((reports / "packets.json").read_text(encoding="utf-8"))
    names = {v["protocol_id"]: k for k, v in packets["play"]["clientbound"].items()}
    registries = json.loads((reports / "registries.json").read_text(encoding="utf-8"))
    sound = _HAZARD_HURT_SOUNDS[hazard]
    sound_id = registries["minecraft:sound_event"]["entries"][sound]["protocol_id"]
    damage_types = _load_damage_type_names(reports)
    damage_id = damage_types.index(_HAZARD_DAMAGE_TYPES[hazard])
    return names, damage_id, sound_id


def check_damage_types_trace(trace) -> list[str]:
    """Validate a `--damage-types` command-probe trace (victim/observer damage_event, SetHealth, metadata)."""
    failures: list[str] = []
    victim_eid = trace["victim_eid"]
    eid = encode_varint(victim_eid)
    windows = trace.get("windows") or []
    if not windows:
        return ["damage_types trace has no windows"]
    for win in windows:
        label = win.get("window", "?")
        expected_hp = win.get("victim_health")
        for role in ("victim", "observer"):
            packets = [(p["packet"], bytes.fromhex(p["payload"])) for p in win.get(role, [])]
            dmg_events = [b for n, b in packets if n == "minecraft:damage_event" and b.startswith(eid)]
            if not dmg_events:
                failures.append(f"{label}/{role}: missing damage_event for victim")
            meta_hps = []
            for n, b in packets:
                if n == "minecraft:set_entity_data":
                    matches, hp_val, err = _extract_metadata_health(b, victim_eid)
                    if matches and err:
                        failures.append(f"{label}/{role}: malformed metadata: {err}")
                    elif matches and hp_val is not None:
                        meta_hps.append(hp_val)
            if not meta_hps:
                failures.append(f"{label}/{role}: missing health metadata")
            elif expected_hp is not None and any(abs(h - expected_hp) > 1e-6 for h in meta_hps):
                failures.append(f"{label}/{role}: metadata health {meta_hps} mismatches expected {expected_hp}")
            if role == "victim":
                sh_hps = []
                for n, b in packets:
                    if n == "minecraft:set_health":
                        hp_val, _, _, err = _decode_set_health_packet(b)
                        if err:
                            failures.append(f"{label}/victim: invalid SetHealth: {err}")
                        elif hp_val is not None:
                            sh_hps.append(hp_val)
                if not sh_hps:
                    failures.append(f"{label}/victim: missing SetHealth")
                elif expected_hp is not None and any(abs(h - expected_hp) > 1e-6 for h in sh_hps):
                    failures.append(f"{label}/victim: SetHealth {sh_hps} mismatches expected {expected_hp}")
    return failures


def compare_contact_traces(reference, candidate, *, normalize_session: bool = False):
    """Fail closed: the focused contract alone does not establish strict parity.

    When `normalize_session=True`, applies `difftest_core` whitelist-only
    session normalization (keep_alive_id, server_brand, entity_uuid) before
    comparing raw packet payloads while preserving all gameplay/sound/FX bytes.
    """
    if normalize_session:
        reference = difftest_core.normalize_trace_whitelist_only(reference)
        candidate = difftest_core.normalize_trace_whitelist_only(candidate)
    diffs = []
    if reference["clock"] != candidate["clock"]:
        diffs.append({"field": "clock", "reference": reference["clock"], "candidate": candidate["clock"]})
    if len(reference["windows"]) != len(candidate["windows"]):
        diffs.append({"field": "window_count", "reference": len(reference["windows"]),
                      "candidate": len(candidate["windows"])})
    for left, right in zip(reference["windows"], candidate["windows"]):
        for key in ("window", "victim_health", "victim", "observer"):
            lval = difftest_core.normalize_raw_packets(left[key]) if (normalize_session and key in ("victim", "observer")) else left[key]
            rval = difftest_core.normalize_raw_packets(right[key]) if (normalize_session and key in ("victim", "observer")) else right[key]
            if lval != rval:
                if key in ("victim", "observer"):
                    # The original ordered payloads remain in the report. Do not
                    # silently discard entity IDs, sound seeds, or any other field.
                    first = next((i for i, pair in enumerate(zip(lval, rval))
                                  if pair[0] != pair[1]), min(len(lval), len(rval)))
                    diffs.append({"field": f"{left['window']}.{key}", "first_difference": first,
                                  "reference_count": len(lval), "candidate_count": len(rval)})
                else:
                    diffs.append({"field": f"{left['window']}.{key}", "reference": lval, "candidate": rval})
    return diffs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", help="LivingWorld binary; omit to start vanilla")
    parser.add_argument("--port", type=int, default=39667)
    parser.add_argument("--out")
    parser.add_argument("--damage-types", nargs="+",
                        help="Command-triggered damage type probe (supported on both vanilla oracle and LivingWorld binary)")
    parser.add_argument("--hazard", choices=["cactus", "magma", "lava", "water", "fire"], default="cactus")
    parser.add_argument("--samples", type=int, default=21)
    parser.add_argument("--stop-health", type=float, help="Required nonlethal endpoint before creative settlement")
    parser.add_argument("--wall-clock", action="store_true", help="Use wall-clock windows for both implementations")
    parser.add_argument("--tick-trace", help="Write packet enqueue ticks (Java 25 required for vanilla)")
    parser.add_argument("--check-feedback", nargs=2, metavar=("ORACLE", "CANDIDATE"),
                        help="Check cactus feedback contract against captured oracle and candidate traces")
    args = parser.parse_args()
    names, damage_id, sound_id = load_feedback_registry(args.hazard)
    if args.check_feedback:
        failed = False
        oracle_trace = json.loads(Path(args.check_feedback[0]).read_text(encoding="utf-8"))
        candidate_trace = json.loads(Path(args.check_feedback[1]).read_text(encoding="utf-8"))
        for label, trace in (("oracle", oracle_trace), ("candidate", candidate_trace)):
            if trace.get("clock") == "wall_clock_command_probe":
                failures = check_damage_types_trace(trace)
            else:
                failures = check_contact_feedback(trace, damage_id, sound_id)
            print(label, "PASS" if not failures else "\n  " + "\n  ".join(failures))
            failed |= bool(failures)
        diffs = compare_contact_traces(oracle_trace, candidate_trace, normalize_session=True)
        print("comparison", "PASS" if not diffs else "\n  " + "\n  ".join(json.dumps(d) for d in diffs))
        failed |= bool(diffs)
        return int(failed)
    if not args.out:
        parser.error("--out is required when capturing")
    if args.binary:
        directory = _prepare_lw_workdir(12345, "127.0.0.1", args.port, args.port + 1)
        trace_file = open(args.tick_trace, "w", encoding="utf-8") if args.tick_trace else None
        flags = ["--trace-damage"] if trace_file else []
        proc = subprocess.Popen([os.path.abspath(args.binary), "--no-tui", *flags],
                                cwd=directory, stdout=trace_file or subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL)
        try:
            if not _wait_for_tcp_port("127.0.0.1", args.port):
                raise RuntimeError("LivingWorld did not listen")
            result = probe(args.port, names, damage_types=args.damage_types,
                           hazard=args.hazard, samples=args.samples, wall_clock=args.wall_clock,
                           stop_health=args.stop_health)
        finally:
            proc.terminate()
            proc.wait(timeout=15)
            if trace_file:
                trace_file.close()
            shutil.rmtree(directory, ignore_errors=True)
    else:
        jvm_args = []
        if args.tick_trace:
            from build_tick_agent import build_tick_agent
            trace_path = Path(args.tick_trace).resolve()
            trace_path.parent.mkdir(parents=True, exist_ok=True)
            jvm_args.append(f"-javaagent:{build_tick_agent()}={trace_path}")
        oracle = JavaOracleServer(port=args.port, echo_logs=True, jvm_args=jvm_args)
        try:
            oracle.start()
            result = probe(args.port, names, oracle, damage_types=args.damage_types,
                           hazard=args.hazard, samples=args.samples, wall_clock=args.wall_clock,
                           stop_health=args.stop_health)
        finally:
            oracle.stop()
        if args.tick_trace:
            lines = trace_path.read_text(encoding="utf-8").splitlines()
            if ("READY" not in lines or "PLAYER_READY" not in lines
                    or any(line.startswith("ERROR") for line in lines)
                    or not any("\tminecraft:damage_event" in line for line in lines)
                    or not any(line.startswith("STATE\t") for line in lines)):
                raise RuntimeError(f"Invalid tick trace: {trace_path}")
    Path(args.out).write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(f"Captured {len(result['windows'])} windows; final health "
          f"{result['windows'][-1]['victim_health']}", flush=True)


if __name__ == "__main__":
    raise SystemExit(main())
