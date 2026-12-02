---
wp: W9-PISTON-01
wave: 9
branch: wp/w9-piston-01
ports: 26500-26549
status: done
owned_paths:
  - src/world/redstone/pistons.goose
  - src/world/redstone/pistons_resolve.goose
  - src/world/interact/functional_blocks.goose
  - docs/work/W9-PISTON-01.md
---

# W9-PISTON-01 — Piston Orphaned-Base Cleanup & Note Block Update Triage

- **Worktree / Branch**: `D:\LivingWorld-New\.cache\wt_w9\W9-PISTON-01` / `wp/w9-piston-01`
- **Status**: `done` (7 / 7 verification gates PASS; 1 ICR filed for unowned `FillRegion` neighbor propagation)

## 1. Root-Cause Findings & Changes

### A. Fixed in Owned Path — `bp8_push_limit_12_vs_13` (`block[10,64,30]: ref=air -> cand=piston[extended=true,facing=east]`)
- **Root Cause**: When a piston extended into a B36 (`moving_piston`) head cell (`is_head=true, extending=true`) and that head cell was overwritten by another block (e.g., `/fill 11 64 30 22 64 30 minecraft:stone`), `tick_moving_piston` returned `false` early on `!is_moving_piston(cur)` (leaking the B36 entry) and `update_piston` left the orphaned `piston[extended=true]` base intact. In Vanilla Java `26.3`, overwriting/destroying a piston head breaks the attached extended piston base to `minecraft:air`.
- **Change (`src/world/redstone/pistons.goose`)**:
  - Added `clear_piston_b36_entries(dim, px, py, pz, extending)` to cleanly deactivate stale B36 entries for an overwritten piston.
  - Updated `tick_moving_piston`: when `!is_moving_piston(cur)` for an active extending head B36 entry (`e.is_head && e.extending && !is_piston_head(cur)`), deactivates the B36 slot, breaks the orphaned extended piston base to `blocks::AIR`, and notifies observers.
  - Updated `update_piston`: when an extended piston has an active extending B36 entry whose head cell is no longer `moving_piston` or `piston_head`, clears its stale B36 entries, breaks the orphaned base to `blocks::AIR`, records `ChangedBlock`, and notifies observers. (Preserves manually placed `piston[extended=true]` unit test fixtures that have no B36 entry.)
- **`src/world/redstone/pistons_resolve.goose`**: Audited `add_block_line` and `resolve_piston_structure`; 12-block push limit (`PISTON_PUSH_LIMIT = 12`) is already exact (`0` changes needed).
- **`src/world/interact/functional_blocks.goose`**: Audited `note_block_instrument_for_below` and `interact_functional_blocks_part1`; right-click pitch/instrument update and `res.block_changed`/`res.trigger_redstone` match Vanilla (`0` changes needed).

### B. Interface Change Request (ICR) — Unowned `FillRegion` Neighbor Propagation (`note_block` diffs in `#19` / `#53`)
- **Unowned File**: `src/protocol/java/play_actions_chat.goose:140-147` (and `src/server/tick_players.goose:73-76`).
- **Root Cause**: In `#19` (`bp2_water_flow_and_infinite_source`), `/fill -2 63 -2 26 63 18 minecraft:stone` replaced `gold_block` with `stone` beneath existing `note_block`s at `(10,64,18)` and `(14,64,18)`. Unlike `CommandActionKind.SetBlock` (`play_actions_chat.goose:138`, which calls `trigger_redstone_and_tnt`), `CommandActionKind.FillRegion` (`L140-147`) only broadcasts `w.block_changes` without triggering neighbor redstone/note_block updates (`redstone::propagate_collect` / `update_note_block_redstone`). Consequently, LivingWorld missed the `instrument=bell -> basedrum` transition in `#19` and only emitted it 34 scenarios later in `#53` when an adjacent `/setblock` ran.
- **Requested Fix (for Squad 8 / Java Protocol owner)**: In `CommandActionKind.FillRegion`, trigger neighbor redstone/device updates (`update_note_block_redstone` / `propagate_collect`) for affected boundary neighbors (or at `y2 + 1` above filled blocks) and broadcast any resulting `ChangedBlock` updates.

## 2. Verification Results (7 / 7 PASS)

| # | Command | Result | Duration | Notes |
|---:|---|:---:|---:|---|
| 1 | `goose format --check src tests tools livingworld.goose` | **PASS** | `3.77s` | 0 formatting diffs |
| 2 | `goose check livingworld.goose` | **PASS** | `12.91s` | 0 errors, 0 warnings |
| 3 | `goose check tests/run_tests.goose` | **PASS** | `14.56s` | 0 errors, 0 warnings |
| 4 | `goose run tests/run_tests.goose` | **PASS** | `52.75s` | `=== ALL TESTS PASSED ===` |
| 5 | `goose run tests/test_area05_redstone.goose` | **PASS** | `3.81s` | `=== AREA 05 TESTS PASSED ===` |
| 6 | `goose run tests/test_bp11_devices.goose` | **PASS** | `2.03s` | `=== BP11 TESTS PASSED ===` |
| 7 | `python -X utf8 tools/cli/check_deps.py` | **PASS** | `1.11s` | `383` `.goose` files, `2,186` edges, `0` violations, `0` cycles |
