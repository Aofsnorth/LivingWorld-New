// Bidirectional Canonical <-> Java Global State ID <-> Bedrock Runtime ID block converter.
namespace blockconv;

import std;
import gameplay.blocks;

// Bedrock runtime IDs for core palette blocks (1:1 bijective mapping).
const BR_AIR:            u32 = 0;
const BR_STONE:          u32 = 1;
const BR_GRASS_BLOCK:    u32 = 2;
const BR_DIRT:           u32 = 3;
const BR_COBBLESTONE:    u32 = 4;
const BR_OAK_PLANKS:     u32 = 5;
const BR_BEDROCK:        u32 = 7;
const BR_WATER:          u32 = 9;
const BR_LAVA:           u32 = 11;
const BR_SAND:           u32 = 12;
const BR_GRAVEL:         u32 = 13;
const BR_GOLD_ORE:       u32 = 14;
const BR_IRON_ORE:       u32 = 15;
const BR_COAL_ORE:       u32 = 16;
const BR_OAK_LOG:        u32 = 17;
const BR_OAK_LEAVES:     u32 = 18;
const BR_GLASS:          u32 = 20;
const BR_OBSIDIAN:       u32 = 49;
const BR_TORCH:          u32 = 50;
const BR_CHEST:          u32 = 54;
const BR_DIAMOND_ORE:    u32 = 56;
const BR_CRAFTING_TABLE: u32 = 58;
const BR_SNOW_BLOCK:     u32 = 80;
const BR_GLOWSTONE:      u32 = 89;
const BR_DEEPSLATE:      u32 = 633;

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
        blocks::SNOW_BLOCK => BR_SNOW_BLOCK,
        blocks::GLOWSTONE => BR_GLOWSTONE,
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
        BR_SNOW_BLOCK => blocks::SNOW_BLOCK,
        BR_GLOWSTONE => blocks::GLOWSTONE,
        BR_DEEPSLATE => blocks::DEEPSLATE,
        _ => blocks::AIR,
    };
}
