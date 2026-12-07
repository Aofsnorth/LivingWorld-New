# VP-QA06: Difftest Fuzzer, Shrinker & Regression Corpus Audit (Read-Only)

- **Work Package**: `VP-QA06` (read-only QA audit)
- **Status**: `audited`
- **Files Inspected**:
  - `docs/FUZZ_REPORT.md`
  - `tools/difftest/fuzzer.py` (lines 759–839, 1197–1206)
  - `tools/difftest/test_fuzzer.py`
  - `tools/difftest/scenarios/regression_fuzz*.json`

## Verified Findings

### 1. Stale Dry-Run Report (`docs/FUZZ_REPORT.md`)
- Generated `2026-12-03T06:53:25Z` in **`dry-run`** mode (`seed=42`, `5/5` scenarios, `250` ticks, `80` actions, `9/9` categories, elapsed `0.00s`).
- Records **pre-`VP-F08`** shrinker metrics (`16 -> 2` steps in **53 evals**, before memoization).
- **`0` live-server fuzz runs** are recorded in `docs/FUZZ_REPORT.md`.

### 2. Fresh Dry-Run Re-Verification (`fuzzer.py`)
- Executed: `python tools/difftest/fuzzer.py --dry-run --shrink --scenarios 5 --ticks 50 --seed 42` -> **`rc=0`** (temp report removed cleanly).
- Result: `5/5` passed, `9/9` action categories exercised (`block_break_place: 10`, `sprint_sneak: 10`, `item_use: 5`, `chat_commands: 20`, `entity_interaction: 5`, `movement: 5`, `hotbar_switch: 5`, `container: 15`, `jump: 5`).
- `dry_run_shrink_check`: **`16 -> 2` steps in `26` evals (`-50.9%` vs. 53 in stale report), `verified: true`**.

### 3. Shrinker Logic & Signature Nuance (`tools/difftest/fuzzer.py`)
- `minimize_steps` (`759-839`): Two-phase minimization — Phase 1 binary search on prefix + Phase 2 Zeller's `ddmin` with JSON-key memoization (`cache`) and `len(chunks) > 2` guard skipping redundant 2-chunk complements.
- **Signature Drift Risk (`1197-1206`)**: `_shrink_reproduces` accepts any candidate where `target_sig & _issue_signature(cand_issues)` is non-empty (**intersection of field names**, not exact/subset match on message/coordinate). Shrinking can silently slip from one failure to a different failure sharing the same field name (e.g., different `block` coordinate).
- `min_issues_holder[0] = cand_issues` is safe under current greedy `minimize_steps` (every `_test(...) == True` immediately updates `best`), but would drift if backtracking were added.

### 4. Saved Regression Corpus & Path Mismatch
- Verified **10 saved files** matching `tools/difftest/scenarios/regression_fuzz*.json`:
  - `regression_fuzz_burst_socket_close.json` (1 step)
  - `regression_fuzz_sc0000_seed832703729_min.json` (1 step)
  - `regression_fuzz_setblock_broadcast.json` (1 step)
  - `regression_fuzz_use_item_on_out_of_reach.json` (1 step)
  - `regression_fuzz_w5_shard1_dig_sc0007_min.json` (6 steps)
  - `regression_fuzz_w5_shard1_flat_y61_sc0006_min.json` (3 steps)
  - `regression_fuzz_w6_shard1_container_open_sc0003_min.json` (1 step)
  - `regression_fuzz_w6_shard1_place_resync_sc0000_min.json` (1 step)
  - `regression_fuzz_w6_shard1_randomtick_y62_sc0013_min.json` (1 step)
  - `regression_fuzz_w6_shard1_xp_level_sc0011_min.json` (1 step)
- **Default Output Dir Mismatch**: `fuzzer.py` defaults `--out-dir` to `tools/difftest/scenarios/fuzz_regressions`, which currently **does not exist** (`os.path.isdir == False`); all 10 curated regressions live directly in `tools/difftest/scenarios/`.

### 5. Unit Test Coverage Gap (`tools/difftest/test_fuzzer.py`)
- Only **2 unit tests** exist (both targeting `_build_isolation_reset_commands`).
- **0 unit tests** cover `minimize_steps`, `_issue_signature`, `save_regression_scenario`, or `check_livingworld_invariants`.

## Recommended Follow-Ups (Outside Read-Only Scope)
1. Refresh `docs/FUZZ_REPORT.md` from a real paired live-server fuzz run (never present dry-run as live fuzz coverage).
2. Tighten `_shrink_reproduces` to match `(field, kind/location)` or support `--strict-signature`.
3. Add unit tests for `minimize_steps`, `_issue_signature`, `save_regression_scenario`, and `check_livingworld_invariants`.
4. Align `--out-dir` default or clearly document manual promotion from `fuzz_regressions/` into `tools/difftest/scenarios/`.

## Verification Notes
- Read-only audit: zero source/tool/scenario files modified; only `docs/work/VP-QA06.md` written.
