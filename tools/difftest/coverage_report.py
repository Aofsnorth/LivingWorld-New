#!/usr/bin/env python3
"""
LivingWorld-New Registry & Protocol Coverage Report Generator (Java 26.3 / Protocol 777).

Parses official Minecraft 26.3 generated reports:
  - .cache/mc-26.3/generated/reports/registries.json (blocks, items, entity_types, mob_effects, potions)
  - .cache/mc-26.3/generated/reports/blocks.json (block state counts)
  - .cache/mc-26.3/generated/reports/packets.json (all phases & directions)
  - .cache/mc-26.3/generated/reports/commands.json (top-level commands)
  - .cache/mc-26.3/generated/data/minecraft/enchantment/*.json (data-driven enchantments)
  - .cache/mc-26.3/generated/data/minecraft/worldgen/biome/*.json (data-driven biomes)

Scans:
  - tools/difftest/scenarios/*.json
  - tests/test_*.goose

Produces machine-readable JSON and/or Markdown coverage reports mapping every
block, item, entity_type, enchantment, mob_effect, potion, biome, packet, and
command to its covering scenario/test and flagging uncovered entries.

Usage:
  python tools/difftest/coverage_report.py --summary
  python tools/difftest/coverage_report.py --markdown docs/COVERAGE_REPORT.md
  python tools/difftest/coverage_report.py --json coverage_report.json --markdown docs/COVERAGE_REPORT.md
"""
from __future__ import annotations

import argparse
import glob
import hashlib
import json
import os
import re
import sys
from collections import defaultdict
from typing import Any


DEFAULT_REPORTS_DIR = os.path.join(".cache", "mc-26.3", "generated", "reports")
DEFAULT_DATA_DIR = os.path.join(".cache", "mc-26.3", "generated", "data", "minecraft")
DEFAULT_SCENARIOS_DIR = os.path.join("tools", "difftest", "scenarios")
DEFAULT_TESTS_DIR = "tests"
DEFAULT_MARKDOWN_OUT = os.path.join("docs", "COVERAGE_REPORT.md")


# Packets directly exercised by Java263Bot in tools/difftest/difftest.py
SCENARIO_LOGIN_PACKETS = [
    "handshake/serverbound/minecraft:intention",
    "login/serverbound/minecraft:hello",
    "login/clientbound/minecraft:login_compression",
    "login/clientbound/minecraft:login_finished",
    "login/serverbound/minecraft:login_acknowledged",
    "configuration/serverbound/minecraft:client_information",
    "configuration/clientbound/minecraft:keep_alive",
    "configuration/serverbound/minecraft:keep_alive",
    "configuration/clientbound/minecraft:ping",
    "configuration/serverbound/minecraft:pong",
    "configuration/clientbound/minecraft:select_known_packs",
    "configuration/serverbound/minecraft:select_known_packs",
    "configuration/clientbound/minecraft:finish_configuration",
    "configuration/serverbound/minecraft:finish_configuration",
    "play/clientbound/minecraft:login",
    "play/clientbound/minecraft:player_position",
    "play/serverbound/minecraft:accept_teleportation",
    "play/clientbound/minecraft:level_chunk_with_light",
    "play/clientbound/minecraft:keep_alive",
    "play/serverbound/minecraft:keep_alive",
]

SCENARIO_ACTION_PACKETS: dict[str, list[str]] = {
    "move": ["play/serverbound/minecraft:move_player_pos"],
    "slot": ["play/serverbound/minecraft:set_carried_item"],
    "dig": [
        "play/serverbound/minecraft:player_action",
        "play/clientbound/minecraft:block_update",
    ],
    "interact": [
        "play/serverbound/minecraft:use_item_on",
        "play/clientbound/minecraft:open_screen",
        "play/clientbound/minecraft:container_set_content",
    ],
    "place": [
        "play/serverbound/minecraft:use_item_on",
        "play/clientbound/minecraft:block_update",
    ],
    "attack": [
        "play/serverbound/minecraft:attack",
        "play/clientbound/minecraft:add_entity",
    ],
    "container_click": [
        "play/serverbound/minecraft:container_click",
        "play/clientbound/minecraft:container_set_content",
    ],
    "command": ["play/serverbound/minecraft:chat_command"],
}

# Mapping from java_packets:: constant short names to canonical packet keys
JAVA_PACKET_CONST_MAP: dict[str, str] = {
    "SB_HS_INTENTION": "handshake/serverbound/minecraft:intention",
    "CB_STATUS_RESPONSE": "status/clientbound/minecraft:status_response",
    "CB_STATUS_PONG": "status/clientbound/minecraft:pong_response",
    "SB_STATUS_REQUEST": "status/serverbound/minecraft:status_request",
    "SB_STATUS_PING": "status/serverbound/minecraft:ping_request",
    "CB_LOGIN_DISCONNECT": "login/clientbound/minecraft:login_disconnect",
    "CB_LOGIN_FINISHED": "login/clientbound/minecraft:login_finished",
    "CB_LOGIN_COMPRESSION": "login/clientbound/minecraft:login_compression",
    "SB_LOGIN_ACK": "login/serverbound/minecraft:login_acknowledged",
    "CB_CFG_FINISH": "configuration/clientbound/minecraft:finish_configuration",
    "CB_CFG_KEEP_ALIVE": "configuration/clientbound/minecraft:keep_alive",
    "CB_CFG_PING": "configuration/clientbound/minecraft:ping",
    "CB_CFG_REGISTRY_DATA": "configuration/clientbound/minecraft:registry_data",
    "CB_CFG_UPDATE_TAGS": "configuration/clientbound/minecraft:update_tags",
    "CB_CFG_KNOWN_PACKS": "configuration/clientbound/minecraft:select_known_packs",
    "CB_CFG_DISCONNECT": "configuration/clientbound/minecraft:disconnect",
    "CB_CFG_CUSTOM_PAYLOAD": "configuration/clientbound/minecraft:custom_payload",
    "SB_CFG_CLIENT_INFO": "configuration/serverbound/minecraft:client_information",
    "SB_CFG_FINISH": "configuration/serverbound/minecraft:finish_configuration",
    "SB_CFG_KEEP_ALIVE": "configuration/serverbound/minecraft:keep_alive",
    "SB_CFG_PONG": "configuration/serverbound/minecraft:pong",
    "SB_CFG_KNOWN_PACKS": "configuration/serverbound/minecraft:select_known_packs",
    "CB_PLAY_EXPLODE": "play/clientbound/minecraft:explode",
    "CB_PLAY_KEEP_ALIVE": "play/clientbound/minecraft:keep_alive",
    "CB_PLAY_CHUNK_DATA": "play/clientbound/minecraft:level_chunk_with_light",
    "CB_PLAY_CHUNK_BATCH_FIN": "play/clientbound/minecraft:chunk_batch_finished",
    "CB_PLAY_FORGET_CHUNK": "play/clientbound/minecraft:forget_level_chunk",
    "CB_PLAY_LOGIN": "play/clientbound/minecraft:login",
    "CB_PLAY_BLOCK_UPDATE": "play/clientbound/minecraft:block_update",
    "CB_PLAY_ADD_ENTITY": "play/clientbound/minecraft:add_entity",
    "CB_PLAY_SPAWN_ENTITY": "play/clientbound/minecraft:add_entity",
    "CB_PLAY_ENTITY_META": "play/clientbound/minecraft:set_entity_data",
    "CB_PLAY_HURT_ANIM": "play/clientbound/minecraft:hurt_animation",
    "CB_PLAY_OPEN_SCREEN": "play/clientbound/minecraft:open_screen",
    "CB_PLAY_CONTAINER_SET_CONTENT": "play/clientbound/minecraft:container_set_content",
    "CB_PLAY_SET_CONTENT": "play/clientbound/minecraft:container_set_content",
    "CB_PLAY_SET_DATA": "play/clientbound/minecraft:container_set_data",
    "CB_PLAY_CONTAINER_SET_SLOT": "play/clientbound/minecraft:container_set_slot",
    "CB_PLAY_SET_SLOT": "play/clientbound/minecraft:container_set_slot",
    "CB_PLAY_PLAYER_INFO_ADD": "play/clientbound/minecraft:player_info_update",
    "CB_PLAY_PLAYER_INFO_REM": "play/clientbound/minecraft:player_info_remove",
    "CB_PLAY_SET_DEFAULT_SPAWN": "play/clientbound/minecraft:set_default_spawn_position",
    "CB_PLAY_SET_HEALTH": "play/clientbound/minecraft:set_health",
    "CB_PLAY_SET_EXPERIENCE": "play/clientbound/minecraft:set_experience",
    "CB_PLAY_PLAYER_POSITION": "play/clientbound/minecraft:player_position",
    "CB_PLAY_SYNC_POS": "play/clientbound/minecraft:player_position",
    "CB_PLAY_SYSTEM_CHAT": "play/clientbound/minecraft:system_chat",
    "CB_PLAY_SOUND": "play/clientbound/minecraft:sound",
    "CB_PLAY_LEVEL_PARTICLES": "play/clientbound/minecraft:level_particles",
    "CB_PLAY_BOSS_EVENT": "play/clientbound/minecraft:boss_event",
    "CB_PLAY_SET_TITLES": "play/clientbound/minecraft:set_title_text",
    "CB_PLAY_SET_ACTION_BAR": "play/clientbound/minecraft:set_action_bar_text",
    "CB_PLAY_SET_OBJECTIVE": "play/clientbound/minecraft:set_objective",
    "CB_PLAY_SET_SCORE": "play/clientbound/minecraft:set_score",
    "CB_PLAY_SET_TIME": "play/clientbound/minecraft:set_time",
    "CB_PLAY_UPDATE_TIME": "play/clientbound/minecraft:set_time",
    "CB_PLAY_GAME_EVENT": "play/clientbound/minecraft:game_event",
    "SB_PLAY_KEEP_ALIVE": "play/serverbound/minecraft:keep_alive",
    "SB_PLAY_ACCEPT_TELEPORT": "play/serverbound/minecraft:accept_teleportation",
    "SB_PLAY_MOVE_POS": "play/serverbound/minecraft:move_player_pos",
    "SB_PLAY_CHAT_COMMAND": "play/serverbound/minecraft:chat_command",
    "SB_PLAY_CHAT_CMD": "play/serverbound/minecraft:chat_command",
    "SB_PLAY_CLIENT_CMD": "play/serverbound/minecraft:client_command",
    "SB_PLAY_PLAYER_ACTION": "play/serverbound/minecraft:player_action",
    "SB_PLAY_USE_ITEM_ON": "play/serverbound/minecraft:use_item_on",
    "SB_PLAY_CONTAINER_CLICK": "play/serverbound/minecraft:container_click",
    "SB_PLAY_SET_CARRIED_ITEM": "play/serverbound/minecraft:set_carried_item",
    "SB_PLAY_SET_HELD": "play/serverbound/minecraft:set_carried_item",
    "SB_PLAY_ATTACK": "play/serverbound/minecraft:attack",
}


def load_registries(reports_dir: str, data_dir: str) -> tuple[dict[str, list[str]], dict[str, Any]]:
    """Load canonical Minecraft 26.3 registries from generated reports & data."""
    reg_path = os.path.join(reports_dir, "registries.json")
    blocks_path = os.path.join(reports_dir, "blocks.json")
    packets_path = os.path.join(reports_dir, "packets.json")
    commands_path = os.path.join(reports_dir, "commands.json")

    with open(reg_path, "r", encoding="utf-8") as f:
        reg_json = json.load(f)
    with open(blocks_path, "r", encoding="utf-8") as f:
        blocks_json = json.load(f)
    with open(packets_path, "r", encoding="utf-8") as f:
        packets_json = json.load(f)
    with open(commands_path, "r", encoding="utf-8") as f:
        commands_json = json.load(f)

    def _reg_entries(key: str) -> list[str]:
        return sorted(reg_json.get(key, {}).get("entries", {}).keys())

    def _data_entries(subdir: str) -> list[str]:
        folder = os.path.join(data_dir, subdir)
        if not os.path.isdir(folder):
            return []
        names = []
        for path in sorted(glob.glob(os.path.join(folder, "**", "*.json"), recursive=True)):
            stem = os.path.splitext(os.path.relpath(path, folder))[0].replace(os.sep, "/")
            names.append(f"minecraft:{stem}")
        return names

    packet_entries: list[str] = []
    packet_phase_counts: dict[str, dict[str, int]] = {}
    for phase in sorted(packets_json.keys()):
        packet_phase_counts[phase] = {}
        for direction in sorted(packets_json[phase].keys()):
            pkts = sorted(packets_json[phase][direction].keys())
            packet_phase_counts[phase][direction] = len(pkts)
            for pkt_name in pkts:
                packet_entries.append(f"{phase}/{direction}/{pkt_name}")

    command_entries = sorted(commands_json.get("children", {}).keys())

    total_block_states = sum(len(v.get("states", [])) for v in blocks_json.values())

    registries = {
        "block": _reg_entries("minecraft:block"),
        "block_state": [f"{name}#{state['id']}" for name, info in sorted(blocks_json.items())
                        for state in info.get("states", [])],
        "item": _reg_entries("minecraft:item"),
        "entity_type": _reg_entries("minecraft:entity_type"),
        "enchantment": _data_entries("enchantment"),
        "mob_effect": _reg_entries("minecraft:mob_effect"),
        "potion": _reg_entries("minecraft:potion"),
        "biome": _data_entries(os.path.join("worldgen", "biome")),
        "packet": sorted(packet_entries),
        "command": command_entries,
        "damage_type": _data_entries("damage_type"),
        "recipe": _data_entries("recipe"),
        "loot_table": _data_entries("loot_table"),
        "advancement": _data_entries("advancement"),
        "structure": _data_entries(os.path.join("worldgen", "structure")),
        "particle": _reg_entries("minecraft:particle_type"),
        "sound": _reg_entries("minecraft:sound_event"),
    }
    metadata = {
        "total_block_states": total_block_states,
        "blocks_json_entries": len(blocks_json),
        "packet_phases": packet_phase_counts,
        "registries_json_count": len(reg_json),
    }
    return registries, metadata


def _normalize_id(raw: str) -> str:
    """Strip blockstate brackets / NBT and ensure minecraft: prefix."""
    clean = raw.strip().strip("\"'")
    clean = re.split(r"[\[{]", clean, maxsplit=1)[0]
    if not clean:
        return ""
    if ":" not in clean:
        return f"minecraft:{clean}"
    return clean


def scan_scenarios(
    scenarios_dir: str,
    registries: dict[str, list[str]],
) -> tuple[dict[str, dict[str, set[str]]], list[str]]:
    """Scan tools/difftest/scenarios/*.json and map covered entries to scenario names."""
    coverage: dict[str, dict[str, set[str]]] = {
        reg: defaultdict(set) for reg in registries
    }
    reg_sets = {reg: set(entries) for reg, entries in registries.items()}
    scenario_files = sorted(glob.glob(os.path.join(scenarios_dir, "*.json")))

    for path in scenario_files:
        fname = os.path.basename(path)
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict):
            data = [data]

        for sc in data:
            label = f"scenario:{fname}#{sc.get('name', 'unnamed')}"
            for reg, entries in sc.get("coverage_references", {}).items():
                if reg not in reg_sets:
                    raise ValueError(f"{label}: unknown registry {reg}")
                for entry in entries:
                    if entry not in reg_sets[reg]:
                        raise ValueError(f"{label}: unknown {reg} entry {entry}")
                    coverage[reg][entry].add(label)
            # Every scenario exercises Java login/config/play handshake packets
            for pkt in SCENARIO_LOGIN_PACKETS:
                if pkt in reg_sets["packet"]:
                    coverage["packet"][pkt].add(label)
            for pkt in sc.get("packets", []):
                if pkt in reg_sets["packet"]:
                    coverage["packet"][pkt].add(label)

            for step in sc.get("steps", []):
                act = step.get("action", "")
                for pkt in SCENARIO_ACTION_PACKETS.get(act, []):
                    if pkt in reg_sets["packet"]:
                        coverage["packet"][pkt].add(label)
                pkt_ref = step.get("packet", "")
                if pkt_ref in reg_sets["packet"]:
                    coverage["packet"][pkt_ref].add(label)

                if act == "command":
                    cmd_str = step.get("cmd", "").lstrip("/").strip()
                    if not cmd_str:
                        continue
                    tokens = cmd_str.split()
                    verb = tokens[0]
                    if verb in reg_sets["command"]:
                        coverage["command"][verb].add(label)

                    # Command-specific positional parsing
                    if verb in ("setblock", "fill") and len(tokens) >= 5:
                        blk_idx = 4 if verb == "setblock" else 7
                        if len(tokens) > blk_idx:
                            bid = _normalize_id(tokens[blk_idx])
                            if bid in reg_sets["block"]:
                                coverage["block"][bid].add(label)
                    elif verb == "give" and len(tokens) >= 3:
                        iid = _normalize_id(tokens[2])
                        if iid in reg_sets["item"]:
                            coverage["item"][iid].add(label)
                    elif verb == "summon" and len(tokens) >= 2:
                        eid = _normalize_id(tokens[1])
                        if eid in reg_sets["entity_type"]:
                            coverage["entity_type"][eid].add(label)
                    elif verb == "effect" and len(tokens) >= 4 and tokens[1] == "give":
                        mid = _normalize_id(tokens[3])
                        if mid in reg_sets["mob_effect"]:
                            coverage["mob_effect"][mid].add(label)
                    elif verb == "enchant" and len(tokens) >= 3:
                        enc = _normalize_id(tokens[2])
                        if enc in reg_sets["enchantment"]:
                            coverage["enchantment"][enc].add(label)
                    elif verb == "locate" and len(tokens) >= 3 and tokens[1] == "biome":
                        bio = _normalize_id(tokens[2])
                        if bio in reg_sets["biome"]:
                            coverage["biome"][bio].add(label)
                    elif verb == "fillbiome" and len(tokens) >= 8:
                        bio = _normalize_id(tokens[7])
                        if bio in reg_sets["biome"]:
                            coverage["biome"][bio].add(label)

                    # Also capture any explicit minecraft:<id> references anywhere in cmd
                    for m in re.finditer(r"minecraft:[a-z0-9_]+", cmd_str):
                        tok = m.group(0)
                        for reg in ("block", "item", "entity_type", "enchantment", "mob_effect", "potion", "biome"):
                            if tok in reg_sets[reg]:
                                coverage[reg][tok].add(label)

    return coverage, [os.path.basename(p) for p in scenario_files]


_GOOSE_COMMENT_OR_STRING_RE = re.compile(
    r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*[\s\S]*?\*/'
)


def _strip_goose_comments(text: str) -> str:
    """Strip // and /* ... */ comments from Goose source while preserving string literals."""
    def _repl(m: re.Match[str]) -> str:
        tok = m.group(0)
        if tok.startswith('"'):
            return tok
        return "\n" * tok.count("\n")
    return _GOOSE_COMMENT_OR_STRING_RE.sub(_repl, text)


def scan_goose_tests(
    tests_dir: str,
    registries: dict[str, list[str]],
) -> tuple[dict[str, dict[str, set[str]]], list[str], dict[str, list[str]]]:
    """Scan tests/test_*.goose for explicit registry, packet, and command coverage."""
    coverage: dict[str, dict[str, set[str]]] = {
        reg: defaultdict(set) for reg in registries
    }
    reg_sets = {reg: set(entries) for reg, entries in registries.items()}
    # Short-name lookups (strip "minecraft:")
    short_to_full: dict[str, dict[str, str]] = {}
    for reg in ("block", "item", "entity_type", "enchantment", "mob_effect", "potion", "biome"):
        short_to_full[reg] = {e.split(":", 1)[1]: e for e in registries[reg]}

    # Packet short name lookup (e.g. "explode" -> ["play/clientbound/minecraft:explode"])
    pkt_by_short: dict[str, list[str]] = defaultdict(list)
    for pkt in registries["packet"]:
        short = pkt.rsplit("minecraft:", 1)[-1]
        pkt_by_short[short].append(pkt)

    exhaustive_loops: dict[str, list[str]] = defaultdict(list)
    test_files = sorted(glob.glob(os.path.join(tests_dir, "test_*.goose")))

    for path in test_files:
        fname = os.path.basename(path)
        label = f"test:{fname}"
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            text = _strip_goose_comments(f.read())

        # Detect exhaustive registry iteration loops (recorded in metadata, not inflated into per-entry claims)
        if re.search(r"for\s+\w+\s+in\s+35723", text):
            exhaustive_loops["block_states"].append(fname)
        if re.search(r"for\s+\w+\s+in\s+1\.\.44", text) and "enchant::" in text:
            exhaustive_loops["enchantment"].append(fname)
        if re.search(r"for\s+\w+\s+in\s+67", text) and "biome" in text:
            exhaustive_loops["biome"].append(fname)
        if re.search(r"item::count\(\)\s*==\s*1658", text):
            exhaustive_loops["item_count_assert"].append(fname)

        # 1. Explicit "minecraft:<id>" string literals
        for m in re.finditer(r'"(minecraft:[a-z0-9_]+)(?:[\[{][^"]*)?"', text):
            tok = m.group(1)
            for reg in ("block", "item", "entity_type", "enchantment", "mob_effect", "potion", "biome"):
                if tok in reg_sets[reg]:
                    coverage[reg][tok].add(label)

        # 2. Module-scoped constant & id_by_name references
        # blocks::UPPER_NAME and blocks::id_by_name("name")
        for m in re.finditer(r"blocks::([A-Z][A-Z0-9_]+)\b", text):
            cand = m.group(1).lower()
            if cand in short_to_full["block"]:
                coverage["block"][short_to_full["block"][cand]].add(label)
        for m in re.finditer(r'blocks::(?:id_by_name|resolve_placement_state)\(\s*"([^"]+)"', text):
            bid = _normalize_id(m.group(1))
            if bid in reg_sets["block"]:
                coverage["block"][bid].add(label)

        # item::ITEM_UPPER_NAME and item::id_by_name("name")
        for m in re.finditer(r"item::ITEM_([A-Z][A-Z0-9_]+)\b", text):
            cand = m.group(1).lower()
            if cand in short_to_full["item"]:
                coverage["item"][short_to_full["item"][cand]].add(label)
        for m in re.finditer(r'item::id_by_name\(\s*"([^"]+)"', text):
            iid = _normalize_id(m.group(1))
            if iid in reg_sets["item"]:
                coverage["item"][iid].add(label)

        # enchant::ENCH_UPPER_NAME and enchant::id_by_name("name")
        for m in re.finditer(r"enchant::ENCH_([A-Z][A-Z0-9_]+)\b", text):
            cand = m.group(1).lower()
            if cand in short_to_full["enchantment"]:
                coverage["enchantment"][short_to_full["enchantment"][cand]].add(label)
        for m in re.finditer(r'enchant::id_by_name\(\s*"([^"]+)"', text):
            eid = _normalize_id(m.group(1))
            if eid in reg_sets["enchantment"]:
                coverage["enchantment"][eid].add(label)

        # entity_type: mob::MOB_*, mob::KIND_*, EntityType.*, type=<entity>, spawn("<entity>")
        for m in re.finditer(r"(?:mob|entity)::(?:MOB_|KIND_|TYPE_|ENTITY_)?([A-Z][A-Z0-9_]+)\b", text):
            cand = m.group(1).lower()
            if cand in short_to_full["entity_type"]:
                coverage["entity_type"][short_to_full["entity_type"][cand]].add(label)
        for m in re.finditer(r"type=([a-z0-9_]+)", text):
            cand = m.group(1).lower()
            if cand in short_to_full["entity_type"]:
                coverage["entity_type"][short_to_full["entity_type"][cand]].add(label)

        # mob_effect: effect::EFFECT_* or status::EFFECT_* or EFFECT_*
        for m in re.finditer(r"\bEFFECT_([A-Z][A-Z0-9_]+)\b", text):
            cand = m.group(1).lower()
            if cand in short_to_full["mob_effect"]:
                coverage["mob_effect"][short_to_full["mob_effect"][cand]].add(label)

        # potion: POTION_*
        for m in re.finditer(r"\bPOTION_([A-Z][A-Z0-9_]+)\b", text):
            cand = m.group(1).lower()
            if cand in short_to_full["potion"]:
                coverage["potion"][short_to_full["potion"][cand]].add(label)

        # biome: BIOME_* and biome_id_by_name("...")
        for m in re.finditer(r"\bBIOME_([A-Z][A-Z0-9_]+)\b", text):
            cand = m.group(1).lower()
            if cand in short_to_full["biome"]:
                coverage["biome"][short_to_full["biome"][cand]].add(label)
        for m in re.finditer(r'biome_id_by_name\(\s*"([^"]+)"', text):
            bio = _normalize_id(m.group(1))
            if bio in reg_sets["biome"]:
                coverage["biome"][bio].add(label)

        # packets: java_packets::CB_* / SB_*
        for m in re.finditer(r"java_packets::((?:CB|SB)_[A-Z0-9_]+)\b", text):
            const = m.group(1)
            mapped = JAVA_PACKET_CONST_MAP.get(const)
            if mapped and mapped in reg_sets["packet"]:
                coverage["packet"][mapped].add(label)
            else:
                # Try heuristic match: CB_PLAY_<NAME> -> play/clientbound/minecraft:<name>
                parts = const.split("_", 2)
                if len(parts) == 3:
                    dir_map = {"CB": "clientbound", "SB": "serverbound"}
                    phase_map = {"PLAY": "play", "CFG": "configuration", "LOGIN": "login", "STATUS": "status", "HS": "handshake"}
                    d = dir_map.get(parts[0])
                    p = phase_map.get(parts[1])
                    if d and p:
                        cand_pkt = f"{p}/{d}/minecraft:{parts[2].lower()}"
                        if cand_pkt in reg_sets["packet"]:
                            coverage["packet"][cand_pkt].add(label)

        # commands: slash commands in string literals like "/gamemode ..." or command::execute(..., "tp ...")
        for m in re.finditer(r'"/([a-z][a-z0-9_-]*)(?:\s|")', text):
            cmd = m.group(1)
            if cmd in reg_sets["command"]:
                coverage["command"][cmd].add(label)
        for m in re.finditer(r'command::(?:execute|dispatch|run)[^{(]*\([^)]*"/?([a-z][a-z0-9_-]*)(?:\s|")', text):
            cmd = m.group(1)
            if cmd in reg_sets["command"]:
                coverage["command"][cmd].add(label)

    return coverage, [os.path.basename(p) for p in test_files], dict(exhaustive_loops)


def build_report(
    reports_dir: str,
    data_dir: str,
    scenarios_dir: str,
    tests_dir: str,
) -> dict[str, Any]:
    registries, metadata = load_registries(reports_dir, data_dir)
    sc_cov, sc_files = scan_scenarios(scenarios_dir, registries)
    ts_cov, ts_files, exhaustive_loops = scan_goose_tests(tests_dir, registries)

    summary: dict[str, dict[str, Any]] = {}
    details: dict[str, dict[str, Any]] = {}

    for reg, entries in registries.items():
        covered_map: dict[str, list[str]] = {}
        uncovered: list[str] = []
        by_scenario = 0
        by_test = 0
        for entry in entries:
            s_hits = sorted(sc_cov[reg].get(entry, set()))
            t_hits = sorted(ts_cov[reg].get(entry, set()))
            if s_hits:
                by_scenario += 1
            if t_hits:
                by_test += 1
            combined = s_hits + t_hits
            if combined:
                covered_map[entry] = combined
            else:
                uncovered.append(entry)

        total = len(entries)
        covered = len(covered_map)
        pct = round((covered / total * 100.0), 2) if total > 0 else 0.0
        # Strict 5-tier classification (T0..T4):
        #   T0_uncovered: no static or runtime reference
        #   T1_unit_test_only: referenced in comment-stripped Goose unit tests only
        #   T2_scenario_declared: referenced in difftest scenario JSONs (prerequisite only)
        #   T3_runtime_observed: decoded & observed on both oracle and candidate (filled by runtime_coverage)
        #   T4_strict_certified: strict 0-diff parity certified (0 until certified)
        t1_only = covered - by_scenario
        summary[reg] = {
            "total": total,
            "covered": covered,
            "uncovered": len(uncovered),
            "coverage_pct": pct,
            "covered_by_scenarios": by_scenario,
            "covered_by_tests": by_test,
            "tiers": {
                "T0_uncovered": len(uncovered),
                "T1_unit_test_only": t1_only,
                "T2_scenario_declared": by_scenario,
                "T3_runtime_observed": 0,
                "T4_strict_certified": 0,
            },
        }
        details[reg] = {
            "covered": covered_map,
            "uncovered": uncovered,
        }

    overall_tiers = {
        "T0_uncovered": sum(s["tiers"]["T0_uncovered"] for s in summary.values()),
        "T1_unit_test_only": sum(s["tiers"]["T1_unit_test_only"] for s in summary.values()),
        "T2_scenario_declared": sum(s["tiers"]["T2_scenario_declared"] for s in summary.values()),
        "T3_runtime_observed": 0,
        "T4_strict_certified": 0,
    }

    return {
        "mc_version": "26.3",
        "java_protocol": 777,
        "sources": {
            "reports_dir": reports_dir,
            "data_dir": data_dir,
            "scenario_files": sc_files,
            "test_files": ts_files,
        },
        "metadata": {
            **metadata,
            "exhaustive_registry_loops": exhaustive_loops,
        },
        "tiers": overall_tiers,
        "summary": summary,
        "details": details,
    }


def apply_runtime_tiers(report: dict[str, Any], runtime: dict[str, Any]) -> None:
    """Update T0..T4 tier counts on a coverage report using paired runtime observations."""
    rt_summary = runtime.get("summary", {})
    rt_details = runtime.get("details", {})
    for reg, stats in report["summary"].items():
        rt_obs = set(rt_details.get(reg, {}).get("observed_on_both", {}).keys())
        t4 = int(rt_summary.get(reg, {}).get("strict_certified", 0))
        t3 = max(0, len(rt_obs) - t4)
        covered_map = report["details"][reg]["covered"]
        t2 = 0
        t1 = 0
        for entry, refs in covered_map.items():
            if entry in rt_obs:
                continue
            if any(r.startswith("scenario:") for r in refs):
                t2 += 1
            else:
                t1 += 1
        t0 = max(0, stats["total"] - (t1 + t2 + t3 + t4))
        stats["tiers"] = {
            "T0_uncovered": t0,
            "T1_unit_test_only": t1,
            "T2_scenario_declared": t2,
            "T3_runtime_observed": t3,
            "T4_strict_certified": t4,
        }
    report["tiers"] = {
        k: sum(s["tiers"][k] for s in report["summary"].values())
        for k in ("T0_uncovered", "T1_unit_test_only", "T2_scenario_declared", "T3_runtime_observed", "T4_strict_certified")
    }


def format_summary_text(report: dict[str, Any]) -> str:
    lines = [
        f"LivingWorld-New Registry & Protocol Coverage Summary (MC {report['mc_version']} / Protocol {report['java_protocol']})",
        "STATIC REFERENCES ONLY: not oracle-verified coverage.",
        f"Scanned {len(report['sources']['scenario_files'])} scenario files and {len(report['sources']['test_files'])} Goose test files.",
        f"Block states in blocks.json: {report['metadata']['total_block_states']} across {report['metadata']['blocks_json_entries']} blocks.",
        "",
        f"{'Registry':<14} {'Total':>6} {'Covered':>8} {'Uncovered':>10} {'Cov %':>8} {'Scenarios':>10} {'Tests':>7}",
        "-" * 69,
    ]
    tot_all = 0
    cov_all = 0
    for reg, stats in report["summary"].items():
        tot_all += stats["total"]
        cov_all += stats["covered"]
        lines.append(
            f"{reg:<14} {stats['total']:>6} {stats['covered']:>8} {stats['uncovered']:>10} "
            f"{stats['coverage_pct']:>7.2f}% {stats['covered_by_scenarios']:>10} {stats['covered_by_tests']:>7}"
        )
    lines.append("-" * 69)
    overall_pct = (cov_all / tot_all * 100.0) if tot_all else 0.0
    lines.append(f"{'TOTAL':<14} {tot_all:>6} {cov_all:>8} {tot_all - cov_all:>10} {overall_pct:>7.2f}%")

    tiers = report.get("tiers")
    if isinstance(tiers, dict):
        lines.append(
            f"5-Tier Split: T0(uncovered)={tiers.get('T0_uncovered', 0)} "
            f"T1(unit_test_only)={tiers.get('T1_unit_test_only', 0)} "
            f"T2(scenario_declared)={tiers.get('T2_scenario_declared', 0)} "
            f"T3(runtime_observed)={tiers.get('T3_runtime_observed', 0)} "
            f"T4(strict_certified)={tiers.get('T4_strict_certified', 0)}"
        )

    loops = report["metadata"].get("exhaustive_registry_loops", {})
    if loops:
        lines.append("")
        lines.append("Exhaustive registry loop checks detected in unit tests:")
        for k, files in sorted(loops.items()):
            lines.append(f"  - {k}: {', '.join(files)}")
    return "\n".join(lines)


def format_markdown(report: dict[str, Any], max_uncovered_per_registry: int = 100) -> str:
    lines = [
        f"# LivingWorld-New Registry & Protocol Coverage Report (MC {report['mc_version']} / Protocol {report['java_protocol']})",
        "",
        "> Static references only. A scenario/test reference is not evidence of oracle parity.",
        f"- **Scenario files scanned ({len(report['sources']['scenario_files'])})**: "
        + ", ".join(f"`{f}`" for f in report["sources"]["scenario_files"]),
        f"- **Goose test files scanned ({len(report['sources']['test_files'])})**: "
        + ", ".join(f"`{f}`" for f in report["sources"]["test_files"]),
        f"- **Total block states (`blocks.json`)**: {report['metadata']['total_block_states']} across {report['metadata']['blocks_json_entries']} blocks",
        "",
        "## Summary by Registry",
        "",
        "| Registry | Total | Covered | Uncovered | Coverage % | By Scenarios | By Tests |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    tot_all = 0
    cov_all = 0
    for reg, stats in report["summary"].items():
        tot_all += stats["total"]
        cov_all += stats["covered"]
        lines.append(
            f"| `{reg}` | {stats['total']} | {stats['covered']} | {stats['uncovered']} | "
            f"{stats['coverage_pct']:.2f}% | {stats['covered_by_scenarios']} | {stats['covered_by_tests']} |"
        )
    overall_pct = (cov_all / tot_all * 100.0) if tot_all else 0.0
    lines.append(
        f"| **TOTAL** | **{tot_all}** | **{cov_all}** | **{tot_all - cov_all}** | **{overall_pct:.2f}%** | - | - |"
    )

    loops = report["metadata"].get("exhaustive_registry_loops", {})
    if loops:
        lines.extend(["", "### Exhaustive Registry Loops in Unit Tests", ""])
        for k, files in sorted(loops.items()):
            lines.append(f"- `{k}`: " + ", ".join(f"`{f}`" for f in files))

    for reg, det in report["details"].items():
        stats = report["summary"][reg]
        lines.extend([
            "",
            f"## `{reg}` ({stats['covered']}/{stats['total']} covered, {stats['coverage_pct']:.2f}%)",
            "",
        ])
        if det["covered"]:
            lines.append("### Covered Entries")
            lines.append("")
            lines.append("| Entry | Covering Scenarios / Tests |")
            lines.append("| --- | --- |")
            for entry, refs in sorted(det["covered"].items()):
                ref_str = ", ".join(f"`{r}`" for r in refs)
                lines.append(f"| `{entry}` | {ref_str} |")
            lines.append("")

        unc = det["uncovered"]
        lines.append(f"### Uncovered Entries ({len(unc)})")
        lines.append("")
        if not unc:
            lines.append("All entries covered.")
        else:
            shown = unc[:max_uncovered_per_registry] if max_uncovered_per_registry > 0 else unc
            lines.append(", ".join(f"`{e}`" for e in shown))
            if len(unc) > len(shown):
                lines.append(f"\n*... and {len(unc) - len(shown)} more uncovered `{reg}` entries (see JSON output for complete list).*")

    lines.append("")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(
        description="Generate LivingWorld-New MC 26.3 registry & protocol coverage report."
    )
    ap.add_argument("--reports-dir", default=DEFAULT_REPORTS_DIR, help="Path to MC 26.3 generated/reports directory")
    ap.add_argument("--data-dir", default=DEFAULT_DATA_DIR, help="Path to MC 26.3 generated/data/minecraft directory")
    ap.add_argument("--scenarios-dir", default=DEFAULT_SCENARIOS_DIR, help="Path to difftest scenarios directory")
    ap.add_argument("--tests-dir", default=DEFAULT_TESTS_DIR, help="Path to Goose tests directory")
    ap.add_argument("--summary", action="store_true", help="Print concise per-registry coverage summary to stdout")
    ap.add_argument("--json", dest="json_out", default="", help="Write full machine-readable JSON report to file (or '-' for stdout)")
    ap.add_argument("--markdown", dest="md_out", default="", help="Write Markdown coverage report to file (or '-' for stdout)")
    ap.add_argument("--max-uncovered", type=int, default=100, help="Max uncovered entries listed per registry in Markdown (0 = unlimited)")
    ap.add_argument("--require-scenarios", action="store_true", help="Fail if any registry entry lacks a scenario reference; this is a prerequisite, not oracle verification")
    ap.add_argument("--runtime-report", action="append", default=[], help="Paired raw difftest report with target-build provenance; repeatable")
    ap.add_argument("--runtime-binary", default="", help="Restrict observations to the SHA256 of this actual candidate executable")
    ap.add_argument("--require-runtime", action="store_true", help="Fail if any entry lacks paired runtime observation; not a strict parity certificate")
    args = ap.parse_args(argv)
    if args.runtime_binary and not (args.runtime_report or args.require_runtime):
        ap.error("--runtime-binary requires runtime evidence")

    report = build_report(
        reports_dir=args.reports_dir,
        data_dir=args.data_dir,
        scenarios_dir=args.scenarios_dir,
        tests_dir=args.tests_dir,
    )
    if args.runtime_report or args.require_runtime:
        from runtime_coverage import runtime_report
        candidate_sha256 = None
        if args.runtime_binary:
            with open(args.runtime_binary, 'rb') as binary:
                candidate_sha256 = hashlib.file_digest(binary, 'sha256').hexdigest()
        report['runtime'] = runtime_report(args.runtime_report, report, args.reports_dir, args.data_dir,
                                           candidate_sha256=candidate_sha256)
        apply_runtime_tiers(report, report['runtime'])

    if args.json_out:
        if args.json_out == "-":
            print(json.dumps(report, indent=2))
        else:
            os.makedirs(os.path.dirname(os.path.abspath(args.json_out)), exist_ok=True)
            with open(args.json_out, "w", encoding="utf-8", newline="\n") as f:
                json.dump(report, f, indent=2)

    if args.md_out:
        md = format_markdown(report, max_uncovered_per_registry=args.max_uncovered)
        if args.md_out == "-":
            print(md)
        else:
            os.makedirs(os.path.dirname(os.path.abspath(args.md_out)), exist_ok=True)
            with open(args.md_out, "w", encoding="utf-8", newline="\n") as f:
                f.write(md)

    if args.summary or (not args.json_out and not args.md_out):
        print(format_summary_text(report))

    if 'runtime' in report:
        runtime = report['runtime']
        print('Paired runtime observations (not parity):',
              sum(x['observed_on_both'] for x in runtime['summary'].values()),
              '/', sum(x['total'] for x in runtime['summary'].values()), file=sys.stderr)
        if args.require_runtime and (runtime['rejected'] or not runtime['executions'] or any(
                x['unobserved'] or not x['total'] for x in runtime['summary'].values())):
            print('Runtime observation gate FAIL: missing paired observations or invalid evidence', file=sys.stderr)
            return 1

    if args.require_scenarios:
        missing = {reg: stats["total"] - stats["covered_by_scenarios"]
                   for reg, stats in report["summary"].items()
                   if stats["total"] != stats["covered_by_scenarios"]}
        empty = [reg for reg, stats in report["summary"].items() if not stats["total"]]
        if missing or empty:
            print(f"Scenario reference gate FAIL: missing={missing}, empty_registries={empty}", file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
