// Mob movement, rotation, LOS, gravity, sunburn/water/despawn systems, A* navigation, and wander.
namespace mob;

import std;
import math;
import gameplay.blocks;
import gameplay.combat;
import world.world;
import world.chunk;
import world.weather;
import entity.player;
import entity.pathfind;
import entity.sound;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.lifecycle;

// --- Rotation, Line-of-Sight & Collision Primitives (mirrors ai/movement/movement.go) ---

fn wrap_degrees(d: f64) -> f64 {
    var a = d;
    while a > 180.0 { a -= 360.0; }
    while a <= -180.0 { a += 360.0; }
    return a;
}

fn approach_angle(cur: f64, target: f64, max_step: f64) -> f64 {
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

fn solid_at_footprint(w: world::World&, x: f64, by: i32, z: f64, half_w: f64) -> bool {
    let min_x = floor(x - half_w) as i32;
    let max_x = floor(x + half_w) as i32;
    let min_z = floor(z - half_w) as i32;
    let max_z = floor(z + half_w) as i32;
    var bx = min_x;
    while bx <= max_x {
        var bz = min_z;
        while bz <= max_z {
            if blocks::is_solid(world::get_block(w, bx, by, bz)) {
                return true;
            }
            bz++;
        }
        bx++;
    }
    return false;
}

fn has_line_of_sight(w: world::World&, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64) -> bool {
    let dx = x1 - x0;
    let dy = y1 - y0;
    let dz = z1 - z0;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    if dist < 0.001 { return true; }
    var steps = ceil(dist * 2.0) as i32;
    if steps > 200 { steps = 200; }
    for i in 1..steps + 1 {
        let t = (i as f64) / steps;
        let bx = floor(x0 + dx * t) as i32;
        let by = floor(y0 + dy * t) as i32;
        let bz = floor(z0 + dz * t) as i32;
        if blocks::is_solid(world::get_block(w, bx, by, bz)) {
            return false;
        }
    }
    return true;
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
        let fy = floor(m.y) as i32;
        if !solid_at_footprint(w, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
            m.x = nx;
        } else {
            m.kb_vx = 0.0;
        }
        if !solid_at_footprint(w, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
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
    let lx = floor(s.mobs[idx].x) as i32;
    let ly = floor(land_y) as i32;
    let lz = floor(s.mobs[idx].z) as i32;
    let landing_blk = world::get_block(w, lx, ly, lz);
    let below_blk = world::get_block(w, lx, ly - 1, lz);
    if blocks::is_water(landing_blk) || blocks::is_fall_reset(landing_blk) || blocks::is_fall_reset(below_blk) {
        return false;
    }
    let dmg = combat::fall_damage(fall_dist, 0) as f32;
    if dmg <= 0.0 {
        return false;
    }
    let _ = damage_mob(s, idx, dmg);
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
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    let feet_blk = world::get_block(w, fx, fy, fz);
    let mid_blk = world::get_block(w, fx, floor(s.mobs[idx].y + 0.4) as i32, fz);
    let in_water = is_block_wet(feet_blk) || is_block_wet(mid_blk);
    let in_lava = !in_water && (blocks::is_lava(feet_blk) || blocks::is_lava(mid_blk));

    if def.movement_mode == MOVE_FLY {
        if in_water {
            s.mobs[idx].fall_distance = 0.0;
            if def.water_sensitive {
                // Blaze in water experiences drag and does not instantly rocket out before water damage applies.
                s.mobs[idx].vy = s.mobs[idx].vy * WATER_DRAG - 0.01;
                if s.mobs[idx].vy < -0.08 { s.mobs[idx].vy = -0.08; }
                if s.mobs[idx].vy > 0.08 { s.mobs[idx].vy = 0.08; }
                let next_y = s.mobs[idx].y + s.mobs[idx].vy;
                let check_y = floor(next_y) as i32;
                if s.mobs[idx].vy <= 0.0 && solid_at_footprint(w, s.mobs[idx].x, check_y, s.mobs[idx].z, MOB_HALF_WIDTH) {
                    s.mobs[idx].y = check_y + 1;
                    s.mobs[idx].vy = 0.0;
                    s.mobs[idx].on_ground = true;
                } else {
                    s.mobs[idx].y = next_y;
                    s.mobs[idx].on_ground = false;
                }
                return false;
            }
            // Non-water-sensitive flyers (Phantom/Bee) lift gently out of water.
            s.mobs[idx].y += 0.06;
            s.mobs[idx].vy = 0.0;
            s.mobs[idx].on_ground = false;
            return false;
        }
        // Flying mobs (Phantom/Blaze/Bee) control vertical position directly without gravity.
        // Only enforce minimum hover altitude when idle so pursuing bees/phantoms can swoop to ground targets.
        if s.mobs[idx].target_entity_id < 0 {
            let sy = world::surface_y(w, fx, fz) + 1;
            let min_alt = (sy as f64) + 1.5;
            if s.mobs[idx].y < min_alt {
                s.mobs[idx].y += 0.08;
            }
        }
        s.mobs[idx].vy = 0.0;
        s.mobs[idx].on_ground = false;
        s.mobs[idx].fall_distance = 0.0;
        return false;
    }

    if in_water {
        s.mobs[idx].fall_distance = 0.0;
        if !def.fire_immune && s.mobs[idx].fire_ticks > 0 {
            s.mobs[idx].fire_ticks = 0;
            s.mobs[idx].burn_tick = 0;
        }
        s.mobs[idx].vx *= WATER_DRAG;
        s.mobs[idx].vz *= WATER_DRAG;
        s.mobs[idx].vy *= WATER_DRAG;
        if def.movement_mode == MOVE_SWIM {
            // Aquatic mobs swim smoothly in 3D underwater with minimal drift and never bounce out of water.
            s.mobs[idx].vy -= 0.004;
            if s.mobs[idx].vy < -0.12 { s.mobs[idx].vy = -0.12; }
            if s.mobs[idx].vy > 0.12 { s.mobs[idx].vy = 0.12; }
        } else if !def.can_float || def.species_id == MOB_IRON_GOLEM {
            // Iron Golems sink to the underwater floor and walk along it without floating or drowning.
            s.mobs[idx].vy -= 0.03;
            if s.mobs[idx].vy < -0.16 { s.mobs[idx].vy = -0.16; }
        } else {
            // Vanilla water gravity (-0.02/tick) & drag (0.8); FloatGoal supplies +0.04 upward impulse capped at 0.16.
            s.mobs[idx].vy -= WATER_GRAVITY;
            if s.mobs[idx].vy < -0.12 { s.mobs[idx].vy = -0.12; }
            if s.mobs[idx].vy > WATER_SWIM_MAX_VY { s.mobs[idx].vy = WATER_SWIM_MAX_VY; }
        }
        // Soul Sand (upward) & Magma Block (downward) bubble column forces
        if blocks::is_bubble_up(feet_blk) || blocks::is_bubble_up(mid_blk) {
            let above_air = !is_block_wet(world::get_block(w, fx, floor(s.mobs[idx].y + def.height) as i32, fz));
            let max_up: f64 = if above_air { 0.72 } else { 0.55 };
            s.mobs[idx].vy += 0.08;
            if s.mobs[idx].vy > max_up { s.mobs[idx].vy = max_up; }
        } else if blocks::is_bubble_drag(feet_blk) || blocks::is_bubble_drag(mid_blk) {
            s.mobs[idx].vy -= 0.06;
            if s.mobs[idx].vy < -0.35 { s.mobs[idx].vy = -0.35; }
        }
        var next_y = s.mobs[idx].y + s.mobs[idx].vy;
        // Aquatic mobs stay submerged instead of bouncing above the water surface.
        if def.movement_mode == MOVE_SWIM && s.mobs[idx].vy > 0.0 {
            let surf_check_y = floor(next_y + def.height * 0.5) as i32;
            if !is_block_wet(world::get_block(w, fx, surf_check_y, fz)) {
                s.mobs[idx].vy = 0.0;
                next_y = s.mobs[idx].y;
            }
        }
        // Prevent swimming upward into solid ceilings.
        if s.mobs[idx].vy > 0.0 {
            let head_y = floor(next_y + def.height - 0.1) as i32;
            if head_y > fy && solid_at_footprint(w, s.mobs[idx].x, head_y, s.mobs[idx].z, MOB_HALF_WIDTH) {
                s.mobs[idx].vy = 0.0;
                next_y = s.mobs[idx].y;
            }
        }
        if s.mobs[idx].vy <= 0.0 {
            let check_y = floor(next_y) as i32;
            if solid_at_footprint(w, s.mobs[idx].x, check_y, s.mobs[idx].z, MOB_HALF_WIDTH) {
                s.mobs[idx].y = check_y + 1;
                s.mobs[idx].vy = 0.0;
                s.mobs[idx].on_ground = true;
                return false;
            }
        }
        s.mobs[idx].y = next_y;
        s.mobs[idx].on_ground = false;
        return false;
    }

    if in_lava {
        // Vanilla LivingEntity.travelInLava: lava halves fall_distance each tick, applies 0.5 drag & -0.02 gravity.
        s.mobs[idx].fall_distance *= 0.5;
        s.mobs[idx].vx *= LAVA_DRAG;
        s.mobs[idx].vz *= LAVA_DRAG;
        s.mobs[idx].vy = s.mobs[idx].vy * LAVA_DRAG - LAVA_GRAVITY;
        if s.mobs[idx].vy < -0.16 { s.mobs[idx].vy = -0.16; }
        if s.mobs[idx].vy > 0.16 { s.mobs[idx].vy = 0.16; }
        var next_y = s.mobs[idx].y + s.mobs[idx].vy;
        if s.mobs[idx].vy > 0.0 {
            let head_y = floor(next_y + def.height - 0.1) as i32;
            if head_y > fy && solid_at_footprint(w, s.mobs[idx].x, head_y, s.mobs[idx].z, MOB_HALF_WIDTH) {
                s.mobs[idx].vy = 0.0;
                next_y = s.mobs[idx].y;
            }
        }
        if s.mobs[idx].vy <= 0.0 {
            let check_y = floor(next_y) as i32;
            if solid_at_footprint(w, s.mobs[idx].x, check_y, s.mobs[idx].z, MOB_HALF_WIDTH) {
                s.mobs[idx].y = check_y + 1;
                s.mobs[idx].vy = 0.0;
                s.mobs[idx].on_ground = true;
                return false;
            }
        }
        s.mobs[idx].y = next_y;
        s.mobs[idx].on_ground = false;
        return false;
    }

    if blocks::is_fall_reset(feet_blk) {
        s.mobs[idx].fall_distance = 0.0;
    }

    if def.movement_mode == MOVE_HOVER {
        // Ghast gently hovers above terrain with reduced vertical drift.
        let sy = world::surface_y(w, fx, fz) + 1;
        let desired_y = (sy as f64) + 4.0;
        if s.mobs[idx].y < desired_y { s.mobs[idx].vy += 0.02; } else { s.mobs[idx].vy -= 0.02; }
        if s.mobs[idx].vy > 0.08 { s.mobs[idx].vy = 0.08; }
        if s.mobs[idx].vy < -0.08 { s.mobs[idx].vy = -0.08; }
        s.mobs[idx].y += s.mobs[idx].vy;
        s.mobs[idx].on_ground = false;
        s.mobs[idx].fall_distance = 0.0;
        return false;
    }

    let prev_y = s.mobs[idx].y;
    // Vanilla Chicken slow-fall flapping: cap downward speed at -0.12 blocks/tick.
    if def.species_id == MOB_CHICKEN && s.mobs[idx].vy < -0.12 {
        s.mobs[idx].vy = -0.12;
    }
    s.mobs[idx].y += s.mobs[idx].vy;
    // Vanilla LivingEntity.travelInAir: gravity -0.08 followed by 0.98 vertical air drag (terminal vy = -3.92).
    s.mobs[idx].vy = (s.mobs[idx].vy - AIR_GRAVITY) * AIR_DRAG_Y;

    let new_head_y = (floor(s.mobs[idx].y) as i32) + 1;
    if s.mobs[idx].vy > 0.0 && new_head_y > fy + 1 && solid_at_footprint(w, s.mobs[idx].x, new_head_y, s.mobs[idx].z, MOB_HALF_WIDTH) {
        s.mobs[idx].vy = 0.0;
        s.mobs[idx].y = prev_y;
    }

    if s.mobs[idx].vy <= 0.0 {
        var start_y = floor(prev_y) as i32;
        let end_y = floor(s.mobs[idx].y) as i32;
        if end_y > start_y { start_y = end_y; }
        var check_y = start_y;
        while check_y >= end_y {
            if solid_at_footprint(w, s.mobs[idx].x, check_y, s.mobs[idx].z, MOB_HALF_WIDTH) {
                return finish_mob_landing(s, idx, def, w, check_y + 1, prev_y);
            }
            check_y--;
        }
        let below_y = end_y - 1;
        if s.mobs[idx].y <= end_y + 0.0001 && solid_at_footprint(w, s.mobs[idx].x, below_y, s.mobs[idx].z, MOB_HALF_WIDTH) {
            return finish_mob_landing(s, idx, def, w, below_y + 1, prev_y);
        }
    }

    if s.mobs[idx].y < chunk::MIN_Y {
        s.mobs[idx].y = chunk::MIN_Y;
        s.mobs[idx].vy = 0.0;
        s.mobs[idx].on_ground = true;
        s.mobs[idx].fall_distance = 0.0;
        return false;
    }
    if s.mobs[idx].y > prev_y {
        s.mobs[idx].fall_distance = 0.0;
    } else if s.mobs[idx].y < prev_y {
        s.mobs[idx].fall_distance += prev_y - s.mobs[idx].y;
    }
    if s.mobs[idx].vy != 0.0 {
        s.mobs[idx].on_ground = false;
    }
    return false;
}

fn is_sky_exposed(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let bx = floor(x) as i32;
    let bz = floor(z) as i32;
    let sy = world::surface_y(w, bx, bz);
    return y >= sy;
}

fn is_raining_at(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    if w.weather_state.phase == weather::Phase.Clear { return false; }
    return is_sky_exposed(w, x, y, z);
}

fn sunburn_system(s: Store&, idx: i64, def: MobDef, w: world::World&, is_day: bool) -> bool {
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    let wet = is_block_wet(world::get_block(w, fx, fy, fz))
        || is_block_wet(world::get_block(w, fx, fy + 1, fz))
        || is_raining_at(w, s.mobs[idx].x, s.mobs[idx].y, s.mobs[idx].z);
    if wet {
        if !def.fire_immune && s.mobs[idx].fire_ticks > 0 {
            s.mobs[idx].fire_ticks = 0;
            s.mobs[idx].burn_tick = 0;
        }
        return false;
    }
    if !def.burns_in_daylight || def.fire_immune || !is_day { return false; }
    if s.mobs[idx].has_helmet { return false; }
    if !is_sky_exposed(w, s.mobs[idx].x, s.mobs[idx].y, s.mobs[idx].z) { return false; }

    if s.mobs[idx].fire_ticks < 60 { s.mobs[idx].fire_ticks = 60; }
    return false;
}

// Vanilla lava contact (4.0 HP every 10t via invuln_ticks + 300t fire) and general fire burn (1.0 HP every 20t).
fn lava_and_fire_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&) -> bool {
    if def.fire_immune { return false; }
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    let in_lava = blocks::is_lava(world::get_block(w, fx, fy, fz))
        || blocks::is_lava(world::get_block(w, fx, floor(s.mobs[idx].y + 0.4) as i32, fz));
    if in_lava {
        if s.mobs[idx].fire_ticks < LAVA_FIRE_TICKS {
            s.mobs[idx].fire_ticks = LAVA_FIRE_TICKS;
        }
        if s.mobs[idx].invuln_ticks == 0 {
            let _ = damage_mob(s, idx, LAVA_DAMAGE);
            if !s.mobs[idx].alive { return true; }
        }
    }
    if s.mobs[idx].fire_ticks > 0 {
        s.mobs[idx].burn_tick++;
        if s.mobs[idx].burn_tick >= 20 {
            s.mobs[idx].burn_tick = 0;
            s.mobs[idx].health -= 1.0;
            s.mobs[idx].hurt_ticks = 10;
            if s.mobs[idx].health <= 0.0 {
                s.mobs[idx].health = 0.0;
                s.mobs[idx].alive = false;
                s.mobs[idx].despawn = true;
                release_mob_path(s, idx);
                push_sound(s, s.mobs[idx], def, sound::SoundKind.Death, 1.0, 1.0);
                return true;
            }
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Hurt, 1.0, 1.0);
        }
    } else {
        s.mobs[idx].burn_tick = 0;
    }
    return false;
}

// Enderman random safe teleport (up to 32 attempts within +/-16..32 blocks XZ, requiring 3 blocks of dry clearance).
fn teleport_enderman_random(s: Store&, idx: i64, w: world::World&, r: rng&) -> bool {
    let ox = floor(s.mobs[idx].x) as i32;
    let oz = floor(s.mobs[idx].z) as i32;
    for attempt in 32 {
        let radius: i32 = if attempt < 16 { 32 } else { 16 };
        let span = radius * 2 + 1;
        let tx = ox + (r.rand_int(span) as i32) - radius;
        let tz = oz + (r.rand_int(span) as i32) - radius;
        if tx == ox && tz == oz { continue; }
        let sy = world::surface_y(w, tx, tz);
        let ground, ok_g = world::get_block_if_loaded(w, tx, sy, tz);
        if !ok_g || !blocks::is_solid(ground) || is_block_wet(ground) { continue; }
        let b0 = world::get_block(w, tx, sy + 1, tz);
        let b1 = world::get_block(w, tx, sy + 2, tz);
        let b2 = world::get_block(w, tx, sy + 3, tz);
        if blocks::is_solid(b0) || blocks::is_solid(b1) || blocks::is_solid(b2) { continue; }
        if blocks::is_fluid(b0) || blocks::is_fluid(b1) || blocks::is_fluid(b2) { continue; }
        if is_block_wet(b0) || is_block_wet(b1) || is_block_wet(b2) { continue; }
        s.mobs[idx].x = tx + 0.5;
        s.mobs[idx].y = sy + 1;
        s.mobs[idx].z = tz + 0.5;
        s.mobs[idx].vx = 0.0;
        s.mobs[idx].vy = 0.0;
        s.mobs[idx].vz = 0.0;
        s.mobs[idx].on_ground = true;
        s.mobs[idx].fall_distance = 0.0;
        release_mob_path(s, idx);
        return true;
    }
    return false;
}

// Vanilla Enderman dodges incoming projectiles by teleporting away without taking damage.
fn try_enderman_dodge_projectile(s: Store&, mob_idx: i64, w: world::World&, r: rng&) -> bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return false; }
    if s.mobs[mob_idx].species != MOB_ENDERMAN { return false; }
    return teleport_enderman_random(s, mob_idx, w, r);
}

// Vanilla water-sensitive mobs (Blaze, Enderman, Snow Golem) take 1.0 HP every 10 ticks (0.5s) in water or rain.
fn water_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&, r: rng&) -> bool {
    if !def.water_sensitive { return false; }
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    var wet = is_block_wet(world::get_block(w, fx, fy, fz))
        || is_block_wet(world::get_block(w, fx, fy + 1, fz));
    if !wet && def.height >= 2.0 {
        wet = is_block_wet(world::get_block(w, fx, fy + 2, fz));
    }
    if !wet {
        wet = is_raining_at(w, s.mobs[idx].x, s.mobs[idx].y, s.mobs[idx].z);
    }
    if !wet {
        s.mobs[idx].water_dmg_tick = 0;
        return false;
    }
    s.mobs[idx].water_dmg_tick++;
    if s.mobs[idx].water_dmg_tick >= WATER_DAMAGE_TICKS {
        s.mobs[idx].water_dmg_tick = 0;
        s.mobs[idx].health -= 1.0;
        s.mobs[idx].hurt_ticks = 10;
        if s.mobs[idx].health <= 0.0 {
            s.mobs[idx].health = 0.0;
            s.mobs[idx].alive = false;
            s.mobs[idx].despawn = true;
            release_mob_path(s, idx);
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Death, 1.0, 1.0);
            return true;
        }
        push_sound(s, s.mobs[idx], def, sound::SoundKind.Hurt, 1.0, 1.0);
        if s.mobs[idx].species == MOB_ENDERMAN {
            let _ = teleport_enderman_random(s, idx, w, r);
        }
    }
    return false;
}

// Vanilla Cactus contact damage: any living mob touching a cactus takes 1.0 HP every 10 ticks (invuln_ticks).
fn cactus_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&) -> bool {
    if s.mobs[idx].invuln_ticks > 0 { return false; }
    let hw = def.width * 0.5 + 0.08;
    let min_x = floor(s.mobs[idx].x - hw) as i32;
    let max_x = floor(s.mobs[idx].x + hw) as i32;
    let min_y = floor(s.mobs[idx].y - 0.08) as i32;
    let max_y = floor(s.mobs[idx].y + def.height) as i32;
    let min_z = floor(s.mobs[idx].z - hw) as i32;
    let max_z = floor(s.mobs[idx].z + hw) as i32;
    var touching = false;
    var bx = min_x;
    while bx <= max_x && !touching {
        var by = min_y;
        while by <= max_y && !touching {
            var bz = min_z;
            while bz <= max_z && !touching {
                let blk = world::get_block(w, bx, by, bz);
                if blk >= blocks::CACTUS && blk < blocks::CACTUS + 16 {
                    touching = true;
                }
                bz++;
            }
            by++;
        }
        bx++;
    }
    if !touching { return false; }
    let _ = damage_mob(s, idx, 1.0);
    return !s.mobs[idx].alive;
}

// Vanilla natural despawn distances: >128 blocks immediate, >32 blocks random after 600 idle ticks.
fn despawn_system(m: MobEntity&, def: MobDef, pmgr: player::Manager&, r: rng&) -> bool {
    if def.spawn_cat != SPAWN_CAT_HOSTILE || m.persistence_required { return false; }
    var has_online = false;
    var nearest_sq: f64 = 1.0e18;
    for p in pmgr.players {
        if !p.online { continue; }
        has_online = true;
        let dx = p.x - m.x;
        let dy = p.y - m.y;
        let dz = p.z - m.z;
        let sq = dx * dx + dy * dy + dz * dz;
        if sq < nearest_sq { nearest_sq = sq; }
    }
    if !has_online { return false; }

    let imm_sq = DESPAWN_IMMEDIATE_DIST * DESPAWN_IMMEDIATE_DIST;
    if nearest_sq > imm_sq {
        m.alive = false;
        m.despawn = true;
        return true;
    }

    let rand_sq = DESPAWN_RANDOM_DIST * DESPAWN_RANDOM_DIST;
    if nearest_sq <= rand_sq || m.target_entity_id >= 0 {
        m.no_player_ticks = 0;
        return false;
    }

    m.no_player_ticks++;
    if m.no_player_ticks >= DESPAWN_IDLE_TICKS && r.rand_int(800) == 0 {
        m.alive = false;
        m.despawn = true;
        return true;
    }
    return false;
}

fn try_nudge_xz(m: MobEntity&, w: world::World&, dx: f64, dz: f64) {
    let fy = floor(m.y) as i32;
    let nx = m.x + dx;
    if !solid_at_footprint(w, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
        m.x = nx;
    }
    let nz = m.z + dz;
    if !solid_at_footprint(w, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
        m.z = nz;
    }
}
