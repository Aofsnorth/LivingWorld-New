# CG4 — Brewing Stand

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-cg4` (`.cache/worktrees/s4_cg4`)
- **Modified / Added Files**: `src/gameplay/container/workstation_brewing.goose, tests/test_area06_cg4_brewing.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Fixed fermented spider eye corruption of Strong Swiftness / Strong Leaping -> base Slowness (clearing `amplified`).
- Added `brewing_bottle_mask` (`has_bottle_0/1/2` bitmask) and `brewing_comparator_signal` (0..15 across 5 slots).
- Verified all 46 official 26.3 potion protocol IDs (0..45 incl. wind_charged/weaving/oozing/infested).

## Oracle & Gate Verification
- **Oracle Difftest**: `cg4_brewing_stand_in_reach` matched Java 26.3 oracle with **0 diffs** (both opened brewing stand window type 11).
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_cg4`.
