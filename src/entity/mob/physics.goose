// Mob movement, rotation, LOS, gravity, sunburn/water/despawn systems, A* navigation, and wander.
namespace mob;

import std;
import math;
import gameplay.blocks;
import world.world;
import world.chunk;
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

fn apply_gravity(m: MobEntity&, def: MobDef, w: world::World&) {
    if def.movement_mode == MOVE_FLY {
        // Flying mobs (Phantom/Blaze) control vertical position directly without gravity.
        let sy = world::surface_y(w, floor(m.x) as i32, floor(m.z) as i32) + 1;
        let min_alt = (sy as f64) + 1.5;
        if m.y < min_alt {
            m.y += 0.08;
        }
        m.vy = 0.0;
        m.on_ground = false;
        return;
    }

    let fx = floor(m.x) as i32;
    let fy = floor(m.y) as i32;
    let fz = floor(m.z) as i32;
    let in_water = blocks::is_water(world::get_block(w, fx, fy, fz))
        || blocks::is_water(world::get_block(w, fx, floor(m.y + 0.4) as i32, fz));

    if in_water {
        m.vy *= 0.8;
        if def.movement_mode == MOVE_SWIM {
            m.vy -= 0.005;
        } else {
            m.vy -= 0.015;
        }
        if m.vy < -0.08 { m.vy = -0.08; }
        let next_y = m.y + m.vy;
        if m.vy <= 0.0 {
            let check_y = floor(next_y) as i32;
            let blk = world::get_block(w, fx, check_y, fz);
            if blocks::is_solid(blk) && blk != blocks::WATER {
                m.y = check_y + 1;
                m.vy = 0.0;
                m.on_ground = true;
                return;
            }
        }
        m.y = next_y;
        m.on_ground = false;
        return;
    }

    if def.movement_mode == MOVE_HOVER {
        // Ghast gently hovers above terrain with reduced vertical drift.
        let sy = world::surface_y(w, fx, fz) + 1;
        let desired_y = (sy as f64) + 4.0;
        if m.y < desired_y { m.vy += 0.02; } else { m.vy -= 0.02; }
        if m.vy > 0.08 { m.vy = 0.08; }
        if m.vy < -0.08 { m.vy = -0.08; }
        m.y += m.vy;
        m.on_ground = false;
        return;
    }

    let prev_y = m.y;
    m.y += m.vy;
    m.vy -= 0.08;

    let new_head_y = (floor(m.y) as i32) + 1;
    if m.vy > 0.0 && new_head_y > fy + 1 && solid_at_footprint(w, m.x, new_head_y, m.z, MOB_HALF_WIDTH) {
        m.vy = 0.0;
        m.y = prev_y;
    }

    if m.vy <= 0.0 {
        var start_y = floor(prev_y) as i32;
        let end_y = floor(m.y) as i32;
        if end_y > start_y { start_y = end_y; }
        var check_y = start_y;
        while check_y >= end_y {
            if solid_at_footprint(w, m.x, check_y, m.z, MOB_HALF_WIDTH) {
                m.y = check_y + 1;
                m.vy = 0.0;
                m.on_ground = true;
                return;
            }
            check_y--;
        }
        let below_y = end_y - 1;
        if m.y <= end_y + 0.0001 && solid_at_footprint(w, m.x, below_y, m.z, MOB_HALF_WIDTH) {
            m.y = below_y + 1;
            m.vy = 0.0;
            m.on_ground = true;
            return;
        }
    }

    if m.y < chunk::MIN_Y {
        m.y = chunk::MIN_Y;
        m.vy = 0.0;
        m.on_ground = true;
    }
    if m.vy != 0.0 {
        m.on_ground = false;
    }
}

fn is_sky_exposed(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    let bx = floor(x) as i32;
    let bz = floor(z) as i32;
    let sy = world::surface_y(w, bx, bz);
    return y >= sy;
}

fn sunburn_system(s: Store&, idx: i64, def: MobDef, w: world::World&, is_day: bool) -> bool {
    if !def.burns_in_daylight || def.fire_immune || !is_day { return false; }
    if s.mobs[idx].has_helmet { return false; }
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    if blocks::is_water(world::get_block(w, fx, fy, fz)) || blocks::is_water(world::get_block(w, fx, fy + 1, fz)) {
        return false;
    }
    if !is_sky_exposed(w, s.mobs[idx].x, s.mobs[idx].y, s.mobs[idx].z) { return false; }

    if s.mobs[idx].fire_ticks < 60 { s.mobs[idx].fire_ticks = 60; }
    s.mobs[idx].burn_tick++;
    if s.mobs[idx].burn_tick >= 20 {
        s.mobs[idx].burn_tick = 0;
        s.mobs[idx].health -= 1.0;
        s.mobs[idx].hurt_ticks = 10;
        if s.mobs[idx].health <= 0.0 {
            s.mobs[idx].health = 0.0;
            s.mobs[idx].alive = false;
            s.mobs[idx].despawn = true;
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Death, 1.0, 1.0);
            return true;
        }
        push_sound(s, s.mobs[idx], def, sound::SoundKind.Hurt, 1.0, 1.0);
    }
    return false;
}

// Enderman random safe teleport (up to 16 attempts within +/-16 blocks XZ, requiring 3 blocks of dry clearance).
fn teleport_enderman_random(m: MobEntity&, w: world::World&, r: rng&) -> bool {
    let ox = floor(m.x) as i32;
    let oz = floor(m.z) as i32;
    for _ in 16 {
        let tx = ox + (r.rand_int(33) as i32) - 16;
        let tz = oz + (r.rand_int(33) as i32) - 16;
        if tx == ox && tz == oz { continue; }
        let sy = world::surface_y(w, tx, tz);
        let ground, ok_g = world::get_block_if_loaded(w, tx, sy, tz);
        if !ok_g || !blocks::is_solid(ground) { continue; }
        let b0 = world::get_block(w, tx, sy + 1, tz);
        let b1 = world::get_block(w, tx, sy + 2, tz);
        let b2 = world::get_block(w, tx, sy + 3, tz);
        if blocks::is_solid(b0) || blocks::is_solid(b1) || blocks::is_solid(b2) { continue; }
        if blocks::is_fluid(b0) || blocks::is_fluid(b1) || blocks::is_fluid(b2) { continue; }
        m.x = tx + 0.5;
        m.y = sy + 1;
        m.z = tz + 0.5;
        m.vx = 0.0;
        m.vy = 0.0;
        m.vz = 0.0;
        m.on_ground = true;
        m.path.clear();
        m.path_idx = 0;
        return true;
    }
    return false;
}

// Vanilla Enderman dodges incoming projectiles by teleporting away without taking damage.
fn try_enderman_dodge_projectile(s: Store&, mob_idx: i64, w: world::World&, r: rng&) -> bool {
    if mob_idx < 0 || mob_idx >= s.mobs.len || !s.mobs[mob_idx].alive { return false; }
    if s.mobs[mob_idx].species != MOB_ENDERMAN { return false; }
    return teleport_enderman_random(s.mobs[mob_idx], w, r);
}

fn water_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&, r: rng&) -> bool {
    if !def.water_sensitive { return false; }
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    if !blocks::is_water(world::get_block(w, fx, fy, fz)) && !blocks::is_water(world::get_block(w, fx, fy + 1, fz)) {
        s.mobs[idx].water_dmg_tick = 0;
        return false;
    }
    s.mobs[idx].water_dmg_tick++;
    if s.mobs[idx].water_dmg_tick >= 20 {
        s.mobs[idx].water_dmg_tick = 0;
        s.mobs[idx].health -= 1.0;
        s.mobs[idx].hurt_ticks = 10;
        if s.mobs[idx].health <= 0.0 {
            s.mobs[idx].health = 0.0;
            s.mobs[idx].alive = false;
            s.mobs[idx].despawn = true;
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Death, 1.0, 1.0);
            return true;
        }
        push_sound(s, s.mobs[idx], def, sound::SoundKind.Hurt, 1.0, 1.0);
        if s.mobs[idx].species == MOB_ENDERMAN {
            let _ = teleport_enderman_random(s.mobs[idx], w, r);
        }
    }
    return false;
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

// --- Step Horizontal, A* Navigation & Flee (mirrors ai/movement/movement.go) ---
