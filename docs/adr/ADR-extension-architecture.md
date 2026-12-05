# ADR: Hexagonal Universal Extension Architecture

- **Status:** Accepted / In Implementation (M0–M10 Universal Extension Architecture)
- **Date:** `2026-12-04`
- **Enforced By:** `tools/cli/check_deps.py`, `tools/codegen/gen_indexes.py`, `tools/difftest/extension_conformance.py`

## Context & Problem
LivingWorld runs a single deterministic Goose simulation serving Java Edition 26.3 (Protocol 777) and Bedrock Edition 26.66 (Protocol 2225) simultaneously (`ADR-0002`), governed by a strict layered acyclic module DAG (`ADR-0001`).

Server operators require extensibility spanning both first-party Minecraft content formats (Java Data Packs and Bedrock Add-ons) and third-party server plugin ecosystems (JVM/Paper/Spigot/Fabric, PocketMine PHP, Dragonfly Go, Endstone Python/C++). Ad-hoc plugin hooks or embedded foreign language runtimes risk breaking the acyclic DAG, introducing GC/FFI pauses into the 20 TPS tick loop, leaking edition-specific types into domain simulation, and inflating memory/CPU overhead even for vanilla-only deployments.

## Options Considered
1. **Embed foreign language VMs in-process (JNI/JVM, CPython, PHP ZTS)**: Low call latency, but destroys single-binary portability, introduces unsafe C/FFI memory hazards and GC stalls into the deterministic tick loop, and violates edition/layer isolation.
2. **Protocol-proxy-only extensibility**: Preserves core isolation, but cannot inspect or mutate authoritative world/entity/gameplay state or execute native Java Data Packs and Bedrock Add-ons.
3. **Hexagonal Universal Extension Core with Native Data-Driven Engines + Optional Supervised IPC Sidecars (Selected)**: Defines a clean ports-and-adapters boundary in `src/plugin/`, executes data-driven vanilla packs natively in Goose, delegates foreign-language runtimes to supervised out-of-process IPC sidecars, decouples `serverMode` from extension providers, and enforces default-off zero overhead with capability-based security.

## Decision & Justification

### 1. Hexagonal Universal Extension Core
All extension integration passes through a Hexagonal (Ports & Adapters) core under `src/plugin/`:
- **Inbound & Outbound Ports**: Typed, edition-neutral contracts for lifecycle, tick hooks, commands, player/entity/world events, inventory mutations, and custom registries.
- **Adapters**: Native pack engines and IPC sidecar bridges implement these ports without exposing foreign plugin APIs or protocol-specific packet structs to `world/`, `gameplay/`, `entity/`, or `protocol/`.

### 2. Hard DAG Preservation (`src/plugin/` Zero-Cross-Layer-Import Leaf Layer)
`src/plugin/` is strictly a **zero-cross-layer-import leaf layer** in the module dependency graph enforced by `tools/cli/check_deps.py` (see [`ADR-0001-layered-acyclic-dag.md`](ADR-0001-layered-acyclic-dag.md) and [`docs/standards/02-architecture-and-code-design.md`](../standards/02-architecture-and-code-design.md) §8):

```mermaid
graph TD
    core[src/core - Leaf] --> gameplay[src/gameplay]
    gameplay --> world[src/world]
    world --> entity[src/entity]
    entity --> command[src/command]
    plugin[src/plugin - Zero-Cross-Layer Leaf] --> command
    plugin --> protocol[src/protocol]
    plugin --> server[src/server]
    command --> protocol
    protocol --> server
    server --> main[livingworld.goose]
```

- `src/plugin/*` has **zero cross-layer internal imports** (`"plugin": frozenset()` in `tools/cli/check_deps.py`): modules in `src/plugin/` MAY import only `std` and intra-layer `plugin.*` modules.
- `src/core/`, `src/gameplay/`, `src/world/`, and `src/entity/` MUST NOT import `src/plugin/`.
- `src/command/*` is permitted to import `{core, plugin, gameplay, world, entity}` (specifically `src/command/ext_commands.goose` imports `plugin.{types,lifecycle,telemetry}` for read-only `/extensions` inspection).
- `src/protocol/*` (`{core, plugin, gameplay, world, entity, command}`) and `src/server/*` (all preceding layers, plus `livingworld.goose` bootstrap) MAY import `src/plugin/` to wire extension hooks into the runtime loop.
- Enforced automatically on every change via `python tools/cli/check_deps.py` (`0` violations, `0` cycles) and `python tools/codegen/gen_indexes.py --check`.

### 3. Decoupled `serverMode` vs. `extensions.providers.*`
Network listener topology and extension provider activation are orthogonal configuration axes:
- **`serverMode`** (`java` | `bedrock` | `crossplay`, overridable via `--mode` or env): Strictly governs which protocol listeners bind and accept traffic:
  - `java`: Java TCP listener active; Bedrock UDP/NetherNet listeners disabled.
  - `bedrock`: Bedrock UDP/NetherNet listeners active; Java TCP listener disabled.
  - `crossplay`: Both Java TCP and Bedrock UDP/NetherNet listeners active.
- **`extensions.providers.*`**: Independently enables or disables individual extension providers (`datapacks`, `bedrockAddons`, `jvm`, `php`, `go`, `python`, `cpp`). A `java`-only server may run native data packs or a Python/Go sidecar; a `crossplay` server may run with all extension providers disabled.

### 4. Native Goose Data-Driven Engines vs. Optional Supervised IPC Sidecar Hosts
| Axis | Native Goose Data-Driven Engines | Optional Supervised IPC Sidecar Hosts |
|---|---|---|
| **Targets** | Java Data Packs (functions, tags, recipes, loot tables, predicates, advancements), Bedrock Add-ons (behavior packs, loot/recipes/entity definitions) | JVM (Paper/Spigot/Fabric), PHP (PocketMine), Go (Dragonfly), Python / C++ (Endstone) |
| **Execution** | In-process pure Goose inside the deterministic simulation tick | Out-of-process child processes over versioned framed local IPC (stdio / loopback / UDS) |
| **Determinism & Latency** | Sub-microsecond dispatch; preserves deterministic tick/RNG invariants | Bounded per-tick IPC budget; asynchronous or time-capped synchronous hooks |
| **Fault Isolation** | Validated schema/parser bounds; no unsafe FFI | OS process boundary; supervisor heartbeat, crash containment, and bounded restart policy |

### 5. Zero-Overhead Default-Off Design
- All `extensions.providers.*` entries default to `enabled: false`.
- When no providers are active, the extension dispatcher short-circuits on a single boolean/bitmask guard in `src/server/` with:
  - Zero heap allocations per tick.
  - Zero IPC sockets, pipes, or child processes spawned.
  - Zero measurable regression against baseline 20 TPS tick budgets.

### 6. Capability Security Model
- **Default-Deny Manifests**: Every native pack with privileged hooks and every IPC sidecar must declare required capabilities (e.g., `world.read`, `world.write`, `entity.spawn`, `player.moderate`, `command.register`, `fs.scoped`, `net.egress`).
- **Port-Level Enforcement**: The Hexagonal core validates capability bits at every port invocation before mutating domain state; unauthorized calls fail closed with structured audit logs.
- **Operator Policy & Resource Caps**: Operators can grant, narrow, or revoke capabilities per provider in `config/config.yml`. Supervised sidecars enforce frame size limits, per-tick call quotas, timeouts, and scoped working directories so a faulty or untrusted plugin cannot crash or starve the server.

## Consequences & Performance Implications
- **Positive**: Preserves `ADR-0001` DAG integrity and `ADR-0002` single-simulation parity; keeps the native Goose binary small and FFI-safe; isolates foreign-language crashes out of process; guarantees zero cost when extensions are off.
- **Trade-offs**: Foreign-language plugins pay local IPC serialization latency for fine-grained per-block/per-tick hooks; high-frequency bulk operations should prefer batched port RPCs or native data-driven packs.
- **Performance**: Default-off path adds a single predicted branch per hook point; active IPC sidecars are bounded by explicit tick-budget deadlines.

## Verification Status
- **DAG & Index Guardrails**: Verified via `python tools/cli/check_deps.py` and `python tools/codegen/gen_indexes.py --check`.
- **Mode & Listener Isolation Conformance**: Verified via `python tools/difftest/extension_conformance.py --lw-bin <path> --mode <java|bedrock|crossplay|all> --out-json <report.json>`.
