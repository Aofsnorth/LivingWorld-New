# LivingWorld M5 Bedrock Plugin Sidecar Host

Reference out-of-process sidecar host (`bedrock_host.py`, Python stdlib only) speaking **LivingWorld Extension ABI v1** (`u32 LE` length-prefixed UTF-8 JSON frames, max 16,384 bytes) for Bedrock server plugin ecosystems.

## Supported Bedrock Ecosystems

| Provider Key | Provider ID (`types.goose`) | Target Ecosystem | Lifecycle Hooks |
|---|---|---|---|
| `nukkit` | `4` (`PROVIDER_NUKKIT`) | Nukkit / PowerNukkitX (JVM) | `onLoad` -> `onEnable` -> `onDisable` |
| `pocketmine` | `5` (`PROVIDER_POCKETMINE`) | PocketMine-MP (API 5.x, PHP) | `onLoad` -> `onEnable` -> `onDisable` (validates `5.x` API) |
| `dragonfly` | `6` (`PROVIDER_DRAGONFLY`) | Dragonfly (Go handler model) | `NewHandler` -> `Attach` -> `Detach` |
| `levilamina` | `8` (`PROVIDER_LEVILAMINA`) | LeviLamina (C++ BDS mod loader) | `load` -> `enable` -> `disable` -> `unload` |

## ABI v1 Wire Framing

Every message over stdin/stdout is a 4-byte unsigned little-endian length prefix followed by a compact UTF-8 JSON envelope (`<= 16384` bytes):

```json
{"abi":1,"type":"hello","seq":1,"body":{"provider":"nukkit","host":"bedrock_plugin_bridge"}}
```

Supported message types: `hello`, `discover`, `lifecycle`, `event_dispatch`, `event_result`, `command_dispatch`, `command_result`, `host_action`, `heartbeat`.

## Event Translation & Permissions

- **Event Translation**: Canonical LivingWorld events (`player_join`, `player_quit`, `player_chat`, `block_break`, `block_place`, `entity_damage`, `server_tick`) are mapped to each ecosystem's native event/handler identifiers while preserving cancellation (`cancelled`) and payload mutations.
- **Permission Checks**: Commands evaluate explicit permission grants, hierarchical wildcards (`prefix.*`, `*`), explicit negations (`-node`), and operator overrides (`is_op`) before dispatching to plugins.
- **Fault Isolation**: Tracks consecutive plugin faults against `LW_EXT_CIRCUIT_FAIL_THRESHOLD = 3` with a 30s cooldown (`LW_EXT_CIRCUIT_COOLDOWN_MS = 30000`).

## Usage & Verification

```bash
# Syntax check
py -m py_compile tools/hosts/bedrock_plugin_bridge/bedrock_host.py

# Run built-in self-test suite (framing, all 4 providers, event translation, permissions, circuit breaker)
python tools/hosts/bedrock_plugin_bridge/bedrock_host.py --self-test

# Run as stdio ABI v1 sidecar host
python tools/hosts/bedrock_plugin_bridge/bedrock_host.py --provider pocketmine
```
