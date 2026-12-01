// Edition-agnostic vanilla combat math: weapons, shields, sweep attacks,
// armor/toughness, resistance, critical hits, knockback, i-frames, and fall damage.
namespace combat;

import std;
import math;
import gameplay.blocks;
import gameplay.item;

const INVULN_TICKS:                   i32 = 10;  // half-second hurt invulnerability window
const HURT_TIME_TICKS:                i32 = 20;  // full 1-second vanilla hurtTime / invulnerableTime
const IFRAMES_TICKS:                  i32 = 20;  // full 1-second vanilla invulnerability reference
const SHIELD_DISABLE_TICKS:           i32 = 100; // 5-second axe shield-disable cooldown (Java 26.3)
const SWEEP_RADIUS:                   f64 = 1.0;
const PROTECTION_EPF_CAP:             i32 = 20; // 80% max damage reduction (20 / 25)
const ATTACK_COOLDOWN_CRIT_THRESHOLD: f64 = 0.9;
const VANILLA_FALL_SAFE_BLOCKS:       f64 = 3.0;

// Server-wide mechanics mode flag: false = 1:1 Java mechanics (default), true = 1:1 Bedrock mechanics.
var g_bedrock_mechanics: bool = false;

fn set_bedrock_mechanics(enabled: bool) {
    g_bedrock_mechanics = enabled;
}

fn is_bedrock_mechanics() -> bool {
    return g_bedrock_mechanics;
}

struct Vec3 {
    x: f64 = 0.0,
    y: f64 = 0.0,
    z: f64 = 0.0,
}

struct AttackSwing {
    base_damage: f64  = 1.0,
    is_sweep:    bool = false,
    is_critical: bool = false,
    sprinting:   bool = false,
}

fn is_invulnerable(invuln_ticks: i32) -> bool {
    return invuln_ticks > 0;
}

// Reports whether item_id is any vanilla sword (excludes trident and mace).
fn is_sword_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    if item_id == item::ITEM_WOODEN_SWORD
        || item_id == item::ITEM_STONE_SWORD
        || item_id == item::ITEM_IRON_SWORD
        || item_id == item::ITEM_DIAMOND_SWORD {
        return true;
    }
    let pr = item::props(item_id);
    return pr.name == "minecraft:golden_sword"
        || pr.name == "minecraft:copper_sword"
        || pr.name == "minecraft:netherite_sword";
}

// Exact Bedrock Edition melee weapon damage (total attack damage including 1.0 fist).
fn bedrock_weapon_damage(item_name: const u8[:]) -> f64 {
    if item_name.len == 0 { return 1.0; }
    var name = item_name;
    if name.len > 10 && name[..10] == "minecraft:" {
        name = name[10..];
    }
    // Swords
    if name == "wooden_sword" || name == "golden_sword" { return 5.0; }
    if name == "stone_sword" || name == "copper_sword" { return 6.0; }
    if name == "iron_sword" { return 7.0; }
    if name == "diamond_sword" { return 8.0; }
    if name == "netherite_sword" { return 9.0; }
    // Axes
    if name == "wooden_axe" || name == "golden_axe" { return 4.0; }
    if name == "stone_axe" || name == "copper_axe" { return 5.0; }
    if name == "iron_axe" { return 6.0; }
    if name == "diamond_axe" { return 7.0; }
    if name == "netherite_axe" { return 8.0; }
    // Pickaxes
    if name == "wooden_pickaxe" || name == "golden_pickaxe" { return 3.0; }
    if name == "stone_pickaxe" || name == "copper_pickaxe" { return 4.0; }
    if name == "iron_pickaxe" { return 5.0; }
    if name == "diamond_pickaxe" { return 6.0; }
    if name == "netherite_pickaxe" { return 7.0; }
    // Shovels
    if name == "wooden_shovel" || name == "golden_shovel" { return 2.0; }
    if name == "stone_shovel" || name == "copper_shovel" { return 3.0; }
    if name == "iron_shovel" { return 4.0; }
    if name == "diamond_shovel" { return 5.0; }
    if name == "netherite_shovel" { return 6.0; }
    // Hoes
    if name == "wooden_hoe" || name == "golden_hoe" { return 2.0; }
    if name == "stone_hoe" || name == "copper_hoe" { return 3.0; }
    if name == "iron_hoe" { return 4.0; }
    if name == "diamond_hoe" { return 5.0; }
    if name == "netherite_hoe" { return 6.0; }
    // Special weapons
    if name == "trident" { return 9.0; }
    if name == "mace" { return 6.0; }
    return 1.0;
}

// Vanilla Java 1.9+ / 26.3 sword attack damage (total melee damage including 1.0 base fist), or 1.0 for non-swords.
// Uses Bedrock Edition sword damages when g_bedrock_mechanics is enabled.
fn sword_damage(item_id: u16) -> f64 {
    if g_bedrock_mechanics {
        if !is_sword_item(item_id) { return 1.0; }
        return bedrock_weapon_damage(item::props(item_id).name);
    }
    if item_id == item::ITEM_WOODEN_SWORD { return 4.0; }
    if item_id == item::ITEM_STONE_SWORD { return 5.0; }
    if item_id == item::ITEM_IRON_SWORD { return 6.0; }
    if item_id == item::ITEM_DIAMOND_SWORD { return 7.0; }
    if is_sword_item(item_id) {
        let pr = item::props(item_id);
        if pr.name == "minecraft:golden_sword" { return 4.0; }
        if pr.name == "minecraft:copper_sword" { return 5.0; }
        if pr.name == "minecraft:netherite_sword" { return 8.0; }
        return if pr.attack_damage > 1.0 { pr.attack_damage } else { 1.0 };
    }
    return 1.0;
}

// Effective melee base damage for any held item (Java 26.3 by default, or exact Bedrock Edition when g_bedrock_mechanics).
fn weapon_damage(item_id: u16) -> f64 {
    if item_id == item::ITEM_AIR { return 1.0; }
    if g_bedrock_mechanics {
        return bedrock_weapon_damage(item::props(item_id).name);
    }
    if is_sword_item(item_id) { return sword_damage(item_id); }
    let pr = item::props(item_id);
    if pr.name == "minecraft:stone_spear" || pr.name == "minecraft:copper_spear" { return 2.0; }
    if pr.name == "minecraft:iron_spear" { return 3.0; }
    if pr.name == "minecraft:diamond_spear" { return 4.0; }
    if pr.name == "minecraft:netherite_spear" { return 5.0; }
    return if pr.attack_damage > 1.0 { pr.attack_damage } else { 1.0 };
}

// Reports whether item_id is a vanilla shield.
fn is_shield_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    let sid = item::id_by_name("minecraft:shield");
    return sid != item::ITEM_AIR && item_id == sid;
}

// Reports whether an attacking weapon is an axe (which disables shields on block).
fn disables_shield(attacker_item: u16) -> bool {
    if attacker_item == item::ITEM_AIR { return false; }
    return match item::props(attacker_item).tool_kind {
        Axe => true,
        _ => false,
    };
}

// Apply shield blocking to incoming melee damage. Returns (remaining_damage, was_blocked).
fn apply_shield_block(damage: f64, has_shield: bool, blocking: bool) -> f64, bool {
    if !has_shield || !blocking || damage <= 0.0 {
        return damage, false;
    }
    return 0.0, true;
}

// Vanilla 1.9+ / 26.3 weapon attack speed (attacks per second).
fn attack_speed(item_id: u16) -> f64 {
    if item_id == item::ITEM_AIR { return 4.0; }
    if is_sword_item(item_id) { return 1.6; }
    let pr = item::props(item_id);
    if pr.name == "minecraft:trident" { return 1.1; }
    if pr.name == "minecraft:mace" { return 0.6; }
    if pr.name == "minecraft:wooden_hoe" || pr.name == "minecraft:golden_hoe" { return 1.0; }
    if pr.name == "minecraft:stone_hoe" || pr.name == "minecraft:copper_hoe" { return 2.0; }
    if pr.name == "minecraft:iron_hoe" { return 3.0; }
    if pr.name == "minecraft:diamond_hoe" || pr.name == "minecraft:netherite_hoe" { return 4.0; }
    if pr.name == "minecraft:wooden_spear" { return 20.0 / 13.0; }
    if pr.name == "minecraft:stone_spear" { return 4.0 / 3.0; }
    if pr.name == "minecraft:copper_spear" { return 20.0 / 17.0; }
    if pr.name == "minecraft:iron_spear" || pr.name == "minecraft:golden_spear" { return 20.0 / 19.0; }
    if pr.name == "minecraft:diamond_spear" { return 20.0 / 21.0; }
    if pr.name == "minecraft:netherite_spear" { return 20.0 / 23.0; }
    return match pr.tool_kind {
        Sword => 1.6,
        Axe => if pr.name == "minecraft:wooden_axe"
            || pr.name == "minecraft:stone_axe"
            || pr.name == "minecraft:copper_axe" {
            0.8
        } else if pr.name == "minecraft:iron_axe" {
            0.9
        } else {
            1.0
        },
        Pickaxe => 1.2,
        Shovel => 1.0,
        _ => 4.0,
    };
}

// Vanilla 1.9+ attack cooldown period in ticks: T = 20 / attack_speed.
fn attack_cooldown_period(item_id: u16) -> f64 {
    let spd = attack_speed(item_id);
    if spd <= 0.0 { return 20.0; }
    return 20.0 / spd;
}

// Vanilla 1.9+ normalized attack cooldown progress: clamp((t + 0.5) / T, 0.0, 1.0).
// In Bedrock mechanics mode, there is no attack cooldown so progress is immediately 1.0.
fn attack_cooldown_strength(ticks_since_attack: f64, period_ticks: f64) -> f64 {
    if g_bedrock_mechanics { return 1.0; }
    if period_ticks <= 0.0 { return 1.0; }
    let s = (ticks_since_attack + 0.5) / period_ticks;
    if s < 0.0 { return 0.0; }
    if s > 1.0 { return 1.0; }
    return s;
}

// Normalized attack cooldown progress in [0.0, 1.0] for an item ID and tick counter.
fn attack_cooldown_progress_item(attack_ticks: i32, item_id: u16) -> f64 {
    if g_bedrock_mechanics { return 1.0; }
    let t: f64 = if attack_ticks < 0 { 0.0 } else { attack_ticks };
    let period = attack_cooldown_period(item_id);
    return attack_cooldown_strength(t, period);
}

// Normalized attack cooldown progress in [0.0, 1.0] for a held item name and tick counter.
fn attack_cooldown_progress(attack_ticks: i32, held_item_name: const u8[:]) -> f64 {
    if g_bedrock_mechanics { return 1.0; }
    let item_id: u16 = if held_item_name.len == 0 {
        item::ITEM_AIR
    } else {
        item::id_by_name(held_item_name)
    };
    return attack_cooldown_progress_item(attack_ticks, item_id);
}

// Quantize attack cooldown progress [0.0, 1.0] into discrete HUD steps [0, steps].
fn attack_cooldown_step(progress: f64, steps: i32) -> i32 {
    if steps <= 0 { return 0; }
    if progress >= 1.0 { return steps; }
    if progress <= 0.0 { return 0; }
    var st = floor(progress * steps) as i32;
    if st < 0 { st = 0; }
    if st >= steps { st = steps - 1; }
    return st;
}

// Vanilla 1.9+ attack cooldown damage multiplier: 0.2 + ((t + 0.5) / T)^2 * 0.8.
// In Bedrock mechanics mode, every swing deals full (1.0x) damage with no cooldown penalty.
fn attack_cooldown_multiplier(ticks_since_attack: f64, period_ticks: f64) -> f64 {
    if g_bedrock_mechanics { return 1.0; }
    let s = attack_cooldown_strength(ticks_since_attack, period_ticks);
    return 0.2 + s * s * 0.8;
}

fn scale_attack_damage(base_damage: f64, ticks_since_attack: f64, period_ticks: f64) -> f64 {
    if base_damage <= 0.0 { return 0.0; }
    return base_damage * attack_cooldown_multiplier(ticks_since_attack, period_ticks);
}

// Vanilla Java armor + toughness damage reduction formula:
// reduced = dmg * (1 - min(20, max(def/5, def - 4*dmg/(tough+8))) / 25)
fn after_armor(damage: f64, armor_points: f64, armor_toughness: f64) -> f64 {
    if damage <= 0.0 { return 0.0; }
    let a = armor_points / 5.0;
    let b = armor_points - (4.0 * damage) / (armor_toughness + 8.0);
    var m = if a > b { a } else { b };
    if m < 0.0 { m = 0.0; }
    let reduction = if m < 20.0 { m } else { 20.0 };
    return damage * (1.0 - reduction / 25.0);
}

// Vanilla Protection EPF damage reduction: capped at EPF 20 (80% max reduction).
fn after_protection(damage: f64, epf: i32) -> f64 {
    if damage <= 0.0 || epf <= 0 { return if damage < 0.0 { 0.0 } else { damage }; }
    let capped = if epf > PROTECTION_EPF_CAP { PROTECTION_EPF_CAP } else { epf };
    return damage * (1.0 - capped / 25.0);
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

// Base sweep damage (50% of sword base damage).
fn sweep_damage(base: f64) -> f64 {
    if base <= 0.0 { return 0.0; }
    return base * 0.5;
}

// Enchantment-aware sweep damage: 50% base at level 0, vanilla 1 + base * lvl/(lvl+1) for Sweeping Edge >= 1.
fn sweep_damage_enchanted(base: f64, sweeping_edge_level: i32) -> f64 {
    if base <= 0.0 { return 0.0; }
    if sweeping_edge_level <= 0 { return sweep_damage(base); }
    let lvl = sweeping_edge_level as f64;
    return 1.0 + base * (lvl / (lvl + 1.0));
}

// Construct an AttackSwing from attacker state.
fn build_swing(held_item: u16, full_charge: bool, is_crit: bool, sprinting: bool) -> AttackSwing {
    let sword = is_sword_item(held_item);
    return AttackSwing {
        base_damage: weapon_damage(held_item),
        is_sweep:    !g_bedrock_mechanics && sword && full_charge && !is_crit && !sprinting,
        is_critical: is_crit,
        sprinting:   sprinting,
    };
}

// Resolve final HP damage for a melee swing against a player or mob target.
fn swing_final_damage(
    s:                AttackSwing,
    armor_points:     f64,
    armor_toughness:  f64,
    resistance_level: i32,
    is_player:        bool,
) -> f64 {
    var dmg = s.base_damage;
    if s.is_critical { dmg = critical(dmg); }
    if is_player { dmg = after_armor(dmg, armor_points, armor_toughness); }
    if resistance_level > 0 { dmg = after_resistance(dmg, resistance_level); }
    return if dmg < 0.0 { 0.0 } else { dmg };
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
    var resist = kb_resistance;
    if resist < 0.0 { resist = 0.0; }
    if resist > 1.0 { resist = 1.0; }
    let eff = strength * (1.0 - resist);
    let d = sqrt(dir_x * dir_x + dir_z * dir_z);
    if eff <= 0.0 || d == 0.0 { return vel; }
    let px = (dir_x / d) * eff;
    let pz = (dir_z / d) * eff;
    var ny = vel.y;
    if on_ground {
        let up = vel.y / 2.0 + eff;
        ny = if up < 0.4 { up } else { 0.4 };
    }
    return Vec3 {
        x: vel.x / 2.0 - px,
        y: ny,
        z: vel.z / 2.0 - pz,
    };
}

// Compute knockback impulse from attacker yaw (degrees) and optional sprint/Knockback bonus.
fn knockback_vector(attacker_yaw_deg: f64, sprinting: bool, knockback_level: i32) -> Vec3 {
    let rad = attacker_yaw_deg * 3.141592653589793 / 180.0;
    let base_strength = 0.4;
    let bonus = (if sprinting { 1.0 } else { 0.0 }) + (knockback_level as f64);
    let horiz = base_strength + bonus * 0.5;
    let vx = -sin(rad) * horiz;
    let vz = cos(rad) * horiz;
    let vy = if sprinting { 0.42 } else { 0.3608 };
    return Vec3 { x: vx, y: vy, z: vz };
}

const FALL_SAFE_BLOCKS: f64 = 3.35;

// Vanilla/LivingWorld fall damage: max(0, ceil(fall_distance - 3.35)) reduced by feather falling.
// Walking off 3 blocks (3.0) or jumping off 2 blocks (~3.2522) deals 0 damage;
// falling 4+ blocks (4.0) or jumping off 3 blocks (~4.2522) deals 1+ damage.
fn fall_damage(fall_distance: f64, feather_falling_level: i32) -> f64 {
    if fall_distance <= FALL_SAFE_BLOCKS { return 0.0; }
    let raw = ceil(fall_distance - FALL_SAFE_BLOCKS);
    if feather_falling_level <= 0 { return raw; }
    let epf = feather_falling_level * 3;
    let capped = if epf > 20 { 20 } else { epf };
    return raw * (1.0 - capped / 25.0);
}

// Vanilla 1.9+ sweep damage: 1.0 at Sweeping Edge 0, 1 + base * lvl/(lvl+1) for Sweeping Edge >= 1.
fn vanilla_sweep_damage(base: f64, sweeping_edge_level: i32) -> f64 {
    if base <= 0.0 { return 0.0; }
    if sweeping_edge_level <= 0 { return 1.0; }
    let lvl = sweeping_edge_level as f64;
    return 1.0 + base * (lvl / (lvl + 1.0));
}

// Vanilla 1.9+ sweep attack eligibility: sword held, cooldown > 0.9, on ground, not critical, not sprinting.
// Disabled in Bedrock mechanics mode (Bedrock Edition has no sweep attack).
fn is_sweep_attack(
    held_item:         u16,
    cooldown_strength: f64,
    on_ground:         bool,
    is_crit:           bool,
    sprinting:         bool,
) -> bool {
    if g_bedrock_mechanics { return false; }
    return is_sword_item(held_item)
        && cooldown_strength > ATTACK_COOLDOWN_CRIT_THRESHOLD
        && on_ground
        && !is_crit
        && !sprinting;
}

// Vanilla fall damage: max(0, ceil(fall_distance - 3.0)) reduced by Feather Falling EPF (cap 20, 80% max).
fn vanilla_fall_damage(fall_distance: f64, feather_falling_level: i32) -> f64 {
    if fall_distance <= VANILLA_FALL_SAFE_BLOCKS { return 0.0; }
    let raw = ceil(fall_distance - VANILLA_FALL_SAFE_BLOCKS);
    if feather_falling_level <= 0 { return raw; }
    return after_protection(raw, feather_falling_level * 3);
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
    var d = if is_crit { critical(base_damage) } else { base_damage };
    d = after_armor(d, armor_pts, toughness);
    d = after_resistance(d, resistance_lvl);
    d = after_protection(d, protection_epf);
    return if d < 0.0 { 0.0 } else { d };
}

// --- PL3: Java 26.3 Damage Type Flags, 65536-grid Trig & Sprint/Airborne PvP Knockback ---

struct DamageTypeFlags {
    bypasses_armor:           bool = false,
    bypasses_shield:          bool = false,
    bypasses_invulnerability: bool = false,
    bypasses_enchantments:    bool = false,
    bypasses_resistance:      bool = false,
    is_fire:                  bool = false,
    is_fall:                  bool = false,
    is_explosion:             bool = false,
    is_projectile:            bool = false,
}

fn damage_type_flags(cause: const u8[:]) -> DamageTypeFlags {
    var f = DamageTypeFlags {};
    if cause == "void" || cause == "out_of_world" || cause == "generic_kill" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        f.bypasses_invulnerability = true;
        f.bypasses_enchantments = true;
        f.bypasses_resistance = true;
        return f;
    }
    if cause == "fall" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        f.is_fall = true;
        return f;
    }
    if cause == "on_fire" || cause == "fire" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        f.is_fire = true;
        return f;
    }
    if cause == "in_fire" || cause == "lava" || cause == "hotFloor" || cause == "hot_floor" {
        f.bypasses_shield = true;
        f.is_fire = true;
        return f;
    }
    if cause == "drown" || cause == "starve" || cause == "inWall" || cause == "in_wall"
        || cause == "wither" || cause == "magic" || cause == "freeze" {
        f.bypasses_armor = true;
        f.bypasses_shield = true;
        return f;
    }
    if cause == "explosion" || cause == "player_explosion" {
        f.is_explosion = true;
        return f;
    }
    if cause == "projectile" || cause == "arrow" || cause == "trident" {
        f.is_projectile = true;
        return f;
    }
    return f;
}

// Java Mth.sin / Mth.cos 65536-entry float32 sine grid approximation for exact sweep/KB direction.
fn java_sin_f32(rad: f32) -> f32 {
    let idx = ((rad * 10430.378) as i32) & 65535;
    let q = (idx as f64) * 6.283185307179586 / 65536.0;
    return sin(q) as f32;
}

fn java_cos_f32(rad: f32) -> f32 {
    let idx = (((rad * 10430.378) + 16384.0) as i32) & 65535;
    let q = (idx as f64) * 6.283185307179586 / 65536.0;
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
    let rad = attacker_yaw_deg * 0.017453292;
    let sx: f64 = java_sin_f32(rad);
    let cz: f64 = java_cos_f32(rad);
    // Base hit knockback (strength 0.4, dir from victim to attacker = (sin, -cos))
    var out = knockback(vel, 0.4, sx, -cz, kb_resistance, victim_on_ground);
    let extra = (if sprinting { 1 } else { 0 }) + (if knockback_level > 0 { knockback_level } else { 0 });
    if extra > 0 {
        var resist = kb_resistance;
        if resist < 0.0 { resist = 0.0; }
        if resist > 1.0 { resist = 1.0; }
        let push = extra * 0.5 * (1.0 - resist);
        out.x += -sx * push;
        out.z += cz * push;
    }
    return out;
}
