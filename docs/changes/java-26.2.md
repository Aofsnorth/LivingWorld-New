# Minecraft: Java Edition 26.2 ("Chaos Cubed") — Official Patch Notes & Technical Changes

> Collected 2026-12-01 from official Mojang release notes and metadata.

## Version Metadata
- **Version**: `26.2` (*Chaos Cubed*, released `2026-06-16`) ([Minecraft.net: 26.2](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-2))
- **Protocol Version**: `776` (`0x308`) ([Misode: 26.2 Changelog](https://misode.github.io/versions/?id=26.2&tab=changelog))
- **Data Version**: `4903` ([Misode: 26.2 Changelog](https://misode.github.io/versions/?id=26.2&tab=changelog))
- **Data Pack Format**: `107.1` ([Minecraft Feedback: 26.2](https://feedback.minecraft.net/hc/en-us/articles/46690753273997-Minecraft-Java-Edition-26-2))
- **Resource Pack Format**: `88.0` ([Minecraft Feedback: 26.2](https://feedback.minecraft.net/hc/en-us/articles/46690753273997-Minecraft-Java-Edition-26-2))
- **Java Runtime**: Java 25 ([PrismarineJS/minecraft-data #1197](https://github.com/PrismarineJS/minecraft-data/issues/1197))

## Gameplay & Worldgen Additions
- **Sulfur Caves & Sulfur Spring**: Underground Sulfur Caves biome with Cinnabar/Sulfur bands, Sulfur Pools (Potent Sulfur), Sulfur Spikes (stalactites/stalagmites), Sulfur Cubes, Cave Spiders, and 4-size Sulfur Spring features ([Minecraft.net: 26.2](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-2)).
- **Blocks & Mechanics**: Cinnabar & Sulfur stone sets; Potent Sulfur geysers (periodic above Magma, continuous above Lava, under 1–4 Water sources) and radius-3 nausea gas; Sulfur Spikes; Beds bouncier (`minecraft:bounce` vibration frequency 2); removed `minecraft:bed` block entity ([Minecraft.net: 26.2](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-2), [Minecraft Feedback: 26.2](https://feedback.minecraft.net/hc/en-us/articles/46690753273997-Minecraft-Java-Edition-26-2)).
- **Sulfur Cube Mob**: 12 data-driven archetypes (`minecraft:sulfur_cube_archetype`), block absorption/shearing/bucketing, TNT explosive archetype, Magma `minecraft:sulfur_cube_hot` contact damage ([Minecraft.net: 26.2](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-2)).
- **Other Entities**: Removed `HurtByTimestamp` NBT -> `ticks_since_last_hurt_by_mob`; Hoglins hostile and don't spawn in Peaceful ([Minecraft Feedback: 26.2](https://feedback.minecraft.net/hc/en-us/articles/46690753273997-Minecraft-Java-Edition-26-2)).

## Commands, Server & Protocol Technical Changes
- **Commands**: Added `/unpublish`; `/publish` takes leading boolean (`true` = online); `/team` and `/waypoint` colors require lowercase_underscore; `/execute on owner` includes Vex -> Evoker ([Minecraft Feedback: 26.2](https://feedback.minecraft.net/hc/en-us/articles/46690753273997-Minecraft-Java-Edition-26-2)).
- **Server Properties**: Added `chat-spam-threshold-seconds` and `command-spam-threshold-seconds` (default `10`); Server Management Protocol `3.0.0` starts prior to world load ([Minecraft Feedback: 26.2](https://feedback.minecraft.net/hc/en-us/articles/46690753273997-Minecraft-Java-Edition-26-2)).
- **Protocol 776**: `set_player_team` reordered `prefix`/`suffix` before `nametag_visibility`/`collision_rule`; `ItemStackTemplate` introduced ([ReplayMod/ReplayStudio #24](https://github.com/ReplayMod/ReplayStudio/issues/24), [PrismarineJS/minecraft-data #1197](https://github.com/PrismarineJS/minecraft-data/issues/1197)).
- **Attributes & Data Pack 107.1**: Added `bounciness`, `friction_modifier`, `air_drag_modifier`, `name_tag_distance`, `below_name_distance`; `knockback_resistance` min `-2.0`; breaking namespaced entity predicates; `interval_select` replaces `weird_scaled_sampler`; `speleothem` replaces `pointed_dripstone` ([Minecraft Feedback: 26.2](https://feedback.minecraft.net/hc/en-us/articles/46690753273997-Minecraft-Java-Edition-26-2)).
