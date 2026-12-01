# Minecraft: Java Edition 26.3 ("Wilderness Bound") — Official Patch Notes & Technical Changes

> Collected 2026-12-01 from official Mojang release notes and metadata. **Exclusive Java Target for LivingWorld-New.**

## Version Metadata
- **Version**: `26.3` (*Wilderness Bound*, released `2026-09-15`) ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3))
- **Protocol Version**: `777` (up from `776` in `26.2`) ([go-mc26](https://github.com/mj41/go-mc26), [Berrybyte](https://berrybyte.net/blog/minecraft-wilderness-bound-26-3-server-update))
- **Data Version**: `5023` (up from `4903` in `26.2`) ([go-mc26](https://github.com/mj41/go-mc26))
- **Data Pack Format**: `121.0` (covers `108.0`–`121.0`) ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3))
- **Resource Pack Format**: `97.1` (covers `89.0`–`97.1`) ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3))
- **Server Management Protocol**: `3.1.0` ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3))
- **Runtime**: Java 25 ([Modrinth](https://modrinth.com/mod/mcai_mod/version/1.7.1))

## New Content (Wilderness Bound)
- **Dappled Forest Biome**: Cold-adjacent forest with Poplar Trees, fallen Poplar Trees, Shelf Mushrooms, Red Shrubs, Dappled Forest Abandoned Camp, and cold-variant Sheep/Chicken/Cow/Pig/Rabbit/Fox ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **Abandoned Camp Structure**: Surface structure across 18 biomes (Meadow, Cherry Grove, Forest, Birch Forest, Old Growth Birch Forest, Flower Forest, Windswept Forest, Dappled Forest, Taiga, Snowy Taiga, Old Growth Spruce Taiga, Old Growth Pine Taiga, Sparse Jungle, Bamboo Jungle, Swamp, Savanna, Wooded Badlands, Pale Garden) with loot chests/barrels, Straw Beds, Cushions, and Explorer Maps ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **Poplar Wood Set & Trees**: 16 Poplar wood blocks + Poplar Boat / Chest Boat; Red, Orange, and Yellow Poplar Leaves (with matching falling leaf particles); Poplar Sapling (from leaves and Wandering Trader) ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3), [Minecraft Wiki](https://minecraft.fandom.com/wiki/Wilderness_Bound)).
- **Shelf Mushroom & Red Shrub**: Small/large Shelf Mushrooms (Bone Meal grows small->large, slightly bouncy `block.shelf_mushroom.bounce`, stew ingredient, Wandering Trader); Red Shrub (compostable, Bone Meal spreads adjacent) ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **Straw Bed**: Single-use bed (3 Hay Bales -> 4 Straw Beds), sleeps without setting spawn point, destroyed after use or when used in Nether/End (no explosion) ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **Cushion (16 colors)**: Rideable non-colliding entity (3 matching Wool Slabs -> 1 Cushion), grid-aligned on flat surfaces, unmovable by pistons, breaks if support removed ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **Wool & Concrete Stairs/Slabs**: All 16 colors; Wool Stairs/Slabs dampen vibrations; Concrete Stairs/Slabs also in Stonecutter ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **Explorer Maps**: 16 dedicated Explorer Map items (8 Abandoned Camp maps + 7 structure maps + Buried Treasure/Village maps); cannot zoom out (`#extendable_maps` vs `#cloneable_maps`); `minecraft:map_color` removed ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).

## Gameplay, Server, Protocol & Persistence Changes
- **Gameplay**: Spectators can teleport via portals; Shield takes precedence over Hoe/Shovel; Villager trade UI updates live on level-up; Ender Pearl resets player momentum; Endermen/Shulkers do not teleport onto Bedrock; Endermen take projectile damage while riding; Mushroom/Suspicious Stew accept any 2 mushrooms; data-driven brewing (`minecraft:brewing`) and pottery sherds ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **Signs**: New `allow_op_features` boolean defaults to `false` (disabling click commands/unresolved components on new signs; pre-26.3 signs migrate with `true`) ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **`server.properties`**: `white-list` defaults to `true` on fresh installs ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **Protocol 777**: Enforces `client_tick_end` pairing with movement/look packets ([PrismarineJS/mineflayer #4189](https://github.com/PrismarineJS/mineflayer/issues/4189)).
- **Persistence**: `DataVersion: 5023`, `level.dat` `version_history` list; `invulnerable_time` entity NBT; `decorated_pot.sherds` object of 4 item stacks; `brewing_stand` and furnace/smoker/blast_furnace int timers + `speed_multiplier` ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
- **Commands & Data Pack 121.0**: Added `/posteffect`, `/compute`, `/item fill|override`, `/execute if|unless slots`; `/swing` no longer resets attack strength and adds animation/duration; block states use `id`/`properties`; `context_int_provider`/`context_float_provider` split; `blocks.json` removed `definition` field ([Minecraft.net: 26.3](https://www.minecraft.net/en-us/article/minecraft-java-edition-26-3)).
