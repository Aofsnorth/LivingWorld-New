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
    p.invuln_ticks = combat::INVULN_TICKS;
    p.hurt_time = combat::HURT_TIME_TICKS;
    if p.gamemode == 0 {
        hunger::add_exhaustion(p.hunger_state, 0.1);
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
    if !p.alive || p.gamemode == 1 || p.gamemode == 3 { return 0.0, false; }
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
    if p.gamemode == 0 {
        hunger::add_exhaustion(p.hunger_state, 0.1);
    }
    if p.health <= 0.0 {
        finalize_player_death(p);
        return true;
    }
    return false;
}

// Water footprint helpers (1:1 with internal/player/state.go).
fn is_water_at_offset(w: world::World&, x: f64, y: f64, z: f64, y_offset: f64) -> bool {
    let ox: f64[5] = [0.0, -0.29, -0.29, 0.29, 0.29];
    let oz: f64[5] = [0.0, -0.29, 0.29, -0.29, 0.29];
    let by = floor(y + y_offset) as i32;
    for i in 5 {
        let bx = floor(x + ox[i]) as i32;
        let bz = floor(z + oz[i]) as i32;
        if blocks::is_water(world::get_block(w, bx, by, bz)) {
            return true;
        }
    }
    return false;
}

fn is_player_in_water(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let yos: f64[4] = [0.0, 0.4, 1.2, 1.62];
    for i in 4 {
        if is_water_at_offset(w, x, y, z, yos[i]) {
            return true;
        }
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
    let feet = world::get_block(w, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32);
    if is_crit_blocking_block(feet) {
        return false;
    }
    return true;
}

fn can_crit(p: Player&, w: world::World&) -> bool {
    return can_crit_at_ns(p, w, clock_ns());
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

    if p.swimming || p.flying || p.gamemode == 1 || p.gamemode == 3 {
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
                if is_fall_cushioned_block(world::get_block(w, bx, by, bz)) {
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

fn mark_server_teleport(p: Player&, x: f64, y: f64, z: f64, grace_ns: i64) {
    p.tp_pending = true;
    p.tp_x = x;
    p.tp_y = y;
    p.tp_z = z;
    p.tp_grace_until_ns = clock_ns() + grace_ns;
    p.last_move_ns = 0;
    p.step_dist = 0.0;
}

// Accumulate horizontal walk distance when grounded and neither sneaking, flying,
// swimming, dead, nor in spectator mode. Returns true once per ~1.67-block step cadence.
fn advance_step_distance(p: Player&, old_x: f64, old_z: f64, nx: f64, nz: f64, on_ground: bool) -> bool {
    if !on_ground || p.sneaking || p.flying || p.swimming || p.gamemode == 3 || !p.alive {
        return false;
    }
    let dx = nx - old_x;
    let dz = nz - old_z;
    let hdist = sqrt(dx * dx + dz * dz);
    if hdist <= 0.0001 || hdist > 4.0 {
        return false;
    }
    p.step_dist += hdist;
    if p.step_dist >= STEP_DISTANCE_THRESHOLD {
        p.step_dist -= STEP_DISTANCE_THRESHOLD;
        if p.step_dist >= STEP_DISTANCE_THRESHOLD {
            p.step_dist = 0.0;
        }
        return true;
    }
    return false;
}

// Resolve the supporting block state beneath the player's feet for footstep sound selection.
fn step_block_under_feet(w: world::World&, x: f64, feet_y: f64, z: f64) -> u16 {
    let bx = floor(x) as i32;
    let bz = floor(z) as i32;
    let by = floor(feet_y - 0.2) as i32;
    let blk = world::get_block(w, bx, by, bz);
    if blk != blocks::AIR && !blocks::is_fluid(blk) {
        return blk;
    }
    let by2 = floor(feet_y - 0.5) as i32;
    if by2 != by {
        let blk2 = world::get_block(w, bx, by2, bz);
        if blk2 != blocks::AIR && !blocks::is_fluid(blk2) {
            return blk2;
        }
    }
    return blocks::AIR;
}

fn str_contains_bytes(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

// Returns true if placing a collidable block occupying [by + min_y_off, by + max_y_off]
// at (bx, by, bz) overlaps any online, alive, non-spectator player's AABB (half-width 0.3).
fn block_intersects_any_player(
    mgr:       Manager&,
    bx:        i32,
    by:        i32,
    bz:        i32,
    min_y_off: f64,
    max_y_off: f64,
) -> bool {
    let eps: f64 = 0.001;
    let bmin_x = bx + eps;
    let bmax_x = bx + 1.0 - eps;
    let bmin_y = by + min_y_off + eps;
    let bmax_y = by + max_y_off - eps;
    let bmin_z = bz + eps;
    let bmax_z = bz + 1.0 - eps;
    for &p in mgr.players {
        if !p.online || !p.alive || p.gamemode == 3 { continue; }
        let ph: f64 = if p.swimming { 0.6 } else if p.sneaking { 1.5 } else { 1.8 };
        if (p.x + 0.3) > bmin_x && (p.x - 0.3) < bmax_x
            && (p.y + ph) > bmin_y && p.y < bmax_y
            && (p.z + 0.3) > bmin_z && (p.z - 0.3) < bmax_z {
            return true;
        }
    }
    return false;
}

// Vanilla block-placement collision guard: rejects solid block placements overlapping
// any player's hitbox (e.g., standing on a pillar and clicking below without jumping).
fn can_place_block_at(mgr: Manager&, bx: i32, by: i32, bz: i32, place_state: u16) -> bool {
    if !blocks::is_solid(place_state) { return true; }
    var min_y_off: f64     = 0.0;
    var max_y_off: f64     = 1.0;
    var state_str: u8[>..] = [];
    blocks::append_canonical_state(place_state, state_str);
    if str_contains_bytes(state_str, "slab") {
        if str_contains_bytes(state_str, "type=bottom") {
            max_y_off = 0.5;
        } else if str_contains_bytes(state_str, "type=top") {
            min_y_off = 0.5;
        }
    }
    return !block_intersects_any_player(mgr, bx, by, bz, min_y_off, max_y_off);
}

fn is_ice_block(id: u16) -> bool {
    if id == blocks::ICE { return true; }
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:packed_ice" || name == "minecraft:blue_ice" || name == "minecraft:frosted_ice";
}

// --- PL2: Java 26.3 Collision Shapes, Step-Up (0.6m), Suffocation & Entity Push ---

const STEP_UP_HEIGHT:     f64 = 0.6;
const MAX_FROZEN_TICKS:   i32 = 140;
const FREEZE_DAMAGE_TICK: i32 = 40;

fn wearing_leather_boots(p: Player&) -> bool {
    let boots = p.inventory[SLOT_BOOTS];
    if item::is_empty(boots) { return false; }
    return item::props(boots.item_id).name == "minecraft:leather_boots";
}

fn wearing_any_leather_armor(p: Player&) -> bool {
    for slot in SLOT_BOOTS..SLOT_HELMET + 1 {
        let st = p.inventory[slot];
        if !item::is_empty(st) && starts_with(item::props(st.item_id).name, "minecraft:leather_") {
            return true;
        }
    }
    return false;
}

// Returns the top collision height [0.0..1.5] of block `id` at cell `by` relative to `by`,
// or 0.0 if passable for the player's current state (scaffolding/powder_snow depend on
// player_y, sneaking, and leather boots per Java 26.3).
fn block_collision_height(
    id:                u16,
    player_y:          f64,
    by:                i32,
    sneaking:          bool,
    has_leather_boots: bool,
) -> f64 {
    if blocks::is_air_like(id) || blocks::is_fluid(id) { return 0.0; }
    let name = blocks::props(id).name;
    if name == "minecraft:powder_snow" {
        if has_leather_boots && !sneaking && player_y >= by + 1.0 - 0.001 {
            return 1.0;
        }
        return 0.0;
    }
    if name == "minecraft:scaffolding" {
        if !sneaking && player_y >= by + 1.0 - 0.001 {
            return 1.0;
        }
        return 0.0;
    }
    if name == "minecraft:cobweb" || name == "minecraft:sweet_berry_bush" || name == "minecraft:ladder"
        || name == "minecraft:vine" {
        return 0.0;
    }
    if ends_with(name, "_slab") {
        var state_str: u8[>..] = [];
        blocks::append_canonical_state(id, state_str);
        if str_contains_bytes(state_str, "type=top") || str_contains_bytes(state_str, "type=double") {
            return 1.0;
        }
        return 0.5;
    }
    if !blocks::is_solid(id) { return 0.0; }
    if ends_with(name, "_fence") || ends_with(name, "_wall") || ends_with(name, "_fence_gate") {
        return 1.5;
    }
    if name == "minecraft:soul_sand" || name == "minecraft:mud" { return 0.875; }
    if name == "minecraft:farmland" || name == "minecraft:dirt_path" || name == "minecraft:honey_block" {
        return 0.9375;
    }
    if ends_with(name, "_carpet") { return 0.0625; }
    if ends_with(name, "_stairs") { return 1.0; }
    return 1.0;
}

// Vanilla Java 26.3 0.6m auto-step-up check for a player moving onto (target_x, target_z).
// Returns (can_step, new_y).
fn resolve_step_up(w: world::World&, p: Player&, target_x: f64, target_z: f64) -> bool, f64 {
    if !p.on_ground || p.gamemode == 3 { return false, p.y; }
    let bx = floor(target_x) as i32;
    let by = floor(p.y) as i32;
    let bz = floor(target_z) as i32;
    let blk = world::get_block(w, bx, by, bz);
    let h = block_collision_height(blk, p.y, by, p.sneaking, wearing_leather_boots(p));
    if h <= 0.0 { return true, p.y; }
    let top_y = by + h;
    let rise = top_y - p.y;
    if rise <= 0.0 { return true, p.y; }
    if rise > STEP_UP_HEIGHT + 0.0001 { return false, p.y; }
    // Verify headroom (2 blocks above top_y for standing, 1.5 for sneaking).
    let ph: f64 = if p.swimming { 0.6 } else if p.sneaking { 1.5 } else { 1.8 };
    let head_by = floor(top_y + ph - 0.001) as i32;
    var cy = floor(top_y + 0.001) as i32;
    while cy <= head_by {
        let cb = world::get_block(w, bx, cy, bz);
        let cbh = block_collision_height(cb, top_y, cy, p.sneaking, wearing_leather_boots(p));
        if cbh > 0.0 && cy + cbh > top_y + 0.001 {
            return false, p.y;
        }
        cy++;
    }
    return true, top_y;
}

// Vanilla Java 26.3 full-cube suffocation predicate (excludes transparent/partial blocks).
fn is_suffocating_block(id: u16) -> bool {
    if !blocks::is_solid(id) || blocks::is_air_like(id) || blocks::is_fluid(id) { return false; }
    let name = blocks::props(id).name;
    if name == "minecraft:glass" || ends_with(name, "_glass") || ends_with(name, "_glass_pane")
        || ends_with(name, "_leaves") || ends_with(name, "_slab") || ends_with(name, "_stairs")
        || ends_with(name, "_fence") || ends_with(name, "_wall") || ends_with(name, "_carpet")
        || name == "minecraft:scaffolding" || name == "minecraft:powder_snow"
        || name == "minecraft:ice" || name == "minecraft:slime_block" || name == "minecraft:honey_block"
        || name == "minecraft:soul_sand" || name == "minecraft:farmland" || name == "minecraft:dirt_path" {
        return false;
    }
    return true;
}

// Tick player eye-level suffocation (1.0 HP inWall every 10 ticks in Survival/Adventure).
fn tick_player_suffocation(p: Player&, w: world::World&) -> f64 {
    if !p.online || !p.alive || p.gamemode == 1 || p.gamemode == 3 {
        p.suffocation_ticks = 0;
        return 0.0;
    }
    let eye_offset = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    let eye_y = p.y + eye_offset;
    let half_w: f64 = 0.04; // 0.1 * 0.8 / 2
    let min_x = floor(p.x - half_w) as i32;
    let max_x = floor(p.x + half_w) as i32;
    let by = floor(eye_y) as i32;
    let min_z = floor(p.z - half_w) as i32;
    let max_z = floor(p.z + half_w) as i32;
    var occluded = false;
    var bx = min_x;
    while bx <= max_x && !occluded {
        var bz = min_z;
        while bz <= max_z {
            if is_suffocating_block(world::get_block(w, bx, by, bz)) {
                occluded = true;
                break;
            }
            bz++;
        }
        bx++;
    }
    if !occluded {
        p.suffocation_ticks = 0;
        return 0.0;
    }
    p.suffocation_ticks++;
    if p.invuln_ticks > 0 { return 0.0; }
    return apply_damage_with_epf_cause(p, 1.0, false, true, p.protection_epf, "inWall");
}

// Tick powder snow freezing (Java 26.3: +1/tick up to 140, 1 HP every 40 ticks while fully frozen unless leather armor or on fire).
fn tick_player_powder_snow_freeze(p: Player&, w: world::World&, freeze_damage_enabled: bool) -> f64 {
    if !p.online || !p.alive || p.gamemode == 1 || p.gamemode == 3 {
        p.frozen_ticks = 0;
        p.in_powder_snow = false;
        return 0.0;
    }
    let bx = floor(p.x) as i32;
    let by = floor(p.y) as i32;
    let bz = floor(p.z) as i32;
    let feet = world::get_block(w, bx, by, bz);
    let body = world::get_block(w, bx, floor(p.y + 0.9) as i32, bz);
    let in_ps = (!blocks::is_air_like(feet) && blocks::props(feet).name == "minecraft:powder_snow")
        || (!blocks::is_air_like(body) && blocks::props(body).name == "minecraft:powder_snow");
    p.in_powder_snow = in_ps;
    if in_ps && !wearing_any_leather_armor(p) && !p.on_fire {
        p.frozen_ticks++;
        if p.frozen_ticks >= MAX_FROZEN_TICKS
            && ((p.frozen_ticks - MAX_FROZEN_TICKS) % FREEZE_DAMAGE_TICK) == 0 {
            if p.frozen_ticks > MAX_FROZEN_TICKS {
                p.frozen_ticks = MAX_FROZEN_TICKS;
            }
            if freeze_damage_enabled {
                return apply_damage_with_epf_cause(p, 1.0, false, true, p.protection_epf, "freeze");
            }
        }
    } else if p.frozen_ticks > 0 {
        p.frozen_ticks -= 2;
        if p.frozen_ticks < 0 { p.frozen_ticks = 0; }
    }
    return 0.0;
}

// Vanilla Java 26.3 Entity.push impulse between two entities at (ax, az) and (bx, bz).
fn compute_entity_push(ax: f64, az: f64, bx: f64, bz: f64, push_reduction: f64) -> f64, f64 {
    var dx = bx - ax;
    var dz = bz - az;
    let adx = abs(dx);
    let adz = abs(dz);
    var dmax = if adx > adz { adx } else { adz };
    if dmax < 0.01 { return 0.0, 0.0; }
    dmax = sqrt(dmax);
    dx /= dmax;
    dz /= dmax;
    var inv = 1.0 / dmax;
    if inv > 1.0 { inv = 1.0; }
    let scale = 0.05 * (1.0 - push_reduction) * inv;
    return dx * scale, dz * scale;
}

// Effective speed tolerance multiplier for movement anticheat (Speed effect, ice, recent knockback).
fn movement_anticheat_mult(p: Player&, w: world::World&) -> f64 {
    var mult = movement_speed_multiplier(p);
    if mult < 1.0 { mult = 1.0; }
    if p.invuln_ticks > 0 {
        mult *= 2.0;
    }
    let bx = floor(p.x) as i32;
    let by = floor(p.y - 0.1) as i32;
    let bz = floor(p.z) as i32;
    let below, ok = world::get_block_if_loaded(w, bx, by, bz);
    if ok && is_ice_block(below) {
        mult *= 1.8;
    }
    if mult > 4.0 { mult = 4.0; }
    return mult;
}
