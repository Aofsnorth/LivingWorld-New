// Edition-agnostic 2x2 and 3x3 vanilla survival crafting recipe engine (shaped + shapeless).
// Uses symbolic item constants and item::id_by_name lookups so recipes scale automatically
// as the full item registry expands.
namespace crafting;

import std;
import gameplay.item;

struct NormGrid {
    w:     i32    = 0,
    h:     i32    = 0,
    cells: u16[9] = [0; 9],
}

fn named(name: const u8[:]) -> u16 {
    return item::id_by_name(name);
}

fn is_named(id: u16, name: const u8[:]) -> bool {
    if id == item::ITEM_AIR { return false; }
    let target = item::id_by_name(name);
    return target != item::ITEM_AIR && id == target;
}

fn stack_named(name: const u8[:], count: u8) -> item::ItemStack {
    let id = item::id_by_name(name);
    if id == item::ITEM_AIR { return item::empty_stack(); }
    return item::ItemStack { item_id: id, count: count };
}

fn is_any_plank(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    if id == item::ITEM_OAK_PLANKS { return true; }
    return is_named(id, "minecraft:spruce_planks")
        || is_named(id, "minecraft:birch_planks")
        || is_named(id, "minecraft:jungle_planks")
        || is_named(id, "minecraft:acacia_planks")
        || is_named(id, "minecraft:dark_oak_planks")
        || is_named(id, "minecraft:mangrove_planks")
        || is_named(id, "minecraft:cherry_planks")
        || is_named(id, "minecraft:bamboo_planks")
        || is_named(id, "minecraft:crimson_planks")
        || is_named(id, "minecraft:warped_planks");
}

fn is_any_log(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    if id == item::ITEM_OAK_LOG { return true; }
    return is_named(id, "minecraft:spruce_log")
        || is_named(id, "minecraft:birch_log")
        || is_named(id, "minecraft:jungle_log")
        || is_named(id, "minecraft:acacia_log")
        || is_named(id, "minecraft:dark_oak_log")
        || is_named(id, "minecraft:mangrove_log")
        || is_named(id, "minecraft:cherry_log");
}

fn planks_for_log(id: u16) -> u16 {
    if id == item::ITEM_OAK_LOG { return item::ITEM_OAK_PLANKS; }
    if is_named(id, "minecraft:spruce_log") { return named("minecraft:spruce_planks"); }
    if is_named(id, "minecraft:birch_log") { return named("minecraft:birch_planks"); }
    if is_named(id, "minecraft:jungle_log") { return named("minecraft:jungle_planks"); }
    if is_named(id, "minecraft:acacia_log") { return named("minecraft:acacia_planks"); }
    if is_named(id, "minecraft:dark_oak_log") { return named("minecraft:dark_oak_planks"); }
    if is_named(id, "minecraft:mangrove_log") { return named("minecraft:mangrove_planks"); }
    if is_named(id, "minecraft:cherry_log") { return named("minecraft:cherry_planks"); }
    return item::ITEM_AIR;
}

fn is_coal_or_charcoal(id: u16) -> bool {
    return id == item::ITEM_COAL || is_named(id, "minecraft:charcoal");
}

fn is_stone_tool_mat(id: u16) -> bool {
    return id == item::ITEM_COBBLESTONE
        || is_named(id, "minecraft:cobbled_deepslate")
        || is_named(id, "minecraft:blackstone");
}

// Trim empty outer rows & columns so shaped recipes match anywhere in a 2x2 or 3x3 grid.
fn normalize(grid: const u16[:], width: i32, height: i32) -> NormGrid {
    var out = NormGrid {};
    if width <= 0 || height <= 0 || width > 3 || height > 3 { return out; }
    if grid.len < (width as i64) * height { return out; }

    var min_x = width;
    var max_x: i32 = -1;
    var min_y = height;
    var max_y: i32 = -1;
    for y in height {
        for x in width {
            let v = grid[(y as i64) * width + x];
            if v != item::ITEM_AIR {
                if x < min_x { min_x = x; }
                if x > max_x { max_x = x; }
                if y < min_y { min_y = y; }
                if y > max_y { max_y = y; }
            }
        }
    }
    if max_x < min_x || max_y < min_y { return out; }

    out.w = max_x - min_x + 1;
    out.h = max_y - min_y + 1;
    for dy in out.h {
        for dx in out.w {
            out.cells[(dy as i64) * out.w + dx] = grid[((min_y + dy) as i64) * width + (min_x + dx)];
        }
    }
    return out;
}

fn tool_pickaxe_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_PICKAXE; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_PICKAXE; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_PICKAXE; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_pickaxe"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_PICKAXE; }
    return item::ITEM_AIR;
}

fn tool_sword_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_SWORD; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_SWORD; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_SWORD; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_sword"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_SWORD; }
    return item::ITEM_AIR;
}

fn tool_shovel_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_SHOVEL; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_SHOVEL; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_SHOVEL; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_shovel"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_SHOVEL; }
    return item::ITEM_AIR;
}

fn tool_axe_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_AXE; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_AXE; }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_AXE; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_axe"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_AXE; }
    return item::ITEM_AIR;
}

fn tool_hoe_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return named("minecraft:wooden_hoe"); }
    if is_stone_tool_mat(mat) { return named("minecraft:stone_hoe"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_hoe"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_hoe"); }
    if mat == item::ITEM_DIAMOND { return named("minecraft:diamond_hoe"); }
    return item::ITEM_AIR;
}

fn armor_helmet_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_helmet"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_helmet"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_helmet"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_HELMET; }
    return item::ITEM_AIR;
}

fn armor_chestplate_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_chestplate"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_chestplate"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_chestplate"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_CHESTPLATE; }
    return item::ITEM_AIR;
}

fn armor_leggings_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_leggings"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_leggings"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_leggings"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_LEGGINGS; }
    return item::ITEM_AIR;
}

fn armor_boots_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_boots"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_boots"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_boots"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_BOOTS; }
    return item::ITEM_AIR;
}

fn storage_block_for_9(mat: u16) -> u16 {
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_block"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:gold_block"); }
    if mat == item::ITEM_DIAMOND { return named("minecraft:diamond_block"); }
    if mat == item::ITEM_COAL { return named("minecraft:coal_block"); }
    if mat == item::ITEM_REDSTONE { return named("minecraft:redstone_block"); }
    if mat == item::ITEM_WHEAT { return named("minecraft:hay_block"); }
    if is_named(mat, "minecraft:emerald") { return named("minecraft:emerald_block"); }
    if is_named(mat, "minecraft:lapis_lazuli") { return named("minecraft:lapis_block"); }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_block"); }
    if is_named(mat, "minecraft:netherite_ingot") { return named("minecraft:netherite_block"); }
    if is_named(mat, "minecraft:bone_meal") { return named("minecraft:bone_block"); }
    return item::ITEM_AIR;
}

fn unpack_storage_block(blk: u16) -> u16 {
    if is_named(blk, "minecraft:iron_block") { return item::ITEM_IRON_INGOT; }
    if is_named(blk, "minecraft:gold_block") { return item::ITEM_GOLD_INGOT; }
    if is_named(blk, "minecraft:diamond_block") { return item::ITEM_DIAMOND; }
    if is_named(blk, "minecraft:coal_block") { return item::ITEM_COAL; }
    if is_named(blk, "minecraft:redstone_block") { return item::ITEM_REDSTONE; }
    if is_named(blk, "minecraft:hay_block") { return item::ITEM_WHEAT; }
    if is_named(blk, "minecraft:emerald_block") { return named("minecraft:emerald"); }
    if is_named(blk, "minecraft:lapis_block") { return named("minecraft:lapis_lazuli"); }
    if is_named(blk, "minecraft:copper_block") { return named("minecraft:copper_ingot"); }
    if is_named(blk, "minecraft:netherite_block") { return named("minecraft:netherite_ingot"); }
    if is_named(blk, "minecraft:bone_block") { return named("minecraft:bone_meal"); }
    return item::ITEM_AIR;
}

// Match shapeless vanilla recipes regardless of cell placement.
