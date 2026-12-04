# LivingWorld Dragonfly & LeviLamina Sample (M5)

Reference descriptors and ABI v1 sidecar session exercising `BedrockPluginHost`
(`tools/hosts/bedrock_plugin_bridge/bedrock_host.py`) for both `dragonfly`
(`provider_id = 6`) and `levilamina` (`provider_id = 8`).

## Files

- `dragonfly.toml` — Dragonfly Go handler descriptor (`NewHandler`/`Attach`/`Detach`/`Close`).
- `levilamina_manifest.json` — LeviLamina native plugin manifest (`load`/`enable`/`disable`/`unload`).
- `sample_df_ll_session.py` — stdlib-only validator and ABI v1 session harness exercising:
  - Descriptor validation for `dragonfly.toml` (`tomllib`) and `levilamina_manifest.json` (`json`)
  - `hello`, `discover`, `heartbeat`
  - Full lifecycle hooks for both providers (`NewHandler`/`Attach`/`Detach`/`Close` and `load`/`enable`/`disable`/`unload`)
  - Dual-provider `event_dispatch` (`player_join`, `block_break`) and `command_dispatch` permission checks

## Run

```bash
python examples/extensions/dragonfly_levilamina_sample/sample_df_ll_session.py
```
