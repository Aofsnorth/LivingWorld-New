---
wp: W8-B2-GAMEPLAY-DIFFS-01
wave: 8
batch: 2B
branch: wp/w8-b2-gameplay-diffs-01
ports: 27100-27149
status: done
owned_paths:
  - docs/work/W8-B2-GAMEPLAY-DIFFS-01.md
---

# W8-B2-GAMEPLAY-DIFFS-01 — Gameplay Suite Diff Triage & Wave 9 Burn-Down Plan

- **Artifact Analyzed**: `D:\LivingWorld-New\.cache\w7_cov_b\gameplay_suite.json`
- **Edition / Protocol**: Java Edition `26.3` (Protocol `777`) vs LivingWorld candidate
- **Headline Totals**: **60** scenarios (`12` 0-diff PASS, `48` with diffs) — **2,417** total diffs (`2,337` `block[x,y,z]`, `41` `health`, `39` `food`)
- **Key Finding**: **2,208 / 2,417 diffs (`91.4%`)** are **shared-world / shared-player harness isolation contamination** (uncleaned water/lava flows from `bp2_*`, background sheep/snow/fire/air churn, uncleaned crops from `bp4_*`/`bp5_*`, and unreset player health/food after `bp1_anvil_fall_damage_on_player`). Only **209 / 2,417 diffs (`8.6%`)** are **genuine LivingWorld gameplay parity bugs** across 6 distinct root causes.

## 1. MECE Classification of All 2,417 Diffs

Every single diff in `gameplay_suite.json` maps to exactly one root-cause bucket (sum = **2,417**):

| Cluster | Class | Diffs | Share | Scenarios | Root Cause Summary |
| :--- | :--- | ---: | ---: | ---: | :--- |
| **ISO-2** | Harness Isolation | 1,654 | 68.4% | 35 | Uncleaned water/lava from `bp2_water_flow*` & `bp2_lava_overworld_and_water_mix` cascades `y=64 -> y=-60` across scenarios `#25–#59`, generating `lava`, `water`, `air`, `stone`, `cobblestone` updates and even washing away redstone in `#52`. |
| **ISO-3** | Harness Isolation | 466 | 19.3% | 45 | Shared-world ambient/mob/prior-test churn: sheep grazing (`grass_block`/`dirt`), weather `snow` melt/accumulation, stray `fire` at `y=-60`, `air` tail updates, prior-test `sand`. |
| **BUG-5** | Genuine LW Parity | 161 | 6.7% | 12 | Random-tick & fire parity (`bp3_*`, `bp4_*`, `bp5_*`, `bp6_*`): `92` `NONE->dirt` farmland drying in `#29`, `fire`/`oak_planks` spread & rain extinguish, crop/stem/plant/leaf/ice/vine/copper tick rates (`wheat`, `carrots`, `potatoes`, `pumpkin`, `melon`, `sugar_cane`, `cactus`, `bamboo`, `cocoa`, `sweet_berry_bush`, `oak_leaves`, `ice`, `vine`, `copper`). |
| **ISO-1** | Isolation + LW Regen | 77 | 3.2% | 40 | Shared-player `health` (`38`) & `food` (`39`) leakage after `#18` (`bp1_anvil_fall_damage_on_player`) because `difftest.py` does not reset player vitals between scenarios, compounded by LW natural health regeneration / hunger exhaustion stalling (`13.0` HP / `20` food stuck while Vanilla heals `14.0 -> 17.33` and drains food `20 -> 17`). |
| **BUG-3** | Genuine LW Parity | 24 | 1.0% | 2 | Fluid flow & mixing parity in `#19` (`bp2_water_flow_and_infinite_source`) & `#24` (`bp2_lava_overworld_and_water_mix`): `water[level=6/7] -> NONE` (`18`), water level mismatch (`3`), lava/water mix timing. |
| **BUG-4** | Genuine LW Parity | 16 | 0.7% | 2 | Redstone wire connection shape properties in `#51` (`redstone_dust_attenuation_and_glass_diode`) & `#59` (`s5_mobs_ai_vehicles_paired`): Vanilla `redstone_wire[east=side,west=side]` vs LW `redstone_wire[east=none,west=none]`. |
| **ISO-4** | Harness Isolation | 11 | 0.5% | 8 | Uncleaned crops/plants (`wheat`, `carrots`, `potatoes`, `sugar_cane`, `cactus`, `bamboo`, `nether_wart`) from `bp4_*`/`bp5_*` continuing to random-tick during later scenarios `#39–#54`. |
| **BUG-6** | Genuine LW Parity | 5 | 0.2% | 4 | Piston push-limit state (`#46` `bp8_push_limit_12_vs_13`: `air -> piston[extended=true,facing=east]` at `[10,64,30]`) and `note_block` instrument/powered block-update broadcasts (`#19`, `#53`). |
| **BUG-2** | Genuine LW Parity | 2 | 0.1% | 2 | Player melee & respawn health divergence: `#54` `zombie_vs_player_melee` (`15.33 -> 20.0`) and `#55` `player_spawnpoint_and_worldspawn` (`4.22 -> 20.0`). |
| **BUG-1** | Genuine LW Parity | 1 | 0.04% | 1 | Anvil fall damage formula/distance off-by-1 in `#18` `bp1_anvil_fall_damage_on_player`: Vanilla deals `6.0` (`14.0` HP) vs LW deals `7.0` (`13.0` HP). |
| **Total** | **91.4% Iso / 8.6% Bug** | **2,417** | **100.0%** | **48 / 60** | `2,208` harness isolation diffs + `209` genuine LivingWorld parity diffs. |

## 2. Breakdown by Area, Field Kind & Top Diff Scenarios

### By Diff Field Kind
- `block[x,y,z]`: **2,337** (`96.7%`) — concentrated in chunks `(0,1)` (`1,080`), `(1,1)` (`805`), `(2,0)` (`201`), `(0,0)` (`113`), `(1,0)` (`103`), predominantly at `y=-60` (`493`), `y=-61` (`200`), `y=64` (`115`), and vertical water/lava fall columns `y=-59..63`.
- `health`: **41** (`1.7%`) — `33× (17.33 -> 13.0)`, `3× (5.33 -> 20.0)`, plus 1 each of `14.0->13.0`, `15.33->13.0`, `16.33->13.0`, `15.33->20.0`, `4.22->20.0`.
- `food`: **39** (`1.6%`) — `38× (17 -> 20)`, `1× (19 -> 20)`.

### By Area
| Area | Diffs | Scenarios w/ Diffs | Dominant Cause |
| :--- | ---: | ---: | :--- |
| `4_block_physics` | 1,696 | 25 / 29 | `ISO-2` fluid cascade + `BUG-5` farmland/crops/fire/random-ticks |
| `5_redstone` | 399 | 15 / 18 | `ISO-2` fluid cascade (`#52` repeaters washed away) + `BUG-4` wire shape + `BUG-6` piston/noteblock |
| `08_09_mobs_ai_villagers_bosses_vehicles` | 174 | 1 / 1 | `ISO-2` lava/stone/air cascade (`167`) + `BUG-4` redstone_wire (`7`) |
| `10_player` | 90 | 3 / 3 | `ISO-2` fluid cascade + `ISO-1` health/food + `BUG-2` respawn health |
| `10_combat_mobs` | 27 | 1 / 1 | `ISO-2` fluid cascade + `BUG-2` zombie melee health |
| `6_containers` | 23 | 1 / 1 | `ISO-2` fluid cascade + `ISO-1` health/food (`0` genuine container bugs) |
| `8_mobs` | 7 | 1 / 1 | `ISO-3` ambient `fire`/`air` at `y=-60` |
| `12_interact` | 1 | 1 / 3 | `ISO-3` ambient `snow` |
| `12_world_systems` / `3_worldgen` | 0 | 0 / 2 | Clean PASS |

### Top 10 Scenarios by Diff Count
1. `bp4_crop_growth_speed_and_light_gate`: **278** (`ISO-2` water/air cascade + `BUG-5` farmland/crops + `ISO-1`)
2. `bp4_farmland_hydration_and_drying`: **198** (`BUG-5` `92× NONE->dirt` + `ISO-2` water/air + `ISO-1`)
3. `bp3_fire_rain_extinguish`: **191** (`ISO-2` water/air cascade + `BUG-5` `air->oak_planks` + `ISO-1`)
4. `bp3_fire_burnout_and_infiniburn_netherrack`: **186** (`ISO-2` water/air cascade + `ISO-1`)
5. `bp3_fire_spread_oak_planks`: **184** (`ISO-2` water/lava cascade + `BUG-5` `fire->air` + `ISO-1`)
6. `s5_mobs_ai_vehicles_paired`: **174** (`ISO-2` lava/stone/air cascade + `BUG-4` `7× redstone_wire`)
7. `bp8_slime_honey_terracotta_adhesion`: **102** (`ISO-2` air/lava cascade + `ISO-3` dirt + `ISO-1`)
8. `bp3_soul_fire_on_soul_sand_and_soil`: **97** (`ISO-2` water/air/lava cascade + `ISO-1`)
9. `bp5_sugar_cane_cactus_bamboo_plants`: **61** (`ISO-2` lava cascade + `BUG-5` plants + `ISO-1`)
10. `bp8_immovable_blocks` / `bp6_ice_and_snow_layer_melting`: **55** each (`ISO-2` + `ISO-3` + `ISO-1`)

## 3. Ranked Wave 9 Burn-Down Plan (10 Disjoint Parallel WPs)

All 10 Work Packages below have **strictly disjoint owned paths** and can execute simultaneously in a 10-way Wave 9 swarm:

| Rank | WP ID | Priority | Clusters Addressed | Est. Diffs Cleared | Strictly Owned Paths (Disjoint) | Exact Target Symbols / Lines |
| ---: | :--- | :---: | :--- | ---: | :--- | :--- |
| 1 | **`W9-ISO-01`** | **P0** | `ISO-2`, `ISO-3`, `ISO-1`, `ISO-4` | **~2,131** (88.2%) | `tools/difftest/difftest.py` | `run_scenario_on_port` (`L642`), `diff_snapshots` (`L801-825`), `main` (`L959-1340`): scope `block[x,y,z]` diffs to scenario bounding box, disable ambient mob spawning/weather drift, and reset player health/food between scenarios. |
| 2 | **`W9-ISO-02`** | **P0** | `ISO-2`, `ISO-4` | *(prevents cascade)* | `tools/difftest/scenarios/bp2_*.json`, `bp4_*.json`, `bp5_*.json`, `bp6_*.json` | Add explicit final-step `/fill ... air` teardown for water, lava, farmland, crops, and plants so fluid/crop tests leave zero active state. |
| 3 | **`W9-VITALS-01`** | **P1** | `BUG-1`, `ISO-1` (LW root) | **78** (3.2%) | `src/entity/falling.goose`, `src/world/hunger.goose`, `src/entity/player/vitals.goose` | `falling.goose:83-87` (`anvil_fall_damage` / impact fall_distance off-by-1), `hunger.goose:69-135` (`tick_with_rules`), `vitals.goose:238-328` (`tick_all_with_rules` natural health regen & food exhaustion). |
| 4 | **`W9-CROPS-01`** | **P1** | `BUG-5` (farmland/crops) | **~114** (4.7%) | `src/world/randomticks/growth_crops.goose` | `L44-160` (`farmland_moisture`, `crop_growth_speed`, `turn_farmland_to_dirt`): fix premature `farmland -> dirt` drying (`92` diffs in `#29`) and crop/stem growth parity. |
| 5 | **`W9-FLUID-01`** | **P1** | `BUG-3` | **24** (1.0%) | `src/world/fluid_flow.goose` | `L17-250` (`try_react_lava`, `try_mix_fluids`, `slope_distance_bfs`, `compute_target_level`, `spread_horizontally`): fix water level 6/7 decay (`18` diffs in `#19`) & lava/water mix timing. |
| 6 | **`W9-REDSTONE-01`** | **P2** | `BUG-4` | **16** (0.7%) | `src/world/redstone/power_wire.goose`, `src/world/redstone/propagate.goose` | `power_wire.goose:203-294` (`build_wire_state`), `propagate.goose:30-250`: compute and emit `east`/`west`/`north`/`south=side` wire connection shapes on placement & update. |
| 7 | **`W9-FIRE-01`** | **P2** | `BUG-5` (fire) | **~17** (0.7%) | `src/world/fire_tick.goose` | `L99-170` (`fire_state_for_pos`, `can_survive_normal_fire`, rain extinguish & `oak_planks` burn): align `#25` fire spread and `#27` rain extinguish. |
| 8 | **`W9-RANDOM-01`** | **P2** | `BUG-5` (plants/misc) | **~30** (1.2%) | `src/world/randomticks/growth.goose`, `src/world/randomticks/tick.goose` | `growth.goose:13-290` (`tick_sugar_cane_or_cactus`, `tick_bamboo`, `tick_cocoa`, `tick_sweet_berry_bush`, `tick_copper_oxidation`), `tick.goose:26-185` (`oak_leaves` decay, `ice` melt, `vine` spread). |
| 9 | **`W9-PISTON-01`** | **P3** | `BUG-6` | **5** (0.2%) | `src/world/redstone/pistons.goose`, `src/world/redstone/pistons_resolve.goose`, `src/world/interact/functional_blocks.goose` | `pistons.goose:188-285` (`try_extend_piston`), `pistons_resolve.goose:155-225` (push limit 12 vs 13), `functional_blocks.goose:18-100` (`note_block` state broadcast). |
| 10 | **`W9-COMBAT-01`** | **P3** | `BUG-2` | **2** (0.1%) | `src/entity/player/vitals_combat.goose`, `src/protocol/java/respawn.goose` | `vitals_combat.goose:17-125` (`apply_melee_damage`, `apply_env_damage`), `respawn.goose:31-115` (`begin_player_respawn`, `sync_player_respawn`). |

### Recommended Execution Order
1. **Wave 9A (Parallel Batch — all 10 WPs simultaneously)**: Zero file overlap across all 10 WPs. `W9-ISO-01` + `W9-ISO-02` eliminate the `91.4%` shared-world noise floor immediately while `W9-VITALS-01` through `W9-COMBAT-01` close all `209` genuine LivingWorld parity diffs.
2. **Wave 9B (Post-Merge Verification Gate)**: Re-run the full 60-scenario `gameplay_suite.json` against Java `26.3` oracle; target **60 / 60 PASS (0 diffs)**.
