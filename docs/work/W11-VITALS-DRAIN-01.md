---
wp: W11-VITALS-DRAIN-01
wave: 11
branch: wp/w11-vitals-drain-01
worktree: D:\LivingWorld-New\.cache\wt_w11\W11-VITALS-DRAIN-01
ports: 29700-29719
owned_paths:
  - src/world/hunger.goose
  - src/entity/player/vitals.goose
  - tests/test_area10_player.goose
  - docs/work/W11-VITALS-DRAIN-01.md
target: Minecraft Java Edition 26.3 (Protocol 777, Data Version 5023)
status: done
---

# W11-VITALS-DRAIN-01 — Natural Regeneration Food/Saturation Drain & Creative Saturation Parity

## 1. Root Cause Analysis
Audited `src/world/hunger.goose`, `src/entity/player/vitals.goose`, `src/server/tick_players.goose`, and the W10-GAMEPLAY-REVERIFY-01 `R1` diff (`bp1_anvil_fall_damage_on_player` -> `#19..#59`, where Vanilla Java 26.3 healed `14.0 -> 17.33` draining `food 20 -> 17`, while LivingWorld showed `health=20.0, food=20`):

1. **Natural regeneration drain in `src/world/hunger.goose` (`tick_with_rules`)**:
   - Verified already aligned with Vanilla Java 26.3 `FoodData.tick` (from commit `7125211`):
     - Exhaustion drain (`exhaustion >= 4.0`): subtracts `4.0`, drains `1.0` saturation first (clamped to `0.0`), then `1` food (clamped to `0`).
     - Fast regeneration (`natural_regeneration && !bedrock_mode && food >= 20 && saturation > 0.0 && 0 < health < max_health`): every `10` ticks, `f = min(saturation, 6.0)`, `health_delta = f / 6.0`, `add_exhaustion(h, f)` (`6.0` exhaustion per `1.0` HP healed).
     - Slow regeneration (`natural_regeneration && food >= 18 && 0 < health < max_health`): every `80` ticks, `health_delta = 1.0`, `add_exhaustion(h, 6.0)` (`6.0` exhaustion per `1.0` HP healed).
     - Regeneration halts once `food < 18` (`food == 17`).
   - Verified end-to-end in `player::tick_all_with_rules` (`src/entity/player/vitals.goose:307-328`): starting from `8.0` anvil damage (`12.0` HP, `food=20`, `saturation=5.0`, `exhaustion=0.1`), LivingWorld reproduces Vanilla's exact trajectory: `12.0 -> 14.0` (30 ticks) `-> 15.333` (91 ticks, `saturation=0.0`) `-> 16.333` (`food=19`) `-> 17.333` (`food=17`, halts), including after switching to Creative (`gamemode == 1`).
2. **Why W10-GAMEPLAY-REVERIFY-01 observed `LW=20.0/20` vs `Vanilla=17.33/17`**:
   - In `tools/difftest/difftest.py` (owned by `W11-ISO-WEATHER-01`; not modified here), `_cleanup_lw_non_player_entities` logged `DiffBot` back in between scenarios and applied `effect give @s minecraft:instant_health 1 10 true` + `effect give @s minecraft:saturation 1 20 true`, restoring `health=20.0` on LivingWorld, whereas `_cleanup_between_scripted_scenarios` sent `effect give DiffBot ...` to the Vanilla console while `DiffBot` was disconnected, so Vanilla ignored it and continued natural regeneration to `17.33 / food=17`.
3. **LivingWorld bug found in `src/entity/player/vitals.goose` (`EFFECT_SATURATION`)**:
   - `EFFECT_SATURATION` (`src/entity/player/vitals.goose:293-298`) was gated behind `if can_hunger` (`gamemode == 0 || gamemode == 2`), causing `effect give @s minecraft:saturation` to be silently ignored in Creative mode (`gamemode == 1`, the mode `DiffBot` ends `bp1_anvil_fall_damage_on_player` in).
   - In Vanilla Java 26.3 (`SaturationMobEffect.applyEffectTick`), Saturation calls `player.getFoodData().eat(amplifier + 1, 1.0F)` for non-Spectator players including Creative mode.

## 2. Changes Made
- `src/entity/player/vitals.goose`:
  - Changed `EFFECT_SATURATION` guard from `if can_hunger` to `if p.gamemode != 3` so Saturation status effects restore food and saturation in Creative mode matching Vanilla Java 26.3 (while keeping `EFFECT_HUNGER` exhaustion, sprint gating, and starvation damage restricted to `can_hunger`).
- `tests/test_area10_player.goose`:
  - Extended `test_hunger_and_starvation_parity()` to assert:
    - Slow regen at `food=18, saturation=0.0` adds `6.0` exhaustion per `1.0` HP healed, drains `food` to `17` on the following tick (`exhaustion == 2.0`), and halts further healing.
    - Full `bp1_anvil_fall_damage_on_player` trajectory via `player::apply_damage` + `player::tick_all_with_rules` across Survival (`30` ticks -> `14.0` HP, `food=20`) and Creative (`61` ticks -> `15.333` HP, `saturation=0.0`; `162` ticks -> `17.333` HP, `food=17`; `200` extra ticks -> halted at `17.333` HP, `food=17`).
    - `EFFECT_SATURATION` in Creative mode (`gamemode == 1`) restores `food=20` and `saturation > 0.0`.
- `docs/work/W11-VITALS-DRAIN-01.md`:
  - Documented root cause, fix, and verification gate outputs.

## 3. Verification Gates
All commands executed inside `D:\LivingWorld-New\.cache\wt_w11\W11-VITALS-DRAIN-01`:

| Gate | Command | Result |
| :--- | :--- | :--- |
| Format check | `goose format --check src tests tools livingworld.goose` | **PASS** (exit 0, 0 diffs) |
| Static check (server) | `goose check livingworld.goose` | **PASS** (exit 0, 0 warnings) |
| Static check (tests) | `goose check tests/run_tests.goose` | **PASS** (exit 0, 0 warnings) |
| Master test suite | `goose run tests/run_tests.goose` | **PASS** (`=== ALL TESTS PASSED ===`) |
| Area 10 player suite | `goose run tests/test_area10_player.goose` | **PASS** (`[PASS] test_area10_player`) |
| DAG / boundary check | `python -X utf8 tools/cli/check_deps.py` | **PASS** (`scanned 383 .goose files (2191 internal import edges)`, `0 layer/edition/lw.build violations, 0 import cycles`) |
