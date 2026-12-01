#!/usr/bin/env python3
"""
Re-runnable official registry & state-table generator for LivingWorld-New.
Targets:
  - Java Edition 26.3 (Protocol 777, Data Version 5023) via Mojang server.jar --reports
  - Bedrock Edition 26.66 / 1.26.66 (Protocol 2225) via Bedrock 2225 NBT data & Mojang schemas

Usage:
  python tools/codegen/gen_registries.py [--java-reports .cache/mc-26.3/generated/reports]
                                 [--bedrock-data .cache/bedrock-2225-data]
"""
import argparse
import json
import os
import re
import struct
import sys
from collections import defaultdict


# ---------------------------------------------------------------------------
# Minimal NBT reader/writer supporting both Little-Endian and Network-LE
# ---------------------------------------------------------------------------
class NBTVal:
    __slots__ = ("tag", "val")
    def __init__(self, tag, val):
        self.tag = tag
        self.val = val


class NBTReader:
    def __init__(self, data: bytes, network: bool = True):
        self.d = data
        self.p = 0
        self.net = network

    def u8(self) -> int:
        v = self.d[self.p]; self.p += 1; return v

    def i8(self) -> int:
        v = struct.unpack_from("<b", self.d, self.p)[0]; self.p += 1; return v

    def i16(self) -> int:
        v = struct.unpack_from("<h", self.d, self.p)[0]; self.p += 2; return v

    def u16(self) -> int:
        v = struct.unpack_from("<H", self.d, self.p)[0]; self.p += 2; return v

    def uvarint(self) -> int:
        v = 0; s = 0
        while True:
            b = self.u8()
            v |= (b & 0x7F) << s
            if not (b & 0x80):
                return v
            s += 7

    def svarint(self) -> int:
        u = self.uvarint()
        return (u >> 1) ^ -(u & 1)

    def i32(self) -> int:
        if self.net:
            return self.svarint()
        v = struct.unpack_from("<i", self.d, self.p)[0]; self.p += 4; return v

    def i64(self) -> int:
        if self.net:
            return self.svarint()
        v = struct.unpack_from("<q", self.d, self.p)[0]; self.p += 8; return v

    def f32(self) -> float:
        v = struct.unpack_from("<f", self.d, self.p)[0]; self.p += 4; return v

    def f64(self) -> float:
        v = struct.unpack_from("<d", self.d, self.p)[0]; self.p += 8; return v

    def string(self) -> str:
        n = self.uvarint() if self.net else self.u16()
        s = self.d[self.p:self.p + n].decode("utf-8", "replace")
        self.p += n
        return s

    def read_typed(self, tid: int) -> NBTVal:
        if tid == 1: return NBTVal(1, self.i8())
        if tid == 2: return NBTVal(2, self.i16())
        if tid == 3: return NBTVal(3, self.i32())
        if tid == 4: return NBTVal(4, self.i64())
        if tid == 5: return NBTVal(5, self.f32())
        if tid == 6: return NBTVal(6, self.f64())
        if tid == 7:
            n = self.i32(); b = self.d[self.p:self.p + n]; self.p += n
            return NBTVal(7, b)
        if tid == 8: return NBTVal(8, self.string())
        if tid == 9:
            et = self.u8(); n = self.i32()
            return NBTVal(9, (et, [self.read_typed(et) for _ in range(n)]))
        if tid == 10:
            items = []
            while True:
                t = self.u8()
                if t == 0:
                    break
                k = self.string()
                items.append((k, self.read_typed(t)))
            return NBTVal(10, items)
        if tid == 11:
            n = self.i32(); return NBTVal(11, [self.i32() for _ in range(n)])
        if tid == 12:
            n = self.i32(); return NBTVal(12, [self.i64() for _ in range(n)])
        raise ValueError(f"Unknown NBT tag {tid} at {self.p}")

    def read_root_typed(self) -> tuple[str, NBTVal]:
        t = self.u8()
        if t != 10:
            raise ValueError(f"Expected root compound (10), got {t}")
        name = self.string()
        return name, self.read_typed(10)


def unwrap_nbt(nv: NBTVal):
    t = nv.tag
    if t == 9:
        return [unwrap_nbt(x) for x in nv.val[1]]
    if t == 10:
        return {k: unwrap_nbt(v) for k, v in nv.val}
    return nv.val


class NetNBTWriter:
    def __init__(self):
        self.buf = bytearray()

    def u8(self, v: int): self.buf.append(v & 0xFF)
    def i8(self, v: int): self.buf.extend(struct.pack("<b", v))
    def i16(self, v: int): self.buf.extend(struct.pack("<h", v))
    def f32(self, v: float): self.buf.extend(struct.pack("<f", v))
    def f64(self, v: float): self.buf.extend(struct.pack("<d", v))

    def uvarint(self, v: int):
        while True:
            b = v & 0x7F
            v >>= 7
            if v:
                self.buf.append(b | 0x80)
            else:
                self.buf.append(b)
                break

    def svarint(self, v: int):
        u = (v << 1) ^ (v >> 63) if v < 0 else (v << 1)
        if v < 0:
            # 64-bit zigzag
            u = ((v << 1) ^ -1) & 0xFFFFFFFFFFFFFFFF
        self.uvarint(u)

    def string(self, s: str):
        b = s.encode("utf-8")
        self.uvarint(len(b))
        self.buf.extend(b)

    def write_typed(self, nv: NBTVal):
        t = nv.tag
        if t == 1: self.i8(nv.val)
        elif t == 2: self.i16(nv.val)
        elif t == 3: self.svarint(nv.val)
        elif t == 4: self.svarint(nv.val)
        elif t == 5: self.f32(nv.val)
        elif t == 6: self.f64(nv.val)
        elif t == 7:
            self.svarint(len(nv.val)); self.buf.extend(nv.val)
        elif t == 8: self.string(nv.val)
        elif t == 9:
            et, items = nv.val
            self.u8(et)
            self.svarint(len(items))
            for it in items:
                self.write_typed(it)
        elif t == 10:
            for k, v in nv.val:
                self.u8(v.tag)
                self.string(k)
                self.write_typed(v)
            self.u8(0)
        elif t == 11:
            self.svarint(len(nv.val))
            for x in nv.val: self.svarint(x)
        elif t == 12:
            self.svarint(len(nv.val))
            for x in nv.val: self.svarint(x)
        else:
            raise ValueError(f"Unsupported NBT tag {t}")

    def write_root(self, name: str, nv: NBTVal):
        self.u8(10)
        self.string(name)
        self.write_typed(nv)


# ---------------------------------------------------------------------------
# Helpers for formatting C arrays
# ---------------------------------------------------------------------------
def fmt_c_array(values, per_line=16):
    lines = []
    for i in range(0, len(values), per_line):
        chunk = values[i:i + per_line]
        lines.append("    " + ",".join(str(x) for x in chunk) + ",")
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Step 1: Verify & patch Java 26.3 tables in lw_block_table_26_3.c
# ---------------------------------------------------------------------------
def _extract_c_ints(src: str, array_name: str) -> list[int]:
    m = re.search(rf"static const \w+ {re.escape(array_name)}\[[^\]]*\] = \{{\n(.*?)\n\}};", src, re.S)
    assert m, f"Could not locate {array_name} in C source"
    return [int(x) for x in re.findall(r"-?\d+", m.group(1))]


def _extract_c_pool(src: str, pool_name: str, off_name: str) -> list[str]:
    pbytes = bytes(_extract_c_ints(src, pool_name))
    offs = _extract_c_ints(src, off_name)
    return [pbytes[offs[i]:offs[i + 1]].decode("utf-8") for i in range(len(offs) - 1)]


def patch_java_block_table(reports_dir: str, block_table_path: str, check: bool = False):
    with open(os.path.join(reports_dir, "blocks.json"), "r", encoding="utf-8") as f:
        blocks_json = json.load(f)
    with open(os.path.join(reports_dir, "registries.json"), "r", encoding="utf-8") as f:
        regs_json = json.load(f)

    sorted_names = sorted(blocks_json.keys())
    assert len(sorted_names) == 1286, f"Expected 1286 blocks, got {len(sorted_names)}"

    # Build exact state table & default state per sorted block name
    total_states = 0
    default_states = []
    java_states = {}  # sid -> (block_name, props_dict)
    expected_sname_idx = {}
    expected_props_str = {}
    for bidx, bname in enumerate(sorted_names):
        entry = blocks_json[bname]
        def_id = None
        for st in entry["states"]:
            sid = st["id"]
            props = st.get("properties", {})
            java_states[sid] = (bname, props)
            expected_sname_idx[sid] = bidx
            expected_props_str[sid] = ",".join(f"{k}={props[k]}" for k in sorted(props.keys())) if props else ""
            total_states = max(total_states, sid + 1)
            if st.get("default"):
                def_id = sid
        assert def_id is not None, f"No default state for {bname}"
        default_states.append(def_id)

    assert total_states == 35723, f"Expected 35723 states, got {total_states}"
    items_reg = regs_json["minecraft:item"]["entries"]
    assert len(items_reg) == 1658, f"Expected 1658 items, got {len(items_reg)}"

    with open(block_table_path, "r", encoding="utf-8") as f:
        src = f.read()

    # Verify block name pool
    c_bnames = _extract_c_pool(src, "k_bname_pool", "k_bname_off")
    if c_bnames != sorted_names:
        raise ValueError(f"k_bname_pool mismatch in {block_table_path}")

    # Verify state -> block name index & state -> properties
    c_sname_idx = _extract_c_ints(src, "k_bstate_name_idx")
    if len(c_sname_idx) != total_states or any(c_sname_idx[s] != expected_sname_idx[s] for s in range(total_states)):
        raise ValueError(f"k_bstate_name_idx mismatch in {block_table_path}")

    c_props_pool = _extract_c_pool(src, "k_bprops_pool", "k_bprops_off")
    c_sprops_idx = _extract_c_ints(src, "k_bstate_props_idx")
    if len(c_sprops_idx) != total_states or any(
        c_props_pool[c_sprops_idx[s]] != expected_props_str[s] for s in range(total_states)
    ):
        raise ValueError(f"k_bstate_props_idx mismatch in {block_table_path}")

    # Verify core #define default state IDs
    for bname, macro in (
        ("minecraft:cave_air", "LW_CAVE_AIR_ID"),
        ("minecraft:void_air", "LW_VOID_AIR_ID"),
        ("minecraft:water", "LW_WATER_ID"),
        ("minecraft:stone", "LW_STONE_ID"),
    ):
        mm = re.search(rf"#define {macro} (\d+)", src)
        assert mm, f"Missing #define {macro} in {block_table_path}"
        exp_id = default_states[sorted_names.index(bname)]
        if int(mm.group(1)) != exp_id:
            raise ValueError(f"{macro} mismatch: got {mm.group(1)}, expected {exp_id}")

    # Verify item pool and sorted index
    official_items = [None] * len(items_reg)
    for iname, info in items_reg.items():
        official_items[int(info["protocol_id"])] = iname
    c_inames = _extract_c_pool(src, "k_iname_pool", "k_iname_off")
    if c_inames != official_items:
        raise ValueError(f"k_iname_pool mismatch in {block_table_path}")
    exp_isorted = sorted(range(len(official_items)), key=lambda i: official_items[i])
    c_isorted = _extract_c_ints(src, "k_iname_sorted")
    if c_isorted != exp_isorted:
        raise ValueError(f"k_iname_sorted mismatch in {block_table_path}")

    # Verify biome table against generated/data/minecraft/worldgen/biome
    biome_dir = os.path.join(os.path.dirname(reports_dir), "data", "minecraft", "worldgen", "biome")
    if os.path.isdir(biome_dir):
        official_biomes = [
            "minecraft:" + os.path.splitext(fn)[0]
            for fn in sorted(os.listdir(biome_dir))
            if fn.endswith(".json")
        ]
        m_biomes = re.search(
            r"static const char \*const k_biome_names\[LW_BIOME_COUNT\] = \{\n(.*?)\n\};", src, re.S
        )
        assert m_biomes, f"Missing k_biome_names in {block_table_path}"
        c_biomes = re.findall(r'"([^"]+)"', m_biomes.group(1))
        if c_biomes != official_biomes:
            raise ValueError(f"k_biome_names mismatch in {block_table_path}")

    m = re.search(r"(static const uint16_t k_bname_default_state\[1286\] = \{\n)(.*?)(\n\};)", src, re.S)
    assert m, "Could not locate k_bname_default_state[1286] in lw_block_table_26_3.c"

    old_vals = [int(x) for x in re.findall(r"\d+", m.group(2))]
    assert len(old_vals) == 1286
    mismatches = sum(1 for a, b in zip(old_vals, default_states) if a != b)
    if mismatches > 0:
        if check:
            raise ValueError(f"k_bname_default_state has {mismatches} mismatches in {block_table_path}")
        new_body = fmt_c_array(default_states, per_line=16)
        src = src[:m.start(2)] + new_body + src[m.end(2):]
        with open(block_table_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(src)
        print(f"[Java 26.3] Patched {mismatches} k_bname_default_state mismatches in {block_table_path}")
    else:
        print(f"[Java 26.3] lw_block_table_26_3.c verified (1,286 blocks, 35,723 states, 0 default-state mismatches)")

    return java_states, default_states, regs_json


# ---------------------------------------------------------------------------
# Step 1b: Generate & verify Java 26.3 Configuration Registry & Tag Wire Blobs
# ---------------------------------------------------------------------------
JAVA_26_3_SYNCED_REGISTRIES = [
    "minecraft:worldgen/biome",
    "minecraft:chat_type",
    "minecraft:trim_pattern",
    "minecraft:trim_material",
    "minecraft:wolf_variant",
    "minecraft:wolf_sound_variant",
    "minecraft:pig_variant",
    "minecraft:pig_sound_variant",
    "minecraft:frog_variant",
    "minecraft:cat_variant",
    "minecraft:cat_sound_variant",
    "minecraft:cow_sound_variant",
    "minecraft:cow_variant",
    "minecraft:chicken_sound_variant",
    "minecraft:chicken_variant",
    "minecraft:zombie_nautilus_variant",
    "minecraft:painting_variant",
    "minecraft:sulfur_cube_archetype",
    "minecraft:dimension_type",
    "minecraft:damage_type",
    "minecraft:banner_pattern",
    "minecraft:enchantment",
    "minecraft:jukebox_song",
    "minecraft:instrument",
    "minecraft:test_environment",
    "minecraft:test_instance",
    "minecraft:dialog",
    "minecraft:world_clock",
    "minecraft:timeline",
    "minecraft:decorated_pot_pattern",
    "minecraft:block_transformer",
    "minecraft:worldgen/block_state_provider",
]

JAVA_26_3_TAG_REGISTRIES = [
    "minecraft:banner_pattern",
    "minecraft:block",
    "minecraft:damage_type",
    "minecraft:dialog",
    "minecraft:enchantment",
    "minecraft:entity_type",
    "minecraft:fluid",
    "minecraft:game_event",
    "minecraft:instrument",
    "minecraft:item",
    "minecraft:painting_variant",
    "minecraft:point_of_interest_type",
    "minecraft:potion",
    "minecraft:timeline",
    "minecraft:worldgen/biome",
]


def _java_varint(v: int) -> bytes:
    out = bytearray()
    v &= 0xFFFFFFFF
    while True:
        b = v & 0x7F
        v >>= 7
        if v:
            out.append(b | 0x80)
        else:
            out.append(b)
            break
    return bytes(out)


def _java_str(s: str) -> bytes:
    b = s.encode("utf-8")
    return _java_varint(len(b)) + b


def build_java_26_3_sync_c(reports_dir: str, regs_json: dict) -> tuple[str, int, int, int]:
    from pathlib import Path

    with open(os.path.join(reports_dir, "packets.json"), "r", encoding="utf-8") as f:
        packets_json = json.load(f)
    cfg_cb = packets_json["configuration"]["clientbound"]
    reg_pid = int(cfg_cb["minecraft:registry_data"]["protocol_id"])
    tag_pid = int(cfg_cb["minecraft:update_tags"]["protocol_id"])

    data_mc = Path(reports_dir).parent / "data" / "minecraft"
    reg_blob = bytearray()
    synced_id_maps: dict[str, dict[str, int]] = {}
    for rname in JAVA_26_3_SYNCED_REGISTRIES:
        rel = rname.split(":", 1)[1]
        dpath = data_mc / rel
        if not dpath.is_dir():
            raise ValueError(f"Missing official registry directory: {dpath}")
        entries = [
            "minecraft:" + p.relative_to(dpath).with_suffix("").as_posix()
            for p in sorted(dpath.rglob("*.json"))
        ]
        synced_id_maps[rname] = {e: idx for idx, e in enumerate(entries)}
        frame = bytearray()
        frame += _java_varint(reg_pid)
        frame += _java_str(rname)
        frame += _java_varint(len(entries))
        for e in entries:
            frame += _java_str(e)
            frame.append(0)
        reg_blob += _java_varint(len(frame)) + frame

    def resolve_tags(rname: str) -> dict[str, list[int]]:
        rel = rname.split(":", 1)[1]
        tdir = data_mc / "tags" / rel
        if not tdir.is_dir():
            raise ValueError(f"Missing official tag directory: {tdir}")
        raw_tags = {}
        for p in sorted(tdir.rglob("*.json")):
            tname = "minecraft:" + p.relative_to(tdir).with_suffix("").as_posix()
            raw_tags[tname] = json.loads(p.read_text(encoding="utf-8")).get("values", [])
        if rname in regs_json:
            id_map = {k: int(v["protocol_id"]) for k, v in regs_json[rname]["entries"].items()}
        else:
            id_map = synced_id_maps[rname]
        resolved: dict[str, list[int]] = {}

        def _res(tname: str, stack: set[str]) -> list[int]:
            if tname in resolved:
                return resolved[tname]
            seen = set()
            out = []
            for item in raw_tags[tname]:
                val = item["id"] if isinstance(item, dict) else item
                if val.startswith("#"):
                    sub = val[1:]
                    if sub in raw_tags and sub not in stack:
                        for x in _res(sub, stack | {tname}):
                            if x not in seen:
                                seen.add(x)
                                out.append(x)
                elif val in id_map:
                    x = id_map[val]
                    if x not in seen:
                        seen.add(x)
                        out.append(x)
            resolved[tname] = out
            return out

        for tname in sorted(raw_tags.keys()):
            _res(tname, set())
        return resolved

    tframe = bytearray()
    tframe += _java_varint(tag_pid)
    tframe += _java_varint(len(JAVA_26_3_TAG_REGISTRIES))
    total_tags = 0
    for rname in JAVA_26_3_TAG_REGISTRIES:
        tmap = resolve_tags(rname)
        total_tags += len(tmap)
        tframe += _java_str(rname)
        tframe += _java_varint(len(tmap))
        for tname in sorted(tmap.keys()):
            ids = tmap[tname]
            tframe += _java_str(tname)
            tframe += _java_varint(len(ids))
            for x in ids:
                tframe += _java_varint(x)
    tag_blob = _java_varint(len(tframe)) + tframe

    c_text = "\n".join([
        "/* Auto-generated 1:1 Minecraft 26.3 (Protocol 777) Configuration Registry & Tag Wire Blobs */",
        '#include "goose.h"',
        "#include <stdint.h>",
        "#include <stddef.h>",
        "",
        f"static const uint8_t k_lw_java26_registries_wire[{len(reg_blob)}] = {{",
        fmt_c_array(list(reg_blob), 24),
        "};",
        "",
        f"static const uint8_t k_lw_java26_tags_wire[{len(tag_blob)}] = {{",
        fmt_c_array(list(tag_blob), 24),
        "};",
        "",
        "void lw_java26_append_registries(gs_rref out) {",
        "    gs_bld_append(out, k_lw_java26_registries_wire, sizeof(k_lw_java26_registries_wire));",
        "}",
        "",
        "void lw_java26_append_tags(gs_rref out) {",
        "    gs_bld_append(out, k_lw_java26_tags_wire, sizeof(k_lw_java26_tags_wire));",
        "}",
        "",
    ])
    return c_text, len(reg_blob), len(tag_blob), total_tags


def generate_java_sync_c(reports_dir: str, regs_json: dict, sync_c_path: str, check: bool = False):
    c_text, reg_len, tag_len, total_tags = build_java_26_3_sync_c(reports_dir, regs_json)
    if check:
        with open(sync_c_path, "r", encoding="utf-8") as f:
            existing = f.read()
        if existing != c_text:
            raise ValueError(f"{sync_c_path} does not match deterministic official Java 26.3 generation")
        print(
            f"[Java 26.3] {sync_c_path} verified byte-exact "
            f"(32 registries={reg_len} B, 15 tag sets/{total_tags} tags={tag_len} B)"
        )
    else:
        with open(sync_c_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(c_text)
        print(
            f"[Java 26.3] Wrote {sync_c_path} "
            f"(32 registries={reg_len} B, 15 tag sets/{total_tags} tags={tag_len} B)"
        )


# ---------------------------------------------------------------------------
# Step 2: Generate Bedrock 26.66 (Protocol 2225) C LUTs
# ---------------------------------------------------------------------------
JAVA_TO_BEDROCK_BLOCK_ALIAS = {
    "minecraft:short_grass": "minecraft:short_grass",
    "minecraft:grass_block": "minecraft:grass_block",
    "minecraft:snow_block": "minecraft:snow",
    "minecraft:snow": "minecraft:snow_layer",
    "minecraft:terracotta": "minecraft:hardened_clay",
    "minecraft:bricks": "minecraft:brick_block",
    "minecraft:nether_bricks": "minecraft:nether_brick",
    "minecraft:red_nether_bricks": "minecraft:red_nether_brick",
    "minecraft:quartz_block": "minecraft:quartz_block",
    "minecraft:slime_block": "minecraft:slime",
    "minecraft:magma_block": "minecraft:magma",
    "minecraft:melon": "minecraft:melon_block",
    "minecraft:lily_pad": "minecraft:waterlily",
    "minecraft:cobweb": "minecraft:web",
    "minecraft:spawner": "minecraft:mob_spawner",
    "minecraft:end_stone_bricks": "minecraft:end_bricks",
    "minecraft:powered_rail": "minecraft:golden_rail",
    "minecraft:oak_trapdoor": "minecraft:trapdoor",
    "minecraft:oak_button": "minecraft:wooden_button",
    "minecraft:oak_pressure_plate": "minecraft:wooden_pressure_plate",
    "minecraft:oak_door": "minecraft:wooden_door",
    "minecraft:oak_fence_gate": "minecraft:fence_gate",
    "minecraft:oak_sign": "minecraft:standing_sign",
    "minecraft:oak_wall_sign": "minecraft:wall_sign",
    "minecraft:torch": "minecraft:torch",
    "minecraft:wall_torch": "minecraft:torch",
    "minecraft:redstone_torch": "minecraft:redstone_torch",
    "minecraft:redstone_wall_torch": "minecraft:redstone_torch",
    "minecraft:soul_torch": "minecraft:soul_torch",
    "minecraft:soul_wall_torch": "minecraft:soul_torch",
    "minecraft:note_block": "minecraft:noteblock",
    "minecraft:sugar_cane": "minecraft:reeds",
    "minecraft:dead_bush": "minecraft:deadbush",
    "minecraft:nether_portal": "minecraft:portal",
    "minecraft:cave_air": "minecraft:air",
    "minecraft:void_air": "minecraft:air",
    "minecraft:piston_head": "minecraft:piston_arm_collision",
    "minecraft:moving_piston": "minecraft:moving_block",
    "minecraft:repeater": "minecraft:unpowered_repeater",
    "minecraft:comparator": "minecraft:unpowered_comparator",
    "minecraft:redstone_lamp": "minecraft:redstone_lamp",
    "minecraft:furnace": "minecraft:furnace",
    "minecraft:blast_furnace": "minecraft:blast_furnace",
    "minecraft:smoker": "minecraft:smoker",
    "minecraft:daylight_detector": "minecraft:daylight_detector",
    "minecraft:waxed_copper_block": "minecraft:waxed_copper",
    "minecraft:copper_block": "minecraft:copper_block",
    "minecraft:light_weighted_pressure_plate": "minecraft:light_weighted_pressure_plate",
    "minecraft:heavy_weighted_pressure_plate": "minecraft:heavy_weighted_pressure_plate",
    "minecraft:tripwire": "minecraft:trip_wire",
    "minecraft:jack_o_lantern": "minecraft:lit_pumpkin",
    "minecraft:carved_pumpkin": "minecraft:carved_pumpkin",
    "minecraft:infested_stone": "minecraft:infested_stone",
    "minecraft:red_sandstone": "minecraft:red_sandstone",
    "minecraft:chiseled_quartz_block": "minecraft:chiseled_quartz_block",
    "minecraft:quartz_pillar": "minecraft:quartz_pillar",
    "minecraft:smooth_quartz": "minecraft:smooth_quartz",
    "minecraft:red_mushroom_block": "minecraft:red_mushroom_block",
    "minecraft:brown_mushroom_block": "minecraft:brown_mushroom_block",
    "minecraft:mushroom_stem": "minecraft:mushroom_stem",
    "minecraft:dirt_path": "minecraft:grass_path",
    "minecraft:nether_quartz_ore": "minecraft:quartz_ore",
    "minecraft:glazed_terracotta": "minecraft:white_glazed_terracotta",
    "minecraft:sweet_berry_bush": "minecraft:sweet_berry_bush",
    "minecraft:composter": "minecraft:composter",
    "minecraft:campfire": "minecraft:campfire",
    "minecraft:soul_campfire": "minecraft:soul_campfire",
}


def score_state_match(jprops: dict, bstates: dict) -> int:
    score = 0
    # Redstone wire exact matching (new in 1.26.60 / 2225)
    for d in ("north", "east", "south", "west"):
        if d in jprops and f"redstone_{d}" in bstates:
            if str(jprops[d]) == str(bstates[f"redstone_{d}"]):
                score += 10
    if "power" in jprops and "redstone_signal" in bstates:
        if int(jprops["power"]) == int(bstates["redstone_signal"]):
            score += 20
    # Axis
    if "axis" in jprops and "pillar_axis" in bstates:
        if jprops["axis"] == bstates["pillar_axis"]:
            score += 10
    # Facing / cardinal direction
    if "facing" in jprops:
        jf = jprops["facing"]
        if "minecraft:cardinal_direction" in bstates and bstates["minecraft:cardinal_direction"] == jf:
            score += 10
        if "minecraft:facing_direction" in bstates and bstates["minecraft:facing_direction"] == jf:
            score += 10
        if "facing_direction" in bstates:
            fmap = {"down": 0, "up": 1, "north": 2, "south": 3, "west": 4, "east": 5}
            if fmap.get(jf) == bstates["facing_direction"]:
                score += 10
        if "weirdo_direction" in bstates:
            wmap = {"east": 0, "west": 1, "south": 2, "north": 3}
            if wmap.get(jf) == bstates["weirdo_direction"]:
                score += 10
        if "direction" in bstates:
            dmap = {"south": 0, "west": 1, "north": 2, "east": 3}
            if dmap.get(jf) == bstates["direction"]:
                score += 10
    # Half / slab / stairs
    if "half" in jprops:
        jh = jprops["half"]
        if "upside_down_bit" in bstates:
            if (jh == "top") == bool(bstates["upside_down_bit"]):
                score += 10
        if "upper_block_bit" in bstates:
            if (jh == "upper") == bool(bstates["upper_block_bit"]):
                score += 10
    if "type" in jprops and "minecraft:vertical_half" in bstates:
        if jprops["type"] in ("bottom", "top") and jprops["type"] == bstates["minecraft:vertical_half"]:
            score += 10
    # Open / powered / lit / snowy / age / level
    if "open" in jprops and "open_bit" in bstates:
        if (jprops["open"] == "true") == bool(bstates["open_bit"]):
            score += 8
    if "level" in jprops and "liquid_depth" in bstates:
        if int(jprops["level"]) == int(bstates["liquid_depth"]):
            score += 15
    if "age" in jprops:
        ja = int(jprops["age"])
        for bk in ("age", "growth"):
            if bk in bstates and int(bstates[bk]) == ja:
                score += 10
    if "layers" in jprops and "height" in bstates:
        if int(jprops["layers"]) - 1 == int(bstates["height"]):
            score += 10
    if "distance" in jprops and "persistent_bit" in bstates:
        if (jprops.get("persistent") == "true") == bool(bstates["persistent_bit"]):
            score += 5
    return score


def load_assets(assets_json_path: str):
    assert os.path.exists(assets_json_path), f"Missing {assets_json_path}"
    return json.load(open(assets_json_path, "r", encoding="utf-8"))


def generate_bedrock_2225(
    java_states: dict,
    java_defaults: dict,
    regs_json: dict,
    bedrock_data_dir: str,
    assets_json_path: str,
    out_c_path: str,
):
    assets = load_assets(assets_json_path)

    # 1. Parse block_states.nbt (Network-LE sequence of compounds = exact FNV-sorted Bedrock 2225 palette)
    bs_raw = open(os.path.join(bedrock_data_dir, "block_states.nbt"), "rb").read()
    r = NBTReader(bs_raw, network=True)
    br_states = []
    by_name = defaultdict(list)
    while r.p < len(bs_raw):
        _, nv = r.read_root_typed()
        obj = unwrap_nbt(nv)
        rid = len(br_states)
        br_states.append(obj)
        by_name[obj["name"]].append((rid, obj.get("states", {})))

    rid_count = len(br_states)
    air_rid = by_name["minecraft:air"][0][0]
    stone_rid = by_name["minecraft:stone"][0][0]
    water_rid = next(rid for rid, st in by_name["minecraft:water"] if st.get("liquid_depth", 0) == 0)
    print(f"[Bedrock 2225] Parsed {rid_count} block states (air={air_rid}, stone={stone_rid}, water={water_rid})")

    # 2. Map Java 26.3 states (0..35722) -> Bedrock 2225 RID
    java_to_rid = [stone_rid] * 35723
    java_waterlogged = bytearray((35723 + 7) // 8)
    java_name_default = {}
    for sid, (jname, jprops) in java_states.items():
        if jname not in java_name_default:
            java_name_default[jname] = sid

    intrinsic_waterlogged = {
        "minecraft:seagrass",
        "minecraft:tall_seagrass",
        "minecraft:kelp",
        "minecraft:kelp_plant",
        "minecraft:bubble_column",
    }
    for sid in range(35723):
        jname, jprops = java_states[sid]
        if jprops.get("waterlogged") == "true" or jname in intrinsic_waterlogged:
            java_waterlogged[sid >> 3] |= (1 << (sid & 7))

        # Special lit variants in Bedrock
        bname = JAVA_TO_BEDROCK_BLOCK_ALIAS.get(jname, jname)
        if jname == "minecraft:furnace" and jprops.get("lit") == "true":
            bname = "minecraft:lit_furnace"
        elif jname == "minecraft:blast_furnace" and jprops.get("lit") == "true":
            bname = "minecraft:lit_blast_furnace"
        elif jname == "minecraft:smoker" and jprops.get("lit") == "true":
            bname = "minecraft:lit_smoker"
        elif jname == "minecraft:redstone_lamp" and jprops.get("lit") == "true":
            bname = "minecraft:lit_redstone_lamp"
        elif jname == "minecraft:redstone_ore" and jprops.get("lit") == "true":
            bname = "minecraft:lit_redstone_ore"
        elif jname == "minecraft:deepslate_redstone_ore" and jprops.get("lit") == "true":
            bname = "minecraft:lit_deepslate_redstone_ore"
        elif jname == "minecraft:repeater" and jprops.get("powered") == "true":
            bname = "minecraft:powered_repeater"
        elif jname == "minecraft:comparator" and jprops.get("powered") == "true":
            bname = "minecraft:powered_comparator"
        elif jname == "minecraft:daylight_detector" and jprops.get("inverted") == "true":
            bname = "minecraft:daylight_detector_inverted"
        elif jname.endswith("_slab") and jprops.get("type") == "double":
            cand = jname[:-5] + "_double_slab"
            if cand in by_name:
                bname = cand
            else:
                cand2 = "minecraft:double_" + jname[len("minecraft:"):]
                if cand2 in by_name:
                    bname = cand2

        cands = by_name.get(bname)
        if not cands:
            # Try stripping waxed_ or common fallbacks
            if jname.endswith("_wall_banner"):
                cands = by_name.get("minecraft:wall_banner")
            elif jname.endswith("_banner"):
                cands = by_name.get("minecraft:standing_banner")
            elif jname.endswith("_bed"):
                cands = by_name.get("minecraft:bed")
            elif jname.endswith("_wall_sign"):
                cands = by_name.get(jname)
            elif jname.startswith("minecraft:potted_"):
                cands = by_name.get("minecraft:flower_pot")
        if cands:
            if len(cands) == 1:
                java_to_rid[sid] = cands[0][0]
            else:
                best_rid = cands[0][0]
                best_sc = -1
                for rid, bst in cands:
                    sc = score_state_match(jprops, bst)
                    if sc > best_sc:
                        best_sc = sc
                        best_rid = rid
                java_to_rid[sid] = best_rid
        else:
            java_to_rid[sid] = stone_rid

    # 3. Reverse map Bedrock 2225 RID -> Java 26.3 state
    rid_to_java = [0] * rid_count
    # First fill from canonical Java default states so every default block round-trips cleanly
    seen_rid = [False] * rid_count
    for sid in sorted(java_defaults):
        rid = java_to_rid[sid]
        if not seen_rid[rid]:
            rid_to_java[rid] = sid
            seen_rid[rid] = True
    for sid in range(35723):
        rid = java_to_rid[sid]
        if not seen_rid[rid]:
            rid_to_java[rid] = sid
            seen_rid[rid] = True
    # Reverse alias map for any remaining Bedrock RIDs
    rev_alias = {v: k for k, v in JAVA_TO_BEDROCK_BLOCK_ALIAS.items()}
    for rid, obj in enumerate(br_states):
        if not seen_rid[rid]:
            bn = obj["name"]
            jn = rev_alias.get(bn, bn)
            if jn in java_name_default:
                rid_to_java[rid] = java_name_default[jn]
            elif bn.startswith("minecraft:lit_") and ("minecraft:" + bn[14:]) in java_name_default:
                rid_to_java[rid] = java_name_default["minecraft:" + bn[14:]]

    # 4. Light-blocking bitset for Bedrock RIDs
    non_blocking_keywords = (
        "air", "water", "lava", "glass", "torch", "flower", "grass", "fern", "sapling",
        "vine", "rail", "sign", "button", "lever", "pressure_plate", "redstone_wire",
        "repeater", "comparator", "carpet", "snow_layer", "fence", "wall", "pane", "bars",
        "door", "trapdoor", "slab", "stairs", "bed", "chest", "lantern", "chain", "candle",
        "ice", "web", "reeds", "cactus", "bush", "mushroom", "crop", "wheat",
        "carrots", "potatoes", "beetroot", "stem", "fire", "portal", "banner", "head",
        "skull", "pot", "anvil", "brewing_stand", "cauldron", "hopper", "bell", "campfire",
    )
    rid_blocks_light = bytearray((rid_count + 7) // 8)
    for rid, obj in enumerate(br_states):
        bn = obj["name"]
        if not any(kw in bn for kw in non_blocking_keywords):
            rid_blocks_light[rid >> 3] |= (1 << (rid & 7))

    # 5. Pre-encode CustomBlocks wire bytes from data_driven_blocks.nbt (or preserve existing if absent)
    dd_path = os.path.join(bedrock_data_dir, "data_driven_blocks.nbt")
    if os.path.exists(dd_path):
        dd_raw = open(dd_path, "rb").read()
        dd_r = NBTReader(dd_raw, network=False)
        _, dd_root = dd_r.read_root_typed()
        blocks_list = None
        for k, v in dd_root.val:
            if k == "blocks":
                blocks_list = v.val[1]
                break
        assert blocks_list is not None
        cb_w = NetNBTWriter()
        cb_w.uvarint(len(blocks_list))
        for blk_nv in blocks_list:
            bname = ""
            props_nv = NBTVal(10, [])
            for k, v in blk_nv.val:
                if k == "name":
                    bname = v.val
                elif k in ("properties", "components"):
                    props_nv = v
            cb_w.string(bname)
            cb_w.write_root("", props_nv)
        custom_blocks_wire = bytes(cb_w.buf)
    elif os.path.exists(out_c_path):
        import re as _re
        existing_c = open(out_c_path, "r", encoding="utf-8").read()
        m_cb = _re.search(r"k_br2225_custom_blocks_wire\[\d+\]\s*=\s*\{([^}]+)\}", existing_c)
        assert m_cb, "data_driven_blocks.nbt missing and existing k_br2225_custom_blocks_wire not found"
        custom_blocks_wire = bytes(int(x.strip()) for x in m_cb.group(1).split(",") if x.strip())
    else:
        custom_blocks_wire = b"\x00"
    print(f"[Bedrock 2225] Encoded custom blocks ({len(custom_blocks_wire)} bytes)")

    # 6. Parse vanilla_items.nbt & pre-encode ItemRegistry wire bytes + item LUTs
    vi_raw = open(os.path.join(bedrock_data_dir, "vanilla_items.nbt"), "rb").read()
    vi_r = NBTReader(vi_raw, network=True)
    _, vi_root = vi_r.read_root_typed()
    # Sort items by name for deterministic wire encoding
    vi_entries = sorted(vi_root.val, key=lambda kv: kv[0])
    ir_w = NetNBTWriter()
    ir_w.uvarint(len(vi_entries))
    br_item_by_name = {}
    for iname, inv in vi_entries:
        rid_i = 0
        comp_b = 0
        ver_i = 2
        data_nv = NBTVal(10, [])
        for k, v in inv.val:
            if k == "runtime_id": rid_i = int(v.val)
            elif k == "component_based": comp_b = int(v.val)
            elif k == "version": ver_i = int(v.val)
            elif k == "data": data_nv = v
        br_item_by_name[iname] = rid_i
        ir_w.string(iname)
        ir_w.i16(rid_i)
        ir_w.u8(1 if comp_b else 0)
        ir_w.svarint(ver_i)
        ir_w.write_root("", data_nv)
    item_registry_wire = bytes(ir_w.buf)
    print(f"[Bedrock 2225] Encoded {len(vi_entries)} items ({len(item_registry_wire)} bytes)")

    # Map Java 26.3 item IDs (0..1657) <-> Bedrock 2225 item runtime IDs
    j_items = regs_json["minecraft:item"]["entries"]
    item_java_to_rid = [0] * 1658
    rev_pairs = {}
    for iname, info in j_items.items():
        jid = int(info["protocol_id"])
        brid = br_item_by_name.get(iname)
        if brid is None:
            alias = JAVA_TO_BEDROCK_BLOCK_ALIAS.get(iname)
            if alias:
                brid = br_item_by_name.get(alias)
        if brid is not None and -32768 <= brid <= 32767:
            item_java_to_rid[jid] = brid
            if brid != 0 and brid not in rev_pairs:
                rev_pairs[brid] = jid
    sorted_rev = sorted(rev_pairs.items())
    item_rev_rid = [k for k, _ in sorted_rev]
    item_rev_java = [v for _, v in sorted_rev]

    # Emit C file
    c_lines = [
        "/* Auto-generated Minecraft Bedrock 1.26.66 / 26.66 (Protocol 2225)",
        " * pre-encoded wire assets (StartGame.CustomBlocks, ItemRegistry, skin_geometry, skin_resource_patch)",
        " * and full 35,723-state Java 26.3 <-> Bedrock 2225 block/biome/item LUTs.",
        " * Generated by: python tools/codegen/gen_registries.py",
        " */",
        '#include "goose.h"',
        "#include <stdint.h>",
        "#include <stddef.h>",
        "#include <stdbool.h>",
        "",
        f"#define LW_BR2225_JAVA_STATE_COUNT 35723",
        f"#define LW_BR2225_RID_COUNT {rid_count}",
        f"#define LW_BR2225_BIOME_COUNT 67",
        f"#define LW_BR2225_ITEM_COUNT 1658",
        f"#define LW_BR2225_ITEM_REV_COUNT {len(sorted_rev)}",
        f"#define LW_BR2225_AIR_RID {air_rid}u",
        f"#define LW_BR2225_STONE_RID {stone_rid}u",
        f"#define LW_BR2225_WATER_RID {water_rid}u",
        f"#define LW_BR2225_PLAINS_BIOME 1u",
        "",
        f"static const uint8_t k_br2225_custom_blocks_wire[{len(custom_blocks_wire)}] = {{",
        fmt_c_array(list(custom_blocks_wire), 24),
        "};",
        "",
        f"static const uint8_t k_br2225_item_registry_wire[{len(item_registry_wire)}] = {{",
        fmt_c_array(list(item_registry_wire), 24),
        "};",
        "",
        f"static const uint8_t k_br2225_skin_geometry[{len(assets['skin_geometry'])}] = {{",
        fmt_c_array(assets["skin_geometry"], 24),
        "};",
        "",
        f"static const uint8_t k_br2225_skin_resource_patch[{len(assets['skin_resource_patch'])}] = {{",
        fmt_c_array(assets["skin_resource_patch"], 24),
        "};",
        "",
        f"static const uint16_t k_br2225_java_to_rid[35723] = {{",
        fmt_c_array(java_to_rid, 16),
        "};",
        "",
        f"static const uint16_t k_br2225_rid_to_java[{rid_count}] = {{",
        fmt_c_array(rid_to_java, 16),
        "};",
        "",
        f"static const uint8_t k_br2225_java_waterlogged[{len(java_waterlogged)}] = {{",
        fmt_c_array(list(java_waterlogged), 24),
        "};",
        "",
        f"static const uint8_t k_br2225_rid_blocks_light[{len(rid_blocks_light)}] = {{",
        fmt_c_array(list(rid_blocks_light), 24),
        "};",
        "",
        f"static const uint16_t k_br2225_biome_lut[67] = {{",
        fmt_c_array(assets["biome_lut"], 16),
        "};",
        "",
        f"static const int16_t k_br2225_item_java_to_rid[1658] = {{",
        fmt_c_array(item_java_to_rid, 16),
        "};",
        "",
        f"static const int16_t k_br2225_item_rev_rid[{len(item_rev_rid)}] = {{",
        fmt_c_array(item_rev_rid, 16),
        "};",
        "",
        f"static const uint16_t k_br2225_item_rev_java[{len(item_rev_java)}] = {{",
        fmt_c_array(item_rev_java, 16),
        "};",
        "",
        """
uint32_t lw_br2225_java_to_bedrock_rid(uint16_t java_state) {
    if (java_state >= LW_BR2225_JAVA_STATE_COUNT) return LW_BR2225_STONE_RID;
    return (uint32_t)k_br2225_java_to_rid[java_state];
}

uint16_t lw_br2225_bedrock_rid_to_java(uint32_t bedrock_rid) {
    if (bedrock_rid >= LW_BR2225_RID_COUNT) return 0;
    return k_br2225_rid_to_java[bedrock_rid];
}

bool lw_br2225_java_is_waterlogged(uint16_t java_state) {
    if (java_state >= LW_BR2225_JAVA_STATE_COUNT) return false;
    return (k_br2225_java_waterlogged[java_state >> 3] & (1u << (java_state & 7u))) != 0;
}

bool lw_br2225_bedrock_blocks_light(uint32_t bedrock_rid) {
    if (bedrock_rid >= LW_BR2225_RID_COUNT) return true;
    return (k_br2225_rid_blocks_light[bedrock_rid >> 3] & (1u << (bedrock_rid & 7u))) != 0;
}

uint32_t lw_br2225_java_biome_to_bedrock(uint8_t java_biome) {
    if (java_biome >= LW_BR2225_BIOME_COUNT) return LW_BR2225_PLAINS_BIOME;
    return (uint32_t)k_br2225_biome_lut[java_biome];
}

int32_t lw_br2225_java_item_to_bedrock(uint16_t java_item_id) {
    if (java_item_id >= LW_BR2225_ITEM_COUNT) return 0;
    return (int32_t)k_br2225_item_java_to_rid[java_item_id];
}

uint16_t lw_br2225_bedrock_item_to_java(int32_t bedrock_rid) {
    if (bedrock_rid == 0) return 0;
    int32_t lo = 0, hi = LW_BR2225_ITEM_REV_COUNT - 1;
    while (lo <= hi) {
        int32_t mid = lo + ((hi - lo) >> 1);
        int32_t v = (int32_t)k_br2225_item_rev_rid[mid];
        if (v == bedrock_rid) return k_br2225_item_rev_java[mid];
        if (v < bedrock_rid) lo = mid + 1; else hi = mid - 1;
    }
    return 0;
}

uint32_t lw_br2225_still_water_rid(void) { return LW_BR2225_WATER_RID; }
uint32_t lw_br2225_air_rid(void) { return LW_BR2225_AIR_RID; }
int32_t lw_br2225_rid_count(void) { return LW_BR2225_RID_COUNT; }

int64_t lw_br2225_custom_blocks_len(void) { return (int64_t)sizeof(k_br2225_custom_blocks_wire); }
void lw_br2225_append_custom_blocks(gs_rref out) {
    gs_bld_append(out, k_br2225_custom_blocks_wire, sizeof(k_br2225_custom_blocks_wire));
}

int64_t lw_br2225_item_registry_len(void) { return (int64_t)sizeof(k_br2225_item_registry_wire); }
void lw_br2225_append_item_registry(gs_rref out) {
    gs_bld_append(out, k_br2225_item_registry_wire, sizeof(k_br2225_item_registry_wire));
}

int64_t lw_br2225_skin_geometry_len(void) { return (int64_t)sizeof(k_br2225_skin_geometry); }
void lw_br2225_append_skin_geometry(gs_rref out) {
    gs_bld_append(out, k_br2225_skin_geometry, sizeof(k_br2225_skin_geometry));
}

int64_t lw_br2225_skin_resource_patch_len(void) { return (int64_t)sizeof(k_br2225_skin_resource_patch); }
void lw_br2225_append_skin_resource_patch(gs_rref out) {
    gs_bld_append(out, k_br2225_skin_resource_patch, sizeof(k_br2225_skin_resource_patch));
}
""",
    ]
    with open(out_c_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(c_lines))
    print(f"[Bedrock 2225] Wrote {out_c_path} ({os.path.getsize(out_c_path)} bytes)")

    # Print exact core BR_* constants for blockconv.goose
    core = [
        ("BR_AIR", "minecraft:air"),
        ("BR_STONE", "minecraft:stone"),
        ("BR_GRASS_BLOCK", "minecraft:grass_block"),
        ("BR_DIRT", "minecraft:dirt"),
        ("BR_COBBLESTONE", "minecraft:cobblestone"),
        ("BR_OAK_PLANKS", "minecraft:oak_planks"),
        ("BR_BEDROCK", "minecraft:bedrock"),
        ("BR_WATER", "minecraft:water"),
        ("BR_LAVA", "minecraft:lava"),
        ("BR_SAND", "minecraft:sand"),
        ("BR_GRAVEL", "minecraft:gravel"),
        ("BR_GOLD_ORE", "minecraft:gold_ore"),
        ("BR_IRON_ORE", "minecraft:iron_ore"),
        ("BR_COAL_ORE", "minecraft:coal_ore"),
        ("BR_OAK_LOG", "minecraft:oak_log"),
        ("BR_OAK_LEAVES", "minecraft:oak_leaves"),
        ("BR_GLASS", "minecraft:glass"),
        ("BR_OBSIDIAN", "minecraft:obsidian"),
        ("BR_TORCH", "minecraft:torch"),
        ("BR_CHEST", "minecraft:chest"),
        ("BR_DIAMOND_ORE", "minecraft:diamond_ore"),
        ("BR_CRAFTING_TABLE", "minecraft:crafting_table"),
        ("BR_FURNACE", "minecraft:furnace"),
        ("BR_FURNACE_LIT", "minecraft:lit_furnace"),
        ("BR_SNOW_BLOCK", "minecraft:snow"),
        ("BR_CACTUS", "minecraft:cactus"),
        ("BR_SUGAR_CANE", "minecraft:reeds"),
        ("BR_NETHERRACK", "minecraft:netherrack"),
        ("BR_SOUL_SAND", "minecraft:soul_sand"),
        ("BR_GLOWSTONE", "minecraft:glowstone"),
        ("BR_END_STONE", "minecraft:end_stone"),
        ("BR_ICE", "minecraft:ice"),
        ("BR_SHORT_GRASS", "minecraft:short_grass"),
        ("BR_TNT", "minecraft:tnt"),
        ("BR_GRANITE", "minecraft:granite"),
        ("BR_DIORITE", "minecraft:diorite"),
        ("BR_ANDESITE", "minecraft:andesite"),
        ("BR_DEEPSLATE", "minecraft:deepslate"),
    ]
    print("\n=== Core Bedrock 2225 Runtime IDs ===")
    for cname, bname in core:
        cands = by_name[bname]
        rid = cands[0][0]
        if bname in ("minecraft:water", "minecraft:lava"):
            rid = next(r for r, s in cands if s.get("liquid_depth", 0) == 0)
        elif bname == "minecraft:oak_log":
            rid = next(r for r, s in cands if s.get("pillar_axis") == "y")
        elif bname == "minecraft:torch":
            rid = next((r for r, s in cands if s.get("torch_facing_direction") == "top"), cands[0][0])
        print(f"const {cname:<17} u32 = {rid};")


def generate_damage_feedback_ids(
    reports_dir: str,
    regs_json: dict,
    sync_c_path: str = "src/native/data/lw_java_26_3_sync.c",
    out_goose_path: str = "src/protocol/java_packets/generated_damage_feedback.goose",
    check: bool = False,
):
    """Emit or verify the damage and sound IDs from official generator output.

    The synced damage registry is in lexical resource-location order; verify
    that order against the configuration blob actually served to clients.
    """
    from pathlib import Path
    import re

    data = Path(reports_dir).parent / "data" / "minecraft" / "damage_type"
    official = ["minecraft:" + path.stem for path in sorted(data.glob("*.json"))]
    source = Path(sync_c_path).read_text(encoding="utf-8")
    wire = bytes(map(int, re.findall(r"\d+", source.split("{", 1)[1].split("}", 1)[0])))

    def varint(buf, pos):
        value = 0
        for shift in range(0, 35, 7):
            byte = buf[pos]
            pos += 1
            value |= (byte & 127) << shift
            if not byte & 128:
                return value, pos
        raise ValueError("invalid registry VarInt")

    def string(buf, pos):
        size, pos = varint(buf, pos)
        return buf[pos:pos + size].decode("utf-8"), pos + size

    synced = None
    pos = 0
    while pos < len(wire):
        size, start = varint(wire, pos)
        frame = wire[start:start + size]
        pos = start + size
        _, offset = varint(frame, 0)
        registry, offset = string(frame, offset)
        if registry != "minecraft:damage_type":
            continue
        count, offset = varint(frame, offset)
        synced = []
        for _ in range(count):
            name, offset = string(frame, offset)
            synced.append(name)
            if frame[offset] != 0:
                raise ValueError("unexpected inline damage registry data")
            offset += 1
        break
    if not official or synced != official:
        raise ValueError("damage registry order does not match official data")
    sounds = regs_json["minecraft:sound_event"]["entries"]
    effects = regs_json["minecraft:mob_effect"]["entries"]
    particles = regs_json["minecraft:particle_type"]["entries"]
    attributes = regs_json["minecraft:attribute"]["entries"]
    constants = [
        ("DAMAGE_TYPE_CACTUS", official.index("minecraft:cactus")),
        ("DAMAGE_TYPE_DROWN", official.index("minecraft:drown")),
        ("DAMAGE_TYPE_FALL", official.index("minecraft:fall")),
        ("DAMAGE_TYPE_GENERIC", official.index("minecraft:generic")),
        ("DAMAGE_TYPE_HOT_FLOOR", official.index("minecraft:hot_floor")),
        ("DAMAGE_TYPE_IN_FIRE", official.index("minecraft:in_fire")),
        ("DAMAGE_TYPE_LAVA", official.index("minecraft:lava")),
        ("DAMAGE_TYPE_ON_FIRE", official.index("minecraft:on_fire")),
        ("DAMAGE_TYPE_OUT_OF_WORLD", official.index("minecraft:out_of_world")),
        ("DAMAGE_TYPE_PLAYER_ATTACK", official.index("minecraft:player_attack")),
        ("DAMAGE_TYPE_STARVE", official.index("minecraft:starve")),
        ("SOUND_EVENT_PLAYER_ATTACK_CRIT", sounds["minecraft:entity.player.attack.crit"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_ATTACK_KNOCKBACK", sounds["minecraft:entity.player.attack.knockback"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_ATTACK_NODAMAGE", sounds["minecraft:entity.player.attack.nodamage"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_ATTACK_STRONG", sounds["minecraft:entity.player.attack.strong"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_ATTACK_SWEEP", sounds["minecraft:entity.player.attack.sweep"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_ATTACK_WEAK", sounds["minecraft:entity.player.attack.weak"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_BIG_FALL", sounds["minecraft:entity.player.big_fall"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_DEATH", sounds["minecraft:entity.player.death"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_HURT", sounds["minecraft:entity.player.hurt"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_DROWN", sounds["minecraft:entity.player.hurt_drown"]["protocol_id"]),
        ("SOUND_EVENT_HURT_ON_FIRE", sounds["minecraft:entity.player.hurt_on_fire"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_SMALL_FALL", sounds["minecraft:entity.player.small_fall"]["protocol_id"]),
        ("SOUND_EVENT_BLOCK_STONE_FALL", sounds["minecraft:block.stone.fall"]["protocol_id"]),
        ("SOUND_EVENT_BLOCK_GRASS_FALL", sounds["minecraft:block.grass.fall"]["protocol_id"]),
        ("SOUND_EVENT_BLOCK_WOOD_FALL", sounds["minecraft:block.wood.fall"]["protocol_id"]),
        ("SOUND_EVENT_BLOCK_SAND_FALL", sounds["minecraft:block.sand.fall"]["protocol_id"]),
        ("SOUND_EVENT_BLOCK_GRAVEL_FALL", sounds["minecraft:block.gravel.fall"]["protocol_id"]),
        ("SOUND_EVENT_GENERIC_BURN", sounds["minecraft:entity.generic.burn"]["protocol_id"]),
        ("SOUND_EVENT_GENERIC_EXTINGUISH_FIRE", sounds["minecraft:entity.generic.extinguish_fire"]["protocol_id"]),
        ("SOUND_EVENT_PLAYER_SPLASH", sounds["minecraft:entity.player.splash"]["protocol_id"]),
        ("MOB_EFFECT_INSTANT_HEALTH", effects["minecraft:instant_health"]["protocol_id"]),
        ("MOB_EFFECT_ABSORPTION", effects["minecraft:absorption"]["protocol_id"]),
        ("PARTICLE_TYPE_DAMAGE_INDICATOR", particles["minecraft:damage_indicator"]["protocol_id"]),
        ("PARTICLE_TYPE_ENTITY_EFFECT", particles["minecraft:entity_effect"]["protocol_id"]),
        ("PARTICLE_TYPE_SWEEP_ATTACK", particles["minecraft:sweep_attack"]["protocol_id"]),
        ("ATTRIBUTE_MAX_ABSORPTION", attributes["minecraft:max_absorption"]["protocol_id"]),
    ]
    constant_width = max(len(name) for name, _ in constants)
    output = [
        "// Generated by tools/codegen/gen_registries.py. Do not edit.",
        "namespace java_packets;",
        "",
        *(f"const {name}: {' ' * (constant_width - len(name))}i32 = {value};" for name, value in constants),
        "",
    ]
    expected_text = "\n".join(output)
    out_path = Path(out_goose_path)
    if check:
        if out_path.read_text(encoding="utf-8") != expected_text:
            raise ValueError(f"{out_goose_path} does not match official Java 26.3 damage/sound/effect/particle IDs")
        print(f"[Java 26.3] {out_goose_path} verified byte-exact")
    else:
        out_path.write_text(expected_text, encoding="utf-8", newline="\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--java-reports", default=".cache/mc-26.3/generated/reports")
    ap.add_argument("--bedrock-data", default=".cache/bedrock-2225-data")
    ap.add_argument("--damage-feedback-only", action="store_true")
    ap.add_argument("--java-only", action="store_true")
    ap.add_argument("--check", action="store_true", help="Verify generated files match official reports without modifying files")
    args = ap.parse_args()

    if args.damage_feedback_only:
        with open(os.path.join(args.java_reports, "registries.json"), encoding="utf-8") as report:
            generate_damage_feedback_ids(args.java_reports, json.load(report), check=args.check)
        return

    java_states, java_defaults, regs_json = patch_java_block_table(
        args.java_reports, "src/native/data/lw_block_table_26_3.c", check=args.check
    )
    generate_java_sync_c(args.java_reports, regs_json, "src/native/data/lw_java_26_3_sync.c", check=args.check)
    if not args.java_only:
        if args.check:
            import tempfile
            with tempfile.NamedTemporaryFile(suffix=".c", delete=False) as tf:
                tmp_path = tf.name
            try:
                generate_bedrock_2225(
                    java_states,
                    java_defaults,
                    regs_json,
                    args.bedrock_data,
                    "tools/codegen/bedrock_skin_assets.json",
                    tmp_path,
                )
                with open("src/native/data/lw_bedrock_26_66_data.c", "r", encoding="utf-8") as f1, open(
                    tmp_path, "r", encoding="utf-8"
                ) as f2:
                    if f1.read() != f2.read():
                        raise ValueError("src/native/data/lw_bedrock_26_66_data.c does not match regenerated output")
                print("[Bedrock 2225] src/native/data/lw_bedrock_26_66_data.c verified byte-exact")
            finally:
                if os.path.exists(tmp_path):
                    os.remove(tmp_path)
        else:
            generate_bedrock_2225(
                java_states,
                java_defaults,
                regs_json,
                args.bedrock_data,
                "tools/codegen/bedrock_skin_assets.json",
                "src/native/data/lw_bedrock_26_66_data.c",
            )
    generate_damage_feedback_ids(args.java_reports, regs_json, check=args.check)


if __name__ == "__main__":
    main()
