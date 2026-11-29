# LivingWorld Tools

All commands below are intended to be run from the repository root (`D:\LivingWorld-New`).

## Directory Overview

- `tools/cli/` — Standalone Goose CLI utilities (`goose check` / `goose run`).
- `tools/codegen/` — Registry and protocol data table generators and assets.
- `tools/bench/` — Server tick-rate (MSPT) benchmarking utilities.
- `tools/oracle/` — Official Vanilla Java 26.3 oracle launcher and SteelMC worldgen parity verifier.
- `tools/difftest/` — Differential test runner, fuzzer, Bedrock protocol bots, coverage/parity generators, and JSON test scenarios (`scenarios/`).

---

## `tools/cli/` — Goose CLI Tools

| Tool | Description | Command |
| :--- | :--- | :--- |
| `worldview.goose` | Generates overworld chunk `(5, 7)`, inspects subchunk non-air counts and Bedrock Protocol 2225 wire sizes, and audits RID resolution. | `goose run tools/cli/worldview.goose` |
| `worldstat.goose` | Inspects `level.json` metadata and LWR2 region files in a world directory. | `goose run tools/cli/worldstat.goose <world_dir>` |
| `worldconvert.goose` | Converts LWR2 region chunks to/from Anvil `.mca` format. | `goose run tools/cli/worldconvert.goose <lwr2-to-mca\|mca-to-lwr2> <input_dir_or_mca> <output_path>` |
| `versioncheck.goose` | Prints the canonical `LWVersion` Java/Bedrock protocol matrix. | `goose run tools/cli/versioncheck.goose` |
| `regdump.goose` | Prints canonical Java 26.3 and Bedrock 2225 registry counts. | `goose run tools/cli/regdump.goose` |
| `packconvert.goose` | Converts Java <-> Bedrock resource pack directories. | `goose run tools/cli/packconvert.goose <src_dir> <dst_dir>` |

---

## `tools/codegen/` — Code & Registry Generation

| File | Description | Command |
| :--- | :--- | :--- |
| `gen_registries.py` | Regenerates Java 26.3 (`src/native/data/lw_block_table_26_3.c`) and Bedrock 2225 (`src/native/data/lw_bedrock_26_66_data.c`) registry/state tables from Mojang reports and Bedrock NBT data. | `python tools/codegen/gen_registries.py [--java-reports .cache/mc-26.3/generated/reports] [--bedrock-data .cache/bedrock-2225-data]` |
| `bedrock_skin_assets.json` | Default Bedrock skin asset metadata consumed by `gen_registries.py`. | *(data file)* |

---

## `tools/bench/` — Benchmarks

| Tool | Description | Command |
| :--- | :--- | :--- |
| `bench_mspt.py` | Requires per-tick work telemetry; reports actual tick-work MSPT and separate TPS. Movement is offered at observed tick boundaries; lava mode uses fresh nonlethal two-client trials. `--compare-workload` checks the offered workload fingerprint, not equal server consumption ticks or damage counts. | `python tools/bench/bench_mspt.py --binary ./livingworld.exe --ticks 250 --bots 2` or `--workload lava --lava-trials 7` (or `--self-test`) |

---

## `tools/oracle/` — Java Oracle & Worldgen Parity

| Tool | Description | Command |
| :--- | :--- | :--- |
| `run_java_oracle.py` | Launches and manages an official Vanilla Java 26.3 `server.jar` oracle instance (standalone or imported by `difftest/`). | `python tools/oracle/run_java_oracle.py --verify-boot` |
| `verify_worldgen_parity.py` | Verifies SteelMC (`steel_bridge.dll` / `libsteel_bridge.so`) Overworld chunk-hash parity against Java 26.3 `server.jar` across 20+ seeds. | `python tools/oracle/verify_worldgen_parity.py` |

---

## `tools/difftest/` — Differential Testing, Fuzzing & Coverage

| Tool | Description | Command |
| :--- | :--- | :--- |
| `difftest.py` | Runs scripted Java, Bedrock, and crossplay differential test scenarios against LivingWorld and/or the Java oracle. | `python tools/difftest/difftest.py --scenario tools/difftest/scenarios/core_scenarios.json` |
| `fuzzer.py` | Deterministic protocol/gameplay fuzzer with shrinking and regression JSON export. | `python tools/difftest/fuzzer.py --scenarios 3 --ticks 50 --seed 42 --lw-bin ./livingworld.exe` |
| `worldgen_diff.py` | Compares chunk worldgen output across seeds between LivingWorld and the Java oracle and emits Markdown/JSON reports. | `python tools/difftest/worldgen_diff.py --seeds 12345 42 1337 --radius 2` |
| `bedrock_bot.py` | Headless Bedrock Protocol 2225 client bot for smoke tests and scenario execution. | `python tools/difftest/bedrock_bot.py --host 127.0.0.1 --port 19132 --smoke` |
| `bedrock_stats.py` | Audits Bedrock protocol/registry parity and runtime stats (imports `NBTReader` from `tools/codegen/gen_registries.py`). | `python tools/difftest/bedrock_stats.py` |
| `nethernet_smoke.py` | Smoke test for Bedrock NetherNet transport connectivity. | `python tools/difftest/nethernet_smoke.py` |
| `coverage_report.py` | Computes registry/packet scenario coverage from `tools/difftest/scenarios/*.json`. | `python tools/difftest/coverage_report.py --summary` |
| `gen_parity_doc.py` | Auto-generates `docs/PARITY.md` from live `coverage_report.py` data. | `python tools/difftest/gen_parity_doc.py --out docs/PARITY.md` |
| `gen_registry_scenarios.py` | Generates registry coverage scenario JSON files under `tools/difftest/scenarios/`. | `python tools/difftest/gen_registry_scenarios.py` |
| `scenarios/` | JSON scenario definitions (`core_scenarios.json`, `crossplay_smoke.json`, `combat_mobs.json`, `redstone_pistons.json`, registry suites, etc.). | *(data directory)* |
