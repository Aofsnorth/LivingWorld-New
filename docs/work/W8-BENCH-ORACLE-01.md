---
wp: W8-BENCH-ORACLE-01
title: Side-by-Side Java 26.3 Oracle Capture (--run-oracle) in bench_mspt.py
branch: wp/w8-bench-oracle-01
wave: 8
ports: 29000-29099
status: complete
owned_paths:
  - tools/bench/bench_mspt.py
  - docs/work/W8-BENCH-ORACLE-01.md
---

# W8-BENCH-ORACLE-01 — `--run-oracle` Convenience Pipeline in `tools/bench/bench_mspt.py`

## Summary

Implemented the `--run-oracle` convenience flag and supporting helper pipeline in `tools/bench/bench_mspt.py` so the Orchestrator can run a side-by-side Java 26.3 `server.jar` oracle capture (`/tick query` telemetry -> `build_oracle_report("java_26.3_oracle", ...)` -> `compare_reports()`) in a single command without modifying any existing CLI flags or `--self-test` behavior.

### Added Helpers & Flags (`tools/bench/bench_mspt.py`)

- `oracle_level_type_for_world(world_type)`: Maps `superflat` -> `minecraft:flat` and `overworld` -> `minecraft:normal`.
- `build_java_oracle_report_from_telemetry(...)`: Normalizes `/tick query` MSPT percentiles, `Done (<sec>s)!` startup timing, effective TPS, and process RSS samples into a canonical `java_26.3_oracle` report via `build_oracle_report()`.
- `capture_java_oracle_report(...)`: Launches official Vanilla Java 26.3 `server.jar` via `tools/oracle/run_java_oracle.py` (`JavaOracleServer`), samples RSS across the settle window, issues `/tick query`, and guarantees clean server teardown.
- `run_oracle_comparison_pipeline(...)`: Validates the LivingWorld report, invokes the oracle capture callback against the matching `workload_spec`, and runs `compare_reports(oracle_report, lw_report, ...)`.
- CLI flags:
  - `--run-oracle`
  - `--oracle-jar` (default: `.cache/mc-26.3/server.jar` via `run_java_oracle.resolve_default_jar()`)
  - `--oracle-port` (default: `--java-port + 2`)
  - `--oracle-memory` (default: `1G`)
  - `--oracle-java` (default: `java`)
  - `--oracle-settle-sec` (default: `6.0`)
  - `--oracle-out` (optional standalone normalized oracle JSON output path)
  - `--lw-report` (optional pre-recorded LivingWorld JSON report to compare against `--run-oracle` without re-running LivingWorld)

## CLI Usage

```powershell
# 1. Run LivingWorld + Java 26.3 oracle side-by-side in one command
python -X utf8 tools/bench/bench_mspt.py `
  --binary livingworld.exe `
  --scenario idle `
  --execution-slot exclusive `
  --java-port 29010 `
  --oracle-port 29012 `
  --oracle-out .cache/bench_w8/java263_idle.json `
  --out .cache/bench_w8/side_by_side_idle.json `
  --run-oracle

# 2. Capture Java 26.3 oracle and compare against an existing LivingWorld report
python -X utf8 tools/bench/bench_mspt.py `
  --lw-report .cache/bench_w8/lw_idle.json `
  --oracle-port 29012 `
  --oracle-out .cache/bench_w8/java263_idle.json `
  --out .cache/bench_w8/side_by_side_idle.json `
  --run-oracle

# 3. Deterministic offline self-test (no live JVM spawned)
python -X utf8 tools/bench/bench_mspt.py --self-test
```

## Verification Output

| Check | Command | Exit Code | Result |
| :--- | :--- | :---: | :--- |
| Syntax compile | `python -X utf8 -m py_compile tools/bench/bench_mspt.py` | `0` | `py_compile: OK` |
| Offline self-test | `python -X utf8 tools/bench/bench_mspt.py --self-test` | `0` | `ok: true`, `run_oracle_self_test: {ok: true, comparison_mode: "livingworld_vs_java_26.3_oracle", gate_status: "pass_oracle_target", oracle_miss_detected: true}`, `selector_dispatch_self_test: {bots100: 0.381ms, bots300: 1.34ms}` |
| Dependency DAG check | `python -X utf8 tools/cli/check_deps.py` | `0` | `PASS: 0 layer/edition/lw.build violations, 0 import cycles.` (383 `.goose` files, 2181 edges) |
