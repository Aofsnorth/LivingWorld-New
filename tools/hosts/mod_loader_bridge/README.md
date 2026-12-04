# LivingWorld Mod Loader Sidecar Host (`mod_loader_bridge`)

Reference Python (stdlib-only) out-of-process sidecar host implementing LivingWorld Extension Bridge **ABI v1** for server-side **Fabric / Quilt** (`HOST_KIND_FABRIC = 2`) and **Forge / NeoForge** (`HOST_KIND_FORGE = 3`) mods.

## Wire Framing (ABI v1)

Mirrors `src/native/lw_ext_bridge.h` and `src/plugin/types.goose`:

- **Frame**: 4-byte unsigned little-endian length prefix (`<I`) followed by UTF-8 JSON payload (`1 <= len <= 16384` bytes).
- **Envelope**: `{"abi": 1, "type": "<msg_type>", "seq": <int>, "body": {...}}`.
- **Supported message types**: `hello`, `discover`, `negotiate`, `lifecycle`, `registry_sync`, `event_dispatch`, `event_result`, `command_dispatch`, `command_result`, `host_action`, `heartbeat`.

## Lifecycle & Compatibility Model

| Loader Family | Provider Constant | Bootstrap Phase | Supported Scope |
|---|---|---|---|
| Fabric / Quilt | `HOST_KIND_FABRIC` (`2`) | `onInitializeServer` | Server-side API events, commands, custom registry entries |
| Forge / NeoForge | `HOST_KIND_FORGE` (`3`) | `FMLCommonSetupEvent` | Server-side API events, commands, custom registry entries |

- **Mixin & Capability Negotiation (`negotiate`)**: Intersects requested mod capabilities with host-granted capabilities and explicitly rejects unsafe bytecode-patching mixins targeting internal server classes (`net.minecraft.server.*`, `org.spongepowered.asm.*`, or `mixin_bytecode_patch: true`).
- **Registry Sync (`registry_sync`)**: Exchanges bounded `ns:key` custom block/item/entity/command registrations gated on `CAP_CUSTOM_CONTENT`.
- **Circuit Breaker**: Opens after `3` consecutive host failures (`LW_EXT_CIRCUIT_FAIL_THRESHOLD = 3`) and auto-recovers after `30000 ms` (`LW_EXT_CIRCUIT_COOLDOWN_MS`).

## Usage

```bash
# Run built-in verification suite
python tools/hosts/mod_loader_bridge/mod_host.py --self-test

# Run over length-prefixed binary stdio (Fabric or NeoForge mode)
python tools/hosts/mod_loader_bridge/mod_host.py --loader fabric --stdio
python tools/hosts/mod_loader_bridge/mod_host.py --loader neoforge --stdio
```
