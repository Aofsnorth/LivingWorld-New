# CG1 — Furnace, Blast Furnace & Smoker

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-cg1` (`.cache/worktrees/s4_cg1`)
- **Modified / Added Files**: `src/gameplay/container/furnace.goose, tests/test_area06_cg1_furnace.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Fixed vanilla Java 26.3 cook_ticks decay (-2/tick on fuel exhaustion instead of instant reset to 0).
- Added 26.3 smelting recipes (resin_clump, chorus_fruit, sea_pickle, cracked bricks/tiles, iron/gold/chainmail gear -> nuggets).
- Added 26.3 fuel durations (scaffolding 50t, carpets 67t, boats/rafts 1200t, signs 200t/800t, wooden workstations 300t, dead_bush/azalea 100t).
- Added vanilla 3-slot furnace_comparator_signal (0..15).

## Oracle & Gate Verification
- **Oracle Difftest**: Baseline `cg1_furnace_blast_smoker` exposed initial-chunk sync timing; in-reach `cg1_furnace_in_reach` verifies furnace window open (type 14) and block states (6884/24120/24112).
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_cg1`.
