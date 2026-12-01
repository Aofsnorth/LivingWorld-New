# WP W7-ICR-04 — Fluid Lava Slope-Hole Parity (`bp2_fluids`) & `bp11_devices` Oracle Audit

- **Branch**: `wp/w7-icr-04` (base `main @ da7fa18`)
- **Worktree**: `D:\LivingWorld-New\.cache\wt_w7\W7-ICR-04` (Slot 63, ports `26300–26399`, `--oracle-memory 512M`)
- **Oracle**: Official Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`)
- **LivingWorld Post-Fix Binary SHA-256**: `7a8c09937a94c28ed2cdc9c67184b3464bad966532dcc55dbc047a379090fbf0`
- **Owned Paths**: `src/world/fluid.goose`, `src/world/fluid_flow.goose`, `src/world/redstone/devices.goose`, `docs/work/W7-ICR-04.md`
- **Modified Paths**: `src/world/fluid_flow.goose`, `docs/work/W7-ICR-04.md`

## 1. Live Java 26.3 Oracle Difftest Summary (Before vs. After)

| Target Suite / Scenario | Baseline Pass | Baseline Diffs | Post-Fix Pass | Post-Fix Diffs | Notes |
|---|---:|---:|---:|---:|---|
| `bp2_fluids.json` (total, 6 scenarios) | 5 / 6 | 2 | **5 / 6** *(0 lava diffs)* | **2** *(0 lava diffs)* | Lava diff `block[16,64,21]` (`113` vs `0`) closed; remaining 2 diffs are non-lava harness/noise (`ICR-W7-ICR-04-02`) |
| — `bp2_water_flow_and_infinite_source` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp2_water_slope_bfs_4block` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp2_basalt_generator` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp2_waterlogging_outflow` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp2_bubble_columns_soul_sand_and_magma` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp2_lava_overworld_and_water_mix` | FAIL | 2 | FAIL *(0 lava diffs)* | 2 *(0 lava diffs)* | `block[16,64,21]` now matches Vanilla `113` (`lava[level=8]`); remaining: `block[16,43,19]` (1-tick wall-clock waterfall boundary) + `block[64,-61,-24]` (Vanilla sheep grazing) |
| `bp11_devices.json` (total, 8 scenarios) | 7 / 8 | 1 | **7 / 8** | **1** | 0 redstone/device diffs; single diff `block[12,64,35]` (`0` vs `None`) is in `play_world_interact.goose` (`ICR-W7-ICR-04-01`) |
| — `bp11_dispenser_dropper_qc_trigger` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp11_hopper_redstone_lock` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp11_redstone_lamp_turnoff_delay` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp11_tnt_redstone_ignition` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp11_note_block_instrument_and_pitch` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp11_doors_trapdoors_gates_bell` | FAIL | 1 | FAIL | 1 | `block[12,64,35]` (`ref=0`, `cand=None`): missing `send_use_item_on_resync` on empty-hand iron door click (`ICR-W7-ICR-04-01`) |
| — `bp11_copper_bulb_toggle_and_comparator` | PASS | 0 | **PASS** | **0** | Exact match |
| — `bp11_target_block_redirection` | PASS | 0 | **PASS** | **0** | Exact match |

### Trace Hashes (SHA-256 of raw oracle difftest JSON, not committed)
- Baseline `bp2_fluids.json`: `13ea1f0ebc40e5a78f4ea948bee57b0757edccd2350cd7da0720b04d22f08ae3`
- Post-fix `bp2_fluids.json`: `342d56681382d8e23c31b631f08878f7e244e9af38837b8f2c2082e8472e2fdd`
- Baseline `bp11_devices.json`: `63734aec8f8c1c5c068c0025f0ebb83e35ce6fbd03c55d859f85e0d14c86b19b`

## 2. Root-Cause Analysis & Implemented Fix

### 2.1 `bp2_fluids` Lava Diff (`src/world/fluid_flow.goose::slope_distance_bfs`) — FIXED
- **Observed Baseline Diff**: `block[16,64,21]` was `113` (`minecraft:lava[level=8]`) on Vanilla Java 26.3 vs `0` (`minecraft:air`) on LivingWorld, even though `(16,65,21)` was `107` (`lava[level=2]`) on both servers.
- **Root Cause**:
  1. At `t=30`, `(16,65,22)` lava turns `(16,64,22)` water into `stone`; `(16,64,21)` water begins draining and is still `water[level=7]` at `t=60` (draining to `air` at `t=65`).
  2. At `t=60`, `(16,65,22)` lava spreads horizontally and runs `slope_distance_bfs` on its 4 neighbors `(15,65,22)`, `(17,65,22)`, `(16,65,23)`, and `(16,65,21)`.
  3. In Vanilla Java `FlowingFluid.isWaterHole(level, pos, state, belowPos, belowState)`, `canHoldFluid` returns `true` for non-solid water (`water` / `bubble_column`) below lava (since falling lava converts water below to stone), so `(16,65,21)` has slope distance `0` — identical to the other 3 sides over air.
  4. In LivingWorld, `is_water_hole(below, is_lava=true)` only checked `is_lava_liquid(below) || can_flow_into(below, true)`, returning `false` for water. Thus `(16,65,21)` got slope distance `> 0`, skipped spreading at `t=60`, and only received lava at `t=90` (30 ticks late), leaving `(16,64,21)` as `air` at `t=100` instead of `lava[level=8]`.
- **Fix (`src/world/fluid_flow.goose`)**: Updated `slope_distance_bfs` to treat `is_lava && is_water_liquid(below)` as a valid downward hole (`isWaterHole`), matching Vanilla `FlowingFluid.isWaterHole`.
- **Result**: `block[16,64,21]` and all lava/stone/obsidian/cobblestone blocks in `bp2_lava_overworld_and_water_mix` now match Vanilla Java 26.3 1:1 (0 lava diffs).

### 2.2 `bp11_devices` Remaining Diff (`bp11_doors_trapdoors_gates_bell`) — Diagnosed (Outside Owned Paths)
- **Observed Diff**: `block[12,64,35]` (`reference=0` `air`, `candidate=None`). All 8 scenarios have **0 redstone device logic diffs** (`iron_door` at `(12,64,36)` and `(12,65,36)` stay closed `8476`/`8468`, matching Vanilla).
- **Root Cause**: On `{"action": "interact", "x": 12, "y": 64, "z": 36, "face": 2}` (right-clicking an iron door with an empty hand), `redstone::interact_block` correctly returns `false`. In `src/protocol/java/play_world_interact.goose:441-454`, `handle_play_use_item_on_inner` only calls `send_use_item_on_resync(c, w, bx, by, bz, face)` inside `if held_before_place != item::ITEM_AIR`, skipping the resync packet on an empty-hand rejected interaction. Vanilla Java `ServerGamePacketListenerImpl.handleUseItemOn` sends `ClientboundBlockUpdatePacket` for both `pos` and `pos.relative(direction)` (`12,64,35`) unconditionally.

## 3. Interface Change Requests (ICRs — Outside Owned Paths)

1. **ICR-W7-ICR-04-01 (`src/protocol/java/play_world_interact.goose`) — Closes `bp11_devices.json` to 8/8 (0 diffs)**:
   - In `handle_play_use_item_on_inner` (around line 453), call `send_use_item_on_resync(c, w, bx, by, bz, face);` unconditionally at the end of the function (outside `if held_before_place != item::ITEM_AIR`) so empty-hand rejected interactions (such as clicking an iron door or iron trapdoor) send Vanilla's `BlockUpdate` resync for `(bx, by, bz)` and its clicked-face neighbor.
2. **ICR-W7-ICR-04-02 (`tools/difftest/scenarios/bp2_fluids.json`) — Eliminates non-lava harness noise in `bp2_lava_overworld_and_water_mix`**:
   - Add `{"action": "command", "cmd": "gamerule mob_griefing false"}` to Scenario 1 (matching `bp11_devices.json`) to prevent Vanilla superflat sheep grazing diffs (`block[64,-61,-24]`).
   - Contain or catch the north edge at `z=19` in `bp2_lava_overworld_and_water_mix` (matching `bp2_water_slope_bfs_4block`'s catch box) so wall-clock command pacing (~1-tick boundary between `setblock 12 65 22 water` and `setblock 16 64 22 water`) does not produce a 1-block falling-water depth diff at `block[16,43,19]`.
3. **ICR-W7-ICR-04-03 (`src/world/fluid_state.goose`, optional cleanup)**:
   - Fold `|| is_water_liquid(below)` directly into `is_water_hole(below, is_lava=true)` so the downward water-hole predicate stays single-sourced alongside `fluid_flow.goose`.

## 4. Verification Gates (All PASS, 0 Errors, 0 Warnings)

Run with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-04\goose_home`:
1. `goose format --check src tests tools livingworld.goose` — **PASS**
2. `goose check livingworld.goose` — **PASS**
3. `goose check tests/run_tests.goose` — **PASS**
4. `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`, all 9 suites green)
5. `goose build -o D:\LivingWorld-New\.cache\tmp\lw\W7-ICR-04\livingworld.exe livingworld.goose` — **PASS**
6. `python -X utf8 tools/cli/check_deps.py` — **PASS** (382 `.goose` files, 2,171 internal import edges, 0 violations, 0 cycles)
