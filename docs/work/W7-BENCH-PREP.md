# W7-BENCH-PREP — Exclusive-Slot Benchmark Readiness Audit (`bench_mspt.py` & `bench_soak.py`)

- **Work Package**: `W7-BENCH-PREP` (slot 78, ports `27800-27899`)
- **Branch**: `wp/w7-bench-prep` (from `main @ da7fa18`)
- **Target**: Minecraft: Java Edition `26.3` (Protocol `777`) & LivingWorld-New (`livingworld.exe` SHA-256 `30bbb2182f78434215addfce2423f88dd38ffac675f508fe96d3e390ce49f520`)
- **Scope**: Readiness audit + `--self-test` verification ONLY (zero exclusive benchmark runs, zero Java 26.3 JVM spawns).

---

## 1. Self-Test & Syntax Verification Results

| Check | Command | Exit Code | Key Output |
| :--- | :--- | :---: | :--- |
| Syntax compile | `python -X utf8 -m py_compile tools/bench/bench_mspt.py tools/bench/bench_soak.py` | `0` | Clean |
| `bench_mspt.py --self-test` | `python -X utf8 tools/bench/bench_mspt.py --self-test` | `0` | `ok: true`, `max_bots: 300`, `rss_sampler_available: true`, `supported_scenarios: [bots100, bots20, bots300, chunkgen, idle, lava, world_io]`, selector dispatch lag `bots100=0.334ms` (2 threads), `bots300=1.829ms` (5 threads) |
| `bench_soak.py --self-test` | `python -X utf8 tools/bench/bench_soak.py --self-test` | `0` | `self_test: PASS`, `self_rss_mib: 24.3`, `flat_slope_kib_per_min: 0.176`, `leak_slope_kib_per_min: 2048.0`, `work_ns_parsed_count: 5`, `bots_flag_supported: true` |

---

## 2. Readiness Assessment for Post-Merge Exclusive-Slot Runs

1. **Prerequisites Verified on Host**:
   - Official Java 26.3 `server.jar`: **PRESENT** at `D:\LivingWorld-New\.cache\mc-26.3\server.jar` (`62,294,556` bytes).
   - `livingworld.exe`: **PRESENT** at `D:\LivingWorld-New\livingworld.exe` (rebuild cleanly on post-merge `main` HEAD before exclusive runs).
   - `tools/oracle/run_java_oracle.py` & `tools/oracle/java_pool.py`: **PRESENT**.
2. **`bots300` Readiness (`bench_mspt.py`)**: **READY**.
   - `--scenario bots300` is registered in `supported_scenarios` with `max_bots: 300`, `rss_sampler_available: true`, and `selector_dispatch_self_test` verified 5 selector threads (`dispatch_lag_ms: 1.829 ms`).
   - Supports `--execution-slot exclusive` (mandatory for official `main` regression gates) and `--compare-reports BASELINE CANDIDATE` with default `--regression-threshold 0.05`.
3. **1-Hour Soak Readiness (`bench_soak.py`)**: **READY**.
   - Defaults: `--duration-sec 3600.0`, `--warmup-sec 60.0`, `--sample-interval-sec 5.0`, `--max-rss-slope-kib-per-min 64.0`, `--max-drift-mib 16.0`, `--bots` flag supported (`bots_flag_supported: true`), Windows `GetProcessMemoryInfo` Working Set / Private Bytes sampler verified (`self_rss_mib: 24.3`).
4. **Side-by-Side Java 26.3 `server.jar` MSPT Comparison**: **READY WITH ORCHESTRATOR WRAPPER NOTE**.
   - `bench_mspt.py` implements `parse_java_oracle_tick_query()`, `parse_startup_seconds_from_log()`, `build_oracle_report("java_26.3_oracle", ...)`, and `--compare-reports oracle.json lw.json` (`mode: livingworld_vs_java_26.3_oracle`).
   - **Note (non-blocking)**: `bench_mspt.py` CLI does not spawn `server.jar` directly; Orchestrator should launch Java 26.3 via `tools/oracle/run_java_oracle.py` (with `/tick query` telemetry), serialize the oracle report via `bench_mspt.build_oracle_report("java_26.3_oracle", ...)`, and pass both JSON files to `bench_mspt.py --compare-reports`.

---

## 3. Ready-to-Run Post-Merge Exclusive-Slot Commands (For Orchestrator)

```powershell
# 0. Rebuild livingworld.exe on post-merge main HEAD
goose build -o livingworld.exe livingworld.goose

# 1. Exclusive-slot MSPT suite (idle, bots20, bots100, bots300, chunkgen, world_io)
python -X utf8 tools/bench/bench_mspt.py --binary livingworld.exe --scenario idle     --execution-slot exclusive --java-port 29500 --out .cache/bench_w7/lw_idle.json
python -X utf8 tools/bench/bench_mspt.py --binary livingworld.exe --scenario bots20   --execution-slot exclusive --java-port 29510 --out .cache/bench_w7/lw_bots20.json
python -X utf8 tools/bench/bench_mspt.py --binary livingworld.exe --scenario bots100  --execution-slot exclusive --java-port 29520 --out .cache/bench_w7/lw_bots100.json
python -X utf8 tools/bench/bench_mspt.py --binary livingworld.exe --scenario bots300  --execution-slot exclusive --java-port 29530 --out .cache/bench_w7/lw_bots300.json
python -X utf8 tools/bench/bench_mspt.py --binary livingworld.exe --scenario chunkgen --execution-slot exclusive --java-port 29540 --out .cache/bench_w7/lw_chunkgen.json
python -X utf8 tools/bench/bench_mspt.py --binary livingworld.exe --scenario world_io --execution-slot exclusive --java-port 29550 --out .cache/bench_w7/lw_world_io.json

# 2. Side-by-side comparison against Java 26.3 oracle JSON (after capturing oracle report via run_java_oracle.py + build_oracle_report)
python -X utf8 tools/bench/bench_mspt.py --compare-reports .cache/bench_w7/java263_idle.json .cache/bench_w7/lw_idle.json

# 3. 1-hour exclusive-slot soak test (4 active bots, RSS flatness + MSPT)
python -X utf8 tools/bench/bench_soak.py --binary livingworld.exe --port 29600 --duration-sec 3600 --bots 4 --out .cache/bench_w7/soak_1h.json
```

---

## 4. Open Blockers / ICRs

- **Blockers**: None. Both `bench_mspt.py` and `bench_soak.py` pass `--self-test` with exit code `0`.
- **Optional ICR**: Add a `--run-oracle` convenience flag to `tools/bench/bench_mspt.py` in a future wave to automate the `run_java_oracle.py` -> `build_oracle_report()` -> `--compare-reports` pipeline in one command.
