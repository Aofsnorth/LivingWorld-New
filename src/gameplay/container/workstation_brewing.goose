// Edition-agnostic vanilla 26.3 Brewing Stand workstation engine:
// 400-tick brew, blaze powder fuel = 20 uses, all 46 vanilla 26.3 potions.
//
// Public invariants:
// - Deterministic 20 Hz brewing cadence: `BREW_TIME_TICKS = 400` (20 s), `BLAZE_POWDER_FUEL_USES = 20`.
// - `potion_protocol_id` and `potion_slot_from_protocol_id` form a bijection over all `POTION_REGISTRY_COUNT = 46`
//   Java 26.3 potion IDs (`0..45`), with `PotionKind.Empty` and `PotionKind.GlassBottle` mapping to `-1`.
namespace container;

import std;
import gameplay.item;
import gameplay.container.types;

const BREW_TIME_TICKS:        i32 = 400; // 20 seconds at 20 Hz
const BLAZE_POWDER_FUEL_USES: i32 = 20;
const POTION_REGISTRY_COUNT:  i32 = 46;  // Official 26.3 minecraft:potion entries (protocol_id 0..45)

enum PotionKind {
    Empty,
    Water,
    Awkward,
    Mundane,
    Thick,
    NightVision,
    Invisibility,
    Leaping,
    FireResistance,
    Swiftness,
    Slowness,
    WaterBreathing,
    Healing,
    Harming,
    Poison,
    Regeneration,
    Strength,
    Weakness,
    SlowFalling,
    TurtleMaster,
    Luck,
    WindCharged,
    Weaving,
    Oozing,
    Infested,
    GlassBottle,
}

struct PotionSlot {
    kind:         PotionKind = PotionKind.Empty,
    extended:     bool       = false,
    amplified:    bool       = false,
    is_splash:    bool       = false,
    is_lingering: bool       = false,
}

// Map a PotionSlot to its official Minecraft 26.3 minecraft:potion protocol_id (0..45), or -1 if Empty/GlassBottle.
fn potion_protocol_id(slot: PotionSlot) -> i32 {
    return match slot.kind {
        Empty => -1,
        GlassBottle => -1,
        Water => 0,
        Mundane => 1,
        Thick => 2,
        Awkward => 3,
        NightVision => if slot.extended { 5 } else { 4 },
        Invisibility => if slot.extended { 7 } else { 6 },
        Leaping => if slot.extended { 9 } else if slot.amplified { 10 } else { 8 },
        FireResistance => if slot.extended { 12 } else { 11 },
        Swiftness => if slot.extended { 14 } else if slot.amplified { 15 } else { 13 },
        Slowness => if slot.extended { 17 } else if slot.amplified { 18 } else { 16 },
        TurtleMaster => if slot.extended { 20 } else if slot.amplified { 21 } else { 19 },
        WaterBreathing => if slot.extended { 23 } else { 22 },
        Healing => if slot.amplified { 25 } else { 24 },
        Harming => if slot.amplified { 27 } else { 26 },
        Poison => if slot.extended { 29 } else if slot.amplified { 30 } else { 28 },
        Regeneration => if slot.extended { 32 } else if slot.amplified { 33 } else { 31 },
        Strength => if slot.extended { 35 } else if slot.amplified { 36 } else { 34 },
        Weakness => if slot.extended { 38 } else { 37 },
        Luck => 39,
        SlowFalling => if slot.extended { 41 } else { 40 },
        WindCharged => 42,
        Weaving => 43,
        Oozing => 44,
        Infested => 45,
    };
}

// Map an official Minecraft 26.3 minecraft:potion protocol_id (0..45) back to its PotionSlot.
fn potion_slot_from_protocol_id(id: i32) -> PotionSlot {
    return match id {
        0 => PotionSlot { kind: PotionKind.Water },
        1 => PotionSlot { kind: PotionKind.Mundane },
        2 => PotionSlot { kind: PotionKind.Thick },
        3 => PotionSlot { kind: PotionKind.Awkward },
        4 => PotionSlot { kind: PotionKind.NightVision },
        5 => PotionSlot { kind: PotionKind.NightVision, extended: true },
        6 => PotionSlot { kind: PotionKind.Invisibility },
        7 => PotionSlot { kind: PotionKind.Invisibility, extended: true },
        8 => PotionSlot { kind: PotionKind.Leaping },
        9 => PotionSlot { kind: PotionKind.Leaping, extended: true },
        10 => PotionSlot { kind: PotionKind.Leaping, amplified: true },
        11 => PotionSlot { kind: PotionKind.FireResistance },
        12 => PotionSlot { kind: PotionKind.FireResistance, extended: true },
        13 => PotionSlot { kind: PotionKind.Swiftness },
        14 => PotionSlot { kind: PotionKind.Swiftness, extended: true },
        15 => PotionSlot { kind: PotionKind.Swiftness, amplified: true },
        16 => PotionSlot { kind: PotionKind.Slowness },
        17 => PotionSlot { kind: PotionKind.Slowness, extended: true },
        18 => PotionSlot { kind: PotionKind.Slowness, amplified: true },
        19 => PotionSlot { kind: PotionKind.TurtleMaster },
        20 => PotionSlot { kind: PotionKind.TurtleMaster, extended: true },
        21 => PotionSlot { kind: PotionKind.TurtleMaster, amplified: true },
        22 => PotionSlot { kind: PotionKind.WaterBreathing },
        23 => PotionSlot { kind: PotionKind.WaterBreathing, extended: true },
        24 => PotionSlot { kind: PotionKind.Healing },
        25 => PotionSlot { kind: PotionKind.Healing, amplified: true },
        26 => PotionSlot { kind: PotionKind.Harming },
        27 => PotionSlot { kind: PotionKind.Harming, amplified: true },
        28 => PotionSlot { kind: PotionKind.Poison },
        29 => PotionSlot { kind: PotionKind.Poison, extended: true },
        30 => PotionSlot { kind: PotionKind.Poison, amplified: true },
        31 => PotionSlot { kind: PotionKind.Regeneration },
        32 => PotionSlot { kind: PotionKind.Regeneration, extended: true },
        33 => PotionSlot { kind: PotionKind.Regeneration, amplified: true },
        34 => PotionSlot { kind: PotionKind.Strength },
        35 => PotionSlot { kind: PotionKind.Strength, extended: true },
        36 => PotionSlot { kind: PotionKind.Strength, amplified: true },
        37 => PotionSlot { kind: PotionKind.Weakness },
        38 => PotionSlot { kind: PotionKind.Weakness, extended: true },
        39 => PotionSlot { kind: PotionKind.Luck },
        40 => PotionSlot { kind: PotionKind.SlowFalling },
        41 => PotionSlot { kind: PotionKind.SlowFalling, extended: true },
        42 => PotionSlot { kind: PotionKind.WindCharged },
        43 => PotionSlot { kind: PotionKind.Weaving },
        44 => PotionSlot { kind: PotionKind.Oozing },
        45 => PotionSlot { kind: PotionKind.Infested },
        _ => PotionSlot {},
    };
}

// Official Minecraft 26.3 minecraft:potion registry name for a PotionSlot, or "" if Empty.
fn potion_name(slot: PotionSlot) -> const u8[:] {
    return match potion_protocol_id(slot) {
        0 => "minecraft:water",
        1 => "minecraft:mundane",
        2 => "minecraft:thick",
        3 => "minecraft:awkward",
        4 => "minecraft:night_vision",
        5 => "minecraft:long_night_vision",
        6 => "minecraft:invisibility",
        7 => "minecraft:long_invisibility",
        8 => "minecraft:leaping",
        9 => "minecraft:long_leaping",
        10 => "minecraft:strong_leaping",
        11 => "minecraft:fire_resistance",
        12 => "minecraft:long_fire_resistance",
        13 => "minecraft:swiftness",
        14 => "minecraft:long_swiftness",
        15 => "minecraft:strong_swiftness",
        16 => "minecraft:slowness",
        17 => "minecraft:long_slowness",
        18 => "minecraft:strong_slowness",
        19 => "minecraft:turtle_master",
        20 => "minecraft:long_turtle_master",
        21 => "minecraft:strong_turtle_master",
        22 => "minecraft:water_breathing",
        23 => "minecraft:long_water_breathing",
        24 => "minecraft:healing",
        25 => "minecraft:strong_healing",
        26 => "minecraft:harming",
        27 => "minecraft:strong_harming",
        28 => "minecraft:poison",
        29 => "minecraft:long_poison",
        30 => "minecraft:strong_poison",
        31 => "minecraft:regeneration",
        32 => "minecraft:long_regeneration",
        33 => "minecraft:strong_regeneration",
        34 => "minecraft:strength",
        35 => "minecraft:long_strength",
        36 => "minecraft:strong_strength",
        37 => "minecraft:weakness",
        38 => "minecraft:long_weakness",
        39 => "minecraft:luck",
        40 => "minecraft:slow_falling",
        41 => "minecraft:long_slow_falling",
        42 => "minecraft:wind_charged",
        43 => "minecraft:weaving",
        44 => "minecraft:oozing",
        45 => "minecraft:infested",
        _ => "",
    };
}

// Look up official Minecraft 26.3 minecraft:potion protocol_id by resource name, or -1 if unknown.
fn potion_id_by_name(name: const u8[:]) -> i32 {
    for id in POTION_REGISTRY_COUNT {
        let slot = potion_slot_from_protocol_id(id);
        if potion_name(slot) == name { return id; }
    }
    return -1;
}

// Canonical Java 26.3 / Bedrock 26.66 status effect payload for any of the 46 minecraft:potion types.
// Primary effect is always populated when count >= 1; Turtle Master populates secondary (count == 2).
struct PotionEffectSpec {
    count:          i32         = 0,
    effect1:        const u8[:] = "",
    amplifier1:     u8          = 0,
    duration_ticks: i32         = 0,
    is_instant:     bool        = false,
    effect2:        const u8[:] = "",
    amplifier2:     u8          = 0,
}

// Vanilla Java 26.3 potion duration scaling:
// - Drinkable & Splash: 1x base_ticks
// - Lingering: 1/4 base_ticks (instant stays 1)
// - Tipped Arrow: 1/8 base_ticks (instant stays 1)
fn potion_duration_scaled(base_ticks: i32, is_instant: bool, is_lingering: bool, is_tipped_arrow: bool) -> i32 {
    if base_ticks <= 0 { return 0; }
    if is_instant { return 1; }
    if is_tipped_arrow {
        let d = base_ticks / 8;
        return if d > 0 { d } else { 1 };
    }
    if is_lingering {
        let d = base_ticks / 4;
        return if d > 0 { d } else { 1 };
    }
    return base_ticks;
}

// Canonical Java 26.3 effect durations (ticks) and amplifiers for all 46 minecraft:potion entries.
fn potion_effect_spec(slot: PotionSlot) -> PotionEffectSpec {
    let pid = potion_protocol_id(slot);
    var spec = match pid {
        4 => PotionEffectSpec { count: 1, effect1: "night_vision", amplifier1: 0, duration_ticks: 3600 },
        5 => PotionEffectSpec { count: 1, effect1: "night_vision", amplifier1: 0, duration_ticks: 9600 },
        6 => PotionEffectSpec { count: 1, effect1: "invisibility", amplifier1: 0, duration_ticks: 3600 },
        7 => PotionEffectSpec { count: 1, effect1: "invisibility", amplifier1: 0, duration_ticks: 9600 },
        8 => PotionEffectSpec { count: 1, effect1: "jump_boost", amplifier1: 0, duration_ticks: 3600 },
        9 => PotionEffectSpec { count: 1, effect1: "jump_boost", amplifier1: 0, duration_ticks: 9600 },
        10 => PotionEffectSpec { count: 1, effect1: "jump_boost", amplifier1: 1, duration_ticks: 1800 },
        11 => PotionEffectSpec { count: 1, effect1: "fire_resistance", amplifier1: 0, duration_ticks: 3600 },
        12 => PotionEffectSpec { count: 1, effect1: "fire_resistance", amplifier1: 0, duration_ticks: 9600 },
        13 => PotionEffectSpec { count: 1, effect1: "speed", amplifier1: 0, duration_ticks: 3600 },
        14 => PotionEffectSpec { count: 1, effect1: "speed", amplifier1: 0, duration_ticks: 9600 },
        15 => PotionEffectSpec { count: 1, effect1: "speed", amplifier1: 1, duration_ticks: 1800 },
        16 => PotionEffectSpec { count: 1, effect1: "slowness", amplifier1: 0, duration_ticks: 1800 },
        17 => PotionEffectSpec { count: 1, effect1: "slowness", amplifier1: 0, duration_ticks: 4800 },
        18 => PotionEffectSpec { count: 1, effect1: "slowness", amplifier1: 3, duration_ticks: 400 },
        19 => PotionEffectSpec { count: 2, effect1: "slowness", amplifier1: 3, duration_ticks: 400, effect2: "resistance", amplifier2: 2 },
        20 => PotionEffectSpec { count: 2, effect1: "slowness", amplifier1: 3, duration_ticks: 800, effect2: "resistance", amplifier2: 2 },
        21 => PotionEffectSpec { count: 2, effect1: "slowness", amplifier1: 5, duration_ticks: 400, effect2: "resistance", amplifier2: 3 },
        22 => PotionEffectSpec { count: 1, effect1: "water_breathing", amplifier1: 0, duration_ticks: 3600 },
        23 => PotionEffectSpec { count: 1, effect1: "water_breathing", amplifier1: 0, duration_ticks: 9600 },
        24 => PotionEffectSpec { count: 1, effect1: "instant_health", amplifier1: 0, duration_ticks: 1, is_instant: true },
        25 => PotionEffectSpec { count: 1, effect1: "instant_health", amplifier1: 1, duration_ticks: 1, is_instant: true },
        26 => PotionEffectSpec { count: 1, effect1: "instant_damage", amplifier1: 0, duration_ticks: 1, is_instant: true },
        27 => PotionEffectSpec { count: 1, effect1: "instant_damage", amplifier1: 1, duration_ticks: 1, is_instant: true },
        28 => PotionEffectSpec { count: 1, effect1: "poison", amplifier1: 0, duration_ticks: 900 },
        29 => PotionEffectSpec { count: 1, effect1: "poison", amplifier1: 0, duration_ticks: 1800 },
        30 => PotionEffectSpec { count: 1, effect1: "poison", amplifier1: 1, duration_ticks: 432 },
        31 => PotionEffectSpec { count: 1, effect1: "regeneration", amplifier1: 0, duration_ticks: 900 },
        32 => PotionEffectSpec { count: 1, effect1: "regeneration", amplifier1: 0, duration_ticks: 1800 },
        33 => PotionEffectSpec { count: 1, effect1: "regeneration", amplifier1: 1, duration_ticks: 450 },
        34 => PotionEffectSpec { count: 1, effect1: "strength", amplifier1: 0, duration_ticks: 3600 },
        35 => PotionEffectSpec { count: 1, effect1: "strength", amplifier1: 0, duration_ticks: 9600 },
        36 => PotionEffectSpec { count: 1, effect1: "strength", amplifier1: 1, duration_ticks: 1800 },
        37 => PotionEffectSpec { count: 1, effect1: "weakness", amplifier1: 0, duration_ticks: 1800 },
        38 => PotionEffectSpec { count: 1, effect1: "weakness", amplifier1: 0, duration_ticks: 4800 },
        39 => PotionEffectSpec { count: 1, effect1: "luck", amplifier1: 0, duration_ticks: 6000 },
        40 => PotionEffectSpec { count: 1, effect1: "slow_falling", amplifier1: 0, duration_ticks: 1800 },
        41 => PotionEffectSpec { count: 1, effect1: "slow_falling", amplifier1: 0, duration_ticks: 4800 },
        42 => PotionEffectSpec { count: 1, effect1: "wind_charged", amplifier1: 0, duration_ticks: 3600 },
        43 => PotionEffectSpec { count: 1, effect1: "weaving", amplifier1: 0, duration_ticks: 3600 },
        44 => PotionEffectSpec { count: 1, effect1: "oozing", amplifier1: 0, duration_ticks: 3600 },
        45 => PotionEffectSpec { count: 1, effect1: "infested", amplifier1: 0, duration_ticks: 3600 },
        _ => PotionEffectSpec {},
    };
    if spec.count > 0 && slot.is_lingering {
        spec.duration_ticks = potion_duration_scaled(spec.duration_ticks, spec.is_instant, true, false);
    }
    return spec;
}

struct BrewingStandData {
    x:                     i32             = 0,
    y:                     i32             = 0,
    z:                     i32             = 0,
    active:                bool            = true,
    bottles:               PotionSlot[3]   = [PotionSlot {}; 3],
    ingredient:            item::ItemStack = item::ItemStack {},
    fuel:                  item::ItemStack = item::ItemStack {},
    fuel_uses:             i32             = 0,
    brew_ticks:            i32             = 0,
    dim:                   i32             = 0,
    pending_remainder:     item::ItemStack = item::ItemStack {},
    brewing_ingredient_id: u16             = 0,
}

fn brew_potion_slot(slot: PotionSlot, ingredient_id: u16) -> PotionSlot, bool {
    if slot.kind == PotionKind.Empty || slot.kind == PotionKind.GlassBottle || ingredient_id == item::ITEM_AIR {
        return slot, false;
    }
    var out = slot;

    // Container form upgrades
    if is_named(ingredient_id, "minecraft:gunpowder") {
        if !slot.is_splash && !slot.is_lingering {
            out.is_splash = true;
            return out, true;
        }
        return slot, false;
    }
    if is_named(ingredient_id, "minecraft:dragon_breath") {
        if slot.is_splash && !slot.is_lingering {
            out.is_splash = false;
            out.is_lingering = true;
            return out, true;
        }
        return slot, false;
    }

    // Base water recipes (checked before duration/potency modifiers so Water + Redstone -> Mundane
    // and Water + Glowstone Dust -> Thick)
    if slot.kind == PotionKind.Water {
        out.extended = false;
        out.amplified = false;
        if is_named(ingredient_id, "minecraft:nether_wart") {
            out.kind = PotionKind.Awkward;
            return out, true;
        }
        if is_named(ingredient_id, "minecraft:fermented_spider_eye") {
            out.kind = PotionKind.Weakness;
            return out, true;
        }
        if is_named(ingredient_id, "minecraft:glowstone_dust") {
            out.kind = PotionKind.Thick;
            return out, true;
        }
        if ingredient_id == item::ITEM_REDSTONE
            || is_named(ingredient_id, "minecraft:sugar")
            || is_named(ingredient_id, "minecraft:blaze_powder")
            || is_named(ingredient_id, "minecraft:glistering_melon_slice")
            || is_named(ingredient_id, "minecraft:ghast_tear")
            || is_named(ingredient_id, "minecraft:magma_cream")
            || is_named(ingredient_id, "minecraft:spider_eye")
            || is_named(ingredient_id, "minecraft:rabbit_foot") {
            out.kind = PotionKind.Mundane;
            return out, true;
        }
        return slot, false;
    }

    // Duration / potency modifiers
    if ingredient_id == item::ITEM_REDSTONE {
        let can_extend = match slot.kind {
            NightVision => true,
            Invisibility => true,
            Leaping => true,
            FireResistance => true,
            Swiftness => true,
            Slowness => true,
            WaterBreathing => true,
            Poison => true,
            Regeneration => true,
            Strength => true,
            Weakness => true,
            SlowFalling => true,
            TurtleMaster => true,
            _ => false,
        };
        if can_extend && !slot.extended && !slot.amplified {
            out.extended = true;
            return out, true;
        }
        return slot, false;
    }
    if is_named(ingredient_id, "minecraft:glowstone_dust") {
        let can_amp = match slot.kind {
            Leaping => true,
            Swiftness => true,
            Slowness => true,
            Healing => true,
            Harming => true,
            Poison => true,
            Regeneration => true,
            Strength => true,
            TurtleMaster => true,
            _ => false,
        };
        if can_amp && !slot.amplified && !slot.extended {
            out.amplified = true;
            return out, true;
        }
        return slot, false;
    }

    // Awkward potion -> primary effects
    if slot.kind == PotionKind.Awkward {
        out.extended = false;
        out.amplified = false;
        if is_named(ingredient_id, "minecraft:sugar") { out.kind = PotionKind.Swiftness; return out, true; }
        if is_named(ingredient_id, "minecraft:blaze_powder") { out.kind = PotionKind.Strength; return out, true; }
        if is_named(ingredient_id, "minecraft:glistering_melon_slice") { out.kind = PotionKind.Healing; return out, true; }
        if is_named(ingredient_id, "minecraft:ghast_tear") { out.kind = PotionKind.Regeneration; return out, true; }
        if is_named(ingredient_id, "minecraft:magma_cream") { out.kind = PotionKind.FireResistance; return out, true; }
        if is_named(ingredient_id, "minecraft:golden_carrot") { out.kind = PotionKind.NightVision; return out, true; }
        if is_named(ingredient_id, "minecraft:pufferfish") { out.kind = PotionKind.WaterBreathing; return out, true; }
        if is_named(ingredient_id, "minecraft:spider_eye") { out.kind = PotionKind.Poison; return out, true; }
        if is_named(ingredient_id, "minecraft:rabbit_foot") { out.kind = PotionKind.Leaping; return out, true; }
        if is_named(ingredient_id, "minecraft:phantom_membrane") { out.kind = PotionKind.SlowFalling; return out, true; }
        if is_named(ingredient_id, "minecraft:turtle_helmet") { out.kind = PotionKind.TurtleMaster; return out, true; }
        if is_named(ingredient_id, "minecraft:stone") { out.kind = PotionKind.Infested; return out, true; }
        if is_named(ingredient_id, "minecraft:slime_block") { out.kind = PotionKind.Oozing; return out, true; }
        if is_named(ingredient_id, "minecraft:cobweb") { out.kind = PotionKind.Weaving; return out, true; }
        if is_named(ingredient_id, "minecraft:breeze_rod") { out.kind = PotionKind.WindCharged; return out, true; }
        return slot, false;
    }

    // Fermented spider eye corruption
    if is_named(ingredient_id, "minecraft:fermented_spider_eye") {
        if slot.kind == PotionKind.NightVision {
            out.kind = PotionKind.Invisibility;
            out.amplified = false;
            return out, true;
        }
        if slot.kind == PotionKind.Swiftness || slot.kind == PotionKind.Leaping {
            out.kind = PotionKind.Slowness;
            // Vanilla 26.3: strong_swiftness/strong_leaping -> base slowness (not strong_slowness)
            out.amplified = false;
            return out, true;
        }
        if slot.kind == PotionKind.Healing || slot.kind == PotionKind.Poison {
            out.kind = PotionKind.Harming;
            out.extended = false;
            return out, true;
        }
    }

    return slot, false;
}

// Bitmask of occupied bottle slots (bit 0..2 -> has_bottle_0/1/2 block-state properties).
fn brewing_bottle_mask(b: BrewingStandData&) -> u8 {
    var mask: u8 = 0;
    for i in 3 {
        if b.bottles[i].kind != PotionKind.Empty {
            mask = mask | ((1 as u8) << i);
        }
    }
    return mask;
}

// Vanilla Java 26.3 comparator output (0..15) for a 5-slot brewing stand (3 bottles + ingredient + fuel).
fn brewing_comparator_signal(b: BrewingStandData&) -> i32 {
    var total_fill: f64 = 0.0;
    var non_empty:  i32 = 0;
    for i in 3 {
        if b.bottles[i].kind != PotionKind.Empty {
            total_fill += 1.0;
            non_empty++;
        }
    }
    if !item::is_empty(b.ingredient) {
        let max_st = item::props(b.ingredient.item_id).max_stack as f64;
        if max_st > 0.0 {
            let ratio = b.ingredient.count / max_st;
            total_fill += if ratio > 1.0 { 1.0 } else if ratio < 0.0 { 0.0 } else { ratio };
        }
        non_empty++;
    }
    if !item::is_empty(b.fuel) {
        let max_st = item::props(b.fuel.item_id).max_stack as f64;
        if max_st > 0.0 {
            let ratio = b.fuel.count / max_st;
            total_fill += if ratio > 1.0 { 1.0 } else if ratio < 0.0 { 0.0 } else { ratio };
        }
        non_empty++;
    }
    if non_empty == 0 { return 0; }
    let avg = total_fill / 5.0;
    let sig = (1.0 + avg * 14.0) as i32;
    return if sig < 0 { 0 } else if sig > 15 { 15 } else { sig };
}

fn can_brew_stand(b: BrewingStandData&) -> bool {
    if item::is_empty(b.ingredient) { return false; }
    for i in 3 {
        let _, ok = brew_potion_slot(b.bottles[i], b.ingredient.item_id);
        if ok { return true; }
    }
    return false;
}

// Advance a brewing stand by 1 tick. Consumes blaze powder for 20 uses and brews after 400 ticks.
// Returns true on the tick a brew completes.
fn tick_brewing_stand(b: BrewingStandData&) -> bool {
    if !b.active { return false; }

    if b.fuel_uses < 0 { b.fuel_uses = 0; }
    if b.brew_ticks < 0 { b.brew_ticks = 0; }

    // Refuel from blaze powder whenever fuel_uses == 0
    if b.fuel_uses <= 0 && !item::is_empty(b.fuel) && is_named(b.fuel.item_id, "minecraft:blaze_powder") {
        b.fuel_uses = BLAZE_POWDER_FUEL_USES;
        if b.fuel.count <= 1 {
            b.fuel = item::empty_stack();
        } else {
            b.fuel.count--;
        }
    }

    if b.fuel_uses <= 0 || !can_brew_stand(b) {
        b.brew_ticks = 0;
        b.brewing_ingredient_id = item::ITEM_AIR;
        return false;
    }

    // Vanilla 26.3: swapping the ingredient mid-brew resets progress to 0
    if b.brew_ticks > 0 && b.brewing_ingredient_id != item::ITEM_AIR && b.ingredient.item_id != b.brewing_ingredient_id {
        b.brew_ticks = 0;
        b.brewing_ingredient_id = item::ITEM_AIR;
        return false;
    }
    b.brewing_ingredient_id = b.ingredient.item_id;

    b.brew_ticks++;
    if b.brew_ticks < BREW_TIME_TICKS { return false; }

    b.brew_ticks = 0;
    b.brewing_ingredient_id = item::ITEM_AIR;
    let ing = b.ingredient.item_id;
    for i in 3 {
        let next, ok = brew_potion_slot(b.bottles[i], ing);
        if ok { b.bottles[i] = next; }
    }
    if b.ingredient.count <= 1 {
        if is_named(ing, "minecraft:dragon_breath") {
            let gb = item::id_by_name("minecraft:glass_bottle");
            b.ingredient = if gb != item::ITEM_AIR {
                item::ItemStack { item_id: gb, count: 1 }
            } else {
                item::empty_stack()
            };
        } else {
            b.ingredient = item::empty_stack();
        }
    } else {
        b.ingredient.count--;
        if is_named(ing, "minecraft:dragon_breath") {
            let gb = item::id_by_name("minecraft:glass_bottle");
            if gb != item::ITEM_AIR {
                if !item::is_empty(b.pending_remainder) && b.pending_remainder.item_id == gb {
                    let max_st = item::props(gb).max_stack;
                    if b.pending_remainder.count < max_st {
                        b.pending_remainder.count++;
                    }
                } else {
                    b.pending_remainder = item::ItemStack { item_id: gb, count: 1 };
                }
            }
        }
    }
    b.fuel_uses--;
    return true;
}

// Drain any ejected crafting-remainder drop queued by `tick_brewing_stand`
// (e.g., `minecraft:glass_bottle` when brewing with stacked `minecraft:dragon_breath`).
fn take_brewing_remainder(b: BrewingStandData&) -> item::ItemStack {
    let drop = b.pending_remainder;
    b.pending_remainder = item::empty_stack();
    return drop;
}

// Advance a brewing stand by 1 tick and return `(brewed, remainder_drop)`.
fn tick_brewing_stand_with_remainder(b: BrewingStandData&) -> bool, item::ItemStack {
    let brewed = tick_brewing_stand(b);
    if !brewed { return false, item::empty_stack(); }
    return true, take_brewing_remainder(b);
}
