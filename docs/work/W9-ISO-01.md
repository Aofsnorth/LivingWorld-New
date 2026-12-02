---
id: W9-ISO-01
owner: worker
branch: wp/w9-iso-01
status: done
deps:
  - W8-B2-GAMEPLAY-DIFFS-01
---

# W9-ISO-01 — Difftest Harness Isolation (Vitals Reset, Weather Drift Lock, Scenario Bounds Scoping)

## Brief
Implements Rank 1 (`W9-ISO-01`) from `docs/work/W8-B2-GAMEPLAY-DIFFS-01.md` to eliminate shared-world / shared-player harness isolation contamination (`ISO-1`, `ISO-2`, `ISO-3`, `ISO-4`; ~2,131 / 2,417 diffs in `gameplay_suite.json`) in `tools/difftest/difftest.py`.

## Changes (Owned Paths Only)
- `tools/difftest/difftest.py`:
  - **Inter-scenario player vitals/effects reset (`sc_idx > 0`)**: Extended `_cleanup_between_scripted_scenarios` and `_cleanup_lw_non_player_entities` to clear status effects and restore full health/food (`effect clear`, `effect give ... minecraft:instant_health 1 10 true`, `effect give ... minecraft:saturation 1 20 true`, stepping 2 ticks if the oracle is frozen) for the scenario's player username on both Vanilla oracle and LivingWorld so damage/hunger from scenarios like `bp1_anvil_fall_damage_on_player` never bleeds into later scenarios.
  - **Weather cycle isolation**: Added `_WEATHER_OPT_IN_TOKENS` and `_scenario_uses_weather(scenario)`; updated `_configure_oracle_isolation` to run `gamerule advance_weather false` and `weather clear` unless a scenario opts in to weather/rain/thunder/snow, and reset `weather clear` between scripted scenarios whenever the next scenario does not test weather.
  - **Optional scenario bounding-box scoping (non-breaking)**: Added `compute_scenario_bounds(scenario, pad=8)` (honoring explicit 6-element `scenario["bounds"]` or deriving padded bounds from step/command absolute coordinates) and `_pos_in_bounds(...)`; extended `diff_snapshots(..., scenario_bounds=None)` (default `None` preserves full backwards compatibility) and added `--scope-scenario-bounds` / `--bounds-pad` CLI flags in `main()`.
- `docs/work/W9-ISO-01.md`: Added this work-package report.

## Verification Results
All checks ran inside `D:\LivingWorld-New\.cache\wt_w9\W9-ISO-01`:
- `python -X utf8 -m py_compile tools/difftest/difftest.py` — **PASS**
- `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py" -v` — **PASS** (`Ran 44 tests in 0.161s — OK`)
- `python -X utf8 tools/cli/check_deps.py` — **PASS** (`383 .goose files`, `2186 internal import edges`, 0 violations, 0 cycles)
- Inline helper self-check (`_scenario_uses_weather`, `compute_scenario_bounds`, `diff_snapshots(..., scenario_bounds=...)`) — **PASS**

## ICRs
None.
