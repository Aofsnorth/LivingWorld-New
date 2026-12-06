// Player damage, attack cooldowns, swim/crit validation, movement/fall, and collision guards.
namespace player;

import std;
import os;
import math;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import world.world;
import world.hunger;
import entity.player.types;
import entity.player.inventory;
import entity.player.effects;

// --- I-Frame Last-Hurt Tracking & Totem of Undying Helpers ---

const LAST_HURT_CAP:          i64 = 128;
const TOTEM_REGEN_AMP:        u8  = 1;   // Regeneration II (0-indexed amplifier)
const TOTEM_REGEN_TICKS:      i32 = 900; // 45s
const TOTEM_ABSORPTION_AMP:   u8  = 1;   // Absorption II (+8.0 HP / 4 hearts)
const TOTEM_ABSORPTION_TICKS: i32 = 100; // 5s
const TOTEM_FIRE_RES_AMP:     u8  = 0;   // Fire Resistance I
const TOTEM_FIRE_RES_TICKS:   i32 = 800; // 40s

// Fixed-capacity table tracking pre-mitigation damage of the active hurt I-frame window per entity_id,
// avoiding schema changes to Player and zeroing heap allocations on the combat hotpath.
var g_last_hurt_eids:   i32[128] = [-1; 128];
var g_last_hurt_dmg:    f64[128] = [0.0; 128];
var g_last_hurt_cursor: i64      = 0;

// Lazily cached item ID for minecraft:totem_of_undying.
var g_totem_id_ready: bool = false;
var g_totem_item_id:  u16  = 0;

fn last_hurt_get(entity_id: i32) -> f64, bool {
    for i in LAST_HURT_CAP {
        if g_last_hurt_eids[i] == entity_id {
            return g_last_hurt_dmg[i], true;
        }
    }
    return 0.0, false;
}

fn last_hurt_set(entity_id: i32, amount: f64) {
    var free_idx: i64 = -1;
    for i in LAST_HURT_CAP {
        if g_last_hurt_eids[i] == entity_id {
            g_last_hurt_dmg[i] = amount;
            return;
        }
        if free_idx < 0 && g_last_hurt_eids[i] < 0 {
            free_idx = i;
        }
    }
    let slot = if free_idx >= 0 { free_idx } else { g_last_hurt_cursor };
    if free_idx < 0 {
        g_last_hurt_cursor = (g_last_hurt_cursor + 1) & (LAST_HURT_CAP - 1);
    }
    g_last_hurt_eids[slot] = entity_id;
    g_last_hurt_dmg[slot] = amount;
}

fn last_hurt_clear(entity_id: i32) {
    for i in LAST_HURT_CAP {
        if g_last_hurt_eids[i] == entity_id {
            g_last_hurt_eids[i] = -1;
            g_last_hurt_dmg[i] = 0.0;
            return;
        }
    }
}

// Vanilla LivingEntity.hurtServer I-frame check: during an active hurt invulnerability window
// (invuln_ticks > 0 && hurt_time > 0), a strictly stronger hit deals the positive delta.
// Spawn/synthetic invulnerability (hurt_time <= 0) blocks all non-bypassing damage.
fn can_override_iframe(p: Player&, incoming_raw: f64) -> bool {
    if p.hurt_time <= 0 || incoming_raw <= 0.0 { return false; }
    let prev_raw, has_prev = last_hurt_get(p.entity_id);
    return has_prev && incoming_raw > prev_raw;
}

fn totem_item_id() -> u16 {
    if !g_totem_id_ready {
        g_totem_item_id = item::id_by_name("minecraft:totem_of_undying");
        g_totem_id_ready = true;
    }
    return g_totem_item_id;
}

fn damage_cause_bypasses_invuln(cause: const u8[:]) -> bool {
    var c = cause;
    if starts_with(c, "minecraft:") {
        c = c[10..];
    }
    if c.len == 0 { return false; }
    return combat::damage_type_flags(c).bypasses_invulnerability;
}

fn find_held_totem_slot(p: Player&) -> i64 {
    let tid = totem_item_id();
    if tid == item::ITEM_AIR { return -1; }
    let main_slot: i64 = if p.selected_slot < HOTBAR_SIZE { p.selected_slot } else { 0 };
    if !item::is_empty(p.inventory[main_slot]) && p.inventory[main_slot].item_id == tid {
        return main_slot;
    }
    if !item::is_empty(p.inventory[SLOT_OFFHAND]) {
        if p.inventory[SLOT_OFFHAND].item_id == tid { return SLOT_OFFHAND; }
        return -1;
    }
    if !item::is_empty(p.inventory[SLOT_OFFHAND_LEGACY]) && p.inventory[SLOT_OFFHAND_LEGACY].item_id == tid {
        return SLOT_OFFHAND_LEGACY;
    }
    return -1;
}

// Vanilla LivingEntity.checkTotemDeathProtection: saves from fatal non-void/non-/kill damage
// when holding minecraft:totem_of_undying in mainhand or offhand.
fn try_consume_totem_of_undying(p: Player&, cause: const u8[:]) -> bool {
    if damage_cause_bypasses_invuln(cause) { return false; }
    let slot = find_held_totem_slot(p);
    if slot < 0 { return false; }
    if p.inventory[slot].count > 1 {
        p.inventory[slot].count -= 1;
    } else {
        p.inventory[slot] = item::ItemStack {};
    }
    p.health = 1.0;
    clear_effects(p);
    let _ = apply_effect(p, EFFECT_REGENERATION, TOTEM_REGEN_AMP, TOTEM_REGEN_TICKS);
    let _ = apply_effect(p, EFFECT_ABSORPTION, TOTEM_ABSORPTION_AMP, TOTEM_ABSORPTION_TICKS);
    let _ = apply_effect(p, EFFECT_FIRE_RESISTANCE, TOTEM_FIRE_RES_AMP, TOTEM_FIRE_RES_TICKS);
    p.meta_dirty = true;
    return true;
}

// Vanilla horizontal shield blocking arc (90-deg half-angle / 180-deg frontal hemisphere).
// Minecraft yaw 0 faces +Z, 90 faces -X: horizontal forward vector is (-sin(yaw), cos(yaw)).
fn shield_faces_attacker(p: Player&, attacker_x: f64, attacker_z: f64) -> bool {
    let dx = attacker_x - p.x;
    let dz = attacker_z - p.z;
    if dx * dx + dz * dz <= 0.000001 {
        return false;
    }
    let rad = p.yaw * combat::DEG_TO_RAD_F64;
    let look_x = -sin(rad);
    let look_z = cos(rad);
    return (dx * look_x + dz * look_z) >= 0.0;
}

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
    let incoming_raw = if !bypass_armor && is_crit { combat::critical(raw_damage) } else { raw_damage };
    if !is_finite(incoming_raw) || !(incoming_raw > 0.0) { return 0.0; }

    var effective_raw = incoming_raw;
    let in_iframe = p.invuln_ticks > 0;
    if in_iframe {
        if p.hurt_time <= 0 { return 0.0; }
        let prev_raw, has_prev = last_hurt_get(p.entity_id);
        if !has_prev || !is_finite(prev_raw) || !(incoming_raw > prev_raw) { return 0.0; }
        effective_raw = incoming_raw - prev_raw;
    }

    var dmg = effective_raw;
    let total_epf = p.protection_epf + extra_epf;
    if !bypass_armor {
        let pts, tough = armor_totals(p);
        let res = resistance_level(p);
        dmg = combat::resolve_damage_with_epf(effective_raw, false, pts, tough, total_epf, res);
    } else {
        dmg = combat::after_resistance(effective_raw, resistance_level(p));
        if extra_epf > 0 {
            dmg = combat::after_protection(dmg, extra_epf);
        }
    }
    if !is_finite(dmg) || !(dmg > 0.0) { return 0.0; }

    last_hurt_set(p.entity_id, incoming_raw);
    if cause.len > 0 { record_damage_cause(p, cause, ""); }
    let _ = apply_absorbed_health_loss(p, dmg as f32);
    p.meta_dirty = true;
    if !in_iframe {
        p.invuln_ticks = combat::INVULN_TICKS;
        p.hurt_time = combat::HURT_TIME_TICKS;
    }
    if p.gamemode == 0 || p.gamemode == 2 {
        let exh = damage_cause_exhaustion(cause, bypass_armor);
        if exh > 0.0 {
            hunger::add_exhaustion(p.hunger_state, exh);
        }
    }
    if p.health <= 0.0 {
        if !try_consume_totem_of_undying(p, cause) {
            last_hurt_clear(p.entity_id);
            finalize_player_death(p);
        }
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

fn apply_melee_damage_impl(
    p:                Player&,
    raw_damage:       f64,
    is_crit:          bool,
    attacker_item_id: u16,
    has_attacker_pos: bool,
    attacker_x:       f64,
    attacker_z:       f64,
) -> f64, bool {
    if !p.alive || !is_finite(raw_damage) || !(raw_damage > 0.0) || p.gamemode == 1 || p.gamemode == 3 { return 0.0, false; }
    let incoming_raw = if is_crit { combat::critical(raw_damage) } else { raw_damage };
    if !is_finite(incoming_raw) || !(incoming_raw > 0.0) { return 0.0, false; }
    if p.invuln_ticks > 0 && !can_override_iframe(p, incoming_raw) { return 0.0, false; }
    let has_shield = combat::is_shield_item(offhand_item(p).item_id) || combat::is_shield_item(held_item(p).item_id);
    let facing_ok = !has_attacker_pos || shield_faces_attacker(p, attacker_x, attacker_z);
    let axe_disable = combat::disables_shield(attacker_item_id);
    if has_shield && facing_ok && p.sneaking && p.shield_disable_ticks <= 0 && axe_disable {
        p.shield_disable_ticks = combat::SHIELD_DISABLE_TICKS;
    }
    let blocking = facing_ok && p.sneaking && p.shield_disable_ticks <= 0 && !axe_disable;
    let rem, blocked = combat::apply_shield_block(raw_damage, has_shield, blocking);
    if blocked {
        p.pending_shield_block = true;
        return 0.0, true;
    }
    return apply_damage(p, rem, is_crit, false), false;
}

// Apply melee damage with directional offhand/mainhand shield blocking (180-deg frontal hemisphere)
// & 100-tick axe disable cooldown. Only frontal hits trigger axe disable or shield block.
// Returns (dealt_damage, was_blocked).
fn apply_melee_damage_from(
    p:                Player&,
    raw_damage:       f64,
    is_crit:          bool,
    attacker_item_id: u16,
    attacker_x:       f64,
    attacker_z:       f64,
) -> f64, bool {
    return apply_melee_damage_impl(p, raw_damage, is_crit, attacker_item_id, true, attacker_x, attacker_z);
}

// Apply melee damage with vanilla offhand/mainhand shield blocking & 100-tick axe disable cooldown
// (direction-agnostic compatibility wrapper when attacker coordinates are unavailable).
// Returns (dealt_damage, was_blocked).
fn apply_melee_damage(p: Player&, raw_damage: f64, is_crit: bool, attacker_item_id: u16) -> f64, bool {
    return apply_melee_damage_impl(p, raw_damage, is_crit, attacker_item_id, false, 0.0, 0.0);
}

// Direct damage helper for periodic environmental/status ticks that bypass armor and I-frames
// (matching Go Manager.applyDamage).
fn apply_env_damage(p: Player&, amount: f32, cause: const u8[:], allow_creative: bool) -> bool {
    if !p.alive || p.health <= 0.0 || !is_finite(amount) || !(amount > 0.0) { return false; }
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
        if !try_consume_totem_of_undying(p, cause) {
            last_hurt_clear(p.entity_id);
            finalize_player_death(p);
            return true;
        }
    }
    return false;
}

// Water footprint helpers (1:1 with internal/player/state.go, deduplicated by unique block cell).
fn is_water_at_offset_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64, y_offset: f64) -> bool {
    let by = floor(y + y_offset) as i32;
    let min_x = floor(x - 0.29) as i32;
    let max_x = floor(x + 0.29) as i32;
    let min_z = floor(z - 0.29) as i32;
    let max_z = floor(z + 0.29) as i32;
    var bx = min_x;
    while bx <= max_x {
        var bz = min_z;
        while bz <= max_z {
            if blocks::is_water(world::get_block_or_air_dim(w, dim, bx, by, bz)) {
                return true;
            }
            bz++;
        }
        bx++;
    }
    return false;
}

fn is_water_at_offset(w: world::World&, x: f64, y: f64, z: f64, y_offset: f64) -> bool {
    return is_water_at_offset_dim(w, world::DIM_OVERWORLD, x, y, z, y_offset);
}

fn is_player_in_water_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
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
            if blocks::is_water(world::get_block_or_air_dim(w, dim, bx, y0, bz)) { return true; }
            if y1 != y0 && blocks::is_water(world::get_block_or_air_dim(w, dim, bx, y1, bz)) { return true; }
            if y2 != y1 && y2 != y0 && blocks::is_water(world::get_block_or_air_dim(w, dim, bx, y2, bz)) { return true; }
            if y3 != y2 && y3 != y1 && y3 != y0 && blocks::is_water(world::get_block_or_air_dim(w, dim, bx, y3, bz)) { return true; }
            bz++;
        }
        bx++;
    }
    return false;
}

fn is_player_in_water(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_player_in_water_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn can_start_swimming_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    return is_water_at_offset_dim(w, dim, x, y, z, 0.4) && is_water_at_offset_dim(w, dim, x, y, z, 1.62);
}

fn can_start_swimming(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return can_start_swimming_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn can_keep_swimming_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    return is_water_at_offset_dim(w, dim, x, y, z, 0.4);
}

fn can_keep_swimming(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return can_keep_swimming_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn resolve_swim_state_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64, sprinting: bool, currently_swimming: bool) -> bool {
    if !sprinting { return false; }
    if currently_swimming { return can_keep_swimming_dim(w, dim, x, y, z); }
    return can_start_swimming_dim(w, dim, x, y, z);
}

fn resolve_swim_state(w: world::World&, x: f64, y: f64, z: f64, sprinting: bool, currently_swimming: bool) -> bool {
    return resolve_swim_state_dim(w, world::DIM_OVERWORLD, x, y, z, sprinting, currently_swimming);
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
    if is_player_in_water_dim(w, p.dim, p.x, p.y, p.z) {
        return false;
    }
    let feet = world::get_block_or_air_dim(w, p.dim, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32);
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
    if !is_finite(nx) || !is_finite(ny) || !is_finite(nz) { return 0.0; }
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
fn touches_fall_reset_along_dim(w: world::World&, dim: i32, x: f64, prev_y: f64, ny: f64, z: f64) -> bool {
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
                if is_fall_cushioned_block(world::get_block_or_air_dim(w, dim, bx, by, bz)) {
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

fn touches_fall_reset_along(w: world::World&, x: f64, prev_y: f64, ny: f64, z: f64) -> bool {
    return touches_fall_reset_along_dim(w, world::DIM_OVERWORLD, x, prev_y, ny, z);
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
    if touches_fall_reset_along_dim(w, p.dim, nx, p.y, ny, nz) {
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
