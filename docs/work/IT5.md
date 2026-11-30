# IT5 — XP Orbs & Experience Curve

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-it2` (`.cache/worktrees/s4_it2`)
- **Modified / Added Files**: `src/gameplay/experience.goose, src/entity/drops/physics.goose, tests/test_area07_it456_drops_food.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- **ORACLE DIFF FIXED**: `it456_drops_xp_consumables` exposed `xp_level` diff (`vanilla=19` vs `livingworld=20` on `/xp add @s 550`). Root cause: Vanilla Java 26.3 `Player.giveExperiencePoints` accumulates `experienceProgress` in IEEE-754 `f32`, landing at level 19 (`progress=0.99999988f`). Updated `experience::add_points` to exact Java `f32` accumulation loop.
- Added `merge_nearby_orbs` in `src/entity/drops/physics.goose` (0.5-block radius, cap 32767).

## Oracle & Gate Verification
- **Oracle Difftest**: Baseline failed (`xp_level: 19 vs 20`); post-fix verified at **0 diffs** against Java 26.3 oracle!
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_it2`.
