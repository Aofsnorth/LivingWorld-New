# LivingWorld Operator Extension & Server Mode Guide

This guide covers day-2 operations for LivingWorld's server modes (`java`, `bedrock`, `crossplay`), safe enablement of the Universal Extension Runtime, `/extensions` admin inspection commands, out-of-process sidecar bridges, and fault/budget diagnostics.

For extension manifest schemas and ABI v1 internals, see [`docs/SDK_REFERENCE.md`](SDK_REFERENCE.md).

---

## 1. Choosing `--mode` and Environment Overrides

LivingWorld supports three runtime server modes configured via `serverMode` in `config/config.yml`:

| Mode | Listeners Started | Best For |
|---|---|---|
| `crossplay` *(default)* | Java TCP (`java.port`, default `25565`) + Bedrock RakNet (`bedrock.port`, default `19132`) | Mixed Java + Bedrock servers |
| `java` | Java TCP only (Bedrock listener skipped) | Java-only deployments (`bukkit`, `fabric`, `forge`, `javaDataPacks`) |
| `bedrock` | Bedrock RakNet only (Java listener skipped) | Bedrock-only deployments (`endstone`, `nukkit`, `pocketmine`, `dragonfly`, `levilamina`, `bedrockAddons`) |

### Configuration Precedence

Configuration loads in strict order (`src/core/config/env.goose` and `livingworld.goose`):

1. Built-in `default_config()`
2. `config/config.yml` (or `--config <path>`)
3. Sibling `ops.txt` merge
4. Environment overrides: `LIVINGWORLD_*` (primary), falling back to `LW_*` (empty values are ignored)
5. CLI flags: `--mode <value>` or `--mode=<value>` (highest precedence)

Invalid `serverMode` or `--mode` values fail closed at startup with an error log before any sockets are bound.

When mechanics and spawn modes are omitted, Bedrock-only listeners use Bedrock rules. Java-only and crossplay listeners use Java rules. The effective listener mode follows `--mode`, then `LIVINGWORLD_SERVER_MODE` or `LW_SERVER_MODE`, then YAML. Explicit mechanics and spawn settings override these defaults.

### Common CLI & Environment Examples

```bash
# CLI flag overrides config.yml and environment variables
./livingworld --mode java
./livingworld --mode=bedrock --config config/config.yml

# Environment overrides (LIVINGWORLD_* takes precedence over LW_*)
LIVINGWORLD_SERVER_MODE=bedrock \
LIVINGWORLD_EXTENSIONS_ENABLED=true \
LIVINGWORLD_BEDROCK_PORT=19132 \
./livingworld
```

Key extension-related environment variables:
- `LIVINGWORLD_SERVER_MODE` / `LW_SERVER_MODE` (`crossplay` | `java` | `bedrock`)
- `LIVINGWORLD_EXTENSIONS_ENABLED` / `LW_EXTENSIONS_ENABLED` (`true` | `false`)
- `LIVINGWORLD_PLUGINS_DIR` / `LW_PLUGINS_DIR` (legacy plugins directory path)
- `LIVINGWORLD_JAVA_PORT` / `LW_JAVA_PORT` and `LIVINGWORLD_BEDROCK_PORT` / `LW_BEDROCK_PORT`
- `LIVINGWORLD_MECHANICS_MODE` / `LW_MECHANICS_MODE` (`java` | `bedrock`)

---

## 2. Enabling `extensions.enabled` and Providers Safely

All extension subsystems are **default-off** in `config/config.yml`. When `extensions.enabled: false`, the server takes a zero-overhead fast path: zero heap allocations, zero extension filesystem/network I/O, and zero tick work.

```yaml
extensions:
  enabled: false          # Master switch (keep false for pure vanilla zero-overhead)
  autoDiscover: true      # Scan extensions directory on startup
  directory: "extensions" # Root folder for extension artifacts
  providers:
    native:        { enabled: false }
    bukkit:        { enabled: false }
    fabric:        { enabled: false }
    forge:         { enabled: false }
    nukkit:        { enabled: false }
    pocketmine:    { enabled: false }
    dragonfly:     { enabled: false }
    endstone:      { enabled: false }
    levilamina:    { enabled: false }
    bedrockAddons: { enabled: false }
    javaDataPacks: { enabled: false }
```

### Safe Rollout Checklist

1. **Enable selectively**: Set `extensions.enabled: true` and turn on **only** the specific provider(s) you need. Never enable all 11 providers blindly.
2. **Match providers to `serverMode`**: Avoid enabling Java-only providers on a `bedrock` server or Bedrock-only providers on a `java` server unless testing crossplay translation.
3. **Verify startup log**: Confirm the `[extensions]` startup line lists the exact expected directory and active providers:
   ```text
   Extension runtime initialized (dir=extensions, active providers=[native, bukkit])
   ```
4. **Respect fail-closed security defaults** (`src/plugin/security.goose`):
   - `allow_network: false` and `allow_native_ffi: false` by default.
   - Default granted capabilities are restricted to `commands`, `events`, `world_read`, and `scheduler`.
   - Relative path traversal (`..`, absolute paths) and unknown capability bits are denied and counted in `SecurityAudit` (`denied_caps`, `denied_paths`, `budget_throttled`).

---

## 3. `/extensions` Admin Commands

The `/extensions` command (alias `/ext`, implemented in `src/command/ext_commands.goose`) provides **pure read-only** runtime inspection. It requires `OP_LEVEL_ADMIN` (or server console) and never mutates `ExtensionManager` or `Config`.

| Command | Output / Purpose |
|---|---|
| `/extensions` or `/extensions status` | Summary of `enabled` state, `serverMode`, active providers, and counts (`enabled`, `disabled`, `failed`, `unloaded`). |
| `/extensions list` | Compact list of all registered extensions as `id@version [provider, state]`. |
| `/extensions info <id>` | Per-extension detail: `provider`, `state`, requested `capabilities`, `granted` capabilities, `fault_count/<threshold>`, and `last_error` (if present). |
| `/extensions providers` | Reports `extensions.enabled`, active `serverMode`, and comma-separated enabled providers (or `none`). |

Example diagnostic workflow in-game or from console:

```text
/extensions providers
/extensions list
/extensions info demo.economy
```

---

## 4. Running Sidecar Host Bridges

Third-party language ecosystems run **out-of-process** as supervised sidecar hosts over the **ABI v1** framing contract (`src/native/lw_ext_bridge.h`):

- **Framing**: 4-byte little-endian unsigned length prefix (`<I`, `1 <= len <= 16384` bytes, `LW_EXT_MAX_FRAME_BYTES`) + compact UTF-8 JSON envelope (`{"abi":1,"type":"...","seq":N,"body":{}}`).
- **Limits**: Ring capacity `64` (`LW_EXT_RING_CAP`), max concurrent hosts `16` (`LW_EXT_MAX_HOSTS`).
- **Envelope types**: `hello`, `discover`, `lifecycle`, `event_dispatch`/`event_result`, `command_dispatch`/`command_result`, `host_action`, and `heartbeat`.

The Bedrock JavaScript sidecar becomes active after acknowledging a successful add-on load. Startup allows up to three seconds per add-on for this reply. An add-on that rejects loading or times out is reported as failed, and its process is closed.

### Available Reference Bridges (`tools/hosts/`)

All reference sidecar harnesses use Python 3 standard library only (no third-party packages required):

1. **`bukkit_bridge`** (`tools/hosts/bukkit_bridge/bridge_protocol.py`)
   - Reference ABI v1 wire codec and JVM/Bukkit sidecar protocol verifier.
   - Self-test:
     ```bash
     python tools/hosts/bukkit_bridge/bridge_protocol.py --self-test
     ```
2. **`endstone_bridge`** (`tools/hosts/endstone_bridge/endstone_host.py`)
   - Supervised Python sidecar (`HOST_KIND_ENDSTONE = 7`) supporting public Endstone Python hooks (`on_load`, `on_enable`, `on_disable`, Bedrock event cancellation, command dispatch). Does **not** emulate BDS binary hooks or C++ `.dll`/`.so` ABIs.
   - Self-test:
     ```bash
     python tools/hosts/endstone_bridge/endstone_host.py --self-test
     ```
3. **`multi_runtime_bridge`** (`tools/hosts/multi_runtime_bridge/host_harness.py`)
   - Unified multi-runtime ABI v1 routing and supervision harness covering Bukkit, Fabric/Quilt, Forge/NeoForge, Nukkit, PocketMine-MP, Dragonfly, Endstone, and LeviLamina hosts.
   - Self-test:
     ```bash
     python tools/hosts/multi_runtime_bridge/host_harness.py --self-test
     ```

Before enabling a sidecar provider in production, run the relevant `--self-test` and the fast conformance suite:

```bash
python tools/difftest/extension_conformance.py --quick
```

---

## 5. Diagnosing Circuit-Breaker Trips & 2 ms Tick-Budget Warnings

LivingWorld isolates faulty or slow extensions so they cannot crash or stall the authoritative 20 TPS (50 ms/tick) simulation loop.

### Circuit-Breaker Trips

| Layer | Trip Threshold | Cooldown | Effect on Trip |
|---|---|---|---|
| Core runtime (`src/server/extension_host.goose`) | `fault_threshold` consecutive faults | `200` ticks (`10 s` at 20 TPS) | Sets `EXT_STATE_FAILED`, revokes `granted_caps = 0`, unsubscribes all event listeners, increments `rt.circuit_trips`. Auto-recovers slot after cooldown (`rt.circuit_recoveries++`). |
| Sidecar IPC bridge (`src/native/lw_ext_bridge.h`) | `3` consecutive faults (`LW_EXT_CIRCUIT_FAIL_THRESHOLD`) | `30000 ms` (`30 s`, `LW_EXT_CIRCUIT_COOLDOWN_MS`) | Host enters `LW_EXT_STATE_CIRCUIT_OPEN` (`3`) and rejects dispatch until cooldown elapses. |

**How to diagnose a trip:**
1. Run `/extensions list` and locate any extension in state `failed`.
2. Run `/extensions info <id>` to inspect `fault_count/<threshold>`, `granted=[]`, and `last_error`.
3. Check whether the failure is a capability denial (requesting `network` or `filesystem` under fail-closed policy) or a sidecar exception/frame-size violation (`> 16384` bytes).
4. Disable the offending extension or its provider in `config/config.yml`, restart, and verify with `python tools/difftest/extension_conformance.py --quick`.

### 2 ms Tick-Budget Warnings & Action Throttling

Every extension tick in `ext_runtime_tick` (`src/server/extension_host.goose`) enforces two hard ceilings:
- **Time budget**: `EXT_DEFAULT_TICK_BUDGET_NS = 2,000,000` ns (**2 ms** max per tick).
- **Action budget**: `SEC_DEFAULT_MAX_ACTIONS_PER_TICK = 64` actions per tick (`SecurityPolicy.max_actions_per_tick`).

When either limit is hit, remaining due tasks for that tick are deferred, `rt.budget_skips` increments (and `rt.audit.budget_throttled` increments on action-cap exhaustion), and vanilla world simulation proceeds on schedule.

**How to diagnose budget skips / tick warnings:**
1. Run `/extensions providers` and `/extensions list` to audit how many providers and scheduled extensions are active simultaneously.
2. Disable providers one by one to isolate which extension is saturating the 2 ms window or 64-action cap.
3. Run a short tick-profiled capture (`./livingworld --no-tui --bench-metrics --ticks 200`) to confirm tick times return within vanilla budget.
4. Reduce scheduler polling frequency, batch world mutations, or move heavy non-simulation work into an out-of-process sidecar.
