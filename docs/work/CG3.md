# CG3 — Anvil, Grindstone & Smithing Table

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-cg3` (`.cache/worktrees/s4_cg3`)
- **Modified / Added Files**: `src/gameplay/container/workstation_anvil.goose, tests/test_area06_cg3_anvil_smithing.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Fixed vanilla Java 26.3 pure-rename cap at 39 levels (`ANVIL_TOO_EXPENSIVE - 1`) even when prior_work penalty >= 40, without incrementing prior_work.
- Added `minecraft:wolf_armor` repair via `minecraft:armadillo_scute`.
- Added `anvil_should_damage` 12% survival degradation roll (0% in Creative).

## Oracle & Gate Verification
- **Oracle Difftest**: `cg3_anvil_grindstone_smithing` matched Java 26.3 oracle with **0 diffs** (both opened anvil window type 8, exact block states for anvil/grindstone/smithing_table).
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_cg3`.
