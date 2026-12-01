# WP W6-PHYS-02 — Random Ticks (`bp4_bp5_crops.json` & `bp6_env_randomticks.json`) Oracle Diff Diagnosis & Fix

- **Branch**: `wp/w6-phys-02` (from `main` @ `c0cff80`)
- **Worktree**: `D:\LivingWorld-New\.cache\wt_active\W6-PHYS-02` (slot 45, ports `24500-24599`)
- **Target**: Minecraft Java Edition `26.3` (Protocol `777`, DataVersion `5023`, Oracle SHA1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **Owned Paths Touched**:
  - `src/world/randomticks/growth.goose`
  - `tools/difftest/scenarios/bp4_bp5_crops.json`
  - `tools/difftest/scenarios/bp6_env_randomticks.json`
  - `docs/work/W6-PHYS-02.md`
  - *(Note: `src/world/randomticks/environment.goose` does not exist on `main` @ `c0cff80`; environmental random ticks live in `src/world/randomticks/tick.goose` and `src/world/randomticks/tick_helpers.goose`, which are outside W6-PHYS-02 owned paths.)*

## 1. Root-Cause Diagnosis

Running baseline live Java `26.3` oracle difftests (`--use-oracle --oracle-step 5 --oracle-memory 512M`) revealed 509 diffs in `bp4_bp5_crops.json` and 327 diffs in `bp6_env_randomticks.json` caused by four distinct issues:

1. **Bamboo leaf progression bug in `src/world/randomticks/growth.goose` (`tick_bamboo`)**:
   - When `below_cnt == 0` (height 1 stalk), `tick_bamboo` assigned `leaves=small` instead of vanilla `leaves=none`.
   - When `below_cnt == 1` and the block below had `leaves != none`, `tick_bamboo` unconditionally downgraded `y - 1` to `leaves=small`; in Vanilla `BambooStalkBlock.growBamboo`, `y - 1` is downgraded to `small` (and `y - 2` to `none`) only when `y - 2` is also bamboo (`below_cnt >= 2`).
2. **Legacy camelCase gamerule & floating mid-air `y=63/64` rigs in `tools/difftest/scenarios/bp4_bp5_crops.json`**:
   - Scenarios used `gamerule randomTickSpeed` instead of Java `26.3` snake_case `gamerule random_tick_speed`, causing Vanilla to reject the command and remain at speed `3` while LivingWorld ran at `200`/`300`/`400`.
   - All blocks were placed at `y=63`/`64` (123 blocks in mid-air above the `y=-61`/`-60` Java `26.3` superflat surface), causing two floating water sources (`4,63,4` and `24,63,4`) to create 123-block waterfalls (~400+ water flow and grass-to-dirt diffs across all 4 scenarios), causing flowing water at `5,63,4` to erroneously hydrate `9,63,4` (intended to be 5 blocks away and dry), and causing floating `sand` at `25,63,4` and `28,63,4` to fall immediately and break `sugar_cane` and `cactus`.
3. **Uncontained floating ice in Scenario 1 of `tools/difftest/scenarios/bp6_env_randomticks.json`**:
   - `bp6_random_tick_speed_zero_and_fast` placed `ice` at `5,-58,4` floating 2 blocks above the ground next to `glowstone` at `6,-58,4`. When melted under `random_tick_speed 64`, water flooded a 15×15 diamond at `y=-60` and killed ~80 `grass_block` cells at `y=-61`, causing 205/206 diffs in Scenario 2 and ~70/79 diffs in Scenario 3.
4. **Out-of-scope harness/engine issues (logged as ICRs below)**:
   - Scenario 1 commands on Vanilla silently failed before reconnect (`block_updates: {}` on Scenario 1 of both suites).
   - `grass_block[snowy=true/false]` neighbor updates on snow placement/melting.
   - Stochastic random-tick RNG parity when `random_tick_speed > 0`.

## 2. Changes Implemented

- **`src/world/randomticks/growth.goose`**: Fixed `tick_bamboo` leaf progression to match Vanilla `BambooStalkBlock.growBamboo` (`leaves=none` when `below_cnt == 0`; `leaves=small` when `below_cnt >= 1` and `b1` has `leaves=none`; `leaves=large` with `y-1 -> small` and `y-2 -> none` only when `below_cnt >= 2` and `b2` is bamboo). Uses integer `top_leaves_kind` so no slice reference crosses `world::set_block`.
- **`tools/difftest/scenarios/bp4_bp5_crops.json`**: Updated `gamerule randomTickSpeed` → `gamerule random_tick_speed`, grounded all 4 test rigs onto the actual Java `26.3` superflat floor (`y=-61` for embedded water/farmland/sand/dirt/soul_sand/copper, `y=-60` for crops/stems/plants/saplings), added explicit `"ticks"` on `wait` steps, and restored `gamerule random_tick_speed 3` at the end of each scenario. Zero assertions weakened.
- **`tools/difftest/scenarios/bp6_env_randomticks.json`**: Embedded Scenario 1 `ice` (`5,-61,4`) and `glowstone` (`6,-61,4`) in the `y=-61` floor so melting stays contained in-place (matching Scenario 4's boxed ice design) without flooding Scenarios 2–6. Zero assertions weakened.

## 3. Live Java 26.3 Oracle Difftest Results (Before vs After)

Command (`--oracle-memory 512M --oracle-step 5`, ports `24501-24533`):
```bash
python -X utf8 tools/difftest/difftest.py --use-oracle --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar --oracle-memory 512M --oracle-step 5 --lw-bin D:\LivingWorld-New\.cache\tmp\lw\W6-PHYS-02\livingworld.exe --scenario <suite> --out <out>
```

### Provenance & Trace Hashes
- **Java 26.3 Oracle JAR SHA1**: `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`
- **Baseline LivingWorld Binary SHA256**: `8a9a1b8a6c0b193696a91025e8c4c927d4f40fe7239e2603489f98f1122e7c3a`
- **Post-fix LivingWorld Binary SHA256**: `0b1d4fb0ad0a43587d46b6fae4fd27b1ecc70b6515a9dac514412a560e1f79e8`
- **Baseline `bp4_bp5_crops.json` trace SHA256 (prefix)**: `9b67753aa5591c83`
- **Post-fix `bp4_bp5_crops.json` trace SHA256 (prefix)**: `aca40ca383b5a16f`
- **Baseline `bp6_env_randomticks.json` trace SHA256 (prefix)**: `f0d57b72b3c63b49`
- **Post-fix `bp6_env_randomticks.json` trace SHA256 (prefix)**: `8604036dc38e9349`

### Suite 1: `tools/difftest/scenarios/bp4_bp5_crops.json` (**509 → 52 diffs, -89.8%**)

| Scenario | Baseline Diffs | Post-Fix Diffs | Delta | Remaining Diffs Root Cause |
| :--- | :-: | :-: | :-: | :--- |
| `bp4_farmland_hydration_and_drying` | 45 | 4 | -41 | Vanilla Scenario 1 `op DiffBot` race (ICR-01); LW hydrated `8,-61,4`, dried `9,-61,4`→dirt & `20,-61,20` |
| `bp4_crop_growth_speed_and_light_gate` | 138 | 11 | -127 | Pure stochastic random-tick RNG timing (ICR-03) |
| `bp5_sugar_cane_cactus_bamboo_plants` | 149 | 18 | -131 | Pure stochastic random-tick RNG timing; bamboo leaf/thickness states match (`18636→18642→18644→18646`) |
| `bp5_sapling_and_copper_oxidation` | 177 | 19 | -158 | Pure stochastic random-tick RNG timing (`4,-60,24`, `18,-61,24`, `24,-61,24`, `38,-60,4` exact match) |
| **Total (4 scenarios, 0 expect failures)** | **509** | **52** | **-457 (-89.8%)** | |

### Suite 2: `tools/difftest/scenarios/bp6_env_randomticks.json` (**327 → 37 diffs, -88.7%**)

| Scenario | Baseline Diffs | Post-Fix Diffs | Delta | Remaining Diffs Root Cause |
| :--- | :-: | :-: | :-: | :--- |
| `bp6_random_tick_speed_zero_and_fast` | 3 | 5 | +2 | Vanilla Scenario 1 `op DiffBot` race (ICR-01); ice melt contained in-place with zero flood |
| `bp6_leaf_decay_distance_and_persistent` | 206 | 1 | -205 | All 4 leaf-decay blocks match Vanilla 1:1 (`10,-58,4: 0`, `12,-58,4: 292`, `14,-58,4: 140`, `15,-58,4: 270`); 1 carryover cell from Scenario 1 |
| `bp6_grass_and_mycelium_spread_and_death` | 79 | 4 | -75 | Pure stochastic random-tick RNG timing (ICR-03) |
| `bp6_ice_and_snow_layer_melting` | 23 | 11 | -12 | Stochastic timing + `grass_block[snowy=true/false]` neighbor update (ICR-02) |
| `bp6_copper_oxidation_and_waxed_immunity` | 9 | 6 | -3 | Pure stochastic random-tick RNG timing (ICR-03) |
| `bp6_vines_sculk_and_amethyst_bud` | 7 | 10 | +3 | All 9 target blocks match Vanilla 1:1; remaining 10 are carryover + ambient Vanilla sheep grass-eating (`-110,-61,50`, `82,-61,90`) |
| **Total (6 scenarios, 0 expect failures)** | **327** | **37** | **-290 (-88.7%)** | |

## 4. Verification Gate Results (5/5 PASS, 0 Errors, 0 Warnings)

Run with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-PHYS-02\goose_home`:
1. `goose format --check src tests tools livingworld.goose` — **PASS**
2. `goose check livingworld.goose` — **PASS**
3. `goose check tests/run_tests.goose` — **PASS**
4. `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-PHYS-02\livingworld.exe livingworld.goose` — **PASS**
- Additional targeted unit suites:
  - `goose run tests/test_bp4_bp5_crops.goose` — **PASS** (`=== BP4+BP5 ALL TESTS PASSED ===`)
  - `goose run tests/test_bp6_randomticks.goose` — **PASS** (`[PASS] test_bp6_randomticks`)

## 5. Interface Change Requests (ICRs — Outside Owned Paths)

1. **ICR-W6-PHYS-02-01 (`tools/oracle/run_java_oracle.py` & `tools/difftest/difftest.py`)**:
   - In Scenario 1 of both suites, Vanilla records `"block_updates": {}` because `DiffBot` is not pre-opped in `ops.json` before login (`oracle.send_command("op DiffBot")` races with Scenario 1's first commands under `--oracle-step 5`, whereas Scenarios 2..N succeed after reconnect).
   - **Requested fix**: Pre-populate `ops.json` for `DiffBot` (matching `_prepare_lw_workdir` writing `config/ops.txt`) or wait for the `Made DiffBot a server operator` log/permission update before executing Scenario 1 steps.
2. **ICR-W6-PHYS-02-02 (`src/world/world/` & `src/command/world_cmd.goose`)**:
   - Placing or melting `minecraft:snow[layers=1..8]` above `minecraft:grass_block` does not update `grass_block[snowy=true]` / `grass_block[snowy=false]` (observed in `bp6_ice_and_snow_layer_melting` at `8,-61,20`, `10,-61,20`, `16,-61,20`).
   - **Requested fix**: Update `snowy` property on `grass_block` / `mycelium` / `podzol` when a snowy block is placed or removed directly above.
3. **ICR-W6-PHYS-02-03 (`src/world/randomticks/tick.goose`, `src/world/randomticks/tick_helpers.goose`, `tools/difftest/difftest.py`)**:
   - `src/world/randomticks/environment.goose` does not exist on `main` (`c0cff80`); environmental random-tick logic lives in `tick.goose` and `tick_helpers.goose`.
   - When `random_tick_speed > 0`, exact per-block snapshot equality in `difftest.py` cannot reach 0 diffs without matching Vanilla's exact `Xoroshiro128++`/`LegacyRandomSource` stream, per-level LCG seed, and ambient mob AI (e.g., Vanilla sheep eating grass in `bp6_vines_sculk_and_amethyst_bud`). Recommend statistical/property-based or `random_tick_rule_fixture.py`-style verification for stochastic random-tick scenarios.
4. **ICR-W6-PHYS-02-04 (`src/entity/falling.goose` / neighbor support)**:
   - Observed during baseline: when `sand` underneath `sugar_cane` or `cactus` falls as a falling block, LivingWorld leaves `sugar_cane`/`cactus` floating instead of popping them as item drops like Vanilla.
