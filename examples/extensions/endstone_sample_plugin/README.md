# LivingWorld M5 Endstone Sample Plugin

Reference Bedrock Python plugin demo exercising the LivingWorld Endstone sidecar host (`tools/hosts/endstone_bridge/endstone_host.py`) over ABI v1 length-prefixed frames.

## Files

- `plugin_meta.json` — Plugin manifest targeting `abi_version: 1`, `host_kind: 7` (`HOST_KIND_ENDSTONE`), and Endstone API `0.5`.
- `sample_endstone_session.py` — Standalone Python stdlib script that validates `plugin_meta.json` and drives `EndstoneHost.process_frame()` through:
  1. `hello` handshake
  2. `lifecycle` (`load` -> `on_load`)
  3. `lifecycle` (`enable` -> `on_enable`)
  4. `discover` capability inspection
  5. `event_dispatch` (`PlayerJoinEvent`, both allowed and cancelled cases)
  6. `command_dispatch` (`/welcome`)
  7. `host_action` outbox drain
  8. `lifecycle` (`disable` -> `on_disable`)

## Verification

Run from the repository root:

```bash
python examples/extensions/endstone_sample_plugin/sample_endstone_session.py
```
