// Player damage, attack cooldowns, swim/crit validation, movement/fall, and collision guards.
namespace player;

import std;
import os;
import math;
import gameplay.blocks;
import gameplay.combat;
import world.world;
import world.hunger;
import entity.player.types;
import entity.player.inventory;
import entity.player.effects;

// --- Damage, Fall, Crit & Movement ---

// Vanilla Java 26.3 DamageType.exhaustion(): 0.1F for non-bypassing damage types,
// 0.0F for #minecraft:bypasses_armor / #minecraft:bypasses_invulnerability / starve / void.
fn damage_cause_exhaustion(cause: const u8[:], bypass_armor: bool) -> f32 {
    if bypass_armor { return 0.0; }
    var c = cause;
    if starts_with(c, "minecraft:") {
        c = c[10..];
    }
    if c.len == 0 { return 0.1; }
    if c == "starve"
        || c == "void"
        || c == "out_of_world"
        || c == "generic_kill"
        || c == "generic"
        || c == "fall"
        || c == "drown"
        || c == "wither"
        || c == "on_fire"
        || c == "fire"
        || c == "inWall"
        || c == "in_wall"
        || c == "freeze"
        || c == "cramming"
        || c == "dragon_breath"
        || c == "fly_into_wall"
        || c == "ender_pearl"
        || c == "stalagmite"
        || c == "magic"
        || c == "indirect_magic"
        || c == "sonic_boom"
        || c == "outside_border" {
        return 0.0;
    }
    return 0.1;
}

fn apply_damage_with_epf_cause(
    p:            Player&,
    raw_damage:   f64,
    is_crit:      bool,
    bypass_armor: bool,
    extra_epf:    i32,
    cause:        const u8[:],
) -> f64 {
    if !p.alive || p.gamemode == 1 || p.gamemode == 3 { return 0.0; }
    if p.invuln_ticks > 0 { return 0.0; }

    var dmg = raw_damage;
    let total_epf = p.protection_epf + extra_epf;
    if !bypass_armor {
        let pts, tough = armor_totals(p);
        let res = resistance_level(p);
        dmg = combat::resolve_damage_with_epf(raw_damage, is_crit, pts, tough, total_epf, res);
    } else {
        dmg = combat::after_resistance(raw_damage, resistance_level(p));
        if extra_epf > 0 {
            dmg = combat::after_protection(dmg, extra_epf);
        }
    }
    if dmg <= 0.0 { return 0.0; }

    if cause.len > 0 { record_damage_cause(p, cause, ""); }
    let _ = apply_absorbed_health_loss(p, dmg as f32);
    p.meta_dirty = true;
    p.invuln_ticks = combat::INVULN_TICKS;
    p.hurt_time = combat::HURT_TIME_TICKS;
    if p.gamemode == 0 || p.gamemode == 2 {
        let exh = damage_cause_exhaustion(cause, bypass_armor);
        if exh > 0.0 {
            hunger::add_exhaustion(p.hunger_state, exh);
        }
    }
    if p.health <= 0.0 {
        finalize_player_death(p);
    }
    return dmg;
}

fn apply_damage_with_epf(p: Player&, raw_damage: f64, is_crit: bool, bypass_armor: bool, extra_epf: i32) -> f64 {
    return apply_damage_with_epf_cause(p, raw_damage, is_crit, bypass_armor, extra_epf, "");
}

fn apply_damage(p: Player&, raw_damage: f64, is_crit: bool, bypass_armor: bool) -> f64 {
    return apply_damage_with_epf(p, raw_damage, is_crit, bypass_armor, 0);
}

// Vanilla 1.9+ attack cooldown progress & multiplier for the player's currently held weapon (with Haste/Fatigue).
fn attack_cooldown_period_for_item(p: Player&, item_id: u16) -> f64 {
    let spd = combat::attack_speed(item_id) * attack_speed_multiplier(p);
    if spd <= 0.0 { return 0.0; }
    return 20.0 / spd;
}

fn attack_cooldown_strength_for_item(p: Player&, item_id: u16) -> f64 {
    if combat::is_bedrock_mechanics() { return 1.0; }
    let period = attack_cooldown_period_for_item(p, item_id);
    if period <= 0.0 { return 0.0; }
    let t: f64 = if p.attack_ticks < 0 { 0.0 } else { p.attack_ticks };
    return combat::attack_cooldown_strength(t, period);
}

fn attack_cooldown_multiplier_for_item(p: Player&, item_id: u16) -> f64 {
    if combat::is_bedrock_mechanics() { return 1.0; }
    let period = attack_cooldown_period_for_item(p, item_id);
    if period <= 0.0 { return 0.2; }
    let t: f64 = if p.attack_ticks < 0 { 0.0 } else { p.attack_ticks };
    return combat::attack_cooldown_multiplier(t, period);
}

fn attack_cooldown_strength(p: Player&) -> f64 {
    return attack_cooldown_strength_for_item(p, held_item(p).item_id);
}

fn attack_cooldown_multiplier(p: Player&) -> f64 {
    return attack_cooldown_multiplier_for_item(p, held_item(p).item_id);
}

fn reset_attack_cooldown(p: Player&) {
    p.attack_ticks = 0;
}

fn consume_attack_cooldown(p: Player&) -> f64 {
    let mult = attack_cooldown_multiplier(p);
    p.attack_ticks = 0;
    return mult;
}

// Apply melee damage with vanilla offhand/mainhand shield blocking & 100-tick axe disable cooldown.
// Returns (dealt_damage, was_blocked).
fn apply_melee_damage(p: Player&, raw_damage: f64, is_crit: bool, attacker_item_id: u16) -> f64, bool {
    if !p.alive || raw_damage <= 0.0 || p.gamemode == 1 || p.gamemode == 3 { return 0.0, false; }
    if p.invuln_ticks > 0 { return 0.0, false; }
    let has_shield = combat::is_shield_item(offhand_item(p).item_id) || combat::is_shield_item(held_item(p).item_id);
    let axe_disable = combat::disables_shield(attacker_item_id);
    if has_shield && p.sneaking && p.shield_disable_ticks <= 0 && axe_disable {
        p.shield_disable_ticks = combat::SHIELD_DISABLE_TICKS;
    }
    let blocking = p.sneaking && p.shield_disable_ticks <= 0 && !axe_disable;
    let rem, blocked = combat::apply_shield_block(raw_damage, has_shield, blocking);
    if blocked {
        p.pending_shield_block = true;
        return 0.0, true;
    }
    return apply_damage(p, rem, is_crit, false), false;
}

// Direct damage helper for periodic environmental/status ticks that bypass armor and I-frames
// (matching Go Manager.applyDamage).
fn apply_env_damage(p: Player&, amount: f32, cause: const u8[:], allow_creative: bool) -> bool {
    if !p.alive || p.health <= 0.0 || amount <= 0.0 { return false; }
    if !allow_creative && (p.gamemode == 1 || p.gamemode == 3) { return false; }
    if p.gamemode == 3 { return false; }
    record_damage_cause(p, cause, "");
    let _ = apply_absorbed_health_loss(p, amount);
    p.meta_dirty = true;
    if p.gamemode == 0 || p.gamemode == 2 {
        let exh = damage_cause_exhaustion(cause, false);
        if exh > 0.0 {
            hunger::add_exhaustion(p.hunger_state, exh);
        }
    }
    if p.health <= 0.0 {
        finalize_player_death(p);
        return true;
    }
    return false;
}

// Water footprint helpers (1:1 with internal/player/state.go, deduplicated by unique block cell).
fn is_water_at_offset(w: world::World&, x: f64, y: f64, z: f64, y_offset: f64) -> bool {
    let by = floor(y + y_offset) as i32;
    let min_x = floor(x - 0.29) as i32;
    let max_x = floor(x + 0.29) as i32;
    let min_z = floor(z - 0.29) as i32;
    let max_z = floor(z + 0.29) as i32;
    var bx = min_x;
    while bx <= max_x {
        var bz = min_z;
        while bz <= max_z {
            if blocks::is_water(world::get_block_or_air(w, bx, by, bz)) {
                return true;
            }
            bz++;
        }
        bx++;
    }
    return false;
}

fn is_player_in_water(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let min_x = floor(x - 0.29) as i32;
    let max_x = floor(x + 0.29) as i32;
    let min_z = floor(z - 0.29) as i32;
    let max_z = floor(z + 0.29) as i32;
    let y0 = floor(y) as i32;
    let y1 = floor(y + 0.4) as i32;
    let y2 = floor(y + 1.2) as i32;
    let y3 = floor(y + 1.62) as i32;
    var bx = min_x;
    while bx <= max_x {
        var bz = min_z;
        while bz <= max_z {
            if blocks::is_water(world::get_block_or_air(w, bx, y0, bz)) { return true; }
            if y1 != y0 && blocks::is_water(world::get_block_or_air(w, bx, y1, bz)) { return true; }
            if y2 != y1 && y2 != y0 && blocks::is_water(world::get_block_or_air(w, bx, y2, bz)) { return true; }
            if y3 != y2 && y3 != y1 && y3 != y0 && blocks::is_water(world::get_block_or_air(w, bx, y3, bz)) { return true; }
            bz++;
        }
        bx++;
    }
    return false;
}

fn can_start_swimming(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_water_at_offset(w, x, y, z, 0.4) && is_water_at_offset(w, x, y, z, 1.62);
}

fn can_keep_swimming(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_water_at_offset(w, x, y, z, 0.4);
}

fn resolve_swim_state(w: world::World&, x: f64, y: f64, z: f64, sprinting: bool, currently_swimming: bool) -> bool {
    if !sprinting { return false; }
    if currently_swimming { return can_keep_swimming(w, x, y, z); }
    return can_start_swimming(w, x, y, z);
}

fn is_crit_blocking_block(id: u16) -> bool {
    if blocks::is_water(id) || blocks::is_lava(id) { return true; }
    let name = blocks::props(id).name;
    return name == "minecraft:lava"
        || name == "minecraft:ladder"
        || name == "minecraft:vine"
        || name == "minecraft:scaffolding"
        || name == "minecraft:cobweb"
        || name == "minecraft:powder_snow"
        || name == "minecraft:sweet_berry_bush"
        || name == "minecraft:weeping_vines"
        || name == "minecraft:weeping_vines_plant"
        || name == "minecraft:twisting_vines"
        || name == "minecraft:twisting_vines_plant"
        || name == "minecraft:cave_vines"
        || name == "minecraft:cave_vines_plant";
}

// Vanilla 1.20+ critical hit check with 150ms landing grace window, blindness, water, and climbable checks.
fn can_crit_at_ns(p: Player&, w: world::World&, now_ns: i64) -> bool {
    if !p.alive || p.health <= 0.0 || p.sprinting || p.swimming || p.flying || p.gamemode == 1 || p.gamemode == 3
        || p.riding_entity_id >= 0 {
        return false;
    }
    if has_effect(p, EFFECT_BLINDNESS) {
        return false;
    }
    let airborne_crit = !p.on_ground && p.fall_distance >= MIN_CRIT_FALL_DISTANCE;
    let recent_landing_crit = p.on_ground
        && p.last_airborne_ns > 0
        && now_ns >= p.last_airborne_ns
        && (now_ns - p.last_airborne_ns) <= CRIT_GRACE_NS
        && p.last_fall_distance >= MIN_CRIT_FALL_DISTANCE;
    if !airborne_crit && !recent_landing_crit {
        return false;
    }
    if is_player_in_water(w, p.x, p.y, p.z) {
        return false;
    }
    let feet = world::get_block_or_air(w, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32);
    if is_crit_blocking_block(feet) {
        return false;
    }
    return true;
}

fn can_crit(p: Player&, w: world::World&) -> bool {
    return can_crit_at_ns(p, w, clock_ns());
}

// Check if the player is actively falling or within the 150ms landing grace window for a melee crit.
fn is_falling_for_crit(p: Player&) -> bool {
    if !p.on_ground && p.fall_distance > 0.0 {
        return true;
    }
    let now_ns = clock_ns();
    return p.on_ground
        && p.last_airborne_ns > 0
        && now_ns >= p.last_airborne_ns
        && (now_ns - p.last_airborne_ns) <= CRIT_GRACE_NS
        && p.last_fall_distance > 0.0;
}

fn consume_crit_at_ns(p: Player&, w: world::World&, now_ns: i64) -> bool {
    if !can_crit_at_ns(p, w, now_ns) { return false; }
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    return true;
}

fn consume_crit(p: Player&, w: world::World&) -> bool {
    return consume_crit_at_ns(p, w, clock_ns());
}

fn update_movement_at_ns_rules(
    p:                   Player&,
    nx:                  f64,
    ny:                  f64,
    nz:                  f64,
    on_ground:           bool,
    now_ns:              i64,
    fall_damage_enabled: bool,
) -> f64 {
    let dy = ny - p.y;
    let prev_on_ground = p.on_ground;
    // A lethal landing records the destination as the death location.
    p.x = nx;
    p.y = ny;
    p.z = nz;
    var fall_dmg: f64 = 0.0;

    if p.swimming || p.flying || p.gamemode == 3 {
        p.fall_distance = 0.0;
        p.last_fall_distance = 0.0;
        p.last_airborne_ns = 0;
    } else if !on_ground {
        if dy > 0.01 {
            p.fall_distance = 0.0;
            p.last_fall_distance = 0.0;
            p.last_airborne_ns = 0;
        } else if dy < -0.001 {
            p.fall_distance += -dy;
            if p.fall_distance >= MIN_CRIT_FALL_DISTANCE {
                p.last_fall_distance = p.fall_distance;
                p.last_airborne_ns = now_ns;
            }
        }
    } else {
        if !prev_on_ground && p.fall_distance >= MIN_CRIT_FALL_DISTANCE {
            p.last_fall_distance = p.fall_distance;
            p.last_airborne_ns = now_ns;
        } else if prev_on_ground && p.last_airborne_ns > 0 && (now_ns - p.last_airborne_ns) > CRIT_GRACE_NS {
            p.last_fall_distance = 0.0;
            p.last_airborne_ns = 0;
        }
        let eff_fall = p.fall_distance - jump_boost_level(p);
        if fall_damage_enabled
            && eff_fall > combat::VANILLA_FALL_SAFE_BLOCKS
            && (p.gamemode == 0 || p.gamemode == 2)
            && !has_effect(p, EFFECT_SLOW_FALLING) {
            let raw = combat::vanilla_fall_damage(eff_fall, 0);
            let ff_epf = if p.feather_falling_level > 0 { p.feather_falling_level * 3 } else { 0 };
            fall_dmg = apply_damage_with_epf_cause(p, raw, false, true, p.protection_epf + ff_epf, "fall");
        }
        p.fall_distance = 0.0;
    }

    p.on_ground = on_ground;
    return fall_dmg;
}

fn update_movement_at_ns(p: Player&, nx: f64, ny: f64, nz: f64, on_ground: bool, now_ns: i64) -> f64 {
    return update_movement_at_ns_rules(p, nx, ny, nz, on_ground, now_ns, true);
}

fn is_fall_cushioned_block(id: u16) -> bool {
    return blocks::is_fall_reset(id) || blocks::is_water(id) || blocks::is_waterlogged(id);
}

// Checks whether the player's AABB footprint (x +/- 0.3, z +/- 0.3) touches any
// water, waterlogged, or fall-reset block at feet, directly below feet, or along
// the vertical fall segment (prev_y -> ny) so 1-block-deep water / MLG buckets
// always cancel fall damage on both Java and Bedrock.
fn touches_fall_reset_along(w: world::World&, x: f64, prev_y: f64, ny: f64, z: f64) -> bool {
    let min_bx = floor(x - 0.3) as i32;
    let max_bx = floor(x + 0.3) as i32;
    let min_bz = floor(z - 0.3) as i32;
    let max_bz = floor(z + 0.3) as i32;
    let lo_y = floor(ny - 0.08) as i32;
    var hi_y = floor(if prev_y > ny { prev_y } else { ny }) as i32;
    if hi_y > lo_y + 8 { hi_y = lo_y + 8; }
    var by = lo_y;
    while by <= hi_y {
        var bx = min_bx;
        while bx <= max_bx {
            var bz = min_bz;
            while bz <= max_bz {
                if is_fall_cushioned_block(world::get_block_or_air(w, bx, by, bz)) {
                    return true;
                }
                bz++;
            }
            bx++;
        }
        by++;
    }
    return false;
}

fn update_movement_in_world(p: Player&, w: world::World&, nx: f64, ny: f64, nz: f64, on_ground: bool) -> f64 {
    // Fast path for steady grounded movement with zero accumulated fall or crit-grace state:
    // both fall-cushioned and normal branches leave fall state zeroed and return 0.0.
    if p.on_ground && on_ground && p.fall_distance == 0.0 && p.last_fall_distance == 0.0 && p.last_airborne_ns == 0 {
        p.x = nx;
        p.y = ny;
        p.z = nz;
        p.on_ground = true;
        return 0.0;
    }
    if touches_fall_reset_along(w, nx, p.y, ny, nz) {
        p.fall_distance = 0.0;
        p.last_fall_distance = 0.0;
        p.last_airborne_ns = 0;
        p.x = nx;
        p.y = ny;
        p.z = nz;
        p.on_ground = on_ground;
        return 0.0;
    }
    return update_movement_at_ns_rules(p, nx, ny, nz, on_ground, clock_ns(), w.fall_damage);
}

fn update_movement(p: Player&, nx: f64, ny: f64, nz: f64, on_ground: bool) -> f64 {
    return update_movement_at_ns(p, nx, ny, nz, on_ground, clock_ns());
}
