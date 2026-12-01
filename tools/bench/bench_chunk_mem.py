#!/usr/bin/env python3
"""Exact chunk memory layout & RSS calculator for LivingWorld-New (Goose packed structs).

Models current sparse-uniform storage (`src/world/chunk.goose`) vs proposed
paletted/bit-packed + split-light + pooled-biome storage, and compares against
Vanilla Java Edition 26.3 and Bedrock Dedicated Server (BDS 1.26.66) footprints
at 100 / 1,000 / 10,000 loaded chunks.
"""

from __future__ import annotations

import argparse
import json
from dataclasses import dataclass
from typing import Dict, List


# ---------------------------------------------------------------------------
# Goose Packed Struct Sizes (reference.md §8: zero inter-field padding)
# ---------------------------------------------------------------------------
SECTIONS = 24
SECTION_VOLUME = 4096
BIOME_CELLS_PER_SEC = 64
BIOME_COUNT = SECTIONS * BIOME_CELLS_PER_SEC  # 1536

# Current `src/world/chunk.goose` layout
CURRENT_CHUNK_HEADER_FIELDS = {
    "dim (i32)": 4,
    "cx (i32)": 4,
    "cz (i32)": 4,
    "dirty (bool)": 1,
    "generated (bool)": 1,
    "light_dirty (bool)": 1,
    "block_secs (i32[24])": 24 * 4,
    "light_secs (i32[24])": 24 * 4,
    "heightmap (i16[256])": 256 * 2,
    "motion_blocking (i16[256])": 256 * 2,
    "biomes (u8[1536])": BIOME_COUNT * 1,
}
CURRENT_CHUNK_HEADER_BYTES = sum(CURRENT_CHUNK_HEADER_FIELDS.values())  # 2,767 B
CURRENT_BLOCK_SEC_BYTES = SECTION_VOLUME * 2  # u16[4096] = 8,192 B
CURRENT_LIGHT_SEC_BYTES = SECTION_VOLUME * 1  # u8[4096]  = 4,096 B
DICT_OVERHEAD_PER_CHUNK = 32  # dictionary<i64, i64> slot (~17 B) @ ~55% load

# Target paletted/bit-packed + split-light + pooled-biome + counters layout
TARGET_CHUNK_HEADER_FIELDS = {
    "dim (i32)": 4,
    "cx (i32)": 4,
    "cz (i32)": 4,
    "flags (dirty+generated+light_dirty, 3x bool)": 3,
    "block_secs (i32[24], 2-bit tier + 29-bit slot)": 24 * 4,
    "sky_secs (i32[24], uniform nibble or pool slot)": 24 * 4,
    "blk_secs (i32[24], uniform nibble or pool slot)": 24 * 4,
    "biome_secs (i32[24], uniform u8 or pool slot)": 24 * 4,
    "non_air_cnt (u16[24])": 24 * 2,
    "fluid_cnt (u16[24])": 24 * 2,
    "tickable_cnt (u16[24])": 24 * 2,
    "non_empty_mask (u32)": 4,
    "tickable_mask (u32)": 4,
    "heightmap (i16[256])": 256 * 2,
    "motion_blocking (i16[256])": 256 * 2,
}
TARGET_CHUNK_HEADER_BYTES = sum(TARGET_CHUNK_HEADER_FIELDS.values())  # 1,575 B

# Target pooled section structs (packed)
TARGET_BLOCK_SEC4_BYTES = 1 + 16 * 2 + 256 * 8   # pal_len(u8) + pal(u16[16]) + data(u64[256]) = 2,081 B
TARGET_BLOCK_SEC8_BYTES = 1 + 256 * 2 + 4096 * 1  # pal_len_m1(u8) + pal(u16[256]) + data(u8[4096]) = 4,609 B
TARGET_BLOCK_SEC16_BYTES = SECTION_VOLUME * 2     # direct u16[4096] = 8,192 B
TARGET_LIGHT_NIBBLE_BYTES = SECTION_VOLUME // 2   # u8[2048] = 2,048 B
TARGET_BIOME_SEC_BYTES = BIOME_CELLS_PER_SEC      # u8[64] = 64 B


@dataclass(frozen=True)
class ChunkProfile:
    name: str
    non_uniform_block_secs: int
    tier4_secs: int
    tier8_secs: int
    tier16_secs: int
    current_light_secs: int
    target_sky_secs: int
    target_blk_secs: int
    target_mixed_biome_secs: int

    def current_bytes(self) -> int:
        return (
            CURRENT_CHUNK_HEADER_BYTES
            + DICT_OVERHEAD_PER_CHUNK
            + self.non_uniform_block_secs * CURRENT_BLOCK_SEC_BYTES
            + self.current_light_secs * CURRENT_LIGHT_SEC_BYTES
        )

    def target_bytes(self) -> int:
        assert self.tier4_secs + self.tier8_secs + self.tier16_secs == self.non_uniform_block_secs
        return (
            TARGET_CHUNK_HEADER_BYTES
            + DICT_OVERHEAD_PER_CHUNK
            + self.tier4_secs * TARGET_BLOCK_SEC4_BYTES
            + self.tier8_secs * TARGET_BLOCK_SEC8_BYTES
            + self.tier16_secs * TARGET_BLOCK_SEC16_BYTES
            + self.target_sky_secs * TARGET_LIGHT_NIBBLE_BYTES
            + self.target_blk_secs * TARGET_LIGHT_NIBBLE_BYTES
            + self.target_mixed_biome_secs * TARGET_BIOME_SEC_BYTES
        )


PROFILES: List[ChunkProfile] = [
    ChunkProfile("Superflat (Classic)", 1, 1, 0, 0, 2, 1, 0, 0),
    ChunkProfile("Overworld Ocean", 9, 8, 1, 0, 4, 4, 0, 1),
    ChunkProfile("Overworld Typical (Plains/Forest)", 10, 8, 2, 0, 5, 5, 1, 2),
    ChunkProfile("Overworld Dense (Mountain/Caves/Village)", 12, 8, 4, 0, 8, 7, 3, 4),
    ChunkProfile("Nether (Y=0..127)", 8, 6, 2, 0, 4, 0, 4, 2),
    ChunkProfile("End Main Island", 5, 5, 0, 0, 1, 0, 1, 0),
    ChunkProfile("Worst-Case Full (24/24 direct)", 24, 0, 0, 24, 24, 24, 24, 24),
]

# Reference baselines (typical Overworld loaded chunk RSS + idle server base)
# Base RSS in MiB, per-chunk RSS in KiB
BASELINES_MB = {
    "livingworld_current_idle_steel": {"base_mb": 6.0, "per_chunk_bytes": PROFILES[2].current_bytes()},
    "livingworld_current_active_steel": {"base_mb": 86.0, "per_chunk_bytes": PROFILES[2].current_bytes()},
    "livingworld_target_idle_steel": {"base_mb": 6.0, "per_chunk_bytes": PROFILES[2].target_bytes()},
    "bds_1_26_66_ref": {"base_mb": 150.0, "per_chunk_bytes": 65 * 1024},
    "vanilla_java_26_3_ref": {"base_mb": 420.0, "per_chunk_bytes": 190 * 1024},
}


def compute_report() -> Dict:
    profile_rows = []
    for p in PROFILES:
        cur = p.current_bytes()
        tgt = p.target_bytes()
        profile_rows.append(
            {
                "profile": p.name,
                "current_bytes": cur,
                "current_kib": round(cur / 1024.0, 2),
                "target_bytes": tgt,
                "target_kib": round(tgt / 1024.0, 2),
                "savings_bytes": cur - tgt,
                "reduction_factor": round(cur / tgt, 2),
            }
        )

    rss_table = {}
    for count in (100, 1000, 10000):
        rss_table[str(count)] = {}
        for name, cfg in BASELINES_MB.items():
            total_mb = cfg["base_mb"] + (count * cfg["per_chunk_bytes"]) / (1024.0 * 1024.0)
            rss_table[str(count)][name] = round(total_mb, 1)

    return {
        "struct_sizes": {
            "current_chunk_header_bytes": CURRENT_CHUNK_HEADER_BYTES,
            "current_block_section_bytes": CURRENT_BLOCK_SEC_BYTES,
            "current_light_section_bytes": CURRENT_LIGHT_SEC_BYTES,
            "target_chunk_header_bytes": TARGET_CHUNK_HEADER_BYTES,
            "target_block_sec4_bytes": TARGET_BLOCK_SEC4_BYTES,
            "target_block_sec8_bytes": TARGET_BLOCK_SEC8_BYTES,
            "target_block_sec16_bytes": TARGET_BLOCK_SEC16_BYTES,
            "target_light_nibble_bytes": TARGET_LIGHT_NIBBLE_BYTES,
            "target_biome_sec_bytes": TARGET_BIOME_SEC_BYTES,
            "dict_overhead_bytes": DICT_OVERHEAD_PER_CHUNK,
        },
        "profiles": profile_rows,
        "rss_mb_by_chunk_count": rss_table,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="LivingWorld-New chunk memory layout calculator")
    parser.add_argument("--json", action="store_true", help="Emit JSON output")
    args = parser.parse_args()

    rep = compute_report()
    if args.json:
        print(json.dumps(rep, indent=2))
        return

    ss = rep["struct_sizes"]
    print("=== Goose Packed Struct Sizes ===")
    print(f"Current Chunk header : {ss['current_chunk_header_bytes']:,} B")
    print(f"Current BlockSection : {ss['current_block_section_bytes']:,} B (u16[4096])")
    print(f"Current LightSection : {ss['current_light_section_bytes']:,} B (u8[4096])")
    print(f"Target  Chunk header : {ss['target_chunk_header_bytes']:,} B (incl. counters + masks + split light + biome tags)")
    print(f"Target  BlockSec4    : {ss['target_block_sec4_bytes']:,} B (<=16 states, 4-bit)")
    print(f"Target  BlockSec8    : {ss['target_block_sec8_bytes']:,} B (<=256 states, 8-bit)")
    print(f"Target  BlockSec16   : {ss['target_block_sec16_bytes']:,} B (>256 states, direct)")
    print(f"Target  LightNibble  : {ss['target_light_nibble_bytes']:,} B (sky or block, 4-bit)")
    print(f"Target  BiomeSec     : {ss['target_biome_sec_bytes']:,} B (u8[64])")
    print()
    print("=== Per-Chunk Footprint by Profile ===")
    for r in rep["profiles"]:
        print(
            f"{r['profile']:42s} | cur {r['current_kib']:6.2f} KiB ({r['current_bytes']:7,d} B) "
            f"-> tgt {r['target_kib']:6.2f} KiB ({r['target_bytes']:7,d} B) | {r['reduction_factor']:.2f}x"
        )
    print()
    print("=== Projected RSS (MiB) at 100 / 1,000 / 10,000 Loaded Overworld Chunks ===")
    for cnt, vals in rep["rss_mb_by_chunk_count"].items():
        print(f"  {int(cnt):5,d} chunks: " + ", ".join(f"{k}={v:.1f} MiB" for k, v in vals.items()))


if __name__ == "__main__":
    main()
