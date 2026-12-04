# LivingWorld M6 NeoForge Sample Mod (`lw_neoforge_sample`)

Minimal runnable reference demonstrating how a NeoForge (`javafml`) mod integrates with LivingWorld's M6 Mod Loader Sidecar Host (`tools/hosts/mod_loader_bridge/mod_host.py`) over ABI v1 framed IPC.

## Files

- `META-INF/neoforge.mods.toml` — Standard NeoForge descriptor (`modId = "lw_neoforge_sample"`, `loaderName = "javafml"`).
- `sample_forge_session.py` — Zero-dependency Python script that validates `neoforge.mods.toml` and exercises `ModLoaderHost(loader="neoforge")` across:
  1. `hello` handshake (`HOST_KIND_FORGE`, `init_phase = "FMLCommonSetupEvent"`)
  2. `negotiate` capability intersection (`CAP_COMMANDS | CAP_EVENTS | CAP_CUSTOM_CONTENT`)
  3. Mixin policy gate (rejecting internal `net.minecraft.server.*` mixin targets and raw `mixin_bytecode_patch`)
  4. `FMLCommonSetupEvent` lifecycle initialization
  5. `registry_sync` for custom block/item identifiers (`lw_neoforge_sample:cobalt_ore`, `lw_neoforge_sample:cobalt_ingot`)
  6. `shutdown` lifecycle transition

## Run

```bash
python examples/extensions/forge_sample_mod/sample_forge_session.py
```
