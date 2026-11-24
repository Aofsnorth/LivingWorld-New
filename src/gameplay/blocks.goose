// Edition-agnostic canonical block registry, hardness, light, and harvest rules.
namespace blocks;

import std;

// Canonical block state IDs (exact vanilla Minecraft Java 26.3 global state palette).
const AIR:               u16 = 0;
const STONE:             u16 = 1;
const GRANITE:           u16 = 2;
const DIORITE:           u16 = 4;
const ANDESITE:          u16 = 6;
const GRASS_BLOCK:       u16 = 9;     // snowy=false
const DIRT:              u16 = 10;
const COBBLESTONE:       u16 = 14;
const OAK_PLANKS:        u16 = 15;
const BEDROCK:           u16 = 88;
const WATER:             u16 = 89;    // level=0
const LAVA:              u16 = 105;   // level=0
const SAND:              u16 = 121;
const GRAVEL:            u16 = 127;
const GOLD_ORE:          u16 = 132;
const IRON_ORE:          u16 = 134;
const COAL_ORE:          u16 = 136;
const OAK_LOG:           u16 = 140;   // axis=y
const OAK_LEAVES:        u16 = 294;   // distance=7, persistent=false, waterlogged=false
const GLASS:             u16 = 661;
const SHORT_GRASS:       u16 = 2363;
const TNT:               u16 = 3834;  // unstable=false
const OBSIDIAN:          u16 = 4925;
const TORCH:             u16 = 4926;
const CHEST:             u16 = 5544;  // facing=north, type=single, waterlogged=false
const REDSTONE_WIRE:     u16 = 5567;
const DIAMOND_ORE:       u16 = 6863;
const CRAFTING_TABLE:    u16 = 6866;
const WHEAT:             u16 = 6867;
const FARMLAND:          u16 = 6875;
const FURNACE:           u16 = 6883;  // facing=north, lit=false
const FURNACE_LIT:       u16 = 6884;  // facing=north, lit=true
const REDSTONE_TORCH:    u16 = 8555;
const ICE:               u16 = 8597;
const SNOW_BLOCK:        u16 = 8598;
const CACTUS:            u16 = 8599;
const SUGAR_CANE:        u16 = 8617;
const NETHERRACK:        u16 = 8667;
const SOUL_SAND:         u16 = 8668;
const GLOWSTONE:         u16 = 8686;
const END_STONE:         u16 = 11211;
const REDSTONE_LAMP_LIT: u16 = 11213;
const REDSTONE_LAMP:     u16 = 11214;
const DEEPSLATE:         u16 = 33774; // axis=y

enum ToolKind {
    None,
    Pickaxe,
    Axe,
    Shovel,
    Sword,
    Shears,
}

struct BlockProps {
    id:             u16,
    name:           u8[..32],
    hardness:       f32,     // -1.0 = unbreakable (bedrock)
    resistance:     f32,
    light_emission: u8,      // 0..15
    light_opacity:  u8,      // 0 = transparent, 15 = opaque
    solid:          bool,
    liquid:         bool,
    gravity:        bool,
    preferred_tool: ToolKind,
    min_tool_tier:  u8,      // 0=hand, 1=wood, 2=stone, 3=iron, 4=diamond
}

fn props(id: u16) -> BlockProps {
    return match id {
        AIR => BlockProps { id: AIR, name: "minecraft:air", hardness: 0.0, resistance: 0.0, light_emission: 0, light_opacity: 0, solid: false, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        STONE => BlockProps { id: STONE, name: "minecraft:stone", hardness: 1.5, resistance: 6.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        GRANITE => BlockProps { id: GRANITE, name: "minecraft:granite", hardness: 1.5, resistance: 6.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        DIORITE => BlockProps { id: DIORITE, name: "minecraft:diorite", hardness: 1.5, resistance: 6.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        ANDESITE => BlockProps { id: ANDESITE, name: "minecraft:andesite", hardness: 1.5, resistance: 6.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        GRASS_BLOCK => BlockProps { id: GRASS_BLOCK, name: "minecraft:grass_block", hardness: 0.6, resistance: 0.6, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Shovel, min_tool_tier: 0 },
        DIRT => BlockProps { id: DIRT, name: "minecraft:dirt", hardness: 0.5, resistance: 0.5, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Shovel, min_tool_tier: 0 },
        COBBLESTONE => BlockProps { id: COBBLESTONE, name: "minecraft:cobblestone", hardness: 2.0, resistance: 6.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        OAK_PLANKS => BlockProps { id: OAK_PLANKS, name: "minecraft:oak_planks", hardness: 2.0, resistance: 3.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Axe, min_tool_tier: 0 },
        BEDROCK => BlockProps { id: BEDROCK, name: "minecraft:bedrock", hardness: -1.0, resistance: 3600000.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 255 },
        WATER => BlockProps { id: WATER, name: "minecraft:water", hardness: 100.0, resistance: 100.0, light_emission: 0, light_opacity: 1, solid: false, liquid: true, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 255 },
        LAVA => BlockProps { id: LAVA, name: "minecraft:lava", hardness: 100.0, resistance: 100.0, light_emission: 15, light_opacity: 1, solid: false, liquid: true, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 255 },
        SAND => BlockProps { id: SAND, name: "minecraft:sand", hardness: 0.5, resistance: 0.5, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: true, preferred_tool: ToolKind.Shovel, min_tool_tier: 0 },
        GRAVEL => BlockProps { id: GRAVEL, name: "minecraft:gravel", hardness: 0.6, resistance: 0.6, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: true, preferred_tool: ToolKind.Shovel, min_tool_tier: 0 },
        GOLD_ORE => BlockProps { id: GOLD_ORE, name: "minecraft:gold_ore", hardness: 3.0, resistance: 3.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 3 },
        IRON_ORE => BlockProps { id: IRON_ORE, name: "minecraft:iron_ore", hardness: 3.0, resistance: 3.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 2 },
        COAL_ORE => BlockProps { id: COAL_ORE, name: "minecraft:coal_ore", hardness: 3.0, resistance: 3.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        OAK_LOG => BlockProps { id: OAK_LOG, name: "minecraft:oak_log", hardness: 2.0, resistance: 2.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Axe, min_tool_tier: 0 },
        OAK_LEAVES => BlockProps { id: OAK_LEAVES, name: "minecraft:oak_leaves", hardness: 0.2, resistance: 0.2, light_emission: 0, light_opacity: 1, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Shears, min_tool_tier: 0 },
        GLASS => BlockProps { id: GLASS, name: "minecraft:glass", hardness: 0.3, resistance: 0.3, light_emission: 0, light_opacity: 0, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        TORCH => BlockProps { id: TORCH, name: "minecraft:torch", hardness: 0.0, resistance: 0.0, light_emission: 14, light_opacity: 0, solid: false, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        CHEST => BlockProps { id: CHEST, name: "minecraft:chest", hardness: 2.5, resistance: 2.5, light_emission: 0, light_opacity: 0, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Axe, min_tool_tier: 0 },
        CRAFTING_TABLE => BlockProps { id: CRAFTING_TABLE, name: "minecraft:crafting_table", hardness: 2.5, resistance: 2.5, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Axe, min_tool_tier: 0 },
        FURNACE => BlockProps { id: FURNACE, name: "minecraft:furnace", hardness: 3.5, resistance: 3.5, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        FURNACE_LIT => BlockProps { id: FURNACE_LIT, name: "minecraft:furnace", hardness: 3.5, resistance: 3.5, light_emission: 13, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        DIAMOND_ORE => BlockProps { id: DIAMOND_ORE, name: "minecraft:diamond_ore", hardness: 3.0, resistance: 3.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 3 },
        OBSIDIAN => BlockProps { id: OBSIDIAN, name: "minecraft:obsidian", hardness: 50.0, resistance: 1200.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 4 },
        GLOWSTONE => BlockProps { id: GLOWSTONE, name: "minecraft:glowstone", hardness: 0.3, resistance: 0.3, light_emission: 15, light_opacity: 0, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        SNOW_BLOCK => BlockProps { id: SNOW_BLOCK, name: "minecraft:snow_block", hardness: 0.2, resistance: 0.2, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Shovel, min_tool_tier: 1 },
        DEEPSLATE => BlockProps { id: DEEPSLATE, name: "minecraft:deepslate", hardness: 3.0, resistance: 6.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        NETHERRACK => BlockProps { id: NETHERRACK, name: "minecraft:netherrack", hardness: 0.4, resistance: 0.4, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        SOUL_SAND => BlockProps { id: SOUL_SAND, name: "minecraft:soul_sand", hardness: 0.5, resistance: 0.5, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Shovel, min_tool_tier: 0 },
        END_STONE => BlockProps { id: END_STONE, name: "minecraft:end_stone", hardness: 3.0, resistance: 9.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 1 },
        ICE => BlockProps { id: ICE, name: "minecraft:ice", hardness: 0.5, resistance: 0.5, light_emission: 0, light_opacity: 1, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 0 },
        FARMLAND => BlockProps { id: FARMLAND, name: "minecraft:farmland", hardness: 0.6, resistance: 0.6, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Shovel, min_tool_tier: 0 },
        WHEAT => BlockProps { id: WHEAT, name: "minecraft:wheat", hardness: 0.0, resistance: 0.0, light_emission: 0, light_opacity: 0, solid: false, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        SUGAR_CANE => BlockProps { id: SUGAR_CANE, name: "minecraft:sugar_cane", hardness: 0.0, resistance: 0.0, light_emission: 0, light_opacity: 0, solid: false, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        CACTUS => BlockProps { id: CACTUS, name: "minecraft:cactus", hardness: 0.4, resistance: 0.4, light_emission: 0, light_opacity: 0, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        REDSTONE_WIRE => BlockProps { id: REDSTONE_WIRE, name: "minecraft:redstone_wire", hardness: 0.0, resistance: 0.0, light_emission: 0, light_opacity: 0, solid: false, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        REDSTONE_TORCH => BlockProps { id: REDSTONE_TORCH, name: "minecraft:redstone_torch", hardness: 0.0, resistance: 0.0, light_emission: 7, light_opacity: 0, solid: false, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        REDSTONE_LAMP => BlockProps { id: REDSTONE_LAMP, name: "minecraft:redstone_lamp", hardness: 0.3, resistance: 0.3, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        REDSTONE_LAMP_LIT => BlockProps { id: REDSTONE_LAMP_LIT, name: "minecraft:redstone_lamp", hardness: 0.3, resistance: 0.3, light_emission: 15, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        TNT => BlockProps { id: TNT, name: "minecraft:tnt", hardness: 0.0, resistance: 0.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        SHORT_GRASS => BlockProps { id: SHORT_GRASS, name: "minecraft:short_grass", hardness: 0.0, resistance: 0.0, light_emission: 0, light_opacity: 0, solid: false, liquid: false, gravity: false, preferred_tool: ToolKind.None, min_tool_tier: 0 },
        _ => BlockProps { id: id, name: "minecraft:stone", hardness: 1.5, resistance: 6.0, light_emission: 0, light_opacity: 15, solid: true, liquid: false, gravity: false, preferred_tool: ToolKind.Pickaxe, min_tool_tier: 0 },
    };
}

fn id_by_name(name: const u8[:]) -> u16 {
    if name == "minecraft:air" || name == "air" { return AIR; }
    if name == "minecraft:stone" || name == "stone" { return STONE; }
    if name == "minecraft:grass_block" || name == "grass_block" { return GRASS_BLOCK; }
    if name == "minecraft:dirt" || name == "dirt" { return DIRT; }
    if name == "minecraft:cobblestone" || name == "cobblestone" { return COBBLESTONE; }
    if name == "minecraft:oak_planks" || name == "oak_planks" { return OAK_PLANKS; }
    if name == "minecraft:bedrock" || name == "bedrock" { return BEDROCK; }
    if name == "minecraft:water" || name == "water" { return WATER; }
    if name == "minecraft:lava" || name == "lava" { return LAVA; }
    if name == "minecraft:sand" || name == "sand" { return SAND; }
    if name == "minecraft:gravel" || name == "gravel" { return GRAVEL; }
    if name == "minecraft:gold_ore" || name == "gold_ore" { return GOLD_ORE; }
    if name == "minecraft:iron_ore" || name == "iron_ore" { return IRON_ORE; }
    if name == "minecraft:coal_ore" || name == "coal_ore" { return COAL_ORE; }
    if name == "minecraft:oak_log" || name == "oak_log" { return OAK_LOG; }
    if name == "minecraft:oak_leaves" || name == "oak_leaves" { return OAK_LEAVES; }
    if name == "minecraft:glass" || name == "glass" { return GLASS; }
    if name == "minecraft:torch" || name == "torch" { return TORCH; }
    if name == "minecraft:chest" || name == "chest" { return CHEST; }
    if name == "minecraft:crafting_table" || name == "crafting_table" { return CRAFTING_TABLE; }
    if name == "minecraft:diamond_ore" || name == "diamond_ore" { return DIAMOND_ORE; }
    if name == "minecraft:obsidian" || name == "obsidian" { return OBSIDIAN; }
    if name == "minecraft:glowstone" || name == "glowstone" { return GLOWSTONE; }
    if name == "minecraft:snow_block" || name == "snow_block" { return SNOW_BLOCK; }
    if name == "minecraft:deepslate" || name == "deepslate" { return DEEPSLATE; }
    return AIR;
}

fn is_solid(id: u16) -> bool { return props(id).solid; }
fn is_air(id: u16) -> bool { return id == AIR; }
fn is_liquid(id: u16) -> bool { return props(id).liquid; }
fn has_gravity(id: u16) -> bool { return props(id).gravity; }
fn light_emission(id: u16) -> u8 { return props(id).light_emission; }
fn light_opacity(id: u16) -> u8 { return props(id).light_opacity; }

fn can_harvest(id: u16, tool: ToolKind, tier: u8) -> bool {
    let p = props(id);
    if p.hardness < 0.0 { return false; }
    if p.min_tool_tier == 0 { return true; }
    let kind_ok = match p.preferred_tool {
        None => true,
        Pickaxe => match tool { Pickaxe => true, _ => false },
        Axe => match tool { Axe => true, _ => false },
        Shovel => match tool { Shovel => true, _ => false },
        Sword => match tool { Sword => true, _ => false },
        Shears => match tool { Shears => true, _ => false },
    };
    return kind_ok && tier >= p.min_tool_tier;
}

// Vanilla break time in ticks (20 ticks = 1 second). Returns -1 if unbreakable.
fn break_ticks(id: u16, tool: ToolKind, tier: u8, speed_mult: f32) -> i32 {
    let p = props(id);
    if p.hardness < 0.0 { return -1; }
    if p.hardness == 0.0 { return 1; }
    let harvestable = can_harvest(id, tool, tier);
    let divisor = if harvestable { 30.0 } else { 100.0 };
    let spd = if speed_mult > 1.0 { speed_mult } else { 1.0 };
    let dmg_per_tick = spd / (p.hardness * divisor);
    if dmg_per_tick >= 1.0 { return 1; }
    let ticks = (1.0 / dmg_per_tick) as i32 + 1;
    return ticks;
}
