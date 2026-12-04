# LivingWorld M6 Quilt Sample Mod (`lw_quilt_sample`)

Minimal runnable reference demonstrating how a Quilt mod (`quilt.mod.json`) integrates with LivingWorld's M6 Mod Loader Sidecar Host (`tools/hosts/mod_loader_bridge/mod_host.py`) over ABI v1 framed IPC.

## Files

- `quilt.mod.json` — Quilt descriptor (`schema_version: 1`, `quilt_loader.id: "lw_quilt_sample"`, `entrypoints.init`).
- `sample_quilt_session.py` — Zero-dependency Python script that validates `quilt.mod.json` and exercises `ModLoaderHost(loader="quilt")` across:
  1. `hello` handshake (`HOST_KIND_FABRIC`, `loader = "quilt"`, `init_phase = "onInitializeServer"`)
  2. `negotiate` capability intersection (`CAP_COMMANDS | CAP_EVENTS | CAP_CUSTOM_CONTENT`)
  3. Mixin policy gate (rejecting internal `net.minecraft.server.*` mixin targets and raw `mixin_bytecode_patch`)
  4. Quilt `onInitialize` lifecycle dispatch (via `onInitializeServer`)
  5. `registry_sync` for custom block/item identifiers (`lw_quilt_sample:amethyst_brick`, `lw_quilt_sample:quilt_charm`)
  6. `shutdown` lifecycle transition

## Run

```bash
python examples/extensions/quilt_sample_mod/sample_quilt_session.py
```
