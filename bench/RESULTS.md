# Benchmark results

## 2026-11-29 — Two real Java bots, tick-work telemetry

Same Windows host, superflat seed 12345, view/simulation distance 4, 200 warmup and 200 measured ticks, two online creative bots, 81 chunks received per bot, persistence/weather disabled. `tick_once` elapsed work excludes sleep and adaptive out-of-tick polling.

| Metric | Before contact timing | After contact timing |
|---|---:|---:|
| Effective TPS | 19.9988 | 20.0003 |
| Work mean (ms) | 0.268107 | 0.319398 |
| Work p50 (ms) | 0.2644 | 0.3076 |
| Work p95 (ms) | 0.3977 | 0.435915 |
| Work p99 (ms) | 0.454445 | 0.483744 |
| Work max (ms) | 0.7133 | 0.5295 |
| Ticks >50 ms | 0 | 0 |
| Movement packets/s per bot | 10.199 | 12.0 |

Raw local reports: `.cache/bench-loaded-before-timing.json` and `.cache/bench-loaded-after-timing.json`. Both builds include existing local changes and matching telemetry. Different achieved movement rates and one short sample prevent a controlled regression conclusion. Observed p95 increased about 9.6%; the 5% performance acceptance gate is **not passed**. This workload is a smoke test, not a vanilla comparison or capacity/soak benchmark.

## 2026-11-29 — Damage feedback idle smoke

Same Windows host, superflat seed 12345, 200 ticks, two batches; `tools/bench/bench_mspt.py` reported `measurement_mode: wall_clock_delta` for both binaries.

| Metric | Before | After |
|---|---:|---:|
| Effective TPS | 20.06 | 20.06 |
| Tick interval p50 (ms) | 49.4626 | 49.4366 |
| Tick interval p95 (ms) | 49.4656 | 49.4512 |
| Tick interval p99 (ms) | 49.4659 | 49.4525 |
| Tick interval max (ms) | 49.4660 | 49.4529 |
| Total wall time (s) | 9.9699 | 9.9722 |

Raw: `.cache/damage-bench-before.json`, `.cache/damage-bench-after.json`. These two batch samples include server sleep and are not work-only MSPT. The 5% regression budget has not been established under representative load. No vanilla/BDS same-scenario baseline, 20/100/300 bot results, chunk throughput, join/load/save/network/RSS metrics or one-hour soak yet. Full performance acceptance remains open.
