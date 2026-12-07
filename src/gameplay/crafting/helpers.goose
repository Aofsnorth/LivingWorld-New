// Edition-agnostic 2x2 and 3x3 vanilla survival crafting recipe helpers (Java 26.3).
// Uses symbolic item constants and item::id_by_name lookups so recipes scale automatically
// across all 16 dye colors, wood variants (including Wilderness Bound poplar_*), and pottery sherds.
//
// Public invariants:
// - Pure deterministic helpers with zero hardcoded variant IDs; `ITEM_AIR` inputs always return `false` / `ITEM_AIR` / empty stack.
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
    if count == 0 { return item::empty_stack(); }
    let id = item::id_by_name(name);
    if id == item::ITEM_AIR { return item::empty_stack(); }
    return item::ItemStack { item_id: id, count: count };
}

// Replace `old_suffix` with `new_suffix` on item `id`'s registry name and look up the resulting item ID.
fn replace_suffix_item(id: u16, old_suffix: const u8[:], new_suffix: const u8[:]) -> u16 {
    if id == item::ITEM_AIR || old_suffix.len == 0 { return item::ITEM_AIR; }
    var name: u8[>..] = [];
    item::append_name(id, name);
    if name == "minecraft:air" || !item::has_suffix(name, old_suffix) { return item::ITEM_AIR; }
    let stem_len = name.len - old_suffix.len;
    var out: u8[>..] = [];
    for i in stem_len { out.push(name[i]); }
    out.append(new_suffix);
    return item::id_by_name(out);
}

fn is_any_plank(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    if id == item::ITEM_OAK_PLANKS { return true; }
    var name: u8[>..] = [];
    item::append_name(id, name);
    return item::has_suffix(name, "_planks");
}

fn is_any_log(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    if id == item::ITEM_OAK_LOG { return true; }
    var name: u8[>..] = [];
    item::append_name(id, name);
    if name == "minecraft:mushroom_stem" { return false; }
    return item::has_suffix(name, "_log")
        || item::has_suffix(name, "_wood")
        || item::has_suffix(name, "_stem")
        || item::has_suffix(name, "_hyphae");
}

fn planks_for_log(id: u16) -> u16 {
    if id == item::ITEM_AIR { return item::ITEM_AIR; }
    if id == item::ITEM_OAK_LOG { return item::ITEM_OAK_PLANKS; }
    var name: u8[>..] = [];
    item::append_name(id, name);
    if !item::has_prefix(name, "minecraft:") { return item::ITEM_AIR; }

    var start: i64 = 10; // len("minecraft:")
    if item::has_prefix(name, "minecraft:stripped_") {
        start = 19; // len("minecraft:stripped_")
    }

    var end = name.len;
    if item::has_suffix(name, "_log") {
        end -= 4;
    } else if item::has_suffix(name, "_wood") {
        end -= 5;
    } else if item::has_suffix(name, "_stem") {
        end -= 5;
    } else if item::has_suffix(name, "_hyphae") {
        end -= 7;
    } else {
        return item::ITEM_AIR;
    }
    if end <= start { return item::ITEM_AIR; }

    var out: u8[>..] = [];
    out.append("minecraft:");
    var i = start;
    while i < end {
        out.push(name[i]);
        i++;
    }
    out.append("_planks");
    return item::id_by_name(out);
}

// Resolve a wood-specific crafted item from identical planks (e.g., poplar_planks + "_slab" -> poplar_slab,
// bamboo_planks + "_boat" -> bamboo_raft). Mixed planks and non-existent variants (e.g., Nether boats) return empty.
fn wood_variant_stack(plank_id: u16, all_same: bool, suffix: const u8[:], count: u8) -> item::ItemStack {
    if !all_same || plank_id == item::ITEM_AIR || count == 0 { return item::empty_stack(); }
    if suffix == "_boat" {
        if is_named(plank_id, "minecraft:bamboo_planks") {
            return stack_named("minecraft:bamboo_raft", count);
        }
        if is_named(plank_id, "minecraft:crimson_planks") || is_named(plank_id, "minecraft:warped_planks") {
            return item::empty_stack();
        }
    }
    let specific = replace_suffix_item(plank_id, "_planks", suffix);
    if specific != item::ITEM_AIR {
        return item::ItemStack { item_id: specific, count: count };
    }
    return item::empty_stack();
}

fn is_pot_ingredient(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    if is_named(id, "minecraft:brick") { return true; }
    var name: u8[>..] = [];
    item::append_name(id, name);
    return item::has_suffix(name, "_pottery_sherd");
}

fn is_any_cushion(id: u16) -> bool {
    if id == item::ITEM_AIR { return false; }
    var name: u8[>..] = [];
    item::append_name(id, name);
    return item::has_suffix(name, "_cushion");
}

fn is_coal_or_charcoal(id: u16) -> bool {
    return id == item::ITEM_COAL || is_named(id, "minecraft:charcoal");
}

fn is_stone_tool_mat(id: u16) -> bool {
    return id == item::ITEM_COBBLESTONE
        || is_named(id, "minecraft:cobbled_deepslate")
        || is_named(id, "minecraft:blackstone");
}

fn same_tool_mat(a: u16, b: u16) -> bool {
    if a == item::ITEM_AIR || b == item::ITEM_AIR { return false; }
    if a == b { return true; }
    if is_any_plank(a) && is_any_plank(b) { return true; }
    if is_stone_tool_mat(a) && is_stone_tool_mat(b) { return true; }
    return false;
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
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_pickaxe"); }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_PICKAXE; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_pickaxe"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_PICKAXE; }
    return item::ITEM_AIR;
}

fn tool_sword_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_SWORD; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_SWORD; }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_sword"); }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_SWORD; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_sword"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_SWORD; }
    return item::ITEM_AIR;
}

fn tool_shovel_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_SHOVEL; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_SHOVEL; }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_shovel"); }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_SHOVEL; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_shovel"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_SHOVEL; }
    return item::ITEM_AIR;
}

fn tool_axe_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return item::ITEM_WOODEN_AXE; }
    if is_stone_tool_mat(mat) { return item::ITEM_STONE_AXE; }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_axe"); }
    if mat == item::ITEM_IRON_INGOT { return item::ITEM_IRON_AXE; }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_axe"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_AXE; }
    return item::ITEM_AIR;
}

fn tool_hoe_id(mat: u16) -> u16 {
    if is_any_plank(mat) { return named("minecraft:wooden_hoe"); }
    if is_stone_tool_mat(mat) { return named("minecraft:stone_hoe"); }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_hoe"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_hoe"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_hoe"); }
    if mat == item::ITEM_DIAMOND { return named("minecraft:diamond_hoe"); }
    return item::ITEM_AIR;
}

fn armor_helmet_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_helmet"); }
    if is_named(mat, "minecraft:turtle_scute") { return named("minecraft:turtle_helmet"); }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_helmet"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_helmet"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_helmet"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_HELMET; }
    return item::ITEM_AIR;
}

fn armor_chestplate_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_chestplate"); }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_chestplate"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_chestplate"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_chestplate"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_CHESTPLATE; }
    return item::ITEM_AIR;
}

fn armor_leggings_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_leggings"); }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_leggings"); }
    if mat == item::ITEM_IRON_INGOT { return named("minecraft:iron_leggings"); }
    if mat == item::ITEM_GOLD_INGOT { return named("minecraft:golden_leggings"); }
    if mat == item::ITEM_DIAMOND { return item::ITEM_DIAMOND_LEGGINGS; }
    return item::ITEM_AIR;
}

fn armor_boots_id(mat: u16) -> u16 {
    if is_named(mat, "minecraft:leather") { return named("minecraft:leather_boots"); }
    if is_named(mat, "minecraft:copper_ingot") { return named("minecraft:copper_boots"); }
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
    if is_named(mat, "minecraft:copper_nugget") { return named("minecraft:copper_ingot"); }
    if is_named(mat, "minecraft:iron_nugget") { return item::ITEM_IRON_INGOT; }
    if is_named(mat, "minecraft:gold_nugget") { return item::ITEM_GOLD_INGOT; }
    if is_named(mat, "minecraft:raw_iron") { return named("minecraft:raw_iron_block"); }
    if is_named(mat, "minecraft:raw_gold") { return named("minecraft:raw_gold_block"); }
    if is_named(mat, "minecraft:raw_copper") { return named("minecraft:raw_copper_block"); }
    if is_named(mat, "minecraft:netherite_ingot") { return named("minecraft:netherite_block"); }
    if is_named(mat, "minecraft:bone_meal") { return named("minecraft:bone_block"); }
    if is_named(mat, "minecraft:slime_ball") { return named("minecraft:slime_block"); }
    if is_named(mat, "minecraft:dried_kelp") { return named("minecraft:dried_kelp_block"); }
    if is_named(mat, "minecraft:melon_slice") { return named("minecraft:melon"); }
    if is_named(mat, "minecraft:resin_clump") { return named("minecraft:resin_block"); }
    if is_named(mat, "minecraft:nether_wart") { return named("minecraft:nether_wart_block"); }
    if is_named(mat, "minecraft:ice") { return named("minecraft:packed_ice"); }
    if is_named(mat, "minecraft:packed_ice") { return named("minecraft:blue_ice"); }
    return item::ITEM_AIR;
}

// Vanilla container remainder item left behind in a crafting slot (e.g., milk_bucket -> bucket,
// honey_bottle -> glass_bottle, stew/soup -> bowl).
fn crafting_remaining_item(item_id: u16) -> u16 {
    if item_id == item::ITEM_AIR { return item::ITEM_AIR; }
    var name: u8[>..] = [];
    item::append_name(item_id, name);
    if name == "minecraft:milk_bucket" || name == "minecraft:water_bucket"
        || name == "minecraft:lava_bucket" || name == "minecraft:powder_snow_bucket" {
        return item::id_by_name("minecraft:bucket");
    }
    if name == "minecraft:honey_bottle" || name == "minecraft:dragon_breath" {
        return item::id_by_name("minecraft:glass_bottle");
    }
    if name == "minecraft:mushroom_stew" || name == "minecraft:rabbit_stew"
        || name == "minecraft:beetroot_soup" || name == "minecraft:suspicious_stew" {
        return item::id_by_name("minecraft:bowl");
    }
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
    if is_named(blk, "minecraft:copper_block") || is_named(blk, "minecraft:waxed_copper_block") {
        return named("minecraft:copper_ingot");
    }
    if is_named(blk, "minecraft:copper_ingot") { return named("minecraft:copper_nugget"); }
    if blk == item::ITEM_IRON_INGOT { return named("minecraft:iron_nugget"); }
    if blk == item::ITEM_GOLD_INGOT { return named("minecraft:gold_nugget"); }
    if is_named(blk, "minecraft:raw_iron_block") { return named("minecraft:raw_iron"); }
    if is_named(blk, "minecraft:raw_gold_block") { return named("minecraft:raw_gold"); }
    if is_named(blk, "minecraft:raw_copper_block") { return named("minecraft:raw_copper"); }
    if is_named(blk, "minecraft:netherite_block") { return named("minecraft:netherite_ingot"); }
    if is_named(blk, "minecraft:bone_block") { return named("minecraft:bone_meal"); }
    if is_named(blk, "minecraft:slime_block") { return named("minecraft:slime_ball"); }
    if is_named(blk, "minecraft:dried_kelp_block") { return named("minecraft:dried_kelp"); }
    if is_named(blk, "minecraft:resin_block") { return named("minecraft:resin_clump"); }
    return item::ITEM_AIR;
}
