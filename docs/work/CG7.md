# CG7 — Workstation & Interactive Block Entities (Beacon, Jukebox, Lectern, Loom, Cartography, Stonecutter)

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-cg6` (`.cache/worktrees/s4_cg6`)
- **Modified / Added Files**: `src/gameplay/container/block_entities.goose, tests/test_area06_cg678_block_entities.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Added `jukebox_disc_comparator_signal` with official Java 26.3 per-disc comparator outputs (1..15).
- Added `lectern_comparator_signal` matching vanilla page ratio formula (0 empty, 15 for 1-page book, 1..15 scaled).

## Oracle & Gate Verification
- **Oracle Difftest**: Unit tests pass; beacon pyramid/effect rules verified in `workstations.goose`.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_cg6`.
