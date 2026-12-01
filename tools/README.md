# LivingWorld Tools

All commands below are intended to be run from the repository root (`D:\LivingWorld-New`).

The HUD generator is historical evidence only: `python tools/codegen/gen_bedrock_cooldown_pack.py --check` verifies the quarantined cache archive without installation. Never place v1.0.4/v1.0.5 in active packs. New oracle fixtures: `fire_contact_fixture.py --scenario resistant`, `random_tick_rule_fixture.py` (capture with --agent or --binary, compare with --compare ORACLE CANDIDATE --out REPORT), and `bedrock_version_fixture.py --out DIR` for local headless admission. `bench_mspt.py --profile-tick` enables the diagnostic phase partition; use separate unprofiled runs for the regression gate.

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

The Python migration inspector inventories external plugin packages without loading them. Run `python -B tools/cli/plugin_migration.py <plugin-directory>` to identify the host API and runtime needed by each package.

## `tools/codegen/` — Code & Registry Generation

| File | Description | Command |
| :--- | :--- | :--- |
| `gen_registries.py` | Regenerates Java 26.3 (`src/native/data/lw_block_table_26_3.c`) and Bedrock 2225 (`src/native/data/lw_bedrock_26_66_data.c`) registry/state tables from Mojang reports and Bedrock NBT data. | `python tools/codegen/gen_registries.py [--java-reports .cache/mc-26.3/generated/reports] [--bedrock-data .cache/bedrock-2225-data]` |
| `bedrock_skin_assets.json` | Default Bedrock skin asset metadata consumed by `gen_registries.py`. | *(data file)* |
| `gen_bedrock_cooldown_pack.py` | Reproduces the quarantined historical Bedrock-only attack indicator experiment under `.cache/bedrock-cooldown-v2/`. Official assets remain ignored by Git. | `python tools/codegen/gen_bedrock_cooldown_pack.py --download` (`--check` verifies; `--install` explicitly opts into manual retail testing) |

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
| `drowning_feedback.py` | Physical two-client drowning with focused wire, actual air/health and recovery tick gates; strict raw comparison is separate. | `python -B tools/difftest/drowning_feedback.py --compare .cache/drowning-oracle-r2.json .cache/drowning-candidate-r2.json --strict --out .cache/drowning-comparison.json` |
| `contact_motion.py` | Four-hit physical lava motion gate, including raw packets and comparable internal state; absent state fails strict mode. | `python -B tools/difftest/contact_motion.py --self-test` |
| `contact_motion_fixture.py` | Controlled dry/magma/lava motion evidence acquisition. Capture validity is not parity; offered movement timestamps are not actual input processing ticks. | `python -B tools/difftest/contact_motion_fixture.py --agent .cache/java-tick-agent/tick-agent.jar --port 39920 --out-dir .cache/contact-motion-fresh` |
| `contact_motion_matched.py` | Compare independent 36-step oracle/candidate fixtures; retain original entity IDs and payloads, reject unavailable comparable motion. | `python -B tools/difftest/contact_motion_matched.py .cache/contact-motion-fresh .cache/contact-motion-candidate --out .cache/contact-motion-matched-comparison.json` |
| `fire_contact_fixture.py` | Physical fire contact, dry residual burn and water extinguish; captures actual block updates, paired state and raw two-client feedback. | `python -B tools/difftest/fire_contact_fixture.py --agent .cache/java-motion-input-agent/tick-agent.jar --port 39960 --out .cache/fire-contact-oracle` |
| `gen_parity_doc.py` | Auto-generates `docs/PARITY.md` from live `coverage_report.py` data. | `python tools/difftest/gen_parity_doc.py --out docs/PARITY.md` |
| `gen_registry_scenarios.py` | Generates registry coverage scenario JSON files under `tools/difftest/scenarios/`. | `python tools/difftest/gen_registry_scenarios.py` |
| `scenarios/` | JSON scenario definitions (`core_scenarios.json`, `crossplay_smoke.json`, `combat_mobs.json`, `redstone_pistons.json`, registry suites, etc.). | *(data directory)* |

The integrated drowning fixture (`player_drowning_feedback.json`) requires `--damage-trace-dir` for actual tick evidence. An existing passive agent and sibling sink can be selected with `--damage-trace-agent`; their SHA256 hashes, the official Java JAR SHA1 and candidate binary SHA256 are retained in fresh reports. Runtime coverage (`coverage_report.py --runtime-report <report> --runtime-binary <binary> --require-runtime`) counts paired observed registry/packet fields for the selected executable, not strict parity. Missing or invalid evidence fails the gate; never add provenance to old captures retroactively. For candidate motion acquisition use `contact_motion_fixture.py --binary <binary> --port 39930 --out-dir .cache/contact-motion-candidate`; the new passive Java agent additionally records actual main-thread input-handler entry/return and sampled movement fields, but the candidate still lacks comparable motion state. The fire-detail agent adds `FIRE_DETAIL`/`HURT_DETAIL` rows for actual connected ServerPlayer method boundaries, timer setter/ignition arguments and damage returns. Nested class-qualified calls are not independent hits. Build to a separate cache using `build_tick_agent(cache)` and retain the agent/sink hashes; `.cache/fire-contact-detail-oracle/` is the first live detail capture.
