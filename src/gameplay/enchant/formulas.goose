// Edition-agnostic vanilla enchantment combat, mining, fortune, looting, EPF, and durability formulas.
//
// Public invariants:
// - Pure deterministic formulas: non-positive levels return `0` (or `0.3` baseline for `swift_sneak_factor`).
// - EPF sums cap at `EPF_CAP = 20` (80% via `/ 25.0`), probability/reduction factors clamp to `[0.0, 1.0]`,
//   and `quick_charge_ticks` clamps to `>= 0`.
namespace enchant;

import std;
import gameplay.combat.types;
import gameplay.enchant.types;

const MAX_ENCHANT_LEVEL_CLAMP:              i32 = 255;
const BPS_SCALE:                            i32 = 10000;
const LOOTING_RARE_STEP_BPS:                i32 = 100;
const EPF_CAP:                              i32 = 20;
const EPF_DIVISOR:                          f64 = 25.0;
const PROTECTION_EPF_PER_PIECE_CAP:         i32 = 4;
const FEATHER_FALLING_EPF_PER_LEVEL:        i32 = 3;
const SPECIALIZED_PROTECTION_EPF_PER_LEVEL: i32 = 2;
const ARMOR_UNBREAKING_BASE_DAMAGE_PCT:     i32 = 60;
const FIRE_ASPECT_TICKS_PER_LEVEL:          i32 = 80;
const QUICK_CHARGE_BASE_TICKS:              i32 = 25;
const QUICK_CHARGE_REDUCTION_PER_LEVEL:     i32 = 5;

fn clamp_ench_lvl(lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    return if lvl > MAX_ENCHANT_LEVEL_CLAMP { MAX_ENCHANT_LEVEL_CLAMP } else { lvl };
}

// Vanilla Sharpness bonus damage: Java = 0.5 * level + 0.5, Bedrock = 1.25 * level for level >= 1.
fn sharpness_bonus(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    if combat::is_bedrock_mechanics() { return 1.25 * lvl; }
    return 0.5 * lvl + 0.5;
}

// Vanilla Smite / Bane of Arthropods bonus damage: 2.5 * level.
fn smite_bonus(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    return 2.5 * lvl;
}

// Vanilla Efficiency mining speed bonus: level^2 + 1 for level >= 1.
fn efficiency_bonus(lvl: i32) -> f32 {
    let clamped = clamp_ench_lvl(lvl);
    if clamped <= 0 { return 0.0; }
    return (clamped * clamped) + 1;
}

// Vanilla 26.3 Mace Density bonus damage: 0.5 * level * fall_distance.
fn density_bonus(lvl: i32, fall_distance: f64) -> f64 {
    let clamped = clamp_ench_lvl(lvl);
    if clamped <= 0 || !is_finite(fall_distance) || !(fall_distance > 0.0) { return 0.0; }
    return 0.5 * clamped * fall_distance;
}

// Vanilla 26.3 Mace Breach armor effectiveness reduction: 0.15 * level (capped at 1.0).
fn breach_armor_reduction(lvl: i32) -> f64 {
    if lvl <= 0 { return 0.0; }
    let r = 0.15 * lvl;
    return if r > 1.0 { 1.0 } else { r };
}

// Vanilla 26.3 Sweeping Edge ratio: level / (level + 1).
fn sweeping_edge_ratio(lvl: i32) -> f64 {
    let clamped = clamp_ench_lvl(lvl);
    if clamped <= 0 { return 0.0; }
    return (clamped as f64) / (clamped + 1);
}

// Vanilla 26.3 Fire Aspect burn duration: 80 ticks (4 seconds) per level.
fn fire_aspect_burn_ticks(lvl: i32) -> i32 {
    let clamped = clamp_ench_lvl(lvl);
    if clamped <= 0 { return 0; }
    return clamped * FIRE_ASPECT_TICKS_PER_LEVEL;
}

// Vanilla 26.3 Power arrow damage multiplier bonus: 0.25 * (level + 1).
fn power_arrow_bonus(lvl: i32) -> f64 {
    let clamped = clamp_ench_lvl(lvl);
    if clamped <= 0 { return 0.0; }
    return 0.25 * (clamped + 1);
}

// Vanilla 26.3 Crossbow Quick Charge draw time in ticks: max(0, 25 - 5 * level).
fn quick_charge_ticks(lvl: i32) -> i32 {
    let clamped = clamp_ench_lvl(lvl);
    if clamped <= 0 { return QUICK_CHARGE_BASE_TICKS; }
    let t = QUICK_CHARGE_BASE_TICKS - clamped * QUICK_CHARGE_REDUCTION_PER_LEVEL;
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
    let clamped = if lvl > MAX_ENCHANT_LEVEL_CLAMP { MAX_ENCHANT_LEVEL_CLAMP } else { lvl };
    let roll = (r.rand_int(clamped + 2) as i32) - 1;
    if roll <= 0 { return 1; }
    return roll + 1;
}

// Vanilla Fortune uniform bonus count (redstone, glowstone, crops): uniform [0, level].
fn fortune_uniform_bonus(lvl: i32, r: rng&) -> i32 {
    if lvl <= 0 { return 0; }
    let clamped = if lvl > MAX_ENCHANT_LEVEL_CLAMP { MAX_ENCHANT_LEVEL_CLAMP } else { lvl };
    return r.rand_int(clamped + 1) as i32;
}

// Vanilla Looting common-drop quantity bonus: uniform [0, level].
fn looting_bonus_count(lvl: i32, r: rng&) -> i32 {
    if lvl <= 0 { return 0; }
    let clamped = if lvl > MAX_ENCHANT_LEVEL_CLAMP { MAX_ENCHANT_LEVEL_CLAMP } else { lvl };
    return r.rand_int(clamped + 1) as i32;
}

// Vanilla Looting rare-drop chance bonus: +1% (+100 bps) per level, capped at 10000 bps (100%).
fn looting_rare_chance_bps(base_bps: i32, lvl: i32) -> i32 {
    if lvl <= 0 { return base_bps; }
    let clamped = if lvl > MAX_ENCHANT_LEVEL_CLAMP { MAX_ENCHANT_LEVEL_CLAMP } else { lvl };
    let boosted = base_bps + clamped * LOOTING_RARE_STEP_BPS;
    return if boosted > BPS_SCALE { BPS_SCALE } else { boosted };
}

// Vanilla Protection EPF contribution per armor piece (capped at 4).
fn protection_epf(lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    if lvl > PROTECTION_EPF_PER_PIECE_CAP { return PROTECTION_EPF_PER_PIECE_CAP; }
    return lvl;
}

// Vanilla Feather Falling EPF contribution (3 per level, capped at 12).
fn feather_falling_epf(lvl: i32) -> i32 {
    if lvl <= 0 { return 0; }
    let capped = if lvl > PROTECTION_EPF_PER_PIECE_CAP { PROTECTION_EPF_PER_PIECE_CAP } else { lvl };
    return capped * FEATHER_FALLING_EPF_PER_LEVEL;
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
            let lvl: i32 = e.level;
            if e.id == ENCH_PROTECTION {
                epf += protection_epf(lvl);
            } else if is_fall && e.id == ENCH_FEATHER_FALLING {
                epf += feather_falling_epf(lvl);
            } else if is_fire && e.id == ENCH_FIRE_PROTECTION {
                epf += lvl * SPECIALIZED_PROTECTION_EPF_PER_LEVEL;
            } else if is_blast && e.id == ENCH_BLAST_PROTECTION {
                epf += lvl * SPECIALIZED_PROTECTION_EPF_PER_LEVEL;
            } else if is_proj && e.id == ENCH_PROJECTILE_PROTECTION {
                epf += lvl * SPECIALIZED_PROTECTION_EPF_PER_LEVEL;
            }
        }
    }
    return if epf > EPF_CAP { EPF_CAP } else { epf };
}

fn apply_epf_reduction(damage: f64, epf: i32) -> f64 {
    if damage <= 0.0 || epf <= 0 { return damage; }
    let capped = if epf > EPF_CAP { EPF_CAP } else { epf };
    return damage * (1.0 - capped / EPF_DIVISOR);
}

// Returns true if Unbreaking prevents 1 point of durability loss.
fn unbreaking_prevents_damage(lvl: i32, is_armor: bool, r: rng&) -> bool {
    let clamped = clamp_ench_lvl(lvl);
    if clamped <= 0 { return false; }
    if is_armor {
        // Armor has 60% base chance to take damage; remaining 40% is divided by (lvl + 1).
        if r.rand_int(100) < ARMOR_UNBREAKING_BASE_DAMAGE_PCT { return false; }
        return r.rand_int(clamped + 1) > 0;
    }
    return r.rand_int(clamped + 1) > 0;
}
