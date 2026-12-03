---
wp: W9-ISO-02
wave: 9
branch: wp/w9-iso-02
base_commit: bc9764c
status: completed
owned_paths:
  - tools/difftest/scenarios/bp2_fluids.json
  - tools/difftest/scenarios/bp4_bp5_crops.json
  - tools/difftest/scenarios/bp6_env_randomticks.json
  - docs/work/W9-ISO-02.md
---

# WP W9-ISO-02: Final-Step `/fill ... air` Teardown for Fluid, Crop & Random-Tick Scenarios

## 1. Motivation

Per `docs/work/W8-B2-GAMEPLAY-DIFFS-01.md` (Rank 2: `W9-ISO-02`), uncleaned water/lava flows from `bp2_fluids.json` (`ISO-2`: 1,654 cascading diffs from `y=64 -> y=-60` across scenarios `#25-#59`) and uncleaned crops/plants from `bp4_bp5_crops.json` (`ISO-4`: 11 diffs across `#39-#54`) plus residual random-tick structures from `bp6_env_randomticks.json` contaminated subsequent scenarios in the shared superflat world.

## 2. Changes Made (16 Scenarios Across 3 Files)

Every scenario now ends with explicit `/fill ... minecraft:air` teardown command(s) whose volume is strictly within Vanilla's 32,768-block `/fill` limit:

| File | Scenario | Added Teardown Command(s) | Max `/fill` Volume |
|---|---|---|---:|
| `bp2_fluids.json` | `bp2_water_flow_and_infinite_source` | `fill -3 63 -3 27 64 19 minecraft:air` | 1,426 |
| `bp2_fluids.json` | `bp2_water_slope_bfs_4block` | `fill 29 61 0 46 64 14 minecraft:air` | 1,080 |
| `bp2_fluids.json` | `bp2_basalt_generator` | `fill 5 62 29 12 65 35 minecraft:air` | 224 |
| `bp2_fluids.json` | `bp2_waterlogging_outflow` | `fill 10 63 29 26 64 45 minecraft:air` | 578 |
| `bp2_fluids.json` | `bp2_bubble_columns_soul_sand_and_magma` | `fill 25 63 31 29 65 33 minecraft:air` | 45 |
| `bp2_fluids.json` | `bp2_lava_overworld_and_water_mix` | `fill 3 1 14 21 66 30 minecraft:air` + `fill 3 -60 14 21 0 30 minecraft:air` | 21,318 |
| `bp4_bp5_crops.json` | `bp4_farmland_hydration_and_drying` | `fill 4 -61 4 20 -60 20 minecraft:air` | 578 |
| `bp4_bp5_crops.json` | `bp4_crop_growth_speed_and_light_gate` | `fill 9 -61 9 22 -60 11 minecraft:air` | 84 |
| `bp4_bp5_crops.json` | `bp5_sugar_cane_cactus_bamboo_plants` | `fill 24 -61 3 42 -44 5 minecraft:air` | 1,026 |
| `bp4_bp5_crops.json` | `bp5_sapling_and_copper_oxidation` | `fill 1 -61 21 26 -50 27 minecraft:air` | 2,184 |
| `bp6_env_randomticks.json` | `bp6_random_tick_speed_zero_and_fast` | `fill 4 -61 4 6 -58 4 minecraft:air` | 12 |
| `bp6_env_randomticks.json` | `bp6_leaf_decay_distance_and_persistent` | `fill 10 -58 4 15 -58 4 minecraft:air` | 6 |
| `bp6_env_randomticks.json` | `bp6_grass_and_mycelium_spread_and_death` | `fill 4 -60 12 14 -59 12 minecraft:air` | 22 |
| `bp6_env_randomticks.json` | `bp6_ice_and_snow_layer_melting` | `fill 3 -60 19 16 -59 21 minecraft:air` | 84 |
| `bp6_env_randomticks.json` | `bp6_copper_oxidation_and_waxed_immunity` | `fill 4 -60 28 16 -60 28 minecraft:air` | 13 |
| `bp6_env_randomticks.json` | `bp6_vines_sculk_and_amethyst_bud` | `fill 3 -60 33 19 -44 36 minecraft:air` | 1,156 |

## 3. Verification Output

| Gate | Command | Result |
|---|---|---|
| JSON & Schema Validation | Python validator on all 3 scenario files (non-empty `name`/`steps`, valid `fill ... minecraft:air` final step, volume `<= 32768`) | **PASS** (`3` files, `16` scenarios) |
| Difftest Unit Tests | `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py"` | **PASS** (`Ran 44 tests in 0.186s — OK`) |
| DAG / Deps | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2186` edges, `0` violations, `0` cycles) |
