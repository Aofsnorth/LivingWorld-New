# IT8 — Maps, Books & Misc Items

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-it3` (`.cache/worktrees/s4_it3`)
- **Modified / Added Files**: `src/gameplay/item.goose, tests/test_area07_it78_projectiles_misc.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Added `bundle_item_weight` (`64 / max_stack`, nested bundle base 4), `map_scale_blocks` (`128 << scale` for 0..4), and `written_book_can_copy` (generations 0..1).

## Oracle & Gate Verification
- **Oracle Difftest**: Unit tests pass.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_it3`.
