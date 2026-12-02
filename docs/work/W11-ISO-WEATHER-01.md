---
wp: W11-ISO-WEATHER-01
wave: 11
branch: wp/w11-iso-weather-01
ports: 29720-29739
baseline_head: f9bc873
status: done
owned_paths:
  - tools/difftest/difftest.py
  - tools/difftest/test_difftest_isolation.py
  - docs/work/W11-ISO-WEATHER-01.md
---

# W11-ISO-WEATHER-01 — Difftest Weather Cycle Isolation (R5) & Inter-Scenario Player Vitals Reset (R1)

## Root Causes Identified in `W10-GAMEPLAY-REVERIFY-01`
1. **R5 Weather Cycle Isolation (`5` ambient lightning fire diffs in `fillbiome_and_locate_biomes`)**:
   - `_scenario_uses_weather` previously matched `scenario.get("_source", "")` (the JSON filename) and the `"snow"` token. Because `fillbiome_and_locate_biomes` lives in `biomes_weather_world.json`, it was falsely classified as a weather scenario, skipping `weather clear` right after `weather_time_difficulty_and_worldborder` ran `weather thunder`.
   - `_configure_oracle_isolation` disabled `advance_weather` (`doWeatherCycle`) only when **zero** scenarios in the entire suite matched `_scenario_uses_weather`. In any multi-scenario suite containing `weather_time_difficulty_and_worldborder` or `bp3_fire_rain_extinguish`, `weather_cycle_disabled` became `False` globally even though explicit `/weather rain` and `/weather thunder` commands work with `advance_weather false`.
   - `_cleanup_between_scripted_scenarios` did not re-enforce `gamerule advance_weather false` between scenarios.
2. **R1 Inter-Scenario Player Vitals Leakage (`79` diffs across `40` scenarios, blocking `24` immediate 0-diff PASSes)**:
   - In `run_scenario_on_port`, the Java bot disconnects in `finally: bot.close()` at the end of every scenario.
   - When `_cleanup_between_scripted_scenarios` ran before the next scenario, LivingWorld's cleanup connected a temporary `Java263Bot` (so `@s` was online and healed to `20/20`), whereas the Vanilla oracle path sent `oracle.send_command("effect clear/give DiffBot ...")` while `DiffBot` was **offline** (`No entity was found`). As a result, damage from `#18` (`bp1_anvil_fall_damage_on_player`) persisted on Vanilla (`health 14.0 -> 17.33`, `food 20 -> 17`) across all subsequent scenarios.
   - Additionally, `minecraft:saturation 1 20 true` lasts 20 ticks on LivingWorld; following up with a post-heal `effect clear` ensures zero lingering active effects on both servers.

## Changes Made
- `tools/difftest/difftest.py`:
  - **Weather cycle isolation (R5)**:
    - Narrowed `_WEATHER_OPT_IN_TOKENS` to `("weather", "rain", "thunder", "storm")` and updated `_scenario_uses_weather` to inspect only `scenario["name"]` (not `_source` filename), `allow_weather`, and explicit weather commands.
    - Added `_scenario_uses_weather_cycle` (true only when `allow_weather_cycle` or `gamerule advance_weather true` / `gamerule doweathercycle true` is present).
    - Updated `_configure_oracle_isolation` to disable `advance_weather` and run `weather clear` whenever no scenario opts in to natural weather cycling (or when scenario 0 does not opt in), reporting `weather_cycle_disabled: not allow_weather_cycle`.
    - Updated `_cleanup_between_scripted_scenarios` and `_cleanup_lw_non_player_entities` to enforce `gamerule advance_weather false` (or `true` when the next scenario opts in to weather cycling) and `weather clear` for non-weather scenarios on both Vanilla oracle and LivingWorld.
  - **Inter-scenario player vitals reset (R1)**:
    - Added `_pump_until_vitals_restored` to pump socket updates (and step frozen oracles) until `health >= 20.0` and `food >= 20`.
    - Added `_cleanup_oracle_player_vitals` to connect a temporary `Java263Bot` to the Vanilla oracle so `username` is online when `effect clear`, `minecraft:instant_health 1 10 true`, `minecraft:saturation 1 20 true`, and a trailing `effect clear` execute.
    - Updated `_cleanup_lw_non_player_entities` with the same drain -> clear -> instant_health + saturation -> pump-until-restored -> trailing `effect clear` sequence.
    - Updated `_cleanup_between_scripted_scenarios` (and its call site in `main()`) to pass `vanilla_port=args.vanilla_port`, handle both managed `--use-oracle` and external Vanilla server modes, and fall back gracefully if no live socket port is present.
- `tools/difftest/test_difftest_isolation.py`:
  - Added 5 unit tests covering `_scenario_uses_weather`, `_scenario_uses_weather_cycle`, `_configure_oracle_isolation` (mixed suites and explicit opt-in), `_cleanup_between_scripted_scenarios` (online Vanilla oracle bot + LivingWorld vitals/weather cleanup), and frozen-oracle tick stepping.
- `docs/work/W11-ISO-WEATHER-01.md`:
  - Recorded root causes, changes, and verification results.

## Verification
All checks ran inside `D:\LivingWorld-New\.cache\wt_w11\W11-ISO-WEATHER-01`:
- `py -X utf8 -m py_compile tools/difftest/difftest.py tools/difftest/test_difftest_isolation.py` — **PASS**
- `py -X utf8 -m unittest discover -s tools/difftest -p "test_*.py" -v` — **PASS** (`Ran 49 tests in 0.499s — OK`)
