# Plan Audit: `plan/Master-Prompt.md` (Milestones M0–M10)

- **Work Package**: `VP-W3-02` (Agent W3-02 / S23)
- **Audit Scope**: Read-only verification of `plan/Master-Prompt.md` Milestones M0–M10 against actual repository state (`src/plugin/`, `src/native/lw_ext_bridge.{h,c}`, `src/server/extension_host.goose`, `src/command/ext_commands.goose`, `tools/hosts/`, `examples/extensions/`, `tools/cli/run_ci.py`, `docs/COMPATIBILITY_MATRIX.md`).
- **Standard Applied**: `plan/Master-Prompt.md` §30 (*Honest progress tracking*): *"A provider with empty implementations or a metadata parser is NOT compatible. An extension that loads but does not perform its intended behavior is NOT compatible."*

---

## 1. Executive Verdict

LivingWorld has a **solid, DAG-clean, zero-heap foundation** for the Universal Extension Architecture (M0, M1, and the in-process contract/ABI layer of M2/M8/M9/M10), **but M3–M7 are currently metadata parsers, contract mappers, and Python ABI v1 IPC simulators — not live third-party plugin/mod/add-on execution runtimes**.

Three concrete architectural gaps separate the current repository state from the Master-Prompt's Ultimate Definition of Done (§31):
1. **Live Server Tick & Discovery Unwired**: `src/server/server.goose:140,280` calls `ext_runtime_init` and `ext_runtime_shutdown`, but **`ext_runtime_tick` / `ext_runtime_tick_global` (`src/server/extension_host.goose:342,445-456`) is never invoked in the 20 Hz server tick loop**, and `ext_runtime_init` (`src/server/extension_host.goose:262-312`) never scans `cfg.extensions.directory` on disk or loads discovered extensions.
2. **In-Memory C99 Ring Buffer Only (No OS IPC Transport)**: `src/native/lw_ext_bridge.c:40-65` implements a clean, thread-safe, generation-tagged in-memory ring buffer (`g_ext_hosts[16]`, 64 frames × 16 KiB), but has **no OS socket/pipe transport or sidecar process supervisor** connecting `livingworld.exe` to any external host. Outside tests, `lw_ext_host_push_outbound` is only called in `src/plugin/bedrock_script_runtime.goose:306,335`, which itself is never instantiated in `src/server/`.
3. **Python Simulators vs. Real Runtime Adapters**: All five hosts under `tools/hosts/` (`bukkit_bridge/bridge_protocol.py`, `bedrock_plugin_bridge/bedrock_host.py`, `endstone_bridge/endstone_host.py`, `mod_loader_bridge/mod_host.py`, `multi_runtime_bridge/host_harness.py`) are **Python stdlib ABI v1 framing codecs and test harnesses**. No JVM (Bukkit/Paper/Nukkit/Fabric/Forge), PHP (PocketMine-MP), Go (Dragonfly), C++ (LeviLamina), or JS (Bedrock Script API) runtime adapter exists yet.

---

## 2. Milestone Status Table (M0–M10)

| Milestone | Scope (`plan/Master-Prompt.md` §26) | Honest Status (§30) | Verified Code / Artifact Citations | Key Gaps vs. Master-Prompt |
|---|---|---|---|---|
| **M0** | Comprehensive audit & ecosystem matrix | **COMPLETE** | `docs/adr/ADR-extension-architecture.md`, `docs/research/EXTENSION_ECOSYSTEM_MATRIX.md`, `docs/COMPATIBILITY_MATRIX.md`, `src/plugin/AGENTS.md` | Matrix in `docs/COMPATIBILITY_MATRIX.md:14-19` labels M3–M8 "Verified" without separating contract/simulator tests from live runtime compatibility. |
| **M1** | Independent server modes (`java`, `bedrock`, `crossplay`) | **COMPLETE** | `livingworld.goose:61-131` (`--mode`, fail-closed invalid exit), `src/core/config/types.goose:119,233-260`, `src/core/config/parser.goose:238-239`, `src/server/server.goose:159-186`, `tools/difftest/server_mode_smoke.py` | None for core mode isolation; verify cross-edition extension execution in single-edition modes once M2–M5 are wired. |
| **M2** | Universal Extension Core & C99 ABI v1 | **PARTIALLY COMPLETE** | 29 leaf modules in `src/plugin/*.goose` (`types`, `lifecycle`, `manifest`, `discovery`, `event_bus`, `scheduler`, `registry`, `resolver`, `security`, `persistence`, `reload_manager`, `telemetry`, `bridge`, `plugin`), `src/native/lw_ext_bridge.{h,c}`, `src/command/ext_commands.goose`, `src/server/extension_host.goose`, `docs/SDK_REFERENCE.md` | `ext_runtime_init` (`extension_host.goose:262-312`) does not scan disk; `ext_runtime_tick` (`extension_host.goose:342`) is never called from `src/server/`; `lw_ext_bridge.c` lacks OS pipe/socket IPC transport. |
| **M3** | Java plugin interoperability (Bukkit/Spigot/Paper/Purpur/Sponge/Folia) | **IMPLEMENTING (Contracts Only)** | `src/plugin/bukkit_compat.goose` (373 L), `src/plugin/sponge_folia_compat.goose` (321 L), `tools/hosts/bukkit_bridge/bridge_protocol.py` (269 L), `examples/extensions/{bukkit,sponge}_sample_plugin/` | Metadata parsers & Python ABI v1 codec only. No JVM sidecar, no `.jar` classloader, no `JavaPlugin` / Paper / Folia / Sponge API execution. |
| **M4** | Native data-driven content (Java Data Packs, Bedrock Add-Ons, Script API 2.x) | **PARTIALLY COMPATIBLE (In-Process Core, Unwired)** | `src/plugin/datapack_loader.goose` (432 L), `src/plugin/datapack_runtime.goose` (390 L), `src/plugin/bedrock_addon.goose` (474 L), `src/plugin/bedrock_script_runtime.goose` (343 L), `tests/test_datapack_script_pack.goose` | `datapack_runtime` and `bedrock_script_runtime` have **0 call sites** in `src/server/` or `src/command/`. No disk world-pack loading or embedded JS runtime for Bedrock Script API `.js` execution. |
| **M5** | Bedrock plugin interoperability (Nukkit/PNX, PMMP, Dragonfly, Endstone, LeviLamina) | **IMPLEMENTING (Contracts Only)** | `src/plugin/nukkit_compat.goose` (341 L), `src/plugin/pmmp_compat.goose` (408 L), `src/plugin/bedrock_hosts_compat.goose` (590 L), `tools/hosts/bedrock_plugin_bridge/bedrock_host.py` (317 L), `tools/hosts/endstone_bridge/endstone_host.py` (290 L) | Metadata/manifest parsers + Python IPC simulators only. No JVM Nukkit, PHP PMMP `.phar`, Go Dragonfly, Python/C++ Endstone, or LeviLamina native runtime adapters. |
| **M6** | Java mod loader interoperability (Fabric/Quilt, Forge/NeoForge) | **IMPLEMENTING (Contracts Only)** | `src/plugin/fabric_quilt_compat.goose` (495 L), `src/plugin/forge_neoforge_compat.goose` (352 L), `tools/hosts/mod_loader_bridge/mod_host.py` (301 L) | Parses `fabric.mod.json` / `quilt.mod.json` / `mods.toml` and classifies tiers; Python simulator only. No JVM mod loader, Mixin runtime, or server-side mod execution. |
| **M7** | Cross-edition content interoperability & pack translation | **PARTIALLY COMPATIBLE (Planner Only)** | `src/plugin/cross_edition.goose` (254 L), `src/plugin/pack_translator.goose` (414 L), `src/plugin/resource_pack_host.goose` (212 L) | Deterministic translation planner & catalog tested in unit tests, but not wired into live `src/protocol/` pack serving or real `.zip`/`.mcpack` asset conversion. |
| **M8** | Multi-provider coexistence | **PARTIALLY COMPLETE** | `src/plugin/coexistence.goose` (379 L), `src/plugin/resolver.goose` (160 L), `src/server/extension_host.goose:44` (`coexistence` field), `tools/hosts/multi_runtime_bridge/host_harness.py` (295 L) | In-process arbiter and simulated multi-provider harness pass unit tests; not exercised with real concurrent runtime hosts. |
| **M9** | Hardening, security & optimization | **PARTIALLY COMPLETE** | `src/plugin/security.goose` (119 L), `src/plugin/telemetry.goose` (386 L), `src/native/lw_ext_bridge.c`, `docs/SECURITY_EXTENSION_MODEL.md`, `tests/test_security_fault_injection.goose`, `tests/test_parser_fuzz.goose`, `tools/difftest/test_ipc_framing_fuzz.py`, `tests/bench_extension_overhead.goose` | Strong static/unit hardening and zero-overhead-when-disabled invariant; lacks live multi-hour soak testing with active extensions/sidecars. |
| **M10** | Continuous compatibility verification | **COMPLETE (For Current Scope)** | `tools/cli/run_ci.py:92-99`, `tools/difftest/extension_conformance.py`, `tests/c/test_lw_ext_bridge.c`, `examples/extensions/` (12 dirs), `docs/OPERATOR_EXTENSION_GUIDE.md` | Conformance harness (`extension_conformance.py`) tests server-mode listeners and protocol harnesses, not live third-party plugin/mod behavior. |

---

## 3. ABI v1 IPC vs. Native Runtime Adapters Breakdown

| Layer | Current Implementation | What Works Today | What Is Missing for Real Interop |
|---|---|---|---|
| **Goose Leaf Contracts (`src/plugin/`)** | 29 files, zero cross-layer imports, zero-heap fixed-capacity structs | Manifest parsing, capability gating, event bus, scheduler, coexistence arbitration, pack translation planning, telemetry | Live wiring into `src/server/` tick loop, world/player/entity mutation callbacks, and disk discovery |
| **C99 Bridge (`src/native/lw_ext_bridge.{h,c}`)** | Opaque handle table (`LW_EXT_MAX_HOSTS=16`), 64-slot 16 KiB ring buffers, circuit breaker | Thread-safe in-memory frame push/pop & failure cooldown (`tests/c/test_lw_ext_bridge.c` + `src/plugin/bridge.goose`) | OS IPC transport (Windows Named Pipe / POSIX Unix socket / stdio pipe) + child process spawn/supervision |
| **External Sidecars (`tools/hosts/`)** | 5 Python 3 stdlib scripts (`bridge_protocol.py`, `bedrock_host.py`, `endstone_host.py`, `mod_host.py`, `host_harness.py`) | ABI v1 framing encode/decode, envelope validation, simulated lifecycle/event dispatch, self-tests | Real language-runtime adapters (JVM for Paper/Nukkit/Fabric/Forge, PHP for PMMP, Go for Dragonfly, JS for Script API, native C++ for Endstone/LeviLamina) |

---

## 4. Recommended Next Execution Order (To Close M2–M7 Honestly)

1. **Wire M2 Live Server Loop**: Invoke `ext_runtime_tick_global` from the 20 Hz tick loop in `src/server/`, wire `plugin::discovery` in `ext_runtime_init` to scan `cfg.extensions.directory`, and bridge `plugin::EventBus` to live player/block/command events.
2. **Wire M4 Native Engines Live**: Connect `datapack_loader`/`datapack_runtime` to world `datapacks/` (executing `.mcfunction` via `command::dispatch`) and connect `bedrock_addon` + `pack_translator` + `resource_pack_host` to live world/protocol pack serving.
3. **Add OS IPC Transport to `lw_ext_bridge.c`**: Add bounded pipe/socket transport + process supervision so `livingworld.exe` can actually exchange ABI v1 frames with an external sidecar process.
4. **Build First Real External Runtime Adapter (M3 Paper/Bukkit JVM Host)**: Implement a minimal Java sidecar loading a real Paper/Bukkit `.jar` over ABI v1 IPC and executing a real plugin (command + event + world/player mutation) across both Java and Bedrock clients.
5. **Re-baseline `docs/COMPATIBILITY_MATRIX.md`**: Align ecosystem status labels strictly with `plan/Master-Prompt.md` §30 (`IMPLEMENTING` / `PARTIALLY COMPATIBLE` vs. `BINARY COMPATIBLE` / `VERIFIED CROSS-EDITION`).
