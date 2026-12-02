---
wp: W9-FLUID-01
wave: 9
branch: wp/w9-fluid-01
ports: 26300-26349
status: complete
owned_paths:
  - src/world/fluid_flow.goose
  - docs/work/W9-FLUID-01.md
---

# W9-FLUID-01 — Fluid Flow & Mixing Parity Audit (`bp2_fluids.json`: 6/6, 0 Diffs vs Vanilla 26.3)

## 1. Root-Cause Audit of the 24 `BUG-3` Diffs in `w7_cov_b/gameplay_suite.json`

Forensic trace of `D:\LivingWorld-New\.cache\w7_cov_b\gameplay_suite.json` against current `HEAD` revealed that all genuine fluid parity bugs reported in `W8-B2-GAMEPLAY-DIFFS-01.md` (Rank 5 / `BUG-3`) were already fixed in Wave 8 commits merged after `w7_cov_b` was captured:

1. **`bp2_water_flow_and_infinite_source` (20 water diffs at `x=14..19, y=64, z=3..8`)**:
   - Earlier scenario `#13` (`bp12_14_functional_blocks_and_dripleaf`) left `minecraft:flower_pot` (`12371`) at `(18,64,8)`.
   - On Vanilla 26.3, water washed away `flower_pot` (`water[level=2]` at `(18,64,8)`) and fanned north across `z=3..7`; on the older `w7_cov_b` LivingWorld binary, `can_flow_into` did not wash `flower_pot`, blocking the entire north fan.
   - **Already resolved** by commit `6f3df79` (`src/world/fluid_state.goose:264`: `is_washable` includes `minecraft:flower_pot` and `potted_*`).
2. **`bp2_lava_overworld_and_water_mix` (`block[16,64,21]`: Vanilla `lava[level=8]` vs LW `air`)**:
   - Packet-level timeline proved that on Vanilla, `(16,65,22)` spread lava north to `(16,65,21)` at `t=60` (while `(16,64,21)` still held draining `water[level=7]`), so `(16,65,21)` dropped `lava[level=8]` into `(16,64,21)` at `t=90`.
   - On the older `w7_cov_b` binary, `slope_distance_bfs` did not treat opposite pure water below `(16,65,21)` as a drop-off hole, delaying spread to `(16,65,21)` until `t=90` (after `(16,64,21)` drained to `air` at `t=65`).
   - **Already resolved** by commit `4bb0c69` (`src/world/fluid_flow.goose:83-87`: `is_slope_drop_hole` returns `is_pure_water(below)` for lava and `is_lava_liquid(below)` for water).
3. **Code Audit of `src/world/fluid_flow.goose`**:
   - Verified `try_react_lava`, `try_mix_fluids`, `is_slope_drop_hole`, `slope_distance_bfs`, `compute_target_level`, `spread_horizontally`, and `tick_fluid_at` against Vanilla Java 26.3 (`FlowingFluid`, `WaterFluid`, `LavaFluid`, `LiquidBlock`). No code change to `src/world/fluid_flow.goose` is needed; avoiding speculative edits preserves 0-diff parity.

## 2. Live Vanilla Java 26.3 Differential Verification

Ran `tools/difftest/difftest.py` (`--scenario tools/difftest/scenarios/bp2_fluids.json --edition java --mode both --use-oracle --lw-bin livingworld.exe`, ports `26301-26303`) against official Vanilla Java `26.3` (`server.jar`):

| Scenario | Diffs vs Vanilla 26.3 | Result |
| :--- | ---: | :--- |
| `bp2_water_flow_and_infinite_source` | **0** | PASS |
| `bp2_water_slope_bfs_4block` | **0** | PASS |
| `bp2_basalt_generator` | **0** | PASS |
| `bp2_waterlogging_outflow` | **0** | PASS |
| `bp2_bubble_columns_soul_sand_and_magma` | **0** | PASS |
| `bp2_lava_overworld_and_water_mix` | **0** | PASS |
| **Total (6 scenarios)** | **0** | **6 / 6 PASS** |

## 3. Worktree Verification

- `goose format --check src tests tools livingworld.goose`: PASS
- `goose check livingworld.goose`: PASS (0 warnings)
- `goose check tests/run_tests.goose`: PASS (0 warnings)
- `goose run tests/test_fluid_parity.goose`: PASS (`[PASS] test_fluid_parity`)
- `goose run tests/run_tests.goose`: PASS (all 9 suites passed)
- `python -X utf8 tools/cli/check_deps.py`: PASS (0 violations, 0 cycles)
