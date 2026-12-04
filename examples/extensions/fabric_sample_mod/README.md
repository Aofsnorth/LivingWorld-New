# LivingWorld Fabric Sample Mod Demo (M6)

Reference server-side Fabric mod (`lw_fabric_sample`) demonstrating manifest validation
and ABI v1 frame exchange against `tools/hosts/mod_loader_bridge/mod_host.py`.

## Files

- `fabric.mod.json` — Fabric metadata (`schemaVersion: 1`, `id: "lw_fabric_sample"`, `environment: "server"`, `entrypoints.server`).
- `sample_mod_session.py` — stdlib-only validator and ABI v1 session harness exercising:
  - `hello` handshake (`HOST_KIND_FABRIC = 2`, `onInitializeServer`)
  - Mixin policy gate rejections (`mixin_bytecode_patch` and `net.minecraft.server.*` targets)
  - `negotiate` capability intersection + `lifecycle` `onInitializeServer`
  - `registry_sync` for custom block (`lw_fabric_sample:glow_basalt`) and item (`lw_fabric_sample:basalt_shard`)
  - `discover`, `heartbeat`, and `shutdown`

## Run

```bash
python examples/extensions/fabric_sample_mod/sample_mod_session.py
```
