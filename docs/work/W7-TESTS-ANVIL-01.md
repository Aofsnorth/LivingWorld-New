# WP W7-TESTS-ANVIL-01 — Anvil Pure-Rename Test Fix & 42/42 Standalone CI Wiring

- **Branch / Worktree**: `wp/w7-tests-anvil-01` (`.cache/wt_w7/W7-TESTS-ANVIL-01`, base: `main @ da7fa18`)
- **Targets**: Java `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`) & Bedrock `26.66` (Protocol `2225`)
- **Owned Paths**: `src/gameplay/container/anvil.goose` (note: actual module is `src/gameplay/container/workstation_anvil.goose`, no change required), `tests/test_area06_containers.goose`, `tools/cli/run_ci.py`, `docs/work/W7-TESTS-ANVIL-01.md`
- **Status**: Complete — `tests/test_area06_containers.goose` fixed and wired into `STANDALONE_GOOSE_TESTS` in `tools/cli/run_ci.py` (**42/42** standalone Goose suites, **54/54** unified CI checks passing).

## 1. Root Cause Analysis

On `main @ da7fa18`, `tests/test_area06_containers.goose` failed at line 292 inside `test_anvil_mechanics()`:

```goose
let too_exp = container::anvil_process(sword, left_e, 6, item::empty_stack(), empty_es, 0, true, false);
assert(!too_exp.ok && too_exp.too_expensive && too_exp.level_cost == 64);
```

In commit `9a72fd8` (`fix(containers): CG3 anvil pure-rename 39-cap, wolf armor & break roll`, see `docs/work/CG3.md`), `container::anvil_process` in `src/gameplay/container/workstation_anvil.goose` was updated to match vanilla Java `26.3` `AnvilMenu.createResult()` semantics:
- A **pure rename** (`rename_requested && !used_right`, i.e., empty right slot) caps `level_cost` at `39` (`ANVIL_TOO_EXPENSIVE - 1`) even when prior-work penalty `>= 40` (`prior_work = 6` -> penalty `63`), succeeds in Survival (`ok == true`, `too_expensive == false`), and leaves `result_prior_work` unchanged (`6`).
- This vanilla behavior was already verified in `tests/test_area06_cg3_anvil_smithing.goose`, but the older test in `tests/test_area06_containers.goose:292` still asserted the pre-CG3 behavior (expecting a pure rename at `prior_work = 6` to fail with `too_expensive == true` and `level_cost == 64`).
- Consequently, `W6-TESTS-01` left `tests/test_area06_containers.goose` excluded from `STANDALONE_GOOSE_TESTS` (tracked as ICR-2 in `docs/work/W6-TESTS-01.md`).

Because `src/gameplay/container/workstation_anvil.goose` already implements the correct vanilla Java `26.3` rule, no server/production code change was required.

## 2. Changes Made

1. **`tests/test_area06_containers.goose`** (`test_anvil_mechanics`):
   - Verified pure rename at `prior_work = 6` caps `level_cost` at `39`, succeeds in Survival (`ok && !too_expensive`), and preserves `result_prior_work == 6`.
   - Verified the `Too Expensive!` cap (`>= 40` levels) on an actual repair/combine operation (`sword` at `prior_work = 6` + enchanted `book` with `right_e`: penalty `63` + Sharpness IV `4*1` + Looting II `2*2` = `71 >= 40`): fails in Survival (`!ok && too_expensive && level_cost == 71`) and succeeds in Creative (`ok && !too_expensive && level_cost == 71`).
2. **`tools/cli/run_ci.py`**:
   - Added `"tests/test_area06_containers.goose"` to `STANDALONE_GOOSE_TESTS` (now **42/42** standalone `tests/test_*.goose` suites).
   - Removed the obsolete exclusion comment referencing `W6-TESTS-01.md`.
3. **`docs/work/W7-TESTS-ANVIL-01.md`**:
   - Recorded root cause, fix, and full gate/CI verification evidence.

## 3. Verification Evidence

### 3.1 Targeted Checks & Python Unit Tests
- `python -X utf8 -m py_compile tools/cli/run_ci.py` — **PASS**
- `python -X utf8 tools/cli/check_deps.py --root .` — **PASS** (`scanned 382 .goose files (2171 internal import edges); 0 layer/edition/lw.build violations, 0 import cycles`)
- `python -X utf8 -m unittest tools/cli/test_run_ci.py` — **PASS** (`Ran 6 tests in 1.090s OK`)
- `goose format --check tests/test_area06_containers.goose` — **PASS**
- `goose run tests/test_area06_containers.goose` — **PASS** (`[PASS] test_area06_containers`)
- `goose run tests/test_area06_cg3_anvil_smithing.goose` — **PASS** (`[PASS] test_area06_cg3_anvil_smithing`)

### 3.2 Unified CI Gate (`tools/cli/run_ci.py`) — **54 / 54 PASS**

Command:
```bash
python -X utf8 tools/cli/run_ci.py \
  --cwd D:\LivingWorld-New\.cache\wt_w7\W7-TESTS-ANVIL-01 \
  --goose-home D:\LivingWorld-New\.cache\tmp\lw\W7-TESTS-ANVIL-01\goose_home \
  --out-bin D:\LivingWorld-New\.cache\tmp\lw\W7-TESTS-ANVIL-01\livingworld.exe
```

Result: **`OVERALL: PASS` (54 / 54 checks PASS, 0 FAIL, exit code 0)**

- **5 Mandatory Goose Gates (5/5 PASS)**:
  - `goose_format`: PASS (`2.196s`)
  - `goose_check_main`: PASS (`10.939s`)
  - `goose_check_tests`: PASS (`15.924s`)
  - `goose_test_suite`: PASS (`45.524s`)
  - `goose_build`: PASS (`77.973s`)
- **Architecture & Hygiene Gates (3/3 PASS)**:
  - `dag_check`: PASS (`1.26s`)
  - `gen_indexes_check`: PASS (`0.178s`)
  - `old_version_grep`: PASS (`0.143s`)
- **Standalone Goose Suites (42/42 PASS)**:
  - All 42 suites in `STANDALONE_GOOSE_TESTS` passed, including `goose_standalone:test_area06_containers` (`0.553s`) and `goose_standalone:test_area06_cg3_anvil_smithing` (`0.306s`).
- **Python Unit Tests (4/4 PASS)**:
  - `py_tests:tools/cli` (`8.6s`), `py_tests:tools/codegen` (`4.732s`), `py_tests:tools/difftest` (`0.78s`), `py_tests:tools/oracle` (`11.431s`).

### 3.3 Oracle Note
- No production server code (`src/**`) was modified; `src/gameplay/container/workstation_anvil.goose` was unchanged from `main @ da7fa18` (previously verified in `docs/work/CG3.md`).

## 4. Interface Change Requests (ICRs)

None.
