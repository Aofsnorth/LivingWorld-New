# Benchmark results

## 2026-11-30 — Instant-health lifecycle, movement A/B/B/A

Before: `stage-controlled-bench` (HEAD 4a31779); after: `stage-instant-health`. Same fixed seed, 200 warmup/200 measured ticks, two creative Java bots, identical offered workload fingerprint `c0d73711f7a4a35f53625dbf3406dd3f4822918ba3a1efe1944df41a8e26fbca`, 200 movement/ClientTickEnd pairs per bot and no new chunks in the measured window. All four runs completed.

| Metric | A1 before | B1 after | B2 after | A2 before |
|---|---:|---:|---:|---:|
| Effective TPS | 20.0019 | 19.9999 | 20.0008 | 19.9997 |
| Work mean (ms) | 0.306706 | 0.311258 | 0.313172 | 0.304614 |
| Work p50 (ms) | 0.29595 | 0.29575 | 0.30575 | 0.29030 |
| Work p95 (ms) | 0.403090 | 0.401595 | 0.406210 | 0.392470 |
| Work p99 (ms) | 0.458160 | 0.513575 | 0.501903 | 0.425469 |
| Work max (ms) | 0.4985 | 0.7406 | 0.5467 | 0.4433 |
| Ticks >50 ms | 0 | 0 | 0 | 0 |

Paired p95 changes -0.37%/+3.50% are within 5%, but p99 +12.10%/+17.96% and max +48.57%/+23.33% exceed 5%; second p50 +5.32% also exceeds. **Overall regression budget not passed.** Short samples do not identify the cause; no active heal workload or profiling evidence yet. Actual input consumption ticks and out-of-tick polling remain unmeasured. Raw `.cache/bench-instant-health-{before,after,after-r2,before-r2}.json`.

## 2026-11-30 — Controlled two-bot movement, A/B/B/A

Before: isolated `stage-bench` (pre-lava); after: `stage-lava` (lava feedback/cooldown). Same Windows host, fixed superflat seed, 200 warmup and 200 measured ticks per trial, 2 bots, 81 chunks per bot before measurement and zero during, 200 position + ClientTickEnd pairs offered per bot at observed tick boundaries. Identical workload SHA256 `c0d73711f7a4a35f53625dbf3406dd3f4822918ba3a1efe1944df41a8e26fbca`.

| Metric | A1 before | B1 after | B2 after | A2 before |
|---|---:|---:|---:|---:|
| Effective TPS | 19.9991 | 20.0010 | 19.9994 | 19.9978 |
| Work mean (ms) | 0.305607 | 0.313151 | 0.310118 | 0.308621 |
| Work p50 (ms) | 0.29525 | 0.30510 | 0.29945 | 0.28915 |
| Work p95 (ms) | 0.402450 | 0.405855 | 0.396915 | 0.405465 |
| Work p99 (ms) | 0.447089 | 0.444285 | 0.452932 | 0.520877 |
| Work max (ms) | 0.5568 | 0.4880 | 0.7671 | 0.6317 |
| Ticks >50 ms | 0 | 0 | 0 | 0 |

p95 changes +0.85% and -2.11% in the paired runs, with mean-of-run-p95 change -0.64%. Mean work +1.47%. Both p95 comparisons are within 5% for this narrow movement workload; sign reversal indicates noise. Not a pass of the overall performance acceptance gate: max/p99 vary, actual server consumption tick is not acknowledged, and this is not active damage or vanilla performance. Raw `.cache/bench-controlled-{before,after,after-r2,before-r2}.json`. Earlier dispatch lag used the coarse Windows monotonic client clock; server work duration and TPS are independent of that clock.

## 2026-11-30 — Matched offered lava workload

Before: `stage-bench`; after: `stage-fire-flags`. Seven successful fresh-server trials per binary, 32 measured ticks per trial (224 pooled ticks), two Java clients, identical offered workload SHA256 `7ffd21c0b4bf8f71010539c0c85c0ce52740c6190f770a217e0ba357d4bd94a9`. All 19 commands acknowledged per trial; 99 chunks per client at measurement start/end. Raw: `.cache/bench-lava-before-7.json`, `.cache/bench-lava-after-7.json`.

| Metric | Before | After |
|---|---:|---:|
| Effective TPS | 20.0029 | 19.9965 |
| Work mean (ms) | 0.242835 | 0.263683 |
| Work p50 (ms) | 0.2322 | 0.2515 |
| Work p95 (ms) | 0.346440 | 0.366100 |
| Work p99 (ms) | 0.405745 | 0.493596 |
| Work max (ms) | 0.4130 | 0.5412 |
| Hits per trial | 3 | 4 |
| Final HP | 8 | 4 |
| Mean health packet receipt interval (ms) | 549.891 | 499.808 |
| Ticks >50 ms | 0 | 0 |

Pooled p95 increases 5.67%, above the relative 5% gate; mean +8.59%, p99 +21.65%. Do not certify the performance gate. Equal offered workload is not equal executed work: the candidate now processes 28 rather than 21 hits, replaces duplicate hurt animations with damage events, and sends additional required health/flags/sounds. Short sequential A/B trials cannot isolate intrinsic cost. Receipt intervals are not authoritative tick timing. Sub-tick polling is excluded. No deaths/heals, no motion packets in either build. Full vanilla comparison remains open.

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
