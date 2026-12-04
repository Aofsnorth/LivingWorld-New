# LivingWorld Nukkit / PMMP Sample Plugin Demo (M5)

Reference Nukkit/PowerNukkitX sample plugin (`LwNukkitSample`) demonstrating
`nukkit.yml` metadata validation and ABI v1 frame exchange against
`tools/hosts/bedrock_plugin_bridge/bedrock_host.py`.

## Files

- `nukkit.yml` — Nukkit plugin descriptor (`name: LwNukkitSample`, `api: ["1.0.14"]`, `main: dev.livingworld.sample.LwNukkitSample`).
- `sample_nukkit_session.py` — stdlib-only validator and ABI v1 session harness exercising:
  - `nukkit.yml` field validation (`name`, `version`, `api`, `main`)
  - `hello` handshake (`provider: "nukkit"`, `provider_id: 4`, `abi: 1`)
  - `lifecycle` transitions (`onLoad`, `onEnable`, `onDisable`)
  - `event_dispatch` for `player_join` -> `cn.nukkit.event.player.PlayerJoinEvent`
  - `discover` and `heartbeat`

## Run

```bash
python examples/extensions/nukkit_sample_plugin/sample_nukkit_session.py
```
