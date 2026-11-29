# LivingWorld-New Wave 6 MSPT & Startup Benchmark

> Historical pacing measurements only. The current `tools/bench/bench_mspt.py` requires `--bench-metrics` telemetry and rejects the former wall-clock fallback. See `bench/RESULTS.md` for actual tick-work smoke results. The old PASS labels below do not establish the current performance acceptance gate.

- **Binary:** `./livingworld_wave6.exe`
- **Date:** 2026-11-29
- **Benchmark Harness:** `tools/bench_mspt.py` (250 ticks, 10 sub-run batches, 20 Hz / 50.0 ms p95 budget, `persistence: false`)
- **Ports Used:** Java `39655` / Bedrock `39632` (superflat), Java `39657` / Bedrock `39634` (overworld)

## 1. 20 Hz Tick MSPT Results (250 Ticks)

| World Type | Mode | Ticks | Wall Time (s) | Effective TPS | Mean (ms) | p50 (ms) | p95 (ms) | p99 (ms) | Min (ms) | Max (ms) | Over 50 ms | Budget (`<= 50.0 ms` p95) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| `superflat` | `wall_clock_delta` | 250 | 12.4713 | 20.05 | 47.6930 | 47.6573 | 47.9774 | 48.0907 | 47.5594 | 48.1190 | 0 | PASS |
| `overworld` | `wall_clock_delta` | 250 | 12.4844 | 20.03 | 48.0722 | 48.0102 | 48.3701 | 48.4260 | 47.9125 | 48.4400 | 0 | PASS |

> **Measurement Note:** Because `./livingworld_wave6.exe` does not emit per-tick CPU work logs in stdout, `tools/bench_mspt.py` falls back to `wall_clock_delta` mode (net elapsed time minus 1-tick startup overhead across 10 batches). The ~47.7–48.4 ms/tick figures reflect the server's 20 Hz pacing loop staying consistently within the 50.0 ms tick budget (`20.03–20.05 TPS`, `0` ticks over budget).

## 2. Server Startup Latency (`--no-tui --ticks 1`, 5 Runs)

| World Type | Run 1 (ms) | Run 2 (ms) | Run 3 (ms) | Run 4 (ms) | Run 5 (ms) | Mean (ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `superflat` | 28.16 | 23.12 | 24.56 | 23.56 | 23.54 | **24.59** |
| `overworld` | 25.00 | 30.06 | 27.44 | 33.10 | 24.75 | **28.07** |

## 3. Server Lifecycle & Cross-Edition Smoke Timing

- **Command:** `goose run tests/run_tests.goose` (executes `test_server::run_all()` alongside `test_core`, `test_gameplay`, `test_registries`, `test_world`, `test_entity`, `test_crossplay`, and `test_area01_java_protocol`)
- **Result:** `=== ALL TESTS PASSED ===` (exit code `0`, including `[PASS] test_server`)
- **Elapsed Time (compile + full suite run):** `25,721.98 ms` (`25.72 s`)
- **Note:** Running `goose run tests/test_server.goose` directly exits with code `1` (`cannot find the module lw.core.net`) because `tests/test_server.goose` is a namespace module imported via `tests/run_tests.goose` (which binds `import lw from "../src";`).
