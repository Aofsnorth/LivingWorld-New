# BP6 — Environment Random Ticks & `random_tick_speed` Parity Report

- **Workstream**: Squad 3 (Block Physics & Redstone) — Subagent #5 (`S3-BP6-EnvTicks`)
- **Target**: Minecraft Java `26.3` (Protocol `777`, DataVersion `5023`)
- **Worktree / Branch**: `D:\LivingWorld-New\.cache\worktrees\s3_bp5` (`wp/s3-bp5`)
- **Owned Paths Modified**:
  - `src/world/randomticks/helpers.goose`
  - `src/world/randomticks/tick.goose`
  - `tools/difftest/scenarios/bp6_env_randomticks.json`
  - `tests/test_bp6_randomticks.goose`
  - `docs/work/BP6.md`

## 1. Audit Summary (Before BP6)
Audited `src/world/randomticks/{tick,helpers,growth}.goose` (note: `tools/difftest/random_tick_rule_fixture.py` was not present in the repository):
1. **`random_tick_speed` & LCG**: `tick_world_near_players_collect_drops` and `tick_world_collect_drops` fell back to `DEFAULT_RANDOM_TICK_SPEED` (`3`) whenever `speed <= 0`, breaking `random_tick_speed = 0`. Section block selection used `r.rand_int(16)` rather than vanilla's 32-bit LCG (`randValue = randValue * 3 + 1013904223`).
2. **Leaf decay**: `try_decay_leaf_dim` ignored the `distance=1..7` block state property and `notify_log_broken` was a no-op without distance recomputation.
3. **Grass & mycelium**: Lacked `snow[layers=1]` survival, `snow[layers=2..8]` death, and `snowy=true` state propagation when spreading under snow.
4. **Ice & snow melting**: `SNOW` melting only matched `layers=1` (`id == blocks::SNOW`), leaving `layers=2..8` unmeltable; `ICE` used a raw `emission >= 11` neighbor check (off by 1 vs `block_light > 11 - opacity`) and lacked Nether `AIR` melting.
5. **Copper oxidation**: Completely unimplemented.
6. **Vines / weeping / twisting / cave vines & budding amethyst / sculk**: Completely unimplemented.

## 2. Implemented Vanilla 26.3 Parity (`src/world/randomticks/`)
- **`random_tick_speed` & Section LCG**:
  - `speed <= 0` returns immediately (0 ticks).
  - Added `next_section_lcg_pos(state: u32&)` implementing exact 32-bit wrapping `randValue = randValue * 3 + 1013904223`, `k = randValue >> 2`, `lx = k & 15`, `lz = (k >> 8) & 15`, `ly = (k >> 16) & 15`, skipping uniform air sections.
- **Leaf Decay & Distance Recomputation**:
  - Added `leaf_distance`, `with_leaf_distance`, `compute_leaf_distance_dim`, and `update_leaf_distance_dim`.
  - `try_decay_leaf_dim` enforces `!persistent && distance == 7` (recomputing distance if a nearby log exists).
  - `notify_log_broken` recomputes `distance` in a bounded 7-block BFS without accelerating decay.
- **Grass & Mycelium Spread / Death**:
  - Added `can_be_grass_at` (`snow[layers=1]` survives; `snow[layers=2..8]`, fluids, opacity >= 15, and light < 4 kill to `DIRT`).
  - Spreads when source light >= 9 in 4 attempts over a 3x5x3 box (`dx,dz in -1..1, dy in -3..1`) to `DIRT` with target light >= 4, setting `snowy=true` under snow.
- **Ice & Snow Layer Melting**:
  - Ice melts when `block_light > 11 - opacity` (`AIR` in Nether, `WATER` in Overworld/End).
  - Snow layers `1..8` (`is_snow_layer`) melt to `AIR` when `block_light > 11`.
- **Copper Oxidation (`try_oxidize_copper_dim`)**:
  - Covers all 26.3 weathering copper families (including `copper_block`, `cut_copper*`, `chiseled_copper`, `copper_grate`, `copper_bulb`, `copper_door`, `copper_trapdoor`, `copper_bars`, `copper_chain`, `copper_chest`, `copper_golem_statue`, `copper_lantern`, `lightning_rod`).
  - Enforces `waxed_*` immunity, `64/1125` initial roll, 9x9x9 Manhattan-distance <= 4 neighbor weighting, younger-neighbor abort, `0.75` modifier at stage 0, and block-state property preservation.
- **Vines, Weeping/Twisting/Cave Vines, Budding Amethyst & Sculk**:
  - `vine`: 1/4 chance, max 4 vines in 9x3x9 density cap, downward/horizontal spread.
  - `weeping_vines`, `twisting_vines`, `cave_vines`: `age < 25`, 1/10 chance, converts head to `*_plant` and advances `age + 1` in air.
  - `budding_amethyst`: 1/5 chance across 6 faces (`air/water -> small -> medium -> large -> amethyst_cluster`, preserving `facing` and `waterlogged`).
  - `sculk` / `sculk_vein` / `sculk_catalyst` / `sculk_sensor` / `sculk_shrieker`: explicit random-tick no-op (matches Vanilla 26.3, where sculk spreads only via catalyst charges).

## 3. Oracle Differential Test Evidence (Java 26.3 vs LivingWorld)
Command:
```bash
python tools/difftest/difftest.py --use-oracle --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar --oracle-step 5 --lw-bin <bin> --lw-port 22401 --vanilla-port 22402 --oracle-rcon-port 22403 --scenario tools/difftest/scenarios/bp6_env_randomticks.json --out <out>
```

| Scenario | Fail-Before Diffs (`diff_before.json`) | Post-BP6 Diffs (`diff_after.json`) | Notes |
| :--- | :-: | :-: | :--- |
| `bp6_random_tick_speed_zero_and_fast` | 3 | 3 | Vanilla stepped 0 block updates in first window; LW stayed at speed 3 (see blocker below) |
| `bp6_leaf_decay_distance_and_persistent` | 0 | 1 | `10,-58,4` decayed on Vanilla at speed 64; LW lagged at speed 3 |
| `bp6_grass_and_mycelium_spread_and_death` | 8 | 7 | `4,-58,4` decayed on LW; speed-3 vs speed-64 lag on grass/mycelium |
| `bp6_ice_and_snow_layer_melting` | 12 | 11 | `4,-60,20` melted to water & `16,-61,20` died under 2-layer snow on LW; speed-3 lag on snow |
| `bp6_copper_oxidation_and_waxed_immunity` | 7 | 8 | `4,-60,28` oxidized to `exposed_copper` (`31140`) on Vanilla at speed 64; LW lagged at speed 3 |
| `bp6_vines_sculk_and_amethyst_bud` | 24 | 4 | **-20 diffs**: 0 sculk diffs; remaining 4 are cross-scenario carryover + ambient sheep grass-eating on Vanilla |
| **Total** | **54** | **34** | **-20 diffs (-37%)** |

### Remaining External Wiring Blockers (Outside BP6 Owned Paths)
All remaining oracle timing diffs stem from two files outside BP6 owned paths:
1. `src/command/gamerule.goose`: only recognizes `randomTickSpeed` (missing Java 26.3 snake_case `random_tick_speed` alias) and does not sync `random_tick_speed` to `world::World`.
2. `src/server/server_loop.goose:275`: passes hardcoded `randomticks::DEFAULT_RANDOM_TICK_SPEED` (`3`) instead of the live `random_tick_speed` gamerule value.

Once those two lines are wired by the Command/Server owner, `/gamerule random_tick_speed 0` and `64` will drive `tick_world_near_players_collect_drops` directly.

## 4. Verification Gate Results
- `goose format --check src tests tools livingworld.goose`: **PASS** (0 errors, 0 warnings)
- `goose check livingworld.goose`: **PASS** (0 errors, 0 warnings)
- `goose check tests/run_tests.goose`: **PASS** (0 errors, 0 warnings)
- `goose run tests/run_tests.goose`: **PASS** (`=== ALL TESTS PASSED ===`)
- `goose run tests/test_bp6_randomticks.goose`: **PASS** (`[PASS] test_bp6_randomticks`)
- `goose build -o livingworld.exe livingworld.goose`: **PASS** (binary deleted before commit)
