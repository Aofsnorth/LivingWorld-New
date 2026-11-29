# Benchmark results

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
