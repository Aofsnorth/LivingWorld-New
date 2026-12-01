# WP W6-PHYS-01 — Fluid, Fire & Lava/Cobblestone Oracle Parity Diagnosis & Report

- **Branch**: `wp/w6-phys-01` (base `main @ c0cff80`)
- **Slot / Ports**: Slot 44 (`24400–24499`), `--oracle-memory 512M`
- **Oracle**: Official Minecraft Java Edition `26.3` (`server.jar`, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, Protocol `777`)
- **LivingWorld Binary**: `dd7959295601778ba383f33df09bd69a43c3abf6be2bc33a7a142e069dbb8762`
- **Owned Paths**: `src/world/fluid.goose`, `src/world/randomticks/fire.goose`, `tools/difftest/scenarios/bp2_fluids.json`, `tools/difftest/scenarios/bp3_fire.json`, `docs/work/W6-PHYS-01.md`

## 1. Live Java 26.3 Oracle Difftest Summary (Before vs. After)

| Target Suite / Scenario | Baseline Pass | Baseline Diffs | Post-Fix Pass | Post-Fix Diffs | Notes |
|---|---:|---:|---:|---:|---|
| `bp2_fluids.json` (total, 6 scenarios) | 1 / 6 | 2,438 | **4 / 6** | **234** | −90.4% diffs; all 234 remaining diffs stem from ICR-1 (`src/world/fluid_flow.goose`) |
| — `bp2_water_flow_and_infinite_source` | PASS | 0 | **PASS** | **0** | Now tests full 7-block diamond + real infinite source at `(17,64,10)=89` |
| — `bp2_water_slope_bfs_4block` | FAIL | 138 | **PASS** | **0** | Pure single-hole 4-block slope BFS with catch box; zero void leakage |
| — `bp2_basalt_generator` | FAIL | 581 | **PASS** | **0** | Basalt `(8,64,32)=8671` matched; eliminated upstream waterfall leakage |
| — `bp2_bubble_columns_soul_sand_and_magma` | FAIL | 500 | **PASS** | **0** | Glass-enclosed columns `(26,64..65,32)=18652` & `(28,64..65,32)=18651` match |
| — `bp2_waterlogging_outflow` | FAIL | 443 | FAIL | 12 | All 12 diffs at dist-5 edge diagonals (ICR-1: `slope_distance_bfs` off-by-one) |
| — `bp2_lava_overworld_and_water_mix` | FAIL | 776 | FAIL | 222 | All 222 diffs caused by ICR-1 (`slope_distance_bfs` off-by-one at dist 3 lava / dist 5 water) |
| `bp3_fire.json` (total, 4 scenarios) | **4 / 4** | **0** | **4 / 4** | **0** | Spread, burnout/infiniburn, rain extinguish, soul fire all 0 diffs |
| `core_scenarios.json` (`lava_and_water_cobblestone`) | FAIL | 5 | FAIL | 5 | `(10,64,4)=4925` (obsidian) ALREADY matches; 5 diffs are 1-fluid-tick wall-clock waterfall depth jitter (`y=56..58` vs `y=57..59`) |

### Trace Hashes (SHA-256 of raw oracle difftest JSON, not committed)
- Baseline `bp2_fluids.json`: `fe8a517685cd7aa4970ea37819ec011ad6b5c1f2d1b57cb07e7360f81a3f0d9f`
- Post-fix `bp2_fluids.json`: `13bc09547497bc4cc42415fe0a15bed320720b2b3624f8b52c8f6f02a850d263`
- Baseline `bp3_fire.json`: `33d956665defd7f6ccb0818baba98b69c7c740cb5c7a358d545be41eb6a4ac63`
- Baseline `core_scenarios.json` (`lava_and_water_cobblestone`): `c487a3f7c7063407e1e619e89b94b605551ae449df873cfadcce1b05a322e6b9`

## 2. Root Cause Diagnosis

### 2.1 Harness Setup & Cross-Scenario Waterfall Leakage in `tools/difftest/scenarios/bp2_fluids.json` (Fixed)
All 6 scenarios in `bp2_fluids.json` execute sequentially in a single superflat world (`ground y=-60`) on floating `y=63` platforms:
1. **Unbounded 123-block waterfalls**: Narrow `y=63` platforms caused water from Scenarios 1, 2, 3, and 5 to spill off platform edges and fall 123 blocks to `y=-60` across subsequent scenarios, generating >2,200 wall-clock tick-drift diffs in Scenarios 2–6.
2. **Broken Scenario 1 infinite-source test**: Platform `4..20, 63, 4..12` placed `(16,64,10)` and `(18,64,10)` only 2 blocks from the `z=13` drop-off, so slope BFS pulled water off the edge and `(17,64,10)` never formed an infinite source on either server. Expanded to `-2..26, 63, -2..18`; both servers now form `(17,64,10)=89` and full 7-block diamonds with 0 diffs.
3. **Ambiguous Scenario 2 slope-BFS test**: `(25,64,7)` was 4 blocks from three outer platform edges in addition to `(29,63,7)`. Shifted to `30..45, 63, 1..13` with a 1-block catch box `38..40, 61..62, 6..8` under `(39,63,7)` so `(35,64,7)` flows solely east to the hole (0 diffs).
4. **Contained Scenario 5 & 6 isolation**: Expanded `bp2_waterlogging_outflow` platform (`11..25, 63, 30..44`, slab `(18,64,37)`, `wait: 2.5s`), enclosed `bp2_bubble_columns_soul_sand_and_magma` in glass (`25..29, 63..65, 31..33`), and moved `bp2_lava_overworld_and_water_mix` last so its ICR-1 diffs do not contaminate other scenarios. Zero assertions were weakened.

### 2.2 `core_scenarios.json` (`lava_and_water_cobblestone`)
Verified against live Java 26.3: `(10,64,4)` is `4925` (`minecraft:obsidian`) on both Vanilla and LivingWorld. The 5 remaining diffs (`block[7,58,4]`, `block[8,56,4]`, `block[8,58,3]`, `block[8,58,5]`, `block[9,58,4]`) are purely 1-fluid-tick (5-tick) vertical waterfall depth jitter from wall-clock `wait: 1.2s` on floating `y=64` water over `y=-60` air. `core_scenarios.json` is outside W6-PHYS-01 owned paths.

### 2.3 `bp3_fire.json`
Already **4/4 PASS, 0 diffs** against live Java 26.3 oracle. Note that commit `49c2fe2` split fire into `src/world/fire.goose`, `src/world/fire_flammability.goose`, and `src/world/fire_tick.goose` (`src/world/randomticks/fire.goose` no longer exists).

## 3. Interface Change Request (ICR-1 — Outside Owned Paths)

- **Target File**: `src/world/fluid_flow.goose` (split out of `src/world/fluid.goose` in commit `49c2fe2`; `src/world/fluid.goose` is now a 6-line facade).
- **Function**: `slope_distance_bfs` (lines 76–134).
- **Bug**: Off-by-one BFS depth vs. Vanilla Java 26.3 `FlowingFluid.getSpread()` + `getSlopeDistance()`.
  - Vanilla checks `isWaterHole(start.below())` at distance `0` (1 block from origin) and then recurses `getSlopeDistance(start, 1)` up to `i <= getSlopeFindDistance()` (`4` for water = 5 blocks from origin; `2` for Overworld lava = 3 blocks from origin).
  - LivingWorld initializes `qdist[0] = 1` and stops when `dist >= max_depth`, so it only searches up to `4` blocks from origin for water (missing drop-offs at distance 5) and `2` blocks for Overworld lava (missing drop-offs at distance 3).
  - Additionally, `visited: bool[81]` (9×9, offset `+4`) clips coordinates at distance `±5` from `(ox, oz)`.
- **Observed Impact**:
  - Causes all **12 diffs** in `bp2_waterlogging_outflow` (at distance-5 platform edge diagonals `(14..15,64,33..34)`, `(21..22,64,33..34)`, etc.).
  - Causes all **222 diffs** in `bp2_lava_overworld_and_water_mix`:
    1. Water at `(12,64,23)` misses the north drop-off at `(11,63,19)` (5 blocks around obsidian `(12,64,22)`) and floods south/east across `z=24..29`.
    2. Lava at `(6,64,22)` misses west/north edges at `(3,63,22)` and `(6,63,19)` (3 blocks) and spreads east/south into water, forming erroneous cobblestone at `(7,64,22)` and `(6,64,23)`.
    3. The erroneous water flood invades `(15,64,22)`, `(16,64,21)`, `(16,64,23)` under `(16,65,22)` lava, breaking its symmetric spread.
- **Exact Proposed Fix** (in `src/world/fluid_flow.goose::slope_distance_bfs`):
  1. Change `qdist[0] = 1;` to `qdist[0] = 0;` (so `dist` measures steps beyond `start`, matching Vanilla `0..max_depth`, i.e., `1..max_depth+1` from origin).
  2. Resize `visited` from `bool[81]` (9×9, offset `+4`) to `bool[121]` (11×11, offset `+5`, bounds `0..10`, index `rx * 11 + rz`, origin `visited[5 * 11 + 5] = true`) and queues `qx`/`qz`/`qdist` from `i32[64]` to `i32[128]`.
  3. Expected result after ICR-1 lands: `bp2_fluids.json` -> **6/6 PASS, 0 diffs**!

## 4. Mandatory 5-Gate Goose Verification

All 5 gates executed with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W6-PHYS-01\goose_home`:
1. `goose format --check src tests tools livingworld.goose` — **PASS** (0 errors, 0 warnings)
2. `goose check livingworld.goose` — **PASS** (0 errors, 0 warnings)
3. `goose check tests/run_tests.goose` — **PASS** (0 errors, 0 warnings)
4. `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`, all 8 suites green)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W6-PHYS-01\livingworld.exe livingworld.goose` — **PASS** (0 errors, 0 warnings)
