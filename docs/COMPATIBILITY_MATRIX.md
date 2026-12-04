# LivingWorld Universal Extension Compatibility Matrix (M0–M10)

- **Status:** Active Verified Matrix (Waves 1–10)
- **Architecture & Policy Anchors:** `docs/adr/ADR-extension-architecture.md`, `docs/SDK_REFERENCE.md`, `docs/SECURITY_EXTENSION_MODEL.md`, `docs/OPERATOR_EXTENSION_GUIDE.md`, `docs/research/EXTENSION_ECOSYSTEM_MATRIX.md`
- **Hard DAG Invariant:** All 29 modules under `src/plugin/` are leaf packages (`namespace plugin;`, zero cross-layer `src/` imports, zero-heap value types, `LOC <= 500`).

## 1. Milestone Coverage Summary (M0–M10)

| Milestone | Scope | Primary Anchors | Verification Status |
|---|---|---|---|
| **M0** | Audit, Ecosystem Matrix & Hexagonal ADR | `docs/adr/ADR-extension-architecture.md`, `docs/research/EXTENSION_ECOSYSTEM_MATRIX.md` | Verified (Docs + DAG boundary) |
| **M1** | Independent `serverMode` (`java` / `bedrock` / `crossplay`) | `livingworld.goose`, `tests/test_server_modes.goose`, `tools/difftest/server_mode_smoke.py` | Verified (`livingworld.exe` 7.42 MB rebuilt; `server_mode_smoke.py` 4/4 PASS with `rc=1` on invalid mode) |
| **M2** | Universal Extension Core, C99 Bridge, Discovery, Event Bus, Reload, Persistence, `/extensions` | `src/plugin/{plugin,types,manifest,discovery,event_bus,reload_manager,registry,resolver,lifecycle,scheduler,bridge,persistence}.goose`, `src/native/lw_ext_bridge.{h,c}`, `src/server/extension_host.goose`, `src/command/ext_commands.goose` | Verified (`test_event_bus.goose` 44/44 PASS, `test_discovery_sponge_folia.goose` 80/80 PASS, C99 bridge 4/4 PASS) |
| **M3** | Java Data Packs (121) & Bukkit/Spigot/Paper/Purpur Bridge | `src/plugin/{datapack_loader,datapack_runtime,bukkit_compat}.goose`, `tools/hosts/bukkit_bridge/bridge_protocol.py` | Verified (`test_m3_m4_ecosystems.goose`, `test_datapack_script_pack.goose` 68/68 PASS) |
| **M4** | Bedrock Add-Ons & Script API 2.x Runtime | `src/plugin/{bedrock_addon,bedrock_script_runtime}.goose` | Verified (`test_m3_m4_ecosystems.goose`, `test_datapack_script_pack.goose` 68/68 PASS) |
| **M5** | Bedrock Plugin Ecosystems (Nukkit/PNX, PMMP, Dragonfly, Endstone, LeviLamina) | `src/plugin/{nukkit_compat,pmmp_compat,bedrock_hosts_compat}.goose`, `tools/hosts/{bedrock_plugin_bridge/bedrock_host.py,endstone_bridge/endstone_host.py}` | Verified (`test_m5_m6_m7_m8.goose`, `bedrock_host.py` PASS, `pmmp_compat.goose` `goose check` PASS) |
| **M6** | Java Mod Loaders (Fabric/Quilt, Forge/NeoForge) | `src/plugin/{fabric_quilt_compat,forge_neoforge_compat}.goose`, `tools/hosts/mod_loader_bridge/mod_host.py` | Verified (`test_m5_m6_m7_m8.goose`, `mod_host.py` PASS) |
| **M7** | Cross-Edition Pack Translation & Resource Pack Host | `src/plugin/{cross_edition,pack_translator,resource_pack_host}.goose` | Verified (`test_m5_m6_m7_m8.goose`, `test_datapack_script_pack.goose` 68/68 PASS) |
| **M8** | Multi-Ecosystem Coexistence & Conflict Resolution | `src/plugin/{coexistence,resolver}.goose` | Verified (`test_m5_m6_m7_m8.goose`) |
| **M9** | Fail-Closed Security, Circuit Breaker, Fuzzing & Telemetry | `src/plugin/{security,telemetry}.goose`, `docs/SECURITY_EXTENSION_MODEL.md`, `tests/test_security_fault_injection.goose`, `tests/test_parser_fuzz.goose`, `tests/test_persistence_telemetry.goose`, `tools/difftest/test_ipc_framing_fuzz.py` | Verified (Security/fault-injection, parser fuzz, IPC framing fuzz 274/274 PASS & telemetry tests + `/extensions metrics`) |
| **M10** | Conformance Harness, Overhead Bench, CI Wiring, Examples & Operator Docs | `tools/cli/run_ci.py`, `tools/bench/extension_overhead_bench.py`, `tools/difftest/{extension_conformance,server_mode_smoke,crossplay_e2e_fixture,test_ipc_framing_fuzz}.py`, `docs/OPERATOR_EXTENSION_GUIDE.md`, `docs/COMPATIBILITY_MATRIX.md` | Verified (`extension_conformance.py --quick` 20/20 PASS, `crossplay_e2e_fixture.py` 5/5 PASS, `server_mode_smoke.py` 4/4 PASS, `test_ipc_framing_fuzz.py` 274/274 PASS, 554k frames/s bench) |

## 2. Ecosystem-by-Ecosystem Compatibility Matrix

| Ecosystem | Execution Model | Goose Modules (`src/plugin/`) | Sidecar Host (`tools/hosts/`) | Test Suites | Runnable Example (`examples/extensions/`) |
|---|---|---|---|---|---|
| **Native Goose Extensions** | In-process (Goose / C99 ABI v1) | `plugin.goose`, `types.goose`, `manifest.goose`, `discovery.goose`, `event_bus.goose`, `reload_manager.goose`, `registry.goose`, `resolver.goose`, `lifecycle.goose`, `scheduler.goose`, `bridge.goose`, `security.goose`, `persistence.goose`, `telemetry.goose` | None required (`src/native/lw_ext_bridge.{h,c}` for IPC) | `tests/test_extension_core.goose`, `tests/test_event_bus.goose`, `tests/test_discovery_sponge_folia.goose`, `tests/test_security_fault_injection.goose`, `tests/test_parser_fuzz.goose`, `tests/test_persistence_telemetry.goose`, C99 `test_lw_ext_bridge.c` | `native_hello_ext/` |
| **Java Data Packs (pack_format 121)** | In-process native Goose engine | `datapack_loader.goose`, `datapack_runtime.goose` | None (native) | `tests/test_m3_m4_ecosystems.goose`, `tests/test_datapack_script_pack.goose` | `java_sample_datapack/` |
| **Bedrock Add-Ons / Script API 2.x** | In-process native Goose engine | `bedrock_addon.goose`, `bedrock_script_runtime.goose` | None (native) | `tests/test_m3_m4_ecosystems.goose`, `tests/test_datapack_script_pack.goose` | `bedrock_sample_addon/` |
| **Bukkit / Spigot / Paper / Purpur** | Opt-in external IPC sidecar | `bukkit_compat.goose`, `bridge.goose` | `bukkit_bridge/bridge_protocol.py`, `multi_runtime_bridge/host_harness.py` | `tests/test_m3_m4_ecosystems.goose`, `tests/test_extension_core.goose` | `bukkit_sample_plugin/` |
| **Sponge / Folia** | Opt-in external IPC sidecar + region/coexistence routing | `sponge_folia_compat.goose`, `bukkit_compat.goose`, `coexistence.goose`, `scheduler.goose` | `multi_runtime_bridge/host_harness.py` | `tests/test_m5_m6_m7_m8.goose`, `tests/test_discovery_sponge_folia.goose`, `tests/test_parser_fuzz.goose` | `sponge_sample_plugin/` |
| **Nukkit / PowerNukkitX (PNX)** | Opt-in external IPC sidecar | `nukkit_compat.goose`, `bridge.goose` | `bedrock_plugin_bridge/bedrock_host.py` | `tests/test_m5_m6_m7_m8.goose` | `nukkit_sample_plugin/` |
| **PocketMine-MP (API 5.x)** | Opt-in external IPC sidecar | `pmmp_compat.goose`, `bridge.goose` | `bedrock_plugin_bridge/bedrock_host.py` | `tests/test_m5_m6_m7_m8.goose` | `pmmp_sample_plugin/` |
| **Dragonfly** | Opt-in external IPC sidecar | `bedrock_hosts_compat.goose`, `bridge.goose` | `bedrock_plugin_bridge/bedrock_host.py` | `tests/test_m5_m6_m7_m8.goose` | `dragonfly_levilamina_sample/` |
| **Endstone** | Opt-in external IPC sidecar | `bedrock_hosts_compat.goose`, `bridge.goose` | `endstone_bridge/endstone_host.py` | `tests/test_m5_m6_m7_m8.goose` | `endstone_sample_plugin/` |
| **LeviLamina** | Opt-in external IPC sidecar | `bedrock_hosts_compat.goose`, `bridge.goose` | `bedrock_plugin_bridge/bedrock_host.py` | `tests/test_m5_m6_m7_m8.goose` | `dragonfly_levilamina_sample/` |
| **Fabric / Quilt** | Opt-in external IPC sidecar | `fabric_quilt_compat.goose`, `bridge.goose` | `mod_loader_bridge/mod_host.py` | `tests/test_m5_m6_m7_m8.goose`, `tests/test_parser_fuzz.goose` | `fabric_sample_mod/`, `quilt_sample_mod/` |
| **Forge / NeoForge** | Opt-in external IPC sidecar | `forge_neoforge_compat.goose`, `bridge.goose` | `mod_loader_bridge/mod_host.py` | `tests/test_m5_m6_m7_m8.goose` | `forge_sample_mod/` |
| **Cross-Edition Pack Translation** | In-process native Goose translator & pack host | `cross_edition.goose`, `pack_translator.goose`, `resource_pack_host.goose`, `coexistence.goose` | None (native) | `tests/test_m5_m6_m7_m8.goose`, `tests/test_datapack_script_pack.goose` | `java_sample_datapack/` + `bedrock_sample_addon/` |

## 3. Verified Commands & Live Harnesses

- **Server Binary Build:** `goose build -o livingworld.exe livingworld.goose` — verified 7.42 MB rebuilt PASS.
- **3-Mode Live Smoke Test:** `python tools/difftest/server_mode_smoke.py --lw-bin D:/LivingWorld-New/livingworld.exe` — 4/4 PASS (`invalid` with `rc=1`, `java`, `bedrock`, `crossplay`).
- **Crossplay E2E Fixture:** `python tools/difftest/crossplay_e2e_fixture.py` — 5/5 PASS.
- **Event Bus Suite:** `tests/test_event_bus.goose` — 44/44 PASS.
- **Discovery & Sponge/Folia Suite:** `tests/test_discovery_sponge_folia.goose` — 80/80 PASS.
- **Extension Conformance Harness:** `python tools/difftest/extension_conformance.py --quick` — 20/20 PASS.
- **IPC Framing Fuzz Suite:** `python tools/difftest/test_ipc_framing_fuzz.py` — 274/274 adversarial checks PASS (wired into `tools/cli/run_ci.py` as `py_ipc_framing_fuzz`).
- **Extension Overhead Benchmark:** `python tools/bench/extension_overhead_bench.py` — 554k frames/s ABI v1 IPC throughput.
- **Parser Fuzz Suite:** `tests/test_parser_fuzz.goose` — malformed manifest, path, and compatibility parser fuzzing.
- **Native C99 Bridge Tests:** `test_lw_ext_bridge.c` — 4/4 PASS.
- **Datapack / Script / Pack Suite:** `tests/test_datapack_script_pack.goose` — 68/68 PASS.

## 4. Honest Known Caveats & Boundaries

1. **Opt-In External Sidecars (No Embedded Foreign VMs):** Foreign runtimes (JVM, PHP, Go, Python, C++ mod loaders) are never linked into `livingworld.exe`. Operators must explicitly enable `extensions.providers.*` in `config/config.yml` and run the corresponding sidecar host over ABI v1 framed IPC; all providers default to `enabled: false` (zero-overhead fast path).
2. **`--mode invalid` Fail-Closed Exit Code Resolved:** `livingworld.goose` now logs `[ERROR] [Server] invalid --mode value '...'` and calls `exit_process(1)` so invalid CLI modes fail closed with a non-zero exit code without binding any listener.
3. **Host-Layer Runtime Scope:** Sidecar hosts (`bridge_protocol.py`, `endstone_host.py`, `mod_host.py`, `bedrock_host.py`, `host_harness.py`) implement ABI v1 framing, manifest negotiation, event/command dispatch, and fault isolation; full unmodified bytecode execution of arbitrary third-party `.jar`/`.phar`/native `.dll` plugins still requires their respective external runtime adapters behind the sidecar boundary.
4. **Final Integration Sign-Off:** Individual Goose test suites, C99 bridge tests, and live binary smoke tests have passed; full repository `python -X utf8 tools/cli/run_ci.py` and multi-client live oracle soak runs remain the final pre-merge gate.
