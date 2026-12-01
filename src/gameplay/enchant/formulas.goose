// Edition-agnostic vanilla enchantment combat, mining, fortune, looting, EPF, and durability formulas.
namespace enchant;

import std;
import gameplay.enchant.types;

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
