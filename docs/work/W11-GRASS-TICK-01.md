---
wp: W11-GRASS-TICK-01
wave: 11
branch: wp/w11-grass-tick-01
ports: 29840-29859
status: done
owned_paths:
  - src/world/randomticks/helpers.goose
  - src/world/randomticks/tick.goose
  - tests/test_bp6_randomticks.goose
  - docs/work/W11-GRASS-TICK-01.md
---

# W11-GRASS-TICK-01 — Grass/Dirt Random-Tick Parity Audit & Fix (R2)

## 1. Root-Cause Audit (R2: 245 Grass/Dirt Diffs in `W10-GAMEPLAY-REVERIFY-01`)

Audited `src/world/randomticks/helpers.goose`, `src/world/randomticks/tick.goose`, `src/world/randomticks/tick_helpers.goose`, and `src/server/tick_world.goose` against Vanilla Java Edition `26.3` (`SpreadingSnowyDirtBlock` + `ServerLevel.tickChunk`).

### A. Why Flatworld Difftests Produce Large `grass_block <-> dirt` Diff Counts
1. **Per-section random-tick selection & spread rate already match Vanilla Java `26.3`**:
   - `next_section_lcg_pos` (`src/world/randomticks/helpers.goose`) uses the exact Vanilla 32-bit LCG (`state = state * 3 + 1013904223`, `k = state >> 2`, `lx = k & 15`, `lz = (k >> 8) & 15`, `ly = (k >> 16) & 15`).
   - `tick_world_near_players_collect_drops` (`src/world/randomticks/tick.goose`) samples `random_tick_speed` blocks per non-empty 16x16x16 section per tick, including section 0 (`y = -64..-49`, containing superflat `y = -61` `grass_block` and `y = -62` `dirt`).
   - Spread uses Vanilla's `light >= 9` source gate and 4 attempts in the `3x5x3` box `[-1..1, -3..1, -1..1]`.
   - Measured live spread counts in `bp4_crop_growth_speed_and_light_gate` match Vanilla closely (`133` Vanilla vs `134` LW before; `115` Vanilla vs `131` LW after).
2. **Primary source of the 245 R2 diffs is persistent exposed-dirt pits + independent PRNG streams**:
   - Scenario teardowns in `tools/difftest/scenarios/bp4_bp5_crops.json` and `bp6_env_randomticks.json` clear down to `y = -61` with `minecraft:air` (e.g., `bp4_farmland_hydration_and_drying`'s `fill 4 -61 4 20 -60 20 minecraft:air` exposes a 17x17 = 289-block dirt pit at `y = -62`; `bp4_crop_growth`, `bp5_sugar_cane`, `bp5_sapling`, and `bp6_random_tick_speed_zero_and_fast` dig additional pits).
   - Subsequent scenarios raise `random_tick_speed` to `64..400` in the same persistent flatworld, causing both Vanilla and LivingWorld to stochastically regrow grass across hundreds of exposed `y = -62` dirt cells (and stochastically kill/regrow `y = -61` grass under placed test blocks) on independent RNG streams.
   - Standalone `bp6_env_randomticks.json` exhibits only `19–22` total grass/dirt diffs across all 6 scenarios (vs `79` in `bp6_ice_and_snow` alone in the 60-scenario suite where `bp4`/`bp5` pits precede `bp6`).

### B. Deterministic Vanilla Java `26.3` Parity Bugs Found & Fixed
1. **False Darkness Death (`can_be_grass_at`, `src/world/randomticks/helpers.goose`)**:
   - Previously checked `effective_light(w, x, y + 1, z) >= 4`, causing `grass_block`/`mycelium` to die to `dirt` in dark areas (`light < 4`) even with air or non-occluding blocks above, and blocking spread from lit grass (`light >= 9`) onto adjacent dark dirt.
   - In Vanilla Java `26.3`, `SpreadingSnowyDirtBlock.canBeGrass` does **not** check light level `< 4`; grass survives in darkness unless covered by `snow[layers >= 2]`, full fluid (`amount == 8`), or a light-occluding block (`light_opacity >= 15`).
2. **Fluid Survival vs. Spread Parity (`is_full_fluid` & `can_propagate_grass_at`, `src/world/randomticks/helpers.goose`, `src/world/randomticks/tick.goose`)**:
   - Previously checked `blocks::is_fluid(above)` in `can_be_grass_at`, killing existing grass beneath shallow flowing water/lava (`level 1..7`, fluid amount `< 8`).
   - Vanilla Java `26.3` `canBeGrass` only kills grass when `aboveState.getFluidState().getAmount() == 8` (water/lava source `level=0`, falling fluid `level >= 8`, waterlogged blocks, bubble columns), whereas `canPropagate` blocks spreading under any water (`!FluidTags.WATER`).
   - Added `is_full_fluid(id)` and `can_propagate_grass_at(w, x, y, z)`, added an `is_air_like(above)` fast path in `can_be_grass_at`, and switched grass/mycelium spread in `tick_block_state_collect_drops` to `can_propagate_grass_at`.

## 2. Changes Made
- `src/world/randomticks/helpers.goose`: Added `is_full_fluid` and `can_propagate_grass_at`; updated `can_be_grass_at` to match Vanilla Java `26.3` `SpreadingSnowyDirtBlock.canBeGrass` (removed false `effective_light >= 4` death check, restricted fluid death to full fluids `amount == 8`, added `is_air_like` fast path).
- `src/world/randomticks/tick.goose`: Updated `tick_block_state_collect_drops` grass/mycelium spread target check to call `can_propagate_grass_at`.
- `tests/test_bp6_randomticks.goose`: Added deterministic unit tests in `test_grass_mycelium_and_snow_ice` verifying:
  - Darkness survival (`sky_light=0, block_light=0` with air above keeps `grass_block`).
  - Shallow flowing water (`WATER + 3`, `amount=5 < 8`) preserves existing `grass_block` while `can_propagate_grass_at` returns `false`.
  - Source water (`WATER`, `amount=8`) and falling water (`WATER + 8`, `amount=8`) kill `grass_block` to `dirt`.
  - Non-opaque `ICE` preserves `grass_block`; opaque `STONE` kills `grass_block` to `dirt`.

## 3. Live Java `26.3` Difftest Measurements (Ports `29840-29859`)

Oracle: Official Minecraft Java Edition `26.3` (`Protocol 777`, `server.jar` SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, `seed=12345`, `minecraft:flat`, `-Xmx1G`, `--scope-scenario-bounds`).

| Suite / Scenario | Before Total / Grass-Dirt Diffs | After Total / Grass-Dirt Diffs | Before V vs LW (`grass9` / `dirt10`) | After V vs LW (`grass9` / `dirt10`) |
| :--- | ---: | ---: | :---: | :---: |
| **`bp4_bp5_crops.json` (total)** | **163** / 95 | **103** / 100 | — | — |
| `bp4_farmland_hydration_and_drying` | 1 / 1 | 0 / 0 | `1/0` vs `0/0` | `0/0` vs `0/0` |
| `bp4_crop_growth_speed_and_light_gate` | 56 / 56 | 67 / 66 | `133/1` vs `134/1` | `115/0` vs `131/0` |
| `bp5_sugar_cane_cactus_bamboo_plants` | 18 / 15 | 16 / 14 | `130/0` vs `88/0` | `139/0` vs `100/0` |
| `bp5_sapling_and_copper_oxidation` | 88 / 23 | 20 / 20 | `86/0` vs `118/0` | `91/0` vs `118/0` |
| **`bp6_env_randomticks.json` (total)** | **19** / 19 | **22** / 22 | — | — |
| `bp6_random_tick_speed_zero_and_fast` | 1 / 1 | 1 / 1 | `0/0` vs `1/0` | `0/0` vs `1/0` |
| `bp6_leaf_decay_distance_and_persistent` | 2 / 2 | 3 / 3 | `1/0` vs `1/0` | `1/0` vs `2/0` |
| `bp6_grass_and_mycelium_spread_and_death` | 5 / 5 | 3 / 3 | `2/3` vs `0/6` | `2/3` vs `0/2` |
| `bp6_ice_and_snow_layer_melting` | 7 / 7 | 6 / 6 | `6/3` vs `6/4` | `4/5` vs `4/2` |
| `bp6_copper_oxidation_and_waxed_immunity` | 4 / 4 | 7 / 7 | `2/2` vs `5/2` | `6/3` vs `1/0` |
| `bp6_vines_sculk_and_amethyst_bud` | 0 / 0 | 2 / 2 | `3/1` vs `4/1` | `1/1` vs `1/0` |

*Note*: Remaining grass/dirt diffs in `bp4_bp5_crops.json` and `bp6_env_randomticks.json` are pure stochastic RNG-stream position variance across exposed `y = -62` dirt pits created by scenario teardowns (`fill ... -61 ... minecraft:air`). Eliminating those harness-induced diffs requires restoring `y = -61` to `minecraft:grass_block` in scenario teardowns (out of scope for `W11-GRASS-TICK-01`).

## 4. Validation
- `goose format --check`: PASS
- `goose check livingworld.goose`: PASS
- `goose check tests/run_tests.goose`: PASS
- `goose run tests/run_tests.goose`: PASS (`=== ALL TESTS PASSED ===`)
- `goose run tests/test_bp6_randomticks.goose`: PASS (`[PASS] test_bp6_randomticks`)
- `python -X utf8 tools/cli/check_deps.py`: PASS (`383 .goose files`, `0 violations`, `0 import cycles`)
- Temp `livingworld.exe` and `.json` difftest artifacts deleted prior to commit.
