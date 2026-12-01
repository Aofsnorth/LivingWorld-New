# WP W7-PHYS-FLUIDS-01 — Fluid Slope-BFS Opposite-Liquid Drop-Off Parity (`bp2_fluids.json` 6/6 PASS, 0 Diffs)

- **Branch**: `wp/w7-phys-fluids-01` (base `main @ da7fa18`)
- **Worktree**: `.cache/wt_w7/W7-PHYS-FLUIDS-01`
- **Ports / Oracle Heap**: `27401–27413` (range `27400–27499`), `--oracle-memory 512M`
- **Oracle**: Official Minecraft Java Edition `26.3` (`server.jar`, SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`, Protocol `777`, Data Version `5023`, Data Pack `121.0`)
- **Baseline LivingWorld Binary SHA-256**: `c476e822f547874465e48bbb84d2629e5ecfd9553fc2862292f990ee975a6f05`
- **Post-Fix LivingWorld Binary SHA-256**: `48f3e184fe7147aa0c5460bd632fa0f53b82a4aac86991152b95d37b4945719d`
- **Owned Files**: `src/world/fluid.goose`, `src/world/fluid_flow.goose`, `docs/work/W7-PHYS-FLUIDS-01.md`
- **Modified Files**: `src/world/fluid_flow.goose`, `docs/work/W7-PHYS-FLUIDS-01.md`

## 1. Live Java 26.3 Oracle Difftest Summary (Before vs. After)

| Scenario (`tools/difftest/scenarios/bp2_fluids.json`) | Baseline Pass | Baseline Diffs | Post-Fix Pass | Post-Fix Diffs | Notes |
|---|---:|---:|---:|---:|---|
| **Total (`bp2_fluids.json`, 6 scenarios)** | **5 / 6** | **4** | **6 / 6** | **0** | All 4 residual diffs closed |
| `bp2_water_flow_and_infinite_source` | PASS | 0 | **PASS** | **0** | Full 7-block diamond + infinite source `(17,64,10)=89` |
| `bp2_water_slope_bfs_4block` | PASS | 0 | **PASS** | **0** | Single-hole 4-block slope BFS |
| `bp2_basalt_generator` | PASS | 0 | **PASS** | **0** | Basalt `(8,64,32)=8671` |
| `bp2_waterlogging_outflow` | PASS | 0 | **PASS** | **0** | Waterlogged oak slab outflow |
| `bp2_bubble_columns_soul_sand_and_magma` | PASS | 0 | **PASS** | **0** | Soul sand upward / magma downward columns |
| `bp2_lava_overworld_and_water_mix` | FAIL | 4 | **PASS** | **0** | `block[16,64,21]` (`113` vs `0`) + 3 waterfall tail diffs closed |

### Raw Oracle Difftest Trace Hashes (SHA-256, not committed)
- **Baseline** (`5/6 PASS, 4 diffs`, ports `27401`/`27402`/`27403`): `8f940c9420c21dc999017cdbcb408f7a15d6ee77d9410b9cd6912bd19fd6499e`
  - Residual diffs:
    - `block[16,64,21]`: reference `113` (`lava[level=8]`), candidate `0` (`air`)
    - `block[11,44,19]`: reference `97` (`water[level=8]`), candidate `null`
    - `block[12,43,19]`: reference `97` (`water[level=8]`), candidate `null`
    - `block[13,44,19]`: reference `97` (`water[level=8]`), candidate `null`
- **Post-Fix** (`6/6 PASS, 0 diffs`, ports `27411`/`27412`/`27413`): `77e7592cc76e58a0c37dd5454c2f29c8d276edaa20993be71a7b9b843b20a581`

## 2. Root Cause & Fix

### Root Cause
In `bp2_lava_overworld_and_water_mix`, `(16,64,22)` starts as a water source and `(16,65,22)` starts as a lava source:
1. During ticks `5..25`, water at `(16,64,22)` flows north toward the platform edge (`(16,64,21) -> (16,64,20) -> (16,64,19)`).
2. At tick `30`, lava at `(16,65,22)` flows down onto `(16,64,22)`, turning it into `minecraft:stone`.
3. At tick `60`, `(16,65,22)` attempts to spread horizontally across `y=65`. Its east, west, and south neighbors (`(17,65,22)`, `(15,65,22)`, `(16,65,23)`) sit over `minecraft:air`, while its north neighbor `(16,65,21)` still sits over draining flowing water at `(16,64,21)`.
4. In Vanilla Java `26.3` (`FlowingFluid.isWaterHole`), a block below counts as a drop-off hole whenever it is the same fluid **or** `canHoldFluid` returns `true` (which is `true` for opposite pure liquids — `minecraft:water` below lava and `minecraft:lava` below water — since `LiquidBlock` has `blocksMotion() == false` and is not a `LiquidBlockContainer`).
5. In LivingWorld, `slope_distance_bfs` checked `is_water_hole(below, is_lava)`, which returned `false` for opposite liquids because `can_flow_into(below, is_lava)` rejects opposite fluids. Consequently, `slope_distance_bfs` returned `SLOPE_NONE` (`1000`) for `(16,65,21)` while returning `0` for the other three directions, skipping north spread at tick `60` and delaying `(16,65,21)` until tick `90` (leaving `(16,64,21)` at `air` instead of `lava[level=8]` = `113` at the 5.0s snapshot).
6. The other 3 baseline diffs (`block[11,44,19]`, `block[12,43,19]`, `block[13,44,19]`) were 1-fluid-tick (5t) vertical waterfall tail boundary jitter under the 5.0s real-time wait; in the post-fix live oracle run all 3 matched at `0` diffs.

### Fix (`src/world/fluid_flow.goose`)
- Added `is_slope_drop_hole(below: u16, is_lava: bool) -> bool` matching Vanilla `FlowingFluid.isWaterHole`: returns `true` if `is_water_hole(below, is_lava)` is true, or for opposite pure liquids (`is_pure_water(below)` when `is_lava`, `is_lava_liquid(below)` when `!is_lava`; waterlogged blocks remain excluded for lava).
- Updated `slope_distance_bfs` to call `is_slope_drop_hole(below, is_lava)`.

## 3. Mandatory Verification Gates

All 5 Goose gates and `check_deps.py` were executed inside `.cache/wt_w7/W7-PHYS-FLUIDS-01` with isolated `GOOSE_HOME`:

1. `goose format --check src tests tools livingworld.goose` — **PASS** (0 errors, 0 warnings)
2. `goose check livingworld.goose` — **PASS** (0 errors, 0 warnings)
3. `goose check tests/run_tests.goose` — **PASS** (0 errors, 0 warnings)
4. `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`, all suites green)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\W7-PHYS-FLUIDS-01\livingworld.exe livingworld.goose` — **PASS** (0 errors, 0 warnings)
6. `python -X utf8 tools/cli/check_deps.py` — **PASS** (`scanned 382 .goose files (2171 internal import edges)`, 0 violations, 0 cycles)

## 4. Interface Change Requests (ICRs)

- **None required** to achieve `6/6 PASS (0 diffs)` on `bp2_fluids.json`.
- *Optional non-blocking hygiene note*: In a future refactor touching `src/world/fluid_state.goose` (unowned by this WP), `is_slope_drop_hole` in `src/world/fluid_flow.goose` can be folded directly into `fluid_state.goose::is_water_hole` if desired.
