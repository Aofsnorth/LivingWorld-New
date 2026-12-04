# LivingWorld Extension Security Model

- **Status:** Active Specification (M2 / M9 Universal Extension Core)
- **Implementation Anchor:** `src/plugin/security.goose`, `src/plugin/types.goose`, `src/plugin/bridge.goose`
- **Architecture Reference:** `docs/adr/ADR-extension-architecture.md`

## 1. Fail-Closed Security Posture
LivingWorld enforces a **default-off, fail-closed** security model for all native data-driven packs and third-party extension providers:
- **Default-Off Activation**: Every `extensions.providers.*` entry defaults to `enabled: false`. When disabled, zero hooks dispatch, zero sidecars spawn, and zero heap allocations occur.
- **Least-Privilege Capability Bitmask** (`src/plugin/security.goose`):
  - `SecurityPolicy` defaults to `allow_network = false`, `allow_native_ffi = false`, `max_actions_per_tick = 64` (`SEC_DEFAULT_MAX_ACTIONS_PER_TICK`), and `default_caps = SEC_CAP_COMMANDS | SEC_CAP_EVENTS | SEC_CAP_WORLD_READ | SEC_CAP_SCHEDULER`.
  - `policy_allows_cap(pol, granted, req)` denies any unknown bit outside `SEC_CAP_ALL_MASK` (`2047`), denies `SEC_CAP_NETWORK` whenever `!pol.allow_network`, and requires `(granted & req) == req`.
  - Audited checks (`policy_check_cap_audited`) increment `SecurityAudit.denied_caps` on every denial.
- **Zero-Heap Value Types & Hard DAG Isolation**: Policy and audit structs use fixed-size inline storage with zero external `src/` imports, preventing untrusted extension state from introducing memory-safety or circular-dependency hazards.

## 2. Threat Boundaries

```mermaid
graph TD
    clients[Untrusted Clients: Java TCP / Bedrock UDP & NetherNet] --> proto[src/protocol: Strict Packet & Auth Validation]
    packs[Native Packs: Java Data Packs & Bedrock Add-ons] --> parsers[src/plugin: Bounded Schema & Path Guards]
    sidecars[Foreign Plugins: JVM / PHP / Go / Python / C++] --> ipc[OS Process Boundary: Framed Local IPC Bridge]
    ipc --> port[src/plugin: Capability Gate, Circuit Breaker & 2ms SLA]
    parsers --> port
    port --> server[src/server: Authoritative 20 TPS Simulation]
    proto --> server
```

1. **Client-to-Protocol Boundary**: All inbound Java/Bedrock packets are validated before any extension event is emitted; extensions never receive raw unvalidated memory pointers.
2. **Native Pack Boundary**: Java Data Packs and Bedrock Add-ons run in-process in pure Goose with fixed-capacity parsers, strict length caps, and zero arbitrary code/FFI execution.
3. **Sidecar Process Boundary**: Foreign-language runtimes (Bukkit/Spigot/Paper, Fabric/Quilt, Forge/NeoForge, Nukkit, PocketMine-MP, Dragonfly, Endstone, LeviLamina) execute out-of-process over versioned framed local IPC.
4. **Hexagonal Port Boundary**: Every state mutation from an extension passes through `src/plugin/` port checks (capability bitmask, relative path validation, and tick budget) before touching authoritative world/entity/player state.

## 3. SHA-256 Supply-Chain Verification
- Extension manifests and lockfiles support 64-character hexadecimal SHA-256 digests validated by `is_valid_sha256_hex(h)` (`src/plugin/security.goose`).
- When `SecurityPolicy.require_signed` (or operator digest pinning) is enabled, artifacts (`.jar`, `.phar`, `.zip`, `.mcpack`, or sidecar executables) must pass digest verification before transitioning from `EXT_STATE_DISCOVERED` to `EXT_STATE_VALIDATED` / `EXT_STATE_LOADED`.
- Any malformed digest, missing checksum, or hash mismatch fails closed into `EXT_STATE_FAILED` with an audit log entry.

## 4. Path-Traversal Prevention
- Every filesystem path supplied by a pack, manifest, or sidecar is validated via `is_safe_rel_path(path)` / `check_safe_rel_path_audited(path, audit)` before resolution against the extension's scoped data directory.
- Rejected inputs (fail-closed, incrementing `SecurityAudit.denied_paths`):
  - Empty paths
  - Absolute or root-anchored paths (leading `/` or `\`)
  - Parent directory traversal (`..` anywhere in the path)
  - Windows drive/stream separators (`:`), backslashes (`\`), NUL bytes (`0x00`), and ASCII control characters (`< 32`)
- Extensions are strictly confined to their own scoped working/data roots and cannot read or overwrite server secrets (`config/nethernet_key.bin`, `config/ops.txt`, or host files).

## 5. Sidecar Process Isolation
- **No In-Process Foreign VMs**: JVM, PHP, Go, Python, and C++ runtimes never link into `livingworld.exe` (`allow_native_ffi = false` by default).
- **OS Containment**: Sidecar hosts launch as non-privileged child processes with scoped working directories, bounded IPC frame sizes, and explicit read/write timeouts.
- **Crash Isolation**: A segfault, OOM kill, GC pause, or infinite loop inside a sidecar terminates or times out only that child process without corrupting Goose simulation memory or dropping connected players.

## 6. 3-Failure / 30s Circuit Breaker
- Each extension record tracks `fault_count` and `last_error` (`ExtensionRecord` in `src/plugin/types.goose`).
- **Trip Condition**: **3 faults within a 30-second sliding window** (unhandled IPC errors, heartbeat timeouts, protocol violations, or sidecar crashes) trip the circuit breaker.
- **Quarantine Action**: The offending extension or sidecar transitions immediately to `EXT_STATE_FAILED` / `EXT_STATE_DISABLED`, stopping event dispatch and suppressing restart storms until operator reset (`/extensions`) or cooldown expiry.

## 7. 2ms Tick-Budget SLA & Action-Budget Guard
- At 20 TPS (50 ms total tick period), extension hook dispatch is governed by a strict **2 ms per-tick SLA** so authoritative simulation, worldgen, lighting, and network I/O retain ≥48 ms of headroom.
- Per-tick host mutations are additionally bounded by `check_tick_action_budget` / `check_tick_action_budget_audited` (default `64` actions/tick per extension; excess calls fail closed and increment `SecurityAudit.budget_throttled`).
- Sidecar synchronous calls that exceed the remaining tick budget are aborted/deferred rather than stalling the main simulation loop.

## 8. Auditability & Verification
- **Runtime Telemetry**: `SecurityAudit` counters (`denied_caps`, `denied_paths`, `budget_throttled`) and extension health states are inspectable by operators via `/extensions`.
- **Automated Checks**:
  - `python tools/cli/check_deps.py` — enforces leaf-package Hard DAG isolation for `src/plugin/`.
  - `tests/test_extension_core.goose` — unit-tests capability gates, path traversal rejection, SHA-256 validation, and action budgets.
  - `tools/difftest/extension_conformance.py` — verifies isolated server-mode listener boundaries and clean lifecycle exit codes.
