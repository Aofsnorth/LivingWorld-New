# LivingWorld-New Canonical Performance Results Ledger (`bench/RESULTS.md`)

> **Restored:** `2026-12-06` (Wave 3 `VP-W3-10` / `S100`, closing `VP-PF01` F1 & `VP-PF10` broken-link findings).  
> **Freshness Notice (Honest Baseline):** No new exclusive-slot runtime benchmarks have been executed on `main @ 3fee7e9` (Wave 104I) or the active `VP-Wave-1`/`VP-Wave-2` working tree. All measured numbers below are verified historical exclusive-slot runs from [`docs/PERF_LOG.md`](../docs/PERF_LOG.md) (Wave 19 `ebf8909` on `2026-12-04`; Wave 15–16 `30d9805` / `e0b2bc8` / `ca6951b` on `2026-12-03`). Gate **`G7` remains FAIL** pending post-Wave-2/3 exclusive-slot re-verification and manual retail GUI sign-off (`docs/work/VP-QA10-W2-ADDENDUM.md`).

---

## 1. Latest Verified Exclusive-Slot MSPT & RSS Baselines

### 1.1 Wave 19 Integrated Exclusive Benchmark (`2026-12-04`, `2d1e118` → `main @ ebf8909`)

Run via `tools/bench/bench_mspt.py --execution-slot exclusive` (250 measured ticks after 200 warmup ticks, zero competing workers; source: `docs/PERF_LOG.md`):

| Scenario | Mean MSPT | p50 MSPT | p95 MSPT | p99 MSPT | Max MSPT | Effective TPS | Ticks > 50 ms | Status vs Target |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :--- |
| `idle` | `0.0568 ms` | `0.0549 ms` | `0.0737 ms` | `0.0895 ms` | `0.1005 ms` | `20.0005` | `0` | PASS (`-18.8%` vs `21cac60`) |
| `bots20` | `0.7276 ms` | `0.7563 ms` | `0.9115 ms` | `0.9781 ms` | `1.0606 ms` | `20.0000` | `0` | **OPEN (`RSK-04`)**: p99 beats Java `26.3` (`1.20 ms`), mean above `0.50 ms` target |

*(RSS, `bots100`, `bots300`, `chunkgen`, `world_io`, and soak were not re-run in Wave 19; see Wave 15–16 below.)*

### 1.2 Wave 15–16 Full Exclusive-Slot Suite (`2026-12-03`, `30d9805` / `ca6951b`)

Source: `docs/PERF_LOG.md` (`livingworld.exe` SHA-256 `a7c8d4fc...` for `30d9805`; `ca6951b` for `chunkgen`):

| Scenario | Commit | Mean MSPT | p50 MSPT | p95 MSPT | p99 MSPT | Max MSPT | Effective TPS | Ticks > 50 ms | Peak RSS |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `idle` | `30d9805` | `0.0709 ms` | `0.0679 ms` | `0.0990 ms` | `0.1181 ms` | `0.1706 ms` | `19.9999` | `0` | `9.45 MiB` |
| `bots20` | `30d9805` | `0.6649 ms` | `0.6258 ms` | `0.9368 ms` | `1.0211 ms` | `1.1626 ms` | `19.9976` | `0` | `16.21 MiB` |
| `bots100` | `30d9805` | `11.4151 ms` | — | `13.0732 ms` | `14.0327 ms` | `19.8874 ms` | `20.0103` | `0` | `33.29 MiB` |
| `bots300` | `30d9805` | `21.4675 ms` | `21.0882 ms` | `26.7066 ms` | `30.7881 ms` | `33.9557 ms` | `20.0002` | `0` | `73.40 MiB` |
| `chunkgen` | `ca6951b` | `1.4278 ms` | `0.3999 ms` | `4.5344 ms` | `5.4343 ms` | `5.9320 ms` | `19.9983` | `0` | `186.82 MiB` |
| `world_io` | `30d9805` | `0.0607 ms` | — | `0.0872 ms` | `0.0925 ms` | — | — | `0` | `9.36 MiB` |

---

## 2. 1-Hour Exclusive Multi-Bot Soak (`D8` / `D12`)

- **Artifact:** `.cache/soak-1h-e0b2bc8.json` (`2026-12-03`, commit `e0b2bc8`, SHA-256 `a81283bac24585f4112eab741a2bf4e23d3a89f5ebab4413ae6f341b417e3de7`).
- **Command:** `bench_soak.py --duration-sec 3600 --bots 4 --port 29600`.
- **Outcome:** **PASS** (`3600.219s`, `ok: true`, `crashed: false`, `4/4` bots ready, `0` disconnects, `28,588` moves sent, `0` errors).
- **Tick Work (`72,002` ticks):** mean `0.3742 ms`, p50 `0.3541 ms`, p95 `0.5943 ms`, p99 `0.6846 ms`, max `13.9741 ms`, `0` ticks `> 50 ms`.
- **RSS Flatness (`709` post-warmup samples):** `12.793 → 9.879 MiB`, peak `13.484 MiB`, drift `-2.914 MiB`, slope `-63.268 KiB/min`, `private_drift=+0.387 MiB`, `private_slope=+1.444 KiB/min`.

---

## 3. Methodology Gaps (`VP-PF01`) & Post-Wave Re-Benchmark TODOs

Per [`docs/work/VP-PF01.md`](../docs/work/VP-PF01.md) and [`docs/work/VP-QA10-W2-ADDENDUM.md`](../docs/work/VP-QA10-W2-ADDENDUM.md), the following work is required on the immutable post-Wave-2/3 release commit SHA before `G7` can pass:

- [ ] **Fresh Exclusive-Slot Full-Suite Re-Baseline:** Re-run `tools/bench/bench_mspt.py --execution-slot exclusive` across `idle`, `bots20`, `bots100`, `bots300`, `chunkgen`, and `world_io` on the post-Wave-2/3 release SHA (`160+` commits have landed since `ebf8909`).
- [ ] **Balanced A/B/B/A & Dispersion Statistics (`VP-PF01` F3/F4):** Add native `--abba` paired-trial execution and dispersion metrics (`stdev`, `iqr`, confidence intervals) to `bench_mspt.py` and `bench_soak.py`; fix `capture_java_oracle_report()` workload equivalence (`0`-bot oracle stamp) and `compare_reports()` soft-pass on `timing_gate_valid=False`.
- [ ] **Close `RSK-04` (`bots20` Mean MSPT):** Verify whether post-Wave-2/3 hot-path optimizations bring `bots20` mean MSPT below the `0.50 ms` Vanilla Java `26.3` target (last measured `0.7276 ms` at Wave 19 `2d1e118`).
- [ ] **Post-Wave 1-Hour Soak Refresh:** Re-run `bench_soak.py --duration-sec 3600` on the release SHA after excluding warmup ticks from tick-MSPT aggregation (`VP-PF01` F4) and recording `git_commit`, `git_dirty`, binary SHA-256, and `execution_slot`.
- [ ] **Manual Retail GUI Sign-Off (`docs/MANUAL_SMOKE_TEST.md`):** Complete human walkthrough on retail Java `26.3` and Bedrock `26.66` clients.
