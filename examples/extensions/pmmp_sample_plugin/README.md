# PocketMine-MP Sample Plugin (API 5.x / ABI v1 Demo)

This directory contains a runnable PocketMine-MP API 5.x sample plugin manifest (`plugin.yml`) and a stdlib-only Python session script exercising `tools/hosts/bedrock_plugin_bridge/bedrock_host.py`.

## Files

- `plugin.yml` — PocketMine-MP API 5.0.0 descriptor (`name: LwPmmpSample`, `main: LivingWorld\Sample\Main`, `api: 5.0.0`).
- `sample_pmmp_session.py` — Validates `plugin.yml` and drives `BedrockPluginHost(default_provider="pocketmine")` over ABI v1 length-prefixed frames:
  1. `hello`
  2. `lifecycle` (`load` -> `onLoad`, `enable` -> `onEnable`)
  3. `event_dispatch` (`player_join` -> `pocketmine\event\player\PlayerJoinEvent`)
  4. `lifecycle` (`disable` -> `onDisable`)

## Running the Demo

From the repository root (`LivingWorld-New`):

```bash
python examples/extensions/pmmp_sample_plugin/sample_pmmp_session.py
```

Expected output prints `PASS` and exits with code `0`.
