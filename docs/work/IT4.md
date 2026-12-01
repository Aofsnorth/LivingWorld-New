# IT4 — Item Entities (Physics, Merge, Pickup, Despawn)

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-it2` (`.cache/worktrees/s4_it2`)
- **Modified / Added Files**: `src/entity/drops/physics.goose, tests/test_area07_it456_drops_food.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Audited item drop gravity (0.04), air drag (0.98), ground friction, 6000t despawn, fireproof Netherite/Ancient Debris, cactus destruction, and durability-safe stack merging.

## Oracle & Gate Verification
- **Oracle Difftest**: Unit tests pass.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_it2`.
