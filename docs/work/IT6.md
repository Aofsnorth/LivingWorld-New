# IT6 — Consumables, Potions, Status Effects & Foods

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-it2` (`.cache/worktrees/s4_it2`)
- **Modified / Added Files**: `src/gameplay/item.goose, tests/test_area07_it456_drops_food.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Added `food_eat_ticks` (16t dried kelp, 32t normal/milk/potion/ominous_bottle, 40t honey_bottle), `is_cure_all_consumable`, and `is_cure_poison_consumable`.

## Oracle & Gate Verification
- **Oracle Difftest**: Unit tests pass.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_it2`.
