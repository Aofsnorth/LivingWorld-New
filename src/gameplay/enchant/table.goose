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
        // Exact Java Random.nextInt rejection condition in i64 (avoids i32 wrap UB; Java rejects when sum > 0x7FFFFFFF).
        if (bits as i64) - val + (bound - 1) <= 2147483647 { break; }
    }
    return val;
}

fn java_random_next_float(jr: JavaRandom&) -> f32 {
    return (java_random_next(jr, 24) / JAVA_RANDOM_FLOAT_DIVISOR) as f32;
}

// Official Java 26.3 item enchantability table (0 = not enchanting-table enchantable;
// anvil-only items such as shears, shield, elytra, flint_and_steel, brush, sticks, compass,
// carved_pumpkin, and mob heads have enchantability 0 and are enchanted via anvil books).
fn is_head_or_skull_item(name: const u8[:]) -> bool {
    return name == "minecraft:carved_pumpkin"
        || name == "minecraft:player_head"
        || name == "minecraft:creeper_head"
        || name == "minecraft:zombie_head"
        || name == "minecraft:skeleton_skull"
        || name == "minecraft:wither_skeleton_skull"
        || name == "minecraft:dragon_head"
        || name == "minecraft:piglin_head";
}

fn is_anvil_only_durability_item(name: const u8[:]) -> bool {
    return name == "minecraft:shears"
        || name == "minecraft:flint_and_steel"
        || name == "minecraft:shield"
        || name == "minecraft:elytra"
        || name == "minecraft:brush"
        || name == "minecraft:carrot_on_a_stick"
        || name == "minecraft:warped_fungus_on_a_stick";
}

fn is_treasure_enchant(ench_id: u8) -> bool {
    return ench_id == ENCH_MENDING
        || ench_id == ENCH_FROST_WALKER
        || ench_id == ENCH_SOUL_SPEED
        || ench_id == ENCH_SWIFT_SNEAK
        || ench_id == ENCH_WIND_BURST
        || ench_id == ENCH_BINDING_CURSE
        || ench_id == ENCH_VANISHING_CURSE;
}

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

fn is_table_enchantable(item_id: u16) -> bool {
    return item_enchantability(item_id) > 0;
}

fn is_anvil_enchantable(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    var name: u8[>..] = [];
    item::append_name(item_id, name);
    if name == "minecraft:book" { return false; }
    if item_enchantability(item_id) > 0 { return true; }
    return name == "minecraft:enchanted_book"
        || name == "minecraft:compass"
        || name == "minecraft:recovery_compass"
        || is_anvil_only_durability_item(name)
        || is_head_or_skull_item(name);
}

// Java 26.3 enchantment eligibility matrix for both Enchanting Table (`via_anvil = false`)
// and Anvil (`via_anvil = true`), covering all tools, weapons, armor, mace, spears, shears,
// anvil-only durability items, compasses, carved_pumpkin, and mob heads.
fn is_enchant_eligible(ench_id: u8, item_id: u16, via_anvil: bool) -> bool {
    if max_level(ench_id) == 0 || item_id == item::ITEM_AIR { return false; }
    if !via_anvil && is_treasure_enchant(ench_id) { return false; }

    var name: u8[>..] = [];
    item::append_name(item_id, name);

    if name == "minecraft:book" {
        return !via_anvil;
    }
    if name == "minecraft:enchanted_book" {
        return via_anvil;
    }
    if name == "minecraft:compass" || name == "minecraft:recovery_compass" {
        return via_anvil && ench_id == ENCH_VANISHING_CURSE;
    }
    if is_head_or_skull_item(name) {
        return via_anvil && (ench_id == ENCH_BINDING_CURSE || ench_id == ENCH_VANISHING_CURSE);
    }
    if name == "minecraft:shears" {
        return via_anvil
            && (ench_id == ENCH_EFFICIENCY
                || ench_id == ENCH_UNBREAKING
                || ench_id == ENCH_MENDING
                || ench_id == ENCH_VANISHING_CURSE);
    }
    if name == "minecraft:elytra" {
        return via_anvil
            && (ench_id == ENCH_UNBREAKING
                || ench_id == ENCH_MENDING
                || ench_id == ENCH_BINDING_CURSE
                || ench_id == ENCH_VANISHING_CURSE);
    }
    if is_anvil_only_durability_item(name) {
        return via_anvil
            && (ench_id == ENCH_UNBREAKING
                || ench_id == ENCH_MENDING
                || ench_id == ENCH_VANISHING_CURSE);
    }
    if name == "minecraft:mace" {
        if ench_id == ENCH_DENSITY
            || ench_id == ENCH_BREACH
            || ench_id == ENCH_WIND_BURST
            || ench_id == ENCH_UNBREAKING
            || ench_id == ENCH_MENDING
            || ench_id == ENCH_VANISHING_CURSE {
            return true;
        }
        return via_anvil
            && (ench_id == ENCH_SMITE
                || ench_id == ENCH_BANE_OF_ARTHROPODS
                || ench_id == ENCH_FIRE_ASPECT);
    }
    if name == "minecraft:bow" {
        return ench_id == ENCH_POWER
            || ench_id == ENCH_PUNCH
            || ench_id == ENCH_FLAME
            || ench_id == ENCH_INFINITY
            || ench_id == ENCH_UNBREAKING
            || ench_id == ENCH_MENDING
            || ench_id == ENCH_VANISHING_CURSE;
    }
    if name == "minecraft:crossbow" {
        return ench_id == ENCH_QUICK_CHARGE
            || ench_id == ENCH_MULTISHOT
            || ench_id == ENCH_PIERCING
            || ench_id == ENCH_UNBREAKING
            || ench_id == ENCH_MENDING
            || ench_id == ENCH_VANISHING_CURSE;
    }
    if name == "minecraft:trident" {
        return ench_id == ENCH_IMPALING
            || ench_id == ENCH_LOYALTY
            || ench_id == ENCH_RIPTIDE
            || ench_id == ENCH_CHANNELING
            || ench_id == ENCH_UNBREAKING
            || ench_id == ENCH_MENDING
            || ench_id == ENCH_VANISHING_CURSE;
    }
    if name == "minecraft:fishing_rod" {
        return ench_id == ENCH_LUCK_OF_THE_SEA
            || ench_id == ENCH_LURE
            || ench_id == ENCH_UNBREAKING
            || ench_id == ENCH_MENDING
            || ench_id == ENCH_VANISHING_CURSE;
    }

    let is_sword = item::has_suffix(name, "_sword");
    let is_spear = item::has_suffix(name, "_spear");
    let is_axe = item::has_suffix(name, "_axe");
    let is_mining_tool = item::has_suffix(name, "_pickaxe")
        || item::has_suffix(name, "_shovel")
        || item::has_suffix(name, "_hoe");
    if is_sword {
        return ench_id == ENCH_SHARPNESS
            || ench_id == ENCH_SMITE
            || ench_id == ENCH_BANE_OF_ARTHROPODS
            || ench_id == ENCH_KNOCKBACK
            || ench_id == ENCH_FIRE_ASPECT
            || ench_id == ENCH_LOOTING
            || ench_id == ENCH_SWEEPING_EDGE
            || ench_id == ENCH_UNBREAKING
            || ench_id == ENCH_MENDING
            || ench_id == ENCH_VANISHING_CURSE;
    }
    if is_spear {
        return ench_id == ENCH_SHARPNESS
            || ench_id == ENCH_SMITE
            || ench_id == ENCH_BANE_OF_ARTHROPODS
            || ench_id == ENCH_KNOCKBACK
            || ench_id == ENCH_FIRE_ASPECT
            || ench_id == ENCH_LOOTING
            || ench_id == ENCH_LUNGE
            || ench_id == ENCH_UNBREAKING
            || ench_id == ENCH_MENDING
            || ench_id == ENCH_VANISHING_CURSE;
    }
    if is_axe {
        if ench_id == ENCH_EFFICIENCY || ench_id == ENCH_SILK_TOUCH || ench_id == ENCH_FORTUNE
            || ench_id == ENCH_UNBREAKING || ench_id == ENCH_MENDING || ench_id == ENCH_VANISHING_CURSE {
            return true;
        }
        return via_anvil
            && (ench_id == ENCH_SHARPNESS
                || ench_id == ENCH_SMITE
                || ench_id == ENCH_BANE_OF_ARTHROPODS);
    }
    if is_mining_tool {
        return ench_id == ENCH_EFFICIENCY
            || ench_id == ENCH_SILK_TOUCH
            || ench_id == ENCH_FORTUNE
            || ench_id == ENCH_UNBREAKING
            || ench_id == ENCH_MENDING
            || ench_id == ENCH_VANISHING_CURSE;
    }

    let is_armor = item::armor_slot(item_id) > 0;
    if is_armor {
        let is_head = item::has_suffix(name, "_helmet") || name == "minecraft:turtle_helmet";
        let is_chest = item::has_suffix(name, "_chestplate");
        let is_legs = item::has_suffix(name, "_leggings");
        let is_boots = item::has_suffix(name, "_boots");
        if is_protection_ench(ench_id)
            || ench_id == ENCH_UNBREAKING
            || ench_id == ENCH_MENDING
            || ench_id == ENCH_BINDING_CURSE
            || ench_id == ENCH_VANISHING_CURSE {
            return true;
        }
        if ench_id == ENCH_THORNS {
            return is_chest || via_anvil;
        }
        if is_head && (ench_id == ENCH_RESPIRATION || ench_id == ENCH_AQUA_AFFINITY) {
            return true;
        }
        if is_legs && ench_id == ENCH_SWIFT_SNEAK {
            return true;
        }
        if is_boots
            && (ench_id == ENCH_FEATHER_FALLING
                || ench_id == ENCH_DEPTH_STRIDER
                || ench_id == ENCH_FROST_WALKER
                || ench_id == ENCH_SOUL_SPEED) {
                return true;
            }
    }
    return false;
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
            let v = (base * 2) / 3 + 1;
            costs[1] = if v < 2 { 0 } else { v };
        } else {
            let v = if base > bs * 2 { base } else { bs * 2 };
            costs[2] = if v < 3 { 0 } else { v };
        }
    }
    return costs;
}

// Vanilla Enchanting Table 3-slot XP level costs for 0..15 surrounding bookshelves (legacy rng&).
fn enchant_table_costs(bookshelves: i32, r: rng&) -> i32[3] {
    var bs = bookshelves;
    if bs < 0 { bs = 0; }
    if bs > MAX_ENCHANT_BOOKSHELVES { bs = MAX_ENCHANT_BOOKSHELVES; }
    var costs: i32[3] = [0; 3];
    for slot in ENCHANT_TABLE_SLOTS {
        let base = (r.rand_int(8) as i32) + 1 + (bs / 2) + (r.rand_int(bs + 1) as i32);
        if slot == 0 {
            let v = base / 3;
            costs[0] = if v > 1 { v } else { 1 };
        } else if slot == 1 {
            let v = (base * 2) / 3 + 1;
            costs[1] = if v < 2 { 0 } else { v };
        } else {
            let v = if base > bs * 2 { base } else { bs * 2 };
            costs[2] = if v < 3 { 0 } else { v };
        }
    }
    return costs;
}

// Official Java 26.3 enchantment weights for weighted table & loot rolling.
fn enchant_weight(ench_id: u8) -> i32 {
    return match ench_id {
        ENCH_PROTECTION => 10,
        ENCH_SHARPNESS => 10,
        ENCH_EFFICIENCY => 10,
        ENCH_POWER => 10,
        ENCH_PIERCING => 10,
        ENCH_FIRE_PROTECTION => 5,
        ENCH_FEATHER_FALLING => 5,
        ENCH_PROJECTILE_PROTECTION => 5,
        ENCH_SMITE => 5,
        ENCH_BANE_OF_ARTHROPODS => 5,
        ENCH_KNOCKBACK => 5,
        ENCH_UNBREAKING => 5,
        ENCH_LOYALTY => 5,
        ENCH_QUICK_CHARGE => 5,
        ENCH_DENSITY => 5,
        ENCH_LUNGE => 5,
        ENCH_BLAST_PROTECTION => 2,
        ENCH_FIRE_ASPECT => 2,
        ENCH_LOOTING => 2,
        ENCH_SWEEPING_EDGE => 2,
        ENCH_FORTUNE => 2,
        ENCH_RESPIRATION => 2,
        ENCH_AQUA_AFFINITY => 2,
        ENCH_DEPTH_STRIDER => 2,
        ENCH_PUNCH => 2,
        ENCH_FLAME => 2,
        ENCH_IMPALING => 2,
        ENCH_RIPTIDE => 2,
        ENCH_LUCK_OF_THE_SEA => 2,
        ENCH_LURE => 2,
        ENCH_BREACH => 2,
        ENCH_FROST_WALKER => 2,
        ENCH_MENDING => 2,
        ENCH_WIND_BURST => 2,
        ENCH_THORNS => 1,
        ENCH_SILK_TOUCH => 1,
        ENCH_INFINITY => 1,
        ENCH_CHANNELING => 1,
        ENCH_MULTISHOT => 2,
        ENCH_SOUL_SPEED => 1,
        ENCH_SWIFT_SNEAK => 1,
        ENCH_BINDING_CURSE => 1,
        ENCH_VANISHING_CURSE => 1,
        _ => 0,
    };
}

// Official Java 26.3 enchantment min_cost(level) = base + per_level * (level - 1).
fn enchant_min_cost(ench_id: u8, lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    let d = lvl - 1;
    return match ench_id {
        ENCH_PROTECTION => 1 + 11 * d,
        ENCH_FIRE_PROTECTION => 10 + 8 * d,
        ENCH_FEATHER_FALLING => 5 + 6 * d,
        ENCH_BLAST_PROTECTION => 5 + 8 * d,
        ENCH_PROJECTILE_PROTECTION => 3 + 6 * d,
        ENCH_RESPIRATION => 10 + 10 * d,
        ENCH_AQUA_AFFINITY => 1,
        ENCH_THORNS => 10 + 20 * d,
        ENCH_DEPTH_STRIDER => 10 + 10 * d,
        ENCH_FROST_WALKER => 10 + 10 * d,
        ENCH_SOUL_SPEED => 10 + 10 * d,
        ENCH_SWIFT_SNEAK => 25 + 25 * d,
        ENCH_BINDING_CURSE => 25,
        ENCH_VANISHING_CURSE => 25,
        ENCH_SHARPNESS => 1 + 11 * d,
        ENCH_SMITE => 5 + 8 * d,
        ENCH_BANE_OF_ARTHROPODS => 5 + 8 * d,
        ENCH_KNOCKBACK => 5 + 20 * d,
        ENCH_FIRE_ASPECT => 10 + 20 * d,
        ENCH_LOOTING => 15 + 9 * d,
        ENCH_SWEEPING_EDGE => 5 + 9 * d,
        ENCH_EFFICIENCY => 1 + 10 * d,
        ENCH_SILK_TOUCH => 15,
        ENCH_UNBREAKING => 5 + 8 * d,
        ENCH_FORTUNE => 15 + 9 * d,
        ENCH_POWER => 1 + 10 * d,
        ENCH_PUNCH => 12 + 20 * d,
        ENCH_FLAME => 20,
        ENCH_INFINITY => 20,
        ENCH_LUCK_OF_THE_SEA => 15 + 9 * d,
        ENCH_LURE => 15 + 9 * d,
        ENCH_LOYALTY => 12 + 7 * d,
        ENCH_IMPALING => 1 + 8 * d,
        ENCH_RIPTIDE => 17 + 7 * d,
        ENCH_CHANNELING => 25,
        ENCH_MULTISHOT => 20,
        ENCH_QUICK_CHARGE => 12 + 20 * d,
        ENCH_PIERCING => 1 + 10 * d,
        ENCH_MENDING => 25,
        ENCH_DENSITY => 5 + 8 * d,
        ENCH_BREACH => 15 + 9 * d,
        ENCH_WIND_BURST => 15 + 9 * d,
        ENCH_LUNGE => 5 + 8 * d,
        _ => 0,
    };
}

// Official Java 26.3 enchantment max_cost(level).
fn enchant_max_cost(ench_id: u8, lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    let min_c = enchant_min_cost(ench_id, lvl);
    return match ench_id {
        ENCH_PROTECTION => min_c + 11,
        ENCH_FIRE_PROTECTION => min_c + 8,
        ENCH_FEATHER_FALLING => min_c + 6,
        ENCH_BLAST_PROTECTION => min_c + 8,
        ENCH_PROJECTILE_PROTECTION => min_c + 6,
        ENCH_RESPIRATION => min_c + 30,
        ENCH_AQUA_AFFINITY => 41,
        ENCH_THORNS => 40 + 20 * lvl,
        ENCH_DEPTH_STRIDER => min_c + 15,
        ENCH_FROST_WALKER => min_c + 15,
        ENCH_SOUL_SPEED => min_c + 15,
        ENCH_SWIFT_SNEAK => min_c + 50,
        ENCH_BINDING_CURSE => 50,
        ENCH_VANISHING_CURSE => 50,
        ENCH_SHARPNESS => min_c + 20,
        ENCH_SMITE => min_c + 20,
        ENCH_BANE_OF_ARTHROPODS => min_c + 20,
        ENCH_KNOCKBACK => min_c + 50,
        ENCH_FIRE_ASPECT => min_c + 50,
        ENCH_LOOTING => 50 + min_c,
        ENCH_SWEEPING_EDGE => min_c + 15,
        ENCH_EFFICIENCY => min_c + 50,
        ENCH_SILK_TOUCH => 65,
        ENCH_UNBREAKING => min_c + 50,
        ENCH_FORTUNE => 50 + min_c,
        ENCH_POWER => min_c + 15,
        ENCH_PUNCH => min_c + 25,
        ENCH_FLAME => 50,
        ENCH_INFINITY => 50,
        ENCH_LUCK_OF_THE_SEA => 50 + min_c,
        ENCH_LURE => 50 + min_c,
        ENCH_LOYALTY => 50,
        ENCH_IMPALING => min_c + 20,
        ENCH_RIPTIDE => 50,
        ENCH_CHANNELING => 50,
        ENCH_MULTISHOT => 50,
        ENCH_QUICK_CHARGE => 50,
        ENCH_PIERCING => 50,
        ENCH_MENDING => 75,
        ENCH_DENSITY => min_c + 20,
        ENCH_BREACH => 50 + min_c,
        ENCH_WIND_BURST => 50 + min_c,
        ENCH_LUNGE => min_c + 20,
        _ => 0,
    };
}

// Exact Java 26.3 EnchantmentHelper.selectEnchantment using JavaRandom(enchantment_seed + slot).
fn select_enchantments_java(enchantment_seed: i64, slot: i32, cost: i32, item_id: u16) -> EnchantSet {
    var out = EnchantSet {};
    let ench = item_enchantability(item_id);
    if ench <= 0 || cost <= 0 { return out; }

    var jr = java_random_from_seed(enchantment_seed + slot);
    var level = cost + 1 + java_random_next_int(jr, ench / 4 + 1) + java_random_next_int(jr, ench / 4 + 1);
    let f = (java_random_next_float(jr) + java_random_next_float(jr) - 1.0) * 0.15;
    let scaled = (level * (1.0 + f) + 0.5) as i32;
    level = if scaled < 1 { 1 } else { scaled };

    var cand_ids:     u8[43]  = [0; 43];
    var cand_lvls:    u8[43]  = [0; 43];
    var cand_weights: i32[43] = [0; 43];
    var cand_len:     i64     = 0;

    var eid: i32 = 1;
    while eid <= ENCH_COUNT {
        let id = eid as u8;
        if is_enchant_eligible(id, item_id, false) {
            let w = enchant_weight(id);
            if w > 0 {
                var l: i32 = max_level(id);
                while l >= 1 {
                    if level >= enchant_min_cost(id, l) && level <= enchant_max_cost(id, l) {
                        cand_ids[cand_len] = id;
                        cand_lvls[cand_len] = l as u8;
                        cand_weights[cand_len] = w;
                        cand_len++;
                        break;
                    }
                    l--;
                }
            }
        }
        eid++;
    }
    if cand_len == 0 { return out; }

    var total_w: i32 = 0;
    for i in cand_len { total_w += cand_weights[i]; }
    if total_w <= 0 { return out; }

    var roll_w = java_random_next_int(jr, total_w);
    for i in cand_len {
        roll_w -= cand_weights[i];
        if roll_w < 0 {
            out.entries.push(EnchantEntry { id: cand_ids[i], level: cand_lvls[i] });
            break;
        }
    }

    while java_random_next_int(jr, 50) <= level {
        var rem_w: i32 = 0;
        for i in cand_len {
            var ok = true;
            for e in out.entries {
                if e.id == cand_ids[i] || !are_compatible(e.id, cand_ids[i]) {
                    ok = false;
                    break;
                }
            }
            if ok { rem_w += cand_weights[i]; }
        }
        if rem_w <= 0 { break; }
        var r2 = java_random_next_int(jr, rem_w);
        for i in cand_len {
            var ok = true;
            for e in out.entries {
                if e.id == cand_ids[i] || !are_compatible(e.id, cand_ids[i]) {
                    ok = false;
                    break;
                }
            }
            if ok {
                r2 -= cand_weights[i];
                if r2 < 0 {
                    if out.entries.len < MAX_ITEM_ENCHANTS {
                        out.entries.push(EnchantEntry { id: cand_ids[i], level: cand_lvls[i] });
                    }
                    break;
                }
            }
        }
        level = level / 2;
    }

    var name: u8[>..] = [];
    item::append_name(item_id, name);
    if name == "minecraft:book" && out.entries.len > 1 {
        let drop_idx: i64 = java_random_next_int(jr, out.entries.len as i32);
        var j = drop_idx;
        while j + 1 < out.entries.len {
            out.entries[j] = out.entries[j + 1];
            j++;
        }
        out.entries.pop();
    }
    return out;
}

// Rolls an appropriate (enchantment_id, level) for any table-enchantable item and tier (0..2).
fn roll_enchant(item_id: u16, tier: i32, r: rng&) -> u8, u8 {
    if item_enchantability(item_id) <= 0 { return ENCH_NONE, 0; }
    var pool:     u8[43]  = [0; 43];
    var weights:  i32[43] = [0; 43];
    var pool_len: i64     = 0;
    var total_w:  i32     = 0;
    var eid:      i32     = 1;
    while eid <= ENCH_COUNT {
        let id = eid as u8;
        if is_enchant_eligible(id, item_id, false) {
            let w = enchant_weight(id);
            if w > 0 {
                pool[pool_len] = id;
                weights[pool_len] = w;
                total_w += w;
                pool_len++;
            }
        }
        eid++;
    }
    if pool_len == 0 || total_w <= 0 { return ENCH_NONE, 0; }
    var roll_w = r.rand_int(total_w) as i32;
    var ench: u8 = pool[0];
    for i in pool_len {
        roll_w -= weights[i];
        if roll_w < 0 {
            ench = pool[i];
            break;
        }
    }

    let cap: i32 = max_level(ench);
    if cap <= 1 { return ench, 1; }
    var t = tier;
    if t < 0 { t = 0; }
    if t > 2 { t = 2; }
    let spread: i64 = if t == 2 && cap >= 5 { 3 } else { 2 };
    var lvl = 1 + t + (r.rand_int(spread) as i32);
    if lvl > cap { lvl = cap; }
    if lvl < 1 { lvl = 1; }
    return ench, lvl as u8;
}
