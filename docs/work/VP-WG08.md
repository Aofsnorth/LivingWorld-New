# VP-WG08 — Chunk & Chunk Sections Vanilla Parity Audit

- **Agent**: WG08 (`VP-WG08`)
- **Owned Paths**: `src/world/chunk.goose`, `src/world/chunk_sections.goose`, `docs/work/VP-WG08.md`
- **Build / Runtime Execution**: Not executed per mission rules (no `goose build`, `goose run`, or `server.jar`).

## 1. Audit Summary

| Area | Status | Key Evidence |
|---|---|---|
| Facade Isolation (`chunk.goose`) | Pass | `src/world/chunk.goose:1-9` — world-layer facade re-exporting `world.chunk_sections`, `world.chunk_compact`, `world.chunk_access` with zero `src/protocol/*` imports. |
| Y-Range (`-64..319`) | Pass (Overworld) / Noted (Nether/End) | `src/world/chunk_sections.goose:15-21` — `MIN_Y = -64`, `MAX_Y = 319`, `HEIGHT = 384`, `SECTIONS = 24`, `SECTION_VOLUME = 4096`, `CHUNK_VOLUME = 98304`, `BIOME_COUNT = 1536`. Fixed 24-section storage is used across all `dim` values (`src/world/chunk_sections.goose:90`). |
| Palette Encoding & Tagging | Fixed (bounds guards) | `src/world/chunk_sections.goose:25-54,177-214,277-345,542-563` — negative uniform tags (`-state - 1` covers all `u16` states `0..65535`), 3-tier pool tags (`BLOCK_TIER_4/8/16` in bits `[30:29]`, slot in `[28:0]`), packed byte sizes (`CHUNK_HEADER_BYTES = 2125` verified exact). Added `pal_len` bounds asserts in `pack_idxs_into_sec4` and `pack_idxs_into_sec8`. |
| Heightmaps (`WORLD_SURFACE`, `MOTION_BLOCKING`) | Fixed (no-op guard) + Cross-file Parity Gap | `src/world/chunk_sections.goose:104-172,520-530` — added no-op guard in `set_section_uniform_block` so redundant uniform writes do not dirty all 256 columns or bump `hm_version`. **Cross-file parity gap**: empty-column sentinel is `-64` (`MIN_Y`) instead of `-65` (`MIN_Y - 1`), see § 2.3. |
| Section Non-Air / Fluid / Tickable Counts | Pass | `src/world/chunk_sections.goose:99-103,216-275` — `non_air_cnt` (`!blocks::is_air_like`), `fluid_cnt` (`blocks::is_fluid`), `tickable_cnt` (`is_block_tickable`), and bitmasks (`non_empty_mask`, `tickable_mask`) stay in O(1) lockstep with uniform and delta updates and match `src/protocol/java_packets/chunks.goose:159-177`. |

## 2. Detailed Findings

### 2.1 Y-Range (`-64..319`)
- `src/world/chunk_sections.goose:15-21` defines `MIN_Y = -64`, `MAX_Y = 319`, `HEIGHT = 384`, `SECTIONS = 24`, `SECTION_VOLUME = 4096`, `CHUNK_VOLUME = 98304`, and `BIOME_COUNT = 1536` (`24 * 4 * 4 * 4`). This matches Vanilla 26.3 Overworld section geometry (`16x16x384`, 24 sections).
- `struct Chunk` (`src/world/chunk_sections.goose:89-111`) fixes 24 section slots regardless of `dim`. Nether and End in Vanilla 26.3 span `0..255` (16 sections); dimension-specific vertical limits are enforced by dimension/worldgen/protocol layers rather than `Chunk` storage.

### 2.2 Palette Encoding & Section Pools
- Uniform block tags (`src/world/chunk_sections.goose:189-195`) encode `state: u16` as `-(state as i32) - 1` (`-1` = all `AIR`, `-65536` = state `65535`), remaining strictly negative and disjoint from pool tags.
- Pool tags (`src/world/chunk_sections.goose:25-29,177-187`) pack `tier` (`0=4b`, `1=8b`, `2=16b`) in bits `[30:29]` and `slot` in bits `[28:0]`, keeping all valid tags non-negative.
- Uniform sky (`encode_uniform_sky`/`decode_uniform_sky`, lines `197-203`), block light (`205-211`), and biome (`213-219`, XOR `BIOME_PLAINS = 41`) tags round-trip cleanly with `-1` defaults (`sky=15`, `blk=0`, `biome=41`).
- Struct packed byte constants (`src/world/chunk_sections.goose:32-37`: `CHUNK_HEADER_BYTES = 2125`, `BLOCK_SEC4_BYTES = 2081`, `BLOCK_SEC8_BYTES = 4609`, `BLOCK_SEC16_BYTES = 8192`, `LIGHT_NIBBLE_BYTES = 2048`, `BIOME_SEC_BYTES = 64`) match the exact packed field sums.
- **Discrepancy fixed**: `pack_idxs_into_sec4` (`src/world/chunk_sections.goose:542-555`) lacked a `pal_len` bounds check before indexing `pal: u16[16]`, and `pack_idxs_into_sec8` (`src/world/chunk_sections.goose:557-563`) lacked a `pal_len` bounds check before `(pal_len - 1) as u8` (where `pal_len == 0` would underflow to `255`, encoding 256 palette entries) and indexing `pal: u16[256]`.

### 2.3 Heightmaps (`WORLD_SURFACE`, `MOTION_BLOCKING`, `skylight_hm`)
- **Discrepancy fixed**: `set_section_uniform_block` (`src/world/chunk_sections.goose:520-530`) unconditionally called `mark_all_heightmap_dirty(c)` even when `c.block_secs[sec]` already held the exact same uniform tag, causing spurious 256-column dirtying and `hm_version` increments (inconsistent with `try_set_block_idx` no-op behavior). Added an early-return no-op check (and matching check in `set_section_uniform_biome`, lines `532-540`).
- **Cross-file Vanilla parity gap (not modified — outside WG08 owned paths)**:
  - `src/world/chunk_sections.goose:104-106` initializes `heightmap`, `motion_blocking`, and `skylight_hm` to `-64` (`MIN_Y`) with `hm_dirty_any = false`.
  - In `src/protocol/java_packets/chunks.goose:44`, Java 26.3 9-bit heightmap wire encoding computes `v = heights[z * 16 + x] + 1 + 64`. A value of `-64` encodes as `v = 1` (indistinguishable from a column whose highest block is at `Y = -64`), whereas Vanilla 26.3 encodes an empty column as `v = 0` (`MIN_Y - 1 = -65`).
  - Furthermore, `src/world/chunk_access.goose:350,413,417,479` (`scan_down_world_surface` / `scan_down_motion_blocking`) already returns `MIN_Y - 1` (`-65`) when breaking the last block in a column, while `recompute_column_from_sec` (`src/world/chunk_access.goose:486-492`) and `tests/test_w13_bl01_heightmap_cache.goose:18,30` expect `MIN_Y` (`-64`) for empty columns.
  - Changing `chunk_sections.goose:104-106` to `-65` without coordinated updates to `src/world/chunk_access.goose` and `tests/test_w13_bl01_heightmap_cache.goose` would break `assert_exact_heightmap_parity`. Requires a coordinated multi-file fix.
  - Note: `Chunk` tracks `WORLD_SURFACE` and `MOTION_BLOCKING` (plus `skylight_hm`), omitting `OCEAN_FLOOR` and `MOTION_BLOCKING_NO_LEAVES` (acceptable for Protocol 777 clientbound chunk packets, which currently emit types `1` and `4` in `src/protocol/java_packets/chunks.goose:143-144`).

### 2.4 Section Non-Air, Fluid, and Tickable Counts
- `src/world/chunk_sections.goose:99-103,227-275`: `non_air_cnt[24]`, `fluid_cnt[24]`, `tickable_cnt[24]`, `non_empty_mask`, and `tickable_mask` use `!blocks::is_air_like(state)`, `blocks::is_fluid(state)`, and `is_block_tickable(state)`.
- `blocks::is_air_like` checks `FLAG_AIR_LIKE` (`src/gameplay/blocks.goose:348`) and `blocks::is_fluid` checks `FLAG_FLUID` (`src/gameplay/blocks.goose:349`), matching Vanilla `LevelChunkSection` non-empty block and fluid counting semantics and matching the Java chunk encoder (`src/protocol/java_packets/chunks.goose:159-177`).
- `update_section_counters_delta` clamps increments/decrements to `[0, 4096]` and clears the corresponding `non_empty_mask` / `tickable_mask` bit when counts reach `0`.

## 3. Fixes Applied

- `src/world/chunk_sections.goose:520-540`: Added no-op early returns in `set_section_uniform_block` and `set_section_uniform_biome` when the target uniform tag already matches `c.block_secs[sec]` / `c.biome_secs[sec]`, preventing redundant heightmap dirtying and `hm_version` bumps.
- `src/world/chunk_sections.goose:542-563`: Added `assert(pal_len >= 1 && pal_len <= 16)` in `pack_idxs_into_sec4` and `assert(pal_len >= 1 && pal_len <= 256)` in `pack_idxs_into_sec8` to guard palette array bounds and prevent `pal_len_m1` underflow.

## 4. Verification Needs

When build/test execution is enabled (coordinator / integration gate):
1. Run `tests/test_world.goose` and `tests/test_w13_bl01_heightmap_cache.goose` to verify `set_section_uniform_block` no-op behavior and `pack_idxs_into_sec4`/`pack_idxs_into_sec8` assertions across compaction and flat-load paths.
2. Coordinate a follow-up PR across `src/world/chunk_sections.goose`, `src/world/chunk_access.goose`, `src/world/light/single.goose`, and `tests/test_w13_bl01_heightmap_cache.goose` to unify the empty-column heightmap sentinel to `MIN_Y - 1` (`-65`) so empty columns encode as `0` on the Java 26.3 wire (`v = -65 + 1 + 64 = 0`).
