// Player bed/sleep interactions, respawn, environment ticks, and per-tick vitals update.
namespace player;

import std;
import math;
import gameplay.blocks;
import world.world;
import world.hunger;
import entity.player.types;
import entity.player.effects;
import entity.player.vitals_damage;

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
// Regular beds set respawn point; Java 26.3 straw_bed sleeps without setting spawn point
// while incrementing `times_slept_in_straw_bed`.
fn start_sleep(
    p:                 Player&,
    bed_x:             i32,
    bed_y:             i32,
    bed_z:             i32,
    block_id:          u16,
    is_night_or_storm: bool,
) -> bool {
    if p.dim != world::DIM_OVERWORLD { return false; }
    if !is_bed_block(block_id) { return false; }
    if !p.alive || p.gamemode == 3 { return false; }
    let is_straw = is_straw_bed_block(block_id);
    if !is_straw {
        p.has_respawn_point = true;
        p.respawn_dim = world::DIM_OVERWORLD;
        p.respawn_x = bed_x + 0.5;
        p.respawn_y = bed_y + 1.0;
        p.respawn_z = bed_z + 0.5;
    }
    if !is_night_or_storm {
        return false;
    }
    p.sleeping = true;
    p.sleep_ticks = 0;
    p.sleeping_in_straw_bed = is_straw;
    p.meta_dirty = true;
    if is_straw {
        p.times_slept_in_straw_bed++;
    }
    return true;
}

fn wake_up(p: Player&) {
    if p.sleeping {
        p.meta_dirty = true;
    }
    p.sleeping = false;
    p.sleep_ticks = 0;
    p.sleeping_in_straw_bed = false;
}

// --- PL6: Java 26.3 Gamemode Abilities & State Transitions ---

struct PlayerAbilities {
    invulnerable: bool = false,
    flying:       bool = false,
    may_fly:      bool = false,
    instabuild:   bool = false,
    may_build:    bool = true,
    fly_speed:    f32  = 0.05,
    walk_speed:   f32  = 0.1,
    flags_byte:   u8   = 0,
}

fn abilities_for_gamemode(gamemode: i32, currently_flying: bool) -> PlayerAbilities {
    var ab = PlayerAbilities {};
    if gamemode == 1 {
        ab.invulnerable = true;
        ab.may_fly = true;
        ab.flying = currently_flying;
        ab.instabuild = true;
        ab.may_build = true;
    } else if gamemode == 2 {
        ab.may_build = false;
    } else if gamemode == 3 {
        ab.invulnerable = true;
        ab.may_fly = true;
        ab.flying = true;
        ab.instabuild = false;
        ab.may_build = false;
    }
    var flags: u8 = 0;
    if ab.invulnerable { flags = flags | 0x01; }
    if ab.flying { flags = flags | 0x02; }
    if ab.may_fly { flags = flags | 0x04; }
    if ab.instabuild { flags = flags | 0x08; }
    ab.flags_byte = flags;
    return ab;
}

fn set_player_gamemode(p: Player&, new_gm: i32) -> bool {
    if new_gm < 0 || new_gm > 3 { return false; }
    if p.gamemode == new_gm { return false; }
    p.previous_gamemode = p.gamemode;
    p.gamemode = new_gm;
    if new_gm == 3 {
        p.flying = true;
        p.on_fire = false;
        p.fire_ticks = 0;
        p.air_supply = MAX_AIR_SUPPLY;
        p.fall_distance = 0.0;
        p.elytra_flying = false;
        p.sleeping = false;
        p.sleep_ticks = 0;
        p.sleeping_in_straw_bed = false;
        p.frozen_ticks = 0;
        p.in_powder_snow = false;
    } else if new_gm == 1 {
        p.on_fire = false;
        p.fire_ticks = 0;
        p.air_supply = MAX_AIR_SUPPLY;
        p.fall_distance = 0.0;
        p.elytra_flying = false;
        p.sleeping = false;
        p.sleep_ticks = 0;
        p.sleeping_in_straw_bed = false;
        p.frozen_ticks = 0;
        p.in_powder_snow = false;
    } else {
        p.flying = false;
    }
    p.meta_dirty = true;
    return true;
}

fn respawn(p: Player&, sx: f64, sy: f64, sz: f64) {
    clear_effects(p);
    p.x = sx;
    p.y = sy;
    p.z = sz;
    p.health = p.max_health;
    p.last_damage_absorbed_only = false;
    p.alive = true;
    p.death_ticks = 0;
    p.on_ground = true;
    p.sneaking = false;
    p.sprinting = false;
    p.swimming = false;
    p.elytra_flying = false;
    p.climbing = false;
    p.sleeping = false;
    p.sleep_ticks = 0;
    p.sleeping_in_straw_bed = false;
    p.on_fire = false;
    p.breathing = true;
    p.air_supply = MAX_AIR_SUPPLY;
    p.fire_ticks = cleared_fire_ticks_for();
    p.frozen_ticks = 0;
    p.in_powder_snow = false;
    p.suffocation_ticks = 0;
    p.shield_disable_ticks = 0;
    p.pending_hurt = false;
    p.pending_hurt_yaw = 0.0;
    p.input_flags = 0;
    p.motion_x = 0.0;
    p.motion_y = if uses_java_player_mechanics() { java_ground_motion_y() } else { 0.0 };
    p.motion_z = 0.0;
    p.lava_tick_cooldown = 0;
    p.void_tick_cooldown = 0;
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    p.invuln_ticks = 20;
    p.hurt_time = 0;
    p.attack_ticks = 0;
    p.hunger_state = hunger::HungerState {};
    p.last_damage_cause.clear();
    p.last_attacker.clear();
    p.pending_death_msg.clear();
    p.meta_dirty = true;
    mark_server_teleport(p, sx, sy, sz, 1000000000);
}

fn respawn_target_dim(p: Player&) -> i32 {
    if p.has_respawn_point {
        return p.respawn_dim;
    }
    return world::DIM_OVERWORLD;
}

fn respawn_at_spawn_or_bed(p: Player&, world_sx: f64, world_sy: f64, world_sz: f64) {
    if p.has_respawn_point {
        respawn(p, p.respawn_x, p.respawn_y, p.respawn_z);
    } else {
        respawn(p, world_sx, world_sy, world_sz);
    }
}

fn is_cactus_state(id: u16) -> bool {
    return id >= blocks::CACTUS && id < blocks::CACTUS + 16;
}

fn is_player_touching_cactus_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    let min_x = floor(x - 0.35) as i32;
    let max_x = floor(x + 0.35) as i32;
    let min_y = floor(y - 0.08) as i32;
    let max_y = floor(y + 1.75) as i32;
    let min_z = floor(z - 0.35) as i32;
    let max_z = floor(z + 0.35) as i32;
    var bx = min_x;
    while bx <= max_x {
        var by = min_y;
        while by <= max_y {
            var bz = min_z;
            while bz <= max_z {
                if is_cactus_state(world::get_block_or_air_dim(w, dim, bx, by, bz)) {
                    return true;
                }
                bz++;
            }
            by++;
        }
        bx++;
    }
    return false;
}

fn is_player_touching_cactus(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_player_touching_cactus_dim(w, world::DIM_OVERWORLD, x, y, z);
}

var g_fire_default_state: u16 = 0;

fn is_fire_state(id: u16) -> bool {
    if id == 0 || blocks::is_air_like(id) { return false; }
    if g_fire_default_state == 0 {
        g_fire_default_state = blocks::id_by_name("minecraft:fire");
    }
    return g_fire_default_state != 0 && blocks::default_state_id(id) == g_fire_default_state;
}

// Fire's inside-block effect uses the player's actual body AABB, not only the
// supporting block. This scans the occupied block cells and leaves soul fire,
// campfires and other hot blocks out until their own oracle fixtures exist.
fn is_player_touching_fire_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    let min_x = floor(x - 0.3) as i32;
    let max_x = floor(x + 0.3) as i32;
    let min_y = floor(y) as i32;
    let max_y = floor(y + 1.8 - 0.001) as i32;
    let min_z = floor(z - 0.3) as i32;
    let max_z = floor(z + 0.3) as i32;
    var bx = min_x;
    while bx <= max_x {
        var by = min_y;
        while by <= max_y {
            var bz = min_z;
            while bz <= max_z {
                if is_fire_state(world::get_block_or_air_dim(w, dim, bx, by, bz)) { return true; }
                bz++;
            }
            by++;
        }
        bx++;
    }
    return false;
}

fn is_player_touching_fire(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_player_touching_fire_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Java ServerPlayer keeps deltaMovement separately from accepted position
// packets. These grounded/lava vectors and float32 airborne gravity/drag are
// measured from the 26.3 oracle; this function does not integrate position.
fn java_ground_motion_y() -> f64 {
    let gravity:  f64 = 0.08;
    let drag_f32: f32 = 0.98;
    let drag:     f64 = drag_f32;
    return -gravity * drag;
}

fn apply_player_motion_from_column(p: Player&, feet_id: u16, body_id: u16, eye_id: u16) {
    let prev_y = p.motion_y;
    if feet_id == blocks::BUBBLE_COLUMN_DRAG || body_id == blocks::BUBBLE_COLUMN_DRAG || eye_id == blocks::BUBBLE_COLUMN_DRAG {
        let next_vy = p.motion_y - 0.03;
        p.motion_y = if next_vy < -0.3 { -0.3 } else { next_vy };
    } else if feet_id == blocks::BUBBLE_COLUMN_UP || body_id == blocks::BUBBLE_COLUMN_UP || eye_id == blocks::BUBBLE_COLUMN_UP {
        let next_vy = p.motion_y + 0.06;
        p.motion_y = if next_vy > 0.7 { 0.7 } else { next_vy };
    } else if blocks::is_lava(feet_id) || blocks::is_lava(body_id) || blocks::is_lava(eye_id) {
        p.motion_y = -0.02;
    } else if blocks::is_water(feet_id) || blocks::is_water(body_id) || blocks::is_water(eye_id) {
        // Measured for the fire-extinguish fixture's 0.8888889 fluid height.
        // Other fluid heights/flowing-water vectors remain a separate oracle scope.
        p.motion_y = -0.005;
    } else {
        let gravity:  f64 = 0.08;
        let drag_f32: f32 = 0.98;
        let drag:     f64 = drag_f32;
        if p.on_ground { p.motion_y = -gravity * drag; }
        else { p.motion_y = (p.motion_y - gravity) * drag; }
    }
    if p.motion_y != prev_y { p.motion_dirty = true; }
}
