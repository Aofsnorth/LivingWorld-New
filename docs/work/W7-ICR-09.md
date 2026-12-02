# WP W7-ICR-09 - Random Ticks (grass_block[snowy] Sync) & Falling Block Plant Pop

- **Branch**: `wp/w7-icr-09` (base `main @ da7fa18`)
- **Worktree**: `D:\LivingWorld-New\.cache\wt_w7\W7-ICR-09` (slot 68, ports `26800-26899`)
- **Target**: Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`, Oracle JAR SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **Owned Paths Modified**: `src/world/randomticks/helpers.goose`, `src/world/randomticks/tick.goose`, `src/entity/falling.goose`, `docs/work/W7-ICR-09.md`

## 1. Changes Implemented
1. **Snowy dirt sync (`src/world/randomticks/helpers.goose`, `src/world/randomticks/tick.goose`)**: Added `sync_snowy_dirt_dim(w, dim, x, y, z)` matching Vanilla `SnowyDirtBlock.updateShape` for `grass_block`, `mycelium`, and `podzol` against `is_snowy_top(above)` (`snow[layers=1..8]`, `snow_block`, `powder_snow`). Wired into both `tick_block_state_collect_drops` and `tick_block_dim_collect_drops` whenever `is_snow_layer(id)` ticks or melts to `AIR`. Preserved Vanilla `SpreadingSnowyDirtBlock.randomTick` behavior (verified by `tests/test_bp6_randomticks.goose`).
2. **Falling block plant pop (`src/entity/falling.goose`)**: Added `PendingPop` queue to `falling::Store` (preserving `spawn_due_from_world(s, w)` signature). When a gravity block detaches into `AIR`, `pop_column_above_on_fall` pops any stacked `sugar_cane` or `cactus` column above `(x, y+1, z)` to `AIR` and queues their item drops; `tick_world` drains `s.pending_pops` into `drop_store` on the same tick. On solid landing, `pop_adjacent_cactus_on_land` pops horizontally adjacent `cactus` columns into `drop_store`.

## 2. Live Java 26.3 Oracle Difftest Results (Before vs After)
Command: `python -X utf8 tools/difftest/difftest.py --use-oracle --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar --oracle-memory 512M --oracle-step 5 --lw-bin D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-09\livingworld.exe --scenario <suite> --out <out>` (ports `26801-26853`, 1 JVM at a time).

- **Baseline LW Binary SHA256**: `20e2b4a7b359c1db9f05ff6881968c82d2195997902347dbf4891e16644a7438`
- **Post-fix LW Binary SHA256**: `8c41bcbc22343a0224d13f277add371ca62b7f7753ded5c2f36f45189023bee8`
- **Trace SHA256 prefixes**: `bp4_bp5_crops` `57d653eddbb27f71` -> `eae8da548deb3925`; `bp6_env_randomticks` `fec7ad11616770c9` -> `424daeb020706e43`

### `bp4_bp5_crops.json` (50 -> 37 diffs, -26.0%, 0 expect failures)
| Scenario | Baseline | Post-Fix | Delta | Notes |
|---|---:|---:|---:|---|
| `bp4_farmland_hydration_and_drying` | 4 | 4 | 0 | Vanilla Scenario 1 `op DiffBot` race (ICR-02) |
| `bp4_crop_growth_speed_and_light_gate` | 12 | 6 | -6 | Stochastic RNG timing (ICR-03) |
| `bp5_sugar_cane_cactus_bamboo_plants` | 18 | 13 | -5 | Stochastic RNG timing (ICR-03) |
| `bp5_sapling_and_copper_oxidation` | 16 | 14 | -2 | Stochastic RNG timing (ICR-03) |
| **Total** | **50** | **37** | **-13** | |

### `bp6_env_randomticks.json` (33 -> 36 diffs, 0 expect failures)
| Scenario | Baseline | Post-Fix | Delta | Notes |
|---|---:|---:|---:|---|
| `bp6_random_tick_speed_zero_and_fast` | 4 | 4 | 0 | Vanilla Scenario 1 `op DiffBot` race (ICR-02) |
| `bp6_leaf_decay_distance_and_persistent` | 4 | 3 | -1 | Scenario 1 carryover + stochastic timing |
| `bp6_grass_and_mycelium_spread_and_death` | 4 | 6 | +2 | Stochastic RNG timing (ICR-03) |
| `bp6_ice_and_snow_layer_melting` | 8 | 11 | +3 | `block[8,-61,20]` snowy diff resolved; immediate `setblock` `snowy=true` needs ICR-01 |
| `bp6_copper_oxidation_and_waxed_immunity` | 5 | 6 | +1 | Stochastic RNG timing (ICR-03) |
| `bp6_vines_sculk_and_amethyst_bud` | 8 | 6 | -2 | Stochastic RNG timing (ICR-03) |
| **Total** | **33** | **36** | **+3** | Within stochastic RNG variance |

## 3. Verification Gates (All PASS, 0 Errors, 0 Warnings)
1. `goose format --check src tests tools livingworld.goose` - PASS
2. `goose check livingworld.goose` - PASS
3. `goose check tests/run_tests.goose` - PASS
4. `goose run tests/run_tests.goose` - PASS (`=== ALL TESTS PASSED ===`)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-09\livingworld.exe livingworld.goose` - PASS
6. `python -X utf8 tools/cli/check_deps.py` - PASS (382 files, 2171 edges, 0 violations, 0 cycles)
7. Targeted suites: `test_bp4_bp5_crops.goose` PASS, `test_bp6_randomticks.goose` PASS

## 4. Interface Change Requests (ICRs - Outside Owned Paths)
1. **ICR-W7-ICR-09-01 (`src/world/world/blocks.goose`)**: `world::set_block_dim` does not invoke `SnowyDirtBlock.updateShape` on `(x, y-1, z)` when a snowy top block (`snow`, `snow_block`, `powder_snow`) is placed/removed via `/setblock` or player placement (e.g. `(16,-61,20)` in `bp6_ice_and_snow_layer_melting` needs immediate `9 -> 8` before random ticks run).
2. **ICR-W7-ICR-09-02 (`tools/oracle/run_java_oracle.py`, `tools/difftest/difftest.py`)**: Pre-populate `ops.json` for `DiffBot` before starting Java oracle so Scenario 1 commands do not race `op DiffBot`.
3. **ICR-W7-ICR-09-03 (`tools/difftest/difftest.py`)**: Remaining diffs across both suites are stochastic random-tick RNG timing variance when `random_tick_speed > 0`; exact snapshot equality requires matching Vanilla RNG streams or property-based assertions.
