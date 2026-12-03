# LivingWorld Tools

All commands below are intended to be run from the repository root (`D:\LivingWorld-New` or an isolated worktree). Reconciled against `staging/w8-batch1 @ 32e043f` (Java Edition `26.3` / Protocol `777`, Bedrock Edition `26.66` / Protocol `2225`).

- **Bedrock Cooldown HUD Generator (`tools/codegen/gen_bedrock_cooldown_pack.py`)**: `--boss --download` generates the opt-in `BossEvent` (`0x4A`) cooldown HUD pack (`v2.3.0`, UUID `8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51`) under `.cache/bedrock-cooldown-boss/`. Default `--download` / `--check` reproduces and verifies the quarantined historical `v1.0.5` archive under `.cache/bedrock-cooldown-v2/` solely for quarantine tests. Never place `v1.0.4`/`v1.0.5` in active `packs/`.
- **Clean Layout Rule**: Keep scripts inside `tools/{cli,codegen,bench,oracle,difftest,wp}/` with zero loose `.goose`/`.py` files at `tools/` root; all Python scripts must pass `py_compile` (`ci.yml`).

## Directory Overview

- `tools/cli/` — Standalone Goose CLI utilities (`goose check` / `goose run`) plus Python CI, DAG, merge-queue, ownership, and plugin-migration tools.
- `tools/codegen/` — Java `26.3` / Bedrock `2225` registry/LUT generators, module index generator, and Bedrock cooldown pack generator.
- `tools/bench/` — Server tick-rate (MSPT), soak, chunk memory, net codec, Bedrock cooldown, and BCE profiler benchmarks.
- `tools/oracle/` — Official Vanilla Java `26.3` & BDS `1.26.66.1` oracle runners/pools, trace cache, bytecode trace agent, and SteelMC worldgen parity verifier.
- `tools/difftest/` — Live differential test harness, fuzzer, Java/Bedrock protocol bots, focused parity fixtures, static/runtime coverage & parity doc generators, and `59` JSON scenario suites (`scenarios/`).
- `tools/wp/` — Windows convenience wrapper (`status.cmd`) forwarding to `tools/cli/wp_status.py`.

---

## `tools/cli/` — Goose CLIs & Engineering Guardrails

| Tool | Description | Command |
| :--- | :--- | :--- |
| `worldview.goose` | Generates overworld chunk `(5, 7)`, inspects subchunk non-air counts and Bedrock Protocol `2225` wire sizes, and audits RID resolution. | `goose run tools/cli/worldview.goose` |
| `worldstat.goose` | Inspects `level.json` metadata and LWR2 region files in a world directory. | `goose run tools/cli/worldstat.goose <world_dir>` |
| `worldconvert.goose` | Converts LWR2 region chunks to/from Anvil `.mca` format. | `goose run tools/cli/worldconvert.goose <lwr2-to-mca\|mca-to-lwr2> <input_dir_or_mca> <output_path>` |
| `versioncheck.goose` | Prints the canonical `LWVersion` Java/Bedrock protocol matrix. | `goose run tools/cli/versioncheck.goose` |
| `regdump.goose` | Prints canonical Java `26.3` and Bedrock `2225` registry counts. | `goose run tools/cli/regdump.goose` |
| `packconvert.goose` | Converts Java <-> Bedrock resource pack directories. | `goose run tools/cli/packconvert.goose <src_dir> <dst_dir>` |
| `run_ci.py` | Unified local CI & pre-merge gate (`54` checks: format, typecheck, DAG, master + `42` standalone Goose suites, build, index check, Python `unittest`, `old_version_grep`). | `python -X utf8 tools/cli/run_ci.py` |
| `check_deps.py` | Enforces the 7-layer acyclic dependency graph (DAG), edition isolation, and `src/lw.build` paths (`383` `.goose` files, `2,191` edges, `0` cycles). | `python -X utf8 tools/cli/check_deps.py` |
| `merge_queue.py` | Dependency-ordered worktree/branch merge queue automation with gate enforcement. | `python -X utf8 tools/cli/merge_queue.py --help` |
| `wp_status.py` (`tools/wp/status.cmd`) | Audits `docs/OWNERSHIP.md` file ownership coverage (`405/405` mapped) and WP status (`tools/wp/status.cmd` provides a Windows shortcut wrapper). | `python -X utf8 tools/cli/wp_status.py --check-ownership` |
| `plugin_migration.py` | Inventories external Paper/Bukkit, Nukkit, PocketMine-MP, Dragonfly, and proxy plugin packages without loading code. | `python -B tools/cli/plugin_migration.py <plugin-directory>` |
| `test_*.py` | Unit tests for `check_deps.py`, `merge_queue.py`, and `run_ci.py`. | `python -X utf8 -m unittest discover -s tools/cli -p "test_*.py"` |

---

## `tools/codegen/` — Code, Index & Pack Generation

| File | Description | Command |
| :--- | :--- | :--- |
| `gen_registries.py` | Regenerates Java `26.3` (`lw_block_table_26_3.c`, `lw_java_26_3_sync.c`) and Bedrock `2225` (`lw_bedrock_26_66_data.c`, incl. `huge_mushroom_bits`) tables from Mojang reports and Bedrock NBT data. | `python tools/codegen/gen_registries.py [--java-reports .cache/mc-26.3/generated/reports] [--bedrock-data .cache/bedrock-2225-data]` |
| `gen_indexes.py` | Generates/verifies `tools/codegen/generated_module_index.json` (`434` `.goose` files). | `python -X utf8 tools/codegen/gen_indexes.py --check` |
| `gen_bedrock_cooldown_pack.py` | Generates the opt-in `BossEvent` (`0x4A`) cooldown pack (`--boss --download`, `v2.3.0`) or reproduces the quarantined historical `v1.0.5` archive (`--download` / `--check`) from the SHA-1-verified Java `26.3` client JAR. | `python tools/codegen/gen_bedrock_cooldown_pack.py --boss --download` |
| `bedrock_skin_assets.json` | Default Bedrock skin asset metadata consumed by `gen_registries.py`. | *(data file)* |
| `gen_bedrock_cooldown_pack.py` | Generates the opt-in BossEvent pack with the attack HUD and first-person recovery animation. Running without `--boss` reproduces the quarantined historical archive. | `python tools/codegen/gen_bedrock_cooldown_pack.py --boss --download` (`--check` verifies the generated archive) |
| `generated_module_index.json` | Auto-generated index of all `.goose` modules verified in CI. | *(generated data file)* |
| `test_*.py` | Unit tests for `gen_indexes.py` and `gen_registries.py`. | `python -X utf8 -m unittest discover -s tools/codegen -p "test_*.py"` |

---

## `tools/bench/` — Benchmarks & Profiling Proxies

| Tool | Description | Command |
| :--- | :--- | :--- |
| `bench_mspt.py` | Work-only MSPT and TPS benchmark harness supporting `idle`, `bots20`, `bots100`, `bots300`, `chunkgen`, `world_io`, `lava`, `--profile-tick`, and side-by-side Vanilla Java `26.3` `/tick query` comparison (`f8af5ec`). | `python -X utf8 tools/bench/bench_mspt.py --binary ./livingworld.exe --ticks 250 --bots 20` (or `--self-test`) |
| `bench_soak.py` | Long-running flat-RSS and tick-stability soak harness with `--bots` multi-bot load and `LW_BENCH work_ns` parsing. | `python -X utf8 tools/bench/bench_soak.py --binary ./livingworld.exe --bots 4 --duration-sec 60` (or `--self-test`) |
| `bench_chunk_mem.py` | Deterministic chunk memory layout and multi-chunk RSS projection proxy. | `python -X utf8 tools/bench/bench_chunk_mem.py` |
| `bench_net_codec.py` | Audits `lw_net.c` deflate `malloc` count and Goose transport/poll local scratch allocations. | `python -X utf8 tools/bench/bench_net_codec.py` |
| `bench_bedrock_cooldown.py` | Sequential A/B/B/A MSPT benchmark comparing `--boss` cooldown HUD vs `--no-pack` on a headless Bedrock `2225` bot. | `python -X utf8 tools/bench/bench_bedrock_cooldown.py --help` |
| `bench_bedrock_latency.py` | Bedrock `26.66` (Protocol `2225`) latency, chunk streaming & queue-pacing verifier supporting offline `--self-test` and live `--binary` server benchmarks. | `python -X utf8 tools/bench/bench_bedrock_latency.py --self-test` |
| `profile_bce.py` | Deterministic compiler bounds-check elimination (BCE) and global data-stack proxy. | `python -X utf8 tools/bench/profile_bce.py --entry livingworld.goose` |

---

## `tools/oracle/` — Vanilla Java `26.3` & BDS `1.26.66.1` Oracles

| Tool | Description | Command |
| :--- | :--- | :--- |
| `run_java_oracle.py` | Launches and manages an official Vanilla Java `26.3` `server.jar` oracle instance (standalone or imported by `difftest/`). | `python -X utf8 tools/oracle/run_java_oracle.py --verify-boot` |
| `java_pool.py` | Reusable Java `26.3` oracle pool service for multi-scenario differential runs. | `python -X utf8 tools/oracle/java_pool.py --help` |
| `bds_pool.py` | Official BDS `1.26.66.1` oracle pool service (blocked at authenticated Xbox Live/PlayFab Login; see `docs/BLOCKERS.md`). | `python -X utf8 tools/oracle/bds_pool.py --help` |
| `verify_worldgen_parity.py` | Verifies SteelMC (`steel_bridge.dll` / `libsteel_bridge.so`) Overworld chunk-hash parity against Java `26.3` `server.jar` across 20+ seeds. | `python -X utf8 tools/oracle/verify_worldgen_parity.py` |
| `java_version.py` | Verifies pinned Java `26.3` Mojang manifest & `server.jar` SHA-1 provenance. | `python -X utf8 tools/oracle/java_version.py --help` |
| `build_tick_agent.py` | Compiles passive JDK trace agent (`java/LivingWorldTraceAgent.java`, `LivingWorldTraceSink.java`, `MotionCodecOracle.java`) into a cache dir. | `python -X utf8 tools/oracle/build_tick_agent.py --help` |
| `record.py` (`record`) | CLI wrapper for recording and inspecting cached oracle traces via `trace_cache.py`. | `python -X utf8 tools/oracle/record.py --help` |
| `trace_cache.py` | Content-addressed oracle trace cache helper. | *(library module)* |
| `test_*.py` | Unit tests for `bds_pool.py`, `run_java_oracle.py`, and `record.py`. | `python -X utf8 -m unittest discover -s tools/oracle -p "test_*.py"` |

---

## `tools/difftest/` — Differential Testing, Fuzzing & Coverage

| Tool | Description | Command |
| :--- | :--- | :--- |
| `difftest.py` / `difftest_core.py` | Runs scripted Java, Bedrock, and crossplay differential scenarios against LivingWorld and/or the Java `26.3` oracle (`--scope-scenario-bounds`, weather/vitals isolation, burst pacing). | `python -X utf8 tools/difftest/difftest.py --scenario tools/difftest/scenarios/core_scenarios.json` |
| `fuzzer.py` | Deterministic protocol/gameplay fuzzer with `--use-oracle --shrink` and minimized regression JSON export. | `python -X utf8 tools/difftest/fuzzer.py --scenarios 3 --ticks 50 --seed 42 --lw-bin ./livingworld.exe` |
| `worldgen_diff.py` | Compares chunk worldgen output across seeds between LivingWorld and the Java `26.3` oracle and emits Markdown/JSON reports. | `python -X utf8 tools/difftest/worldgen_diff.py --seeds 12345 42 1337 --radius 2` |
| `java_bot.py` / `bedrock_bot.py` | Headless Java `26.3` (`777`) and Bedrock `26.66` (`2225`) protocol client bots for smoke tests and scenario execution. | `python -X utf8 tools/difftest/bedrock_bot.py --host 127.0.0.1 --port 19132 --smoke` |
| `bedrock_stats.py` | Audits Bedrock `26.66` (`2225`) protocol/registry parity across `1,100` trials (RakNet MOTD/Play, NetherNet HTTP/SDP/STUN/DTLS/SCTP, Schema/Registry). | `python -X utf8 tools/difftest/bedrock_stats.py` |
| `nethernet_smoke.py` | Live smoke test for Bedrock NetherNet HTTP `/v1/join`, TLS fast-reject, ES384 SDP, and UDP STUN. | `python -X utf8 tools/difftest/nethernet_smoke.py` |
| `sctp_loss_harness.py` | Deterministic RFC 4960 SCTP / NetherNet packet-loss, burst, reorder, duplication, and MTU truncation harness (Bedrock `26.66` / Protocol `2225`). | `python -X utf8 tools/difftest/sctp_loss_harness.py --seed 42 --loss 0.05 --reorder 0.15 --packets 100` |
| `security_recovery_verify.py` | Live D9 security resilience (malformed handshake, `16 MiB` zlib bomb, rate-limit burst, malformed UDP/HTTP) and D10 backup-restore / abrupt kill recovery verifier. | `python -X utf8 tools/difftest/security_recovery_verify.py --binary ./livingworld.exe` |
| `tick_lockstep.py` | Deterministic `/tick freeze` + `/tick step` lockstep controller (Java `26.3` Protocol `777` `ticking_state` `0x82` / `ticking_step` `0x83`) used by `difftest.py --tick-lockstep`. | *(library module; invoked via `difftest.py --tick-lockstep`)* |
| `crossplay_e2e_fixture.py` | 5-step simultaneous Java `26.3` + Bedrock `26.66` E2E fixture (login, visibility, bidirectional blocks, containers, `/stop` reload). | `python -X utf8 tools/difftest/crossplay_e2e_fixture.py --help` |
| `bedrock_cooldown_fixture.py` | Live Protocol `2225` `BossEvent` (`--boss`) cooldown HUD E2E fixture (currently pinned to `'2.3.0'`; `ICR-W12-BEDROCK-COOLDOWN-VER` open). | `python -X utf8 tools/difftest/bedrock_cooldown_fixture.py --boss` |
| `bedrock_hud_quarantine.py` | Verifies fail-closed quarantine rejection of historical `v1.0.4`/`v1.0.5` HUD packs in default and `--explicit` modes. | `python -X utf8 tools/difftest/bedrock_hud_quarantine.py` |
| `bedrock_pack_lifecycle.py` | Verifies per-peer Bedrock pack chunking, SHA-256, cancellation, duplicate rejection, and reconnect isolation. | `python -X utf8 tools/difftest/bedrock_pack_lifecycle.py` |
| `bedrock_version_fixture.py` | Verifies exact Protocol `2225` Bedrock admission (`2224`/`2226`/malformed NetworkSettings rejected, valid `2225` spawns). | `python -X utf8 tools/difftest/bedrock_version_fixture.py --out .cache/version-check` |
| `bedrock_nethernet_game.py` / `bedrock_nethernet_probe.py` / `bedrock_oracle_probe.py` | NetherNet/BDS transport & Login diagnostic probes (see `docs/BEDROCK_LOGIN_EVIDENCE.md`). | `python -X utf8 tools/difftest/bedrock_nethernet_probe.py --help` |
| `damage_feedback.py` / `damage_metadata.py` / `damage_timing.py` | Two-client Java damage feedback capture, metadata parser, and enqueue-tick timing comparator. | `python -X utf8 tools/difftest/damage_feedback.py --help` |
| `drowning_feedback.py` / `effect_feedback.py` | Physical two-client drowning and instant-health effect feedback comparators. | `python -B tools/difftest/drowning_feedback.py --help` |
| `fall_damage_fixture.py` / `fatal_fall_fixture.py` / `absorption_physical_fixture.py` | Physical Java `26.3` fall damage, lethal 25m fatal fall, and 4-phase absorption shield oracle fixtures. | `python -X utf8 tools/difftest/fall_damage_fixture.py --help` |
| `melee_combat_fixture.py` / `respawn_lifecycle_fixture.py` | Physical Java `26.3` standing melee (knockback/sweep/particles) and death-to-respawn lifecycle/waypoint fixtures. | `python -X utf8 tools/difftest/melee_combat_fixture.py --help` |
| `fire_contact_fixture.py` / `random_tick_rule_fixture.py` | Physical fire contact (`--scenario resistant`) and `random_tick_speed` rule fixtures. | `python -B tools/difftest/fire_contact_fixture.py --help` |
| `contact_motion.py` / `contact_motion_fixture.py` / `contact_motion_matched.py` / `motion_transition_fixture.py` | Dry/magma/lava motion evidence acquisition and strict comparator fixtures. | `python -B tools/difftest/contact_motion.py --self-test` |
| `s5_mobs_ai_vehicles_oracle.py` / `s7_world_systems_fx_oracle.py` | Live paired Java `26.3` oracle drivers for Area 08/09 mobs/vehicles and Area 12/13 world systems/FX. | `python -X utf8 tools/difftest/s5_mobs_ai_vehicles_oracle.py --help` |
| `coverage_report.py` / `runtime_coverage.py` | Computes static (`46,955`-entry) and provenance-bound paired runtime registry coverage (`--runtime-binary`, `--runtime-report`). | `python -X utf8 tools/difftest/coverage_report.py --summary` |
| `gen_parity_doc.py` / `gen_registry_scenarios.py` | Auto-generates `docs/PARITY.md` and registry coverage scenario JSON files under `scenarios/`. | `python -X utf8 tools/difftest/gen_parity_doc.py --out docs/PARITY.md` |
| `scenarios/` | `59` JSON scenario suites (gameplay, physics, redstone, containers, minimized fuzz regressions, and `46,955`-entry registry suites). | *(data directory)* |
| `test_*.py` | `10` Python `unittest` suites covering difftest core, isolation, bots, fixtures, and runtime coverage. | `python -X utf8 -m unittest discover -s tools/difftest -p "test_*.py"` |

### Notes on Provenance & Trace Capture
- The integrated drowning fixture (`player_drowning_feedback.json`) requires `--damage-trace-dir` for actual tick evidence. An existing passive agent and sibling sink can be selected with `--damage-trace-agent`; their SHA-256 hashes, the official Java JAR SHA-1, and candidate binary SHA-256 are retained in fresh reports.
- Runtime coverage (`coverage_report.py --runtime-report <report> --runtime-binary <binary> --require-runtime`) counts paired observed registry/packet fields for the selected executable, not strict parity. Missing or invalid evidence fails the gate; never add provenance to old captures retroactively.
