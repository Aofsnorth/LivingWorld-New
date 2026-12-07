// Mob movement, rotation, LOS, gravity, sunburn/water/despawn systems, A* navigation, and wander.
namespace mob;

import std;
import math;
import gameplay.blocks;
import gameplay.combat;
import world.world;
import world.chunk;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.lifecycle;

// --- Rotation, Line-of-Sight & Collision Primitives (mirrors ai/movement/movement.go) ---

const COORD_I32_MIN_F64:     f64 = -2147483648.0;
const COORD_I32_MAX_F64:     f64 = 2147483647.0;
const COORD_I32_MIN:         i32 = -2147483647 - 1;
const COORD_I32_MAX:         i32 = 2147483647;
const MAX_FALL_SWEEP_BLOCKS: i64 = 256;
const DIM_OVERWORLD_MIN_Y:   f64 = -64.0;
const DIM_OVERWORLD_MAX_Y:   f64 = 319.0;
const DIM_NETHER_MIN_Y:      f64 = 0.0;
const DIM_NETHER_ROOF_Y:     f64 = 127.0;
const DIM_END_MIN_Y:         f64 = 0.0;
const DIM_END_MAX_Y:         f64 = 255.0;

fn clamp_floor_i32(v: f64) -> i32 {
    if !is_finite(v) { return 0; }
    let fv = floor(v);
    if fv >= COORD_I32_MAX_F64 { return COORD_I32_MAX; }
    if fv <= COORD_I32_MIN_F64 { return COORD_I32_MIN; }
    return fv as i32;
}

fn mob_dim_min_y(dim: i32) -> f64 {
    if dim == world::DIM_NETHER { return DIM_NETHER_MIN_Y; }
    if dim == world::DIM_END { return DIM_END_MIN_Y; }
    return DIM_OVERWORLD_MIN_Y;
}

fn mob_dim_max_y(dim: i32) -> f64 {
    if dim == world::DIM_NETHER { return DIM_NETHER_ROOF_Y; }
    if dim == world::DIM_END { return DIM_END_MAX_Y; }
    return DIM_OVERWORLD_MAX_Y;
}

fn mob_hitbox_height(m: MobEntity&, def: MobDef) -> f64 {
    let base: f64 = if is_finite(def.height) && def.height > 0.0 { def.height } else { 1.0 };
    return if m.baby { base * 0.5 } else { base };
}

fn mob_fly_max_y(m: MobEntity&, def: MobDef) -> f64 {
    let h = mob_hitbox_height(m, def);
    let top = mob_dim_max_y(m.dim);
    let cap = if m.dim == world::DIM_NETHER { top - h - 0.5 } else { top - h };
    let lo = mob_dim_min_y(m.dim);
    return if cap > lo { cap } else { lo };
}

fn wrap_degrees(d: f64) -> f64 {
    if !is_finite(d) { return 0.0; }
    var a = d - floor((d + 180.0) / 360.0) * 360.0;
    if !is_finite(a) { return 0.0; }
    if a <= -180.0 { a += 360.0; }
    else if a > 180.0 { a -= 360.0; }
    return a;
}

fn approach_angle(cur: f64, target: f64, max_step: f64) -> f64 {
    if !is_finite(cur) || !is_finite(target) || !is_finite(max_step) { return 0.0; }
    var d = wrap_degrees(target - cur);
    if d > max_step { d = max_step; }
    else if d < -max_step { d = -max_step; }
    return wrap_degrees(cur + d);
}

fn clamp_head_to_body(m: MobEntity&) {
    var diff = wrap_degrees((m.head_yaw as f64) - m.yaw);
    if diff > MAX_HEAD_BODY_YAW { diff = MAX_HEAD_BODY_YAW; }
    else if diff < -MAX_HEAD_BODY_YAW { diff = -MAX_HEAD_BODY_YAW; }
    m.head_yaw = wrap_degrees(m.yaw + diff) as f32;
}

fn set_body_yaw(m: MobEntity&, yaw: f64) {
    m.yaw = wrap_degrees(yaw) as f32;
    clamp_head_to_body(m);
}

fn look_at(m: MobEntity&, def: MobDef, tx: f64, ty: f64, tz: f64, turn_body: bool) {
    let dx = tx - m.x;
    let dz = tz - m.z;
    let yaw = atan2(-dx, dz) * RAD_TO_DEG;
    let dy = ty - (m.y + mob_eye_height(m, def));
    let pitch = -atan2(dy, sqrt(dx * dx + dz * dz)) * RAD_TO_DEG;
    m.head_yaw = approach_angle(m.head_yaw, yaw, MAX_HEAD_YAW_TURN) as f32;
    m.head_pitch = approach_angle(m.head_pitch, pitch, MAX_HEAD_PITCH_TURN) as f32;
    if turn_body {
        set_body_yaw(m, m.head_yaw);
    } else {
        clamp_head_to_body(m);
    }
}

// Single-chunk fast-path block lookup for mob physics & AABB scans (VP-PF06 §4.1-4.2).
// Reads directly from `w.chunks[cached_cidx]` when `(bx, bz)` stays in `(cached_cx, cached_cz)`
// and falls back to `world::get_block_dim` on chunk boundaries or unloaded chunks.
fn mob_get_block_fast(
    w:           world::World&,
    dim:         i32,
    cached_cx:   i32,
    cached_cz:   i32,
    cached_cidx: i64,
    bx:          i32,
    by:          i32,
    bz:          i32,
) -> u16 {
    if by < chunk::dim_min_y(dim) || by > chunk::dim_max_y(dim) {
        return blocks::AIR;
    }
    if cached_cidx >= 0 && cached_cidx < w.chunks.len && w.chunks[cached_cidx].dim == dim {
        let cx = world::floor_div16(bx);
        let cz = world::floor_div16(bz);
        if cx == cached_cx && cz == cached_cz {
            return chunk::get_block(w.chunks[cached_cidx], bx - cx * 16, by, bz - cz * 16);
        }
    }
    return world::get_block_dim(w, dim, bx, by, bz);
}

fn solid_at_footprint_dim(w: world::World&, dim: i32, x: f64, by: i32, z: f64, half_w: f64) -> bool {
    if !is_finite(x) || !is_finite(z) || !is_finite(half_w) || half_w < 0.0 { return false; }
    let hw = if half_w > 16.0 { 16.0 } else { half_w };
    let min_x = clamp_floor_i32(x - hw);
    let max_x = clamp_floor_i32(x + hw);
    let min_z = clamp_floor_i32(z - hw);
    let max_z = clamp_floor_i32(z + hw);
    let cached_cx = world::floor_div16(min_x);
    let cached_cz = world::floor_div16(min_z);
    let cached_cidx = world::find_chunk_dim(w, dim, cached_cx, cached_cz);
    var bx = min_x;
    while bx <= max_x {
        var bz = min_z;
        while bz <= max_z {
            if blocks::is_solid(mob_get_block_fast(w, dim, cached_cx, cached_cz, cached_cidx, bx, by, bz)) {
                return true;
            }
            if bz == max_z { break; }
            bz++;
        }
        if bx == max_x { break; }
        bx++;
    }
    return false;
}

fn solid_at_footprint(w: world::World&, x: f64, by: i32, z: f64, half_w: f64) -> bool {
    return solid_at_footprint_dim(w, world::DIM_OVERWORLD, x, by, z, half_w);
}

fn has_line_of_sight_dim(w: world::World&, dim: i32, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64) -> bool {
    if !is_finite(x0) || !is_finite(y0) || !is_finite(z0)
        || !is_finite(x1) || !is_finite(y1) || !is_finite(z1) {
        return false;
    }
    let dx = x1 - x0;
    let dy = y1 - y0;
    let dz = z1 - z0;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    if !is_finite(dist) { return false; }
    if dist < 0.001 { return true; }
    let raw_steps = ceil(dist * 2.0);
    let steps: i32 = if !is_finite(raw_steps) || raw_steps > 200.0 { 200 } else { raw_steps as i32 };
    if steps <= 0 { return true; }
    var has_prev = false;
    var prev_bx:     i32 = 0;
    var prev_by:     i32 = 0;
    var prev_bz:     i32 = 0;
    var cached_cx:   i32 = 0;
    var cached_cz:   i32 = 0;
    var cached_cidx: i64 = -1;
    for i in 1..steps + 1 {
        let t = (i as f64) / steps;
        let bx = clamp_floor_i32(x0 + dx * t);
        let by = clamp_floor_i32(y0 + dy * t);
        let bz = clamp_floor_i32(z0 + dz * t);
        if has_prev && bx == prev_bx && by == prev_by && bz == prev_bz {
            continue;
        }
        has_prev = true;
        prev_bx = bx;
        prev_by = by;
        prev_bz = bz;
        let cx = world::floor_div16(bx);
        let cz = world::floor_div16(bz);
        if cached_cidx < 0 || cx != cached_cx || cz != cached_cz {
            cached_cx = cx;
            cached_cz = cz;
            cached_cidx = world::find_chunk_dim(w, dim, cx, cz);
        }
        if blocks::is_solid(mob_get_block_fast(w, dim, cached_cx, cached_cz, cached_cidx, bx, by, bz)) {
            return false;
        }
    }
    return true;
}

fn has_line_of_sight(w: world::World&, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64) -> bool {
    return has_line_of_sight_dim(w, world::DIM_OVERWORLD, x0, y0, z0, x1, y1, z1);
}

fn jump_mob(m: MobEntity&) {
    if m.on_ground && m.jump_cooldown == 0 {
        m.vy = 0.42;
        m.on_ground = false;
        m.jump_cooldown = 6;
    }
}

// --- Always-On Systems (mirrors internal/mobs/ai/systems/systems.go) ---

fn knockback_system(m: MobEntity&, w: world::World&) {
    if !is_finite(m.kb_vx) { m.kb_vx = 0.0; }
    if !is_finite(m.kb_vy) { m.kb_vy = 0.0; }
    if !is_finite(m.kb_vz) { m.kb_vz = 0.0; }
    if m.kb_vy != 0.0 {
        if m.on_ground {
            let next_vy = m.vy * 0.5 + m.kb_vy;
            m.vy = if next_vy < 0.4 { next_vy } else { 0.4 };
            m.on_ground = false;
        } else {
            let next_vy = m.vy + m.kb_vy * 0.5;
            m.vy = if next_vy < 0.4 { next_vy } else { 0.4 };
        }
        m.kb_vy = 0.0;
    }
    if abs(m.kb_vx) > 0.005 || abs(m.kb_vz) > 0.005 {
        let nx = m.x + m.kb_vx * 0.45;
        let nz = m.z + m.kb_vz * 0.45;
        let fy = clamp_floor_i32(m.y);
        if !solid_at_footprint_dim(w, m.dim, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint_dim(w, m.dim, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
            m.x = nx;
        } else {
            m.kb_vx = 0.0;
        }
        if !solid_at_footprint_dim(w, m.dim, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint_dim(w, m.dim, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
            m.z = nz;
        } else {
            m.kb_vz = 0.0;
        }
        m.kb_vx *= 0.55;
        m.kb_vz *= 0.55;
        m.vx = m.kb_vx;
        m.vz = m.kb_vz;
        if abs(m.kb_vx) <= 0.005 { m.kb_vx = 0.0; m.vx = 0.0; }
        if abs(m.kb_vz) <= 0.005 { m.kb_vz = 0.0; m.vz = 0.0; }
    } else {
        m.vx = 0.0;
        m.vz = 0.0;
    }
}

fn is_fall_immune(def: MobDef) -> bool {
    return def.movement_mode == MOVE_FLY
        || def.movement_mode == MOVE_HOVER
        || def.species_id == MOB_CHICKEN
        || def.species_id == MOB_IRON_GOLEM
        || def.species_id == MOB_MAGMA_CUBE;
}

fn finish_mob_landing(s: Store&, idx: i64, def: MobDef, w: world::World&, land_y: f64, prev_y: f64) -> bool {
    if idx < 0 || idx >= s.mobs.len { return false; }
    if prev_y > land_y {
        s.mobs[idx].fall_distance += prev_y - land_y;
    }
    s.mobs[idx].y = land_y;
    s.mobs[idx].vy = 0.0;
    s.mobs[idx].on_ground = true;

    let fall_dist = s.mobs[idx].fall_distance;
    s.mobs[idx].fall_distance = 0.0;
    if is_fall_immune(def) || fall_dist <= combat::FALL_SAFE_BLOCKS {
        return false;
    }
    if !is_finite(s.mobs[idx].x) || !is_finite(land_y) || !is_finite(s.mobs[idx].z) {
        return false;
    }
    let lx = clamp_floor_i32(s.mobs[idx].x);
    let ly = clamp_floor_i32(land_y);
    let lz = clamp_floor_i32(s.mobs[idx].z);
    let mdim = s.mobs[idx].dim;
    let landing_blk = world::get_block_dim(w, mdim, lx, ly, lz);
    let below_blk = world::get_block_dim(w, mdim, lx, ly - 1, lz);
    if is_block_wet(landing_blk) || blocks::is_fall_reset(landing_blk) || blocks::is_fall_reset(below_blk) {
        return false;
    }
    let dmg = combat::fall_damage(fall_dist, 0) as f32;
    if dmg <= 0.0 {
        return false;
    }
    let _ = damage_mob(s, idx, dmg);
    if idx >= s.mobs.len { return true; }
    return !s.mobs[idx].alive;
}

fn is_block_wet(blk: u16) -> bool {
    return blocks::is_water(blk) || blocks::is_waterlogged(blk);
}

// Vanilla LivingEntity.maxUpStep: 1.0 for horses & iron golems, 0.6 for standard land mobs.
fn mob_step_height(def: MobDef) -> f64 {
    if def.species_id == MOB_HORSE || def.species_id == MOB_IRON_GOLEM {
        return MOUNT_STEP_HEIGHT;
    }
    return MOB_STEP_HEIGHT;
}

fn apply_gravity(s: Store&, idx: i64, def: MobDef, w: world::World&) -> bool {
    if idx < 0 || idx >= s.mobs.len { return false; }
    let m .= s.mobs[idx];
    if !m.alive { return false; }
    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) || !is_finite(m.vy) {
        m.vy = 0.0;
        m.fall_distance = 0.0;
        return false;
    }
    let fx = clamp_floor_i32(m.x);
    let fy = clamp_floor_i32(m.y);
    let fz = clamp_floor_i32(m.z);
    let gcx = world::floor_div16(fx);
    let gcz = world::floor_div16(fz);
    let gcidx = world::find_chunk_dim(w, m.dim, gcx, gcz);
    let feet_blk = mob_get_block_fast(w, m.dim, gcx, gcz, gcidx, fx, fy, fz);
    let mid_y = clamp_floor_i32(m.y + 0.4);
    let mid_blk = if mid_y == fy { feet_blk } else { mob_get_block_fast(w, m.dim, gcx, gcz, gcidx, fx, mid_y, fz) };
    let in_water = is_block_wet(feet_blk) || is_block_wet(mid_blk);
    let in_lava = !in_water && (blocks::is_lava(feet_blk) || blocks::is_lava(mid_blk));

    if def.movement_mode == MOVE_FLY {
        if in_water {
            m.fall_distance = 0.0;
            if def.water_sensitive {
                // Blaze in water experiences drag and does not instantly rocket out before water damage applies.
                m.vy = m.vy * WATER_DRAG - 0.01;
                if m.vy < -0.08 { m.vy = -0.08; }
                if m.vy > 0.08 { m.vy = 0.08; }
                let next_y = m.y + m.vy;
                let check_y = floor(next_y) as i32;
                if m.vy <= 0.0 && solid_at_footprint_dim(w, m.dim, m.x, check_y, m.z, MOB_HALF_WIDTH) {
                    m.y = check_y + 1;
                    m.vy = 0.0;
                    m.on_ground = true;
                } else {
                    m.y = next_y;
                    m.on_ground = false;
                }
                return false;
            }
            // Non-water-sensitive flyers (Phantom/Bee) lift gently out of water without exceeding dim roof.
            let max_y = mob_fly_max_y(m, def);
            if m.y < max_y {
                m.y += 0.06;
                if m.y > max_y { m.y = max_y; }
            }
            m.vy = 0.0;
            m.on_ground = false;
            return false;
        }
        // Flying mobs (Phantom/Blaze/Bee) control vertical position directly without gravity.
        // Only enforce minimum hover altitude when idle so pursuing bees/phantoms can swoop to ground targets.
        let min_y = mob_dim_min_y(m.dim);
        let max_y = mob_fly_max_y(m, def);
        if m.target_entity_id < 0 {
            let sy = world::surface_y_dim(w, m.dim, fx, fz);
            if m.dim != world::DIM_NETHER || sy < 120 {
                var min_alt = ((sy + 1) as f64) + 1.5;
                if min_alt > max_y { min_alt = max_y; }
                if m.y < min_alt {
                    m.y += 0.08;
                }
            } else if m.y < min_y + 2.0 {
                m.y += 0.08;
            }
        }
        if m.y > max_y { m.y = max_y; }
        else if m.y < min_y { m.y = min_y; }
        m.vy = 0.0;
        m.on_ground = false;
        m.fall_distance = 0.0;
        return false;
    }

    if in_water {
        m.fall_distance = 0.0;
        if !def.fire_immune && m.fire_ticks > 0 {
            m.fire_ticks = 0;
            m.burn_tick = 0;
        }
        m.vx *= WATER_DRAG;
        m.vz *= WATER_DRAG;
        m.vy *= WATER_DRAG;
        if def.movement_mode == MOVE_SWIM {
            // Aquatic mobs swim smoothly in 3D underwater with minimal drift and never bounce out of water.
            m.vy -= 0.004;
            if m.vy < -0.12 { m.vy = -0.12; }
            if m.vy > 0.12 { m.vy = 0.12; }
        } else if !def.can_float || def.species_id == MOB_IRON_GOLEM {
            // Iron Golems sink to the underwater floor and walk along it without floating or drowning.
            m.vy -= 0.03;
            if m.vy < -0.16 { m.vy = -0.16; }
        } else {
            // Vanilla water gravity (-0.02/tick) & drag (0.8); FloatGoal supplies +0.04 upward impulse capped at 0.16.
            m.vy -= WATER_GRAVITY;
            if m.vy < -0.12 { m.vy = -0.12; }
            if m.vy > WATER_SWIM_MAX_VY { m.vy = WATER_SWIM_MAX_VY; }
        }
        // Soul Sand (upward) & Magma Block (downward) bubble column forces
        if blocks::is_bubble_up(feet_blk) || blocks::is_bubble_up(mid_blk) {
            let above_air = !is_block_wet(world::get_block_dim(w, m.dim, fx, floor(m.y + def.height) as i32, fz));
            let max_up: f64 = if above_air { 0.72 } else { 0.55 };
            m.vy += 0.08;
            if m.vy > max_up { m.vy = max_up; }
        } else if blocks::is_bubble_drag(feet_blk) || blocks::is_bubble_drag(mid_blk) {
            m.vy -= 0.06;
            if m.vy < -0.35 { m.vy = -0.35; }
        }
        var next_y = m.y + m.vy;
        // Aquatic mobs stay submerged instead of bouncing above the water surface.
        if def.movement_mode == MOVE_SWIM && m.vy > 0.0 {
            let surf_check_y = floor(next_y + def.height * 0.5) as i32;
            if !is_block_wet(world::get_block_dim(w, m.dim, fx, surf_check_y, fz)) {
                m.vy = 0.0;
                next_y = m.y;
            }
        }
        // Prevent swimming upward into solid ceilings.
        if m.vy > 0.0 {
            let head_y = floor(next_y + def.height - 0.1) as i32;
            if head_y > fy && solid_at_footprint_dim(w, m.dim, m.x, head_y, m.z, MOB_HALF_WIDTH) {
                m.vy = 0.0;
                next_y = m.y;
            }
        }
        if m.vy <= 0.0 {
            let check_y = floor(next_y) as i32;
            if solid_at_footprint_dim(w, m.dim, m.x, check_y, m.z, MOB_HALF_WIDTH) {
                m.y = check_y + 1;
                m.vy = 0.0;
                m.on_ground = true;
                return false;
            }
        }
        m.y = next_y;
        m.on_ground = false;
        return false;
    }

    if in_lava {
        // Vanilla LivingEntity.travelInLava: lava halves fall_distance each tick, applies 0.5 drag & -0.02 gravity.
        m.fall_distance *= 0.5;
        m.vx *= LAVA_DRAG;
        m.vz *= LAVA_DRAG;
        m.vy = m.vy * LAVA_DRAG - LAVA_GRAVITY;
        if m.vy < -0.16 { m.vy = -0.16; }
        if m.vy > 0.16 { m.vy = 0.16; }
        var next_y = m.y + m.vy;
        if m.vy > 0.0 {
            let head_y = floor(next_y + def.height - 0.1) as i32;
            if head_y > fy && solid_at_footprint_dim(w, m.dim, m.x, head_y, m.z, MOB_HALF_WIDTH) {
                m.vy = 0.0;
                next_y = m.y;
            }
        }
        if m.vy <= 0.0 {
            let check_y = floor(next_y) as i32;
            if solid_at_footprint_dim(w, m.dim, m.x, check_y, m.z, MOB_HALF_WIDTH) {
                m.y = check_y + 1;
                m.vy = 0.0;
                m.on_ground = true;
                return false;
            }
        }
        m.y = next_y;
        m.on_ground = false;
        return false;
    }

    if blocks::is_fall_reset(feet_blk) {
        m.fall_distance = 0.0;
    }

    if def.movement_mode == MOVE_HOVER {
        // Ghast gently hovers above terrain with reduced vertical drift; cap strictly below dim roof (Nether y=127).
        let min_y = mob_dim_min_y(m.dim);
        let max_y = mob_fly_max_y(m, def);
        let sy = world::surface_y_dim(w, m.dim, fx, fz);
        if m.dim != world::DIM_NETHER || sy < 120 {
            var desired_y = ((sy + 1) as f64) + 4.0;
            if desired_y > max_y { desired_y = max_y; }
            if m.y < desired_y { m.vy += 0.02; } else { m.vy -= 0.02; }
        } else {
            if m.y >= max_y { m.vy -= 0.02; }
            else if m.y < min_y + 8.0 { m.vy += 0.02; }
            else { m.vy *= 0.9; }
        }
        if m.vy > 0.08 { m.vy = 0.08; }
        if m.vy < -0.08 { m.vy = -0.08; }
        m.y += m.vy;
        if m.y > max_y {
            m.y = max_y;
            if m.vy > 0.0 { m.vy = 0.0; }
        } else if m.y < min_y {
            m.y = min_y;
            if m.vy < 0.0 { m.vy = 0.0; }
        }
        m.on_ground = false;
        m.fall_distance = 0.0;
        return false;
    }

    let prev_y = m.y;
    // Vanilla Chicken slow-fall flapping: cap downward speed at -0.12 blocks/tick.
    if def.species_id == MOB_CHICKEN && m.vy < -0.12 {
        m.vy = -0.12;
    }
    m.y += m.vy;
    // Vanilla LivingEntity.travelInAir: gravity -0.08 followed by 0.98 vertical air drag (terminal vy = -3.92).
    m.vy = (m.vy - AIR_GRAVITY) * AIR_DRAG_Y;

    let hitbox_h = mob_hitbox_height(m, def);
    let prev_head_y = clamp_floor_i32(prev_y + hitbox_h - 0.01);
    let new_head_y = clamp_floor_i32(m.y + hitbox_h - 0.01);
    if m.vy > 0.0 && new_head_y > prev_head_y && solid_at_footprint_dim(w, m.dim, m.x, new_head_y, m.z, MOB_HALF_WIDTH) {
        m.vy = 0.0;
        m.y = prev_y;
    }

    if m.vy <= 0.0 {
        var start_y = clamp_floor_i32(prev_y);
        var end_y = clamp_floor_i32(m.y);
        let min_dim_y_f = mob_dim_min_y(m.dim);
        let min_dim_y = min_dim_y_f as i32;
        if start_y >= min_dim_y {
            if end_y < min_dim_y { end_y = min_dim_y; }
            if start_y < end_y { start_y = end_y; }
            let start_i64: i64 = start_y;
            let end_i64:   i64 = end_y;
            if start_i64 - end_i64 > MAX_FALL_SWEEP_BLOCKS {
                start_y = (end_i64 + MAX_FALL_SWEEP_BLOCKS) as i32;
            }
            var check_y = start_y;
            while check_y >= end_y {
                if solid_at_footprint_dim(w, m.dim, m.x, check_y, m.z, MOB_HALF_WIDTH) {
                    return finish_mob_landing(s, idx, def, w, check_y + 1, prev_y);
                }
                if check_y == end_y { break; }
                check_y--;
            }
            if end_y > COORD_I32_MIN && m.y >= min_dim_y_f {
                let below_y = end_y - 1;
                if m.y <= end_y + 0.0001 && solid_at_footprint_dim(w, m.dim, m.x, below_y, m.z, MOB_HALF_WIDTH) {
                    return finish_mob_landing(s, idx, def, w, below_y + 1, prev_y);
                }
            }
        }
    }

    if m.y < chunk::MIN_Y {
        m.y = chunk::MIN_Y;
        m.vy = 0.0;
        m.on_ground = true;
        m.fall_distance = 0.0;
        return false;
    }
    if m.y > prev_y {
        m.fall_distance = 0.0;
    } else if m.y < prev_y {
        m.fall_distance += prev_y - m.y;
    }
    if m.vy != 0.0 {
        m.on_ground = false;
    }
    return false;
}
