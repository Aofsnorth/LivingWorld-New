# CG6 — Storage Block Entities (Chest, Barrel, Shulker, Ender Chest)

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-cg6` (`.cache/worktrees/s4_cg6`)
- **Modified / Added Files**: `src/gameplay/container/block_entities.goose, src/gameplay/container.goose, tests/test_area06_cg678_block_entities.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Added `is_shulker_box_item` & `shulker_can_insert` enforcing vanilla nested-shulker ban.
- Added exact `container_comparator_signal` matching `AbstractContainerMenu.getRedstoneSignalFromContainer` (0..15).

## Oracle & Gate Verification
- **Oracle Difftest**: Unit tests pass for shulker nesting ban and comparator fill curves (0, 1, 15).
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_cg6`.
