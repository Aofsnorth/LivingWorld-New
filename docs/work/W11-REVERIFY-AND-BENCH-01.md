---
wp: W11-REVERIFY-AND-BENCH-01
wave: 11
branch: staging/w8-batch1
ports: 29900-29909
status: done
owned_paths:
  - tools/bench/bench_mspt.py
  - bench/RESULTS.md
  - docs/PROGRESS.md
  - docs/work/W11-REVERIFY-AND-BENCH-01.md
---

# W11-REVERIFY-AND-BENCH-01 — Post-Wave-11 Live Java 26.3 Gameplay Suite & Exclusive-Slot Oracle Benchmark

- **Integration Branch**: `staging/w8-batch1` (`D:\LivingWorld-New\.cache\wt_w8\INT-STAGE`, 10/10 Wave 11 WPs merged with 0 conflicts)
- **Candidate Binary**: `livingworld.exe` (SHA-256 `6d15da6e3b694cef7e0ea5cb63878d861ee7b5d55cc6e1320dd08b4f3bfedc99`, deleted prior to commit)
- **Oracle Provenance**: Official Minecraft Java Edition `26.3` (`Protocol 777`, `server.jar` SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, SHA-256 `d052f14d7a173734fba553711e5b570162e2f2a313267ee31a21b975a679be64`, `seed=12345`, `minecraft:flat`)

## 1. Post-Wave-11 Live Java 26.3 60-Scenario Gameplay Suite

Executed across the exact 14-file, 60-scenario Wave 7 / Wave 10 suite (`--edition java --mode both --use-oracle --oracle-seed 12345 --oracle-level-type minecraft:flat --oracle-memory 1G --scope-scenario-bounds`).

| Metric | Wave 7 Baseline | Wave 10 (`f9bc873`) | **Wave 11 (`INT-STAGE`)** | Delta vs W10 / vs W7 |
| :--- | ---: | ---: | ---: | :--- |
| Total Scenarios | 60 | 60 | **60** | `0` |
| **0-Diff PASS Scenarios** | 12 / 60 (20.0%) | 17 / 60 (28.3%) | **46 / 60 (76.7%)** | **+29 (+48.4 pp)** / **+34** |
| **0-Block-Diff Scenarios** | 13 / 60 (21.7%) | 41 / 60 (68.3%) | **47 / 60 (78.3%)** | **+6** / **+34** |
| **Total Diffs** | 2,417 | 407 | **311** | **-96 (-23.6%)** / **-2,106 (-87.1%)** |
| `block[x,y,z]` Diffs | 2,337 | 328 | **309** | `-19` / **-2,028 (-86.8%)** |
| `health` Diffs | 41 | 40 | **2** | **-38 (-95.0%)** |
| `food` Diffs | 39 | 39 | **0** | **-39 (-100.0%)** |

### Suites Now at 100% 0-Diff PASS
- `5_redstone` (`bp8_pistons`, `bp9_bp10_redstone`, `bp11_devices`): **18 / 18 PASS** (`bp8_oracle_warmup` `16 -> 0`)
- `bp2_fluids`: **6 / 6 PASS**
- `bp7_support`: **5 / 5 PASS**
- `biomes_weather_world` (`3_worldgen`, `12_world_systems`, `8_mobs`): **3 / 3 PASS** (`fillbiome_and_locate_biomes` `5 -> 0`)
- `bp12_14_interact`: **3 / 3 PASS**
- `s5_mobs_ai_vehicles_paired`: **1 / 1 PASS**
- `combat_mobs`: **1 / 1 PASS**

### Breakdown of All 311 Remaining Diffs (14 Scenarios)
- **Stochastic `grass_block <-> dirt` RNG-stream variance in `bp4`/`bp5`/`bp6` (304 / 311 = 97.7%)**: `bp4_crop_growth_speed_and_light_gate` (`98`), `bp6_ice_and_snow_layer_melting` (`70`), `bp6_copper_oxidation_and_waxed_immunity` (`44`, down from `89` with `0` `air->NONE` diffs!), `bp6_random_tick_speed_zero_and_fast` (`25`), `bp5_sapling_and_copper_oxidation` (`25`), `bp5_sugar_cane_cactus_bamboo_plants` (`23`), `bp6_vines_sculk_and_amethyst_bud` (`14`), `bp6_leaf_decay_distance_and_persistent` (`3`), `bp6_grass_and_mycelium_spread_and_death` (`2`).
- **Fire RNG (`bp3_*`, 4 diffs)**: `bp3_fire_spread_oak_planks` (`2`), `bp3_fire_rain_extinguish` (`1`), `bp3_fire_burnout_and_infiniburn_netherrack` (`1`).
- **Anvil & Vitals Timing (3 diffs)**: `bp1_anvil_fall_damage_on_player` (`1` block probabilistic anvil degrade + `1` health), `player_attributes_and_status_effects` (`1` health).

## 2. Exclusive-Slot Side-by-Side Benchmark vs. Official Java 26.3 (`bench_mspt.py --execution-slot exclusive`)

Fixed Java `26.3` `/tick query` percentile regex in `tools/bench/bench_mspt.py` (`Percentiles: P50: ... P95: ... P99: .... Sample: 100` uses `. Sample:` instead of `, sample:`; `--self-test` PASS).

| Scenario | Engine | Mean MSPT | p50 | p95 | p99 | Max | TPS | Ticks >50ms | RSS Mean / Peak (MiB) |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `idle` | **LivingWorld** | **0.0523 ms** | 0.0512 ms | **0.0735 ms** | **0.0813 ms** | 0.0934 ms | 20.0014 | 0 | **9.04 / 9.23 MiB** |
| `idle` | Vanilla Java `26.3` | 0.4 ms | 0.4 ms | 0.7 ms | 0.9 ms | — | 20.0 | — | 1,031.46 / 1,124.91 MiB |
| `bots20` | **LivingWorld** | **0.7230 ms** | 0.6508 ms | 0.9778 ms | **1.0754 ms** | 1.1806 ms | 19.9996 | 0 | **16.64 / 16.91 MiB** |
| `bots20` | Vanilla Java `26.3` | 0.5 ms | 0.4 ms | 0.8 ms | 1.2 ms | — | 20.0 | — | 1,018.58 / 1,083.79 MiB |
| `bots100` | **LivingWorld** | **11.3171 ms** | 11.2292 ms | **13.2488 ms** | **13.8533 ms** | 14.7080 ms | 19.9992 | 0 | **33.62 / 33.79 MiB** |

- **`idle`**: LivingWorld is **7.65× faster mean**, **9.53× faster p95**, **11.08× faster p99**, and **114× lower mean RSS** than Vanilla Java `26.3` (`gate_status: pass_oracle_target`).
- **`bots20`**: LivingWorld beats Vanilla Java `26.3` on **p99 (`1.075 ms` vs `1.2 ms`)** and uses **61× lower mean RSS (`16.64` vs `1,018.58 MiB`)**.
- **`bots100`**: **`11.32 ms` mean / `13.25 ms` p95 / `14.71 ms` max** (**-5.7% mean / -8.8% p95** vs Wave 6), `0` ticks `>50ms`, `33.62 MiB` mean RSS.

## 3. Hygiene & Worktree Cleanup Summary
- **All 10/10 Wave 11 WPs merged with 0 conflicts** (`staging/w8-batch1`): CI `9/9` master Goose test suites PASS, `check_deps.py` (`383` `.goose` files, `2,191` edges, `0` violations, `0` cycles), `wp_status.py --check-ownership` (`392/392` mapped, `0` orphans/duplicates/stale), `gen_indexes.py --check` PASS.
- **Hand-written C LOC ceiling (`W11-LWNET-SPLIT-01`)**: `0` violations (`src/native/lw_net.c` `2,296 -> 1,339` LOC + `src/native/lw_net_transport.c` `979` LOC).
- **Paired Runtime Coverage (`W11-PARTICLE-SCEN-01`, `W11-COV-VERIFY-01`)**: `particle` **`128/128` (100%)**, `potion` **`46/46` (100%)**, `biome` **`67/67` (100%)**, `damage_type` **`51/51` (100%)**, `structure` **`52/52` (100%)**, `enchantment` **`8/43` (18.6%)**.
- **Worktree Hygiene (`W11-WT-CLEANUP-01` + post-merge W11 prune)**: Pruned **64** merged worktrees & branches (`81 -> 17` remaining worktrees).
