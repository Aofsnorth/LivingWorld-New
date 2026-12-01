#!/usr/bin/env python3
"""Physical Absorption + Fall Damage differential fixture, Java protocol 777.

Runs a 4-phase physical absorption lifecycle (grant -> hit_absorbed ->
hit_deplete -> clear_after) using real physical fall damage (NO /damage
command) on either official vanilla Java 26.3 (with tick-agent.jar) or
LivingWorld, with identical vanilla-gravity movement steps and ClientTickEnd
pairs for both victim (DiffBot) and observer (Steve).

Also provides --compare <oracle_dir> <candidate_dir> to verify parity across
HP, absorption metadata (index 17), health metadata (index 9),
update_mob_effect/remove_mob_effect (ID 21), update_attributes
(minecraft:max_absorption), damage_event (fall), and SetHealth suppression
on fully absorbed fall hits.
"""
import argparse
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import time

from contact_motion import raw_packet, varint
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
    Java263Bot,
    JavaOracleServer,
    _prepare_lw_workdir,
    _wait_for_tcp_port,
)
from fall_damage_fixture import (
    OBSERVER,
    SETTLE_TICKS,
    VICTIM,
    decode_damage_event,
    decode_set_health,
    decode_sound,
    fall_trajectory,
    load_registries as load_fall_registries,
)


REPORTS = Path(".cache/mc-26.3/generated/reports")
HEALTH_META_INDEX = 9
ABSORPTION_META_INDEX = 17
ABSORPTION_EFFECT_NAME = "minecraft:absorption"
MAX_ABSORPTION_ATTR_NAME = "minecraft:max_absorption"

PACKETS = BASE_PACKETS | {
    "minecraft:update_mob_effect",
    "minecraft:remove_mob_effect",
    "minecraft:update_attributes",
}


class AbsorptionCaptureBot(CaptureBot):
    """CaptureBot extended to record mob-effect and attribute packets."""

    def _handle_play_packet(self, pid, data):
        name = self.names.get(pid, str(pid))
        if name in PACKETS or (
            self.candidate
            and name
            in {
                "minecraft:block_update",
                "minecraft:section_blocks_update",
                "minecraft:add_entity",
            }
        ):
            self.record["received"].append(
                {
                    "ns": time.perf_counter_ns(),
                    "packet": name,
                    "id": pid,
                    "payload": data.hex(),
                }
            )
        Java263Bot._handle_play_packet(self, pid, data)


def load_all_registries():
    sound_names, damage_names = load_fall_registries()
    regs = json.loads((REPORTS / "registries.json").read_text(encoding="utf-8"))
    effect_names = {
        v["protocol_id"]: k for k, v in regs["minecraft:mob_effect"]["entries"].items()
    }
    attribute_names = {
        v["protocol_id"]: k for k, v in regs["minecraft:attribute"]["entries"].items()
    }
    entity_effect_particle_id = regs["minecraft:particle_type"]["entries"][
        "minecraft:entity_effect"
    ]["protocol_id"]
    absorption_effect_id = regs["minecraft:mob_effect"]["entries"][
        ABSORPTION_EFFECT_NAME
    ]["protocol_id"]
    max_absorption_attr_id = regs["minecraft:attribute"]["entries"][
        MAX_ABSORPTION_ATTR_NAME
    ]["protocol_id"]
    return {
        "sound_names": sound_names,
        "damage_names": damage_names,
        "effect_names": effect_names,
        "attribute_names": attribute_names,
        "entity_effect_particle_id": entity_effect_particle_id,
        "absorption_effect_id": absorption_effect_id,
        "max_absorption_attr_id": max_absorption_attr_id,
    }


def decode_mob_effect(packet_name, payload_hex, effect_names):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    effect_id, off = varint(raw, off)
    info = {
        "packet": packet_name,
        "entity_id": eid,
        "effect_id": effect_id,
        "effect_name": effect_names.get(effect_id, f"id:{effect_id}"),
        "payload": payload_hex,
    }
    if packet_name == "minecraft:update_mob_effect":
        amplifier, off = varint(raw, off)
        duration, off = varint(raw, off)
        flags = raw[off] if off < len(raw) else None
        info["amplifier"] = amplifier
        info["duration"] = duration
        info["flags"] = flags
    return info


def decode_update_attributes(payload_hex, attribute_names):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    prop_count, off = varint(raw, off)
    attrs = []
    for _ in range(prop_count):
        attr_id, off = varint(raw, off)
        (base_val,) = struct.unpack_from(">d", raw, off)
        off += 8
        mod_count, off = varint(raw, off)
        modifiers = []
        for _ in range(mod_count):
            id_len, off = varint(raw, off)
            mod_id = raw[off : off + id_len].decode("utf-8", errors="replace")
            off += id_len
            (amount,) = struct.unpack_from(">d", raw, off)
            off += 8
            operation = raw[off]
            off += 1
            modifiers.append(
                {
                    "id": mod_id,
                    "amount": amount,
                    "operation": operation,
                }
            )
        attrs.append(
            {
                "attribute_id": attr_id,
                "attribute": attribute_names.get(attr_id, f"id:{attr_id}"),
                "base": base_val,
                "modifiers": modifiers,
            }
        )
    return {
        "entity_id": eid,
        "attributes": attrs,
        "payload": payload_hex,
    }


def decode_entity_metadata(payload_hex, victim_eid, entity_effect_particle_id):
    raw = bytes.fromhex(payload_hex)
    eid, off = varint(raw, 0)
    if eid != victim_eid:
        return None
    body = raw[off:]
    fields = []
    health = None
    absorption = None
    pos = 0
    partial = False
    while pos < len(body):
        index = body[pos]
        pos += 1
        if index == 255:
            break
        serializer, pos = varint(body, pos)
        if serializer == 0:  # Byte
            (val,) = struct.unpack_from(">b", body, pos)
            pos += 1
        elif serializer in (1, 20, 42):  # VarInt, Pose, HumanoidArm
            val, pos = varint(body, pos)
        elif serializer == 3:  # Float
            (val,) = struct.unpack_from(">f", body, pos)
            pos += 4
            if index == HEALTH_META_INDEX:
                health = round(val, 4)
            elif index == ABSORPTION_META_INDEX:
                absorption = round(val, 4)
        elif serializer == 8:  # Boolean
            val = bool(body[pos])
            pos += 1
        elif serializer == 17:  # Particles list
            count, pos = varint(body, pos)
            particles = []
            for _ in range(count):
                ptype, pos = varint(body, pos)
                if ptype == entity_effect_particle_id:
                    (color,) = struct.unpack_from(">I", body, pos)
                    pos += 4
                    particles.append(f"entity_effect:{color:08x}")
                else:
                    partial = True
                    particles.append(f"particle:{ptype}:unparsed")
                    break
            val = particles
            if partial:
                fields.append({"index": index, "serializer": serializer, "value": val})
                break
        else:
            partial = True
            fields.append(
                {
                    "index": index,
                    "serializer": serializer,
                    "unparsed_hex": body[pos:].hex(),
                }
            )
            break
        fields.append({"index": index, "serializer": serializer, "value": val})

    # Fallback suffix check for absorption float (index 17 = 0x11, float = 0x03)
    # in case an unparsed earlier serializer stopped the loop before index 17.
    if absorption is None and len(body) >= 7 and body[-1] == 0xFF and body[-7:-5] == b"\x11\x03":
        (val,) = struct.unpack_from(">f", body, len(body) - 5)
        absorption = round(val, 4)

    return {
        "fields": fields,
        "health": health,
        "absorption": absorption,
        "partial_decode": partial,
        "raw_body": body.hex(),
    }


def setup_commands(candidate):
    cmds = [
        (VICTIM, "gamerule " + ("doMobSpawning" if candidate else "spawn_mobs") + " false"),
        (VICTIM, "gamerule natural_health_regeneration false"),
        (VICTIM, "gamerule " + ("randomTickSpeed" if candidate else "random_tick_speed") + " 0"),
        (VICTIM, "gamemode creative DiffBot"),
        (OBSERVER, "gamemode creative Steve"),
        (VICTIM, "effect clear DiffBot"),
        (VICTIM, "setblock 0 98 0 minecraft:stone"),
        (VICTIM, "setblock 0 99 0 minecraft:stone"),
        (VICTIM, "setblock 2 99 0 minecraft:stone"),
    ]
    for y in range(100, 112):
        cmds.append((VICTIM, f"setblock 0 {y} 0 minecraft:air"))
    cmds.extend(
        [
            (VICTIM, "setblock 2 100 0 minecraft:air"),
            (VICTIM, "setblock 2 101 0 minecraft:air"),
            (OBSERVER, "tp Steve 2.5 100 0.5"),
            (VICTIM, "tp DiffBot 0.5 100 0.5"),
            (VICTIM, "gamemode survival DiffBot"),
        ]
    )
    return cmds


def send_cmd(cmd, actor_bot, oracle, bot_list, settle=0.15):
    if oracle:
        oracle.send_command(cmd)
    else:
        actor_bot.send_command(cmd)
    drain(bot_list, settle)


def step_stationary(tail, bots, bot_list, ticks=SETTLE_TICKS):
    last_tick, _ = next_boundary(tail, bot_list, None)
    for _ in range(ticks):
        last_tick, _ = next_boundary(tail, bot_list, last_tick)
        bots[VICTIM].send_packet(30, struct.pack(">dddB", 0.5, 100.0, 0.5, 1))
        bots[VICTIM].send_packet(13, b"")
        bots[OBSERVER].send_packet(30, struct.pack(">dddB", 2.5, 100.0, 0.5, 1))
        bots[OBSERVER].send_packet(13, b"")
        drain(bot_list, 0.005)
    return last_tick


def step_fall(tail, bots, bot_list, drop_height):
    steps = fall_trajectory(drop_height)
    last_tick, _ = next_boundary(tail, bot_list, None)
    for y, on_ground in steps:
        last_tick, _ = next_boundary(tail, bot_list, last_tick)
        bots[VICTIM].send_packet(
            30, struct.pack(">dddB", 0.5, y, 0.5, 1 if on_ground else 0)
        )
        bots[VICTIM].send_packet(13, b"")
        bots[OBSERVER].send_packet(30, struct.pack(">dddB", 2.5, 100.0, 0.5, 1))
        bots[OBSERVER].send_packet(13, b"")
        drain(bot_list, 0.005)
    return last_tick, len(steps)


def summarize_phase_records(records, victim_eid, regs):
    out = {}
    for role, name in (("owner", VICTIM), ("observer", OBSERVER)):
        damage_events = []
        hurt_anims = []
        set_health = []
        sounds = []
        victim_meta = []
        absorption_values = []
        health_meta_values = []
        mob_effects = []
        attributes = []
        victim_motion = []
        for p in records[name]["received"]:
            pname = p["packet"]
            if pname == "minecraft:damage_event":
                d = decode_damage_event(p["payload"], regs["damage_names"])
                if d["entity_id"] == victim_eid:
                    damage_events.append(d)
            elif pname == "minecraft:hurt_animation":
                eid, _ = raw_packet(p["payload"])
                if eid == victim_eid:
                    hurt_anims.append(p["payload"])
            elif pname == "minecraft:set_health":
                set_health.append(decode_set_health(p["payload"]))
            elif pname == "minecraft:sound":
                sounds.append(decode_sound(p["payload"], regs["sound_names"]))
            elif pname == "minecraft:set_entity_data":
                decoded = decode_entity_metadata(
                    p["payload"], victim_eid, regs["entity_effect_particle_id"]
                )
                if decoded is not None:
                    victim_meta.append(decoded)
                    if decoded["absorption"] is not None:
                        absorption_values.append(decoded["absorption"])
                    if decoded["health"] is not None:
                        health_meta_values.append(decoded["health"])
            elif pname in ("minecraft:update_mob_effect", "minecraft:remove_mob_effect"):
                eff = decode_mob_effect(pname, p["payload"], regs["effect_names"])
                if eff["entity_id"] == victim_eid:
                    mob_effects.append(eff)
            elif pname == "minecraft:update_attributes":
                attr = decode_update_attributes(p["payload"], regs["attribute_names"])
                if attr["entity_id"] == victim_eid:
                    attributes.append(attr)
            elif pname == "minecraft:set_entity_motion":
                eid, body = raw_packet(p["payload"])
                if eid == victim_eid:
                    victim_motion.append(body.hex())
        out[role] = {
            "damage_events": damage_events,
            "hurt_animations": hurt_anims,
            "set_health": set_health,
            "sounds": sounds,
            "victim_metadata": victim_meta,
            "absorption_values": absorption_values,
            "health_meta_values": health_meta_values,
            "mob_effects": mob_effects,
            "attributes": attributes,
            "victim_motion": victim_motion,
        }
    return out


def run_capture(out_dir, port, agent=None, binary=None):
    candidate = binary is not None
    if out_dir.exists():
        shutil.rmtree(out_dir)
    out_dir.mkdir(parents=True)
    trace_path = out_dir / "trace.log"
    names = packet_ids()
    regs = load_all_registries()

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
            bot = AbsorptionCaptureBot(port, name, names, records[name], candidate=candidate)
            if not bot.login():
                raise RuntimeError(f"{name} login failed")
            bots[name] = bot
            drain(list(bots.values()), 0.4)

        bot_list = [bots[VICTIM], bots[OBSERVER]]
        for actor, cmd in setup_commands(candidate):
            send_cmd(cmd, bots[actor], oracle, bot_list, settle=0.15)
        drain(bot_list, 0.5)

        last_tick = step_stationary(tail, bots, bot_list, ticks=4)
        drain(bot_list, 0.2)

        victim_eid = bots[VICTIM].player_eid
        observer_eid = bots[OBSERVER].player_eid
        if victim_eid < 0 or observer_eid < 0 or victim_eid == observer_eid:
            raise RuntimeError(f"Invalid player EIDs: victim={victim_eid}, observer={observer_eid}")
        if bots[VICTIM].health != 20.0:
            raise RuntimeError(f"Expected 20.0 baseline health, got {bots[VICTIM].health}")

        phases = {}

        def begin_phase():
            for rec in records.values():
                rec["sent"].clear()
                rec["received"].clear()
            t, _ = next_boundary(tail, bot_list, None)
            return bots[VICTIM].health, t

        def end_phase(name, health_before, start_tick, extra=None):
            drain(bot_list, 0.3)
            tail.poll()
            phase_data = {
                "phase": name,
                "health_before": health_before,
                "health_after": bots[VICTIM].health,
                "start_tick": start_tick,
                "end_tick": last_tick,
            }
            if extra:
                phase_data.update(extra)
            phase_data.update(summarize_phase_records(records, victim_eid, regs))
            phases[name] = phase_data
            return phase_data

        # Phase 1: grant
        hp0, t0 = begin_phase()
        send_cmd("effect give DiffBot minecraft:absorption 30 0", bots[VICTIM], oracle, bot_list, settle=0.15)
        last_tick = step_stationary(tail, bots, bot_list, ticks=SETTLE_TICKS)
        end_phase("grant", hp0, t0, {"command": "effect give DiffBot minecraft:absorption 30 0"})

        # Phase 2: hit_absorbed (5.0m drop -> 2.0 fall damage, absorbed 4.0 -> 2.0)
        hp0, t0 = begin_phase()
        send_cmd("tp DiffBot 0.5 105.0 0.5", bots[VICTIM], oracle, bot_list, settle=0.15)
        last_tick, step_count = step_fall(tail, bots, bot_list, 5.0)
        end_phase("hit_absorbed", hp0, t0, {"drop_height": 5.0, "steps": step_count})

        # Phase 3: hit_deplete (7.0m drop -> 4.0 fall damage, depletes 2.0 shield + 2.0 HP -> 18.0)
        hp0, t0 = begin_phase()
        send_cmd("tp DiffBot 0.5 107.0 0.5", bots[VICTIM], oracle, bot_list, settle=0.15)
        last_tick, step_count = step_fall(tail, bots, bot_list, 7.0)
        end_phase("hit_deplete", hp0, t0, {"drop_height": 7.0, "steps": step_count})

        # Phase 4: clear_after (absorption already removed on depletion -> 0 remove packets)
        hp0, t0 = begin_phase()
        send_cmd("effect clear DiffBot", bots[VICTIM], oracle, bot_list, settle=0.15)
        last_tick = step_stationary(tail, bots, bot_list, ticks=SETTLE_TICKS)
        end_phase("clear_after", hp0, t0, {"command": "effect clear DiffBot"})

        summary = {
            "fixture": "absorption_physical_fall",
            "implementation": "livingworld" if candidate else "official_java_26.3",
            "victim": VICTIM,
            "observer": OBSERVER,
            "victim_eid": victim_eid,
            "observer_eid": observer_eid,
            "absorption_effect_id": regs["absorption_effect_id"],
            "max_absorption_attr_id": regs["max_absorption_attr_id"],
            "phases": phases,
        }
        (out_dir / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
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
            log_file.close()


def _max_absorption_updates(role_data):
    updates = []
    for pkt in role_data.get("attributes", []):
        for attr in pkt.get("attributes", []):
            if attr.get("attribute") == MAX_ABSORPTION_ATTR_NAME:
                updates.append(attr)
    return updates


def _effect_summary(role_data):
    return [
        (e["packet"], e["effect_id"])
        for e in role_data.get("mob_effects", [])
    ]


def _damage_types(role_data):
    return [d["damage_type"] for d in role_data.get("damage_events", [])]


def validate_single(summary, label="run"):
    """Verify contract invariants for a single capture summary."""
    failures = []
    phases = summary.get("phases", {})
    absorption_id = summary.get("absorption_effect_id", 21)

    for pname in ("grant", "hit_absorbed", "hit_deplete", "clear_after"):
        if pname not in phases:
            failures.append(f"{label}: missing phase {pname}")
    if failures:
        return failures

    # 1. grant
    p = phases["grant"]
    if (p["health_before"], p["health_after"]) != (20.0, 20.0):
        failures.append(f"{label}.grant: expected HP 20.0->20.0, got {p['health_before']}->{p['health_after']}")
    if ("minecraft:update_mob_effect", absorption_id) not in _effect_summary(p["owner"]):
        failures.append(f"{label}.grant: owner missing update_mob_effect ID {absorption_id}")
    if _effect_summary(p["observer"]):
        failures.append(f"{label}.grant: observer unexpectedly received mob_effect packets: {_effect_summary(p['observer'])}")
    for role in ("owner", "observer"):
        if 4.0 not in p[role]["absorption_values"]:
            failures.append(f"{label}.grant.{role}: missing absorption metadata 4.0 (got {p[role]['absorption_values']})")
        attrs = _max_absorption_updates(p[role])
        if not attrs or not any(len(a["modifiers"]) > 0 for a in attrs):
            failures.append(f"{label}.grant.{role}: missing max_absorption attribute update with modifier")
        if _damage_types(p[role]):
            failures.append(f"{label}.grant.{role}: unexpected damage_event {_damage_types(p[role])}")

    # 2. hit_absorbed
    p = phases["hit_absorbed"]
    if (p["health_before"], p["health_after"]) != (20.0, 20.0):
        failures.append(f"{label}.hit_absorbed: expected HP 20.0->20.0, got {p['health_before']}->{p['health_after']}")
    if p["owner"]["set_health"]:
        failures.append(f"{label}.hit_absorbed: owner must NOT receive SetHealth on fully absorbed hit (got {p['owner']['set_health']})")
    if p["observer"]["set_health"]:
        failures.append(f"{label}.hit_absorbed: observer unexpectedly received SetHealth")
    for role in ("owner", "observer"):
        if "fall" not in _damage_types(p[role]):
            failures.append(f"{label}.hit_absorbed.{role}: missing fall damage_event (got {_damage_types(p[role])})")
        if 2.0 not in p[role]["absorption_values"]:
            failures.append(f"{label}.hit_absorbed.{role}: missing absorption metadata 2.0 (got {p[role]['absorption_values']})")
        if _effect_summary(p[role]):
            failures.append(f"{label}.hit_absorbed.{role}: unexpected mob_effect packets {_effect_summary(p[role])}")

    # 3. hit_deplete
    p = phases["hit_deplete"]
    if (p["health_before"], p["health_after"]) != (20.0, 18.0):
        failures.append(f"{label}.hit_deplete: expected HP 20.0->18.0, got {p['health_before']}->{p['health_after']}")
    if ("minecraft:remove_mob_effect", absorption_id) not in _effect_summary(p["owner"]):
        failures.append(f"{label}.hit_deplete: owner missing remove_mob_effect ID {absorption_id}")
    if _effect_summary(p["observer"]):
        failures.append(f"{label}.hit_deplete: observer unexpectedly received mob_effect packets: {_effect_summary(p['observer'])}")
    if not any(round(sh["health"], 4) == 18.0 for sh in p["owner"]["set_health"]):
        failures.append(f"{label}.hit_deplete: owner missing SetHealth 18.0 (got {p['owner']['set_health']})")
    for role in ("owner", "observer"):
        if "fall" not in _damage_types(p[role]):
            failures.append(f"{label}.hit_deplete.{role}: missing fall damage_event (got {_damage_types(p[role])})")
        if 0.0 not in p[role]["absorption_values"]:
            failures.append(f"{label}.hit_deplete.{role}: missing absorption metadata 0.0 (got {p[role]['absorption_values']})")
        if 18.0 not in p[role]["health_meta_values"]:
            failures.append(f"{label}.hit_deplete.{role}: missing health metadata 18.0 (got {p[role]['health_meta_values']})")
        attrs = _max_absorption_updates(p[role])
        if not attrs or not any(len(a["modifiers"]) == 0 for a in attrs):
            failures.append(f"{label}.hit_deplete.{role}: missing cleared max_absorption attribute update (0 modifiers)")

    # 4. clear_after
    p = phases["clear_after"]
    if (p["health_before"], p["health_after"]) != (18.0, 18.0):
        failures.append(f"{label}.clear_after: expected HP 18.0->18.0, got {p['health_before']}->{p['health_after']}")
    for role in ("owner", "observer"):
        if _effect_summary(p[role]):
            failures.append(f"{label}.clear_after.{role}: expected 0 effect removal packets after depletion, got {_effect_summary(p[role])}")

    return failures


def compare_runs(oracle_dir, candidate_dir):
    oracle = json.loads((Path(oracle_dir) / "summary.json").read_text(encoding="utf-8"))
    candidate = json.loads((Path(candidate_dir) / "summary.json").read_text(encoding="utf-8"))

    failures = []
    failures.extend(validate_single(oracle, "oracle"))
    failures.extend(validate_single(candidate, "candidate"))

    for pname in ("grant", "hit_absorbed", "hit_deplete", "clear_after"):
        op = oracle["phases"].get(pname)
        cp = candidate["phases"].get(pname)
        if not op or not cp:
            continue
        if (op["health_before"], op["health_after"]) != (cp["health_before"], cp["health_after"]):
            failures.append(
                f"parity.{pname}.health: oracle={op['health_before']}->{op['health_after']} "
                f"candidate={cp['health_before']}->{cp['health_after']}"
            )
        for role in ("owner", "observer"):
            if op[role]["absorption_values"] != cp[role]["absorption_values"]:
                failures.append(
                    f"parity.{pname}.{role}.absorption: oracle={op[role]['absorption_values']} "
                    f"candidate={cp[role]['absorption_values']}"
                )
            if op[role]["health_meta_values"] != cp[role]["health_meta_values"]:
                failures.append(
                    f"parity.{pname}.{role}.health_meta: oracle={op[role]['health_meta_values']} "
                    f"candidate={cp[role]['health_meta_values']}"
                )
            if _effect_summary(op[role]) != _effect_summary(cp[role]):
                failures.append(
                    f"parity.{pname}.{role}.mob_effects: oracle={_effect_summary(op[role])} "
                    f"candidate={_effect_summary(cp[role])}"
                )
            if _damage_types(op[role]) != _damage_types(cp[role]):
                failures.append(
                    f"parity.{pname}.{role}.damage_events: oracle={_damage_types(op[role])} "
                    f"candidate={_damage_types(cp[role])}"
                )
            o_sh = [round(x["health"], 4) for x in op[role]["set_health"]]
            c_sh = [round(x["health"], 4) for x in cp[role]["set_health"]]
            if o_sh != c_sh:
                failures.append(
                    f"parity.{pname}.{role}.set_health: oracle={o_sh} candidate={c_sh}"
                )
            o_attr_mods = [len(a["modifiers"]) for a in _max_absorption_updates(op[role])]
            c_attr_mods = [len(a["modifiers"]) for a in _max_absorption_updates(cp[role])]
            if o_attr_mods != c_attr_mods:
                failures.append(
                    f"parity.{pname}.{role}.max_absorption_modifiers: oracle={o_attr_mods} candidate={c_attr_mods}"
                )

    return failures


def print_summary(summary):
    print(f"Implementation: {summary['implementation']} (victim_eid={summary['victim_eid']}, observer_eid={summary['observer_eid']})")
    for pname in ("grant", "hit_absorbed", "hit_deplete", "clear_after"):
        p = summary["phases"][pname]
        print(
            f"  {pname}: hp={p['health_before']}->{p['health_after']} "
            f"owner_abs={p['owner']['absorption_values']} obs_abs={p['observer']['absorption_values']} "
            f"owner_hp_meta={p['owner']['health_meta_values']} "
            f"owner_set_health={[x['health'] for x in p['owner']['set_health']]} "
            f"owner_fx={_effect_summary(p['owner'])} "
            f"owner_dmg={_damage_types(p['owner'])} obs_dmg={_damage_types(p['observer'])} "
            f"owner_max_abs_mods={[len(a['modifiers']) for a in _max_absorption_updates(p['owner'])]} "
            f"obs_max_abs_mods={[len(a['modifiers']) for a in _max_absorption_updates(p['observer'])]}"
        )


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--agent", help="Path to tick-agent.jar for official Java 26.3 oracle")
    ap.add_argument("--binary", help="Path to livingworld.exe candidate")
    ap.add_argument("--port", type=int, default=39970)
    ap.add_argument("--out-dir", help="Output directory for captured trace and summary.json")
    ap.add_argument(
        "--compare",
        nargs=2,
        metavar=("ORACLE_DIR", "CANDIDATE_DIR"),
        help="Compare oracle and candidate capture directories",
    )
    args = ap.parse_args()

    if args.compare:
        failures = compare_runs(args.compare[0], args.compare[1])
        if failures:
            print("COMPARISON FAILED:")
            for f in failures:
                print(f"  - {f}")
            sys.exit(1)
        print("COMPARISON PASSED: oracle and candidate match across all 4 phases.")
        return

    if bool(args.agent) == bool(args.binary):
        raise SystemExit("Specify exactly one of --agent or --binary (or use --compare)")
    if not args.out_dir:
        raise SystemExit("--out-dir is required when capturing")

    summary = run_capture(Path(args.out_dir), args.port, agent=args.agent, binary=args.binary)
    print_summary(summary)
    failures = validate_single(summary, summary["implementation"])
    if failures:
        print("VALIDATION WARNINGS/FAILURES:")
        for f in failures:
            print(f"  - {f}")
        sys.exit(1)
    print("VALIDATION PASSED: all 4 phases match expected physical absorption contract.")


if __name__ == "__main__":
    main()
