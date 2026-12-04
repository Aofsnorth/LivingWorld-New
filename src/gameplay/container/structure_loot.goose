// Vanilla structure chest classification and weighted SplitMix64 loot populator.
namespace container;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.container.types;

// --- Vanilla structure chest loot populator ----------------------------------------

const STRUCT_CHEST_DESERT_PYRAMID: i32 = 1;
const STRUCT_CHEST_JUNGLE_TEMPLE:  i32 = 2;
const STRUCT_CHEST_DUNGEON:        i32 = 3;
const STRUCT_CHEST_VILLAGE:        i32 = 4;

// Classify a world-generated structure chest from surrounding block state IDs and Y coordinate.
fn classify_structure_chest_kind(nearby_blocks: const u16[:], y: i32) -> i32 {
    var has_pyramid_marker = false;
    var has_sandstone = false;
    var has_spawner = false;
    var has_mossy = false;
    var has_jungle_marker = false;
    var has_village_marker = false;
    var bname: u8[>..] = [];

    for i in nearby_blocks.len {
        let blk = nearby_blocks[i];
        if blk == blocks::AIR { continue; }
        bname.clear();
        blocks::append_name(blk, bname);
        if bname == "minecraft:tnt"
            || bname == "minecraft:orange_terracotta"
            || bname == "minecraft:blue_terracotta"
            || bname == "minecraft:stone_pressure_plate" {
            has_pyramid_marker = true;
        } else if bname == "minecraft:sandstone"
            || bname == "minecraft:cut_sandstone"
            || bname == "minecraft:chiseled_sandstone"
            || bname == "minecraft:smooth_sandstone" {
            has_sandstone = true;
        } else if bname == "minecraft:spawner" {
            has_spawner = true;
        } else if bname == "minecraft:mossy_cobblestone" {
            has_mossy = true;
        } else if bname == "minecraft:chiseled_stone_bricks"
            || bname == "minecraft:dispenser"
            || bname == "minecraft:tripwire_hook"
            || bname == "minecraft:tripwire"
            || bname == "minecraft:sticky_piston"
            || bname == "minecraft:lever"
            || bname == "minecraft:vine"
            || bname == "minecraft:jungle_log"
            || bname == "minecraft:bamboo" {
            has_jungle_marker = true;
        } else if bname == "minecraft:oak_planks"
            || bname == "minecraft:spruce_planks"
            || bname == "minecraft:birch_planks"
            || bname == "minecraft:acacia_planks"
            || bname == "minecraft:oak_log"
            || bname == "minecraft:spruce_log"
            || bname == "minecraft:hay_block"
            || bname == "minecraft:bookshelf"
            || bname == "minecraft:crafting_table"
            || bname == "minecraft:furnace"
            || bname == "minecraft:dirt_path"
            || item::has_suffix(bname, "_bed")
            || item::has_suffix(bname, "_door") {
            has_village_marker = true;
        }
    }

    if has_pyramid_marker { return STRUCT_CHEST_DESERT_PYRAMID; }
    if has_spawner { return STRUCT_CHEST_DUNGEON; }
    if has_mossy && has_jungle_marker { return STRUCT_CHEST_JUNGLE_TEMPLE; }
    if has_sandstone && !has_village_marker { return STRUCT_CHEST_DESERT_PYRAMID; }
    if has_village_marker && y >= 55 { return STRUCT_CHEST_VILLAGE; }
    if has_mossy {
        return if y >= 58 { STRUCT_CHEST_JUNGLE_TEMPLE } else { STRUCT_CHEST_DUNGEON };
    }
    return STRUCT_CHEST_DUNGEON;
}

fn loot_rng_seed(seed: u64, x: i32, y: i32, z: i32) -> u64 {
    let ux = x as! u64;
    let uy = y as! u64;
    let uz = z as! u64;
    var h: u64 = seed ^ 0x9E3779B97F4A7C15;
    h = (h ^ (ux * 0xBF58476D1CE4E5B9)) * 0x94D049BB133111EB;
    h = (h ^ (uy * 0x94D049BB133111EB)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (uz * 0xD6E8FEB86659FD93)) * 0x9E3779B97F4A7C15;
    h ^= h >> 31;
    return if h == 0 { 0xCAFEBABE12345678 } else { h };
}

fn loot_rng_next(state: u64&) -> u64 {
    state += 0x9E3779B97F4A7C15;
    var z: u64 = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn loot_rng_range(state: u64&, lo: i32, hi: i32) -> i32 {
    if hi <= lo { return lo; }
    let span = (hi - lo + 1) as u64;
    return lo + ((loot_rng_next(state) % span) as i32);
}

fn loot_make_stack(name: const u8[:], fallback: u16, count: i32) -> item::ItemStack {
    let id = named_or(name, fallback);
    if id == item::ITEM_AIR { return item::empty_stack(); }
    let max_st = item::max_stack(id) as i32;
    var cnt = count;
    if cnt < 1 { cnt = 1; }
    if max_st > 0 && cnt > max_st { cnt = max_st; }
    return item::ItemStack { item_id: id, count: cnt as u8, durability: 0 };
}

fn roll_structure_loot_item(kind: i32, state: u64&) -> item::ItemStack {
    if kind == STRUCT_CHEST_DESERT_PYRAMID {
        let r = loot_rng_range(state, 0, 207);
        if r < 5 { return loot_make_stack("minecraft:diamond", item::ITEM_DIAMOND, loot_rng_range(state, 1, 3)); }
        if r < 10 { return loot_make_stack("minecraft:emerald", item::ITEM_GOLD_INGOT, loot_rng_range(state, 1, 3)); }
        if r < 25 { return loot_make_stack("minecraft:gold_ingot", item::ITEM_GOLD_INGOT, loot_rng_range(state, 2, 7)); }
        if r < 40 { return loot_make_stack("minecraft:iron_ingot", item::ITEM_IRON_INGOT, loot_rng_range(state, 1, 5)); }
        if r < 50 { return loot_make_stack("minecraft:golden_apple", item::ITEM_APPLE, 1); }
        if r < 52 { return loot_make_stack("minecraft:enchanted_golden_apple", item::ITEM_APPLE, 1); }
        if r < 62 { return loot_make_stack("minecraft:saddle", item::ITEM_IRON_INGOT, 1); }
        if r < 70 { return loot_make_stack("minecraft:iron_horse_armor", item::ITEM_IRON_INGOT, 1); }
        if r < 75 { return loot_make_stack("minecraft:golden_horse_armor", item::ITEM_GOLD_INGOT, 1); }
        if r < 78 { return loot_make_stack("minecraft:diamond_horse_armor", item::ITEM_DIAMOND, 1); }
        if r < 103 { return loot_make_stack("minecraft:bone", item::ITEM_STICK, loot_rng_range(state, 4, 6)); }
        if r < 128 { return loot_make_stack("minecraft:rotten_flesh", item::ITEM_BREAD, loot_rng_range(state, 3, 7)); }
        if r < 148 { return loot_make_stack("minecraft:gunpowder", item::ITEM_COAL, loot_rng_range(state, 1, 8)); }
        if r < 168 { return loot_make_stack("minecraft:sand", item::ITEM_SAND, loot_rng_range(state, 1, 8)); }
        if r < 188 { return loot_make_stack("minecraft:string", item::ITEM_STICK, loot_rng_range(state, 1, 8)); }
        return loot_make_stack("minecraft:spider_eye", item::ITEM_APPLE, loot_rng_range(state, 1, 3));
    }
    if kind == STRUCT_CHEST_JUNGLE_TEMPLE {
        let r = loot_rng_range(state, 0, 141);
        if r < 6 { return loot_make_stack("minecraft:diamond", item::ITEM_DIAMOND, loot_rng_range(state, 1, 3)); }
        if r < 12 { return loot_make_stack("minecraft:emerald", item::ITEM_GOLD_INGOT, loot_rng_range(state, 1, 3)); }
        if r < 30 { return loot_make_stack("minecraft:gold_ingot", item::ITEM_GOLD_INGOT, loot_rng_range(state, 2, 7)); }
        if r < 48 { return loot_make_stack("minecraft:iron_ingot", item::ITEM_IRON_INGOT, loot_rng_range(state, 1, 5)); }
        if r < 73 { return loot_make_stack("minecraft:bamboo", item::ITEM_STICK, loot_rng_range(state, 1, 3)); }
        if r < 98 { return loot_make_stack("minecraft:bone", item::ITEM_STICK, loot_rng_range(state, 4, 6)); }
        if r < 123 { return loot_make_stack("minecraft:rotten_flesh", item::ITEM_BREAD, loot_rng_range(state, 3, 7)); }
        if r < 131 { return loot_make_stack("minecraft:saddle", item::ITEM_IRON_INGOT, 1); }
        if r < 136 { return loot_make_stack("minecraft:iron_horse_armor", item::ITEM_IRON_INGOT, 1); }
        if r < 140 { return loot_make_stack("minecraft:golden_horse_armor", item::ITEM_GOLD_INGOT, 1); }
        return loot_make_stack("minecraft:diamond_horse_armor", item::ITEM_DIAMOND, 1);
    }
    if kind == STRUCT_CHEST_VILLAGE {
        let r = loot_rng_range(state, 0, 129);
        if r < 25 { return loot_make_stack("minecraft:bread", item::ITEM_BREAD, loot_rng_range(state, 1, 4)); }
        if r < 45 { return loot_make_stack("minecraft:apple", item::ITEM_APPLE, loot_rng_range(state, 1, 5)); }
        if r < 53 { return loot_make_stack("minecraft:emerald", item::ITEM_GOLD_INGOT, loot_rng_range(state, 1, 4)); }
        if r < 73 { return loot_make_stack("minecraft:wheat", item::ITEM_WHEAT, loot_rng_range(state, 1, 7)); }
        if r < 93 { return loot_make_stack("minecraft:potato", item::ITEM_APPLE, loot_rng_range(state, 1, 7)); }
        if r < 105 { return loot_make_stack("minecraft:oak_sapling", item::ITEM_OAK_LOG, loot_rng_range(state, 1, 3)); }
        if r < 115 { return loot_make_stack("minecraft:iron_ingot", item::ITEM_IRON_INGOT, loot_rng_range(state, 1, 5)); }
        return loot_make_stack("minecraft:oak_log", item::ITEM_OAK_LOG, loot_rng_range(state, 1, 5));
    }
    // STRUCT_CHEST_DUNGEON (3) / generic structure fallback
    let r = loot_rng_range(state, 0, 185);
    if r < 15 { return loot_make_stack("minecraft:iron_ingot", item::ITEM_IRON_INGOT, loot_rng_range(state, 1, 4)); }
    if r < 25 { return loot_make_stack("minecraft:gold_ingot", item::ITEM_GOLD_INGOT, loot_rng_range(state, 1, 4)); }
    if r < 40 { return loot_make_stack("minecraft:redstone", item::ITEM_REDSTONE, loot_rng_range(state, 1, 4)); }
    if r < 58 { return loot_make_stack("minecraft:coal", item::ITEM_COAL, loot_rng_range(state, 1, 4)); }
    if r < 76 { return loot_make_stack("minecraft:bread", item::ITEM_BREAD, loot_rng_range(state, 1, 2)); }
    if r < 82 { return loot_make_stack("minecraft:golden_apple", item::ITEM_APPLE, 1); }
    if r < 102 { return loot_make_stack("minecraft:bone", item::ITEM_STICK, loot_rng_range(state, 1, 8)); }
    if r < 122 { return loot_make_stack("minecraft:string", item::ITEM_STICK, loot_rng_range(state, 1, 8)); }
    if r < 142 { return loot_make_stack("minecraft:gunpowder", item::ITEM_COAL, loot_rng_range(state, 1, 8)); }
    if r < 160 { return loot_make_stack("minecraft:wheat", item::ITEM_WHEAT, loot_rng_range(state, 1, 4)); }
    if r < 170 { return loot_make_stack("minecraft:bucket", item::ITEM_IRON_INGOT, 1); }
    if r < 178 { return loot_make_stack("minecraft:saddle", item::ITEM_IRON_INGOT, 1); }
    return loot_make_stack("minecraft:name_tag", item::ITEM_IRON_INGOT, 1);
}

// Deterministically populate 4-9 vanilla loot stacks into random distinct slots of a structure chest.
fn populate_structure_chest_loot(c: ChestData&, kind: i32, seed: u64) {
    var rng_state = loot_rng_seed(seed, c.x, c.y, c.z);
    let num_stacks = loot_rng_range(rng_state, 4, 9);
    var slot_order: i32[27] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8,
        9, 10, 11, 12, 13, 14, 15, 16, 17,
        18, 19, 20, 21, 22, 23, 24, 25, 26,
    ];
    for i in num_stacks {
        let j = loot_rng_range(rng_state, i, 26);
        let tmp = slot_order[i];
        slot_order[i] = slot_order[j];
        slot_order[j] = tmp;
        let st = roll_structure_loot_item(kind, rng_state);
        if !item::is_empty(st) {
            c.slots[slot_order[i]] = st;
        }
    }
}

// --- Furnace / Blast Furnace / Smoker helpers --------------------------------------
