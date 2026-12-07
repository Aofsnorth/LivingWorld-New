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
COPPER_OXIDATION_PREFIXES = (
    "",
    "exposed_",
    "weathered_",
    "oxidized_",
    "waxed_",
    "waxed_exposed_",
    "waxed_weathered_",
    "waxed_oxidized_",
)

# VP-W12-04 (VP-WS04): Canonical Vanilla Java 26.3 block light LUT overrides
# for k_bstate_light[35723] (low nibble = opacity, high nibble = emission).
# Covers 28 blocks / 104 states total.
JAVA_26_3_LIGHT_OVERRIDES: dict[str, tuple[int, int]] = {
    "minecraft:lava": (1, 15),
    "minecraft:kelp": (1, 0),
    "minecraft:kelp_plant": (1, 0),
    "minecraft:seagrass": (1, 0),
    "minecraft:tall_seagrass": (1, 0),
    "minecraft:glowstone": (15, 15),
    "minecraft:sea_lantern": (15, 15),
    "minecraft:jack_o_lantern": (15, 15),
    **{f"minecraft:{p}copper_grate": (0, 0) for p in COPPER_OXIDATION_PREFIXES},
    "minecraft:lava_cauldron": (0, 15),
    "minecraft:end_portal": (0, 15),
    "minecraft:end_gateway": (0, 15),
    **{f"minecraft:{p}copper_lantern": (0, 15) for p in COPPER_OXIDATION_PREFIXES},
    "minecraft:firefly_bush": (0, 2),
}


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

    modified = False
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
        modified = True
        print(f"[Java 26.3] Patched {mismatches} k_bname_default_state mismatches in {block_table_path}")

    # ICR-S3-BP8-01: minecraft:moving_piston (B36, 12 states) and minecraft:piston_head (24 states)
    # have light_opacity=0 and are not redstone conductors (clear low-nibble opacity and
    # FLAG_REDSTONE_SOLID = 1 << 11 = 0x0800).
    moving_piston_sids = [sid for sid, (bname, _) in java_states.items() if bname == "minecraft:moving_piston"]
    piston_head_sids = [sid for sid, (bname, _) in java_states.items() if bname == "minecraft:piston_head"]
    assert len(moving_piston_sids) == 12, f"Expected 12 moving_piston states, got {len(moving_piston_sids)}"
    assert len(piston_head_sids) == 24, f"Expected 24 piston_head states, got {len(piston_head_sids)}"
    transparent_piston_sids = moving_piston_sids + piston_head_sids

    m_light = re.search(r"(static const uint8_t k_bstate_light\[35723\] = \{\n)(.*?)(\n\};)", src, re.S)
    assert m_light, "Could not locate k_bstate_light[35723] in lw_block_table_26_3.c"
    light_vals = [int(x) for x in re.findall(r"\d+", m_light.group(2))]
    assert len(light_vals) == total_states
    piston_light_mismatches = 0
    for sid in transparent_piston_sids:
        if (light_vals[sid] & 0x0F) != 0:
            light_vals[sid] &= 0xF0
            piston_light_mismatches += 1

    # VP-W12-04 (VP-WS04): Enforce Vanilla Java 26.3 (opacity, emission) nibbles for
    # lava (16), kelp/kelp_plant/seagrass/tall_seagrass (30), glowstone/sea_lantern/
    # jack_o_lantern (6), 8x *_copper_grate (16), lava_cauldron/end_portal/end_gateway (3),
    # 8x *_copper_lantern (32), and firefly_bush (1) — 104 states total.
    missing_light_blocks = [b for b in JAVA_26_3_LIGHT_OVERRIDES if b not in blocks_json]
    assert not missing_light_blocks, f"Missing blocks for JAVA_26_3_LIGHT_OVERRIDES: {missing_light_blocks}"
    override_state_count = 0
    override_light_mismatches = 0
    for bname, (exp_op, exp_em) in JAVA_26_3_LIGHT_OVERRIDES.items():
        assert 0 <= exp_op <= 15 and 0 <= exp_em <= 15, f"Invalid light nibble for {bname}: {(exp_op, exp_em)}"
        exp_byte = (exp_em << 4) | exp_op
        for st in blocks_json[bname]["states"]:
            sid = st["id"]
            override_state_count += 1
            if light_vals[sid] != exp_byte:
                light_vals[sid] = exp_byte
                override_light_mismatches += 1
    assert override_state_count == 104, f"Expected 104 VP-W12-04 light override states, got {override_state_count}"

    if piston_light_mismatches > 0 or override_light_mismatches > 0:
        if check:
            parts = []
            if piston_light_mismatches > 0:
                parts.append(f"{piston_light_mismatches} moving_piston/piston_head opacity")
            if override_light_mismatches > 0:
                parts.append(f"{override_light_mismatches} Vanilla 26.3 light override")
            raise ValueError(
                f"k_bstate_light has {' and '.join(parts)} mismatches in {block_table_path}"
            )
        src = src[:m_light.start(2)] + fmt_c_array(light_vals, per_line=24) + src[m_light.end(2):]
        modified = True
        if piston_light_mismatches > 0:
            print(
                f"[Java 26.3] Patched {piston_light_mismatches} moving_piston/piston_head opacity entries (15->0) in {block_table_path}"
            )
        if override_light_mismatches > 0:
            print(
                f"[Java 26.3] Patched {override_light_mismatches} k_bstate_light Vanilla 26.3 override entries in {block_table_path}"
            )

    m_flags = re.search(r"(static const uint16_t k_bstate_flags\[35723\] = \{\n)(.*?)(\n\};)", src, re.S)
    assert m_flags, "Could not locate k_bstate_flags[35723] in lw_block_table_26_3.c"
    flag_vals = [int(x) for x in re.findall(r"\d+", m_flags.group(2))]
    assert len(flag_vals) == total_states
    flag_mismatches = 0
    for sid in transparent_piston_sids:
        if (flag_vals[sid] & 0x0800) != 0:
            flag_vals[sid] &= ~0x0800
            flag_mismatches += 1
    if flag_mismatches > 0:
        if check:
            raise ValueError(
                f"k_bstate_flags has {flag_mismatches} moving_piston/piston_head FLAG_REDSTONE_SOLID mismatches in {block_table_path}"
            )
        src = src[:m_flags.start(2)] + fmt_c_array(flag_vals, per_line=16) + src[m_flags.end(2):]
        modified = True
        print(f"[Java 26.3] Patched {flag_mismatches} moving_piston/piston_head FLAG_REDSTONE_SOLID entries in {block_table_path}")

    if modified:
        with open(block_table_path, "w", encoding="utf-8", newline="\n") as f:
            f.write(src)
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
    "minecraft:copper_wall_torch": "minecraft:copper_torch",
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
    "minecraft:light_gray_glazed_terracotta": "minecraft:silver_glazed_terracotta",
    "minecraft:sweet_berry_bush": "minecraft:sweet_berry_bush",
    "minecraft:composter": "minecraft:composter",
    "minecraft:campfire": "minecraft:campfire",
    "minecraft:soul_campfire": "minecraft:soul_campfire",
    # S8-7 XT1 ICR: 57 Bedrock-present renamed Java 26.3 blocks (+ stone_stairs disambiguation)
    "minecraft:cobblestone_stairs": "minecraft:stone_stairs",
    "minecraft:stone_stairs": "minecraft:normal_stone_stairs",
    "minecraft:prismarine_brick_stairs": "minecraft:prismarine_bricks_stairs",
    "minecraft:end_stone_brick_stairs": "minecraft:end_brick_stairs",
    "minecraft:stone_slab": "minecraft:normal_stone_slab",
    "minecraft:spruce_sign": "minecraft:spruce_standing_sign",
    "minecraft:birch_sign": "minecraft:birch_standing_sign",
    "minecraft:acacia_sign": "minecraft:acacia_standing_sign",
    "minecraft:cherry_sign": "minecraft:cherry_standing_sign",
    "minecraft:jungle_sign": "minecraft:jungle_standing_sign",
    "minecraft:dark_oak_sign": "minecraft:darkoak_standing_sign",
    "minecraft:pale_oak_sign": "minecraft:pale_oak_standing_sign",
    "minecraft:mangrove_sign": "minecraft:mangrove_standing_sign",
    "minecraft:poplar_sign": "minecraft:poplar_standing_sign",
    "minecraft:bamboo_sign": "minecraft:bamboo_standing_sign",
    "minecraft:crimson_sign": "minecraft:crimson_standing_sign",
    "minecraft:warped_sign": "minecraft:warped_standing_sign",
    "minecraft:dark_oak_wall_sign": "minecraft:darkoak_wall_sign",
    "minecraft:oak_wall_hanging_sign": "minecraft:oak_hanging_sign",
    "minecraft:spruce_wall_hanging_sign": "minecraft:spruce_hanging_sign",
    "minecraft:birch_wall_hanging_sign": "minecraft:birch_hanging_sign",
    "minecraft:acacia_wall_hanging_sign": "minecraft:acacia_hanging_sign",
    "minecraft:cherry_wall_hanging_sign": "minecraft:cherry_hanging_sign",
    "minecraft:jungle_wall_hanging_sign": "minecraft:jungle_hanging_sign",
    "minecraft:dark_oak_wall_hanging_sign": "minecraft:dark_oak_hanging_sign",
    "minecraft:pale_oak_wall_hanging_sign": "minecraft:pale_oak_hanging_sign",
    "minecraft:mangrove_wall_hanging_sign": "minecraft:mangrove_hanging_sign",
    "minecraft:poplar_wall_hanging_sign": "minecraft:poplar_hanging_sign",
    "minecraft:bamboo_wall_hanging_sign": "minecraft:bamboo_hanging_sign",
    "minecraft:crimson_wall_hanging_sign": "minecraft:crimson_hanging_sign",
    "minecraft:warped_wall_hanging_sign": "minecraft:warped_hanging_sign",
    "minecraft:water_cauldron": "minecraft:cauldron",
    "minecraft:lava_cauldron": "minecraft:cauldron",
    "minecraft:powder_snow_cauldron": "minecraft:cauldron",
    "minecraft:skeleton_wall_skull": "minecraft:skeleton_skull",
    "minecraft:wither_skeleton_wall_skull": "minecraft:wither_skeleton_skull",
    "minecraft:zombie_wall_head": "minecraft:zombie_head",
    "minecraft:player_wall_head": "minecraft:player_head",
    "minecraft:creeper_wall_head": "minecraft:creeper_head",
    "minecraft:dragon_wall_head": "minecraft:dragon_head",
    "minecraft:piglin_wall_head": "minecraft:piglin_head",
    "minecraft:flowering_azalea_leaves": "minecraft:azalea_leaves_flowered",
    "minecraft:tall_seagrass": "minecraft:seagrass",
    "minecraft:attached_pumpkin_stem": "minecraft:pumpkin_stem",
    "minecraft:attached_melon_stem": "minecraft:melon_stem",
    "minecraft:beetroots": "minecraft:beetroot",
    "minecraft:shulker_box": "minecraft:undyed_shulker_box",
    "minecraft:kelp_plant": "minecraft:kelp",
    "minecraft:weeping_vines_plant": "minecraft:weeping_vines",
    "minecraft:twisting_vines_plant": "minecraft:twisting_vines",
    "minecraft:big_dripleaf_stem": "minecraft:big_dripleaf",
    "minecraft:small_dripleaf": "minecraft:small_dripleaf_block",
    "minecraft:rooted_dirt": "minecraft:dirt_with_roots",
    "minecraft:frogspawn": "minecraft:frog_spawn",
}

# S8-7 XT1 ICR: Explicit Java 26.3 -> Bedrock 1.26.66 (2225) item disambiguations & renames.
# Checked BEFORE exact-name lookup so snow/snow_block and nether_bricks/nether_brick never collide.
JAVA_TO_BEDROCK_ITEM_ALIAS = {
    # Collision disambiguations
    "minecraft:snow": "minecraft:snow_layer",
    "minecraft:snow_block": "minecraft:snow",
    "minecraft:nether_bricks": "minecraft:nether_brick",
    "minecraft:nether_brick": "minecraft:netherbrick",
    "minecraft:cobblestone_stairs": "minecraft:stone_stairs",
    "minecraft:stone_stairs": "minecraft:normal_stone_stairs",
    # 1:1 renamed items
    "minecraft:rooted_dirt": "minecraft:dirt_with_roots",
    "minecraft:flowering_azalea_leaves": "minecraft:azalea_leaves_flowered",
    "minecraft:small_dripleaf": "minecraft:small_dripleaf_block",
    "minecraft:stone_slab": "minecraft:normal_stone_slab",
    "minecraft:light": "minecraft:light_block_15",
    "minecraft:prismarine_brick_stairs": "minecraft:prismarine_bricks_stairs",
    "minecraft:light_gray_glazed_terracotta": "minecraft:silver_glazed_terracotta",
    "minecraft:end_stone_brick_stairs": "minecraft:end_brick_stairs",
    "minecraft:zombified_piglin_spawn_egg": "minecraft:zombie_pigman_spawn_egg",
    "minecraft:item_frame": "minecraft:frame",
    "minecraft:glow_item_frame": "minecraft:glow_frame",
    "minecraft:map": "minecraft:empty_map",
    "minecraft:frogspawn": "minecraft:frog_spawn",
}

# Many-to-one item fallbacks (applied in Pass 2 so primary Bedrock items keep their canonical reverse map).
JAVA_TO_BEDROCK_ITEM_FALLBACK = {
    "minecraft:spectral_arrow": "minecraft:arrow",
    "minecraft:tipped_arrow": "minecraft:arrow",
    "minecraft:furnace_minecart": "minecraft:minecart",
    "minecraft:knowledge_book": "minecraft:book",
    "minecraft:debug_stick": "minecraft:stick",
}


def score_state_match(jprops: dict, bstates: dict, jname: str = "") -> int:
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
        if "torch_facing_direction" in bstates:
            # Bedrock torch_facing_direction names the side attached to the supporting block (opposite of Java facing)
            tmap = {"north": "south", "south": "north", "west": "east", "east": "west"}
            if tmap.get(jf) == bstates["torch_facing_direction"]:
                score += 10
    # Standing sign rotation (0..15)
    if "rotation" in jprops and "ground_sign_direction" in bstates:
        if int(jprops["rotation"]) == int(bstates["ground_sign_direction"]):
            score += 10
    # Wall hanging signs: attached_bit=0, hanging=0
    if jname.endswith("_wall_hanging_sign"):
        if bstates.get("attached_bit") == 0:
            score += 8
        if bstates.get("hanging") == 0:
            score += 8
    # Half / slab / stairs
    if "half" in jprops:
        jh = jprops["half"]
        if "upside_down_bit" in bstates:
            if (jh == "top") == bool(bstates["upside_down_bit"]):
                score += 10
        if "upper_block_bit" in bstates:
            if (jh == "upper") == bool(bstates["upper_block_bit"]):
                score += 10
        if "sea_grass_type" in bstates and jname == "minecraft:tall_seagrass":
            want = "double_top" if jh == "upper" else "double_bot"
            if bstates["sea_grass_type"] == want:
                score += 15
    if "shape" in jprops and "minecraft:corner" in bstates:
        smap = {"straight": "none"}
        if smap.get(jprops["shape"], jprops["shape"]) == bstates["minecraft:corner"]:
            score += 10
    if "type" in jprops and "minecraft:vertical_half" in bstates:
        if jprops["type"] in ("bottom", "top") and jprops["type"] == bstates["minecraft:vertical_half"]:
            score += 10
    # Cauldrons (water / lava / powder_snow)
    if jname in ("minecraft:water_cauldron", "minecraft:lava_cauldron", "minecraft:powder_snow_cauldron"):
        if "cauldron_liquid" in bstates and "fill_level" in bstates:
            want_liq = (
                "water" if jname == "minecraft:water_cauldron"
                else "lava" if jname == "minecraft:lava_cauldron"
                else "powder_snow"
            )
            want_lvl = 6 if jname == "minecraft:lava_cauldron" else int(jprops.get("level", 1)) * 2
            if bstates["cauldron_liquid"] == want_liq:
                score += 20
            if int(bstates["fill_level"]) == want_lvl:
                score += 15
    # Big dripleaf stem -> big_dripleaf[big_dripleaf_head=0, big_dripleaf_tilt=none]
    if jname == "minecraft:big_dripleaf_stem":
        if bstates.get("big_dripleaf_head") == 0:
            score += 15
        if bstates.get("big_dripleaf_tilt") == "none":
            score += 8
    # Huge mushroom blocks & stem (Java 6-face booleans -> Bedrock huge_mushroom_bits 0..15)
    if "huge_mushroom_bits" in bstates and jname in (
        "minecraft:red_mushroom_block",
        "minecraft:brown_mushroom_block",
        "minecraft:mushroom_stem",
    ):
        u = str(jprops.get("up", "true")).lower() == "true"
        d = str(jprops.get("down", "true")).lower() == "true"
        n = str(jprops.get("north", "true")).lower() == "true"
        s = str(jprops.get("south", "true")).lower() == "true"
        e = str(jprops.get("east", "true")).lower() == "true"
        w = str(jprops.get("west", "true")).lower() == "true"
        if not (u or d or n or s or e or w):
            want_bits = 0
        elif jname == "minecraft:mushroom_stem":
            want_bits = 15 if (u or d) else 10
        elif d or (u and n and s and e and w):
            want_bits = 14
        elif n and w and not s and not e:
            want_bits = 1
        elif n and not s and not e and not w:
            want_bits = 2
        elif n and e and not s and not w:
            want_bits = 3
        elif w and not n and not s and not e:
            want_bits = 4
        elif u and not n and not s and not e and not w:
            want_bits = 5
        elif e and not n and not s and not w:
            want_bits = 6
        elif s and w and not n and not e:
            want_bits = 7
        elif s and not n and not e and not w:
            want_bits = 8
        elif s and e and not n and not w:
            want_bits = 9
        else:
            want_bits = 14
        if int(bstates["huge_mushroom_bits"]) == want_bits:
            score += 30
    # Attached pumpkin/melon stems -> growth=7
    if jname in ("minecraft:attached_pumpkin_stem", "minecraft:attached_melon_stem"):
        if bstates.get("growth") == 7:
            score += 15
    # Open / powered / lit / snowy / age / level
    if "open" in jprops and "open_bit" in bstates:
        if (jprops["open"] == "true") == bool(bstates["open_bit"]):
            score += 8
    if "level" in jprops and "liquid_depth" in bstates:
        if int(jprops["level"]) == int(bstates["liquid_depth"]):
            score += 15
    if "age" in jprops:
        ja = int(jprops["age"])
        if jname == "minecraft:beetroots" and "growth" in bstates:
            bmap = {0: 0, 1: 2, 2: 4, 3: 7}
            if int(bstates["growth"]) == bmap.get(ja, ja):
                score += 10
        else:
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
        elif jname == "minecraft:light":
            bname = f"minecraft:light_block_{jprops.get('level', '15')}"
        elif jname == "minecraft:cave_vines_plant":
            bname = (
                "minecraft:cave_vines_body_with_berries"
                if jprops.get("berries") == "true"
                else "minecraft:cave_vines"
            )
        elif jname.endswith("_slab") and jprops.get("type") == "double":
            base_slab = bname if bname.endswith("_slab") else jname
            cand = base_slab[:-5] + "_double_slab"
            if cand in by_name:
                bname = cand
            else:
                cand2 = "minecraft:double_" + base_slab[len("minecraft:"):]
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
                    sc = score_state_match(jprops, bst, jname)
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
    # Pass 1: Explicit disambiguations + exact name matches + 1:1 block aliases (authoritative reverse map).
    # Pass 2: Many-to-one category/visual fallbacks (*_bed, *_banner, explorer *_map, tipped/spectral arrows, etc.).
    j_items = regs_json["minecraft:item"]["entries"]
    item_java_to_rid = [0] * 1658
    rev_pairs = {}
    ordered_j_items = sorted(j_items.items(), key=lambda kv: int(kv[1]["protocol_id"]))
    unmapped_pass1 = []
    for iname, info in ordered_j_items:
        jid = int(info["protocol_id"])
        brid = None
        if iname in JAVA_TO_BEDROCK_ITEM_ALIAS:
            brid = br_item_by_name.get(JAVA_TO_BEDROCK_ITEM_ALIAS[iname])
        else:
            brid = br_item_by_name.get(iname)
            if brid is None:
                alias = JAVA_TO_BEDROCK_BLOCK_ALIAS.get(iname)
                if alias:
                    brid = br_item_by_name.get(alias)
        if brid is not None and -32768 <= brid <= 32767:
            item_java_to_rid[jid] = brid
            if brid != 0 and brid not in rev_pairs:
                rev_pairs[brid] = jid
        else:
            unmapped_pass1.append((jid, iname))

    for jid, iname in unmapped_pass1:
        fb_name = JAVA_TO_BEDROCK_ITEM_FALLBACK.get(iname)
        if fb_name is None:
            if iname.endswith("_bed"):
                fb_name = "minecraft:bed"
            elif iname.endswith("_banner"):
                fb_name = "minecraft:banner"
            elif iname.endswith("_map") and iname not in ("minecraft:map", "minecraft:filled_map"):
                fb_name = "minecraft:filled_map"
        if fb_name is not None:
            brid = br_item_by_name.get(fb_name)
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


def verify_bedrock_2225(
    reports_dir: str,
    bedrock_data_dir: str,
    assets_json_path: str,
    c_path: str,
) -> dict:
    """Deterministic verification suite for Bedrock 1.26.66 (Protocol 2225) codegen.

    Verifies:
      1. Zero hand-edits & bit-for-bit determinism across two fresh regenerations.
      2. Exact official v1.26.66 palette/item/custom-block counts & redstone_wire states.
      3. Wire-level decoding of ItemRegistryPacket (ItemData) & StartGame.BlockProperties.
      4. 0 OOB across all 35,723 Java states, 23,960 Bedrock RIDs, and 1,658 Java items.
      5. S8-7 XT1 parity: <=6 BR_STONE hits, <=2 unmapped non-air items, disambiguated collisions.
    """
    import hashlib
    import tempfile

    blocks_json = json.load(open(os.path.join(reports_dir, "blocks.json"), "r", encoding="utf-8"))
    regs_json = json.load(open(os.path.join(reports_dir, "registries.json"), "r", encoding="utf-8"))

    sorted_names = sorted(blocks_json.keys())
    assert len(sorted_names) == 1286, f"Expected 1286 Java blocks, got {len(sorted_names)}"
    java_states = {}
    default_states = []
    for bname in sorted_names:
        def_id = None
        for st in blocks_json[bname]["states"]:
            java_states[st["id"]] = (bname, st.get("properties", {}))
            if st.get("default"):
                def_id = st["id"]
        assert def_id is not None
        default_states.append(def_id)
    assert len(java_states) == 35723, f"Expected 35723 Java states, got {len(java_states)}"

    # 1. Bit-for-bit determinism & zero hand-edit check against fresh regeneration
    on_disk = open(c_path, "rb").read()
    with tempfile.TemporaryDirectory() as td:
        p1 = os.path.join(td, "run1.c")
        generate_bedrock_2225(java_states, default_states, regs_json, bedrock_data_dir, assets_json_path, p1)
        b1 = open(p1, "rb").read()
    assert on_disk == b1, f"{c_path} differs from fresh generator output (hand-edited or stale)"
    sha256 = hashlib.sha256(on_disk).hexdigest()

    # 2. Official v1.26.66 block_states.nbt verification (incl. us_1614728.md redstone_wire)
    bs_raw = open(os.path.join(bedrock_data_dir, "block_states.nbt"), "rb").read()
    r = NBTReader(bs_raw, network=True)
    br_states = []
    while r.p < len(bs_raw):
        _, nv = r.read_root_typed()
        br_states.append(unwrap_nbt(nv))
    assert len(br_states) == 23960, f"Expected 23960 Bedrock 2225 RIDs, got {len(br_states)}"
    rw_states = [s["states"] for s in br_states if s["name"] == "minecraft:redstone_wire"]
    assert len(rw_states) == 1296, f"Expected 1296 redstone_wire states, got {len(rw_states)}"
    for k in ("redstone_north", "redstone_east", "redstone_south", "redstone_west"):
        assert {st[k] for st in rw_states} == {"none", "side", "up"}, f"Bad {k} values"
    assert {st["redstone_signal"] for st in rw_states} == set(range(16))

    # 3. Parse generated C LUTs & wire blobs
    c_text = on_disk.decode("utf-8")
    def _parse_int_arr(name):
        m = re.search(rf"{name}\[\d+\]\s*=\s*\{{(.*?)\}};", c_text, re.S)
        assert m, f"Missing C array {name}"
        return [int(x) for x in re.findall(r"-?\d+", m.group(1))]

    j2r = _parse_int_arr("k_br2225_java_to_rid")
    r2j = _parse_int_arr("k_br2225_rid_to_java")
    ij2r = _parse_int_arr("k_br2225_item_java_to_rid")
    irev_r = _parse_int_arr("k_br2225_item_rev_rid")
    irev_j = _parse_int_arr("k_br2225_item_rev_java")
    cb_wire = bytes(_parse_int_arr("k_br2225_custom_blocks_wire"))
    ir_wire = bytes(_parse_int_arr("k_br2225_item_registry_wire"))

    # Wire-level decode of ServerBlockProperty[] & ItemData[]
    cb_r = NBTReader(cb_wire, network=True)
    cb_count = cb_r.uvarint()
    for _ in range(cb_count):
        _ = cb_r.string()
        _ = cb_r.read_root_typed()
    assert cb_r.p == len(cb_wire) and cb_count == 98, f"CustomBlocks decode mismatch: count={cb_count}"

    ir_r = NBTReader(ir_wire, network=True)
    ir_count = ir_r.uvarint()
    for _ in range(ir_count):
        _ = ir_r.string()
        _ = ir_r.i16()
        _ = ir_r.u8()
        _ = ir_r.svarint()
        _ = ir_r.read_root_typed()
    assert ir_r.p == len(ir_wire) and ir_count == 2080, f"ItemRegistry decode mismatch: count={ir_count}"

    # 4. Exact counts & 0 OOB invariants
    assert len(j2r) == 35723 and all(0 <= x < 23960 for x in j2r), "OOB in k_br2225_java_to_rid"
    assert len(r2j) == 23960 and all(0 <= x < 35723 for x in r2j), "OOB in k_br2225_rid_to_java"
    assert len(ij2r) == 1658
    assert len(irev_r) == len(irev_j)
    assert all(irev_r[i] < irev_r[i + 1] for i in range(len(irev_r) - 1)), "item_rev_rid not strictly sorted"
    assert all(0 <= x < 1658 for x in irev_j), "OOB in k_br2225_item_rev_java"

    # 5. Parity checks (S8-7 XT1 ICR)
    stone_rid = next(i for i, s in enumerate(br_states) if s["name"] == "minecraft:stone")
    stone_hits = [sid for sid, rid in enumerate(j2r) if rid == stone_rid]
    assert len(stone_hits) == 6, f"Expected 6 BR_STONE hits (stone+test_block+test_instance_block), got {len(stone_hits)}"
    stone_hit_names = {java_states[sid][0] for sid in stone_hits}
    assert stone_hit_names == {"minecraft:stone", "minecraft:test_block", "minecraft:test_instance_block"}, stone_hit_names

    j_items = regs_json["minecraft:item"]["entries"]
    id_to_iname = {info["protocol_id"]: iname for iname, info in j_items.items()}
    unmapped_items = [id_to_iname[jid] for jid in range(1, 1658) if ij2r[jid] == 0]
    assert unmapped_items == ["minecraft:test_block", "minecraft:test_instance_block"], unmapped_items

    # Disambiguation checks
    def _jid(name): return int(j_items[name]["protocol_id"])
    assert ij2r[_jid("minecraft:snow")] == 78
    assert ij2r[_jid("minecraft:snow_block")] == 80
    assert ij2r[_jid("minecraft:nether_bricks")] == 112
    assert ij2r[_jid("minecraft:nether_brick")] == 533
    assert ij2r[_jid("minecraft:cobblestone_stairs")] == 67
    assert ij2r[_jid("minecraft:stone_stairs")] == -180

    # Reverse item LUT preserves canonical primary items
    rev_map = dict(zip(irev_r, irev_j))
    assert rev_map[303] == _jid("minecraft:arrow")
    assert rev_map[373] == _jid("minecraft:minecart")
    assert rev_map[390] == _jid("minecraft:book")
    assert rev_map[323] == _jid("minecraft:stick")
    assert rev_map[423] == _jid("minecraft:filled_map")

    # All 16 light levels map to 16 distinct light_block_0..15 RIDs
    light_rids = {j2r[st["id"]] for st in blocks_json["minecraft:light"]["states"]}
    assert len(light_rids) == 16, f"Expected 16 distinct light_block RIDs, got {len(light_rids)}"

    summary = {
        "sha256": sha256,
        "bytes": len(on_disk),
        "java_states": len(j2r),
        "bedrock_rids": len(r2j),
        "java_items": len(ij2r),
        "bedrock_items_wire": ir_count,
        "custom_blocks_wire": cb_count,
        "stone_hits": len(stone_hits),
        "unmapped_items": len(unmapped_items),
        "oob_count": 0,
    }
    print(f"[Bedrock 2225 VERIFY PASS] {json.dumps(summary)}")
    return summary


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--java-reports", default=".cache/mc-26.3/generated/reports")
    ap.add_argument("--bedrock-data", default=".cache/bedrock-2225-data")
    ap.add_argument("--damage-feedback-only", action="store_true")
    ap.add_argument("--java-only", action="store_true")
    ap.add_argument("--check", action="store_true", help="Verify generated files match official reports without modifying files")
    ap.add_argument("--verify", action="store_true")
    args = ap.parse_args()

    if args.verify:
        verify_bedrock_2225(
            args.java_reports,
            args.bedrock_data,
            "tools/codegen/bedrock_skin_assets.json",
            "src/native/data/lw_bedrock_26_66_data.c",
        )
        return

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
