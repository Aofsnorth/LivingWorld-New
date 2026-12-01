# S9-ORACLE-WORLD — Live Java 26.3 Oracle vs LivingWorld Differential Test Report

**Subagent**: `S9-ORACLE-WORLD` (Squad 9 Subagent #3)  
**Date**: 2026-12-01  
**Repository**: `D:\LivingWorld-New` @ `ae2416e` (`main`)  
**Ports Used**: Exclusively `28200–28298` (within allocated range `28200–28299`; `--oracle-rcon-port 0`)  
**JSON Reports Directory**: `.cache/tmp/S9_ORACLE_WORLD/`

---

## Provenance

| Artifact | Path | Hash |
|---|---|---|
| LivingWorld Binary | `D:\LivingWorld-New\livingworld.exe` | SHA-256: `159a5d3f3478e99d208c02b955477aac65fad62c664e4ac6c697fd21b0841384` |
| Official Java 26.3 Oracle | `D:\LivingWorld-New\.cache\mc-26.3\server.jar` | SHA-1: `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c` |
| Protocol / Edition | Java Edition `26.3` (protocol `777`) | `mode=both`, `--use-oracle`, `level_type=minecraft:flat`, `seed=12345` |

---

## Exact Commands Executed

All 8 core suites plus all 5 `bp*` suites (13 suites, 54 scenarios total) were executed cleanly via `tools/difftest/difftest.py`:

```powershell
# 8 Core Gameplay & World Suites
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28210 --vanilla-port 28211 --bedrock-port 28212 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/core_scenarios.json --out .cache/tmp/S9_ORACLE_WORLD/core_scenarios.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28220 --vanilla-port 28221 --bedrock-port 28222 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/block_physics.json --out .cache/tmp/S9_ORACLE_WORLD/block_physics.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28230 --vanilla-port 28231 --bedrock-port 28232 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/redstone_pistons.json --out .cache/tmp/S9_ORACLE_WORLD/redstone_pistons.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28240 --vanilla-port 28241 --bedrock-port 28242 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/containers_crafting.json --out .cache/tmp/S9_ORACLE_WORLD/containers_crafting.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28250 --vanilla-port 28251 --bedrock-port 28252 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/enchant_anvil_brewing.json --out .cache/tmp/S9_ORACLE_WORLD/enchant_anvil_brewing.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28200 --vanilla-port 28201 --bedrock-port 28202 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/combat_mobs.json --out .cache/tmp/S9_ORACLE_WORLD/combat_mobs.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28260 --vanilla-port 28261 --bedrock-port 28262 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/biomes_weather_world.json --out .cache/tmp/S9_ORACLE_WORLD/biomes_weather_world.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28270 --vanilla-port 28271 --bedrock-port 28272 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/player_spawn_inventory.json --out .cache/tmp/S9_ORACLE_WORLD/player_spawn_inventory.json

# 5 Additional Block-Physics & Redstone Suites
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28280 --vanilla-port 28281 --bedrock-port 28282 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/bp1_falling_blocks.json --out .cache/tmp/S9_ORACLE_WORLD/bp1_falling_blocks.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28284 --vanilla-port 28285 --bedrock-port 28286 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/bp2_fluids.json --out .cache/tmp/S9_ORACLE_WORLD/bp2_fluids.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28288 --vanilla-port 28289 --bedrock-port 28290 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/bp3_fire.json --out .cache/tmp/S9_ORACLE_WORLD/bp3_fire.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28292 --vanilla-port 28293 --bedrock-port 28294 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/bp8_pistons.json --out .cache/tmp/S9_ORACLE_WORLD/bp8_pistons.json
python tools/difftest/difftest.py --edition java --mode both --use-oracle --lw-bin D:\LivingWorld-New\livingworld.exe --lw-port 28296 --vanilla-port 28297 --bedrock-port 28298 --oracle-rcon-port 0 --scenario tools/difftest/scenarios/bp9_bp10_redstone.json --out .cache/tmp/S9_ORACLE_WORLD/bp9_bp10_redstone.json
```

---

## Per-Suite Summary Table

Every single scenario across all 13 suites completed with `vanilla.ok = true`, `livingworld.ok = true`, and `expect_failures = []` (zero crashes, disconnects, or assertion failures).

### Core Gameplay & World Suites (8 Suites, 29 Scenarios)

| Suite | Ports (LW / Van / BR) | Scenarios | Passed (0 diffs) | Divergent | Total Diffs | JSON Output |
|---|---|---:|---:|---:|---:|---|
| `core_scenarios.json` | 28210 / 28211 / 28212 | 10 | 2 | 8 | 837 | `.cache/tmp/S9_ORACLE_WORLD/core_scenarios.json` |
| `block_physics.json` | 28220 / 28221 / 28222 | 3 | 1 | 2 | 272 | `.cache/tmp/S9_ORACLE_WORLD/block_physics.json` |
| `redstone_pistons.json` | 28230 / 28231 / 28232 | 2 | 2 | 0 | 0 | `.cache/tmp/S9_ORACLE_WORLD/redstone_pistons.json` |
| `containers_crafting.json` | 28240 / 28241 / 28242 | 3 | 0 | 3 | 3 | `.cache/tmp/S9_ORACLE_WORLD/containers_crafting.json` |
| `enchant_anvil_brewing.json` | 28250 / 28251 / 28252 | 3 | 1 | 2 | 7 | `.cache/tmp/S9_ORACLE_WORLD/enchant_anvil_brewing.json` |
| `combat_mobs.json` | 28200 / 28201 / 28202 | 1 | 1 | 0 | 0 | `.cache/tmp/S9_ORACLE_WORLD/combat_mobs.json` |
| `biomes_weather_world.json` | 28260 / 28261 / 28262 | 3 | 2 | 1 | 4 | `.cache/tmp/S9_ORACLE_WORLD/biomes_weather_world.json` |
| `player_spawn_inventory.json` | 28270 / 28271 / 28272 | 4 | 3 | 1 | 4 | `.cache/tmp/S9_ORACLE_WORLD/player_spawn_inventory.json` |
| **Core Subtotal** | — | **29** | **12** | **17** | **1,127** | — |

### Additional `bp*` Suites (5 Suites, 25 Scenarios)

| Suite | Ports (LW / Van / BR) | Scenarios | Passed (0 diffs) | Divergent | Total Diffs | JSON Output |
|---|---|---:|---:|---:|---:|---|
| `bp1_falling_blocks.json` | 28280 / 28281 / 28282 | 5 | 4 | 1 | 2 | `.cache/tmp/S9_ORACLE_WORLD/bp1_falling_blocks.json` |
| `bp2_fluids.json` | 28284 / 28285 / 28286 | 6 | 0 | 6 | 2,374 | `.cache/tmp/S9_ORACLE_WORLD/bp2_fluids.json` |
| `bp3_fire.json` | 28288 / 28289 / 28290 | 4 | 0 | 4 | 8 | `.cache/tmp/S9_ORACLE_WORLD/bp3_fire.json` |
| `bp8_pistons.json` | 28292 / 28293 / 28294 | 7 | 6 | 1 | 1 | `.cache/tmp/S9_ORACLE_WORLD/bp8_pistons.json` |
| `bp9_bp10_redstone.json` | 28296 / 28297 / 28298 | 3 | 1 | 2 | 2 | `.cache/tmp/S9_ORACLE_WORLD/bp9_bp10_redstone.json` |
| **`bp*` Subtotal** | — | **25** | **11** | **14** | **2,387** | — |
| **Grand Total (13 Suites)** | `28200–28298` | **54** | **23** | **31** | **3,514** | — |

---

## Per-Scenario Breakdown

### 1. `core_scenarios.json` (2/10 PASS, 837 diffs)
- **PASS**: `login_move_and_chunk_load`, `sand_falling_on_torch`
- **DIFF**:
  - `lava_and_water_cobblestone` (1 diff): `block[4,-60,4]` `ref=None`, `cand=121 (sand)` — sand carryover from `sand_falling_on_torch`.
  - `furnace_open_and_smelt` (108 diffs): 105 falling-water (`state 97`) carryover diffs + `block[4,-60,4] ref=121` + **`block[2,65,2] ref=None, cand=0 (air)`** + **`open_windows: ref=[], cand=[{window_id:1, type:14}]`**.
  - `chest_open_and_sync` (92 diffs): 90 falling-water (`state 97`) carryover diffs + **`block[3,65,2] ref=None, cand=0 (air)`** + **`open_windows: ref=[], cand=[{window_id:1, type:2}]`**.
  - `piston_chain_and_redstone` (116 diffs): 115 falling-water (`state 97`) carryover diffs + `block[4,-61,4] ref=None, cand=10 (dirt)`.
  - `enchant_at_15_bookshelves` (158 diffs): 157 water carryover diffs (`97`/`90`/`92`) + **`block[6,65,6] ref=None, cand=0 (air)`**.
  - `anvil_combine` (183 diffs): 182 water/ground carryover diffs (`97`, `90–95`, `0`, `10`) + `block[7,65,2] ref=None, cand=0 (air)`.
  - `zombie_vs_player` (98 diffs): 97 water/ground carryover diffs + `block[7,-60,2] ref=None, cand=12966 (chipped_anvil)` (anvil carryover from `anvil_combine`).
  - `crop_growth_ticks` (81 diffs): 80 water/ground carryover diffs + `block[7,-60,2] ref=12966, cand=None`.

### 2. `block_physics.json` (1/3 PASS, 272 diffs)
- **PASS**: `falling_sand_on_torch`
- **DIFF**:
  - `lava_plus_water_cobblestone_and_obsidian` (1 diff): `block[4,-60,4] ref=121 (sand), cand=None` (sand carryover from scenario 1).
  - `crop_growth_wheat_and_carrots` (271 diffs): 136 `ref=97, cand=None` + 135 `ref=None, cand=97` (falling water column from scenario 2 cascading down `y=64 -> y=28` at slightly different real-time tick offsets).

### 3. `redstone_pistons.json` (2/2 PASS, 0 diffs)
- **PASS**: `piston_chain_push_and_retract`, `redstone_repeater_chain_and_lamp`

### 4. `containers_crafting.json` (0/3 PASS, 3 diffs)
- **DIFF**:
  - `furnace_smelting_raw_iron` (1 diff): `block[2,65,2] ref=None, cand=0 (air)`
  - `enchant_table_15_bookshelves` (1 diff): `block[6,65,6] ref=None, cand=0 (air)`
  - `anvil_combine_and_rename` (1 diff): `block[7,65,2] ref=None, cand=0 (air)`

### 5. `enchant_anvil_brewing.json` (1/3 PASS, 7 diffs)
- **PASS**: `enchant_tools_weapons_and_armor`
- **DIFF**:
  - `anvil_grindstone_smithing_and_workstations` (6 diffs): 6 workstation interact targets at `(x,65,z)` with `ref=None, cand=0 (air)`.
  - `brewing_stand_potions_and_cauldron` (1 diff): `block[4,65,6] ref=None, cand=0 (air)`.

### 6. `combat_mobs.json` (1/1 PASS, 0 diffs)
- **PASS**: `zombie_vs_player_melee`

### 7. `biomes_weather_world.json` (2/3 PASS, 4 diffs)
- **PASS**: `weather_time_difficulty_and_worldborder`, `fillbiome_and_locate_biomes`
- **DIFF**:
  - `overworld_mobs_and_entities_spawn` (4 diffs): `block[-94,-60,-12]`..`block[-93,-60,-12]` (`ref=0` x3, `ref=4962 (fire)` x1, `cand=None`) — far-field ambient world/mob side-effect in vanilla flat world.

### 8. `player_spawn_inventory.json` (3/4 PASS, 4 diffs)
- **PASS**: `player_spawnpoint_and_worldspawn`, `inventory_hotbar_armor_and_clear`, `player_attributes_and_status_effects`
- **DIFF**:
  - `container_click_ender_chest_and_barrel` (4 diffs): 3 `block[x,65,4] ref=None, cand=0 (air)` + `open_windows: ref=[], cand=[{window_id:1, type:2}, {window_id:2, type:2}, {window_id:3, type:20}]`.

### 9. `bp1_falling_blocks.json` (4/5 PASS, 2 diffs)
- **PASS**: `bp1_sand_gravel_red_sand_solid_landing`, `bp1_falling_on_torch_and_slabs`, `bp1_concrete_powder_water_hardening`, `bp1_anvil_and_dragon_egg_falling`
- **DIFF**:
  - `bp1_anvil_fall_damage_on_player` (2 diffs): `health: ref=14.0, cand=20.0`; `block[30,-60,4]: ref=12962 (anvil[facing=north]), cand=12966 (chipped_anvil[facing=north])`.

### 10. `bp2_fluids.json` (0/6 PASS, 2,374 diffs)
- **DIFF**:
  - `bp2_water_flow_and_infinite_source` (60 diffs): `block(..., ref=None, cand=1 [stone])` x45 + 15 falling-water (`state 97`) diffs.
  - `bp2_water_slope_bfs_4block` (114 diffs): 114 falling-water (`state 97`) diffs.
  - `bp2_lava_overworld_and_water_mix` (759 diffs): 663 `water[level=8]` (`97`) + 74 `water[level=1..7]` (`90–96`) + `lava` flow (`107`, `113`) + `air` (`0`) diffs.
  - `bp2_basalt_generator` (535 diffs): 395 `water[level=8]` + 106 `water[level=1..4]` + `lava` (`107`, `109`, `111`, `113`) + `air` (`0`) diffs.
  - `bp2_waterlogging_outflow` (417 diffs): 368 `water[level=8]` + 15 `dirt` (`10`) + `lava` (`111`, `113`) + `air` (`0`) diffs.
  - `bp2_bubble_columns_soul_sand_and_magma` (489 diffs): 439 `water[level=8]` + 16 `dirt` (`10`) + `lava` (`113`) + `air` (`0`) diffs.

### 11. `bp3_fire.json` (0/4 PASS, 8 diffs)
- **DIFF**:
  - `bp3_fire_spread_oak_planks` (2 diffs): `block[4,64,4] ref=4946 (fire[east=true]), cand=15 (oak_planks)`; `block[4,65,4] ref=0 (air), cand=4962 (fire[age=0])`.
  - `bp3_fire_burnout_and_infiniburn_netherrack` (2 diffs): `block[5,63,4] ref=4960 (fire[up=true]), cand=None`; `block[8,65,4] ref=0 (air), cand=5442 (fire[age=15])`.
  - `bp3_fire_rain_extinguish` (3 diffs): `block[4,64,4]` etc. `ref=0 (air), cand=None`.
  - `bp3_soul_fire_on_soul_sand_and_soil` (1 diff): `block[16,65,4] ref=0 (air), cand=None`.

### 12. `bp8_pistons.json` (6/7 PASS, 1 diff)
- **PASS**: `bp8_oracle_warmup`, `bp8_regular_and_sticky_push_retract`, `bp8_push_limit_12_vs_13`, `bp8_immovable_blocks`, `bp8_slime_honey_terracotta_adhesion`, `bp8_qc_and_1tick_spitting`
- **DIFF**:
  - `bp8_destroyable_blocks` (1 diff): `block[11,63,60] ref=9 (grass_block[snowy=false]), cand=10 (dirt)`.

### 13. `bp9_bp10_redstone.json` (1/3 PASS, 2 diffs)
- **PASS**: `redstone_repeater_locking_and_comparator_subtract`
- **DIFF**:
  - `redstone_dust_attenuation_and_glass_diode` (1 diff): `block[1,64,2] ref=5862 (redstone_wire[east=up,west=side,power=0]), cand=5988 (redstone_wire[east=up,west=side,power=14])`.
  - `redstone_daylight_detector_target_and_observer` (1 diff): `block[1,64,20] ref=13057 (daylight_detector[inverted=true,power=11]), cand=13046 (daylight_detector[inverted=true,power=0])`.

---

## Categorized Root-Cause Summary

Block state IDs below were decoded directly against `.cache/mc-26.3/generated/reports/blocks.json`.

### 1. Real Gameplay & Protocol Divergences in `livingworld.exe` (6 Distinct Bugs)

1. **Missing Reach-Distance Enforcement on `UseItemOn` (`interact`) + Spurious Adjacent `air` Block Updates** *(High — affects 4 core suites)*
   - **Affected**: `core_scenarios` (`furnace_open_and_smelt`, `chest_open_and_sync`, `enchant_at_15_bookshelves`, `anvil_combine`), `containers_crafting` (all 3), `enchant_anvil_brewing` (2/3), `player_spawn_inventory` (`container_click_ender_chest_and_barrel`).
   - **Symptom**: Bot is at `y=-60` and interacts with containers/workstations at `y=64` (~124 blocks away). Vanilla 26.3 rejects out-of-reach interactions (`open_windows=[]`, no block updates). LivingWorld accepts them, opens windows (`type=2` chest/ender_chest/barrel, `type=14` furnace, `type=20` shulker_box), and broadcasts a spurious `block_update` for `(x, 65, z) = 0 (minecraft:air)` on the clicked top face.

2. **Falling Anvil Does Not Deal Crush Damage to Players** *(High — `bp1_falling_blocks`)*
   - **Affected**: `bp1_anvil_fall_damage_on_player`.
   - **Symptom**: Dropping an anvil 5 blocks onto a survival player deals `6.0` damage in Vanilla 26.3 (`health: 20.0 -> 14.0`), but `0.0` damage in LivingWorld (`health: 20.0`). LivingWorld also chipped the anvil (`12962 -> 12966`) on landing while vanilla left it intact (`12962`).

3. **Fire Spread, Burnout at `age=15`, and Rain Extinguish Incomplete** *(High — `bp3_fire`)*
   - **Affected**: All 4 scenarios in `bp3_fire.json`.
   - **Symptom**:
     - Fire on `oak_planks` did not consume/burn the planks (`ref=fire`, `cand=oak_planks`) or age out at `(4,65,4)`.
     - Fire reached `age=15` (`5442`) without extinguishing to `air` (`0`).
     - Rain (`weather rain 600`) did not extinguish fire in LivingWorld (`ref=0`, `cand=None`).

4. **Redstone Transparent-Block (Glass) One-Way Diode Violated** *(Medium — `bp9_bp10_redstone`)*
   - **Affected**: `redstone_dust_attenuation_and_glass_diode`.
   - **Symptom**: Powering `redstone_wire` on top of `minecraft:glass` at `(2,65,2)` propagated `power=14` downward to `(1,64,2)` (`state 5988`), whereas Vanilla 26.3 blocks downward redstone propagation off transparent blocks (`power=0`, `state 5862`).

5. **Inverted Daylight Detector Night Power Output Missing** *(Medium — `bp9_bp10_redstone`)*
   - **Affected**: `redstone_daylight_detector_target_and_observer`.
   - **Symptom**: After `time set 18000` (midnight), Vanilla's `daylight_detector[inverted=true]` updates to `power=11` (`13057`), while LivingWorld stays at `power=0` (`13046`).

6. **Piston Extension Over `grass_block` Decays Grass to `dirt`** *(Low — `bp8_pistons`)*
   - **Affected**: `bp8_destroyable_blocks`.
   - **Symptom**: Pushing a `dandelion` at `(11,64,60)` above `grass_block` at `(11,63,60)` converted `(11,63,60)` to `dirt` (`10`) in LivingWorld, whereas Vanilla preserved `grass_block[snowy=false]` (`9`).

### 2. Harness / Real-Time Fluid & Carryover Noise (Non-Deterministic or Harness-Amplified)

7. **Cross-Scenario Falling-Fluid (`water[level=8]` / `lava[level=8]`) & Falling-Block Timing Drift** *(Accounts for ~98.7% of raw diff count: 3,467 / 3,514 diffs)*
   - **Affected**: `core_scenarios` (832 diffs), `block_physics` (272 diffs), `bp2_fluids` (2,374 diffs — including 45 extra `stone` block-change broadcasts in `bp2_water_flow_and_infinite_source` and some `lava` flow-level diffs `107/109/111/113` in `bp2_lava_overworld_and_water_mix` and `bp2_basalt_generator`).
   - **Cause**: Suites run sequentially in one persistent flat world (`y=-60`) without `--oracle-step` tick freezing (`frozen=false, step_ticks=0`). Fluids placed at `y=64` fall 124 blocks across subsequent scenarios, so small real-time tick-rate deltas produce large Y-offset diffs in `block_updates` (`state 97` = falling water) and delayed `grass_block -> dirt` (`state 10`) transitions at `y=-61`.
   - **Recommendation**: For `bp2_fluids`, `block_physics`, and `core_scenarios`, running with `--oracle-step` (or placing containment floors below `y=64` / clearing fluids between scenarios) will isolate true fluid-physics divergences from 124-block waterfall timing drift.

8. **Far-Field Ambient Vanilla World Side-Effect** *(4 diffs in `biomes_weather_world.json`)*
   - `overworld_mobs_and_entities_spawn` recorded 4 vanilla-only block changes at `(-94..-93, -60, -12)` (`air`/`fire`) unrelated to the summoned mobs at `(2..16, 64, 4..12)`.
