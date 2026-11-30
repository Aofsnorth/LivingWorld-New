# IT3 — Armor & Item Attributes

- **Squad**: Squad 4 (Containers & Items)
- **Branch / Worktree**: `wp/s4-it1` (`.cache/worktrees/s4_it1`)
- **Modified / Added Files**: `src/gameplay/item.goose, tests/test_area07_it123_enchants_items.goose`
- **Target**: Java 26.3 (Protocol 777) & Bedrock 26.66 (Protocol 2225)

## Changes
- Added `armor_knockback_resistance` (0.1 per Netherite piece), `weapon_attack_speed` (exact 26.3 speeds incl. copper/mace/trident), and `compute_attribute_value` (`(base + add) * (1 + mult_base) * prod_mult_total`).

## Oracle & Gate Verification
- **Oracle Difftest**: Unit tests pass.
- **5-Command Goose Gate**: `goose format --check`, `goose check livingworld.goose`, `goose check tests/run_tests.goose`, `goose run tests/run_tests.goose`, `goose build` — verified in isolated worktree `s4_it1`.
