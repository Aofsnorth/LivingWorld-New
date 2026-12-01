# CG8 — Misc Block Entities (Composter, Cauldron, Campfire, Decorated Pot, Chiseled Bookshelf, Signs, Banners)

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-cg6` (`.cache/worktrees/s4_cg6`)
- **Modified / Added Files**: `src/gameplay/container/block_entities.goose, tests/test_area06_cg678_block_entities.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Added `composter_chance_percent` (30%/50%/65%/85%/100% tiers), `CampfireData` (600t cook), `cauldron_comparator_signal` (0..3), `chiseled_bookshelf_comparator` (1..6), and `decorated_pot_comparator_signal` (0..15).

## Oracle & Gate Verification
- **Oracle Difftest**: Unit tests pass across all CG8 comparator and composter tiers.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_cg6`.
