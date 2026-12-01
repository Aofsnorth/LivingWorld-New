# PERF-SOAK — 1-Hour Multi-Bot Soak Test Harness & RSS / Data-Stack Flatness

## 1. Summary
Hardened `tools/bench/bench_soak.py` to execute configurable-duration multi-bot server soak tests (default `3600s` = 1 hour) with `--bots N` Java 26.3 (protocol `777`) clients and verify **RSS & Goose data-stack flatness** (`0` unbounded growth, `0` ticks > `50 ms`, `0` crashes, `0` bot disconnects).

## 2. Deliverable (`tools/bench/bench_soak.py`)
- **Multi-bot load (`--bots N`, `--move-interval-sec`)**:
  - `SoakBotPool` + `SoakJavaBot` connect `N` real Java `26.3` (protocol `777`) bots using sharded non-blocking `selectors.DefaultSelector` threads (up to 60 sockets per selector thread), respond to `KeepAlive`/`Ping`/`PlayerPosition`/`ChunkBatchFinished`, and send periodic coalesced `MovePlayerPos` + `ClientTickEnd` frames throughout the soak window.
  - Reports `bots.{requested, connected, ready, disconnected, moves_sent, errors}` and enforces `ready == requested` and `disconnected == 0` for `ok == true`.
  - Fixed generated `config.yml` schema to match LivingWorld's actual `java.port` / `bedrock.port` / `world.type` keys so the server binds the requested isolated port range.
- **Memory & tick telemetry**:
  - Cross-platform process memory sampling: Windows `GetProcessMemoryInfo` (`WorkingSetSize`, `PrivateUsage`, `PeakWorkingSetSize` via `ctypes`/`psapi`) and Linux `/proc/<pid>/status` (`VmRSS`, `VmData`).
  - Post-warmup linear regression slope (`KiB/min`) and net drift (`MiB`) checks for both Working Set RSS and Private Bytes (Goose data-stack commit footprint).
  - `LW_BENCH work_ns` parser (`TICK_METRIC_RE`) summarizing `count`, `mean_ms`, `p50_ms`, `p95_ms`, `p99_ms`, `max_ms`, and `ticks_over_50ms`.
  - Deterministic `--self-test` validating OS memory sampling, flat-RSS pass, synthetic leak detection (`2048.0 KiB/min` -> fail), `LW_BENCH work_ns` regex parsing, and `--bots` schema.

## 3. Verification Evidence (Shared-Load Smoke — NOT an Exclusive Baseline)
- **Self-test** (`python tools/bench/bench_soak.py --self-test`): **PASS**
  - `self_rss_mib: 24.11`, `flat_slope_kib_per_min: 0.176`, `leak_slope_kib_per_min: 2048.0`, `work_ns_parsed_count: 5`, `bots_flag_supported: true`.
- **Live 60s multi-bot smoke soak** (shared-load proxy on isolated port `23400`, baseline `main @ 5cfecc3`):
  ```bash
  python tools/bench/bench_soak.py \
    --binary .cache/tmp/W5-PERF-05/livingworld.exe \
    --port 23400 \
    --bots 4 \
    --duration-sec 60 \
    --warmup-sec 10 \
    --sample-interval-sec 2 \
    --out .cache/tmp/W5-PERF-05/smoke_60s.json
  ```
  - **Result**: `ok: true`, `crashed: false`, `duration_sec_actual: 60.032s`
  - **Bots**: `4/4` connected & ready, `0` disconnected, `472` moves sent, `0` errors
  - **Memory flatness (26 post-warmup samples, `t=10s..60s`)**:
    - Working Set RSS: `12.211 MiB -> 12.223 MiB` (`rss_peak_mib: 12.250`, `rss_drift_mib: +0.012 MiB`, `rss_slope_kib_per_min: -37.116` — flat)
    - Private Bytes: `private_drift_mib: -0.051 MiB`, `private_slope_kib_per_min: -87.970` — flat (zero unbounded data-stack growth)
  - **`LW_BENCH work_ns` ticks**: `1201` ticks captured, `ticks_over_50ms: 0` (shared-load smoke values: `mean: 0.4972 ms`, `p50: 0.2694 ms`, `p95: 2.9348 ms`, `p99: 3.5776 ms`, `max: 13.811 ms`; **not** an exclusive baseline)

## 4. Exclusive Main 1-Hour Multi-Bot Soak Command (For Orchestrator Post-Merge)
Run once all concurrent squad worktrees are idle on `main`:
```bash
python tools/bench/bench_soak.py \
  --binary livingworld.exe \
  --port 29600 \
  --bots 20 \
  --move-interval-sec 0.5 \
  --duration-sec 3600 \
  --warmup-sec 120 \
  --sample-interval-sec 5 \
  --max-rss-slope-kib-per-min 64.0 \
  --max-drift-mib 16.0 \
  --out .cache/soak-1h-main.json
```
Pass criteria: `ok == true`, `crashed == false`, `bots.ready == 20`, `bots.disconnected == 0`, `ticks.count > 0`, `ticks.ticks_over_50ms == 0`, `flatness.rss_slope_kib_per_min <= 64.0`, `flatness.private_slope_kib_per_min <= 64.0`, `flatness.rss_drift_mib <= 16.0`, `flatness.private_drift_mib <= 16.0`.
