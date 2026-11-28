// Edition-agnostic vanilla enchanting formulas, item enchantment attachment sets,
// compatibility rules, anvil combining, table level costs, and enchantment rolling.
namespace enchant;

import std;
import gameplay.blocks;
import gameplay.item;

const ENCH_NONE:                  u8 = 0;
const ENCH_SHARPNESS:             u8 = 1;
const ENCH_EFFICIENCY:            u8 = 2;
const ENCH_FORTUNE:               u8 = 3;
const ENCH_SILK_TOUCH:            u8 = 4;
const ENCH_PROTECTION:            u8 = 5;
const ENCH_FEATHER_FALLING:       u8 = 6;
const ENCH_KNOCKBACK:             u8 = 7;
const ENCH_UNBREAKING:            u8 = 8;
const ENCH_SMITE:                 u8 = 9;
const ENCH_BANE_OF_ARTHROPODS:    u8 = 10;
const ENCH_FIRE_ASPECT:           u8 = 11;
const ENCH_LOOTING:               u8 = 12;
const ENCH_SWEEPING_EDGE:         u8 = 13;
const ENCH_FIRE_PROTECTION:       u8 = 14;
const ENCH_BLAST_PROTECTION:      u8 = 15;
const ENCH_PROJECTILE_PROTECTION: u8 = 16;
const ENCH_THORNS:                u8 = 17;
const ENCH_RESPIRATION:           u8 = 18;
const ENCH_AQUA_AFFINITY:         u8 = 19;
const ENCH_DEPTH_STRIDER:         u8 = 20;
const ENCH_POWER:                 u8 = 21;
const ENCH_PUNCH:                 u8 = 22;
const ENCH_FLAME:                 u8 = 23;
const ENCH_INFINITY:              u8 = 24;
const ENCH_MENDING:               u8 = 25;
const ENCH_FROST_WALKER:          u8 = 26;
const ENCH_SOUL_SPEED:            u8 = 27;
const ENCH_SWIFT_SNEAK:           u8 = 28;
const ENCH_BINDING_CURSE:         u8 = 29;
const ENCH_VANISHING_CURSE:       u8 = 30;
const ENCH_LOYALTY:               u8 = 31;
const ENCH_IMPALING:              u8 = 32;
const ENCH_RIPTIDE:               u8 = 33;
const ENCH_CHANNELING:            u8 = 34;
const ENCH_MULTISHOT:             u8 = 35;
const ENCH_PIERCING:              u8 = 36;
const ENCH_QUICK_CHARGE:          u8 = 37;
const ENCH_LUCK_OF_THE_SEA:       u8 = 38;
const ENCH_LURE:                  u8 = 39;
const ENCH_DENSITY:               u8 = 40;
const ENCH_BREACH:                u8 = 41;
const ENCH_WIND_BURST:            u8 = 42;
const ENCH_LUNGE:                 u8 = 43;

const ENCH_COUNT:        i32 = 43;
const MAX_ITEM_ENCHANTS: i64 = 8;

fn count() -> i32 {
    return ENCH_COUNT;
}

struct EnchantEntry {
    id:    u8 = 0,
    level: u8 = 0,
}

// Inline fixed-capacity enchantment set attachable to inventory items or combat queries.
struct EnchantSet {
    entries: EnchantEntry[..8] = [],
}

fn max_level(ench_id: u8) -> u8 {
    return match ench_id {
        ENCH_SHARPNESS => 5,
        ENCH_SMITE => 5,
        ENCH_BANE_OF_ARTHROPODS => 5,
        ENCH_EFFICIENCY => 5,
        ENCH_POWER => 5,
        ENCH_IMPALING => 5,
        ENCH_DENSITY => 5,
        ENCH_PROTECTION => 4,
        ENCH_FIRE_PROTECTION => 4,
        ENCH_BLAST_PROTECTION => 4,
        ENCH_PROJECTILE_PROTECTION => 4,
        ENCH_FEATHER_FALLING => 4,
        ENCH_PIERCING => 4,
        ENCH_BREACH => 4,
        ENCH_FORTUNE => 3,
        ENCH_UNBREAKING => 3,
        ENCH_LOOTING => 3,
        ENCH_SWEEPING_EDGE => 3,
        ENCH_THORNS => 3,
        ENCH_RESPIRATION => 3,
        ENCH_DEPTH_STRIDER => 3,
        ENCH_SOUL_SPEED => 3,
        ENCH_SWIFT_SNEAK => 3,
        ENCH_LOYALTY => 3,
        ENCH_RIPTIDE => 3,
        ENCH_QUICK_CHARGE => 3,
        ENCH_LUCK_OF_THE_SEA => 3,
        ENCH_LURE => 3,
        ENCH_WIND_BURST => 3,
        ENCH_LUNGE => 3,
        ENCH_KNOCKBACK => 2,
        ENCH_FIRE_ASPECT => 2,
        ENCH_PUNCH => 2,
        ENCH_FROST_WALKER => 2,
        ENCH_SILK_TOUCH => 1,
        ENCH_AQUA_AFFINITY => 1,
        ENCH_FLAME => 1,
        ENCH_INFINITY => 1,
        ENCH_MENDING => 1,
        ENCH_BINDING_CURSE => 1,
        ENCH_VANISHING_CURSE => 1,
        ENCH_CHANNELING => 1,
        ENCH_MULTISHOT => 1,
        _ => 0,
    };
}

fn id_by_name(name: const u8[:]) -> u8 {
    if name == "sharpness" || name == "minecraft:sharpness" { return ENCH_SHARPNESS; }
    if name == "efficiency" || name == "minecraft:efficiency" { return ENCH_EFFICIENCY; }
    if name == "fortune" || name == "minecraft:fortune" { return ENCH_FORTUNE; }
    if name == "silk_touch" || name == "minecraft:silk_touch" { return ENCH_SILK_TOUCH; }
    if name == "protection" || name == "minecraft:protection" { return ENCH_PROTECTION; }
    if name == "feather_falling" || name == "minecraft:feather_falling" { return ENCH_FEATHER_FALLING; }
    if name == "knockback" || name == "minecraft:knockback" { return ENCH_KNOCKBACK; }
    if name == "unbreaking" || name == "minecraft:unbreaking" { return ENCH_UNBREAKING; }
    if name == "smite" || name == "minecraft:smite" { return ENCH_SMITE; }
    if name == "bane_of_arthropods" || name == "minecraft:bane_of_arthropods" { return ENCH_BANE_OF_ARTHROPODS; }
    if name == "fire_aspect" || name == "minecraft:fire_aspect" { return ENCH_FIRE_ASPECT; }
    if name == "looting" || name == "minecraft:looting" { return ENCH_LOOTING; }
    if name == "sweeping_edge" || name == "minecraft:sweeping_edge" { return ENCH_SWEEPING_EDGE; }
    if name == "fire_protection" || name == "minecraft:fire_protection" { return ENCH_FIRE_PROTECTION; }
    if name == "blast_protection" || name == "minecraft:blast_protection" { return ENCH_BLAST_PROTECTION; }
    if name == "projectile_protection" || name == "minecraft:projectile_protection" { return ENCH_PROJECTILE_PROTECTION; }
    if name == "thorns" || name == "minecraft:thorns" { return ENCH_THORNS; }
    if name == "respiration" || name == "minecraft:respiration" { return ENCH_RESPIRATION; }
    if name == "aqua_affinity" || name == "minecraft:aqua_affinity" { return ENCH_AQUA_AFFINITY; }
    if name == "depth_strider" || name == "minecraft:depth_strider" { return ENCH_DEPTH_STRIDER; }
    if name == "power" || name == "minecraft:power" { return ENCH_POWER; }
    if name == "punch" || name == "minecraft:punch" { return ENCH_PUNCH; }
    if name == "flame" || name == "minecraft:flame" { return ENCH_FLAME; }
    if name == "infinity" || name == "minecraft:infinity" { return ENCH_INFINITY; }
    if name == "mending" || name == "minecraft:mending" { return ENCH_MENDING; }
    if name == "frost_walker" || name == "minecraft:frost_walker" { return ENCH_FROST_WALKER; }
    if name == "soul_speed" || name == "minecraft:soul_speed" { return ENCH_SOUL_SPEED; }
    if name == "swift_sneak" || name == "minecraft:swift_sneak" { return ENCH_SWIFT_SNEAK; }
    if name == "binding_curse" || name == "minecraft:binding_curse" { return ENCH_BINDING_CURSE; }
    if name == "vanishing_curse" || name == "minecraft:vanishing_curse" { return ENCH_VANISHING_CURSE; }
    if name == "loyalty" || name == "minecraft:loyalty" { return ENCH_LOYALTY; }
    if name == "impaling" || name == "minecraft:impaling" { return ENCH_IMPALING; }
    if name == "riptide" || name == "minecraft:riptide" { return ENCH_RIPTIDE; }
    if name == "channeling" || name == "minecraft:channeling" { return ENCH_CHANNELING; }
    if name == "multishot" || name == "minecraft:multishot" { return ENCH_MULTISHOT; }
    if name == "piercing" || name == "minecraft:piercing" { return ENCH_PIERCING; }
    if name == "quick_charge" || name == "minecraft:quick_charge" { return ENCH_QUICK_CHARGE; }
    if name == "luck_of_the_sea" || name == "minecraft:luck_of_the_sea" { return ENCH_LUCK_OF_THE_SEA; }
    if name == "lure" || name == "minecraft:lure" { return ENCH_LURE; }
    if name == "density" || name == "minecraft:density" { return ENCH_DENSITY; }
    if name == "breach" || name == "minecraft:breach" { return ENCH_BREACH; }
    if name == "wind_burst" || name == "minecraft:wind_burst" { return ENCH_WIND_BURST; }
    if name == "lunge" || name == "minecraft:lunge" { return ENCH_LUNGE; }
    return ENCH_NONE;
}

fn name_by_id(ench_id: u8) -> const u8[:] {
    return match ench_id {
        ENCH_SHARPNESS => "minecraft:sharpness",
        ENCH_EFFICIENCY => "minecraft:efficiency",
        ENCH_FORTUNE => "minecraft:fortune",
        ENCH_SILK_TOUCH => "minecraft:silk_touch",
        ENCH_PROTECTION => "minecraft:protection",
        ENCH_FEATHER_FALLING => "minecraft:feather_falling",
        ENCH_KNOCKBACK => "minecraft:knockback",
        ENCH_UNBREAKING => "minecraft:unbreaking",
        ENCH_SMITE => "minecraft:smite",
        ENCH_BANE_OF_ARTHROPODS => "minecraft:bane_of_arthropods",
        ENCH_FIRE_ASPECT => "minecraft:fire_aspect",
        ENCH_LOOTING => "minecraft:looting",
        ENCH_SWEEPING_EDGE => "minecraft:sweeping_edge",
        ENCH_FIRE_PROTECTION => "minecraft:fire_protection",
        ENCH_BLAST_PROTECTION => "minecraft:blast_protection",
        ENCH_PROJECTILE_PROTECTION => "minecraft:projectile_protection",
        ENCH_THORNS => "minecraft:thorns",
        ENCH_RESPIRATION => "minecraft:respiration",
        ENCH_AQUA_AFFINITY => "minecraft:aqua_affinity",
        ENCH_DEPTH_STRIDER => "minecraft:depth_strider",
        ENCH_POWER => "minecraft:power",
        ENCH_PUNCH => "minecraft:punch",
        ENCH_FLAME => "minecraft:flame",
        ENCH_INFINITY => "minecraft:infinity",
        ENCH_MENDING => "minecraft:mending",
        ENCH_FROST_WALKER => "minecraft:frost_walker",
        ENCH_SOUL_SPEED => "minecraft:soul_speed",
        ENCH_SWIFT_SNEAK => "minecraft:swift_sneak",
        ENCH_BINDING_CURSE => "minecraft:binding_curse",
        ENCH_VANISHING_CURSE => "minecraft:vanishing_curse",
        ENCH_LOYALTY => "minecraft:loyalty",
        ENCH_IMPALING => "minecraft:impaling",
        ENCH_RIPTIDE => "minecraft:riptide",
        ENCH_CHANNELING => "minecraft:channeling",
        ENCH_MULTISHOT => "minecraft:multishot",
        ENCH_PIERCING => "minecraft:piercing",
        ENCH_QUICK_CHARGE => "minecraft:quick_charge",
        ENCH_LUCK_OF_THE_SEA => "minecraft:luck_of_the_sea",
        ENCH_LURE => "minecraft:lure",
        ENCH_DENSITY => "minecraft:density",
        ENCH_BREACH => "minecraft:breach",
        ENCH_WIND_BURST => "minecraft:wind_burst",
        ENCH_LUNGE => "minecraft:lunge",
        _ => "",
    };
}

fn is_damage_ench(id: u8) -> bool {
    return id == ENCH_SHARPNESS
        || id == ENCH_SMITE
        || id == ENCH_BANE_OF_ARTHROPODS
        || id == ENCH_IMPALING
        || id == ENCH_DENSITY
        || id == ENCH_BREACH;
}

fn is_protection_ench(id: u8) -> bool {
    return id == ENCH_PROTECTION
        || id == ENCH_FIRE_PROTECTION
        || id == ENCH_BLAST_PROTECTION
        || id == ENCH_PROJECTILE_PROTECTION;
}

// Vanilla Java 26.3 enchantment mutual-exclusion rules.
fn are_compatible(a: u8, b: u8) -> bool {
    if a == ENCH_NONE || b == ENCH_NONE { return false; }
    if a == b { return true; }
    // #minecraft:exclusive_set/mining
    if (a == ENCH_SILK_TOUCH && b == ENCH_FORTUNE) || (a == ENCH_FORTUNE && b == ENCH_SILK_TOUCH) {
        return false;
    }
    // #minecraft:exclusive_set/damage
    if is_damage_ench(a) && is_damage_ench(b) { return false; }
    // #minecraft:exclusive_set/armor
    if is_protection_ench(a) && is_protection_ench(b) { return false; }
    // #minecraft:exclusive_set/bow
    if (a == ENCH_INFINITY && b == ENCH_MENDING) || (a == ENCH_MENDING && b == ENCH_INFINITY) {
        return false;
    }
    // #minecraft:exclusive_set/boots
    if (a == ENCH_DEPTH_STRIDER && b == ENCH_FROST_WALKER) || (a == ENCH_FROST_WALKER && b == ENCH_DEPTH_STRIDER) {
        return false;
    }
    // #minecraft:exclusive_set/crossbow
    if (a == ENCH_MULTISHOT && b == ENCH_PIERCING) || (a == ENCH_PIERCING && b == ENCH_MULTISHOT) {
        return false;
    }
    // #minecraft:exclusive_set/riptide (riptide conflicts with loyalty & channeling; loyalty + channeling are compatible)
    if (a == ENCH_RIPTIDE && (b == ENCH_LOYALTY || b == ENCH_CHANNELING))
        || (b == ENCH_RIPTIDE && (a == ENCH_LOYALTY || a == ENCH_CHANNELING)) {
        return false;
    }
    return true;
}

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
    let is_armor = pr.armor_points > 0.0 || name == "minecraft:turtle_helmet";
    let is_head = item::has_suffix(name, "_helmet") || name == "minecraft:turtle_helmet";
    let is_legs = item::has_suffix(name, "_leggings");
    let is_boots = item::has_suffix(name, "_boots");
    let is_bow = name == "minecraft:bow";
    let is_crossbow = name == "minecraft:crossbow";
    let is_trident = name == "minecraft:trident";
    let is_mace = name == "minecraft:mace";
    let is_fishing_rod = name == "minecraft:fishing_rod";
    let is_spear = item::has_suffix(name, "_spear");
    let is_damageable = item::is_damageable(item_id);

    if ench_id == ENCH_UNBREAKING || ench_id == ENCH_MENDING {
        return is_damageable || is_sword || is_tool || is_armor || is_bow;
    }
    if ench_id == ENCH_VANISHING_CURSE {
        return is_damageable || is_armor || name == "minecraft:compass" || name == "minecraft:carved_pumpkin";
    }
    if ench_id == ENCH_BINDING_CURSE {
        return is_armor || name == "minecraft:elytra" || name == "minecraft:carved_pumpkin";
    }
    if ench_id == ENCH_SHARPNESS {
        return is_sword || is_axe;
    }
    if ench_id == ENCH_SMITE || ench_id == ENCH_BANE_OF_ARTHROPODS {
        return is_sword || is_axe || is_mace;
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

// Vanilla Enchanting Table 3-slot XP level costs for 0..15 surrounding bookshelves.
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
