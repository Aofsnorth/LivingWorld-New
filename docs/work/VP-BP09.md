# VP-BP09 — Random Ticks Vanilla Parity Audit (`src/world/randomticks/**`)

**Agent:** BP09 (`VP-BP09`)  
**Owned paths:** `src/world/randomticks/**`, `docs/work/VP-BP09.md`  
**Vanilla Reference:** Java `26.3` (`.cache/mc-26.3/generated/reports/blocks.json`, `CropBlock`, `BeetrootBlock`, `StemBlock`, `SaplingBlock`, `LeavesBlock`, `SpreadingSnowyDirtBlock`, `IceBlock`, `SnowLayerBlock`, `ChangeOverTimeBlock`).

---

## 1. Audit Summary Across Required Subsystems

1. **Crop growth (`src/world/randomticks/growth_crops.goose:110-166, 367-443`) — MATCH (core crops & stems):**
   - `crop_growth_speed_dim` (`:110-154`) and `crop_growth_bound` (`:161-165`, `nextInt((int)(25.0F / f) + 1) == 0`) match `CropBlock.getGrowthSpeed` / `randomTick`.
   - `tick_crop_dim` (`:367-443`) matches `wheat`/`carrots`/`potatoes` (`max_age=7`), `beetroots` (`max_age=3`, `2/3` roll via `rand_int(3) == 0` early return), `effective_light_dim >= 9` (`getRawBrightness(pos, 0) >= 9`), and `melon_stem`/`pumpkin_stem` fruit spawning + farmland reversion.
   - *Note:* `torchflower_crop` and `pitcher_crop` exist in `blocks.json` and `is_farmland_maintaining_crop` (`:70-78`) but are not yet dispatched by `is_crop_name` (`helpers.goose:182-185`).
2. **Sapling growth (`src/world/randomticks/growth_crops.goose:234-335`, `helpers.goose:187-191`) — FIXED:**
   - All 9 non-bamboo `*_sapling` blocks in Java `26.3` (`acacia`, `birch`, `cherry`, `dark_oak`, `jungle`, `oak`, `pale_oak`, `poplar`, `spruce`) are mapped in `sapling_wood_blocks` (`:241-269`), with `stage=0 -> stage=1 -> tree` and `1/7` roll (`:320-335`).
   - **Discrepancy Fixed (`growth_crops.goose:14, 321`):** `tick_sapling_dim` previously checked `effective_light_dim(w, dim, x, y + 1, z) < 9` (ignoring `sky_darkness`, allowing saplings to grow in moonlight). Switched to `max_local_raw_brightness_dim(w, dim, x, y + 1, z) < 9` to match Vanilla `SaplingBlock.randomTick` (`getMaxLocalRawBrightness(pos.above()) >= 9`).
3. **Leaf decay (`src/world/randomticks/tick_helpers.goose:47-149`, `helpers.goose:203-277, 355-395`) — MATCH:**
   - Non-persistent leaves with `distance == 7` (`try_decay_leaf_dim`, `tick_helpers.goose:47-74`) verify no log within 6 blocks via `has_nearby_log_dim`, emit Vanilla `loot::eval_leaf_decay_loot` drops, and set `AIR`.
   - `notify_log_broken` (`tick_helpers.goose:80-131`) uses bounded SPFA-style relaxation (`MAX_LEAF_RELAX_OPS = 4096`) to converge `distance` (`1..7`) before random-tick decay.
4. **Grass / Mycelium spread (`src/world/randomticks/grass.goose:158-320`) — MATCH:**
   - `can_be_grass_above` (`:90-98`) handles void above `MAX_Y`, `snow[layers=1]`, full fluids (`is_full_fluid`), and `light_opacity >= 15`.
   - `max_local_raw_brightness_dim` (`:51-67`) applies `sky_darkness` in Overworld and `>= 9` gate (`:168-170`).
   - `tick_spreading_snowy_dirt_java_rng_dim` (`:158-186`) and `tick_spreading_snowy_dirt_world_in_chunk_dim` (`:190-274`) perform 4 deterministic `w.java_rng` spread attempts (`dx, dz in [-1..1]`, `dy in [-3..1]`) without short-circuiting.
5. **Ice / Snow melt & Water freeze (`src/world/randomticks/tick.goose:45-83`, `helpers.goose:173-180, 444-465`) — MATCH:**
   - Source `WATER` in Overworld cold biomes freezes to `ICE` when `block_light < 10`, air-like above is exposed to sky, and at least one horizontal neighbor is non-water (`tick.goose:45-68`).
   - `ICE` melts when `bl > 11 - opacity` (`>= 11`, `tick.goose:70-76`; `AIR` in Nether, `WATER` otherwise).
   - `SNOW` layers (`1..8`) melt when `bl > 11` (`>= 12`, `tick.goose:77-83`) and call `sync_snowy_dirt_dim`.
6. **Copper oxidation (`src/world/randomticks/growth.goose:218-313, 365-368`, `helpers.goose:467-519`) — CLEANED:**
   - Verified all 125 `copper`/`lightning_rod` block names in `.cache/mc-26.3/generated/reports/blocks.json`: all 15 weathering families (`copper_block`, `chiseled_copper`, `copper_bars`, `copper_bulb`, `copper_chain`, `copper_chest`, `copper_door`, `copper_golem_statue`, `copper_grate`, `copper_lantern`, `copper_trapdoor`, `cut_copper`, `cut_copper_slab`, `cut_copper_stairs`, `lightning_rod`) and all 5 non-weathering exclusions (`copper_ore`, `deepslate_copper_ore`, `raw_copper_block`, `copper_torch`, `copper_wall_torch`) + `waxed_*` immunity match `copper_oxidation_stage` (`helpers.goose:467-479`).
   - `tick_copper_oxidation_dim` + `copper_oxidation_chance_dim` (`growth.goose:253-313`) implement exact `64/1125` pre-roll, 4-block Manhattan scan, younger-neighbor abort, and `0.75` stage-0 modifier.
   - **Cleanup (`tick_helpers.goose:155`):** Removed dead unreferenced duplicate `try_oxidize_copper_dim` (0 callers across `src/` and `tests/`).

---

## 2. Verification

### Completed Static Verification
- `python tools/cli/check_deps.py` — **PASS** (`438` `.goose` files, `2344` internal edges, `0` layer/edition/lw.build violations, `0` import cycles).

### Pending Build & Test Verification (Not Run per WP-BP09 Rules)
Because `goose build`, `goose run`, and `server.jar` are prohibited in WP-BP09, the Prime Orchestrator should run:
1. `goose build` + `tests/test_bp4_bp5_crops.goose`
2. `tests/test_bp6_randomticks.goose` and `tests/test_area04_block_physics.goose`
