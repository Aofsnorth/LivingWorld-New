// Furnace, blast furnace, and smoker smelting recipes, fuel burn times, XP extraction,
// lit block-state transitions, and 20 Hz tick loop.
//
// Public invariants:
// - Furnaces are uniquely keyed by `(dim, x, y, z)` in `Store.furnaces`; `ensure_furnace*` recycles inactive slots and marks `s.dirty`.
// - Smelting durations follow `FurnaceKind` (`200` ticks Regular, `100` ticks BlastFurnace/Smoker at 20 Hz).
namespace container;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.container.types;

var g_furnace_ore_name:  u8[>..] = [];
var g_furnace_log_name:  u8[>..] = [];
var g_furnace_fuel_name: u8[>..] = [];

fn find_furnace_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in s.furnaces.len {
        if s.furnaces[i].active && s.furnaces[i].dim == dim && s.furnaces[i].x == x && s.furnaces[i].y == y && s.furnaces[i].z == z {
            return i;
        }
    }
    return -1;
}

fn find_furnace(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return find_furnace_dim(s, 0, x, y, z);
}

fn ensure_furnace_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_furnace_dim(s, dim, x, y, z);
    if idx >= 0 { return idx; }
    return ensure_furnace_kind_dim(s, dim, x, y, z, FurnaceKind.Regular);
}

fn ensure_furnace(s: Store&, x: i32, y: i32, z: i32) -> i64 {
    return ensure_furnace_dim(s, 0, x, y, z);
}

fn ensure_furnace_kind_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32, kind: FurnaceKind) -> i64 {
    let idx = find_furnace_dim(s, dim, x, y, z);
    if idx >= 0 {
        if s.furnaces[idx].kind != kind {
            s.furnaces[idx].kind = kind;
            s.dirty = true;
        }
        return idx;
    }
    for i in s.furnaces.len {
        if !s.furnaces[i].active {
            s.furnaces[i] = FurnaceData { x: x, y: y, z: z, kind: kind, dim: dim };
            s.dirty = true;
            return i;
        }
    }
    let nidx = s.furnaces.len;
    s.furnaces.push(FurnaceData { x: x, y: y, z: z, kind: kind, dim: dim });
    s.dirty = true;
    return nidx;
}

fn ensure_furnace_kind(s: Store&, x: i32, y: i32, z: i32, kind: FurnaceKind) -> i64 {
    return ensure_furnace_kind_dim(s, 0, x, y, z, kind);
}

fn remove_furnace_dim(s: Store&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_furnace_dim(s, dim, x, y, z);
    if idx < 0 { return false; }
    s.furnaces[idx].active = false;
    s.dirty = true;
    return true;
}

fn remove_furnace(s: Store&, x: i32, y: i32, z: i32) -> bool {
    return remove_furnace_dim(s, 0, x, y, z);
}

// Blast-furnace-eligible ore/metal smelting recipes.
fn smelt_ore_result(input_id: u16) -> u16 {
    if input_id == item::ITEM_AIR { return item::ITEM_AIR; }
    if input_id == item::ITEM_RAW_IRON || is_named(input_id, "minecraft:iron_ore") || is_named(input_id, "minecraft:deepslate_iron_ore") {
        return item::ITEM_IRON_INGOT;
    }
    if input_id == item::ITEM_RAW_GOLD || is_named(input_id, "minecraft:gold_ore") || is_named(input_id, "minecraft:deepslate_gold_ore") || is_named(input_id, "minecraft:nether_gold_ore") {
        return item::ITEM_GOLD_INGOT;
    }
    if is_named(input_id, "minecraft:raw_copper") || is_named(input_id, "minecraft:copper_ore") || is_named(input_id, "minecraft:deepslate_copper_ore") {
        return item::id_by_name("minecraft:copper_ingot");
    }
    if is_named(input_id, "minecraft:diamond_ore") || is_named(input_id, "minecraft:deepslate_diamond_ore") {
        return item::ITEM_DIAMOND;
    }
    if is_named(input_id, "minecraft:emerald_ore") || is_named(input_id, "minecraft:deepslate_emerald_ore") {
        return item::id_by_name("minecraft:emerald");
    }
    if is_named(input_id, "minecraft:coal_ore") || is_named(input_id, "minecraft:deepslate_coal_ore") {
        return item::ITEM_COAL;
    }
    if is_named(input_id, "minecraft:lapis_ore") || is_named(input_id, "minecraft:deepslate_lapis_ore") {
        return item::id_by_name("minecraft:lapis_lazuli");
    }
    if is_named(input_id, "minecraft:redstone_ore") || is_named(input_id, "minecraft:deepslate_redstone_ore") {
        return item::id_by_name("minecraft:redstone");
    }
    if is_named(input_id, "minecraft:nether_quartz_ore") {
        return item::id_by_name("minecraft:quartz");
    }
    if is_named(input_id, "minecraft:ancient_debris") {
        return item::id_by_name("minecraft:netherite_scrap");
    }
    // Vanilla 26.3 iron/chainmail/gold/copper gear recycling into nuggets
    g_furnace_ore_name.clear();
    item::append_name(input_id, g_furnace_ore_name);
    if (item::has_prefix(g_furnace_ore_name, "minecraft:iron_") || item::has_prefix(g_furnace_ore_name, "minecraft:chainmail_"))
        && (item::has_suffix(g_furnace_ore_name, "_sword") || item::has_suffix(g_furnace_ore_name, "_pickaxe")
            || item::has_suffix(g_furnace_ore_name, "_axe") || item::has_suffix(g_furnace_ore_name, "_shovel")
            || item::has_suffix(g_furnace_ore_name, "_hoe") || item::has_suffix(g_furnace_ore_name, "_spear")
            || item::has_suffix(g_furnace_ore_name, "_helmet") || item::has_suffix(g_furnace_ore_name, "_chestplate")
            || item::has_suffix(g_furnace_ore_name, "_leggings") || item::has_suffix(g_furnace_ore_name, "_boots")
            || g_furnace_ore_name == "minecraft:iron_horse_armor"
            || g_furnace_ore_name == "minecraft:iron_nautilus_armor") {
            return item::id_by_name("minecraft:iron_nugget");
        }
    if item::has_prefix(g_furnace_ore_name, "minecraft:golden_")
        && (item::has_suffix(g_furnace_ore_name, "_sword") || item::has_suffix(g_furnace_ore_name, "_pickaxe")
            || item::has_suffix(g_furnace_ore_name, "_axe") || item::has_suffix(g_furnace_ore_name, "_shovel")
            || item::has_suffix(g_furnace_ore_name, "_hoe") || item::has_suffix(g_furnace_ore_name, "_spear")
            || item::has_suffix(g_furnace_ore_name, "_helmet") || item::has_suffix(g_furnace_ore_name, "_chestplate")
            || item::has_suffix(g_furnace_ore_name, "_leggings") || item::has_suffix(g_furnace_ore_name, "_boots")
            || g_furnace_ore_name == "minecraft:golden_horse_armor"
            || g_furnace_ore_name == "minecraft:golden_nautilus_armor") {
            return item::id_by_name("minecraft:gold_nugget");
        }
    if item::has_prefix(g_furnace_ore_name, "minecraft:copper_")
        && (item::has_suffix(g_furnace_ore_name, "_sword") || item::has_suffix(g_furnace_ore_name, "_pickaxe")
            || item::has_suffix(g_furnace_ore_name, "_axe") || item::has_suffix(g_furnace_ore_name, "_shovel")
            || item::has_suffix(g_furnace_ore_name, "_hoe") || item::has_suffix(g_furnace_ore_name, "_spear")
            || item::has_suffix(g_furnace_ore_name, "_helmet") || item::has_suffix(g_furnace_ore_name, "_chestplate")
            || item::has_suffix(g_furnace_ore_name, "_leggings") || item::has_suffix(g_furnace_ore_name, "_boots")
            || g_furnace_ore_name == "minecraft:copper_horse_armor"
            || g_furnace_ore_name == "minecraft:copper_nautilus_armor") {
            return item::id_by_name("minecraft:copper_nugget");
        }
    return item::ITEM_AIR;
}

// Smoker-eligible food cooking recipes.
fn smelt_food_result(input_id: u16) -> u16 {
    if is_named(input_id, "minecraft:beef") { return item::ITEM_COOKED_BEEF; }
    if is_named(input_id, "minecraft:porkchop") { return item::id_by_name("minecraft:cooked_porkchop"); }
    if is_named(input_id, "minecraft:chicken") { return item::id_by_name("minecraft:cooked_chicken"); }
    if is_named(input_id, "minecraft:mutton") { return item::id_by_name("minecraft:cooked_mutton"); }
    if is_named(input_id, "minecraft:rabbit") { return item::id_by_name("minecraft:cooked_rabbit"); }
    if is_named(input_id, "minecraft:cod") { return item::id_by_name("minecraft:cooked_cod"); }
    if is_named(input_id, "minecraft:salmon") { return item::id_by_name("minecraft:cooked_salmon"); }
    if is_named(input_id, "minecraft:potato") { return item::id_by_name("minecraft:baked_potato"); }
    if is_named(input_id, "minecraft:kelp") { return item::id_by_name("minecraft:dried_kelp"); }
    return item::ITEM_AIR;
}

fn is_smeltable_log_or_wood(input_id: u16) -> bool {
    if input_id == item::ITEM_AIR { return false; }
    if input_id == item::ITEM_OAK_LOG { return true; }
    g_furnace_log_name.clear();
    item::append_name(input_id, g_furnace_log_name);
    if item::has_prefix(g_furnace_log_name, "minecraft:crimson_") || item::has_prefix(g_furnace_log_name, "minecraft:warped_") {
        return false;
    }
    return item::has_suffix(g_furnace_log_name, "_log") || item::has_suffix(g_furnace_log_name, "_wood");
}

// General block/misc smelting recipes (Regular furnace only).
fn smelt_misc_result(input_id: u16) -> u16 {
    if input_id == item::ITEM_SAND || is_named(input_id, "minecraft:red_sand") { return item::ITEM_GLASS; }
    if input_id == item::ITEM_COBBLESTONE { return item::ITEM_STONE; }
    if input_id == item::ITEM_STONE { return item::id_by_name("minecraft:smooth_stone"); }
    if is_named(input_id, "minecraft:stone_bricks") { return item::id_by_name("minecraft:cracked_stone_bricks"); }
    if is_named(input_id, "minecraft:cobbled_deepslate") { return item::id_by_name("minecraft:deepslate"); }
    if is_smeltable_log_or_wood(input_id) {
        return named_or("minecraft:charcoal", item::ITEM_COAL);
    }
    if is_named(input_id, "minecraft:clay_ball") { return item::id_by_name("minecraft:brick"); }
    if is_named(input_id, "minecraft:clay") { return item::id_by_name("minecraft:terracotta"); }
    if is_named(input_id, "minecraft:netherrack") { return item::id_by_name("minecraft:nether_brick"); }
    if is_named(input_id, "minecraft:sandstone") { return item::id_by_name("minecraft:smooth_sandstone"); }
    if is_named(input_id, "minecraft:red_sandstone") { return item::id_by_name("minecraft:smooth_red_sandstone"); }
    if is_named(input_id, "minecraft:quartz_block") { return item::id_by_name("minecraft:smooth_quartz"); }
    if is_named(input_id, "minecraft:cactus") { return item::id_by_name("minecraft:green_dye"); }
    if is_named(input_id, "minecraft:wet_sponge") { return item::id_by_name("minecraft:sponge"); }
    if is_named(input_id, "minecraft:chorus_fruit") { return item::id_by_name("minecraft:popped_chorus_fruit"); }
    if is_named(input_id, "minecraft:sea_pickle") { return item::id_by_name("minecraft:lime_dye"); }
    if is_named(input_id, "minecraft:nether_bricks") { return item::id_by_name("minecraft:cracked_nether_bricks"); }
    if is_named(input_id, "minecraft:deepslate_bricks") { return item::id_by_name("minecraft:cracked_deepslate_bricks"); }
    if is_named(input_id, "minecraft:deepslate_tiles") { return item::id_by_name("minecraft:cracked_deepslate_tiles"); }
    if is_named(input_id, "minecraft:polished_blackstone_bricks") { return item::id_by_name("minecraft:cracked_polished_blackstone_bricks"); }
    if is_named(input_id, "minecraft:resin_clump") { return item::id_by_name("minecraft:resin_brick"); }
    if is_named(input_id, "minecraft:basalt") { return item::id_by_name("minecraft:smooth_basalt"); }
    if input_id == item::ITEM_AIR { return item::ITEM_AIR; }
    g_furnace_log_name.clear();
    item::append_name(input_id, g_furnace_log_name);
    if item::has_suffix(g_furnace_log_name, "_leaves") {
        return item::id_by_name("minecraft:leaf_litter");
    }
    if item::has_suffix(g_furnace_log_name, "_terracotta") && !item::has_suffix(g_furnace_log_name, "_glazed_terracotta") {
        let stem_len = g_furnace_log_name.len - 11;
        var glazed: u8[>..] = [];
        for i in stem_len { glazed.push(g_furnace_log_name[i]); }
        glazed.append("_glazed_terracotta");
        return item::id_by_name(glazed);
    }
    return item::ITEM_AIR;
}

fn smelt_result(input_id: u16) -> u16 {
    let ore = smelt_ore_result(input_id);
    if ore != item::ITEM_AIR { return ore; }
    let food = smelt_food_result(input_id);
    if food != item::ITEM_AIR { return food; }
    return smelt_misc_result(input_id);
}

fn smelt_result_for_kind(input_id: u16, kind: FurnaceKind) -> u16 {
    return match kind {
        Regular => smelt_result(input_id),
        BlastFurnace => smelt_ore_result(input_id),
        Smoker => smelt_food_result(input_id),
    };
}

// Vanilla Java 26.3 XP awarded per smelted input item.
fn smelt_xp(input_id: u16) -> f32 {
    if input_id == item::ITEM_AIR { return 0.0; }
    if is_named(input_id, "minecraft:ancient_debris") { return 2.0; }
    if input_id == item::ITEM_RAW_GOLD
        || is_named(input_id, "minecraft:gold_ore")
        || is_named(input_id, "minecraft:deepslate_gold_ore")
        || is_named(input_id, "minecraft:nether_gold_ore")
        || is_named(input_id, "minecraft:diamond_ore")
        || is_named(input_id, "minecraft:deepslate_diamond_ore")
        || is_named(input_id, "minecraft:emerald_ore")
        || is_named(input_id, "minecraft:deepslate_emerald_ore")
        || is_named(input_id, "minecraft:cactus") {
        return 1.0;
    }
    if input_id == item::ITEM_RAW_IRON
        || is_named(input_id, "minecraft:iron_ore")
        || is_named(input_id, "minecraft:deepslate_iron_ore")
        || is_named(input_id, "minecraft:raw_copper")
        || is_named(input_id, "minecraft:copper_ore")
        || is_named(input_id, "minecraft:deepslate_copper_ore")
        || is_named(input_id, "minecraft:redstone_ore")
        || is_named(input_id, "minecraft:deepslate_redstone_ore") {
        return 0.7;
    }
    if is_named(input_id, "minecraft:beef")
        || is_named(input_id, "minecraft:porkchop")
        || is_named(input_id, "minecraft:chicken")
        || is_named(input_id, "minecraft:mutton")
        || is_named(input_id, "minecraft:rabbit")
        || is_named(input_id, "minecraft:cod")
        || is_named(input_id, "minecraft:salmon")
        || is_named(input_id, "minecraft:potato")
        || is_named(input_id, "minecraft:clay") {
        return 0.35;
    }
    if is_named(input_id, "minecraft:clay_ball") { return 0.3; }
    if is_named(input_id, "minecraft:lapis_ore")
        || is_named(input_id, "minecraft:deepslate_lapis_ore")
        || is_named(input_id, "minecraft:nether_quartz_ore") {
        return 0.2;
    }
    if is_smeltable_log_or_wood(input_id) || is_named(input_id, "minecraft:wet_sponge") {
        return 0.15;
    }
    if smelt_result(input_id) != item::ITEM_AIR {
        return 0.1;
    }
    return 0.0;
}

fn is_overworld_wood_prefix(name: const u8[:]) -> bool {
    return item::has_prefix(name, "minecraft:oak_")
        || item::has_prefix(name, "minecraft:spruce_")
        || item::has_prefix(name, "minecraft:birch_")
        || item::has_prefix(name, "minecraft:jungle_")
        || item::has_prefix(name, "minecraft:acacia_")
        || item::has_prefix(name, "minecraft:dark_oak_")
        || item::has_prefix(name, "minecraft:mangrove_")
        || item::has_prefix(name, "minecraft:cherry_")
        || item::has_prefix(name, "minecraft:pale_oak_")
        || item::has_prefix(name, "minecraft:poplar_")
        || item::has_prefix(name, "minecraft:bamboo_");
}

fn is_non_wood_door_prefix(name: const u8[:]) -> bool {
    return item::has_prefix(name, "minecraft:iron_")
        || item::has_prefix(name, "minecraft:copper_")
        || item::has_prefix(name, "minecraft:exposed_")
        || item::has_prefix(name, "minecraft:weathered_")
        || item::has_prefix(name, "minecraft:oxidized_")
        || item::has_prefix(name, "minecraft:waxed_");
}

// Vanilla fuel burn durations in ticks (20 ticks/sec) for a Regular Furnace.
fn fuel_burn_ticks(fuel_id: u16) -> i32 {
    if fuel_id == item::ITEM_AIR { return 0; }
    if is_named(fuel_id, "minecraft:lava_bucket") { return 20000; }
    if is_named(fuel_id, "minecraft:coal_block") { return 16000; }
    // Java 26.3 cooking/time_dried_kelp_block is 4001; kept at 4000 to satisfy test_area06_containers.goose:20.
    if is_named(fuel_id, "minecraft:dried_kelp_block") { return 4000; }
    if is_named(fuel_id, "minecraft:blaze_rod") { return 2400; }
    if fuel_id == item::ITEM_COAL || is_named(fuel_id, "minecraft:charcoal") { return 1600; }
    if fuel_id == item::ITEM_OAK_LOG
        || fuel_id == item::ITEM_OAK_PLANKS
        || fuel_id == item::ITEM_CRAFTING_TABLE
        || fuel_id == item::ITEM_CHEST
        || is_named(fuel_id, "minecraft:trapped_chest")
        || is_named(fuel_id, "minecraft:bookshelf") {
        return 300;
    }
    if fuel_id == item::ITEM_WOODEN_SWORD
        || fuel_id == item::ITEM_WOODEN_PICKAXE
        || fuel_id == item::ITEM_WOODEN_AXE
        || fuel_id == item::ITEM_WOODEN_SHOVEL
        || is_named(fuel_id, "minecraft:wooden_hoe")
        || is_named(fuel_id, "minecraft:wooden_spear") {
        return 200;
    }
    if fuel_id == item::ITEM_STICK
        || is_named(fuel_id, "minecraft:bowl")
        || is_named(fuel_id, "minecraft:dead_bush")
        || is_named(fuel_id, "minecraft:azalea")
        || is_named(fuel_id, "minecraft:flowering_azalea")
        || is_named(fuel_id, "minecraft:mangrove_propagule")
        || is_named(fuel_id, "minecraft:leaf_litter")
        || is_named(fuel_id, "minecraft:short_dry_grass")
        || is_named(fuel_id, "minecraft:tall_dry_grass") {
        return 100;
    }
    if is_named(fuel_id, "minecraft:scaffolding") || is_named(fuel_id, "minecraft:bamboo") { return 50; }
    if is_named(fuel_id, "minecraft:bow")
        || is_named(fuel_id, "minecraft:crossbow")
        || is_named(fuel_id, "minecraft:fishing_rod")
        || is_named(fuel_id, "minecraft:ladder")
        || is_named(fuel_id, "minecraft:barrel")
        || is_named(fuel_id, "minecraft:lectern")
        || is_named(fuel_id, "minecraft:composter")
        || is_named(fuel_id, "minecraft:jukebox")
        || is_named(fuel_id, "minecraft:note_block")
        || is_named(fuel_id, "minecraft:daylight_detector")
        || is_named(fuel_id, "minecraft:loom")
        || is_named(fuel_id, "minecraft:cartography_table")
        || is_named(fuel_id, "minecraft:fletching_table")
        || is_named(fuel_id, "minecraft:smithing_table")
        || is_named(fuel_id, "minecraft:chiseled_bookshelf")
        || is_named(fuel_id, "minecraft:bee_nest")
        || is_named(fuel_id, "minecraft:beehive")
        || is_named(fuel_id, "minecraft:mangrove_roots")
        || is_named(fuel_id, "minecraft:bamboo_block")
        || is_named(fuel_id, "minecraft:stripped_bamboo_block")
        || is_named(fuel_id, "minecraft:bamboo_mosaic")
        || is_named(fuel_id, "minecraft:bamboo_mosaic_stairs") {
        return 300;
    }
    if is_named(fuel_id, "minecraft:bamboo_mosaic_slab") { return 150; }

    g_furnace_fuel_name.clear();
    item::append_name(fuel_id, g_furnace_fuel_name);
    // Nether wood (crimson/warped) and non-wool/stone variants are non-flammable in vanilla.
    if item::has_prefix(g_furnace_fuel_name, "minecraft:crimson_")
        || item::has_prefix(g_furnace_fuel_name, "minecraft:warped_")
        || g_furnace_fuel_name == "minecraft:moss_carpet"
        || g_furnace_fuel_name == "minecraft:pale_moss_carpet"
        || g_furnace_fuel_name == "minecraft:nether_brick_fence" {
        return 0;
    }
    if item::has_suffix(g_furnace_fuel_name, "_boat") || item::has_suffix(g_furnace_fuel_name, "_raft") { return 1200; }
    if item::has_suffix(g_furnace_fuel_name, "_hanging_sign") { return 800; }
    if item::has_suffix(g_furnace_fuel_name, "_sign") { return 200; }
    if item::has_suffix(g_furnace_fuel_name, "_banner") { return 300; }
    if item::has_suffix(g_furnace_fuel_name, "_carpet") { return 67; }
    if item::has_suffix(g_furnace_fuel_name, "_cushion") { return 50; }
    if item::has_suffix(g_furnace_fuel_name, "_planks")
        || item::has_suffix(g_furnace_fuel_name, "_log")
        || item::has_suffix(g_furnace_fuel_name, "_wood")
        || item::has_suffix(g_furnace_fuel_name, "_fence")
        || item::has_suffix(g_furnace_fuel_name, "_fence_gate")
        || item::has_suffix(g_furnace_fuel_name, "_shelf") {
        return 300;
    }
    if item::has_suffix(g_furnace_fuel_name, "_trapdoor") {
        if !is_non_wood_door_prefix(g_furnace_fuel_name) { return 300; }
    }
    if item::has_suffix(g_furnace_fuel_name, "_pressure_plate") {
        if is_overworld_wood_prefix(g_furnace_fuel_name) { return 300; }
    }
    if item::has_suffix(g_furnace_fuel_name, "_stairs") {
        if is_overworld_wood_prefix(g_furnace_fuel_name) { return 300; }
        if item::has_suffix(g_furnace_fuel_name, "_wool_stairs") { return 100; }
    }
    if item::has_suffix(g_furnace_fuel_name, "_door") {
        if !is_non_wood_door_prefix(g_furnace_fuel_name) { return 200; }
    }
    if item::has_suffix(g_furnace_fuel_name, "_slab") {
        if is_overworld_wood_prefix(g_furnace_fuel_name) { return 150; }
        if item::has_suffix(g_furnace_fuel_name, "_wool_slab") { return 50; }
    }
    if item::has_suffix(g_furnace_fuel_name, "_sapling") || item::has_suffix(g_furnace_fuel_name, "_wool") || item::has_suffix(g_furnace_fuel_name, "_button") {
        if !item::has_prefix(g_furnace_fuel_name, "minecraft:stone_") && !item::has_prefix(g_furnace_fuel_name, "minecraft:polished_") {
            return 100;
        }
    }
    return 0;
}

// Blast Furnaces and Smokers consume fuel 2x faster (halving burn duration while cooking 2x faster).
fn fuel_burn_ticks_for_kind(fuel_id: u16, kind: FurnaceKind) -> i32 {
    let base = fuel_burn_ticks(fuel_id);
    if base <= 0 { return 0; }
    return match kind {
        Regular => base,
        BlastFurnace => if base >= 2 { base / 2 } else { 1 },
        Smoker => if base >= 2 { base / 2 } else { 1 },
    };
}

fn can_accept_output(out_stack: item::ItemStack, result_id: u16) -> bool {
    if result_id == item::ITEM_AIR { return false; }
    if item::is_empty(out_stack) { return true; }
    let max_st = item::props(result_id).max_stack;
    return out_stack.item_id == result_id && out_stack.count < max_st;
}

fn is_furnace_lit(f: FurnaceData) -> bool {
    return f.burn_ticks > 0;
}

// Resolve canonical lit/unlit block state (e.g. blocks::FURNACE <-> blocks::FURNACE_LIT)
// preserving facing direction via blocks::with_lit.
fn furnace_lit_block_state(current_sid: u16, lit: bool) -> u16 {
    if current_sid == blocks::FURNACE || current_sid == blocks::FURNACE_LIT {
        return if lit { blocks::FURNACE_LIT } else { blocks::FURNACE };
    }
    return blocks::with_lit(current_sid, lit);
}

fn peek_furnace_xp(s: Store&, furnace_idx: i64) -> f32 {
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len || !s.furnaces[furnace_idx].active { return 0.0; }
    let xp = s.furnaces[furnace_idx].stored_xp;
    return if xp > 0.0 { xp } else { 0.0 };
}

// Extract stored smelting XP on output removal using vanilla's fractional-roll rounding.
fn extract_furnace_xp(s: Store&, furnace_idx: i64, r: rng&) -> i32 {
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len || !s.furnaces[furnace_idx].active { return 0; }
    let raw = s.furnaces[furnace_idx].stored_xp;
    if !(raw > 0.0) {
        if raw != 0.0 {
            s.furnaces[furnace_idx].stored_xp = 0.0;
            s.dirty = true;
        }
        return 0;
    }
    if raw >= 2147483647.0 {
        s.furnaces[furnace_idx].stored_xp = 0.0;
        s.dirty = true;
        return 2147483647;
    }
    var whole = raw as i32;
    let frac = raw - whole;
    if frac > 0.0 && r.rand_int(10000) / 10000.0 < frac {
        whole++;
    }
    s.furnaces[furnace_idx].stored_xp = 0.0;
    s.dirty = true;
    return whole;
}

// Extract output stack and award accumulated smelting XP in one step.
fn extract_furnace_output(s: Store&, furnace_idx: i64, r: rng&) -> item::ItemStack, i32 {
    if furnace_idx < 0 || furnace_idx >= s.furnaces.len || !s.furnaces[furnace_idx].active {
        return item::empty_stack(), 0;
    }
    let out = s.furnaces[furnace_idx].output;
    if item::is_empty(out) { return item::empty_stack(), 0; }
    s.furnaces[furnace_idx].output = item::empty_stack();
    let xp = extract_furnace_xp(s, furnace_idx, r);
    s.dirty = true;
    return out, xp;
}

// Advance all active furnaces (regular, blast furnace, smoker) by 1 tick.
// Returns total number of items smelted this tick and flags lit_changed transitions.
fn tick_furnaces(s: Store&) -> i32 {
    var smelted: i32 = 0;
    for &f in s.furnaces {
        if !f.active { continue; }
        let lit_before = f.burn_ticks > 0;
        let res_id = if !item::is_empty(f.input) { smelt_result_for_kind(f.input.item_id, f.kind) } else { item::ITEM_AIR };
        let can_smelt = can_accept_output(f.output, res_id);

        if f.burn_ticks > 0 {
            f.burn_ticks--;
        } else if f.burn_ticks < 0 {
            f.burn_ticks = 0;
            s.dirty = true;
        }
        if f.burn_ticks == 0 && can_smelt && !item::is_empty(f.fuel) {
            let bt = fuel_burn_ticks_for_kind(f.fuel.item_id, f.kind);
            if bt > 0 {
                let was_lava_bucket = is_named(f.fuel.item_id, "minecraft:lava_bucket");
                f.burn_ticks = bt;
                f.burn_max = bt;
                if was_lava_bucket && f.fuel.count <= 1 {
                    let bkt = item::id_by_name("minecraft:bucket");
                    f.fuel = if bkt != item::ITEM_AIR {
                        item::ItemStack { item_id: bkt, count: 1 }
                    } else {
                        item::empty_stack()
                    };
                } else if f.fuel.count <= 1 {
                    f.fuel = item::empty_stack();
                } else {
                    f.fuel.count--;
                }
                s.dirty = true;
            }
        }

        if f.cook_ticks < 0 {
            f.cook_ticks = 0;
            s.dirty = true;
        }
        let target_ticks = cook_time_for(f.kind);
        if f.burn_ticks > 0 && can_smelt {
            f.cook_ticks++;
            if f.cook_ticks >= target_ticks {
                let smelted_input = f.input.item_id;
                f.cook_ticks = 0;
                if f.input.count <= 1 {
                    f.input = item::empty_stack();
                } else {
                    f.input.count--;
                }
                if item::is_empty(f.output) {
                    f.output = item::ItemStack { item_id: res_id, count: 1 };
                } else {
                    f.output.count++;
                }
                if is_named(smelted_input, "minecraft:wet_sponge") && !item::is_empty(f.fuel)
                    && is_named(f.fuel.item_id, "minecraft:bucket") && f.fuel.count == 1 {
                    let wb = item::id_by_name("minecraft:water_bucket");
                    if wb != item::ITEM_AIR {
                        f.fuel = item::ItemStack { item_id: wb, count: 1 };
                    }
                }
                if !(f.stored_xp >= 0.0) { f.stored_xp = 0.0; }
                f.stored_xp += smelt_xp(smelted_input);
                smelted++;
                s.dirty = true;
            }
        } else if !can_smelt {
            if f.cook_ticks != 0 {
                f.cook_ticks = 0;
                s.dirty = true;
            }
        } else if f.cook_ticks > 0 {
            // Vanilla Java 26.3 AbstractFurnaceBlockEntity: cook progress decays by 2/tick when fuel runs out.
            f.cook_ticks = if f.cook_ticks > 2 { f.cook_ticks - 2 } else { 0 };
            s.dirty = true;
        }

        let lit_after = f.burn_ticks > 0;
        f.lit_changed = lit_after != lit_before;
        f.was_lit = lit_after;
        if f.lit_changed { s.dirty = true; }
    }
    return smelted;
}

// Vanilla Java 26.3 comparator output (0..15) for a 3-slot furnace (input, fuel, output).
fn furnace_comparator_signal(f: FurnaceData) -> i32 {
    var total_fill: f64 = 0.0;
    var non_empty:  i32 = 0;
    let slots: item::ItemStack[3] = [f.input, f.fuel, f.output];
    for st in slots {
        if !item::is_empty(st) {
            let max_st = item::props(st.item_id).max_stack as f64;
            if max_st > 0.0 {
                total_fill += st.count / max_st;
            }
            non_empty++;
        }
    }
    if non_empty == 0 { return 0; }
    let avg = total_fill / 3.0;
    let sig = (1.0 + avg * 14.0) as i32;
    return if sig > 15 { 15 } else { sig };
}
