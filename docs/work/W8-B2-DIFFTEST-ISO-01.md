---
wp: W8-B2-DIFFTEST-ISO-01
branch: wp/w8-b2-difftest-iso-01
icr: ICR-W8-ADV-01
status: completed
owned_paths:
  - tools/difftest/difftest.py
  - docs/work/W8-B2-DIFFTEST-ISO-01.md
---

# W8-B2-DIFFTEST-ISO-01 — Difftest Oracle Gamerule & Per-Scenario Entity Isolation (`ICR-W8-ADV-01`)

## Summary

Implemented `ICR-W8-ADV-01` (from `docs/work/W8-PARITY-ADV-01.md`) in `tools/difftest/difftest.py` to eliminate the 65 / 82 harness-induced diffs in `world_advancements.json` and `entities_packets.json` caused by Vanilla oracle running with `spawn_mobs=true`, `random_tick_speed=3`, and non-player entities leaking across sequential scripted scenarios.

## Changes Made

- **`tools/difftest/difftest.py`**
  - Added `_scenario_uses_random_ticks(scenario)` and `_scenario_uses_mob_spawning(scenario)` opt-in detectors so scenarios that explicitly test crops, random ticks, or mob spawning (`bp4_bp5_crops.json`, `bp6_env_randomticks.json`, `crop_growth_*`, `*mobspawn*`, or explicit `gamerule random_tick_speed` / `spawn_mobs true` / `allow_random_ticks` / `allow_mob_spawning`) preserve their required gamerules.
  - Added `_configure_oracle_isolation(oracle, scenarios)` and called it immediately after `oracle.start()` to apply `gamerule spawn_mobs false`, `gamerule random_tick_speed 0`, and `kill @e[type=!minecraft:player]` unless opted out by a scenario in the suite, recording the applied flags in `oracle_meta["isolation"]`.
  - Added `_cleanup_lw_non_player_entities(...)` and `_cleanup_between_scripted_scenarios(...)`, invoked before each scripted Java scenario when `sc_idx > 0`, issuing `kill @e[type=!minecraft:player]` on both the Vanilla oracle and LivingWorld so summoned entities (`snow_golem`, `wither`, `tnt`, etc.) do not bleed across scenarios.

## Verification

Run inside `D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-DIFFTEST-ISO-01` (`wp/w8-b2-difftest-iso-01`):
- `python -X utf8 -m py_compile tools/difftest/difftest.py` — PASS
- `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py"` — PASS (`Ran 43 tests in 0.283s`, `OK`)
- Targeted unit assertions on `_configure_oracle_isolation` and `_cleanup_between_scripted_scenarios` (default, `bp4_bp5_crops`, `mobspawn`, and between-scenario oracle cleanup) — PASS
- `python -X utf8 tools/cli/check_deps.py` — PASS (`scanned 383 .goose files`, `0 violations`, `0 cycles`)
