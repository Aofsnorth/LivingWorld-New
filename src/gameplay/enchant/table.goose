// Edition-agnostic Java 26.3 48-bit LCG, item enchantability, table level costs, and rolling.
//
// Public invariants:
// - Exact Java 26.3 48-bit LCG (`state = (state * 0x5DEECE66D + 11) & ((1<<48)-1)`) with unbiased rejection
//   sampling in `java_random_next_int` (`bound <= 0` returns `0`).
// - `item_enchantability` returns `0` for `ITEM_AIR` and non-enchantable items; bookshelf counts cap at `MAX_ENCHANT_BOOKSHELVES = 15`.
namespace enchant;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.enchant.types;

// Exact Java 26.3 48-bit LCG (java.util.Random / LegacyRandomSource) for enchanting determinism.
const JAVA_LCG_MULT:             u64 = 25214903917; // 0x5DEECE66D
const JAVA_LCG_ADD:              u64 = 11;          // 0xB
const JAVA_LCG_MASK:             u64 = 281474976710655; // (1 << 48) - 1
const JAVA_RANDOM_FLOAT_DIVISOR: f64 = 16777216.0;
const MAX_ENCHANT_BOOKSHELVES:   i32 = 15;
const ENCHANT_TABLE_SLOTS:       i32 = 3;

struct JavaRandom {
    state: u64 = 0,
}

fn java_random_from_seed(seed: i64) -> JavaRandom {
    let s = ((seed as! u64) ^ JAVA_LCG_MULT) & JAVA_LCG_MASK;
    return JavaRandom { state: s };
}

fn java_random_next(jr: JavaRandom&, bits: i32) -> i32 {
    jr.state = (jr.state * JAVA_LCG_MULT + JAVA_LCG_ADD) & JAVA_LCG_MASK;
    return (jr.state >> (48 - bits)) as i32;
}

fn java_random_next_int(jr: JavaRandom&, bound: i32) -> i32 {
    if bound <= 0 { return 0; }
    if (bound & (bound - 1)) == 0 {
        let v = (bound as i64) * java_random_next(jr, 31);
        return (v >> 31) as i32;
    }
    var bits: i32 = 0;
    var val:  i32 = 0;
    while true {
        bits = java_random_next(jr, 31);
        val = bits % bound;
        if bits - val + (bound - 1) >= 0 { break; }
    }
    return val;
}

fn java_random_next_float(jr: JavaRandom&) -> f32 {
    return (java_random_next(jr, 24) / JAVA_RANDOM_FLOAT_DIVISOR) as f32;
}

// Official Java 26.3 item enchantability table (0 = non-enchantable).
fn item_enchantability(item_id: u16) -> i32 {
    if item_id == item::ITEM_AIR { return 0; }
    var name: u8[>..] = [];
    item::append_name(item_id, name);
    if name == "minecraft:book" || name == "minecraft:bow" || name == "minecraft:crossbow"
        || name == "minecraft:fishing_rod" || name == "minecraft:trident" {
        return 1;
    }
    if name == "minecraft:mace" { return 15; }
    if name == "minecraft:turtle_helmet" { return 9; }
    let is_armor = item::armor_slot(item_id) > 0;
    if is_armor {
        if item::has_prefix(name, "minecraft:leather_") { return 15; }
        if item::has_prefix(name, "minecraft:chainmail_") { return 12; }
        if item::has_prefix(name, "minecraft:iron_") { return 9; }
        if item::has_prefix(name, "minecraft:copper_") { return 8; }
        if item::has_prefix(name, "minecraft:golden_") { return 25; }
        if item::has_prefix(name, "minecraft:diamond_") { return 10; }
        if item::has_prefix(name, "minecraft:netherite_") { return 15; }
        return 0;
    }
    let is_tiered_gear = item::has_suffix(name, "_sword")
        || item::has_suffix(name, "_pickaxe")
        || item::has_suffix(name, "_axe")
        || item::has_suffix(name, "_shovel")
        || item::has_suffix(name, "_hoe")
        || item::has_suffix(name, "_spear");
    if !is_tiered_gear { return 0; }
    if item::has_prefix(name, "minecraft:wooden_") { return 15; }
    if item::has_prefix(name, "minecraft:stone_") { return 5; }
    if item::has_prefix(name, "minecraft:copper_") { return 13; }
    if item::has_prefix(name, "minecraft:iron_") { return 14; }
    if item::has_prefix(name, "minecraft:golden_") { return 22; }
    if item::has_prefix(name, "minecraft:diamond_") { return 10; }
    if item::has_prefix(name, "minecraft:netherite_") { return 15; }
    return 0;
}

// Exact Java 26.3 EnchantmentMenu 3-slot XP level cost formula using JavaRandom(enchantmentSeed).
fn enchant_table_costs_java(enchantment_seed: i64, bookshelves: i32, item_id: u16) -> i32[3] {
    if item_enchantability(item_id) <= 0 { return [0, 0, 0]; }
    var bs = bookshelves;
    if bs < 0 { bs = 0; }
    if bs > MAX_ENCHANT_BOOKSHELVES { bs = MAX_ENCHANT_BOOKSHELVES; }
    var jr = java_random_from_seed(enchantment_seed);
    var costs: i32[3] = [0; 3];
    for slot in ENCHANT_TABLE_SLOTS {
        let base = java_random_next_int(jr, 8) + 1 + (bs / 2) + java_random_next_int(jr, bs + 1);
        if slot == 0 {
            let v = base / 3;
            costs[0] = if v > 1 { v } else { 1 };
        } else if slot == 1 {
            costs[1] = (base * 2) / 3 + 1;
        } else {
            costs[2] = if base > bs * 2 { base } else { bs * 2 };
        }
    }
    return costs;
}

// Vanilla Enchanting Table 3-slot XP level costs for 0..15 surrounding bookshelves (legacy rng&).
fn enchant_table_costs(bookshelves: i32, r: rng&) -> i32[3] {
    var bs = bookshelves;
    if bs < 0 { bs = 0; }
    if bs > MAX_ENCHANT_BOOKSHELVES { bs = MAX_ENCHANT_BOOKSHELVES; }
    let base = (r.rand_int(8) as i32) + 1 + (bs / 2) + (r.rand_int(bs + 1) as i32);
    let top_raw = base / 3;
    let top = if top_raw > 1 { top_raw } else { 1 };
    let mid = (base * 2) / 3 + 1;
    let bot = if base > bs * 2 { base } else { bs * 2 };
    return [top, mid, bot];
}

// Rolls an appropriate (enchantment_id, level) for the given item and table tier (0..2).
fn roll_enchant(item_id: u16, tier: i32, r: rng&) -> u8, u8 {
    let pr = item::props(item_id);
    var ench: u8 = ENCH_NONE;
    if pr.tool_kind == blocks::ToolKind.Sword {
        let pick = r.rand_int(3);
        ench = if pick == 0 { ENCH_SHARPNESS } else if pick == 1 { ENCH_KNOCKBACK } else { ENCH_UNBREAKING };
    } else if pr.tool_kind == blocks::ToolKind.Pickaxe
        || pr.tool_kind == blocks::ToolKind.Axe
        || pr.tool_kind == blocks::ToolKind.Shovel {
        let pick = r.rand_int(4);
        ench = if pick == 0 {
            ENCH_EFFICIENCY
        } else if pick == 1 {
            ENCH_FORTUNE
        } else if pick == 2 {
            ENCH_SILK_TOUCH
        } else {
            ENCH_UNBREAKING
        };
    } else if pr.armor_points > 0.0 {
        if item_id == item::ITEM_DIAMOND_BOOTS && r.rand_int(3) == 0 {
            ench = ENCH_FEATHER_FALLING;
        } else {
            ench = if r.rand_int(2) == 0 { ENCH_PROTECTION } else { ENCH_UNBREAKING };
        }
    } else {
        return ENCH_NONE, 0;
    }

    let cap = max_level(ench) as i32;
    if cap <= 1 { return ench, 1; }
    var t = tier;
    if t < 0 { t = 0; }
    if t > 2 { t = 2; }
    var lvl = 1 + t + (r.rand_int(2) as i32);
    if lvl > cap { lvl = cap; }
    if lvl < 1 { lvl = 1; }
    return ench, lvl as u8;
}
