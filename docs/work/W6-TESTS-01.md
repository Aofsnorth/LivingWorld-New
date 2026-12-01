# WP W6-TESTS-01 — Standalone Goose Test Suite Audit & CI Wiring

- **Branch**: `wp/w6-tests-01` (base: `main @ c0cff80`)
- **Owned Paths**: `tools/cli/run_ci.py`, `docs/work/W6-TESTS-01.md`
- **Status**: Complete — **40 / 42** unwired standalone `tests/test_*.goose` suites verified passing and wired sequentially into `tools/cli/run_ci.py`; **2 / 42** failing on `main @ c0cff80` documented below as unwired ICRs.

## 1. Executive Summary

An audit of `tests/` against `tests/run_tests.goose` and `tools/cli/run_ci.py` identified **52** `.goose` files in `tests/`:
- **1** master test runner (`tests/run_tests.goose`)
- **9** library test modules imported and executed by `tests/run_tests.goose` (`run_all()`, no `fn main()`)
- **42** unwired standalone test entrypoints (`fn main()`), previously not executed by `tools/cli/run_ci.py` (only 3 of the 42 were run by `.github/workflows/ci.yml`: `test_area13_sounds_hud.goose`, `test_fluid_parity.goose`, `test_door_parity.goose`).

Every one of the 42 unwired standalone suites was tested sequentially with `goose check` and `goose run` under an isolated `GOOSE_HOME`:
- **42 / 42** passed `goose check`.
- **40 / 42** passed `goose run` cleanly with zero port collisions, zero flakiness, and zero untracked/dirty files left in the worktree.
- **2 / 42** failed runtime assertions on `main @ c0cff80` (`tests/test_area02_bedrock_protocol.goose` and `tests/test_area06_containers.goose`) and were left unwired per WP ownership rules.

## 2. Changes Made

- **`tools/cli/run_ci.py`**:
  - Added `STANDALONE_GOOSE_TESTS` tuple containing all 40 verified passing standalone `tests/test_*.goose` suites.
  - Added `discover_standalone_goose_tests(cwd, candidates=STANDALONE_GOOSE_TESTS)` which filters to existing files under `cwd` (keeping synthetic unit-test temp trees in `tools/cli/test_run_ci.py` 100% compatible).
  - Updated `assemble_ci_steps(..., skip_standalone_tests=False)` to append sequential `goose_standalone:<stem>` steps (`goose run tests/<file>`, timeout 120s) after `goose_build`.
  - Added `--skip-standalone-tests` CLI flag to `main()`.
  - Documented the 2 excluded failing suites inline with a pointer to this report.

## 3. Complete `tests/` Audit Table (52 Files)

### 3.1 Already Wired via `tests/run_tests.goose` (10 files)

| File | Role | Status |
|---|---|---|
| `tests/run_tests.goose` | Master test runner (`fn main()`) | Wired (`goose_test_suite`) |
| `tests/test_area01_java_protocol.goose` | Imported module (`run_all()`) | Wired via `run_tests.goose` |
| `tests/test_core.goose` | Imported module (`run_all()`) | Wired via `run_tests.goose` |
| `tests/test_crossplay.goose` | Imported module (`run_all()`) | Wired via `run_tests.goose` |
| `tests/test_entity.goose` | Imported module (`run_all()`) | Wired via `run_tests.goose` |
| `tests/test_gameplay.goose` | Imported module (`run_all()`) | Wired via `run_tests.goose` |
| `tests/test_registries.goose` | Imported module (`run_all()`) | Wired via `run_tests.goose` |
| `tests/test_server.goose` | Imported module (`run_all()`) | Wired via `run_tests.goose` |
| `tests/test_vanilla_parity.goose` | Imported module (`run_all()`) | Wired via `run_tests.goose` |
| `tests/test_world.goose` | Imported module (`run_all()`) | Wired via `run_tests.goose` |

### 3.2 Newly Wired Standalone Suites in `tools/cli/run_ci.py` (40 files)

| # | File | `goose check` | `goose run` | CI Step Name |
|---:|---|---|---|---|
| 1 | `tests/test_area03_worldgen.goose` | PASS (0.83s) | PASS (5.21s) | `goose_standalone:test_area03_worldgen` |
| 2 | `tests/test_area04_block_physics.goose` | PASS (1.46s) | PASS (2.02s) | `goose_standalone:test_area04_block_physics` |
| 3 | `tests/test_area05_redstone.goose` | PASS (1.54s) | PASS (3.11s) | `goose_standalone:test_area05_redstone` |
| 4 | `tests/test_area06_cg1_furnace.goose` | PASS (0.22s) | PASS (0.35s) | `goose_standalone:test_area06_cg1_furnace` |
| 5 | `tests/test_area06_cg2_enchant.goose` | PASS (2.41s) | PASS (2.61s) | `goose_standalone:test_area06_cg2_enchant` |
| 6 | `tests/test_area06_cg3_anvil_smithing.goose` | PASS (0.33s) | PASS (0.51s) | `goose_standalone:test_area06_cg3_anvil_smithing` |
| 7 | `tests/test_area06_cg4_brewing.goose` | PASS (0.22s) | PASS (0.36s) | `goose_standalone:test_area06_cg4_brewing` |
| 8 | `tests/test_area06_cg5_crafting.goose` | PASS (0.12s) | PASS (0.33s) | `goose_standalone:test_area06_cg5_crafting` |
| 9 | `tests/test_area06_cg678_block_entities.goose` | PASS (0.22s) | PASS (0.39s) | `goose_standalone:test_area06_cg678_block_entities` |
| 10 | `tests/test_area06_cg910_inv_clicks.goose` | PASS (2.98s) | PASS (2.53s) | `goose_standalone:test_area06_cg910_inv_clicks` |
| 11 | `tests/test_area07_it123_enchants_items.goose` | PASS (0.10s) | PASS (0.28s) | `goose_standalone:test_area07_it123_enchants_items` |
| 12 | `tests/test_area07_it456_drops_food.goose` | PASS (0.26s) | PASS (0.47s) | `goose_standalone:test_area07_it456_drops_food` |
| 13 | `tests/test_area07_it78_projectiles_misc.goose` | PASS (0.47s) | PASS (0.59s) | `goose_standalone:test_area07_it78_projectiles_misc` |
| 14 | `tests/test_area07_items.goose` | PASS (0.61s) | PASS (3.55s) | `goose_standalone:test_area07_items` |
| 15 | `tests/test_area08_mobs.goose` | PASS (1.64s) | PASS (2.25s) | `goose_standalone:test_area08_mobs` |
| 16 | `tests/test_area09_villagers_bosses.goose` | PASS (1.23s) | PASS (1.53s) | `goose_standalone:test_area09_villagers_bosses` |
| 17 | `tests/test_area10_player.goose` | PASS (4.73s) | PASS (11.16s) | `goose_standalone:test_area10_player` |
| 18 | `tests/test_area11_commands.goose` | PASS (2.69s) | PASS (3.22s) | `goose_standalone:test_area11_commands` |
| 19 | `tests/test_area12_world_systems.goose` | PASS (1.68s) | PASS (2.23s) | `goose_standalone:test_area12_world_systems` |
| 20 | `tests/test_area12_ws1_time_weather.goose` | PASS (0.08s) | PASS (0.12s) | `goose_standalone:test_area12_ws1_time_weather` |
| 21 | `tests/test_area12_ws2_portals.goose` | PASS (0.73s) | PASS (3.59s) | `goose_standalone:test_area12_ws2_portals` |
| 22 | `tests/test_area12_ws3_light.goose` | PASS (0.20s) | PASS (0.43s) | `goose_standalone:test_area12_ws3_light` |
| 23 | `tests/test_area12_ws4_java_save.goose` | PASS (0.19s) | PASS (0.38s) | `goose_standalone:test_area12_ws4_java_save` |
| 24 | `tests/test_area12_ws5_bedrock_save.goose` | PASS (0.16s) | PASS (0.35s) | `goose_standalone:test_area12_ws5_bedrock_save` |
| 25 | `tests/test_area12_ws6_nbt_persistence.goose` | PASS (0.28s) | PASS (0.38s) | `goose_standalone:test_area12_ws6_nbt_persistence` |
| 26 | `tests/test_area12_ws7_hud_border.goose` | PASS (1.21s) | PASS (1.37s) | `goose_standalone:test_area12_ws7_hud_border` |
| 27 | `tests/test_area13_fx1_sounds.goose` | PASS (0.09s) | PASS (0.09s) | `goose_standalone:test_area13_fx1_sounds` |
| 28 | `tests/test_area13_fx2_particles.goose` | PASS (0.08s) | PASS (0.09s) | `goose_standalone:test_area13_fx2_particles` |
| 29 | `tests/test_area13_fx3_anim_meta.goose` | PASS (0.90s) | PASS (0.75s) | `goose_standalone:test_area13_fx3_anim_meta` |
| 30 | `tests/test_area13_sounds_hud.goose` | PASS (2.77s) | PASS (5.15s) | `goose_standalone:test_area13_sounds_hud` |
| 31 | `tests/test_area14_crossplay.goose` | PASS (2.82s) | PASS (3.05s) | `goose_standalone:test_area14_crossplay` |
| 32 | `tests/test_bp11_devices.goose` | PASS (1.07s) | PASS (1.41s) | `goose_standalone:test_bp11_devices` |
| 33 | `tests/test_bp12_14_interact.goose` | PASS (1.02s) | PASS (1.48s) | `goose_standalone:test_bp12_14_interact` |
| 34 | `tests/test_bp3_fire.goose` | PASS (0.51s) | PASS (1.10s) | `goose_standalone:test_bp3_fire` |
| 35 | `tests/test_bp4_bp5_crops.goose` | PASS (0.75s) | PASS (1.22s) | `goose_standalone:test_bp4_bp5_crops` |
| 36 | `tests/test_bp6_randomticks.goose` | PASS (0.91s) | PASS (1.11s) | `goose_standalone:test_bp6_randomticks` |
| 37 | `tests/test_bp7_support.goose` | PASS (0.78s) | PASS (1.12s) | `goose_standalone:test_bp7_support` |
| 38 | `tests/test_bp9_bp10_redstone.goose` | PASS (1.29s) | PASS (2.33s) | `goose_standalone:test_bp9_bp10_redstone` |
| 39 | `tests/test_door_parity.goose` | PASS (2.59s) | PASS (3.03s) | `goose_standalone:test_door_parity` |
| 40 | `tests/test_fluid_parity.goose` | PASS (0.63s) | PASS (4.01s) | `goose_standalone:test_fluid_parity` |

### 3.3 Unwired / Failing Standalone Suites on `main @ c0cff80` (ICRs — 2 files)

| File | `goose check` | `goose run` | Exact Failure & Root Cause |
|---|---|---|---|
| `tests/test_area02_bedrock_protocol.goose` | PASS (6.81s) | **FAIL** (rc=1, 8.60s) | `goose runtime error: assert failed (tests/test_area02_bedrock_protocol.goose:1102)` — `assert(has_bytes(sbody, marker))` fails on `bedrock_packets::encode_start_game(...)` where the test expects a 23-byte `StartGame` `LevelSettings` sequence ending in `BaseGameVersion = "1.26.66"` (`0x04, 0x04 0x00 0x00 0x00, 10x 0x00, 7, "1.26.66"`). |
| `tests/test_area06_containers.goose` | PASS (0.24s) | **FAIL** (rc=1, 0.41s) | `goose runtime error: assert failed (tests/test_area06_containers.goose:292)` — `assert(!too_exp.ok && too_exp.too_expensive && too_exp.level_cost == 64)` fails in `test_anvil_mechanics` for a pure rename with `prior_work = 6` (`container::anvil_process(sword, left_e, 6, item::empty_stack(), empty_es, 0, true, false)`). |

**Interface Change Requests (ICRs)**:
- **ICR-1 (`tests/test_area02_bedrock_protocol.goose`)**: Reconcile `StartGame` `LevelSettings` byte-marker expectation at line 1102 against current `bedrock_packets::encode_start_game` (`src/protocol/bedrock_packets/handshake_login.goose`), then add `"tests/test_area02_bedrock_protocol.goose"` to `STANDALONE_GOOSE_TESTS` in `tools/cli/run_ci.py`.
- **ICR-2 (`tests/test_area06_containers.goose`)**: Reconcile pure-rename `prior_work = 6` `too_expensive` / `level_cost` expectation at line 292 against `container::anvil_process` (`src/gameplay/container/`), then add `"tests/test_area06_containers.goose"` to `STANDALONE_GOOSE_TESTS` in `tools/cli/run_ci.py`.

## 4. Verification Evidence

- **`py_compile`**: `python -X utf8 -m py_compile tools/cli/run_ci.py` — **PASS**
- **Unit tests**: `python -X utf8 -m unittest tools/cli/test_run_ci.py` — **PASS** (`Ran 6 tests in 1.088s OK`)
- **Full unified CI gate**:
  `python -X utf8 tools/cli/run_ci.py --cwd D:\LivingWorld-New\.cache\wt_active\W6-TESTS-01 --goose-home D:\LivingWorld-New\.cache\tmp\lw\W6-TESTS-01\goose_home --out-bin D:\LivingWorld-New\.cache\tmp\lw\W6-TESTS-01\livingworld.exe --json`
  - **Result**: `OVERALL: True` — **52 / 52 steps PASS (0 FAIL)**
  - Breakdown:
    - 5 mandatory Goose gates: `goose_format` (1.656s), `goose_check_main` (9.104s), `goose_check_tests` (12.147s), `goose_test_suite` (44.485s), `goose_build` (79.284s) — **ALL 5 PASS**
    - Architecture & hygiene gates: `dag_check` (1.218s), `gen_indexes_check` (0.225s), `old_version_grep` (0.160s) — **ALL 3 PASS**
    - Newly wired standalone Goose suites: `goose_standalone:*` — **40 / 40 PASS**
    - Python unit tests: `py_tests:tools/cli` (8.874s), `py_tests:tools/codegen` (4.740s), `py_tests:tools/difftest` (0.533s), `py_tests:tools/oracle` (12.661s) — **ALL 4 PASS**
