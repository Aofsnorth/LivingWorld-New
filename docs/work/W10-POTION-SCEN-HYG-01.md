---
wp: W10-POTION-SCEN-HYG-01
wave: 10
branch: wp/w10-potion-scen-hyg-01
base_commit: 5717692
ports: 29600-29619
status: completed
owned_paths:
  - tools/difftest/scenarios/registry_potions_biomes_commands.json
  - docs/work/W10-POTION-SCEN-HYG-01.md
---

# WP W10-POTION-SCEN-HYG-01: Potions/Biomes/Commands Scenario Hygiene (`W8-B2-POTION-01` ICR-3)

Resolves `ICR-3` from `docs/work/W8-B2-POTION-01.md` in `tools/difftest/scenarios/registry_potions_biomes_commands.json`.

## 1. Changes Made (`tools/difftest/scenarios/registry_potions_biomes_commands.json`)

1. **`registry_biomes_part_2`**:
   - Added `gamerule doMobSpawning false` and `gamerule mobGriefing false` at scenario start to prevent ambient Vanilla sheep grass-eating noise (`block[46,-61,-3]`).
   - Added final-step `fill 0 64 0 4 68 4 minecraft:air` teardown before the trailing wait so subsequent pooled scenarios start clean.

2. **`registry_commands_world_and_blocks`**:
   - Added final-step teardown `fill 0 64 0 2 64 2 minecraft:air` (clears `clone`, `fill`, and `setblock` mutations) and `fill 6 63 6 10 71 10 minecraft:air` (clears `place feature minecraft:oak 8 64 8` trunk/canopy/dirt) before the trailing wait.

3. **`registry_commands_player_and_gameplay`**:
   - Added setup steps (`gamerule doMobSpawning false`, `gamerule mobGriefing false`, `fill -1 63 -1 1 63 1 minecraft:stone`, `fill -1 64 -1 1 66 1 minecraft:air`) so the player has a safe floor and clear air volume at `(0, 64, 0)` during survival `tp`/`teleport` without suffocation or slime damage.
   - Added final-step teardown (`gamemode creative @s`, `fill -1 63 -1 1 66 1 minecraft:air`) before the trailing wait.

4. **`registry_commands_server_and_admin`**:
   - Removed destructive `stop` command from this pooled scenario (preserving all 21 non-destructive admin commands and `expect.logged_in: true`, eliminating the server-shutdown disconnect `expect_failure`). Static command coverage for `/stop` remains preserved by `tests/test_area11_commands.goose`, `tests/test_gameplay.goose`, and `tests/test_server.goose`.

## 2. Verification Results

| Gate | Command | Result |
|---|---|---|
| JSON Validation | `python -X utf8 -m json.tool tools/difftest/scenarios/registry_potions_biomes_commands.json` | **PASS** (`JSON_OK`) |
| Difftest Unit Tests | `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py" -v` | **PASS** (`Ran 44 tests in 0.186s — OK`) |
| DAG / Deps | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`383` files, `2181` edges, `0` violations, `0` cycles) |
