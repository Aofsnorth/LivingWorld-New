---
wp: W9-VITALS-01
wave: 9
branch: wp/w9-vitals-01
worktree: D:\LivingWorld-New\.cache\wt_w9\W9-VITALS-01
ports: 26200-26249
owned_paths:
  - src/entity/falling.goose
  - src/world/hunger.goose
  - src/entity/player/vitals.goose
  - docs/work/W9-VITALS-01.md
target: Minecraft Java Edition 26.3 (Protocol 777, Data Version 5023)
status: completed_with_icr
---

# WP W9-VITALS-01 — Vanilla 26.3 Natural Regeneration & Anvil/Vitals Parity

## 1. Root-Cause Findings & Exact Formulas Fixed
Audited `bp1_anvil_fall_damage_on_player` (`#18`) and subsequent health/food drift (`#19–#59`) in `D:\LivingWorld-New\.cache\w7_cov_b\gameplay_suite.json`:
- **Anvil fall damage (`src/entity/falling.goose`)**: Verified **already exact Vanilla 26.3** (`min(40.0, ceil(fall_distance - 1.0) * 2.0)`). For `start_y = -55`, `land_y = -60` (`fall_dist = 5.0`), both Vanilla and LivingWorld deal **`8.0` damage** (`20.0 -> 12.0` HP). No code change needed in `src/entity/falling.goose` (all `test_area04_block_physics` anvil assertions remain green).
- **True root cause of `#18` (`14.0` vs `13.0`) and `#19–#59` (`15.33 -> 16.33 -> 17.33`, `food 20 -> 19 -> 17` vs stuck `13.0 / 20`)**:
  1. **`src/world/hunger.goose` (`tick_with_rules`)**: Fast saturation regeneration previously healed a flat `1.0` HP with `1.5` exhaustion every 10 ticks. Updated to exact Vanilla Java 26.3 `FoodData.tick`:
     - When `natural_regeneration && !bedrock_mode && food >= 20 && saturation > 0.0 && 0 < health < max_health`: every `10` ticks, `f = min(saturation, 6.0)`, `health_delta = f / 6.0`, `add_exhaustion(h, f)`.
     - Otherwise when `natural_regeneration && food >= 18 && 0 < health < max_health`: every `80` ticks, `health_delta = 1.0`, `add_exhaustion(h, 6.0)`.
     - Starting from `12.0` HP (`food=20, sat=5.0`), this reproduces Vanilla's exact trajectory: `12.0 -> 12.83 -> 13.50 -> 14.00` (end of `#18`) `-> 15.33` (`#19`) `-> 16.33, food=19` (`#20`) `-> 17.33, food=17` (`#21–#59`, regen halts at `food < 18`).
  2. **`src/entity/player/vitals.goose` (`tick_all_with_rules`)**: Previously gated `hunger::tick_with_rules` behind `can_hunger` (`gamemode == 0 || gamemode == 2`), freezing regeneration and exhaustion drain immediately when `#18` switched `DiffBot` back to Creative (`gamemode == 1`). Updated to run `hunger::tick_with_rules` for all alive non-Spectator players (`p.gamemode != 3`) matching Vanilla `ServerPlayer.tick() -> FoodData.tick()`, while keeping sprint gating and starvation damage strictly restricted to `can_hunger` (`Survival`/`Adventure`).

## 2. Verification Results
| Check | Command | Result |
|---|---|---|
| Format check | `goose format --check src tests tools livingworld.goose` | PASS (0 warnings) |
| Static check (main) | `goose check livingworld.goose` | PASS (0 warnings) |
| Static check (tests) | `goose check tests/run_tests.goose` | PASS (0 warnings) |
| Master test suite | `goose run tests/run_tests.goose` | PASS (`=== ALL TESTS PASSED ===`) |
| Block physics suite | `goose run tests/test_area04_block_physics.goose` | PASS (`[PASS] test_area04_block_physics`) |
| Player suite | `goose run tests/test_area10_player.goose` | FAIL at line 117 (pre-parity assertion expects flat `1.0` HP fast regen instead of Vanilla `5.0 / 6.0`; see `ICR-W9-VITALS-01-01`) |
| DAG / boundary check | `python -X utf8 tools/cli/check_deps.py` | PASS (383 files, 2186 edges, 0 violations, 0 cycles) |

## 3. Interface Change Requests (ICRs — Unowned Files)
1. **`ICR-W9-VITALS-01-01` (`tests/test_area10_player.goose:117` and `:1113`)**:
   - Line 117 (`test_hunger_and_starvation_parity`) and line 1113 (`test_pl6_effects_and_regen`) test 10-tick fast regen with `saturation: 5.0` and assert `1.0` HP healed (`18.0 -> 19.0`) from the old non-Vanilla formula.
   - **Requested change**: Update lines 117 and 1113 to expect Vanilla `5.0 / 6.0` (`0.833333...`) HP healed (i.e. `abs(fast_healed - (5.0 / 6.0)) < 0.001` and `abs(p.health - (18.0 + 5.0 / 6.0)) < 0.001`), or test with `saturation: 6.0` for `1.0` HP.
2. **`ICR-W9-VITALS-01-02` (`src/entity/player/vitals_combat.goose`)**:
   - In Vanilla `Player.hurt`, taking non-bypassing damage calls `causeFoodExhaustion(0.1F)`. Adding `hunger::add_exhaustion(p.hunger_state, 0.1)` in `apply_env_damage`/`apply_melee_damage` aligns exhaustion with strict `exhaustion > 4.0` semantics.
