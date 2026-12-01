# IT7 — Projectiles & Ranged Weapons

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-it3` (`.cache/worktrees/s4_it3`)
- **Modified / Added Files**: `src/entity/combat_sim/projectiles.goose, tests/test_area07_it78_projectiles_misc.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Added `bow_power_for_ticks` (`(f^2 + 2f)/3` capped at 1.0), `fishing_wait_bounds` (Lure reduction), `ENDER_PEARL_TELEPORT_DAMAGE` (5.0 HP), and `ender_pearl_spawns_endermite` (5% chance).

## Oracle & Gate Verification
- **Oracle Difftest**: Unit tests pass.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_it3`.
