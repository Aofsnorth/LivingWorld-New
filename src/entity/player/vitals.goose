// Player damage, swim/crit validation, movement/fall, respawn, and environment ticks.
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

// --- Damage, Fall, Crit & Environment ---

fn apply_damage_with_epf(p: Player&, raw_damage: f64, is_crit: bool, bypass_armor: bool, extra_epf: i32) -> f64 {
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

    p.health -= dmg as f32;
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

fn apply_damage(p: Player&, raw_damage: f64, is_crit: bool, bypass_armor: bool) -> f64 {
    return apply_damage_with_epf(p, raw_damage, is_crit, bypass_armor, 0);
}

// Vanilla 1.9+ attack cooldown progress & multiplier for the player's currently held weapon.
fn attack_cooldown_strength(p: Player&) -> f64 {
    let period = combat::attack_cooldown_period(held_item(p).item_id);
    return combat::attack_cooldown_strength(p.attack_ticks, period);
}

fn attack_cooldown_multiplier(p: Player&) -> f64 {
    let period = combat::attack_cooldown_period(held_item(p).item_id);
    return combat::attack_cooldown_multiplier(p.attack_ticks, period);
}

fn consume_attack_cooldown(p: Player&) -> f64 {
    let mult = attack_cooldown_multiplier(p);
    p.attack_ticks = 0;
    return mult;
}

// Apply melee damage with vanilla offhand/mainhand shield blocking (sneaking + shield,
// bypassed by axes via combat::disables_shield). Returns (dealt_damage, was_blocked).
fn apply_melee_damage(p: Player&, raw_damage: f64, is_crit: bool, attacker_item_id: u16) -> f64, bool {
    if !p.alive || p.gamemode == 1 || p.gamemode == 3 { return 0.0, false; }
    if p.invuln_ticks > 0 { return 0.0, false; }
    let has_shield = combat::is_shield_item(offhand_item(p).item_id) || combat::is_shield_item(held_item(p).item_id);
    let blocking = p.sneaking && !combat::disables_shield(attacker_item_id);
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
    p.health -= amount;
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
    if !p.alive || p.health <= 0.0 || p.sprinting || p.swimming || p.flying || p.gamemode == 1 || p.gamemode == 3 {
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

fn update_movement_at_ns(p: Player&, nx: f64, ny: f64, nz: f64, on_ground: bool, now_ns: i64) -> f64 {
    let dy = ny - p.y;
    let prev_on_ground = p.on_ground;
    var fall_dmg: f64 = 0.0;

    if p.swimming || p.flying {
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
        if eff_fall > combat::FALL_SAFE_BLOCKS && p.gamemode == 0 && !has_effect(p, EFFECT_SLOW_FALLING) {
            record_damage_cause(p, "fall", "");
            let raw = combat::fall_damage(eff_fall, p.feather_falling_level);
            fall_dmg = apply_damage(p, raw, false, true);
        }
        p.fall_distance = 0.0;
    }

    p.x = nx;
    p.y = ny;
    p.z = nz;
    p.on_ground = on_ground;
    return fall_dmg;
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
    return update_movement(p, nx, ny, nz, on_ground);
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
    for p in mgr.players {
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

fn is_straw_bed_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    return blocks::props(id).name == "minecraft:straw_bed";
}

fn is_bed_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    let name = blocks::props(id).name;
    return name == "minecraft:straw_bed" || ends_with(name, "_bed");
}

// Vanilla 26.3 bed / straw_bed sleep interaction:
// Always sets the player's respawn point; enters sleep when night/storm & alive & non-spectator,
// incrementing the Java 26.3 `times_slept_in_straw_bed` stat when sleeping in a straw_bed.
fn start_sleep(
    p:                 Player&,
    bed_x:             i32,
    bed_y:             i32,
    bed_z:             i32,
    block_id:          u16,
    is_night_or_storm: bool,
) -> bool {
    if !is_bed_block(block_id) { return false; }
    p.has_respawn_point = true;
    p.respawn_x = bed_x + 0.5;
    p.respawn_y = bed_y + 1.0;
    p.respawn_z = bed_z + 0.5;
    if !p.alive || p.gamemode == 3 || !is_night_or_storm {
        return false;
    }
    p.sleeping = true;
    p.sleep_ticks = 0;
    let is_straw = is_straw_bed_block(block_id);
    p.sleeping_in_straw_bed = is_straw;
    if is_straw {
        p.times_slept_in_straw_bed++;
    }
    return true;
}

fn wake_up(p: Player&) {
    p.sleeping = false;
    p.sleep_ticks = 0;
    p.sleeping_in_straw_bed = false;
}

fn respawn(p: Player&, sx: f64, sy: f64, sz: f64) {
    clear_effects(p);
    p.x = sx;
    p.y = sy;
    p.z = sz;
    p.health = p.max_health;
    p.alive = true;
    p.on_ground = true;
    p.sneaking = false;
    p.sprinting = false;
    p.swimming = false;
    p.sleeping = false;
    p.sleep_ticks = 0;
    p.sleeping_in_straw_bed = false;
    p.on_fire = false;
    p.breathing = true;
    p.air_supply = MAX_AIR_SUPPLY;
    p.fire_ticks = 0;
    p.lava_tick_cooldown = 0;
    p.void_tick_cooldown = 0;
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    p.invuln_ticks = 20;
    p.hurt_time = 0;
    p.attack_ticks = 20;
    p.hunger_state = hunger::HungerState {};
    p.last_damage_cause.clear();
    p.last_attacker.clear();
    p.pending_death_msg.clear();
    mark_server_teleport(p, sx, sy, sz, 1000000000);
}

fn respawn_at_spawn_or_bed(p: Player&, world_sx: f64, world_sy: f64, world_sz: f64) {
    if p.has_respawn_point {
        respawn(p, p.respawn_x, p.respawn_y, p.respawn_z);
    } else {
        respawn(p, world_sx, world_sy, world_sz);
    }
}

// Per-player environment tick: swimming AABB, air supply/drowning, fire/lava, and void damage.
// Mirrors internal/player/effects.go TickEnvironment + vanilla void damage.
fn tick_player_environment(p: Player&, w: world::World&) -> EnvTickOutcome {
    var out = EnvTickOutcome {};
    if !p.online || !p.alive || p.health <= 0.0 { return out; }

    // 0. Void damage (below y = -64, 4 HP every 10 ticks; even affects survival/adventure/creative except spectator).
    if p.y < VOID_DAMAGE_Y && p.gamemode != 3 {
        if p.void_tick_cooldown <= 0 {
            out.damage += 4.0;
            p.void_tick_cooldown = 10;
            out.died = apply_env_damage(p, 4.0, "void", true);
            out.meta_changed = true;
            if out.died { return out; }
        } else {
            p.void_tick_cooldown--;
        }
    } else {
        p.void_tick_cooldown = 0;
    }

    // Creative / Spectator do not drown or burn.
    if p.gamemode == 1 || p.gamemode == 3 {
        if p.air_supply != MAX_AIR_SUPPLY || !p.breathing || p.on_fire || p.fire_ticks != 0 {
            p.air_supply = MAX_AIR_SUPPLY;
            p.breathing = true;
            p.on_fire = false;
            p.fire_ticks = 0;
            p.lava_tick_cooldown = 0;
            out.meta_changed = true;
        }
        let want_swim = resolve_swim_state(w, p.x, p.y, p.z, p.sprinting, p.swimming);
        if p.swimming != want_swim {
            p.swimming = want_swim;
            out.meta_changed = true;
        }
        return out;
    }

    if p.air_supply == 0 && p.breathing {
        p.air_supply = MAX_AIR_SUPPLY;
    }

    let bx = floor(p.x) as i32;
    let bz = floor(p.z) as i32;
    let feet_y = floor(p.y) as i32;
    let body_y = floor(p.y + 0.4) as i32;
    let eye_offset = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    let eye_y = floor(p.y + eye_offset) as i32;

    let feet_id = world::get_block(w, bx, feet_y, bz);
    let body_id = world::get_block(w, bx, body_y, bz);
    let eye_id = world::get_block(w, bx, eye_y, bz);

    let in_water = blocks::is_water(feet_id) || blocks::is_water(body_id) || is_player_in_water(w, p.x, p.y, p.z);
    let eye_in_water = blocks::is_water(eye_id);
    let in_lava = blocks::is_lava(feet_id) || blocks::is_lava(body_id) || blocks::is_lava(eye_id);

    if in_water {
        p.fall_distance = 0.0;
    }

    // 1. Water swimming state transition
    let want_swim = resolve_swim_state(w, p.x, p.y, p.z, p.sprinting, p.swimming);
    if p.swimming != want_swim {
        p.swimming = want_swim;
        out.meta_changed = true;
    }

    var dmg:   f32      = 0.0;
    var cause: u8[..24] = "";

    // 2. Underwater air supply & drowning
    let can_breathe_underwater = has_effect(p, EFFECT_WATER_BREATHING)
        || has_effect(p, EFFECT_CONDUIT_POWER)
        || has_effect(p, EFFECT_BREATH_OF_THE_NAUTILUS);
    if eye_in_water && !can_breathe_underwater {
        if p.breathing {
            p.breathing = false;
            out.meta_changed = true;
        }
        p.air_supply--;
        if p.air_supply <= -20 {
            p.air_supply = 0;
            dmg += 2.0;
            copy_cause(cause, "drown");
            out.meta_changed = true;
        } else if p.air_supply >= 0 && (p.air_supply % 10) == 0 {
            out.meta_changed = true;
        }
    } else {
        if !p.breathing {
            p.breathing = true;
            out.meta_changed = true;
        }
        if p.air_supply < MAX_AIR_SUPPLY {
            p.air_supply += 4;
            if p.air_supply >= MAX_AIR_SUPPLY {
                p.air_supply = MAX_AIR_SUPPLY;
                out.meta_changed = true;
            } else if (p.air_supply % 12) == 0 {
                out.meta_changed = true;
            }
        }
    }

    // 3. Water extinguishes fire immediately
    if in_water || eye_in_water {
        if p.fire_ticks > 0 || p.on_fire {
            p.fire_ticks = 0;
            p.on_fire = false;
            out.meta_changed = true;
        }
    }

    // 4. Lava contact damage & fire ignition (4 HP per 10 ticks + 15s fire)
    let has_fire_res = has_effect(p, EFFECT_FIRE_RESISTANCE);
    if in_lava {
        if !has_fire_res {
            p.fire_ticks = 300;
            if !p.on_fire {
                p.on_fire = true;
                out.meta_changed = true;
            }
            if p.lava_tick_cooldown <= 0 {
                dmg += 4.0;
                copy_cause(cause, "lava");
                p.lava_tick_cooldown = 10;
            } else {
                p.lava_tick_cooldown--;
            }
        }
    } else {
        p.lava_tick_cooldown = 0;
    }

    // 5. Residual fire ticks (1 HP every 20 ticks outside lava)
    if p.fire_ticks > 0 {
        p.fire_ticks--;
        if !in_lava && (p.fire_ticks % 20) == 0 && !has_fire_res {
            dmg += 1.0;
            if cause.len == 0 { copy_cause(cause, "fire"); }
        }
        if p.fire_ticks == 0 && p.on_fire {
            p.on_fire = false;
            out.meta_changed = true;
        }
    }

    if dmg > 0.0 {
        let res_dmg = combat::after_resistance(dmg, resistance_level(p)) as f32;
        if res_dmg > 0.0 {
            out.damage += res_dmg;
            out.died = apply_env_damage(p, res_dmg, cause, false);
        }
    }
    return out;
}

fn tick_environment(mgr: Manager&, w: world::World&) -> i32 {
    var affected: i32 = 0;
    for &p in mgr.players {
        let res = tick_player_environment(p, w);
        if res.meta_changed || res.damage > 0.0 || res.died {
            affected++;
        }
    }
    return affected;
}

fn tick_all(mgr: Manager&, difficulty: i32) {
    for &p in mgr.players {
        if !p.online || !p.alive { continue; }
        if p.invuln_ticks > 0 { p.invuln_ticks--; }
        if p.hurt_time > 0 { p.hurt_time--; }
        if p.attack_ticks < 1000 { p.attack_ticks++; }
        if p.sleeping { p.sleep_ticks++; }

        var any_expired = false;
        for &eff in p.effects {
            if eff.duration_ticks <= 0 {
                any_expired = true;
                continue;
            }
            let shift = if eff.amplifier > 5 { 5 } else { eff.amplifier as i32 };
            if eff.effect_id == EFFECT_REGEN {
                var iv = 50 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.health < p.max_health {
                    p.health += 1.0;
                    if p.health > p.max_health { p.health = p.max_health; }
                }
            } else if eff.effect_id == EFFECT_POISON {
                var iv = 25 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.health > 1.0 {
                    p.health -= 1.0;
                    if p.health < 1.0 { p.health = 1.0; }
                }
            } else if eff.effect_id == EFFECT_WITHER {
                var iv = 40 >> shift;
                if iv < 1 { iv = 1; }
                if eff.duration_ticks % iv == 0 && p.gamemode != 1 && p.gamemode != 3 {
                    let _ = apply_env_damage(p, 1.0, "wither", false);
                }
            } else if eff.effect_id == EFFECT_HUNGER {
                if p.gamemode == 0 {
                    let lvl = (eff.amplifier as i32) + 1;
                    hunger::add_exhaustion(p.hunger_state, 0.005 * lvl);
                }
            } else if eff.effect_id == EFFECT_SATURATION {
                if p.gamemode == 0 {
                    let lvl = (eff.amplifier as i32) + 1;
                    hunger::eat(p.hunger_state, lvl, 2.0 * lvl);
                }
            }
            eff.duration_ticks--;
            if eff.duration_ticks <= 0 { any_expired = true; }
            if !p.alive { break; }
        }
        if any_expired {
            compact_expired_effects(p);
        }

        if p.alive && p.gamemode == 0 {
            if p.sprinting && p.hunger_state.food <= 6 {
                p.sprinting = false;
                p.swimming = false;
            }
            let hres = hunger::tick(p.hunger_state, p.health, p.max_health, difficulty);
            if hres.health_delta != 0.0 {
                if hres.health_delta < 0.0 {
                    record_damage_cause(p, "starve", "");
                }
                p.health += hres.health_delta;
                if p.health > p.max_health { p.health = p.max_health; }
                if p.health <= 0.0 {
                    finalize_player_death(p);
                }
            }
        }
    }
}
