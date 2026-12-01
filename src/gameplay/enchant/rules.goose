// Edition-agnostic vanilla EnchantSet attachment/query helpers, item applicability,
// anvil combining, math formulas, table level costs, and enchantment rolling.
namespace enchant;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.enchant.types;

// --- EnchantSet attachment & query helpers -----------------------------------------

fn get_level(es: EnchantSet&, ench_id: u8) -> u8 {
    for e in es.entries {
        if e.id == ench_id { return e.level; }
    }
    return 0;
}

fn has_enchant(es: EnchantSet&, ench_id: u8) -> bool {
    return get_level(es, ench_id) > 0;
}

fn enchant_count(es: EnchantSet&) -> i64 {
    return es.entries.len;
}

fn clear_enchants(es: EnchantSet&) {
    es.entries.clear();
}

// Attach or upgrade an enchantment on an item set, enforcing vanilla mutual exclusions and max level.
fn set_enchant(es: EnchantSet&, ench_id: u8, level: u8) -> bool {
    let cap = max_level(ench_id);
    if cap == 0 || level == 0 { return false; }
    let clamped = if level > cap { cap } else { level };

    for &e in es.entries {
        if e.id == ench_id {
            e.level = clamped;
            return true;
        }
        if !are_compatible(e.id, ench_id) { return false; }
    }
    if es.entries.len >= MAX_ITEM_ENCHANTS { return false; }
    es.entries.push(EnchantEntry { id: ench_id, level: clamped });
    return true;
}

fn remove_enchant(es: EnchantSet&, ench_id: u8) -> bool {
    for i in es.entries.len {
        if es.entries[i].id == ench_id {
            var j = i;
            while j + 1 < es.entries.len {
                es.entries[j] = es.entries[j + 1];
                j++;
            }
            es.entries.pop();
            return true;
        }
    }
    return false;
}

fn is_skull_item(name: const u8[:]) -> bool {
    return name == "minecraft:player_head"
        || name == "minecraft:creeper_head"
        || name == "minecraft:zombie_head"
        || name == "minecraft:skeleton_skull"
        || name == "minecraft:wither_skeleton_skull"
        || name == "minecraft:dragon_head"
        || name == "minecraft:piglin_head";
}

// Reports whether an enchantment can legitimately apply to item_id (Java 26.3 tags).
fn is_applicable_to_item(ench_id: u8, item_id: u16) -> bool {
    if max_level(ench_id) == 0 || item_id == item::ITEM_AIR { return false; }
    let pr = item::props(item_id);
    var name: u8[>..] = [];
    item::append_name(item_id, name);

    let is_sword = match pr.tool_kind { Sword => true, _ => false };
    let is_axe = match pr.tool_kind { Axe => true, _ => false };
    let is_hoe = item::is_hoe(item_id);
    let is_tool = match pr.tool_kind {
        Pickaxe => true,
        Axe => true,
        Shovel => true,
        _ => is_hoe,
    };
    let is_armor = item::armor_slot(item_id) > 0;
    let is_head = item::has_suffix(name, "_helmet") || name == "minecraft:turtle_helmet";
    let is_legs = item::has_suffix(name, "_leggings");
    let is_boots = item::has_suffix(name, "_boots");
    let is_bow = name == "minecraft:bow";
    let is_crossbow = name == "minecraft:crossbow";
    let is_trident = name == "minecraft:trident";
    let is_mace = name == "minecraft:mace";
    let is_fishing_rod = name == "minecraft:fishing_rod";
    let is_spear = item::has_suffix(name, "_spear");
    let is_skull = is_skull_item(name);
    let is_durability_enchantable = item::is_damageable(item_id) && name != "minecraft:wolf_armor";

    if ench_id == ENCH_UNBREAKING || ench_id == ENCH_MENDING {
        return is_durability_enchantable;
    }
    if ench_id == ENCH_VANISHING_CURSE {
        return is_durability_enchantable
            || name == "minecraft:compass"
            || name == "minecraft:carved_pumpkin"
            || is_skull;
    }
    if ench_id == ENCH_BINDING_CURSE {
        return is_armor || name == "minecraft:elytra" || name == "minecraft:carved_pumpkin" || is_skull;
    }
    if ench_id == ENCH_SHARPNESS {
        return is_sword || is_spear || is_axe;
    }
    if ench_id == ENCH_SMITE || ench_id == ENCH_BANE_OF_ARTHROPODS {
        return is_sword || is_spear || is_axe || is_mace;
    }
    if ench_id == ENCH_KNOCKBACK || ench_id == ENCH_LOOTING {
        return is_sword || is_spear;
    }
    if ench_id == ENCH_FIRE_ASPECT {
        return is_sword || is_mace || is_spear;
    }
    if ench_id == ENCH_SWEEPING_EDGE {
        return is_sword;
    }
    if ench_id == ENCH_EFFICIENCY {
        return is_tool || name == "minecraft:shears";
    }
    if ench_id == ENCH_FORTUNE || ench_id == ENCH_SILK_TOUCH {
        return is_tool;
    }
    if is_protection_ench(ench_id) || ench_id == ENCH_THORNS {
        return is_armor;
    }
    if ench_id == ENCH_RESPIRATION || ench_id == ENCH_AQUA_AFFINITY {
        return is_head;
    }
    if ench_id == ENCH_SWIFT_SNEAK {
        return is_legs;
    }
    if ench_id == ENCH_FEATHER_FALLING || ench_id == ENCH_DEPTH_STRIDER
        || ench_id == ENCH_FROST_WALKER || ench_id == ENCH_SOUL_SPEED {
        return is_boots;
    }
    if ench_id == ENCH_POWER || ench_id == ENCH_PUNCH || ench_id == ENCH_FLAME || ench_id == ENCH_INFINITY {
        return is_bow;
    }
    if ench_id == ENCH_MULTISHOT || ench_id == ENCH_PIERCING || ench_id == ENCH_QUICK_CHARGE {
        return is_crossbow;
    }
    if ench_id == ENCH_LOYALTY || ench_id == ENCH_IMPALING || ench_id == ENCH_RIPTIDE || ench_id == ENCH_CHANNELING {
        return is_trident;
    }
    if ench_id == ENCH_LUCK_OF_THE_SEA || ench_id == ENCH_LURE {
        return is_fishing_rod;
    }
    if ench_id == ENCH_DENSITY || ench_id == ENCH_BREACH || ench_id == ENCH_WIND_BURST {
        return is_mace;
    }
    if ench_id == ENCH_LUNGE {
        return is_spear;
    }
    return false;
}

// Combine two EnchantSets using vanilla anvil rules (equal levels promote +1 up to cap;
// incompatible sacrifice enchants are skipped). Returns (combined_set, xp_level_cost).
fn anvil_combine(base: EnchantSet, sacrifice: EnchantSet) -> EnchantSet, i32 {
    var out = base;
    var cost: i32 = 0;
    for s in sacrifice.entries {
        let cap = max_level(s.id);
        if cap == 0 || s.level == 0 { continue; }
        let cur = get_level(out, s.id);
        if cur > 0 {
            var next = if cur == s.level { cur + 1 } else if s.level > cur { s.level } else { cur };
            if next > cap { next = cap; }
            if next > cur {
                let _ = set_enchant(out, s.id, next);
                cost += next;
            }
        } else {
            if set_enchant(out, s.id, s.level) {
                cost += s.level;
            }
        }
    }
    return out, cost;
}

// --- Vanilla enchantment math formulas ---------------------------------------------

// Vanilla Sharpness bonus damage: 0.5 * level + 0.5 for level >= 1.
fn sharpness_bonus(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    return 0.5 * lvl + 0.5;
}

// Vanilla Smite / Bane of Arthropods bonus damage: 2.5 * level.
fn smite_bonus(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    return 2.5 * lvl;
}

// Vanilla Efficiency mining speed bonus: level^2 + 1 for level >= 1.
fn efficiency_bonus(lvl: i32) -> f32 {
    if lvl <= 0 { return 0.0; }
    return (lvl * lvl) + 1;
}

// Vanilla 26.3 Mace Density bonus damage: 0.5 * level * fall_distance.
fn density_bonus(lvl: i32, fall_distance: f64) -> f64 {
    if lvl <= 0 || fall_distance <= 0.0 { return 0.0; }
    return 0.5 * lvl * fall_distance;
}

// Vanilla 26.3 Mace Breach armor effectiveness reduction: 0.15 * level (capped at 1.0).
fn breach_armor_reduction(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    let r = 0.15 * lvl;
    return if r > 1.0 { 1.0 } else { r };
}

// Vanilla 26.3 Sweeping Edge ratio: level / (level + 1).
fn sweeping_edge_ratio(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    return (lvl as f64) / (lvl + 1);
}

// Vanilla 26.3 Fire Aspect burn duration: 80 ticks (4 seconds) per level.
fn fire_aspect_burn_ticks(lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    return lvl * 80;
}

// Vanilla 26.3 Power arrow damage multiplier bonus: 0.25 * (level + 1).
fn power_arrow_bonus(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    return 0.25 * (lvl + 1);
}

// Vanilla 26.3 Crossbow Quick Charge draw time in ticks: max(0, 25 - 5 * level).
fn quick_charge_ticks(lvl: i32) -> i32 {
    let t = 25 - lvl * 5;
    return if t > 0 { t } else { 0 };
}

// Vanilla 26.3 Swift Sneak sneak speed factor: min(1.0, 0.3 + 0.15 * level).
fn swift_sneak_factor(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.3; }
    let f = 0.3 + 0.15 * lvl;
    return if f > 1.0 { 1.0 } else { f };
}

// Vanilla 26.3 Thorns proc chance: 0.15 * level.
fn thorns_proc_chance(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    let c = 0.15 * lvl;
    return if c > 1.0 { 1.0 } else { c };
}

// Vanilla 26.3 Impaling bonus damage against aquatic mobs: 2.5 * level.
fn impaling_bonus(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    return 2.5 * lvl;
}

// Vanilla 26.3 Spear Lunge forward impulse magnitude: 0.458 * level.
fn lunge_impulse(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    return 0.458 * lvl;
}

// Vanilla 26.3 Spear Lunge food exhaustion cost: 4.0 * level.
fn lunge_exhaustion(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    return 4.0 * lvl;
}

// Vanilla Fortune ore_drops multiplier:
// Level L gives uniform roll in [-1, L]; negative maps to 0; multiplier = roll + 1 (in [1, L+1]).
fn fortune_ore_multiplier(lvl: i32, r: rng&) -> i32 {
    if lvl <= 0 { return 1; }
    let clamped = if lvl > 255 { 255 } else { lvl };
    let roll = (r.rand_int(clamped + 2) as i32) - 1;
    if roll <= 0 { return 1; }
    return roll + 1;
}

// Vanilla Fortune uniform bonus count (redstone, glowstone, crops): uniform [0, level].
fn fortune_uniform_bonus(lvl: i32, r: rng&) -> i32 {
    if lvl <= 0 { return 0; }
    let clamped = if lvl > 255 { 255 } else { lvl };
    return r.rand_int(clamped + 1) as i32;
}

// Vanilla Looting common-drop quantity bonus: uniform [0, level].
fn looting_bonus_count(lvl: i32, r: rng&) -> i32 {
    if lvl <= 0 { return 0; }
    let clamped = if lvl > 255 { 255 } else { lvl };
    return r.rand_int(clamped + 1) as i32;
}

// Vanilla Looting rare-drop chance bonus: +1% (+100 bps) per level, capped at 10000 bps (100%).
fn looting_rare_chance_bps(base_bps: i32, lvl: i32) -> i32 {
    if lvl <= 0 { return base_bps; }
    let clamped = if lvl > 255 { 255 } else { lvl };
    let boosted = base_bps + clamped * 100;
    return if boosted > 10000 { 10000 } else { boosted };
}

// Vanilla Protection EPF contribution per armor piece (capped at 4).
fn protection_epf(lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    if lvl > 4 { return 4; }
    return lvl;
}

// Vanilla Feather Falling EPF contribution (3 per level, capped at 12).
fn feather_falling_epf(lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    let capped = if lvl > 4 { 4 } else { lvl };
    return capped * 3;
}

// Compute total capped EPF (0..20) across an armor set for a damage type.
fn total_protection_epf(
    armor_sets: const EnchantSet[:],
    is_fall:    bool,
    is_fire:    bool,
    is_blast:   bool,
    is_proj:    bool,
) -> i32 {
    var epf: i32 = 0;
    for s in armor_sets {
        for e in s.entries {
            let lvl = e.level as i32;
            if e.id == ENCH_PROTECTION {
                epf += protection_epf(lvl);
            } else if is_fall && e.id == ENCH_FEATHER_FALLING {
                epf += feather_falling_epf(lvl);
            } else if is_fire && e.id == ENCH_FIRE_PROTECTION {
                epf += lvl * 2;
            } else if is_blast && e.id == ENCH_BLAST_PROTECTION {
                epf += lvl * 2;
            } else if is_proj && e.id == ENCH_PROJECTILE_PROTECTION {
                epf += lvl * 2;
            }
        }
    }
    return if epf > 20 { 20 } else { epf };
}

fn apply_epf_reduction(damage: f64, epf: i32) -> f64 {
    if damage <= 0.0 || epf <= 0 { return damage; }
    let capped = if epf > 20 { 20 } else { epf };
    return damage * (1.0 - capped / 25.0);
}

// Returns true if Unbreaking prevents 1 point of durability loss.
fn unbreaking_prevents_damage(lvl: i32, is_armor: bool, r: rng&) -> bool {
    if lvl <= 0 { return false; }
    if is_armor {
        // Armor has 60% base chance to take damage; remaining 40% is divided by (lvl + 1).
        if r.rand_int(100) < 60 { return false; }
        return r.rand_int(lvl + 1) > 0;
    }
    return r.rand_int(lvl + 1) > 0;
}

// Exact Java 26.3 48-bit LCG (java.util.Random / LegacyRandomSource) for enchanting determinism.
const JAVA_LCG_MULT: u64 = 25214903917; // 0x5DEECE66D
const JAVA_LCG_ADD:  u64 = 11;          // 0xB
const JAVA_LCG_MASK: u64 = 281474976710655; // (1 << 48) - 1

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
    return (java_random_next(jr, 24) / 16777216.0) as f32;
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
    if bs > 15 { bs = 15; }
    var jr = java_random_from_seed(enchantment_seed);
    var costs: i32[3] = [0; 3];
    for slot in 3 {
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
    if bs > 15 { bs = 15; }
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
