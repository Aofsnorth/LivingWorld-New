# Minecraft: Bedrock Edition 26.61–26.66 (`1.26.66`, Protocol 2225) — Hotfixes & BDS 1.26.66.1

> Collected 2026-12-01 from official Mojang release notes, `Mojang/bedrock-protocol-docs`, and BDS references. **Exclusive Bedrock Target for LivingWorld-New.**

## Release Timeline & Protocol Status
- **Protocol Version**: All releases `1.26.60` through `1.26.66` share **Protocol `2225`** (`Mojang/bedrock-protocol-docs` tag `v1.26.66`, commit `d011926`) ([Mojang/bedrock-protocol-docs](https://github.com/Mojang/bedrock-protocol-docs), [NetherNet Onboarding Guide](https://mojang.github.io/bedrock-protocol-docs/guides/nether-net-onboarding-guide/)).
- **`26.61`**: Early Nov 2026 platform hotfix; no official changelog article; protocol `2225` ([NetherNet Onboarding Guide](https://mojang.github.io/bedrock-protocol-docs/guides/nether-net-onboarding-guide/)).
- **`26.62`** (`2026-11-05`): Fixed block selection blocking interaction with entities inside blocks; Xbox memory stability; Switch 2 rendering crash; Realms cloud sync fix ([Minecraft Feedback: 26.62](https://feedback.minecraft.net/hc/en-us/articles/50159598275725-Minecraft-Bedrock-Edition-26-62-Hotfix-Changelog)).
- **`26.63`** (`2026-11-11`, Windows/BDS `1.26.63.1`/PS5): Fixed first-connection multiplayer feature bug, Windows 73% startup hang (`MCPE-243914`), Realms Editor simulation/crop drops ([Minecraft Feedback: 26.63](https://feedback.minecraft.net/hc/en-us/articles/50306516691853-Minecraft-Bedrock-Edition-26-63-Hotfix-Changelog)).
- **`26.64` / `26.65`** (`2026-11-17`, BDS `1.26.65.1`): Silent/platform hotfixes on protocol `2225` ([NetherNet Onboarding Guide](https://mojang.github.io/bedrock-protocol-docs/guides/nether-net-onboarding-guide/)).
- **`26.66` / BDS `1.26.66.1`** (`2026-11-18` BDS / `2026-11-19` Android & ChromeOS): Latest stable Bedrock release & BDS archive (`v1.26.66`, protocol `2225`); no separate Feedback changelog article ([Mojang/bedrock-protocol-docs](https://github.com/Mojang/bedrock-protocol-docs), [GameServerKings BDS Reference](https://www.gameserverkings.com/knowledge-base/minecraft/bedrock-server-properties/)).

## BDS 1.26.66.1 NetherNet Transport Requirements
- **Mandatory NetherNet**: `26.60+` clients do not connect over RakNet; BDS `1.26.66.1` requires `transport=nethernet` ([GameServerKings BDS Reference](https://www.gameserverkings.com/knowledge-base/minecraft/bedrock-server-properties/)).
- **Port Layout (`server.properties`)**:
  - `server-port=19132` (**TCP** HTTP signaling: `GET /v1/join`, `POST /v1/join/{networkId}` with `Content-Type: application/sdp`) ([NetherNet Onboarding Guide](https://mojang.github.io/bedrock-protocol-docs/guides/nether-net-onboarding-guide/)).
  - `server-udp-ports=19132` (**UDP** gameplay; newly defaulted to `19132` in BDS `1.26.66.1`, previously empty/ephemeral in `1.26.52.3`) ([GameServerKings BDS Reference](https://www.gameserverkings.com/knowledge-base/minecraft/bedrock-server-properties/)).
  - `UDP 7551` for LAN discovery broadcasts when `enable-lan-visibility=true` ([itzg/docker-minecraft-bedrock-server](https://github.com/itzg/docker-minecraft-bedrock-server?ref=finder.usmans.me)).
- **WebRTC / SCTP Framing**: Full ICE (no Trickle ICE), `a=identity` JWT/JWS over `a=fingerprint`, `ReliableDataChannel` (1-byte countdown fragmentation) and `UnreliableDataChannel` (`maxRetransmits=0`, unfragmented) ([NetherNet Onboarding Guide](https://mojang.github.io/bedrock-protocol-docs/guides/nether-net-onboarding-guide/)).
