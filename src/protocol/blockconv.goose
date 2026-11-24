// Bidirectional Canonical <-> Java Global State ID <-> Bedrock Runtime ID block converter.
namespace blockconv;

import std;
import gameplay.blocks;

// Exact Bedrock 1.26.50 / 26.52 (Protocol 2193, FNV-sorted) runtime IDs for core palette blocks.
const BR_AIR:            u32 = 17025;
const BR_STONE:          u32 = 3317;
const BR_GRASS_BLOCK:    u32 = 14944;
const BR_DIRT:           u32 = 13456;
const BR_COBBLESTONE:    u32 = 6777;
const BR_OAK_PLANKS:     u32 = 20030;
const BR_BEDROCK:        u32 = 17901;
const BR_WATER:          u32 = 12753;
const BR_LAVA:           u32 = 7473;
const BR_SAND:           u32 = 8507;
const BR_GRAVEL:         u32 = 22050;
const BR_GOLD_ORE:       u32 = 4084;
const BR_IRON_ORE:       u32 = 10488;
const BR_COAL_ORE:       u32 = 8591;
const BR_OAK_LOG:        u32 = 1899;
const BR_OAK_LEAVES:     u32 = 3596;
const BR_GLASS:          u32 = 16031;
const BR_OBSIDIAN:       u32 = 2587;
const BR_TORCH:          u32 = 3871;
const BR_CHEST:          u32 = 18314;
const BR_DIAMOND_ORE:    u32 = 9183;
const BR_CRAFTING_TABLE: u32 = 14189;
const BR_FURNACE:        u32 = 20742;
const BR_FURNACE_LIT:    u32 = 20743;
const BR_SNOW_BLOCK:     u32 = 8506;
const BR_CACTUS:         u32 = 17670;
const BR_SUGAR_CANE:     u32 = 15470;
const BR_NETHERRACK:     u32 = 18070;
const BR_SOUL_SAND:      u32 = 13505;
const BR_GLOWSTONE:      u32 = 7987;
const BR_END_STONE:      u32 = 7884;
const BR_ICE:            u32 = 17024;
const BR_SHORT_GRASS:    u32 = 16851;
const BR_TNT:            u32 = 17043;
const BR_GRANITE:        u32 = 284;
const BR_DIORITE:        u32 = 525;
const BR_ANDESITE:       u32 = 3315;
const BR_DEEPSLATE:      u32 = 1633;

fn canonical_to_java(canonical: u16) -> i32 {
    return canonical;
}

fn java_to_canonical(java_state: i32) -> u16 {
    if java_state < 0 || java_state > 65535 { return blocks::AIR; }
    return java_state as u16;
}

fn canonical_to_bedrock(canonical: u16) -> u32 {
    return match canonical {
        blocks::AIR => BR_AIR,
        blocks::STONE => BR_STONE,
        blocks::GRASS_BLOCK => BR_GRASS_BLOCK,
        blocks::DIRT => BR_DIRT,
        blocks::COBBLESTONE => BR_COBBLESTONE,
        blocks::OAK_PLANKS => BR_OAK_PLANKS,
        blocks::BEDROCK => BR_BEDROCK,
        blocks::WATER => BR_WATER,
        blocks::LAVA => BR_LAVA,
        blocks::SAND => BR_SAND,
        blocks::GRAVEL => BR_GRAVEL,
        blocks::GOLD_ORE => BR_GOLD_ORE,
        blocks::IRON_ORE => BR_IRON_ORE,
        blocks::COAL_ORE => BR_COAL_ORE,
        blocks::OAK_LOG => BR_OAK_LOG,
        blocks::OAK_LEAVES => BR_OAK_LEAVES,
        blocks::GLASS => BR_GLASS,
        blocks::OBSIDIAN => BR_OBSIDIAN,
        blocks::TORCH => BR_TORCH,
        blocks::CHEST => BR_CHEST,
        blocks::DIAMOND_ORE => BR_DIAMOND_ORE,
        blocks::CRAFTING_TABLE => BR_CRAFTING_TABLE,
        blocks::FURNACE => BR_FURNACE,
        blocks::FURNACE_LIT => BR_FURNACE_LIT,
        blocks::SNOW_BLOCK => BR_SNOW_BLOCK,
        blocks::CACTUS => BR_CACTUS,
        blocks::SUGAR_CANE => BR_SUGAR_CANE,
        blocks::NETHERRACK => BR_NETHERRACK,
        blocks::SOUL_SAND => BR_SOUL_SAND,
        blocks::GLOWSTONE => BR_GLOWSTONE,
        blocks::END_STONE => BR_END_STONE,
        blocks::ICE => BR_ICE,
        blocks::SHORT_GRASS => BR_SHORT_GRASS,
        blocks::TNT => BR_TNT,
        blocks::GRANITE => BR_GRANITE,
        blocks::DIORITE => BR_DIORITE,
        blocks::ANDESITE => BR_ANDESITE,
        blocks::DEEPSLATE => BR_DEEPSLATE,
        _ => BR_STONE,
    };
}

fn bedrock_to_canonical(runtime_id: u32) -> u16 {
    return match runtime_id {
        BR_AIR => blocks::AIR,
        BR_STONE => blocks::STONE,
        BR_GRASS_BLOCK => blocks::GRASS_BLOCK,
        BR_DIRT => blocks::DIRT,
        BR_COBBLESTONE => blocks::COBBLESTONE,
        BR_OAK_PLANKS => blocks::OAK_PLANKS,
        BR_BEDROCK => blocks::BEDROCK,
        BR_WATER => blocks::WATER,
        BR_LAVA => blocks::LAVA,
        BR_SAND => blocks::SAND,
        BR_GRAVEL => blocks::GRAVEL,
        BR_GOLD_ORE => blocks::GOLD_ORE,
        BR_IRON_ORE => blocks::IRON_ORE,
        BR_COAL_ORE => blocks::COAL_ORE,
        BR_OAK_LOG => blocks::OAK_LOG,
        BR_OAK_LEAVES => blocks::OAK_LEAVES,
        BR_GLASS => blocks::GLASS,
        BR_OBSIDIAN => blocks::OBSIDIAN,
        BR_TORCH => blocks::TORCH,
        BR_CHEST => blocks::CHEST,
        BR_DIAMOND_ORE => blocks::DIAMOND_ORE,
        BR_CRAFTING_TABLE => blocks::CRAFTING_TABLE,
        BR_FURNACE => blocks::FURNACE,
        BR_FURNACE_LIT => blocks::FURNACE_LIT,
        BR_SNOW_BLOCK => blocks::SNOW_BLOCK,
        BR_CACTUS => blocks::CACTUS,
        BR_SUGAR_CANE => blocks::SUGAR_CANE,
        BR_NETHERRACK => blocks::NETHERRACK,
        BR_SOUL_SAND => blocks::SOUL_SAND,
        BR_GLOWSTONE => blocks::GLOWSTONE,
        BR_END_STONE => blocks::END_STONE,
        BR_ICE => blocks::ICE,
        BR_SHORT_GRASS => blocks::SHORT_GRASS,
        BR_TNT => blocks::TNT,
        BR_GRANITE => blocks::GRANITE,
        BR_DIORITE => blocks::DIORITE,
        BR_ANDESITE => blocks::ANDESITE,
        BR_DEEPSLATE => blocks::DEEPSLATE,
        _ => blocks::AIR,
    };
}
