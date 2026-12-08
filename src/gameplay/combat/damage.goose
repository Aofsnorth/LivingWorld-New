// Edition-agnostic damage reduction, critical/sweep/fall formulas, and PvP knockback math.
//
// Public invariants:
// - Pure deterministic formulas: non-positive damage inputs return `0.0` and outputs never go negative.
// - Armor reduction caps at `ARMOR_REDUCTION_CAP / 25` (80%), Protection EPF caps at `PROTECTION_EPF_CAP = 20` (80%),
//   and Resistance level >= 5 yields `0.0` damage.
// - `swing_final_damage` applies critical multiplier -> armor reduction (players only) -> resistance in fixed order.
namespace combat;

import math;
import gameplay.combat.types;

// Vanilla armor + toughness damage reduction formula:
// Java 26.3: reduced = dmg * (1 - min(20, max(def/5, def - dmg/(2 + tough/4))) / 25)
// Bedrock 26.66 (when g_bedrock_mechanics): flat 4% per armor point, capped at 80% (no toughness penetration).
fn after_armor(damage: f64, armor_points: f64, armor_toughness: f64) -> f64 {
    if !is_finite(damage) || !(damage > 0.0) { return 0.0; }
    let pts = if !is_finite(armor_points) || armor_points < 0.0 { 0.0 } else { armor_points };
    if g_bedrock_mechanics {
        let reduction = if pts < ARMOR_REDUCTION_CAP { pts } else { ARMOR_REDUCTION_CAP };
        return damage * (1.0 - reduction / PROTECTION_EPF_DIVISOR);
    }
    let tough = if !is_finite(armor_toughness) || armor_toughness < 0.0 { 0.0 } else { armor_toughness };
    let a = pts / 5.0;
    let f = 2.0 + tough / 4.0;
    let b = pts - damage / f;
    var m = if a > b { a } else { b };
    if m < 0.0 { m = 0.0; }
    let reduction = if m < ARMOR_REDUCTION_CAP { m } else { ARMOR_REDUCTION_CAP };
    return damage * (1.0 - reduction / PROTECTION_EPF_DIVISOR);
}

// Vanilla Protection EPF damage reduction: capped at EPF 20 (80% max reduction).
fn after_protection(damage: f64, epf: i32) -> f64 {
    if !is_finite(damage) || !(damage > 0.0) { return 0.0; }
    if epf <= 0 { return damage; }
    let capped = if epf > PROTECTION_EPF_CAP { PROTECTION_EPF_CAP } else { epf };
    return damage * (1.0 - capped / PROTECTION_EPF_DIVISOR);
}

// Vanilla Resistance effect: each level cuts damage by 20% ((25 - level*5) / 25); level >= 5 = immune.
fn after_resistance(damage: f64, level: i32) -> f64 {
    if !is_finite(damage) || !(damage > 0.0) { return 0.0; }
    if level <= 0 { return damage; }
    if level >= 5 { return 0.0; }
    let step = RESISTANCE_REDUCTION_PER_LEVEL * PROTECTION_EPF_DIVISOR;
    let factor = (PROTECTION_EPF_DIVISOR - level * step) / PROTECTION_EPF_DIVISOR;
    if factor > 0.0 { return damage * factor; }
    return 0.0;
}

// Vanilla critical hit multiplier (1.5x).
fn critical(damage: f64) -> f64 {
    if !is_finite(damage) || !(damage > 0.0) { return 0.0; }
    let out = damage * CRIT_DAMAGE_MULTIPLIER;
    return if is_finite(out) { out } else { damage };
}

fn is_critical_hit(falling: bool, on_ground: bool, sprinting: bool, in_water: bool) -> bool {
    return falling && !on_ground && !sprinting && !in_water;
}

// Base sweep damage (50% of sword base damage).
fn sweep_damage(base: f64) -> f64 {
    if !is_finite(base) || !(base > 0.0) { return 0.0; }
    return base * SWEEP_BASE_DAMAGE_RATIO;
}

// Enchantment-aware sweep damage: 50% base at level 0, vanilla 1 + base * lvl/(lvl+1) for Sweeping Edge >= 1.
fn sweep_damage_enchanted(base: f64, sweeping_edge_level: i32) -> f64 {
    if !is_finite(base) || !(base > 0.0) { return 0.0; }
    if sweeping_edge_level <= 0 { return sweep_damage(base); }
    let lvl: f64 = sweeping_edge_level;
    return 1.0 + base * (lvl / (lvl + 1.0));
}

// Vanilla 1.9+ sweep damage: 1.0 at Sweeping Edge 0, 1 + base * lvl/(lvl+1) for Sweeping Edge >= 1.
fn vanilla_sweep_damage(base: f64, sweeping_edge_level: i32) -> f64 {
    if !is_finite(base) || !(base > 0.0) { return 0.0; }
    if sweeping_edge_level <= 0 { return 1.0; }
    let lvl: f64 = sweeping_edge_level;
    return 1.0 + base * (lvl / (lvl + 1.0));
}

// Resolve final HP damage for a melee swing against a player or mob target.
fn swing_final_damage(
    s:                AttackSwing,
    armor_points:     f64,
    armor_toughness:  f64,
    resistance_level: i32,
    is_player:        bool,
) -> f64 {
    if !is_finite(s.base_damage) || !(s.base_damage > 0.0) { return 0.0; }
    var dmg = s.base_damage;
    if s.is_critical { dmg = critical(dmg); }
    if is_player { dmg = after_armor(dmg, armor_points, armor_toughness); }
    if resistance_level > 0 { dmg = after_resistance(dmg, resistance_level); }
    return if !is_finite(dmg) || dmg < 0.0 { 0.0 } else { dmg };
}

// Vanilla/LivingWorld fall damage: max(0, ceil(fall_distance - 3.35)) reduced by feather falling.
// Walking off 3 blocks (3.0) or jumping off 2 blocks (~3.2522) deals 0 damage;
// falling 4+ blocks (4.0) or jumping off 3 blocks (~4.2522) deals 1+ damage.
fn fall_damage(fall_distance: f64, feather_falling_level: i32) -> f64 {
    if !is_finite(fall_distance) || fall_distance <= FALL_SAFE_BLOCKS { return 0.0; }
    let raw = ceil(fall_distance - FALL_SAFE_BLOCKS);
    if feather_falling_level <= 0 { return raw; }
    let ff_epf = if feather_falling_level > 7 { PROTECTION_EPF_CAP } else { feather_falling_level * FEATHER_FALLING_EPF_PER_LEVEL };
    return after_protection(raw, ff_epf);
}

// Vanilla fall damage: max(0, ceil(fall_distance - 3.0)) reduced by Feather Falling EPF (cap 20, 80% max).
fn vanilla_fall_damage(fall_distance: f64, feather_falling_level: i32) -> f64 {
    if !is_finite(fall_distance) || fall_distance <= VANILLA_FALL_SAFE_BLOCKS { return 0.0; }
    let raw = ceil(fall_distance - VANILLA_FALL_SAFE_BLOCKS);
    if feather_falling_level <= 0 { return raw; }
    let ff_epf = if feather_falling_level > 7 { PROTECTION_EPF_CAP } else { feather_falling_level * FEATHER_FALLING_EPF_PER_LEVEL };
    return after_protection(raw, ff_epf);
}

// Full damage pipeline combining crit, armor, and resistance.
fn resolve_damage(base_damage: f64, is_crit: bool, armor_pts: f64, toughness: f64, resistance_lvl: i32) -> f64 {
    return resolve_damage_with_epf(base_damage, is_crit, armor_pts, toughness, 0, resistance_lvl);
}

// Full vanilla damage pipeline combining crit, armor+toughness, resistance, and Protection EPF (cap 20).
fn resolve_damage_with_epf(
    base_damage:    f64,
    is_crit:        bool,
    armor_pts:      f64,
    toughness:      f64,
    protection_epf: i32,
    resistance_lvl: i32,
) -> f64 {
    if !is_finite(base_damage) || !(base_damage > 0.0) { return 0.0; }
    var d = if is_crit { critical(base_damage) } else { base_damage };
    d = after_armor(d, armor_pts, toughness);
    d = after_resistance(d, resistance_lvl);
    d = after_protection(d, protection_epf);
    return if !is_finite(d) || d < 0.0 { 0.0 } else { d };
}

// Velocity-preserving vanilla LivingEntity.knockback:
// dir_x/dir_z is the vector from victim to attacker (attacker - victim); victim is pushed away.
fn knockback(
    vel:           Vec3,
    strength:      f64,
    dir_x:         f64,
    dir_z:         f64,
    kb_resistance: f64,
    on_ground:     bool,
) -> Vec3 {
    let base_vel = Vec3 {
        x: if is_finite(vel.x) { vel.x } else { 0.0 },
        y: if is_finite(vel.y) { vel.y } else { 0.0 },
        z: if is_finite(vel.z) { vel.z } else { 0.0 },
    };
    if !is_finite(strength) || !is_finite(dir_x) || !is_finite(dir_z) { return base_vel; }
    var resist = if is_finite(kb_resistance) { kb_resistance } else { 0.0 };
    if resist < 0.0 { resist = 0.0; }
    if resist > 1.0 { resist = 1.0; }
    let eff = strength * (1.0 - resist);
    let d = sqrt(dir_x * dir_x + dir_z * dir_z);
    if !is_finite(eff) || eff <= 0.0 || !is_finite(d) || d == 0.0 { return base_vel; }
    let px = (dir_x / d) * eff;
    let pz = (dir_z / d) * eff;
    var ny = base_vel.y;
    if on_ground {
        let up = base_vel.y / 2.0 + eff;
        ny = if up < KNOCKBACK_UPWARD_CAP { up } else { KNOCKBACK_UPWARD_CAP };
    }
    let nx = base_vel.x / 2.0 - px;
    let nz = base_vel.z / 2.0 - pz;
    return Vec3 {
        x: if is_finite(nx) { nx } else { base_vel.x },
        y: ny,
        z: if is_finite(nz) { nz } else { base_vel.z },
    };
}

// Compute knockback impulse from attacker yaw (degrees) and optional sprint/Knockback bonus.
fn knockback_vector(attacker_yaw_deg: f64, sprinting: bool, knockback_level: i32) -> Vec3 {
    if !is_finite(attacker_yaw_deg) { return Vec3 {}; }
    let rad = attacker_yaw_deg * DEG_TO_RAD_F64;
    let kb_lvl = if knockback_level > 0 { knockback_level } else { 0 };
    let bonus = (if sprinting { 1.0 } else { 0.0 }) + kb_lvl;
    let horiz = BASE_KNOCKBACK_STRENGTH + bonus * EXTRA_KNOCKBACK_PER_LEVEL;
    let vx = -sin(rad) * horiz;
    let vz = cos(rad) * horiz;
    let vy = if sprinting { 0.42 } else { 0.3608 };
    return Vec3 { x: vx, y: vy, z: vz };
}

// Reduce large finite angles modulo TAU so float-to-i32 conversion never overflows,
// while preserving bit-exact truncation for normal angles in [-100000, 100000].
fn wrap_tau_f32(rad: f32) -> f32 {
    if rad >= -100000.0 && rad <= 100000.0 {
        return rad;
    }
    let r: f64 = rad;
    let w = r - floor(r / TAU_F64) * TAU_F64;
    if !is_finite(w) || w < 0.0 || w >= TAU_F64 {
        return 0.0;
    }
    return w as f32;
}

// Java Mth.sin / Mth.cos 65536-entry float32 sine grid approximation for exact sweep/KB direction.
fn java_sin_f32(rad: f32) -> f32 {
    if !is_finite(rad) { return 0.0; }
    let r = wrap_tau_f32(rad);
    let idx = ((r * JAVA_SIN_RAD_TO_IDX) as i32) & JAVA_SIN_TABLE_MASK;
    let q = idx * TAU_F64 / JAVA_SIN_TABLE_SIZE;
    return sin(q) as f32;
}

fn java_cos_f32(rad: f32) -> f32 {
    if !is_finite(rad) { return 0.0; }
    let r = wrap_tau_f32(rad);
    let idx = (((r * JAVA_SIN_RAD_TO_IDX) + JAVA_COS_IDX_OFFSET) as i32) & JAVA_SIN_TABLE_MASK;
    let q = idx * TAU_F64 / JAVA_SIN_TABLE_SIZE;
    return sin(q) as f32;
}

// Java 26.3 PvP knockback: base 0.4 via LivingEntity.knockback (preserves vel.y when airborne),
// plus extra 0.5 * (sprint + kb_level) horizontal push without upward boost.
fn pvp_knockback(
    vel:              Vec3,
    attacker_yaw_deg: f32,
    sprinting:        bool,
    knockback_level:  i32,
    kb_resistance:    f64,
    victim_on_ground: bool,
) -> Vec3 {
    let base_vel = Vec3 {
        x: if is_finite(vel.x) { vel.x } else { 0.0 },
        y: if is_finite(vel.y) { vel.y } else { 0.0 },
        z: if is_finite(vel.z) { vel.z } else { 0.0 },
    };
    if !is_finite(attacker_yaw_deg) { return base_vel; }
    let rad = attacker_yaw_deg * DEG_TO_RAD_F32;
    let sx: f64 = java_sin_f32(rad);
    let cz: f64 = java_cos_f32(rad);
    // Base hit knockback (strength 0.4, dir from victim to attacker = (sin, -cos))
    var out = knockback(base_vel, BASE_KNOCKBACK_STRENGTH, sx, -cz, kb_resistance, victim_on_ground);
    let extra: f64 = (if sprinting { 1.0 } else { 0.0 }) + (if knockback_level > 0 { knockback_level } else { 0 });
    if extra > 0.0 {
        var resist = if is_finite(kb_resistance) { kb_resistance } else { 0.0 };
        if resist < 0.0 { resist = 0.0; }
        if resist > 1.0 { resist = 1.0; }
        let push = extra * EXTRA_KNOCKBACK_PER_LEVEL * (1.0 - resist);
        if is_finite(push) {
            let nx = out.x - sx * push;
            let nz = out.z + cz * push;
            if is_finite(nx) { out.x = nx; }
            if is_finite(nz) { out.z = nz; }
        }
    }
    return out;
}
