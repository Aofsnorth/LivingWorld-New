# CG5 — Crafting & Crafter Block

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-cg5` (`.cache/worktrees/s4_cg5`)
- **Modified / Added Files**: `src/gameplay/crafting/crafter.goose, tests/test_area06_cg5_crafting.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Added `crafter_remaining_item` (milk/water/lava/powder_snow bucket -> bucket; honey_bottle/dragon_breath -> glass_bottle).
- Updated `crafter_pulse` to retain container remainders in slots after rising-edge redstone crafting.

## Oracle & Gate Verification
- **Oracle Difftest**: `cg5_crafting_and_crafter` matched Java 26.3 oracle with **0 diffs** (both opened crafting window type 12). Interface Change Request: protocol-level Recipe Book sync packets in `src/protocol/java/`.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_cg5`.
