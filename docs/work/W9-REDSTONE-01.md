---
wp: W9-REDSTONE-01
wave: 9
branch: wp/w9-redstone-01
base_commit: bc9764c
ports: 26350-26399
status: completed
owned_paths:
  - src/world/redstone/power_wire.goose
  - src/world/redstone/propagate.goose
  - docs/work/W9-REDSTONE-01.md
---

# WP W9-REDSTONE-01: Redstone Wire Connection Shape & Region Propagation Parity (`BUG-4`)

## 1. Root Cause Analysis (16 `BUG-4` Diffs in `gameplay_suite.json`)

Inspecting `D:\LivingWorld-New\.cache\w7_cov_b\gameplay_suite.json` for `#51` (`redstone_dust_attenuation_and_glass_diode`) and `#59` (`s5_mobs_ai_vehicles_paired`) revealed two distinct root causes behind all 16 `redstone_wire` diffs:

1. **Cross vs. Dot Transition on Neighbor Removal (`1` diff: `block[11,64,0]` = `6147` Vanilla vs. `6727` LW in `s5_mobs_ai_vehicles_paired`)**:
   - In Vanilla Java 26.3 (`RedStoneWireBlock.getConnectionState`), when a previously connected wire (`!isDot(cur)`) loses all cardinal neighbors (e.g., `spawner` at `(10,64,0)` and `trial_spawner` at `(12,64,0)`), it transitions to a **4-way cross** (`east=side,north=side,south=side,west=side`, state `6147`), not an isolated dot (`none,none,none,none`, state `6727`).
   - `compute_wire_connections` in `src/world/redstone/power_wire.goose` previously only handled `connected_count == 1` (straight-line extension) and collapsed `connected_count == 0` to a dot regardless of prior state.

2. **Missing Redstone Region Propagation on `/fill` (`9` diffs `block[8..16,64,0]` in `redstone_dust_attenuation_and_glass_diode` + `6` late-propagation diffs `block[8,9,13..16,64,0]` in `s5_mobs_ai_vehicles_paired`)**:
   - `redstone_dust_attenuation_and_glass_diode` places the 16-block wire line via `fill 1 64 0 16 64 0 minecraft:redstone_wire`, while `ISO-2` water at `x=5..7` split the line into two disconnected components (`x=1..4` and `x=8..16`).
   - Unowned `FillRegion` handlers (`src/protocol/java/play_actions_chat.goose:140-147`, `src/server/tick_players.goose:73-76`, `src/protocol/bedrock/play_commands.goose:100-114`) broadcast raw `w.block_changes` without invoking redstone propagation, leaving `x=8..16` at default dot state `6727` until a later `/setblock` at `(10,64,0)` triggered `propagate_collect`.

## 2. Changes Made (Owned Paths Only)

1. **`src/world/redstone/power_wire.goose`**:
   - Added `is_wire_dot(id: u16) -> bool` and reused it in `wire_points_to`.
   - Updated `compute_wire_connections(w, x, y, z)` to match Vanilla Java 26.3 `RedStoneWireBlock.getConnectionState`: preserves an already-isolated dot (`was_dot && 0 connections`), extends opposite sides on 1 connection (straight line), and emits a 4-way cross (`WIRE_SIDE` on all 4 cardinal directions) when a formerly connected wire loses all neighbors.

2. **`src/world/redstone/propagate.goose`**:
   - Added `push_changed_dedup`, `has_adjacent_redstone`, `propagate_region_collect(w, x1, y1, z1, x2, y2, z2, changed, tnt_hits)`, and `propagate_region(...)`.
   - Deduplicates connected wire components (`seen_wires`) and output `ChangedBlock` entries, scans regions up to `4096` blocks (capped at `64` `propagate_collect` calls), and ensures every disconnected wire segment in a `/fill` region computes cardinal connection shapes and power immediately.

## 3. Verification Results

| Gate | Command | Result |
|---|---|---|
| Format | `goose format --check src tests tools livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| Check Server | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| Check Tests | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| Run Full Suite | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| Run Area05 Redstone | `goose run tests/test_area05_redstone.goose` | **PASS** (`=== AREA 05 TESTS PASSED ===`) |
| Run BP9+BP10 Redstone | `goose run tests/test_bp9_bp10_redstone.goose` | **PASS** (`=== BP9+BP10 REDSTONE TESTS PASSED ===`) |
| DAG / Deps | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2186` edges, `0` violations, `0` cycles) |

## 4. Interface Change Requests (Unowned `FillRegion` Callers)

To wire `redstone::propagate_region_collect` into `/fill` commands and close the remaining 15 `/fill`-triggered diffs:

1. **ICR-W9-RS-01 (`src/protocol/java/play_actions_chat.goose:140-147`)**:
   - After broadcasting `w.block_changes` and clearing it in the `FillRegion` arm, invoke `redstone::propagate_region_collect(w, res.x1, res.y1, res.z1, res.x2, res.y2, res.z2, g_rs_changed, g_rs_tnt)` (via a `trigger_redstone_region_and_tnt` helper in `transport_vitals.goose`) and broadcast each resulting `ChangedBlock` via `broadcast_block_update`.
2. **ICR-W9-RS-02 (`src/server/tick_players.goose:73-76`)**:
   - In the console `FillRegion` arm, call `redstone::propagate_region_collect(w, res.x1, res.y1, res.z1, res.x2, res.y2, res.z2, ...)` and broadcast any updated redstone blocks via `crossplay::broadcast_block_change`.
3. **ICR-W9-RS-03 (`src/protocol/bedrock/play_commands.goose:100-114`)**:
   - After the `FillRegion` emit loop, call `redstone::propagate_region_collect(w, res.x1, res.y1, res.z1, res.x2, res.y2, res.z2, ...)` and emit each changed block via `emit_block_change`.
