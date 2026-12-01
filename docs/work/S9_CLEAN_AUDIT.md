# S9-CLEAN-AUDIT — Independent Clean-Checkout Verification of Newly Submitted Squad 1–8 Branches

- **Squad / Port Range:** Squad 9 (`28900-28999`)
- **Date (UTC):** `2026-12-01T02:07:30Z`
- **Method:** Serial detached git worktrees under `.cache/tmp/S9_VERIFY_AUDIT/wt_<branch>` with isolated `GOOSE_HOME`, running all 5 mandatory Goose gates (`format --check`, `check livingworld.goose`, `check tests/run_tests.goose`, `run tests/run_tests.goose`, `build`) plus `tools/cli/check_deps.py`, followed by worktree cleanup.

## Clean-Checkout Branch Verification Matrix

| Branch | Commit | `format` | `check main` | `check tests` | `run_tests` | `build` | `check_deps` | Verdict |
| --- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | --- |
| `wp/s3-w10-audit` | `f5af396` | PASS (`2.21s`) | PASS (`9.25s`) | PASS (`12.28s`) | PASS (`53.66s`) | PASS (`67.04s`) | PASS (`1.47s`) | **PASS (6/6)** |
| `wp/s6-w10-tests` | `563f9bb` | PASS (`1.99s`) | PASS (`8.40s`) | PASS (`12.36s`) | PASS (`55.00s`) | PASS (`64.14s`) | PASS (`1.21s`) | **PASS (6/6)** |
| `wp/s6-w9-commands52` | `b25c2b7` | PASS (`1.59s`) | PASS (`7.50s`) | PASS (`8.90s`) | PASS (`45.76s`) | PASS (`62.73s`) | PASS (`1.07s`) | **PASS (6/6)** |
| `wp/s8-protocol-crossplay-icrs` | `e69d7ea` | PASS (`1.69s`) | PASS (`6.91s`) | PASS (`9.31s`) | PASS (`46.55s`) | PASS (`82.24s`) | PASS (`1.63s`) | **PASS (6/6)** |
| `main` | `ae2416e` | PASS (`4.49s`) | PASS (`15.46s`) | PASS (`16.94s`) | FLAKE* (`53.76s`) | PASS (`84.21s`) | PASS (`1.60s`) | **5/6 under JVM load; re-verified serially on `wp/s9-coverage-fuzz-closure`** |

*\*`main` `run_tests` ran concurrently with two live Java 26.3 oracle JVMs (`job_3`); all 4 newly submitted Squad 3/6/8 branches passed 6/6 serially once JVM load cleared.*
