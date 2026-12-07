# VP-WS05: Chunk Access & Section Compaction Audit

- **Agent:** WS05 (`sub_28`)
- **Date:** 2026-12-06
- **Owned paths:** `src/world/chunk_access.goose`, `src/world/chunk_compact.goose`, `docs/work/VP-WS05.md`
- **Target parity:** Vanilla Java Edition `26.3` (Protocol `777`, DataVersion `5023`)
- **Build/test status:** Pending (`goose build` / `goose run` / `server.jar` disallowed in this WP)

## 1. Findings & Fixes Applied

### 1.1 Per-Dimension Y Bounds & Isolation (`src/world/chunk_access.goose`)
- **Finding:** `get_block` (`chunk_access.goose:342`) and `set_block` (`chunk_access.goose:599`) previously checked only the fixed 24-section storage range `MIN_Y..MAX_Y` (`-64..319`), ignoring `c.dim`. Nether (`dim == -1`) and End (`dim == 1`) chunks could read/write blocks in sections `0..3` (`Y = -64..-1`) and `20..23` (`Y = 256..319`).
- **Fix:** Added `dim_min_y(dim)`, `dim_max_y(dim)`, and `in_bounds_dim(dim, lx, y, lz)` (`chunk_access.goose:324-340`) enforcing Vanilla Java `DimensionType` build ranges: Overworld `-64..319`, Nether `0..255` (`logical_height = 128`, roof buildable up to `255` matching existing `test_vanilla_parity.goose:1051-1511` Nether roof tests), End `0..255`. Routed both `get_block` (`chunk_access.goose:342-345`) and `set_block` (`chunk_access.goose:599-600`) through `in_bounds_dim(c.dim, lx, y, lz)`.

### 1.2 Heightmap Empty-Column Sentinel & Horizontal/Section Bounds (`src/world/chunk_access.goose`)
- **Finding:** `scan_down_world_surface` (`chunk_access.goose:363,427`) and `scan_down_motion_blocking` (`chunk_access.goose:430,494`) returned `MIN_Y - 1` (`-65`) on empty columns or `start_y < MIN_Y`, whereas `recompute_column_from_sec` (`chunk_access.goose:501-502,594-595`), `Chunk` defaults (`chunk_sections.goose:104-105`), and `test_w13_bl01_heightmap_cache.goose:16,27` all use `MIN_Y` (`-64`). Breaking the last block in a column via `set_block` therefore left `c.heightmap[hidx]` / `c.motion_blocking[hidx]` at `-65`, diverging from `force_recompute_heightmap`. Additionally, `scan_down_world_surface`, `scan_down_motion_blocking`, and `recompute_column_from_sec` did not guard out-of-range `lx`/`lz` (`[0..15]`), and `recompute_column_from_sec` did not clamp `highest_sec >= SECTIONS`.
- **Fix:**
  - Updated `scan_down_world_surface` (`chunk_access.goose:364,427`) and `scan_down_motion_blocking` (`chunk_access.goose:431,494`) to guard `lx`/`lz` in `[0..15]` and return `MIN_Y` (`-64`) when no matching block exists.
  - Added `lx`/`lz` bounds guard and `sec >= SECTIONS` clamping (`sec = SECTIONS - 1`) in `recompute_column_from_sec` (`chunk_access.goose:498,512`).

### 1.3 Uniform Section Counter Reconciliation (`src/world/chunk_compact.goose`)
- **Finding:** `compact_block_sections` (`chunk_compact.goose:15`) skipped already-uniform sections (`if tag < 0 { continue; }`) without refreshing `non_air_cnt`, `fluid_cnt`, `tickable_cnt`, `non_empty_mask`, and `tickable_mask`. Any caller that assigned a uniform tag directly (e.g. `c.block_secs[s] = encode_uniform_block(...)`) could retain stale section counters after compaction.
- **Fix:** Updated the `tag < 0` branch (`chunk_compact.goose:15-18`) to call `set_section_counters_uniform(c, s, decode_uniform_block(tag))` in O(1) before continuing.

### 1.4 Non-Mutating Validation on Truncated Flat Block Loads (`src/world/chunk_compact.goose`)
- **Finding:** `load_from_flat_blocks` (`chunk_compact.goose:228-230`) invoked `clear_blocks(c)` *before* checking `if flat.len < CHUNK_VOLUME`, wiping existing chunk block sections when passed a truncated slice (inconsistent with `load_from_flat_biomes` at `chunk_compact.goose:306`).
- **Fix:** Moved `if flat.len < CHUNK_VOLUME { return; }` ahead of `clear_blocks(c)` (`chunk_compact.goose:229-230`).

### 1.5 Dimension-Aware Out-of-Range Sky Light Fallback (`src/world/chunk_compact.goose`)
- **Finding:** `is_section_uniform_sky` (`chunk_compact.goose:161`) and `is_section_uniform_light` (`chunk_compact.goose:178`) returned sky light `15` (`0xF0`) for *all* out-of-range sections (`sec < 0 || sec >= SECTIONS`), even below the world (`sec < 0`) and in skylight-less dimensions (`c.dim != 0`, i.e., Nether and End).
- **Fix:** Returned sky `0` (`0x00`) when `c.dim != 0 || sec < 0`, reserving `15` (`0xF0`) strictly for Overworld above-world sections (`c.dim == 0 && sec >= SECTIONS`) (`chunk_compact.goose:162-165,179-182`).

## 2. Verified Invariants & Non-Owned Architectural Notes

- **Palette Promotion & Compaction (`chunk_access.goose:14-123`, `chunk_compact.goose:8-90`):** Verified 4-bit (16-entry) -> 8-bit (256-entry) -> 16-bit (direct) promotion, 512-slot linear-probe hash table (load factor `<= 0.5`), in-place Tier 4/8 repacking, and demotion to uniform `0`-byte tags with pool freelist release.
- **Light & Biome Compaction (`chunk_compact.goose:95-150`, `chunk_access.goose:129-325`):** Verified even/odd 4-bit nibble packing, independent sky/block light uniform compaction, 3D 4x4x4 biome indexing (`biome_index` matches `biome_index_cell` across `0..1535`), and `non_air_count` aggregation.
- **Non-Owned Cross-Module Notes:**
  - `dimension.goose:44` and `java_dim_y_in_bounds` (`play_actions.goose:154`) treat Nether `max_y` as `127` (logical/placement ceiling), whereas Vanilla Java `DimensionType` has Nether `height = 256` (`0..255`, `logical_height = 128`) and `test_vanilla_parity.goose:1051-1511` writes Nether blocks at `Y = 139..143`. Keeping `chunk_access.goose` at `0..255` preserves both Vanilla storage parity and existing tests while isolating `Y < 0` and `Y > 255`.
  - Low-level `_idx` mutators (`set_block_idx`, `get_block_idx`, `set_*_light_idx`) intentionally operate across the raw 24-section storage `[0..CHUNK_VOLUME - 1]` for worldgen/persistence/lighting performance; callers must validate coordinates before computing `block_index`.

## 3. Verification Needs (Prime Orchestrator Pass)

1. Run `goose build` and existing test suites (`tests/test_world.goose`, `tests/test_w13_bl01_heightmap_cache.goose`, `tests/test_vanilla_parity.goose`).
2. Add/run targeted unit assertions covering:
   - `get_block`/`set_block` rejecting `Y = -1` and `Y = 256` on Nether (`dim = -1`) and End (`dim = 1`) chunks while allowing `0..255` (and `-64..319` on Overworld).
   - Clearing the sole block in a column via `set_block(..., AIR)` yields `surface_y == MIN_Y` and `motion_blocking_y == MIN_Y`, matching `force_recompute_heightmap`.
   - `compact_block_sections` reconciles `non_air_cnt`/`non_empty_mask` on manually tagged uniform sections.
   - `load_from_flat_blocks` with `flat.len < CHUNK_VOLUME` preserves existing blocks in `Chunk`.
   - `is_section_uniform_sky`/`is_section_uniform_light` return `0` for `sec < 0` and for Nether/End OOB sections.
