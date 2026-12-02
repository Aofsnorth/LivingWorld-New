---
wp: W9-RANDOM-01
wave: 9
branch: wp/w9-random-01
worktree: D:\LivingWorld-New\.cache\wt_w9\W9-RANDOM-01
ports: 26450-26499
date_utc: 2026-12-02
owned_paths:
  - src/world/randomticks/growth.goose
  - src/world/randomticks/tick.goose
  - docs/work/W9-RANDOM-01.md
---

# W9-RANDOM-01 — Random-Tick Plant Growth & Environment Parity (`growth.goose`, `tick.goose`)

Aligned plant/bamboo random-tick state transitions and multi-dimension random-tick dispatch with Minecraft: Java Edition `26.3` based on the `W8-B2-GAMEPLAY-DIFFS-01` Rank 8 audit of `.cache/w7_cov_b/gameplay_suite.json`.

## 1. Root-Cause Findings & Changes Made

### `src/world/randomticks/growth.goose`
- **Bamboo downward `age=1` (thick stalk) cascade (`tick_bamboo`, `bamboo_leaves_from_state`)**:
  - In Vanilla `BambooStalkBlock.growBamboo` + `updateShape(Direction.UP)`, placing a thick (`age=1`) bamboo block at `y + 1` (triggered once `total_h >= 3` or `cur_age == 1`) cascades `age=1` downward through every contiguous bamboo block in the stalk while preserving each block's `leaves` and `stage`.
  - Previously, `tick_bamboo` only set `age=1` on `y + 1` and preserved stale `age=0` on `y`, `y - 1`, `y - 2`, ..., causing the `bp5_sapling_and_copper_oxidation` diffs at `[31,-60,4]`, `[31,-59,4]`, and `[31,-58,4]` (Vanilla `bamboo[age=1,...]` vs LW `bamboo[age=0,...]`).
  - Added `bamboo_leaves_from_state(...)`, passed `new_age` when downgrading `y - 1`/`y - 2` leaf states, and cascaded `age=1` downward through `0..below_cnt` whenever `new_age == 1`.
- **Verified unchanged Vanilla 26.3 parity gates**:
  - `tick_sugar_cane_or_cactus`: 16-tick age cycle (`0..15`), height cap `3`, cactus crowding guard.
  - `tick_cocoa`: `1/5` chance, `age < 2`, preserves `facing`.
  - `tick_sweet_berry_bush`: `1/5` chance, `age < 3`, `effective_light(y + 1) >= 9`.
  - `tick_nether_wart`: `1/10` chance, `age < 3`, no light gate.
  - `tick_copper_oxidation`: `64/1125` pre-roll, 4-block Manhattan scan, younger-neighbor abort, `0.75` stage-0 modifier.

### `src/world/randomticks/tick.goose`
- **Snow-layer melt `sync_snowy_dirt_dim` gating (`tick_block_state_collect_drops`, `tick_block_dim_collect_drops`)**:
  - Moved `sync_snowy_dirt_dim(w, ..., x, y - 1, z)` inside `if bl > 11 { ... }` so snow layers that do not melt on a random tick no longer emit redundant chunk/block writes on `y - 1`.
- **Removed unreachable duplicate copper branch (`tick_block_state_collect_drops`)**:
  - `tick_growth_block` already dispatches `copper_oxidation_stage(bname) >= 0` and returns `true`; removed the dead duplicate Overworld branch.
- **Native Nether/End `minecraft:nether_wart` random-ticking (`tick_block_dim_collect_drops`)**:
  - Added `bname == "minecraft:nether_wart"` (`age < 3`, `1/10` chance, `world::set_block_dim`) so Nether Wart random-ticks in `DIM_NETHER` and `DIM_END` just like Vanilla 26.3.

## 2. Verification Results

All 7 required verification commands executed inside `D:\LivingWorld-New\.cache\wt_w9\W9-RANDOM-01`:

| Command | Result | Notes |
| :--- | :---: | :--- |
| `goose format --check src tests tools livingworld.goose` | **PASS** | 0 formatting diffs |
| `goose check livingworld.goose` | **PASS** | Clean type/compile check |
| `goose check tests/run_tests.goose` | **PASS** | Clean test suite check |
| `goose run tests/run_tests.goose` | **PASS** | `=== ALL TESTS PASSED ===` |
| `goose run tests/test_bp4_bp5_crops.goose` | **PASS** | `=== BP4+BP5 ALL TESTS PASSED ===` |
| `goose run tests/test_bp6_randomticks.goose` | **PASS** | `[PASS] test_bp6_randomticks` |
| `python -X utf8 tools/cli/check_deps.py` | **PASS** | 383 `.goose` files, 2,186 edges, 0 violations, 0 cycles |
