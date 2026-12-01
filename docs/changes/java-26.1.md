# Minecraft: Java Edition 26.1 ("Tiny Takeover") — Official Patch Notes & Technical Changes

> Collected 2026-12-01 from official Mojang release notes and metadata.

## Version Metadata
- **Version**: `26.1` (*Tiny Takeover*, released `2026-03-24`; hotfixes `26.1.1` on `2026-04-01`, `26.1.2` on `2026-04-09`) ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1))
- **Protocol Version**: `775` ([Misode: 26.1 Changelog](https://misode.github.io/versions/?id=26.1&tab=changelog))
- **Data Version**: `4786` ([Misode: 26.1 Changelog](https://misode.github.io/versions/?id=26.1&tab=changelog))
- **Data Pack Format**: `101.1` ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1))
- **Resource Pack Format**: `84.0` ([Misode: 26.1 Changelog](https://misode.github.io/versions/?id=26.1&tab=changelog))
- **Runtime**: Java 25; game JARs are no longer obfuscated ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1))

## Key Gameplay & Worldgen Changes
- **Golden Dandelion**: Stops/resumes baby mob aging (`pause_mob_growth` / `reset_mob_growth` particles; excluded via `#cannot_be_age_locked`) ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).
- **Craftable Name Tags**: 1 Paper + 1 `#metal_nuggets`; removed from Ancient City and Woodland Mansion chests; Wandering Trader sells for 1 Emerald ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).
- **Copper Trumpet Note Block**: Oxidation-dependent `block.note_block.trumpet*` sounds ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).
- **Baby & Adult Mob Overhaul**: Updated baby models/hitboxes and adult/baby sound variant registries (`cat/pig/cow/chicken/wolf_sound_variant`) ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).
- **Worldgen**: Promoted `rule_based_state_provider`; renamed `forest_rock` -> `block_blob`, `ice_spike` -> `spike`; removed `flower`, `flower_no_bonemeal`, `random_patch`; expanded `count` placement modifier to `0..4096`; added `trapezoid` int provider; added `default_clock` and `has_ender_dragon_fight` to dimension types ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).

## Blocks, Items, Entities & Commands
- **Default Block States**: Default `rotation` for Banners and Signs changed from `0` to `8` ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).
- **Components**: Added `minecraft:dye` and `minecraft:additional_trade_cost` ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).
- **Commands**: Added `/swing [<target>] [<hand>]`; overhauled `/time` around World Clocks (`time [of <clock>] set/add/pause/resume/rate/query`); added `/fetchprofile entity`; Villager/Piglin slots unified under `mob.inventory.*` ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).
- **Villager Trades**: Data-driven (`villager_trade`, `trade_set`) with deterministic random sequences seeded by world seed ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).

## Server, Storage & Protocol Technical Changes
- **World Folder Restructuring**: Dimensions moved to `dimensions/minecraft/{overworld,the_nether,the_end}/`; player data moved to `players/{advancements,data,stats}/`; vanilla data files moved to `data/minecraft/` (`game_rules.dat`, `world_clocks.dat`, `weather.dat`, `scoreboard.dat`, `world_gen_settings.dat`, `chunk_tickets.dat`, `last_id.dat`); `level.dat` uses `singleplayer_uuid` and `difficulty_settings` ([Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).
- **Protocol 775**: 69 serverbound / 141 clientbound play packets; `player` text components disallowed in MotD; text component nesting capped at 16 ([PrismarineJS/mineflayer #3888](https://github.com/PrismarineJS/mineflayer/issues/3888), [Minecraft.net: 26.1](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-1)).
