---
wp: W10-GAMEPLAY-REVERIFY-01
wave: 10
branch: wp/w10-gameplay-reverify-01
ports: 29660-29679
baseline_head: 5717692
status: done
owned_paths:
  - docs/work/W10-GAMEPLAY-REVERIFY-01.md
---

# W10-GAMEPLAY-REVERIFY-01 — Post-Wave-9 Live Java 26.3 Gameplay Suite Proof

- **Worktree / Branch**: `D:\LivingWorld-New\.cache\wt_w10\W10-GAMEPLAY-REVERIFY-01` / `wp/w10-gameplay-reverify-01` (`HEAD @ 5717692`)
- **Candidate Binary**: `livingworld.exe` (`6,530,560` bytes, SHA-256 `990a891cbd790eeff53fe031f87824bea1f4645ac15e4bbc75cb4263a6fb3cd7`) — built cleanly and deleted prior to commit.
- **Oracle Provenance**: Official Minecraft Java Edition `26.3` (`Protocol 777`, `server.jar` SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, `seed=12345`, `minecraft:flat`, `-Xmx1G`, `boot_seconds=0.588s`).
- **Execution Flags**: `--edition java --mode both --use-oracle --oracle-seed 12345 --oracle-level-type minecraft:flat --oracle-memory 1G --lw-port 29660 --vanilla-port 29662 --bedrock-port 29664 --scope-scenario-bounds` across the exact 14-file, 60-scenario Wave 7 suite.

## 1. Headline Before vs. After (Wave 7 vs. Wave 10)

| Metric | Wave 7 Baseline | Wave 10 (`5717692`) | Delta |
| :--- | ---: | ---: | ---: |
| Total Scenarios | 60 | 60 | `0` |
| 0-Diff PASS Scenarios | 12 / 60 (20.0%) | **17 / 60 (28.3%)** | **+5** (`6` fixed, `1` ambient lightning fire) |
| Scenarios with 0 Block Diffs | 13 / 60 (21.7%) | **41 / 60 (68.3%)** | **+28** (`24` remaining have ONLY `health`/`food` diffs) |
| **Total Diffs** | **2,417** | **407** | **-2,010 (-83.2%)** |
| `block[x,y,z]` Diffs | 2,337 | **328** | **-2,009 (-86.0%)** |
| `health` Diffs | 41 | 40 | `-1` (`bp1_anvil_fall_damage_on_player` fixed!) |
| `food` Diffs | 39 | 39 | `0` |

### Area-Level Burn-Down

| Area | Wave 7 Diffs | Wave 10 Diffs | Delta | Notes |
| :--- | ---: | ---: | ---: | :--- |
| `4_block_physics` | 1,696 | 354 | **-1,342 (-79.1%)** | `bp2_water_flow*`, `bp4_farmland*`, `bp7_support*` at `0` block diffs |
| `5_redstone` | 399 | 36 | **-363 (-91.0%)** | All `bp8_*` pistons (incl. `push_limit_12_vs_13`) & `bp9_bp10_redstone` at `0` block diffs; all `bp11_*` 100% PASS |
| `08_09_mobs_ai_villagers_bosses_vehicles` | 174 | **0** | **-174 (-100.0%)** | `s5_mobs_ai_vehicles_paired` 100% PASS |
| `10_player` | 90 | 7 | **-83 (-92.2%)** | `0` block diffs in `spawnpoint` & `attributes` |
| `10_combat_mobs` | 27 | 2 | **-25 (-92.6%)** | `0` block diffs (`health`/`food` only) |
| `6_containers` | 23 | 2 | **-21 (-91.3%)** | `0` block diffs (`health`/`food` only) |
| `8_mobs` | 7 | 1 | **-6 (-85.7%)** | Single `air->NONE` diff at `[2,64,10]` |
| `12_interact` | 1 | **0** | **-1 (-100.0%)** | All 3 scenarios 100% PASS |
| `12_world_systems` | 0 | **0** | `0` | 100% PASS |
| `3_worldgen` | 0 | 5 | `+5` | Ambient lightning fire at `[-49,-60,-91..-92]` (`weather_cycle_disabled=False`) |
| **Total** | **2,417** | **407** | **-2,010 (-83.2%)** | |

### Scenarios Newly Reaching 0-Diff PASS (`W7 > 0 -> W10 = 0`)
1. `s5_mobs_ai_vehicles_paired` (`174 -> 0`)
2. `bp11_dispenser_dropper_qc_trigger` (`4 -> 0`)
3. `bp11_hopper_redstone_lock` (`2 -> 0`)
4. `bp11_note_block_instrument_and_pitch` (`1 -> 0`)
5. `bp11_doors_trapdoors_gates_bell` (`1 -> 0`)
6. `bp12_14_bed_and_mining_tiers` (`1 -> 0`)

## 2. MECE Classification of All 407 Remaining Diffs

| Bucket | Diffs | Share | Scenarios | Root Cause |
| :--- | ---: | ---: | ---: | :--- |
| **R2: Grass/Dirt Random-Tick RNG** | 245 | 60.2% | 9 | Stochastic `grass_block <-> dirt` spread/death under high `randomTickSpeed` in `bp4_crop_growth` (`67`), `bp6_ice_and_snow` (`79`), `bp6_copper_oxidation` (`38`), `bp5_sugar_cane` (`22`), `bp6_vines` (`17`), `bp5_sapling` (`13`), etc. |
| **R1: Shared-Player Vitals Leakage** | 79 | 19.4% | 40 | `40` `health` + `39` `food` diffs starting after `#18` (`bp1_anvil_fall_damage_on_player`): Vanilla heals `14.0 -> 17.33` draining `food 20 -> 17`, while LW heals to `20.0` keeping `food=20`; `24` scenarios have **zero** block diffs and fail solely on this. |
| **R3: `bp6_copper_oxidation` Air Diffs** | 51 | 12.5% | 1 | `51` `air -> NONE` diffs in `bp6_copper_oxidation_and_waxed_immunity` (teardown/fill broadcast mismatch). |
| **R4: `bp8_oracle_warmup` Residual** | 16 | 3.9% | 1 | `6` `air->NONE`, `5` `NONE->air`, `2` `NONE->water`, `2` `water->NONE`, `1` misc in `bp8_oracle_warmup`. |
| **R5: Fire & Lightning RNG** | 11 | 2.7% | 5 | `6` fire burnout/spread/rain diffs across `bp3_*` (`-647` vs W7!) + `5` ambient lightning fire diffs in `fillbiome_and_locate_biomes`. |
| **R7: Misc Single-Block Air** | 4 | 1.0% | 2 | `air->NONE` in `bp2_waterlogging_outflow` (`1`) and `overworld_mobs_and_entities_spawn` (`1`) + `2` misc. |
| **R6: Probabilistic Anvil Degrade** | 1 | 0.2% | 1 | `block[30,-60,4]: chipped_anvil -> anvil` (10% RNG roll in `bp1_anvil_fall_damage_on_player`; `health` now matches Vanilla!). |
| **Total** | **407** | **100.0%** | **43 / 60** | |

## 3. Recommended Next Actions (Wave 10B)
1. **Player Vitals Reset + LW Saturation/Food Drain on Natural Regen** (`R1`, **79 diffs**, unlocks **24** immediate 0-diff PASSes -> **41 / 60 PASS**): reset `health=20`/`food=20` between scenarios in `difftest.py` and verify LW drains `food`/`saturation` on natural regen (`src/world/hunger.goose`).
2. **Weather Cycle Isolation** (`R5` lightning, **5 diffs**): disable `doWeatherCycle` for non-weather scenarios in `_configure_oracle_isolation`.
3. **Random-Tick Grass/Dirt & `bp6_copper_oxidation` Teardown** (`R2` + `R3`, **296 diffs**): audit `bp6_copper_oxidation` `/fill` teardown and `grass_block` spread/death under high `randomTickSpeed`.
