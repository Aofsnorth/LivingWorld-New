# IT2 — Durability & Tool Mechanics

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-it1` (`.cache/worktrees/s4_it1`)
- **Modified / Added Files**: `src/gameplay/item.goose, tests/test_area07_it123_enchants_items.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Verified exact 26.3 durability caps (incl. copper tier 190, mace 500, wolf_armor 64, brush 64) and Unbreaking/Mending formulas.

## Oracle & Gate Verification
- **Oracle Difftest**: Unit tests pass.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_it1`.
