# Minecraft: Bedrock Edition 26.50–26.52 (Protocol 2193) — Baseline Summary

> Collected 2026-12-01 from official Mojang release notes and protocol docs. This is the **old** Bedrock baseline being replaced by `26.66` (protocol `2225`).

## Version Timeline
- **`26.50` (`v1.26.50`, Wilderness Bound)**: Released `2026-09-15`, Protocol `2193` (231 packets, 520 supporting types) ([Minecraft.net: 26.50](https://www.minecraft.net/en-us/article/minecraft--bedrock-edition-26-50-changelog), [Bedrock Protocol Docs](https://mojang.github.io/bedrock-protocol-docs/1.26.51/packets/update-client-options-packet/)).
- **`26.51` (`v1.26.51`, BDS `1.26.51.1`)**: Released `2026-09-15`/`2026-09-16`, Protocol `2193` — fixed dense connected-block world-load crash (`MCPE-242312`) ([Minecraft Feedback: 26.51](https://feedback.minecraft.net/hc/en-us/articles/48915928859789-Minecraft-Bedrock-Edition-26-51-Hotfix-Changelog)).
- **`26.52`**: Released `2026-09-25`, Protocol `2193` — Spectator projectile immunity (`MCPE-242446`), Cushion chunk reload persistence (`MCPE-241970`), Switch/iOS stability ([Minecraft Feedback: 26.52](https://feedback.minecraft.net/hc/en-us/articles/49175370527501-Minecraft-Bedrock-Edition-26-52-Hotfix-Changelog)).

## Baseline Features & Technical Notes
- **Wilderness Bound**: Dappled Forest biome, Poplar wood set/trees (Red/Orange/Yellow leaves), Abandoned Camps across 18 biomes, Wool & Concrete Stairs/Slabs, 16-color Cushions, single-use Straw Beds, Shelf Mushrooms, Red Shrubs, Explorer Maps ([Minecraft.net: 26.50](https://www.minecraft.net/en-us/article/minecraft--bedrock-edition-26-50-changelog)).
- **NetherNet Default**: Starting in `26.50`, NetherNet (WebRTC ICE + HTTP signaling) became the default BDS transport ([Minecraft.net: 26.50](https://www.minecraft.net/en-us/article/minecraft--bedrock-edition-26-50-changelog), [NetherNet Onboarding Guide](https://mojang.github.io/bedrock-protocol-docs/guides/nether-net-onboarding-guide/)).
- **World/Block Mechanics**: Structure Format v2 (`.mcstructure`); `minecraft:connection_*` and `minecraft:corner` block states triggering Java-parity neighbor updates; tick speed `0` supported (`MCPE-238556`) ([Minecraft.net: 26.50](https://www.minecraft.net/en-us/article/minecraft--bedrock-edition-26-50-changelog)).
