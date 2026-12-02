---
wp: W8-ICR-BLOCKS-01
branch: wp/w8-icr-blocks-01
base: be2cd46
worktree: D:\LivingWorld-New\.cache\wt_w8\W8-ICR-BLOCKS-01
ports: 28500-28599
owned_paths:
  - src/world/world/blocks.goose
  - docs/work/W8-ICR-BLOCKS-01.md
target: Minecraft Java Edition 26.3 (Protocol 777, Data Version 5023)
status: completed_with_icr
---

# WP W8-ICR-BLOCKS-01 - `world::set_block_dim` `SnowyDirtBlock.updateShape` Sync

## 1. Summary of Changes
1. **`src/world/world/blocks.goose`**:
   - Added `is_snowy_top_state(id: u16) -> bool` matching Vanilla `#minecraft:snow` (`snow[layers=1..8]`, `snow_block`, `powder_snow`) with zero hardcoded raw state IDs.
   - Added `sync_snowy_dirt_below_dim(w, dim, x, y, z, above)` implementing Vanilla `SnowyDirtBlock.updateShape` on `(x, y - 1, z)` for `grass_block`, `mycelium`, and `podzol`.
     - Fast-paths out when `(x, y - 1, z)` is unloaded, air, stone, dirt, or bedrock.
     - Updates `(x, y - 1, z)` via `set_block_dim_raw` (avoiding recursion) and notifies adjacent observers via `trigger_adjacent_observers_dim` when the `snowy` property transitions between `snowy=true` and `snowy=false`.
   - Wired `sync_snowy_dirt_below_dim(w, dim, x, y, z, state)` into `set_block_dim` immediately after `trigger_adjacent_observers_dim`, resolving `ICR-W7-ICR-09-01` (e.g. `(16, -61, 20)` in `bp6_ice_and_snow_layer_melting` immediately transitions `grass_block[snowy=false]` -> `grass_block[snowy=true]` on `/setblock` or player placement before random ticks run).

## 2. Verification Results
| Check | Command | Result |
|---|---|---|
| Format check | `goose format --check src tests tools livingworld.goose` | PASS (exit 0) |
| Static check (main) | `goose check livingworld.goose` | PASS (exit 0) |
| Static check (tests) | `goose check tests/run_tests.goose` | PASS (exit 0) |
| Master test suite | `goose run tests/run_tests.goose` | PASS (`=== ALL TESTS PASSED ===`, exit 0) |
| BP4+BP5 crops tests | `goose run tests/test_bp4_bp5_crops.goose` | PASS (`=== BP4+BP5 ALL TESTS PASSED ===`, exit 0) |
| BP6 randomticks tests | `goose run tests/test_bp6_randomticks.goose` | FAIL at line 113 (`assert(world::get_block(w, 4, -60, 4) == blocks::GRASS_BLOCK)`); see ICR-01 |
| Native build | `goose build -o livingworld.exe livingworld.goose` | PASS (exit 0; binary removed before commit) |
| DAG / boundary check | `python -X utf8 tools/cli/check_deps.py` | PASS (383 `.goose` files, 2181 edges, 0 violations, 0 cycles) |

## 3. Interface Change Requests (ICRs - Outside Owned Paths)
1. **ICR-W8-ICR-BLOCKS-01-01 (`tests/test_bp6_randomticks.goose:113`)**:
   - Line 110–113 sets `blocks::GRASS_BLOCK` at `(4, -60, 4)`, places 1-layer `blocks::SNOW` at `(4, -59, 4)`, ticks `(4, -60, 4)`, and asserts `world::get_block(w, 4, -60, 4) == blocks::GRASS_BLOCK` (`snowy=false`, state ID `9`).
   - With Vanilla `SnowyDirtBlock.updateShape` active in `world::set_block_dim`, placing 1-layer `minecraft:snow` above `grass_block` immediately transitions `(4, -60, 4)` to `grass_block[snowy=true]` (`blocks::GRASS_BLOCK - 1`, state ID `8`), and the block remains `grass_block[snowy=true]` after `randomticks::tick_block` (surviving 1-layer snow instead of dying to `DIRT`).
   - **Requested change**: Update `tests/test_bp6_randomticks.goose:113` to assert `world::get_block(w, 4, -60, 4) == blocks::GRASS_BLOCK - 1` (and optionally add assertions verifying `snowy=false` restoration when snow is removed and `mycelium`/`podzol` parity).
