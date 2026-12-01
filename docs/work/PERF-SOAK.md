# PERF-SOAK — 1-Hour Bot Soak Test Harness & RSS / Data-Stack Flatness

## 1. Summary
Built and validated `tools/bench/bench_soak.py` to execute configurable-duration server soak tests (default `3600s` = 1 hour) and verify **RSS & Goose data-stack flatness** (0 unbounded growth, 0 ticks > 50 ms, 0 crashes).

## 2. Deliverable
- **Harness**: `tools/bench/bench_soak.py`
  - Cross-platform process memory sampling: Windows `GetProcessMemoryInfo` (`WorkingSetSize`, `PrivateUsage`, `PeakWorkingSetSize` via `ctypes`/`psapi`, zero external dependencies) and Linux `/proc/<pid>/status` (`VmRSS`, `VmData`).
  - Post-warmup linear regression slope (`KiB/min`) and net drift (`MiB`) checks for both Working Set RSS and Private Bytes (Goose data-stack commit footprint).
  - Tick MSPT summary (`mean`, `p50`, `p95`, `p99`, `max`, `ticks_over_50ms`) parsed from `--bench-metrics`.
  - Built-in deterministic `--self-test` validating OS memory sampling, flat-RSS pass, synthetic leak detection (`2048.0 KiB/min` -> fail), and percentile math.

## 3. Verification Evidence
- **Self-test** (`python tools/bench/bench_soak.py --self-test`): **PASS** (`self_rss_mib: 23.13`, `flat_slope_kib_per_min: 0.176`, `leak_slope_kib_per_min: 2048.0`).
- **Live 12s smoke soak** (`python tools/bench/bench_soak.py --binary livingworld.exe --port 29600 --duration-sec 12 --warmup-sec 2 --sample-interval-sec 1 --out .cache/tmp/PERF-SOAK/smoke_soak.json`):
  - Server ran cleanly (`crashed: false`, 11 post-warmup samples).
  - Working Set RSS: `8.598 MiB -> 8.453 MiB` (`rss_drift_mib: -0.145 MiB`, `rss_slope_kib_per_min: -144.284` — flat/decreasing).
  - Private Bytes: `30,265,344 B -> 31,322,112 B` (single `+1.008 MiB` data-stack reserve step at `t=10.01s`, confirming why a real `>= 60s` warmup and `3600s` exclusive window are mandatory to separate initial stack slab warmup from unbounded leaks).

## 4. Exclusive Main 1-Hour Soak Command (Pending Idle Window)
Run once all concurrent squad worktrees are idle on `main`:
```bash
python tools/bench/bench_soak.py \
  --binary livingworld.exe \
  --port 29600 \
  --duration-sec 3600 \
  --warmup-sec 120 \
  --sample-interval-sec 5 \
  --max-rss-slope-kib-per-min 64.0 \
  --max-drift-mib 16.0 \
  --out .cache/soak-1h-main.json
```
Pass criteria: `ok == true`, `crashed == false`, `ticks_over_50ms == 0`, `rss_slope_kib_per_min <= 64.0`, `private_slope_kib_per_min <= 64.0`, `rss_drift_mib <= 16.0`.
