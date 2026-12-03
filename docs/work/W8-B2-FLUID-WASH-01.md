---
wp: W8-B2-FLUID-WASH-01
branch: wp/w8-b2-fluid-wash-01
worktree: D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-FLUID-WASH-01
ports: 29500-29599
owned_paths:
  - src/world/fluid_state.goose
  - src/world/fluid_flow.goose
  - docs/work/W8-B2-FLUID-WASH-01.md
status: completed
---

# W8-B2-FLUID-WASH-01 — Vanilla `FlowingFluid.canHoldFluid` Wash-Away & Falling-Column Drain Audit (`ICR-1`)

- **Work Package:** `W8-B2-FLUID-WASH-01` | **Branch:** `wp/w8-b2-fluid-wash-01`
- **Source Analysis:** `docs/work/W8-PARITY-BLOCKS-01.md` (`ICR-1`) and `D:\LivingWorld-New\.cache\w7_cov_b\blocks_items.json`

## 1. Root-Cause Findings & Changes (Owned Paths Only)

### `src/world/fluid_state.goose` — Align `can_flow_into` / `is_washable` with Vanilla `FlowingFluid.canHoldFluid`
- **Root Cause:** `is_washable` previously short-circuited on `blocks::is_solid(id)` before checking fragile blocks that carry `FLAG_SOLID` in `lw_block_table_26_3.c` (`end_rod`, `piglin_head`, `wither_skeleton_skull`, `sulfur_spike`, `flower_pot`, `potted_*`, `repeater`, `comparator`, `snow`), and used a partial hand-maintained allowlist for non-solid blocks that missed `cocoa`, `hanging_roots`, `twisting_vines`, `weeping_vines`, `cave_vines`, `spore_blossom`, `crimson_roots`, `warped_roots`, `nether_sprouts`, `crimson_fungus`, `warped_fungus`, `frogspawn`, etc., while incorrectly including `sugar_cane` (which blocks fluid in Vanilla `FlowingFluid.canHoldAnyFluid`).
- **Fix:**
  - Updated `can_flow_into` to reject all waterlogged blocks (`blocks::is_waterlogged(id)`) and opposite fluids cleanly before checking replaceable/washable blocks.
  - Refactored `is_washable` to mirror Vanilla `FlowingFluid.canHoldAnyFluid`:
    - For non-solid blocks (`!blocks::is_solid(id)`), allow wash-away unless excluded by Vanilla (`*_door`, `*_sign`, `*_banner`, `*_pressure_plate`, `ladder`, `sugar_cane`, `bubble_column`, `nether_portal`, `end_portal`, `end_gateway`, `structure_void`, `scaffolding`, `powder_snow`) or waterlogged.
    - For fragile blocks carrying `FLAG_SOLID` in the block table, explicitly allow wash-away for `end_rod`, `sulfur_spike`, `flower_pot`, `potted_*`, mob `*_head` / `*_skull` (excluding `piston_head`), `repeater`, `comparator`, and `snow` layers.

### `src/world/fluid_flow.goose` — Falling-Column Drain & Strengthening Timing Audit
- **Root Cause:** In `tick_fluid_at` (lines 278–286), `was_stronger` used `(cur_lvl >= 8 && target_lvl < 8) || (cur_lvl < 8 && target_lvl > cur_lvl)`. That misclassified two **strengthening** transitions as draining:
  1. Horizontal flowing fluid receiving falling fluid from above (`1..7 -> 8`): `cur_lvl < 8 && target_lvl > cur_lvl` was true, suppressing immediate spread and adding a 5-tick delay.
  2. Falling fluid converting to an infinite water source (`8 -> 0`): `cur_lvl >= 8 && target_lvl < 8` was true, suppressing immediate spread.
- **Fix:** Replaced `was_stronger` with `is_weakening`, which is true strictly for draining transitions (`8 -> 1..7` or `1..6 -> 2..7`). Existing `bp2_fluids` and `test_fluid_parity` behaviors (mid-air drop/drain, cobblestone/obsidian/stone/basalt reactions, slope-finding BFS, infinite water, waterlogging, bubble columns) remain intact.

## 2. Verification Gate Results

| Gate | Command | Result |
| :--- | :--- | :---: |
| 1. Format | `goose format --check src tests tools livingworld.goose` | **PASS** |
| 2. Check server | `goose check livingworld.goose` | **PASS** |
| 3. Check tests | `goose check tests/run_tests.goose` | **PASS** |
| 4. Full unit suite | `goose run tests/run_tests.goose` (`=== ALL TESTS PASSED ===`) | **PASS** |
| 5. Fluid parity suite | `goose run tests/test_fluid_parity.goose` (`[PASS] test_fluid_parity`) | **PASS** |
| 6. Build binary | `goose build -o livingworld.exe livingworld.goose` (`6,431,744` B, SHA-256 `1a14ec43662a91a8b21632e5dfb0abf072e90c40b79c7e5a033c643476fd7944`, removed before commit) | **PASS** |
| 7. DAG check | `python -X utf8 tools/cli/check_deps.py` (`383` files, `2181` edges, `0` violations/cycles) | **PASS** |

## 3. Related Unowned ICRs

- **Support-break of unsupported waterlogged-by-default aquatic blocks (`src/world/world/support.goose`, `support_predicates.goose`):** In `blocks_items.json`, mid-air `sea_pickle`, corals, coral fans, kelp, and seagrass pop into `minecraft:water[level=0]` (`89`) on Vanilla when unsupported; handled by `ICR-2` (unowned).
