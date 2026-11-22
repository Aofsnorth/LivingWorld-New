// Edition-agnostic vanilla combat math: armor, resistance, crits, knockback, fall damage.
namespace combat;

import std;
import math;

const INVULN_TICKS: i32 = 10;

struct Vec3 {
    x: f64,
    y: f64,
    z: f64,
}

// Vanilla Java armor + toughness damage reduction formula:
// reduced = dmg * (1 - min(20, max(armor/5, armor - dmg/(2+toughness/4))) / 25)
fn after_armor(damage: f64, armor_points: f64, armor_toughness: f64) -> f64 {
    if damage <= 0.0 { return 0.0; }
    let a = armor_points / 5.0;
    let b = armor_points - damage / (2.0 + armor_toughness / 4.0);
    let m = if a > b { a } else { b };
    let reduction = if m < 20.0 { m } else { 20.0 };
    return damage * (1.0 - reduction / 25.0);
}

// Vanilla Resistance effect: each level cuts damage by 20%; level >= 5 = immune.
fn after_resistance(damage: f64, level: i32) -> f64 {
    if level <= 0 { return damage; }
    let factor = 1.0 - 0.2 * (level as f64);
    if factor > 0.0 { return damage * factor; }
    return 0.0;
}

// Vanilla critical hit multiplier (1.5x).
fn critical(damage: f64) -> f64 {
    return damage * 1.5;
}

fn is_critical_hit(falling: bool, on_ground: bool, sprinting: bool, in_water: bool) -> bool {
    return falling && !on_ground && !sprinting && !in_water;
}

// Compute knockback impulse from attacker yaw (degrees) and optional sprint bonus.
fn knockback_vector(attacker_yaw_deg: f64, sprinting: bool, knockback_level: i32) -> Vec3 {
    let rad = attacker_yaw_deg * 3.141592653589793 / 180.0;
    let base_strength = 0.4;
    let bonus = (if sprinting { 1.0 } else { 0.0 }) + (knockback_level as f64);
    let horiz = base_strength + bonus * 0.5;
    let vx = -sin(rad) * horiz;
    let vz = cos(rad) * horiz;
    let vy = if sprinting { 0.42 } else { 0.36 };
    return Vec3 { x: vx, y: vy, z: vz };
}

// Vanilla fall damage: max(0, ceil(fall_distance - 3.0)) reduced by feather falling.
fn fall_damage(fall_distance: f64, feather_falling_level: i32) -> f64 {
    if fall_distance <= 3.0 { return 0.0; }
    let raw = ceil(fall_distance - 3.0);
    if feather_falling_level <= 0 { return raw; }
    let epf = feather_falling_level * 3;
    let capped = if epf > 20 { 20 } else { epf };
    return raw * (1.0 - capped / 25.0);
}

// Full damage pipeline combining crit, armor, and resistance.
fn resolve_damage(base_damage: f64, is_crit: bool, armor_pts: f64, toughness: f64, resistance_lvl: i32) -> f64 {
    var d = if is_crit { critical(base_damage) } else { base_damage };
    d = after_armor(d, armor_pts, toughness);
    d = after_resistance(d, resistance_lvl);
    return if d < 0.0 { 0.0 } else { d };
}
