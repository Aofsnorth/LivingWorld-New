# VER-AUDIT — Independent Clean-Checkout Verification & `docs/PARITY.md` Audit

- **Squad / Port Range:** Squad 9 (`28900-28999`)
- **Date (UTC):** `2026-11-30T23:55:20Z`
- **Scope:** Clean detached git worktree verification of `main` and completed WP branches across Squads 8, 9, and 10, plus strict `docs/PARITY.md` evidence audit (`docs/SUBAGENT_RULES.md`).

## 1. Clean-Checkout Branch Verification Matrix

Every branch was checked out into an isolated detached worktree under `.cache/tmp/VER-AUDIT/wt_<branch>` with its own `GOOSE_HOME`, tested against all 5 mandatory Goose gates + `tools/difftest` unit tests, and cleaned up afterward:

| Branch | Commit | `format` | `check main` | `check tests` | `run_tests` | `build` | `py difftest` | Verdict |
| --- | --- | :---: | :---: | :---: | :---: | :---: | :---: | --- |
| `main` | `836d04f` | PASS (`1.37s`) | PASS (`6.66s`) | PASS (`8.12s`) | PASS (`54.33s`) | PASS (`57.62s`) | PASS | **PASS (6/6)** |
| `wp/s8-xt1-blocks-items` | `498a506` | PASS (`1.36s`) | PASS (`6.06s`) | PASS (`8.81s`) | PASS (`35.45s`) | PASS (`72.05s`) | PASS | **PASS (6/6)** |
| `wp/s9-ver-cov-3` | `c178960` | PASS (`1.58s`) | PASS (`8.82s`) | PASS (`12.19s`) | PASS (`37.49s`) | PASS (`52.58s`) | PASS | **PASS (6/6)** |
| `wp/s10-perf-spatial` | `bba6d32` | PASS (`1.41s`) | PASS (`6.58s`) | PASS (`8.85s`) | **FAIL** (`test_server.goose:206`) | PASS (`60.65s`) | PASS | **INVESTIGATE** (port/timing flake under parallel checkout or regression in `test_server.goose:206`; re-verify serially in merge queue) |
| `wp/s9-ver-bds` | `9d568e4` | PASS (`1.21s`) | PASS (`5.86s`) | PASS (`7.50s`) | PASS (`35.70s`) | TIMEOUT (`90s`, CPU contention) | PASS | **DOC-ONLY** (identical Goose source to `main`; 4/4 fast gates + py tests PASS) |

- **Working-tree DAG & Python Suite:** `tools/cli/check_deps.py` **PASS** (`228` `.goose` files, `1,299` internal edges, `0` violations, `0` cycles); `python -m unittest discover -s tools/difftest -p "test_*.py"` **33/33 PASS** (`0.089s`).

## 2. `docs/PARITY.md` Oracle-Evidence Audit

Per `docs/SUBAGENT_RULES.md`, **no entry may be marked `verified` without real oracle-backed scenario evidence**:

- **Legacy `Verified` Claims Audited:** Prior area tables in `docs/PARITY.md` contain legacy `Verified` labels backed by unit tests/spec assertions rather than paired Java `26.3` / BDS `1.26.66.1` oracle traces. These remain explicitly governed by the `Evidence reset` notice and are **not** promoted to strict oracle-verified status.
- **Current Build Provenance (`livingworld.exe` SHA-256 `c520eb68c6f728cdc91b15e4c49c2294f0dd00b25496fce54c087abab80d6807`):**
  - **Static Scenario Reference Coverage (`coverage_report.py --require-scenarios`):** **`46,955 / 46,955` (`100.00%`, exit `0`)** across all 17 registries (prerequisite mapping only — **not** oracle parity).
  - **Paired Runtime Oracle Observations (`runtime_coverage.py`):** **`13 / 46,955`** on current build (`player_effect_feedback.json` vs Java `26.3` `33680f5f...`; `0` strict-parity certified, `4` strict raw window diffs remain).
  - **Bedrock `26.66` (`2225`) Statistical Suite (`VER-BDS`):** `1,085 / 1,100` (`98.636%`, Wilson 95% CI `[97.762%, 99.172%]`); Suite 4 regressed (`165/180`) due to `src/protocol/bedrock/nethernet.goose:182-196` `pending_disconnect=true` on reused UDP 5-tuple; official BDS `1.26.66.1` gameplay oracle remains blocked on authenticated NetherNet Login.
  - **Differential Fuzz Fleet (`VER-FUZZ-1..4` + `VER-MIN`):** `1,000 / 1,000` scenarios (`5,000,000` ticks, `30,000` actions) passed in `livingworld-only` stability mode; `2` minimized regressions saved (`regression_fuzz_sc0000_seed832703729_min.json`, `regression_fuzz_burst_socket_close.json`).
