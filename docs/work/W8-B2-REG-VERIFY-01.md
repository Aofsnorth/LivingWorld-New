---
wp: W8-B2-REG-VERIFY-01
wave: 8
batch: 2C
branch: wp/w8-b2-reg-verify-01
ports: 27550-27599
status: done
owned_paths:
  - docs/work/W8-B2-REG-VERIFY-01.md
---

# W8-B2-REG-VERIFY-01 — Full Python & Registry Verification Report

- **Worktree / Branch**: `D:\LivingWorld-New\.cache\wt_w8_b2\W8-B2-REG-VERIFY-01` / `wp/w8-b2-reg-verify-01` (base `3e901f6`)
- **Isolated `GOOSE_HOME`**: `D:\LivingWorld-New\.cache\tmp\lw\W8-B2-REG-VERIFY-01\goose_home`
- **Status**: `done` — **8 / 8** Python/CLI/codegen/unittest gates **PASS** (`94 / 94` Python unit tests OK) + **`test_registries::run_all()` PASS** via `tests/run_tests.goose` (`9 / 9` Goose suites OK).

## 1. Suite Pass / Fail Summary

| # | Suite / Command | Result | Pass / Fail Count | Duration | Key Output |
|---:|---|:---:|---:|---:|---|
| 1 | `python -X utf8 tools/cli/check_deps.py` | **PASS** | `1 / 1` (`0` fail) | `1.17s` | Scanned `383` `.goose` files, `2,181` internal import edges; `0` violations, `0` cycles |
| 2 | `python -X utf8 tools/cli/wp_status.py --check-ownership` | **PASS** | `391 / 391` (`0` fail) | `0.22s` | `391` tracked source files (`src/**/*.{goose,c}` + `livingworld.goose`), `0` orphans, `0` duplicates, `0` stale |
| 3 | `python -X utf8 tools/cli/wp_status.py --summary` | **PASS** | `201` docs (`0` fail) | `0.16s` | `201` WP reports (`6` YAML front matter; `25` done, `1` blocked, `175` unspecified; `W8: 9`) |
| 4 | `python -X utf8 tools/codegen/gen_indexes.py --check` | **PASS** | `434 / 434` (`0` fail) | `0.19s` | Generated index up-to-date (`434` `.goose` files, `sha256=e08400771f14`) |
| 5 | `python -X utf8 -m unittest discover -s tools/cli -p "test_*.py"` | **PASS** | `21 / 21` (`0` fail) | `8.89s` | All `test_check_deps`, `test_merge_queue`, `test_run_ci` tests OK |
| 6 | `python -X utf8 -m unittest discover -s tools/codegen -p "test_*.py"` | **PASS** | `7 / 7` (`0` fail) | `5.06s` | `lw_block_table_26_3.c` verified (`1,286` blocks, `35,723` states, `0` mismatches); `generated_damage_feedback.goose` byte-exact |
| 7 | `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py"` | **PASS** | `43 / 43` (`0` fail) | `0.21s` | All bot DSL, contact motion, and runtime coverage tests OK |
| 8 | `python -X utf8 -m unittest discover -s tools/oracle -p "test_*.py"` | **PASS** | `23 / 23` (`0` fail) | `19.83s` | All BDS pool, Java oracle pool, trace cache, and record CLI tests OK |
| 9a | `goose run tests/test_registries.goose` *(direct)* | **N/A (rc=1)** | `0 / 0` (module) | `0.03s` | Not a standalone entrypoint: library module `namespace test_registries; fn run_all()` relies on `import lw from "../src"` in `tests/run_tests.goose` |
| 9b | `goose run tests/run_tests.goose` *(runs `test_registries::run_all()`)* | **PASS** | `9 / 9` (`0` fail) | `51.25s` | `[PASS] test_registries (all canonical 26.3 / Bedrock 2225 / SteelMC checks passed)` + all 8 sibling suites PASS |

## 2. Aggregate Counts

- **Python CLI / Index / Ownership Gates**: **4 / 4 PASS** (`0` failures)
- **Python Unit Tests (`unittest discover` across `tools/{cli,codegen,difftest,oracle}`)**: **94 / 94 PASS** (`21 + 7 + 43 + 23`, `0` failures, `0` errors)
- **Goose Registry Verification (`test_registries::run_all()` via `tests/run_tests.goose`)**: **PASS** (`9 / 9` master suites OK, `0` failures)
- **Non-Blocking Note**: `tests/test_registries.goose` is designed as a library module imported by `tests/run_tests.goose` (`import lw from "../src"; import test_registries;`) rather than a standalone executable, so direct `goose run tests/test_registries.goose` returns `rc=1` on module resolution (`lw.gameplay.blocks`); running `goose run tests/run_tests.goose` executes and passes `test_registries::run_all()` cleanly.
