# LivingWorld-New Extension Ecosystem Audit & Feasibility Matrix

> **Status**: Milestone 0 Deliverable (Authoritative Baseline)  
> **Date**: 2026-12-04  
> **Scope**: Repository audit, target version/performance baseline, 11-ecosystem host architecture & compatibility matrix, security/isolation model, and M0–M10 roadmap.

---

## 1. Pinned Version, Architecture & Performance Baseline

| Dimension | Pinned Baseline | Verification Source |
| :--- | :--- | :--- |
| **Java Edition Target** | `26.3` ("Wilderness Bound"), Protocol `777`, Data Version `5023`, Data Pack `121.0`, Resource Pack `97.1` | `docs/ARCHITECTURE.md`, `src/core/version.goose` |
| **Bedrock Edition Target** | `26.66` (`1.26.66`), Protocol `2225` (RakNet UDP + NetherNet TCP/WebRTC signaling) | `docs/ARCHITECTURE.md`, `src/core/version.goose` |
| **Core Runtime** | Goose native compiled binary (zero heap allocator, zero GC, fixed-capacity inline arrays/arenas) + C99 FFI sidecar (`src/lw.build`) | `src/lw.build`, `docs/ARCHITECTURE.md` |
| **Module DAG Health** | `402` `.goose` files, `2,190` import edges, `0` cycles; strict layered DAG (`core`/`plugin` → `gameplay` → `world` → `entity` → `command` → `protocol` → `server`) | `tools/cli/check_deps.py` |
| **Tick Performance Baseline** | **0.315 ms MSPT** (20 Hz / 50.0 ms tick budget) | Milestone 0 benchmark baseline |
| **CI Gate Baseline** | **59/59 PASS** (`run_ci.py`, `check_deps.py`, `gen_indexes.py --check`, `wp_status.py --check-ownership`) | Milestone 0 CI baseline |
| **Current Plugin Subsystem** | `src/plugin/plugin.goose` — leaf edition-agnostic event bus with 17 cancellable `EventKind`s (`server.start`..`player.respawn`) and queued `HostAction`s; zero external dynamic loader yet | `src/plugin/plugin.goose` |
| **Server Edition Modes** | Currently starts Java TCP + Bedrock UDP/RakNet + NetherNet + pack HTTP unconditionally; strict `serverMode` (`java` \| `bedrock` \| `crossplay`) isolation scheduled in **M1** | `src/server/server.goose`, `config/config.yml` |

**Core Invariant**: LivingWorld maintains **one authoritative edition-agnostic simulation**. `serverMode` controls only client connectivity and protocol listeners — it must never restrict which extension ecosystems can operate when their behavior maps onto the shared simulation (e.g., Paper plugins running on a Bedrock-only server, or Nukkit/PocketMine plugins serving Java players).

---

## 2. Compatibility Tier Definitions

| Tier | Label | Meaning |
| :--- | :--- | :--- |
| **Tier 1** | **Native First-Class** | Full specification support executed natively in Goose (or deterministic embedded engine) with zero foreign-runtime dependency and full crossplay parity. |
| **Tier 2** | **High-Parity API Shim** | Broad support for standard public plugin APIs (events, commands, world/block/entity/inventory/scheduler/permissions) via an optional supervised IPC sidecar; no private server internals. |
| **Tier 3** | **Server-Side Subset / Adapter** | Verified subset of server-side APIs/registries/content hooks via supervised sidecar or adapter; client-side rendering, bytecode hooks, or edition-private packets explicitly bounded. |
| **Tier 4** | **Research / Non-Portable Boundary** | Upstream architecture depends on proprietary binary symbols, C++ ABI/vtable hooks, or tight engine-internal coupling; only clean-room source-level or high-level API bridging is feasible. |

---

## 3. Master 11-Ecosystem Feature & Feasibility Matrix

| # | Ecosystem | Upstream Language / Runtime | Host Architecture in LivingWorld | Target Tier | Edition-Mode Independence | Honest Technical Boundaries & Non-Goals | Target Milestone |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **1** | **LivingWorld-Native (Goose SDK)** | Goose (native C99 ABI / optional WASM/FFI bindings) | **In-process Native Goose** (compiled modules + stable C-ABI/capability SDK) | **Tier 1** | Full (`java`, `bedrock`, `crossplay`) | Must obey zero-heap/bounded-arena discipline; untrusted third-party binaries require sandboxed IPC or WASM boundary. | **M2** |
| **2** | **Java Data Packs (& Java Resource Packs)** | Declarative JSON (`121.0` / `97.1`), `mcfunction`, NBT/SNBT | **In-process Native Goose** (data-driven loaders, tag/recipe/loot/advancement/predicate evaluators, command function runner) | **Tier 1** | Full (gameplay data packs apply to both editions; resource packs served to Java HTTP and translated where feasible in M7) | Exclusive to Data Pack format `121.0` / Resource Pack `97.1` (Java `26.3`); no legacy pack-format shims; client shader/core-shader overrides remain Java-client-only. | **M4** (M7 cross-edition packs) |
| **3** | **Bedrock Add-ons (Behavior & Resource Packs)** | Declarative JSON, `mcfunction`, Molang subset, custom block/item/entity/loot/spawn/recipe definitions | **In-process Native Goose** (pack registry, manifest/UUID resolver, data-driven component & Molang evaluator) | **Tier 1** | Full (behavior logic runs on shared simulation; Bedrock pack delivery native; Java presentation mapped in M7) | Client-only render controllers, custom client geometry/particles, and unstandardized experimental toggles require client capability negotiation; vanilla Java clients receive mapped fallback assets. | **M4** (M7 cross-edition packs) |
| **4** | **Bedrock Script API (`@minecraft/server`)** | JavaScript / TypeScript (ES modules) | **Optional Supervised IPC Sidecar** (isolated JS runtime e.g. QuickJS/Node worker over versioned IPC; zero JS VM in core binary) | **Tier 2** | Full (events/world/entity/scoreboard/system timers bridge to shared simulation) | Pinned to verified `@minecraft/server` stable module versions; `@minecraft/server-ui` forms require Java dialog/chest-UI translation (M7); `@minecraft/server-net` gated by explicit network capability. | **M4** |
| **5** | **Bukkit / Spigot / Paper / Purpur / Sponge / Folia** | Java (JVM 21+) | **Optional Supervised IPC Sidecar** (`lw-jvm-host` running Paper/Bukkit/Sponge API shim layer communicating via framed IPC with tick-boundary `HostAction` commits) | **Tier 2** (Bukkit/Spigot/Paper) / **Tier 3** (Purpur/Sponge/Folia) | Full (Paper/Bukkit plugins operate in `bedrock`-only and `crossplay` modes via shared simulation) | **Hard boundary**: No `net.minecraft.server` (NMS) reflection, CraftBukkit internal casts, obfuscated bytecode access, or Netty pipeline injection. Folia region-thread scheduling maps onto LivingWorld's deterministic tick/region scheduler contract. Upstream `26.3` API releases must be verified/pinned before claiming version parity. | **M3** |
| **6** | **Fabric / Forge / NeoForge / Quilt** | Java (JVM 21+, Mixin/ASM bytecode transformers) | **Optional Supervised IPC Sidecar** (JVM mod host exposing server-side registry, lifecycle, event, command, and custom-payload networking bridges) | **Tier 3** | Server-side mods work across modes; client-required mods require matching modded Java clients or explicit capability negotiation | **Hard boundary**: Mixins targeting vanilla Minecraft class internals/obfuscated methods cannot run directly against Goose structs. Only API-level server-side mods (Fabric API / NeoForge / Forge / Quilt event, command, registry, and custom-channel hooks) are supported; client-rendering/shader/GUI mods are out of scope for vanilla/Bedrock clients. | **M6** |
| **7** | **Nukkit / Cloudburst Nukkit / PowerNukkitX** | Java (JVM 21+) | **Optional Supervised IPC Sidecar** (shared or dedicated `lw-jvm-host` profile implementing Nukkit/PNX plugin APIs over the Universal Extension Core) | **Tier 2** | Full (Bedrock plugins usable by Java players via shared simulation) | Direct RakNet/Bedrock `DataPacket` injection, LevelDB chunk-internal hooks, and PNX-private reflection are blocked or mapped only where a verified cross-edition equivalent exists. | **M5** |
| **8** | **PocketMine-MP** | PHP 8.x (`.phar` archives) | **Optional Supervised IPC Sidecar** (`lw-php-host` running PocketMine API shim + `.phar` loader over IPC) | **Tier 2** | Full (public world/player/event/command/form APIs map to shared simulation) | Direct RakLib/Bedrock protocol packet manipulation, custom `AsyncTask` thread-shared memory hacks, and PMMP internal chunk-serializer overrides are unsupported; UI Forms require Java translation (M7). | **M5** |
| **9** | **Dragonfly** | Go (compiled library/module ecosystem) | **Optional Supervised IPC Sidecar** (`lw-go-host` bridge binary exposing Dragonfly-compatible handler/world/player adapter interfaces over IPC) | **Tier 3** | Full (simulation-level handlers work across editions) | Dragonfly is a Go library rather than a dynamic plugin loader, so extensions require compilation into the Go sidecar host; direct `gophertunnel`/RakNet session hooks are not exposed. | **M5** |
| **10** | **Endstone** | Python 3.x & C++ (ABI plugin interface) | **Optional Supervised IPC Sidecar** (`lw-python-host` for Python plugins + optional isolated C++ shim worker for Endstone C++ API) | **Tier 2** (Python) / **Tier 3** (C++ API) | Full (Endstone's Bukkit-inspired API maps cleanly to Universal Extension Core) | Endstone plugins relying on raw BDS memory pointers or undocumented BDS symbols are rejected; only clean Endstone API calls (events, commands, permissions, actors, blocks, forms, scheduler) are bridged. | **M5** |
| **11** | **LeviLamina** | C++ (Windows/Linux BDS binary hook framework) | **Research / Separate Isolation Investigation** (clean-room C++ high-level API adapter sidecar only; never in-process) | **Tier 4** | N/A for binary hooks; clean-room API subset only if feasible | **Hard boundary**: LeviLamina hooks private Bedrock Dedicated Server (BDS) C++ symbols, vtables, and memory layouts (`PreLoader`/symbol patching). LivingWorld is a Goose server, not BDS — binary-level ABI compatibility with BDS-hooking LeviLamina mods is technically impossible without embedding BDS (prohibited). Only source-level/high-level API bridging is evaluated in M5. | **M5** (research gate) |

---

## 4. Host Architecture: Core vs. Supervised IPC Sidecars

```text
┌──────────────────────────────────────────────────────────────────────┐
│                   LivingWorld Core (Goose Native)                    │
│  Single Authoritative 20 Hz Simulation (0.315 ms baseline MSPT)      │
│  ┌─────────────────────┐  ┌────────────────────┐  ┌───────────────┐  │
│  │ Universal Extension │  │ Native Loaders     │  │ Protocol Wire │  │
│  │ Core (M2)           │  │ • Native Goose SDK │  │ Adapters (M1) │  │
│  │ • Lifecycle & Deps  │  │ • Java Data Packs  │  │ • Java 777    │  │
│  │ • Event Bus & Caps  │  │ • Bedrock Add-ons  │  │ • Bedrock 2225│  │
│  │ • Deterministic     │  │ • Resource Packs   │  │ (Independent  │  │
│  │   HostAction Queue  │  │                    │  │  serverMode)  │  │
│  └──────────┬──────────┘  └────────────────────┘  └───────────────┘  │
└─────────────┼────────────────────────────────────────────────────────┘
              │ Versioned Framed IPC (bounded queues, tick-budgeted,
              │ watchdog-supervised; disabled with 0 overhead if unused)
   ┌──────────┼──────────────┬──────────────┬──────────────┐
   ▼          ▼              ▼              ▼              ▼
[JVM Host] [JS Host]    [PHP Host]    [Python Host]   [Go/C++ Host]
Paper/Spigot Script API  PocketMine   Endstone (Py)   Dragonfly /
Nukkit/PNX   @mc/server  (.phar)                      Endstone C++
Fabric/NeoF
```

**Design Rules**:
1. **Zero Idle Overhead**: Sidecars are strictly opt-in; if no extensions require a given runtime, that sidecar is never spawned, preserving the `0.315 ms` native MSPT baseline.
2. **Tick-Boundary Determinism**: Sidecars never mutate Goose world/entity memory directly. Events are dispatched as immutable snapshots; mutations return as typed, validated `HostAction` batches applied deterministically on the simulation tick thread.
3. **Zero Core Language Contamination**: JVM, PHP, Python, JS, and Go runtimes stay strictly outside the Goose binary and `src/core`–`src/server` DAG.

---

## 5. Security & Isolation Model

- **Process & Memory Isolation**: All third-party foreign runtimes (JVM, JS, PHP, Python, Go, C++) execute in separate OS processes supervised by LivingWorld. A sidecar crash, OOM, or infinite loop cannot corrupt Goose data stacks or take down the core server.
- **Capability-Based Manifests**: Every extension declares required capabilities (`world.read`, `world.write`, `entity.spawn`, `command.register`, `player.kick`, `storage.scoped`, `net.outbound`). Unrequested capabilities are denied by default at the Universal Extension Core boundary.
- **Filesystem & Network Jailing**: Extension config/data storage is jailed to `plugins/<extension_id>/` (canonical path validation rejecting traversal). Outbound sockets/HTTP are disabled by default unless explicitly granted in server config.
- **Bounded Resource & Tick Budgets**:
  - Per-tick IPC dispatch time budget + bounded queue depths prevent slow plugins from stalling the 50 ms tick loop.
  - Per-sidecar memory caps, heartbeat watchdogs, and exponential-backoff restart limits quarantine misbehaving extensions.
- **Trust Boundary Enforcement**: Every `HostAction` coming over IPC is validated identically to untrusted network input (bounds checks on coordinates, block/item registry IDs, permission levels, and string lengths) before touching authoritative world state.

---

## 6. Phased Milestone Execution Map (M0–M10)

| Milestone | Focus | Target Ecosystems / Subsystems | Primary Verification Gate |
| :--- | :--- | :--- | :--- |
| **M0** | **Comprehensive Audit & Baselines** | Repo audit, this matrix (`EXTENSION_ECOSYSTEM_MATRIX.md`), MSPT (`0.315 ms`) & CI (`59/59`) baselines | Matrix complete, baselines recorded, CI green |
| **M1** | **Independent Server Modes** | `serverMode` (`java` \| `bedrock` \| `crossplay`), `--mode` CLI, env overrides, listener/loop/TUI isolation | Port-binding & lifecycle tests for all 3 modes; zero regressions |
| **M2** | **Universal Extension Core** | Lifecycle, dependency resolver, capability security model, deterministic scheduler/event bus, IPC protocol, LivingWorld-Native Goose SDK | Core unit + IPC fault/watchdog tests; zero idle MSPT regression |
| **M3** | **Java Plugin Interoperability** | Bukkit, Spigot, Paper (Tier 2); progressive Purpur, Sponge, Folia contracts (Tier 3) | Conformance suite running representative Java plugins in `java`, `bedrock`, and `crossplay` modes |
| **M4** | **Native Data-Driven Content** | Java Data Packs (`121.0`), Bedrock Behavior/Resource Packs & Add-ons (Tier 1), Bedrock Script API (`@minecraft/server`, Tier 2) | Deterministic pack/function/loot/recipe/script conformance tests |
| **M5** | **Bedrock Plugin Interoperability** | Nukkit/PNX, PocketMine-MP, Endstone (Tier 2), Dragonfly (Tier 3); LeviLamina feasibility gate (Tier 4) | Cross-edition conformance tests for Bedrock plugins + written LeviLamina boundary report |
| **M6** | **Java Mod Loader Interoperability** | Fabric, Forge, NeoForge, Quilt server-side APIs, custom registries, and custom payload channels (Tier 3) | Server-side mod harness & capability negotiation tests |
| **M7** | **Cross-Edition Content Interoperability** | Custom block/item/entity mapping, resource pack translation (`97.1` ↔ Bedrock), UI Form ↔ Java dialog translation, client capability negotiation | Dual-client (Java `26.3` + Bedrock `26.66`) cross-edition parity tests |
| **M8** | **Multi-Provider Coexistence** | Mixed ecosystems running simultaneously (e.g., Paper + Nukkit + Data Pack + Add-on): registry ownership, event priority/ordering, scheduler fairness | Multi-provider conflict & determinism integration suite |
| **M9** | **Hardening & Optimization** | Security audit, IPC fault injection, memory/FD leak testing, soak testing, MSPT/latency profiling | Soak test pass, zero leaks, MSPT within budget |
| **M10** | **Continuous Compatibility Verification** | Automated ecosystem conformance suites in CI, versioned compatibility matrix maintenance | Full CI matrix green on every PR/release |
