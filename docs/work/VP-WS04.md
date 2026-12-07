# VP-WS04: Skylight & Blocklight BFS Engine Parity Audit

**Owned paths:** `src/world/light.goose`, `src/world/light/core.goose`, `src/world/light/single.goose`, `src/world/light/recompute_3x3.goose`, `src/world/light/incremental.goose`, `docs/work/VP-WS04.md`  
**Read-only references:** `src/world/world/lighting.goose`, `src/world/world/support_predicates.goose`, `src/world/chunk_access.goose`, `src/world/chunk_compact.goose`, `src/world/chunk_sections.goose`, `src/gameplay/blocks.goose`, `src/native/data/lw_block_table_26_3.c`  
**Scope:** Vanilla Java 26.3 sky/block light BFS propagation (`0..15`), vertical skylight zero-attenuation in air (`sky == 15` moving down), water/leaves/tinted_glass/lava opacity, light emission updates on place/break, and 3x3 cross-chunk boundary propagation.

---

## 1. Audit Findings (`file:line`)

### 1.1 Facade & Core Utilities (`src/world/light.goose`, `src/world/light/core.goose`)
- **Facade (`src/world/light.goose:1-11`) — PASS:** World-layer facade with zero protocol imports; re-exports `core`, `single`, `recompute_3x3`, and `incremental`.
- **Direction table & attenuation (`src/world/light/core.goose:26-40`) — PASS:** 6-neighbor offsets (`DIR_EAST=0..DIR_NORTH=5`), `step_loss(opacity)` returns `max(1, opacity)` ensuring all non-direct-skylight steps decay by at least `1`.
- **3x3 neighborhood slot mapping (`src/world/light/core.goose:98-118`) — PASS:** `nb_resolve_slot` maps local `[-16..31] x [-16..31]` to `(slot = gx*3 + gz, chunk_idx, lx, lz)` matching `world/lighting.goose:34,76` (`(dx+1)*3 + (dz+1)`). Fast-path `(rx | rz) >= 0 && (rx | rz) < 16` rejects negatives via sign bit and `>= 16`.
- **Cross-dimension guard in `verify_border_integrity` (`src/world/light/core.goose:63-75`) — FIXED:** Checked bounds on cardinal neighbor slots `grid[7/1/5/3]` without verifying `chunks[nb].dim == chunks[ci].dim`.
- **Advisory observations (unchanged contracts):**
  - `verify_border_pair` (`src/world/light/core.goose:43-61`) only checks `<= 15`, which is vacuously true for 4-bit nibbles from `chunk::get_*_light_idx` (`chunk_access.goose:144-157`).
  - `light_fingerprint` (`src/world/light/core.goose:77-95`) hashes compacted uniform sections differently from uncompacted dense sections holding the same constant byte, which can yield a benign false-positive `changed == true` on the first compaction pass.

### 1.2 Incremental Darkness-BFS & Propagation-BFS (`src/world/light/incremental.goose`)
- **CRITICAL — Stale boundary nodes caused ghost skylight & blocklight (`src/world/light/incremental.goose:74-84, 124-149, 185-194, 278-303`) — FIXED:**
  - During darkness BFS, a neighbor with `nl >= cur.level` is pushed into `g_blk_q` / `g_sky_q` as a re-propagation border. However, a *later* node in `g_rem_q` can legitimately clear that same cell to `0`:
    - **Skylight (pure air):** Plugging a 1-block hole in a sealed stone roof pops horizontal neighbor `(x+1, y-1, z, 14)` (`d=0`) *before* vertical direct-sky `(x, y-2, z, 15)` (`d=3`), queuing `(x+1, y-2, z, 14)` into `g_sky_q` before `(x, y-2, z, 15)` clears it to `0`. Because propagation BFS never checked the live light level at `cur`, it re-flooded the sealed room with ghost skylight up to **level 13**.
    - **Blocklight (`opacity >= 2`):** Breaking a torch (`em=14`) adjacent to an `opacity=2` slab (`nl=12`) queues a diagonal air cell (`nl=12`) before the `nl=13` air path clears it to `0`, re-flooding ghost blocklight up to **level 11**.
  - Verified via Python differential simulator against an exact fixed-point Vanilla light solver: unpatched logic failed `20/2000` blocklight and `80/2000` skylight random edits (`10x10x10`) and `10/2000` blocklight and `58/2000` skylight (`8x8x8`).
- **HIGH — Semi-transparent cells at `y == MAX_Y` lost world-top skylight (`src/world/light/incremental.goose:186-196`) — FIXED:**
  - Placing an opaque block at `(x, MAX_Y, z)` (`old_sl=15`) adjacent to a semi-transparent block (`0 < op < 15`, e.g., water/leaves/slab) at `(nx, MAX_Y, nz)` cleared the neighbor (`nl < 15`), and because no cell exists at `MAX_Y + 1`, the implicit `sky=15` source above the world top was never re-seeded (reproduced `2/2000` random edits in `8x8x8` differential fuzzing).
- **MEDIUM — Missing `dim` guard on 3x3 neighbor lookups (`src/world/light/incremental.goose:31,70,92,116,135,181,220,270,289,310`) — FIXED:**
  - Unlike `recompute_3x3.goose:19,36,267,395,418`, `relight_block_change_3x3` did not verify `cs[nci].dim == center_dim`.
- **Place/break emission & vertical direct-sky restore (`src/world/light/incremental.goose:38-44, 89-122, 228-263`) — PASS:**
  - Short-circuits when `old_op == new_op && old_em == new_em`.
  - Surviving emitters cleared during darkness BFS (including opaque emitters like `magma_block` / `crying_obsidian` / lit `furnace` and `em=1` blocks) are collected in `g_emit_q` and re-seeded; opaque target blocks block external inflow (`op >= 15`) while preserving self-emission (`new_em > 0`).
  - Vertical `sky == 15` downward propagation incurs `0` loss only when `d == 3 && cur.level == 15 && op == 0`; `sky < 15` decays by `1` per air step (matching Vanilla Java 1.14+/26.3 `SkyLightEngine` and `tests/test_vanilla_parity.goose:4131,4144-4152`).
  - Wiring confirmed in read-only `src/world/world/support_predicates.goose:189-192` and `src/world/world/lighting.goose:71-105`.

### 1.3 Full 3x3 & Single-Chunk Recomputation (`src/world/light/recompute_3x3.goose`, `src/world/light/single.goose`)
- **HIGH — Stale `heightmap` truncated skylight BFS seeding in `recompute_3x3` (`src/world/light/recompute_3x3.goose:63-78, 131, 150, 169, 193-255`) — FIXED:**
  - `chunk::try_set_block_idx` (`src/world/chunk_access.goose:59,93,119,128`) only sets `hm_dirty_cols` lazily without updating `heightmap`. While `recompute_3x3` extended the vertical column pass up to `col_start_sec = max(highest_op_sec, scan_top_sec)`, both center BFS seeding (`:131, 150, 169`) and 4-cardinal neighbor border seeding (`:194-254`) still clamped to stale `scan_top` / `scan_top_sec`, leaving unlit `sky=0` columns under overhangs placed above `heightmap`.
  - Neighbor sections with non-15 skylight above center's `highest_op_sec` were also not scanned into `col_start_sec`.
- **HIGH — Stale `heightmap` truncated skylight BFS seeding in `single.goose` (`src/world/light/single.goose:16-21, 39`) — FIXED:**
  - `compute_skylight` clamped BFS seeding solely to `max_surface + 1` from `c.heightmap`. Calling `recompute_all(c)` after `chunk::set_block` without `chunk::recompute_heightmap(c)` left `seed_top = -63`, casting an unlit `sky=0` pillar beneath floating blocks instead of flooding horizontal skylight (`14`).
- **Dimension gating (`src/world/light/single.goose:125-134`, `recompute_3x3.goose:26-28`) — PASS:** Overworld (`dim == 0`) runs skylight; Nether (`-1`) and End (`1`) clear skylight to `0`.
- **Architectural note (`recompute_3x3.goose:287-380`):** Clearing center chunk light and re-seeding from neighbor borders assumes neighbor borders are already consistent (valid for initial chunk generation/load). Single-block removals must continue routing through `relight_block_change_3x3` darkness BFS so old neighbor light does not feed back into center.

### 1.4 Out-of-Scope Block Opacity / Emission Audit (`src/native/data/lw_block_table_26_3.c`, `src/gameplay/blocks.goose`)
*Read-only inspection (outside VP-WS04 owned paths; not modified):*

| Block | Current (`op`, `em`) | Vanilla Java 26.3 | Status |
|---|---|---|---|
| `minecraft:water` (def `89`), `bubble_column` (`18651`) | `op=1, em=0` | `op=1, em=0` | PASS |
| All 14 `*_leaves` (`oak_leaves` `294`, etc.), `ice`, `frosted_ice`, `cobweb`, `slime_block`, `honey_block`, `mangrove_roots` | `op=1, em=0` | `op=1, em=0` | PASS |
| `minecraft:tinted_glass` (`30518`) | `op=15, em=0` | `op=15, em=0` | PASS |
| `minecraft:lava` (`105`) | `op=0, em=15` | `op=1, em=15` (`LiquidBlock` does not propagate skylight down) | OUT-OF-SCOPE GAP |
| `minecraft:kelp`, `kelp_plant`, `seagrass`, `tall_seagrass` | `op=0, em=0` | `op=1, em=0` (always waterlogged) | OUT-OF-SCOPE GAP |
| 198 non-double `*_slab` & `*_stairs` (`lw_block_table_26_3.c`, minus concrete/wool/poplar overrides in `blocks.goose:373-384`) | `op=2` (isotropic) | `op=0` dry / `1` waterlogged + directional face occlusion (`useShapeForLightOcclusion`) | OUT-OF-SCOPE GAP |
| `glowstone` (`8686`), `sea_lantern` (`14739`), `jack_o_lantern` (`8693`) | `op=0, em=15` | `op=15, em=15` (full opaque solid emitters) | OUT-OF-SCOPE GAP |
| `copper_grate` (`32878`) | `op=15, em=0` | `op=0, em=0` | OUT-OF-SCOPE GAP |
| `lava_cauldron` (`11198`), `end_portal` (`11202`), `end_gateway` (`16797`), `copper_lantern` (`24205`), `firefly_bush` (`35722`) | `em=0` | `em=15` (first 4), `em=2` (`firefly_bush`) | OUT-OF-SCOPE GAP |

*(Note: Directional face occlusion for partial blocks such as slabs, stairs, snow layers, and pistons is not modeled anywhere in the scalar `light_opacity` table or `src/world/light*`.)*

---

## 2. Fixes Made

1. **`src/world/light/incremental.goose`**
   - Added `center_dim = cs[center_idx].dim` and enforced `cs[nci].dim == center_dim` (and `cs[gidx].dim == center_dim` on compaction) across all 3x3 neighbor lookups.
   - Added live light-level checks (`get_block_light_idx(...) != cur.level` and `get_sky_light_idx(...) != cur.level`) at the head of both propagation BFS loops to drop stale boundary entries cleared later in the darkness BFS (eliminating ghost sky and block light).
   - Reused `g_emit_q` in the skylight darkness BFS to re-seed any cleared non-opaque `ny == chunk::MAX_Y` cells to `(15 as u8) - top_op` from the implicit `sky=15` sky above world top.
2. **`src/world/light/recompute_3x3.goose`**
   - Hoisted `has_w/has_e/has_n/has_s` and extended `highest_op_sec` to also check cardinal neighbor sections via `chunk::is_section_uniform_sky` (`!suni || usky < 15`).
   - Changed center exposure-edge skylight seeding to bound against `col_start_y` instead of potentially stale `scan_top`, and introduced `border_top` / `border_top_sec` (using `col_start_y` when `col_start_sec > scan_top_sec` or any center/cardinal heightmap is dirty via `chunk::is_heightmap_dirty`).
   - Switched cardinal neighbor skylight skip checks from `is_section_uniform_light` to `is_section_uniform_sky` so uniform-dark sky sections with active blocklight are still skipped.
3. **`src/world/light/single.goose`**
   - Extended `compute_skylight` `seed_top` calculation with a top-down `is_section_uniform_block` scan so stale `heightmap` entries after `chunk::set_block` never skip horizontal skylight BFS seeding.
4. **`src/world/light/core.goose`**
   - Added `chunks[nb].dim == cdim` checks in `verify_border_integrity`.

---

## 3. Verification Needs

- **Not run here (per mission rules):** `goose build`, `goose run`, and `server.jar` were NOT executed.
- **Offline algorithmic verification completed:** Python differential fuzzer against an exact fixed-point Vanilla 26.3 light solver verified **0 / 10,000** blocklight and **0 / 10,000** skylight mismatches on randomized edits (including `opacity` `0, 1, 2, 3, 5, 15`, `emission` `0..15`, opaque emitters, and `y == MAX_Y` semi-transparent blocks) after applying the live-level and `MAX_Y` re-seed fixes.
- **Recommended integration tests in verification phase:**
  - Run existing suites: `tests/test_area12_ws3_light.goose`, `tests/test_world.goose` (`test_lighting_3x3_and_bfs`), and `tests/test_vanilla_parity.goose` (FB-1 skylight check).
  - Add regression cases for: (a) plugging a 1-block skylight hole in a sealed roof yields `sky == 0` below (no level-13 ghost skylight), (b) breaking a torch next to an `opacity == 2` block leaves `blk == 0` (no level-11 ghost blocklight), (c) placing stone next to water/leaves at `y == MAX_Y` preserves `sky == 14` in the neighbor, (d) `recompute_all` / `recompute_3x3` with a dirty/stale heightmap floods horizontal skylight beneath a floating block.
  - Follow-up WP recommended for out-of-scope block light LUT entries (`src/native/data/lw_block_table_26_3.c` / `tools/codegen/gen_registries.py` / `src/gameplay/blocks.goose`) listed in Section 1.4.
