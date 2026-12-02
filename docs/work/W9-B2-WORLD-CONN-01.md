---
wp: W9-B2-WORLD-CONN-01
wave: 9
batch: 2
branch: wp/w9-b2-world-conn-01
base_commit: bc9764c
status: completed
owned_paths:
  - src/world/world/blocks.goose
  - docs/work/W9-B2-WORLD-CONN-01.md
---

# WP W9-B2-WORLD-CONN-01: Vanilla Neighbor Connection `updateShape` in `set_block_dim` (ICR-3)

## 1. Summary & Root Cause

Per `docs/work/W8-PARITY-BLOCKS-01.md` (ICR-3), placing blocks adjacent to glass panes/bars (`delta=-17/-1`), walls (`delta=+108/+216`), fences, or scaffolding via `world::set_block_dim` left those blocks in isolated default states because `set_block_dim` only ran `SnowyDirtBlock.updateShape` and did not recalculate cardinal/vertical connection properties.

## 2. Changes Made

- **`src/world/world/blocks.goose`**:
  - Added fast-path classifier `connectable_block_kind(id)` (`0=none`, `1=pane/bars`, `2=wood_fence`, `3=nether_brick_fence`, `4=wall`, `5=scaffolding`) with O(1) bailout for air, fluids, leaves, and common full-cube terrain blocks.
  - Added Vanilla Java 26.3 connection predicates:
    - `is_connection_exception_name` (excludes `barrier`, `carved_pumpkin`, `jack_o_lantern`, `melon`, `pumpkin`, `*shulker_box`).
    - `is_sturdy_connect_face` (full solid blocks + glass/stained_glass/tinted_glass/ice/slime/honey full cubes).
    - `fence_gate_connects_axis` (connects perpendicular to gate `facing`).
    - `pane_connects_to` (panes, bars, walls, sturdy faces), `fence_connects_to` (same fence family, perpendicular fence gates, sturdy faces), and `wall_connects_to` (walls, panes/bars, perpendicular fence gates, sturdy faces).
    - `wall_side_shape` (`none`/`low`/`tall` based on block above) and `up=true|false` center-post rule for straight vs non-straight walls.
    - `scaffolding_distance_of` and `distance=0..7` / `bottom=true|false` computation from supporting block below or horizontal scaffolding neighbors.
  - Added `update_connectable_at_dim` (preserving `waterlogged=true|false`, writing via `set_block_dim_raw`, and triggering adjacent observers when state changes) and `sync_connectable_neighbors_dim` (updating `(x, y, z)` and its 6 neighbors in `neighbor_update_order()`).
  - Wired `sync_connectable_neighbors_dim(w, dim, x, y, z)` into `set_block_dim` right after `sync_snowy_dirt_below_dim`. `set_block_dim_raw` (and `/setblock ... strict`) remains untouched and bypasses connection recalculation.

## 3. Verification Output

| Gate | Command | Result |
|---|---|---|
| Format | `goose format --check src tests tools livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| Check Server | `goose check livingworld.goose` | **PASS** (0 errors, 0 warnings) |
| Check Tests | `goose check tests/run_tests.goose` | **PASS** (0 errors, 0 warnings) |
| Run Tests | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| Standalone BP6 | `goose run tests/test_bp6_randomticks.goose` | **PASS** (`[PASS] test_bp6_randomticks`) |
| Standalone BP4+BP5 | `goose run tests/test_bp4_bp5_crops.goose` | **PASS** (`=== BP4+BP5 ALL TESTS PASSED ===`) |
| DAG / Deps | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2186` edges, `0` violations, `0` cycles) |
