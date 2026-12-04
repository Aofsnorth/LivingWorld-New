# LivingWorld Native Extension SDK v1 & ABI v1 Reference

This document specifies the stable v1 contract for LivingWorld native extensions (`src/plugin/*`) and supervised out-of-process runtime sidecars (`src/native/lw_ext_bridge.h`). All core extension subsystems are zero-heap, fixed-capacity, and zero-overhead when `extensions.enabled: false`.

---

## 1. `extension.yml` Manifest Schema

Parsed by `plugin::parse_extension_manifest_kv` and validated by `plugin::validate_manifest` (`src/plugin/manifest.goose`).

```yaml
id: "demo.economy"          # Required; [a-z0-9][a-z0-9._-]{0,62}, no ".." or "/"
name: "Demo Economy"        # Required; display name (<= 64 bytes)
version: "1.2.0"            # Required; version string (<= 32 bytes)
apiVersion: "1.0"           # Optional; target SDK API version (<= 32 bytes)
provider: native            # ProviderKind name (default: native)
capabilities: [commands, events, scheduler]
depends:                    # Hard dependencies (max 16 combined with softDepends)
  - core.storage
softDepends: [opt.metrics]  # Optional dependencies (missing does not fail resolve)
conflicts: [legacy.economy] # Conflicting extension IDs (max 8)
```

Validation invariants (`is_valid_ext_id`, `validate_manifest`):
- `id` must be 1–63 ASCII bytes, start with lowercase alphanumeric `[a-z0-9]`, contain only `[a-z0-9._-]`, and never contain `..` or path separators.
- Self-dependencies (`dep.id == manifest.id`) and empty `name`/`version` are rejected.

---

## 2. `ProviderKind` (11 Supported Ecosystems)

Defined in `src/plugin/types.goose`. Filename auto-detection runs via `plugin::detect_provider_from_filename`.

| Constant | Value | Name | Auto-Detected Descriptor |
|---|---|---|---|
| `PROVIDER_NATIVE` | `0` | `native` | `extension.yml` |
| `PROVIDER_BUKKIT` | `1` | `bukkit` | `plugin.yml`, `paper-plugin.yml` |
| `PROVIDER_FABRIC` | `2` | `fabric` | `fabric.mod.json` |
| `PROVIDER_FORGE` | `3` | `forge` | `mods.toml`, `neoforge.mods.toml` |
| `PROVIDER_NUKKIT` | `4` | `nukkit` | Nukkit `plugin.yml` (host-tagged) |
| `PROVIDER_POCKETMINE` | `5` | `pocketmine` | PocketMine-MP `plugin.yml` (host-tagged) |
| `PROVIDER_DRAGONFLY` | `6` | `dragonfly` | Dragonfly Go host manifest |
| `PROVIDER_ENDSTONE` | `7` | `endstone` | Endstone Python/C++ host manifest |
| `PROVIDER_LEVILAMINA` | `8` | `levilamina` | LeviLamina `manifest.json` |
| `PROVIDER_BEDROCK_ADDON` | `9` | `bedrock_addon` | Bedrock BP/RP `manifest.json` |
| `PROVIDER_JAVA_DATAPACK` | `10` | `java_datapack` | Java `pack.mcmeta` |
| `PROVIDER_UNKNOWN` | `255` | `unknown` | Unrecognized file |

---

## 3. `CapabilityMask`

Bitmask flags in `src/plugin/types.goose` (`has_capability(mask, cap)` checks `(mask & cap) == cap`):

| Bit | Constant | Value | Default Policy |
|---|---|---|---|
| 0 | `CAP_COMMANDS` | `1` | Granted (`SEC_DEFAULT_CAPS`) |
| 1 | `CAP_EVENTS` | `2` | Granted (`SEC_DEFAULT_CAPS`) |
| 2 | `CAP_WORLD_READ` | `4` | Granted (`SEC_DEFAULT_CAPS`) |
| 3 | `CAP_WORLD_WRITE` | `8` | Explicit opt-in |
| 4 | `CAP_ENTITIES` | `16` | Explicit opt-in |
| 5 | `CAP_INVENTORY` | `32` | Explicit opt-in |
| 6 | `CAP_PACKETS` | `64` | Explicit opt-in |
| 7 | `CAP_CUSTOM_CONTENT` | `128` | Explicit opt-in |
| 8 | `CAP_FILESYSTEM` | `256` | Explicit opt-in (jailed to relative paths) |
| 9 | `CAP_NETWORK` | `512` | Denied unless `SecurityPolicy.allow_network` |
| 10 | `CAP_SCHEDULER` | `1024` | Granted (`SEC_DEFAULT_CAPS`) |
| — | `CAP_ALL_MASK` | `2047` | Mask of all valid capability bits |

---

## 4. Lifecycle State Machine & Dependency Resolution

Managed by `ExtensionManager` (`src/plugin/lifecycle.goose`) and `resolve_load_order` (`src/plugin/resolver.goose`, max 64 extensions):

```text
DISCOVERED (0) -> VALIDATED (1) -> RESOLVED (2) -> LOADED (3) -> ENABLED (4)
                                                      ^              |
                                                      |         disable_extension
                                                      |              v
  UNLOADED (7) <--- unload_extension (reverse order) -+------- DISABLED (5)
  FAILED (6)   <--- validation/resolve failure or fault_count >= fault_threshold
```

- **Resolution**: `resolve_load_order` computes a deterministic topological order (dependencies before dependents), sets `has_cycle = true` on dependency cycles, and records `missing_dep_idx` on missing hard dependencies. Missing `optional` (`softDepends`) entries do not fail resolution.
- **Fault Quarantine**: `record_fault(mgr, idx, err)` increments the extension's fault counter; reaching `fault_threshold` transitions it to `EXT_STATE_FAILED` and revokes active dispatch.
- **Shutdown**: `unload_all_reverse(mgr)` unloads extensions in strict reverse topological order.

---

## 5. `ExtScheduler` (Tick-Synchronized Tasks)

Defined in `src/plugin/scheduler.goose`. All extension tasks run deterministically on the server tick loop:
- `schedule_delayed(sched, owner_idx, current_tick, delay_ticks, tag) -> u32`
- `schedule_repeating(sched, owner_idx, current_tick, delay_ticks, period_ticks, tag) -> u32`
- `poll_due_tasks(sched, current_tick, out_tags, out_owners) -> u16` — enforces `max_per_tick` (default `32`) to protect server MSPT.
- `cancel_task(sched, task_id) -> bool` and `cancel_by_owner(sched, owner_idx) -> u32` (called on disable/unload).

---

## 6. `ContentRegistry` (Namespaced Content)

Defined in `src/plugin/registry.goose` (fixed capacity `MAX_CONTENT_ENTRIES = 256`).
- **Kinds**: `CONTENT_BLOCK (0)`, `CONTENT_ITEM (1)`, `CONTENT_ENTITY (2)`, `CONTENT_RECIPE (3)`, `CONTENT_LOOT_TABLE (4)`, `CONTENT_COMMAND (5)`, `CONTENT_CHANNEL (6)`.
- **API**: `register_content(reg, owner_idx, kind, ns, key) -> i32`, `find_content(reg, kind, ns, key) -> i32`, `unregister_by_owner(reg, owner_idx) -> u32`, `active_content_count(reg) -> u32`.
- **Invariants**: Rejects `"minecraft"` namespace (`REG_ERR_RESERVED_NAMESPACE = -2`) unless `allow_minecraft_override == true`; rejects duplicate `(kind, ns, key)` (`REG_ERR_DUPLICATE = -3`); returns `REG_ERR_INVALID_ARG = -1` or `REG_ERR_FULL = -4` on invalid/full inputs.

---

## 7. `SecurityPolicy` & Fail-Closed Guards

Defined in `src/plugin/security.goose`:
- `default_security_policy()`: `allow_network = false`, `allow_native_ffi = false`, `require_signed = false`, `max_actions_per_tick = 64`, `default_caps = SEC_DEFAULT_CAPS (1031)`.
- `policy_allows_cap(pol, granted, req)`: denies unknown bits (`req & ~2047`), denies `SEC_CAP_NETWORK` when `!pol.allow_network`, and requires `(granted & req) == req`.
- `is_safe_rel_path(path)`: rejects empty strings, leading `/` or `\`, any `..`, `\`, `:`, NUL, or control bytes `< 32`.
- `is_valid_sha256_hex(h)`: validates 64-character ASCII hex digests.
- `check_tick_action_budget(pol, count)`: enforces `count < pol.max_actions_per_tick`.
- Audited variants (`*_audited`) increment `SecurityAudit` counters (`denied_caps`, `denied_paths`, `budget_throttled`).

---

## 8. C99 `lw_ext_bridge` ABI v1 (`src/native/lw_ext_bridge.h`)

Opaque generation-tagged `int32_t` handle bridge for out-of-process sidecar hosts (JVM, PHP, Python, Go, C++, JS).

### Constants & Framing
- `LW_EXT_ABI_VERSION = 1`, `LW_EXT_MAX_HOSTS = 16`, `LW_EXT_RING_CAP = 64`
- `LW_EXT_FRAME_HEADER_BYTES = 4` (`<I` little-endian byte length) + compact UTF-8 JSON envelope (`<= LW_EXT_MAX_FRAME_BYTES = 16384`).
- Envelope keys: `{"abi":1,"type":"...","seq":<int>,"provider":"...","body":{...}}` where `type` is one of `hello`, `discover`, `lifecycle`, `event_dispatch`, `event_result`, `host_action`, `heartbeat`.
- Circuit breaker: `LW_EXT_CIRCUIT_FAIL_THRESHOLD = 3` consecutive faults opens the circuit (`LW_EXT_STATE_CIRCUIT_OPEN = 3`); auto-recovers to `LW_EXT_STATE_READY = 2` after `LW_EXT_CIRCUIT_COOLDOWN_MS = 30000`.

### Host States & Error Codes
- States (`lw_ext_host_state_t`): `STOPPED (0)`, `STARTING (1)`, `READY (2)`, `CIRCUIT_OPEN (3)`.
- Errors: `OK (0)`, `INVALID_ARG (-1)`, `INVALID_HANDLE (-2)`, `HOST_TABLE_FULL (-3)`, `OUT_OF_MEMORY (-4)`, `RING_FULL (-5)`, `RING_EMPTY (-6)`, `FRAME_TOO_LARGE (-7)`, `BUFFER_TOO_SMALL (-8)`, `CIRCUIT_OPEN (-9)`.

### C99 Exported Symbols
- `uint32_t lw_ext_abi_version(void)`
- `int32_t lw_ext_host_create(uint8_t provider_kind)` / `lw_ext_host_destroy(int32_t handle)`
- `int32_t lw_ext_host_push_outbound(int32_t handle, const uint8_t *data, uint32_t len)`
- `int32_t lw_ext_host_pop_outbound(int32_t handle, uint8_t *out_buf, uint32_t out_cap, uint32_t *out_len)`
- `int32_t lw_ext_host_push_inbound(...)` / `lw_ext_host_pop_inbound(...)`
- `int32_t lw_ext_host_record_failure(int32_t handle, uint64_t now_ms)` / `lw_ext_host_record_success(int32_t handle)`
- `int32_t lw_ext_host_is_healthy(int32_t handle, uint64_t now_ms)`
- `int32_t lw_ext_host_set_state(int32_t handle, uint8_t state)` / `lw_ext_host_get_state(int32_t handle)`

---

## 9. Cross-Edition Guidelines

1. **Single Authoritative Simulation**: Extensions mutate gameplay state through canonical server APIs and events—never fork gameplay logic by Java vs. Bedrock client edition.
2. **Server Mode Compatibility**: Respect `config.serverMode` (`crossplay`, `java`, `bedrock`); gate edition-specific packet/pack hooks when an edition is disabled, and keep `extensions.enabled: false` zero-overhead.
3. **Command Disambiguation**: Register canonical `namespace:command` keys; when multiple providers claim the same bare command, deterministic priority resolves the bare alias while `provider:command` always routes unambiguously.
4. **Fault Isolation**: Keep sidecar handlers non-blocking and idempotent; 3 consecutive host faults trip the per-host circuit breaker without impacting other providers or the main tick loop.
