// Edition-agnostic vanilla enchantment IDs, types, metadata, and compatibility rules.
//
// Public invariants:
// - Canonical IDs are dense `1..ENCH_COUNT` (`43`) with `ENCH_NONE = 0`; unknown IDs report `max_level == 0`.
// - `EnchantSet` is a fixed-capacity inline array (`EnchantEntry[..16]`, `MAX_ITEM_ENCHANTS = 16`) with zero dynamic allocation.
namespace enchant;

import std;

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
const MAX_ITEM_ENCHANTS: i64 = 16;

fn count() -> i32 {
    return ENCH_COUNT;
}

struct EnchantEntry {
    id:    u8 = 0,
    level: u8 = 0,
}

// Inline fixed-capacity enchantment set attachable to inventory items or combat queries.
struct EnchantSet {
    entries: EnchantEntry[..16] = [],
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
    if max_level(a) == 0 || max_level(b) == 0 { return false; }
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
