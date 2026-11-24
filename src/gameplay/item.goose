// Edition-agnostic vanilla item registry and flat ItemStack value type.
namespace item;

import std;
import gameplay.blocks;

const ITEM_AIR:                u16 = 0;
const ITEM_STONE:              u16 = 1;
const ITEM_GRASS_BLOCK:        u16 = 2;
const ITEM_DIRT:               u16 = 3;
const ITEM_COBBLESTONE:        u16 = 4;
const ITEM_OAK_PLANKS:         u16 = 5;
const ITEM_SAND:               u16 = 12;
const ITEM_GRAVEL:             u16 = 13;
const ITEM_OAK_LOG:            u16 = 17;
const ITEM_GLASS:              u16 = 20;
const ITEM_TNT:                u16 = 46;
const ITEM_TORCH:              u16 = 50;
const ITEM_CHEST:              u16 = 54;
const ITEM_CRAFTING_TABLE:     u16 = 58;
const ITEM_FURNACE:            u16 = 61;
const ITEM_REDSTONE_TORCH:     u16 = 76;
const ITEM_REDSTONE_LAMP:      u16 = 123;
const ITEM_REDSTONE:           u16 = 331;
const ITEM_IRON_SHOVEL:        u16 = 256;
const ITEM_IRON_PICKAXE:       u16 = 257;
const ITEM_IRON_AXE:           u16 = 258;
const ITEM_APPLE:              u16 = 260;
const ITEM_COAL:               u16 = 263;
const ITEM_DIAMOND:            u16 = 264;
const ITEM_RAW_IRON:           u16 = 265;
const ITEM_RAW_GOLD:           u16 = 266;
const ITEM_IRON_SWORD:         u16 = 267;
const ITEM_WOODEN_SWORD:       u16 = 268;
const ITEM_WOODEN_SHOVEL:      u16 = 269;
const ITEM_WOODEN_PICKAXE:     u16 = 270;
const ITEM_WOODEN_AXE:         u16 = 271;
const ITEM_STONE_SWORD:        u16 = 272;
const ITEM_STONE_SHOVEL:       u16 = 273;
const ITEM_STONE_PICKAXE:      u16 = 274;
const ITEM_STONE_AXE:          u16 = 275;
const ITEM_DIAMOND_SWORD:      u16 = 276;
const ITEM_DIAMOND_SHOVEL:     u16 = 277;
const ITEM_DIAMOND_PICKAXE:    u16 = 278;
const ITEM_DIAMOND_AXE:        u16 = 279;
const ITEM_STICK:              u16 = 280;
const ITEM_WHEAT:              u16 = 296;
const ITEM_BREAD:              u16 = 297;
const ITEM_DIAMOND_HELMET:     u16 = 310;
const ITEM_DIAMOND_CHESTPLATE: u16 = 311;
const ITEM_DIAMOND_LEGGINGS:   u16 = 312;
const ITEM_DIAMOND_BOOTS:      u16 = 313;
const ITEM_COOKED_BEEF:        u16 = 364;
const ITEM_IRON_INGOT:         u16 = 2650;
const ITEM_GOLD_INGOT:         u16 = 2660;

struct ItemProps {
    id:              u16,
    name:            u8[..32],
    max_stack:       u8,
    tool_kind:       blocks::ToolKind,
    tool_tier:       u8,
    mine_speed:      f32,
    attack_damage:   f64,
    armor_points:    f64,
    armor_toughness: f64,
    food_points:     i32,
    food_saturation: f32,
    places_block:    u16,
}

struct ItemStack {
    item_id:    u16 = 0,
    count:      u8  = 0,
    durability: i16 = 0,
}

fn empty_stack() -> ItemStack {
    return ItemStack { item_id: 0, count: 0, durability: 0 };
}

fn is_empty(s: ItemStack) -> bool {
    return s.item_id == ITEM_AIR || s.count == 0;
}

fn props(id: u16) -> ItemProps {
    return match id {
        ITEM_STONE => ItemProps { id: id, name: "minecraft:stone", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::STONE },
        ITEM_GRASS_BLOCK => ItemProps { id: id, name: "minecraft:grass_block", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::GRASS_BLOCK },
        ITEM_DIRT => ItemProps { id: id, name: "minecraft:dirt", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::DIRT },
        ITEM_COBBLESTONE => ItemProps { id: id, name: "minecraft:cobblestone", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::COBBLESTONE },
        ITEM_OAK_PLANKS => ItemProps { id: id, name: "minecraft:oak_planks", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::OAK_PLANKS },
        ITEM_SAND => ItemProps { id: id, name: "minecraft:sand", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::SAND },
        ITEM_GRAVEL => ItemProps { id: id, name: "minecraft:gravel", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::GRAVEL },
        ITEM_OAK_LOG => ItemProps { id: id, name: "minecraft:oak_log", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::OAK_LOG },
        ITEM_GLASS => ItemProps { id: id, name: "minecraft:glass", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::GLASS },
        ITEM_TORCH => ItemProps { id: id, name: "minecraft:torch", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::TORCH },
        ITEM_CHEST => ItemProps { id: id, name: "minecraft:chest", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::CHEST },
        ITEM_CRAFTING_TABLE => ItemProps { id: id, name: "minecraft:crafting_table", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::CRAFTING_TABLE },
        ITEM_FURNACE => ItemProps { id: id, name: "minecraft:furnace", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::FURNACE },
        ITEM_TNT => ItemProps { id: id, name: "minecraft:tnt", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::TNT },
        ITEM_REDSTONE => ItemProps { id: id, name: "minecraft:redstone", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::REDSTONE_WIRE },
        ITEM_REDSTONE_TORCH => ItemProps { id: id, name: "minecraft:redstone_torch", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::REDSTONE_TORCH },
        ITEM_REDSTONE_LAMP => ItemProps { id: id, name: "minecraft:redstone_lamp", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::REDSTONE_LAMP },
        ITEM_STICK => ItemProps { id: id, name: "minecraft:stick", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_DIAMOND => ItemProps { id: id, name: "minecraft:diamond", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_COAL => ItemProps { id: id, name: "minecraft:coal", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_RAW_IRON => ItemProps { id: id, name: "minecraft:raw_iron", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_RAW_GOLD => ItemProps { id: id, name: "minecraft:raw_gold", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_IRON_INGOT => ItemProps { id: id, name: "minecraft:iron_ingot", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_GOLD_INGOT => ItemProps { id: id, name: "minecraft:gold_ingot", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_WHEAT => ItemProps { id: id, name: "minecraft:wheat", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_BREAD => ItemProps { id: id, name: "minecraft:bread", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 5, food_saturation: 6.0, places_block: blocks::AIR },
        ITEM_WOODEN_SWORD => ItemProps { id: id, name: "minecraft:wooden_sword", max_stack: 1, tool_kind: blocks::ToolKind.Sword, tool_tier: 1, mine_speed: 1.5, attack_damage: 4.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_STONE_SWORD => ItemProps { id: id, name: "minecraft:stone_sword", max_stack: 1, tool_kind: blocks::ToolKind.Sword, tool_tier: 2, mine_speed: 1.5, attack_damage: 5.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_IRON_SWORD => ItemProps { id: id, name: "minecraft:iron_sword", max_stack: 1, tool_kind: blocks::ToolKind.Sword, tool_tier: 3, mine_speed: 1.5, attack_damage: 6.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_DIAMOND_SWORD => ItemProps { id: id, name: "minecraft:diamond_sword", max_stack: 1, tool_kind: blocks::ToolKind.Sword, tool_tier: 4, mine_speed: 1.5, attack_damage: 7.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_WOODEN_PICKAXE => ItemProps { id: id, name: "minecraft:wooden_pickaxe", max_stack: 1, tool_kind: blocks::ToolKind.Pickaxe, tool_tier: 1, mine_speed: 2.0, attack_damage: 2.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_STONE_PICKAXE => ItemProps { id: id, name: "minecraft:stone_pickaxe", max_stack: 1, tool_kind: blocks::ToolKind.Pickaxe, tool_tier: 2, mine_speed: 4.0, attack_damage: 3.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_IRON_PICKAXE => ItemProps { id: id, name: "minecraft:iron_pickaxe", max_stack: 1, tool_kind: blocks::ToolKind.Pickaxe, tool_tier: 3, mine_speed: 6.0, attack_damage: 4.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_DIAMOND_PICKAXE => ItemProps { id: id, name: "minecraft:diamond_pickaxe", max_stack: 1, tool_kind: blocks::ToolKind.Pickaxe, tool_tier: 4, mine_speed: 8.0, attack_damage: 5.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_WOODEN_AXE => ItemProps { id: id, name: "minecraft:wooden_axe", max_stack: 1, tool_kind: blocks::ToolKind.Axe, tool_tier: 1, mine_speed: 2.0, attack_damage: 7.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_STONE_AXE => ItemProps { id: id, name: "minecraft:stone_axe", max_stack: 1, tool_kind: blocks::ToolKind.Axe, tool_tier: 2, mine_speed: 4.0, attack_damage: 9.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_IRON_AXE => ItemProps { id: id, name: "minecraft:iron_axe", max_stack: 1, tool_kind: blocks::ToolKind.Axe, tool_tier: 3, mine_speed: 6.0, attack_damage: 9.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_DIAMOND_AXE => ItemProps { id: id, name: "minecraft:diamond_axe", max_stack: 1, tool_kind: blocks::ToolKind.Axe, tool_tier: 4, mine_speed: 8.0, attack_damage: 9.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_WOODEN_SHOVEL => ItemProps { id: id, name: "minecraft:wooden_shovel", max_stack: 1, tool_kind: blocks::ToolKind.Shovel, tool_tier: 1, mine_speed: 2.0, attack_damage: 2.5, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_STONE_SHOVEL => ItemProps { id: id, name: "minecraft:stone_shovel", max_stack: 1, tool_kind: blocks::ToolKind.Shovel, tool_tier: 2, mine_speed: 4.0, attack_damage: 3.5, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_IRON_SHOVEL => ItemProps { id: id, name: "minecraft:iron_shovel", max_stack: 1, tool_kind: blocks::ToolKind.Shovel, tool_tier: 3, mine_speed: 6.0, attack_damage: 4.5, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_DIAMOND_SHOVEL => ItemProps { id: id, name: "minecraft:diamond_shovel", max_stack: 1, tool_kind: blocks::ToolKind.Shovel, tool_tier: 4, mine_speed: 8.0, attack_damage: 5.5, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_APPLE => ItemProps { id: id, name: "minecraft:apple", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 4, food_saturation: 2.4, places_block: blocks::AIR },
        ITEM_COOKED_BEEF => ItemProps { id: id, name: "minecraft:cooked_beef", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 8, food_saturation: 12.8, places_block: blocks::AIR },
        ITEM_DIAMOND_HELMET => ItemProps { id: id, name: "minecraft:diamond_helmet", max_stack: 1, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 3.0, armor_toughness: 2.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_DIAMOND_CHESTPLATE => ItemProps { id: id, name: "minecraft:diamond_chestplate", max_stack: 1, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 8.0, armor_toughness: 2.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_DIAMOND_LEGGINGS => ItemProps { id: id, name: "minecraft:diamond_leggings", max_stack: 1, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 6.0, armor_toughness: 2.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        ITEM_DIAMOND_BOOTS => ItemProps { id: id, name: "minecraft:diamond_boots", max_stack: 1, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 3.0, armor_toughness: 2.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
        _ => ItemProps { id: ITEM_AIR, name: "minecraft:air", max_stack: 64, tool_kind: blocks::ToolKind.None, tool_tier: 0, mine_speed: 1.0, attack_damage: 1.0, armor_points: 0.0, armor_toughness: 0.0, food_points: 0, food_saturation: 0.0, places_block: blocks::AIR },
    };
}

fn id_by_name(name: const u8[:]) -> u16 {
    if name == "stone" || name == "minecraft:stone" { return ITEM_STONE; }
    if name == "grass_block" || name == "minecraft:grass_block" { return ITEM_GRASS_BLOCK; }
    if name == "dirt" || name == "minecraft:dirt" { return ITEM_DIRT; }
    if name == "cobblestone" || name == "minecraft:cobblestone" { return ITEM_COBBLESTONE; }
    if name == "oak_planks" || name == "minecraft:oak_planks" { return ITEM_OAK_PLANKS; }
    if name == "sand" || name == "minecraft:sand" { return ITEM_SAND; }
    if name == "gravel" || name == "minecraft:gravel" { return ITEM_GRAVEL; }
    if name == "oak_log" || name == "minecraft:oak_log" { return ITEM_OAK_LOG; }
    if name == "glass" || name == "minecraft:glass" { return ITEM_GLASS; }
    if name == "torch" || name == "minecraft:torch" { return ITEM_TORCH; }
    if name == "chest" || name == "minecraft:chest" { return ITEM_CHEST; }
    if name == "crafting_table" || name == "minecraft:crafting_table" { return ITEM_CRAFTING_TABLE; }
    if name == "furnace" || name == "minecraft:furnace" { return ITEM_FURNACE; }
    if name == "tnt" || name == "minecraft:tnt" { return ITEM_TNT; }
    if name == "redstone" || name == "minecraft:redstone" { return ITEM_REDSTONE; }
    if name == "redstone_torch" || name == "minecraft:redstone_torch" { return ITEM_REDSTONE_TORCH; }
    if name == "redstone_lamp" || name == "minecraft:redstone_lamp" { return ITEM_REDSTONE_LAMP; }
    if name == "stick" || name == "minecraft:stick" { return ITEM_STICK; }
    if name == "coal" || name == "minecraft:coal" { return ITEM_COAL; }
    if name == "diamond" || name == "minecraft:diamond" { return ITEM_DIAMOND; }
    if name == "raw_iron" || name == "minecraft:raw_iron" { return ITEM_RAW_IRON; }
    if name == "raw_gold" || name == "minecraft:raw_gold" { return ITEM_RAW_GOLD; }
    if name == "iron_ingot" || name == "minecraft:iron_ingot" { return ITEM_IRON_INGOT; }
    if name == "gold_ingot" || name == "minecraft:gold_ingot" { return ITEM_GOLD_INGOT; }
    if name == "wheat" || name == "minecraft:wheat" { return ITEM_WHEAT; }
    if name == "bread" || name == "minecraft:bread" { return ITEM_BREAD; }
    if name == "apple" || name == "minecraft:apple" { return ITEM_APPLE; }
    if name == "cooked_beef" || name == "minecraft:cooked_beef" { return ITEM_COOKED_BEEF; }
    if name == "wooden_sword" || name == "minecraft:wooden_sword" { return ITEM_WOODEN_SWORD; }
    if name == "stone_sword" || name == "minecraft:stone_sword" { return ITEM_STONE_SWORD; }
    if name == "iron_sword" || name == "minecraft:iron_sword" { return ITEM_IRON_SWORD; }
    if name == "diamond_sword" || name == "minecraft:diamond_sword" { return ITEM_DIAMOND_SWORD; }
    if name == "wooden_pickaxe" || name == "minecraft:wooden_pickaxe" { return ITEM_WOODEN_PICKAXE; }
    if name == "stone_pickaxe" || name == "minecraft:stone_pickaxe" { return ITEM_STONE_PICKAXE; }
    if name == "iron_pickaxe" || name == "minecraft:iron_pickaxe" { return ITEM_IRON_PICKAXE; }
    if name == "diamond_pickaxe" || name == "minecraft:diamond_pickaxe" { return ITEM_DIAMOND_PICKAXE; }
    if name == "diamond_helmet" || name == "minecraft:diamond_helmet" { return ITEM_DIAMOND_HELMET; }
    if name == "diamond_chestplate" || name == "minecraft:diamond_chestplate" { return ITEM_DIAMOND_CHESTPLATE; }
    if name == "diamond_leggings" || name == "minecraft:diamond_leggings" { return ITEM_DIAMOND_LEGGINGS; }
    if name == "diamond_boots" || name == "minecraft:diamond_boots" { return ITEM_DIAMOND_BOOTS; }
    return ITEM_AIR;
}
