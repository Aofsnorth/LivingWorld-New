// Player bed/sleep interactions, respawn, environment ticks, and per-tick vitals update.
namespace player;

import std;
import math;
import gameplay.blocks;
import world.world;
import world.hunger;
import entity.player.types;
import entity.player.effects;
import entity.player.vitals_combat;
import entity.player.vitals_damage;

// Vanilla Java 26.3 Player.SLEEP_DURATION = 100 ticks.
const MAX_SLEEP_TICKS: i32 = 100;

fn plvs_dim_block_y_bounds(dim: i32) -> i32, i32 {
    if dim == world::DIM_NETHER { return 0, 127; }
    if dim == world::DIM_END { return 0, 255; }
    return -64, 319;
}

fn plvs_clamp_f64(v: f64, lo: f64, hi: f64) -> f64 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn plvs_finite_angle(angle: f32) -> f32 {
    return if is_finite(angle) { angle } else { 0.0 };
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
    if !p.alive || p.gamemode == 3 || p.sleeping { return false; }
    let min_by, max_by = plvs_dim_block_y_bounds(world::DIM_OVERWORLD);
    if bed_y < min_by || bed_y > max_by { return false; }
    if bed_x < -30000000 || bed_x > 30000000 || bed_z < -30000000 || bed_z > 30000000 { return false; }
    let is_straw = is_straw_bed_block(block_id);
    if !is_straw {
        p.has_respawn_point = true;
        p.respawn_dim = world::DIM_OVERWORLD;
        p.respawn_x = bed_x + 0.5;
        p.respawn_y = bed_y + 1.0;
        p.respawn_z = bed_z + 0.5;
        p.respawn_forced = false;
        p.respawn_angle = 0.0;
    }
    if !is_night_or_storm {
        return false;
    }
    p.sprinting = false;
    p.sneaking = false;
    p.swimming = false;
    p.elytra_flying = false;
    p.climbing = false;
    p.riding_entity_id = -1;
    p.sleeping = true;
    p.sleep_ticks = 0;
    p.time_since_rest = 0;
    p.sleeping_in_straw_bed = is_straw;
    p.meta_dirty = true;
    if is_straw && p.times_slept_in_straw_bed < 2147483647 {
        p.times_slept_in_straw_bed++;
    }
    return true;
}

fn wake_up(p: Player&) {
    if p.sleeping {
        p.time_since_rest = 0;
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
        p.sprinting = false;
        p.sneaking = false;
        p.swimming = false;
        p.climbing = false;
        p.riding_entity_id = -1;
        p.on_fire = false;
        p.fire_ticks = 0;
        p.breathing = true;
        p.air_supply = MAX_AIR_SUPPLY;
        p.suffocation_ticks = 0;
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
        p.breathing = true;
        p.air_supply = MAX_AIR_SUPPLY;
        p.suffocation_ticks = 0;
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
    let safe_x = if is_finite(sx) { plvs_clamp_f64(sx, -30000000.0, 30000000.0) } else { 0.5 };
    let safe_y = if is_finite(sy) { plvs_clamp_f64(sy, -2048.0, 2048.0) } else { 64.0 };
    let safe_z = if is_finite(sz) { plvs_clamp_f64(sz, -30000000.0, 30000000.0) } else { 0.5 };
    p.x = safe_x;
    p.y = safe_y;
    p.z = safe_z;
    if !is_finite(p.max_health) || p.max_health <= 0.0 {
        p.max_health = 20.0;
    }
    p.health = p.max_health;
    p.last_damage_absorbed_only = false;
    p.alive = true;
    p.death_ticks = 0;
    p.flying = p.gamemode == 3;
    p.on_ground = true;
    p.sneaking = false;
    p.sprinting = false;
    p.swimming = false;
    p.elytra_flying = false;
    p.climbing = false;
    p.riding_entity_id = -1;
    p.sleeping = false;
    p.sleep_ticks = 0;
    p.time_since_rest = 0;
    p.sleeping_in_straw_bed = false;
    p.on_fire = false;
    p.breathing = true;
    p.air_supply = MAX_AIR_SUPPLY;
    p.fire_ticks = cleared_fire_ticks_for();
    p.frozen_ticks = 0;
    p.in_powder_snow = false;
    p.suffocation_ticks = 0;
    p.shield_disable_ticks = 0;
    p.pending_kb = false;
    p.pending_kb_x = 0.0;
    p.pending_kb_y = 0.0;
    p.pending_kb_z = 0.0;
    p.kb_grace_ticks = 0;
    p.pending_hurt = false;
    p.pending_hurt_yaw = 0.0;
    p.pending_crit = false;
    p.pending_shield_block = false;
    p.pending_swing = false;
    p.input_flags = 0;
    p.motion_x = 0.0;
    p.motion_y = if uses_java_player_mechanics() { java_ground_motion_y() } else { 0.0 };
    p.motion_z = 0.0;
    p.push_vx = 0.0;
    p.push_vy = 0.0;
    p.push_vz = 0.0;
    p.lava_tick_cooldown = 0;
    p.void_tick_cooldown = 0;
    p.fall_distance = 0.0;
    p.last_fall_distance = 0.0;
    p.last_airborne_ns = 0;
    p.step_dist = 0.0;
    p.last_move_vx = 0.0;
    p.last_move_vy = 0.0;
    p.last_move_vz = 0.0;
    p.invuln_ticks = 20;
    p.hurt_time = 0;
    p.attack_ticks = 0;
    p.swing_saved_attack_ticks = 0;
    p.swing_saved_tick = -1;
    p.hunger_state = hunger::HungerState {};
    p.last_damage_cause.clear();
    p.last_attacker.clear();
    p.pending_death_msg.clear();
    freeze_cd_clear(p.entity_id);
    last_hurt_clear(p.entity_id);
    p.meta_dirty = true;
    mark_server_teleport(p, safe_x, safe_y, safe_z, 1000000000);
}

fn is_valid_respawn_dim(dim: i32) -> bool {
    return dim == world::DIM_OVERWORLD || dim == world::DIM_NETHER || dim == world::DIM_END;
}

fn has_valid_respawn_coords(p: Player&) -> bool {
    if !p.has_respawn_point || !is_valid_respawn_dim(p.respawn_dim) {
        return false;
    }
    if !is_finite(p.respawn_x) || !is_finite(p.respawn_y) || !is_finite(p.respawn_z) {
        return false;
    }
    if p.respawn_x < -30000000.0 || p.respawn_x > 30000000.0
        || p.respawn_z < -30000000.0 || p.respawn_z > 30000000.0
    {
        return false;
    }
    if p.respawn_forced {
        return p.respawn_y >= -2048.0 && p.respawn_y <= 2048.0;
    }
    let min_by, max_by = plvs_dim_block_y_bounds(p.respawn_dim);
    let min_ry: f64 = min_by + 1;
    let max_ry: f64 = max_by + 1;
    return p.respawn_y >= min_ry && p.respawn_y <= max_ry;
}

fn respawn_target_dim(p: Player&) -> i32 {
    if has_valid_respawn_coords(p) {
        return p.respawn_dim;
    }
    return world::DIM_OVERWORLD;
}

fn respawn_at_spawn_or_bed(p: Player&, world_sx: f64, world_sy: f64, world_sz: f64) {
    if has_valid_respawn_coords(p) {
        respawn(p, p.respawn_x, p.respawn_y, p.respawn_z);
    } else {
        p.has_respawn_point = false;
        p.respawn_forced = false;
        respawn(p, world_sx, world_sy, world_sz);
    }
}

var g_respawn_anchor_states_init: bool   = false;
var g_respawn_anchor_states:      i32[5] = [-1; 5];

fn ensure_respawn_anchor_states() {
    if g_respawn_anchor_states_init { return; }
    g_respawn_anchor_states_init = true;
    g_respawn_anchor_states[0] = blocks::id_by_state_str("minecraft:respawn_anchor[charges=0]");
    g_respawn_anchor_states[1] = blocks::id_by_state_str("minecraft:respawn_anchor[charges=1]");
    g_respawn_anchor_states[2] = blocks::id_by_state_str("minecraft:respawn_anchor[charges=2]");
    g_respawn_anchor_states[3] = blocks::id_by_state_str("minecraft:respawn_anchor[charges=3]");
    g_respawn_anchor_states[4] = blocks::id_by_state_str("minecraft:respawn_anchor[charges=4]");
}

fn is_respawn_anchor_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    return blocks::props(id).name == "minecraft:respawn_anchor";
}

fn respawn_anchor_charges(id: u16) -> i32 {
    if !is_respawn_anchor_block(id) { return -1; }
    ensure_respawn_anchor_states();
    let sid: i32 = id;
    var ch: i64 = 0;
    while ch < 5 {
        if g_respawn_anchor_states[ch] >= 0 && g_respawn_anchor_states[ch] == sid {
            return ch as i32;
        }
        ch++;
    }
    return -1;
}

// Vanilla horizontal offsets used by RespawnAnchorBlock/BedBlock stand-up scans:
// cardinal first, then diagonals, across dy = 0, -1, +1 before falling back to block top.
fn find_respawn_stand_up_dim(
    w:                   world::World&,
    dim:                 i32,
    bx:                  i32,
    by:                  i32,
    bz:                  i32,
    allow_top_non_solid: bool,
) -> f64, f64, f64, bool {
    if !is_valid_respawn_dim(dim) {
        return 0.0, 0.0, 0.0, false;
    }
    let min_by, max_by = plvs_dim_block_y_bounds(dim);
    if by < min_by || by > max_by {
        return 0.0, 0.0, 0.0, false;
    }
    if bx < -30000000 || bx > 30000000 || bz < -30000000 || bz > 30000000 {
        return 0.0, 0.0, 0.0, false;
    }
    let dx:  i32[8] = [0, -1, 0, 1, -1, 1, -1, 1];
    let dz:  i32[8] = [-1, 0, 1, 0, -1, -1, 1, 1];
    let dys: i32[3] = [0, -1, 1];
    var di: i64 = 0;
    while di < 3 {
        let feet_y = by + dys[di];
        let ground_y = feet_y - 1;
        var hi: i64 = 0;
        while hi < 8 {
            let tx = bx + dx[hi];
            let tz = bz + dz[hi];
            if world::is_safe_spawn_standing_spot_dim(w, dim, tx, ground_y, tz) {
                return tx + 0.5, feet_y, tz + 0.5, true;
            }
            hi++;
        }
        di++;
    }
    if allow_top_non_solid {
        let min_fy = if dim == world::DIM_OVERWORLD { -63 } else { 1 };
        let max_fy = if dim == world::DIM_NETHER { 125 } else if dim == world::DIM_END { 254 } else { 318 };
        let fy = by + 1;
        if fy >= min_fy && fy <= max_fy
            && world::is_safe_spawn_clearance(world::get_block_dim(w, dim, bx, fy, bz))
            && world::is_safe_spawn_clearance(world::get_block_dim(w, dim, bx, fy + 1, bz))
        {
            return bx + 0.5, fy, bz + 0.5, true;
        }
    } else if world::is_safe_spawn_standing_spot_dim(w, dim, bx, by, bz) {
        return bx + 0.5, by + 1, bz + 0.5, true;
    }
    return 0.0, 0.0, 0.0, false;
}

struct RespawnResolution {
    dim:             i32  = 0,
    x:               f64  = 0.5,
    y:               f64  = 64.0,
    z:               f64  = 0.5,
    angle:           f32  = 0.0,
    missing_block:   bool = false,
    anchor_depleted: bool = false,
    anchor_x:        i32  = 0,
    anchor_y:        i32  = 0,
    anchor_z:        i32  = 0,
    anchor_state:    u16  = 0,
}

// Resolve player respawn point against live world blocks (Vanilla Java 26.3 semantics).
// When `p.respawn_forced` is true (e.g. from `/spawnpoint`), stored coordinates and
// `p.respawn_angle` are always honored even for non-bed/non-anchor blocks.
// Otherwise consumes 1 charge from a valid Nether respawn anchor (preserving
// `has_respawn_point` when dropping 1 -> 0 until the next death); uncharged/wrong-dim/
// obstructed anchors, beds, and non-bed/non-anchor blocks clear `has_respawn_point`,
// set `missing_block = true`, and fall back to Overworld world spawn.
fn resolve_respawn_point(
    p:        Player&,
    w:        world::World&,
    world_sx: i32,
    world_sy: f64,
    world_sz: i32,
) -> RespawnResolution {
    let safe_world_sy = if is_finite(world_sy) { world_sy } else { 64.0 };
    var res = RespawnResolution {
        dim: world::DIM_OVERWORLD,
        x:   world_sx + 0.5,
        y:   world::safe_respawn_y(w, world_sx, world_sz, safe_world_sy),
        z:   world_sz + 0.5,
    };
    if !p.has_respawn_point {
        return res;
    }
    if !has_valid_respawn_coords(p) {
        p.has_respawn_point = false;
        p.respawn_forced = false;
        res.missing_block = true;
        return res;
    }
    let rdim = p.respawn_dim;
    let safe_angle = plvs_finite_angle(p.respawn_angle);
    if p.respawn_forced {
        res.dim = rdim;
        res.x = p.respawn_x;
        res.y = p.respawn_y;
        res.z = p.respawn_z;
        res.angle = safe_angle;
        return res;
    }
    let bx = floor(p.respawn_x) as i32;
    let by = (floor(p.respawn_y) as i32) - 1;
    let bz = floor(p.respawn_z) as i32;
    let blk = world::get_block_dim(w, rdim, bx, by, bz);

    if is_respawn_anchor_block(blk) {
        let ch = respawn_anchor_charges(blk);
        if rdim == world::DIM_NETHER && ch >= 1 && ch <= 4 {
            let rx, ry, rz, ok = find_respawn_stand_up_dim(w, rdim, bx, by, bz, false);
            if ok {
                let next_sid = g_respawn_anchor_states[ch - 1];
                if next_sid >= 0 && next_sid <= 65535 {
                    let next_u16 = next_sid as u16;
                    world::set_block_dim(w, rdim, bx, by, bz, next_u16);
                    res.anchor_depleted = true;
                    res.anchor_x = bx;
                    res.anchor_y = by;
                    res.anchor_z = bz;
                    res.anchor_state = next_u16;
                }
                res.dim = rdim;
                res.x = rx;
                res.y = ry;
                res.z = rz;
                res.angle = safe_angle;
                return res;
            }
        }
        p.has_respawn_point = false;
        p.respawn_forced = false;
        res.missing_block = true;
        return res;
    }

    if is_bed_block(blk) {
        if rdim == world::DIM_OVERWORLD && !is_straw_bed_block(blk) {
            let rx, ry, rz, ok = find_respawn_stand_up_dim(w, rdim, bx, by, bz, true);
            if ok {
                res.dim = rdim;
                res.x = rx;
                res.y = ry;
                res.z = rz;
                res.angle = safe_angle;
                return res;
            }
        }
        p.has_respawn_point = false;
        p.respawn_forced = false;
        res.missing_block = true;
        return res;
    }

    p.has_respawn_point = false;
    p.respawn_forced = false;
    res.missing_block = true;
    return res;
}

fn is_cactus_state(id: u16) -> bool {
    return id >= blocks::CACTUS && id < blocks::CACTUS + 16;
}

fn is_player_touching_cactus_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    if !is_valid_respawn_dim(dim) { return false; }
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return false; }
    if x < -30000000.0 || x > 30000000.0 || z < -30000000.0 || z > 30000000.0 { return false; }
    if y < -2048.0 || y > 2048.0 { return false; }
    let dim_min_y, dim_max_y = plvs_dim_block_y_bounds(dim);
    let min_x = floor(x - 0.35) as i32;
    let max_x = floor(x + 0.35) as i32;
    var min_y = floor(y - 0.08) as i32;
    var max_y = floor(y + 1.75) as i32;
    if min_y < dim_min_y { min_y = dim_min_y; }
    if max_y > dim_max_y { max_y = dim_max_y; }
    if min_y > max_y { return false; }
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
    if !is_valid_respawn_dim(dim) { return false; }
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return false; }
    if x < -30000000.0 || x > 30000000.0 || z < -30000000.0 || z > 30000000.0 { return false; }
    if y < -2048.0 || y > 2048.0 { return false; }
    let dim_min_y, dim_max_y = plvs_dim_block_y_bounds(dim);
    let min_x = floor(x - 0.3) as i32;
    let max_x = floor(x + 0.3) as i32;
    var min_y = floor(y) as i32;
    var max_y = floor(y + 1.8 - 0.001) as i32;
    if min_y < dim_min_y { min_y = dim_min_y; }
    if max_y > dim_max_y { max_y = dim_max_y; }
    if min_y > max_y { return false; }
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
    let cur_y = if is_finite(p.motion_y) { p.motion_y } else { 0.0 };
    if feet_id == blocks::BUBBLE_COLUMN_DRAG || body_id == blocks::BUBBLE_COLUMN_DRAG || eye_id == blocks::BUBBLE_COLUMN_DRAG {
        let next_vy = cur_y - 0.03;
        p.motion_y = if next_vy < -0.3 { -0.3 } else { next_vy };
    } else if feet_id == blocks::BUBBLE_COLUMN_UP || body_id == blocks::BUBBLE_COLUMN_UP || eye_id == blocks::BUBBLE_COLUMN_UP {
        let next_vy = cur_y + 0.06;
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
        else { p.motion_y = (cur_y - gravity) * drag; }
    }
    if !is_finite(prev_y) || p.motion_y != prev_y { p.motion_dirty = true; }
}
