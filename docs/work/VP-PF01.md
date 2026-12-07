# VP-PF01 — Performance Benchmark Methodology, Statistical Rigor & Freshness Audit

- **Work Package:** `VP-PF01` (Agent `PF01`, read-only audit)
- **Audited HEAD:** `3fee7e941a60ae4be3fcb2c3d3bb164863729e3b` (`3fee7e9`, `2026-12-06 18:18:05 +0700`, `docs(readme): sync wave 104i status`)
- **Standards Reference:** `docs/standards/06-testing-oracle-and-performance.md` (§§31–33)
- **Audited Targets:** `bench/RESULTS.md`, `docs/PERF_LOG.md`, `docs/MSPT_BENCHMARK.md`, `tools/bench/` (`8` scripts)
- **Overall Verdict:** **FAIL (Stale Baselines, Missing Canonical Results File, Missing A/B/B/A Harness & Dispersion Statistics)**

---

## 1. Executive Summary

The repository's performance evidence and benchmark tooling do **not** currently satisfy the project's own benchmark methodology (`docs/standards/06-testing-oracle-and-performance.md:835-1035`):

1. **`bench/RESULTS.md` was deleted** in commit `020e53b` (`2026-12-05`, 323 lines removed), leaving `docs/standards/06-testing-oracle-and-performance.md:1000-1035`, `docs/PERF_LOG.md` (11 references), `docs/MSPT_BENCHMARK.md:3`, `docs/FINAL_REPORT.md:94`, `docs/BLOCKERS.md`, and `docs/RISK_REGISTER.md:12` pointing to a nonexistent file.
2. **Severe freshness drift against `HEAD` (`3fee7e9`, Wave 104i):** The newest exclusive-slot MSPT record in `docs/PERF_LOG.md:103-107` is Wave 19 (`ebf8909`, `2026-12-04`) — **160 commits behind HEAD** — and covers only `idle` and `bots20`. `bots100`, `bots300`, `chunkgen`, `world_io`, and the 1-hour soak (`docs/PERF_LOG.md:3-18`) are from Wave 15–16 (`30d9805` / `e0b2bc8` / `ca6951b`, `2026-12-03`). `docs/MSPT_BENCHMARK.md:5-15` is from `2026-11-29` (Wave 6, obsolete `wall_clock_delta` mode).
3. **No automated A/B/B/A baseline runner & invalid `--run-oracle` workload matching:** Despite §32.5 (`A → B → B → A`) and §32.16 mandating balanced run order, `tools/bench/bench_mspt.py` only compares two single JSON files (`--compare-reports`, lines `830-930`, `2847-2848`) and has **no** A/B/B/A orchestrator or paired-trial analysis. Worse, `capture_java_oracle_report()` (`tools/bench/bench_mspt.py:701-755`) launches Vanilla Java `26.3` with **0 bots** for `settle_sec=6.0s` and stamps the LivingWorld `workload_spec` (e.g., `bots20`) onto the oracle report (`tools/bench/bench_mspt.py:617-633`, `745-755`), bypassing `verify_workload_match()`.
4. **Statistical rigor gaps:** Zero scripts compute dispersion/variability (`stdev`, variance, IQR, MAD, or confidence intervals) as required by §32.8 (`06-testing-oracle-and-performance.md:943-953`). `compare_reports()` (`tools/bench/bench_mspt.py:865-895`) applies a raw `> 5%` point-estimate threshold with no noise-floor or significance test, and returns `ok: True` when `timing_gate_valid` is `False` (`tools/bench/bench_mspt.py:906-908`). `bench_soak.py:570-575` includes warmup ticks in its tick-MSPT summary.

---

## 2. Detailed Findings (`file:line`)

### F1. Deleted Canonical Results File & Dangling References (`HIGH`)
- **Missing file:** `bench/RESULTS.md` does not exist at `HEAD` (`3fee7e9`). Git commit `020e53b66e5fde866e1cc4c39d7fd87d26fe27c0` (`2026-12-05 22:41:23 +0700`, `chore(docs): remove legacy bench/ folder and sync README through wave 86`) deleted `bench/RESULTS.md` (323 lines) without migrating its tables or updating references.
- **Broken normative & documentation links:**
  - `docs/standards/06-testing-oracle-and-performance.md:1004,1034` still mandates persisting benchmark summaries in `bench/RESULTS.md`.
  - `docs/PERF_LOG.md:5,39,50,71,75,79,83,87,91,95,101` cites `bench/RESULTS.md` 11 times for raw data, metrics, and limitations.
  - `docs/MSPT_BENCHMARK.md:3` redirects readers to `bench/RESULTS.md` for actual tick-work results.
  - Additional dangling references exist in `docs/FINAL_REPORT.md:94`, `docs/BLOCKERS.md:5,25,68,97,102,122`, `docs/RISK_REGISTER.md:12`, `docs/operations/RUNBOOK.md:30`, `docs/operations/BACKUP_RESTORE.md:26`, and `docs/adr/ADR-0003-paletted-chunks-and-nonloading-reads.md:20`.

### F2. Freshness Drift Against Current HEAD `3fee7e9` (`HIGH`)
- **`docs/PERF_LOG.md` (107 lines, last edited in `c2c5f38`, `2026-12-04 06:23:00 +0700`):**
  - **159 commits** have landed since `c2c5f38` (**160 commits** since tested `main` commit `ebf8909`), spanning Waves 20–104i with zero recorded runtime MSPT, RSS, or soak re-verification.
  - Chronological ordering defect: the newest entry (`2026-12-04 — Wave 19`, `docs/PERF_LOG.md:103-107`) was appended at the **bottom** after `2026-11-29` (`docs/PERF_LOG.md:97-101`), breaking the reverse-chronological structure used by lines `3-101`.
  - Incomplete Wave 19 coverage (`docs/PERF_LOG.md:105-107`): records only `idle` (`0.0568 ms` mean) and `bots20` (`0.7276 ms` mean, still above the `0.50 ms` Vanilla Java `26.3` target), omitting RSS, `bots100`, `bots300`, `chunkgen`, `world_io`, and soak.
  - Full-suite scenarios (`bots100`, `bots300`, `chunkgen`, `world_io`, 1h soak) last measured on `2026-12-03` (`30d9805` / `e0b2bc8` / `ca6951b`, `docs/PERF_LOG.md:3-18`).
- **`docs/MSPT_BENCHMARK.md` (31 lines, last edited in `e2ab14f`, `2026-11-30 00:11:51 +0700`):**
  - Captures `./livingworld_wave6.exe` on `2026-11-29` (`docs/MSPT_BENCHMARK.md:5-6`) using deprecated `wall_clock_delta` pacing (~47.7–48.4 ms/tick, lines `14-17`) rather than `--bench-metrics` work MSPT. Appropriately disclaims non-acceptance at line `3`, but its redirect to `bench/RESULTS.md` is broken.

### F3. A/B/B/A Methodology Absence & Oracle Workload Mismatch (`HIGH`)
- **No A/B/B/A runner anywhere in `tools/bench/`:**
  - `docs/standards/06-testing-oracle-and-performance.md:895-910,1029` requires balanced `A → B → B → A` run order for performance-sensitive changes.
  - `tools/bench/bench_mspt.py` supports only single-binary runs (`--binary`) and 1-vs-1 JSON diffing (`--compare-reports BASELINE CANDIDATE`, `tools/bench/bench_mspt.py:830-930,2847-2848`). All historical A/B/B/A runs (`docs/PERF_LOG.md:71,79,83,87`) were executed manually outside the harness, and none were performed in Waves 6–19 (`docs/PERF_LOG.md:3-40,103-107`).
  - Even `benchmark_lava()` (`tools/bench/bench_mspt.py:2454-2510`) runs `N` sequential trials of a single binary (`--lava-trials`, default 3) and pools all samples together (`work.extend(...)`, line `2494`) without interleaving A and B or reporting per-trial dispersion.
- **Invalid `--run-oracle` workload equivalence (`tools/bench/bench_mspt.py:701-755`):**
  - `capture_java_oracle_report()` starts `JavaOracleServer`, sleeps `settle_sec` (default `6.0s`, line `711`) while polling RSS, and runs `/tick query` (`line 739`) **without connecting any bots or dispatching movement/chunkgen workloads**.
  - It then passes the LivingWorld report's `workload_spec` (which may specify `bots=20`, `100`, `300`, or `chunkgen`) into `build_java_oracle_report_from_telemetry()` -> `build_oracle_report()` (`lines 617-633, 745-755`), computing an identical `workload_fingerprint` so `verify_workload_match()` (`line 840`) falsely succeeds. This directly violates §32.2 (`Equivalent workload`) and §32.10 (`Benchmark validity`).
  - Additionally, Java `/tick query` only returns a rolling 100-tick window (`JAVA_TICK_PCT_RE`, `lines 146-148`) after 6 seconds (~120 ticks) with no explicit warmup separation or `mspt_max` metric.

### F4. Statistical Rigor Deficits (`HIGH`)
- **Missing dispersion/variance metrics everywhere:**
  - `tools/bench/bench_mspt.py:418-457` (`summarize_mspt`) reports `mspt_mean`, `mspt_p50`, `mspt_p95`, `mspt_p99`, `mspt_min`, `mspt_max`, `sample_count`, `effective_tps`, `ticks_over_50ms` — **zero** `stdev`, variance, IQR, MAD, or confidence intervals. Same gap in `summarize_rss()` (`lines 460-499`), `summarize_join_times()` (`lines 502-531`), and `benchmark_lava()` (`lines 2494-2501`).
  - `tools/bench/bench_soak.py:190-210` (`summarize_ticks`) reports `mean_ms`, `p50_ms`, `p95_ms`, `p99_ms`, `max_ms`, `ticks_over_50ms` — **zero** dispersion metrics.
  - `tools/bench/bench_bedrock_latency.py:93-116` (`summarize_latencies_ms`) reports `min/p50/p95/p99/max/mean` — **zero** dispersion metrics.
  - `tools/bench/extension_overhead_bench.py:72-128` (`bench_sidecars`) reports only `cold_ms`, `avg_ms`, `min_ms`, `max_ms` — **no** median/p95/p99 and **no** dispersion; `bench_abi_codec()` (`lines 39-69`) runs a single untimed sanity check (no warmup loop) and reports only a single aggregate throughput figure.
- **No significance testing & soft-pass hazard in `compare_reports()`:**
  - `tools/bench/bench_mspt.py:865-895` flags regressions using a raw point-estimate ratio `(c - b) / b > 0.05` on every shared metric, including unstable single-run `mspt_max` (which previously caused repeated false/noisy gate failures in `docs/PERF_LOG.md:71,79,83`), with no paired test or CI overlap check.
  - `tools/bench/bench_mspt.py:906-908`: when `timing_gate_valid` is `False` (shared-load run), `compare_reports()` sets `gate_status = "pending_exclusive_slot"` and **`ok = True`**, causing CLI exit code `0` (`line 2991`) even when regressions are detected.
- **Warmup exclusion gaps:**
  - `tools/bench/bench_mspt.py:75-131,1961-1964,2089-2101`: properly excludes `warmup_ticks` (`100–400` ticks by scenario; `movement_warmup = min(40, warmup_ticks // 2)`) and enforces contiguous, monotonic `end_ns` and exact `expected_online` (`lines 418-433`).
  - `tools/bench/bench_soak.py:149,570-575`: excludes `warmup_sec` (default `60s`) from RSS flatness regression (`evaluate_flatness`), **but does not exclude warmup ticks from `work_ms` (`TICK_METRIC_RE.finditer(log_text)`)**, contaminating `ticks.mean_ms`, `p95_ms`, `p99_ms`, `max_ms`, and `ticks_over_50ms` with cold-start/bot-join ticks.
  - `tools/bench/bench_bedrock_cooldown.py:39-51`: uses ad-hoc `time.sleep(0.6)` + `bot.pump(2)` with no configurable warmup ticks.
  - `tools/bench/bench_bedrock_latency.py:633-642`: `parse_tick_work_ms()` parses all ticks in the server log without warmup exclusion.
- **Provenance gaps outside `bench_mspt.py`:**
  - `tools/bench/bench_mspt.py:262-302` records `git_commit`, `git_dirty`, binary SHA-256, host OS/CPU, and `execution_slot` (`exclusive` vs `shared_load_proxy`).
  - `tools/bench/bench_soak.py:592-606`, `bench_bedrock_cooldown.py:93-101`, `bench_bedrock_latency.py:645-725`, and `extension_overhead_bench.py:150-200` do **not** record `git_commit`, `git_dirty`, binary SHA-256, or `execution_slot` (violating §32.1).

---

## 3. `tools/bench/` Script Audit Matrix

| Script | Type | Warmup | Percentiles (p50/p95/p99) | Variance / Dispersion | A/B/B/A Support | Provenance (SHA/Dirty/Slot) | Key `file:line` Issues |
|---|---|---|---|---|---|---|---|
| `tools/bench/bench_mspt.py` (2,996 L) | Canonical MSPT/RSS/IO/Oracle | Yes (`100–400` ticks, `lines 75-131,1961-1964`) | Yes (`lines 441-446`) | **No** (`lines 435-456`) | **No** (`1v1` only, `lines 830-930`) | Yes (`lines 262-302`) | `--run-oracle` runs 0 bots (`lines 701-755`); `shared_load` returns `ok=True` (`lines 906-908`) |
| `tools/bench/bench_soak.py` (709 L) | 1h Soak & RSS Flatness | RSS only (`60s`, `line 149`); **Ticks: No** (`lines 570-575`) | Yes (`lines 204-208`) | **No** (OLS slope only for RSS, `lines 115-126`) | **No** | **No** (`lines 592-606`) | Warmup ticks leak into `ticks_over_50ms` & percentiles (`lines 570-575`) |
| `tools/bench/bench_bedrock_latency.py` (822 L) | Bedrock Chunk/RTT Latency | **No** (`lines 633-642`) | Yes (`lines 108-113`) | **No** (`lines 93-116`) | **No** | **No** | Live `parse_tick_work_ms()` includes cold ticks (`lines 633-642`) |
| `tools/bench/bench_bedrock_cooldown.py` (129 L) | Bedrock HUD Cooldown MSPT | Ad-hoc (`0.6s` + 2 pumps, `lines 39-43`) | Via `summarize_mspt` (`line 93`) | **No** | **No** | **No** | Single-run only; no explicit warmup/provenance (`lines 19-101`) |
| `tools/bench/extension_overhead_bench.py` (204 L) | ABI v1 / Sidecar Overhead | **No** (1 sanity check, `lines 49-53`) | **No** (`avg/min/max` only, `lines 116-123`) | **No** | **No** | **No** | No warmup loop, no percentiles, no dispersion (`lines 39-146`) |
| `tools/bench/bench_chunk_mem.py` (205 L) | Deterministic Proxy (§32.11) | N/A (static model) | N/A | N/A | N/A | **No** | Pure Python formula calculator (`lines 85-169`); not runtime-verified |
| `tools/bench/bench_net_codec.py` (226 L) | Deterministic Proxy (§32.11) | N/A (static audit) | N/A | N/A | N/A | **No** | Static regex + `goose check` BCE audit (`lines 47-161`) |
| `tools/bench/profile_bce.py` (281 L) | Deterministic Proxy (§32.11) | N/A (compiler BCE) | N/A | N/A | N/A | **No** | Compiler `--bce-lines`/`--stacks` analyzer (`lines 85-235`) |

---

## 4. Prioritized Remediation Recommendations

1. **P0 — Restore Canonical Results Ledger & Fix Dangling Links:** Recreate `bench/RESULTS.md` (or formally migrate §32.15/§32.16 and all 11+ docs to a single canonical path) and fix `docs/PERF_LOG.md` reverse-chronological ordering (`lines 103-107`).
2. **P0 — Fresh Exclusive-Slot Re-Baseline on Current HEAD (`3fee7e9`+):** Run exclusive-slot `bench_mspt.py` (`idle`, `bots20`, `bots100`, `bots300`, `chunkgen`, `world_io`) and 1-hour `bench_soak.py` against current `main` (160 commits have accumulated since Wave 19 `ebf8909`), and archive/retire `docs/MSPT_BENCHMARK.md`.
3. **P1 — Implement Native `--abba` Runner & Fix `--run-oracle` Equivalence in `bench_mspt.py`:**
   - Add `--abba --baseline-binary A --candidate-binary B` executing `A1 → B1 → B2 → A2`, computing paired deltas (`(B1-A1)/A1`, `(B2-A2)/A2`), pooled dispersion (`stdev`, `iqr`, 95% bootstrap CI), and requiring reproducible regression beyond noise floor.
   - In `capture_java_oracle_report()` (`lines 701-755`), either drive equivalent bot/movement load against `JavaOracleServer` or fail closed whenever `workload_spec["java_bots"] > 0` or `workload != "movement"`.
   - Change `compare_reports()` (`lines 906-908`) to avoid returning `ok: True` when `timing_gate_valid` is `False` and regressions exist.
4. **P2 — Add Dispersion, Warmup Filtering & Provenance Across Remaining Scripts:**
   - Add `mspt_stdev`, `mspt_iqr` (p75–p25), and `cv` to `summarize_mspt()`, `bench_soak.py:summarize_ticks()`, and `bench_bedrock_latency.py:summarize_latencies_ms()`.
   - Exclude ticks within `warmup_sec` (using tick index or `end_ns`) from `bench_soak.py:570-575` tick MSPT stats and add `git_commit`/`git_dirty`/binary SHA-256 provenance to `bench_soak.py` and `bench_bedrock_*.py`.
