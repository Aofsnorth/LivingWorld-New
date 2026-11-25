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
    let in_water = world::get_block(w, fx, fy, fz) == blocks::WATER
        || world::get_block(w, fx, floor(m.y + 0.4) as i32, fz) == blocks::WATER;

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
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    if world::get_block(w, fx, fy, fz) == blocks::WATER { return false; }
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

fn water_damage_system(s: Store&, idx: i64, def: MobDef, w: world::World&) -> bool {
    if !def.water_sensitive { return false; }
    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    if world::get_block(w, fx, fy, fz) != blocks::WATER && world::get_block(w, fx, fy + 1, fz) != blocks::WATER {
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
    }
    return false;
}

// Vanilla natural despawn distances: >128 blocks immediate, >32 blocks random after 600 idle ticks.
fn despawn_system(m: MobEntity&, def: MobDef, pmgr: player::Manager&, r: rng&) -> bool {
    if !def.hostile || m.persistence_required { return false; }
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

fn step_horizontal(s: Store&, idx: i64, def: MobDef, w: world::World&, dx: f64, dz: f64, speed: f64, face: bool) {
    let dl = sqrt(dx * dx + dz * dz);
    if dl < 0.0001 { return; }

    var step = speed * SPEED_TO_BLOCKS_PER_TICK;
    if s.mobs[idx].baby { step *= 1.5; }

    if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER {
        s.mobs[idx].x += (dx / dl) * step;
        s.mobs[idx].z += (dz / dl) * step;
        if face {
            set_body_yaw(s.mobs[idx], atan2(-dx, dz) * RAD_TO_DEG);
        }
        return;
    }

    let fx = floor(s.mobs[idx].x) as i32;
    let fy = floor(s.mobs[idx].y) as i32;
    let fz = floor(s.mobs[idx].z) as i32;
    let in_water = world::get_block(w, fx, fy, fz) == blocks::WATER
        || world::get_block(w, fx, floor(s.mobs[idx].y + 0.4) as i32, fz) == blocks::WATER;
    if in_water && def.movement_mode != MOVE_SWIM {
        step *= 0.55;
    }

    let nx = s.mobs[idx].x + (dx / dl) * step;
    let nz = s.mobs[idx].z + (dz / dl) * step;
    if face {
        let target_yaw = atan2(-dx, dz) * RAD_TO_DEG;
        set_body_yaw(s.mobs[idx], approach_angle(s.mobs[idx].yaw, target_yaw, 30.0));
    }

    let base_y = floor(s.mobs[idx].y) as i32;
    if def.movement_mode == MOVE_CLIMB {
        if solid_at_footprint(w, nx, base_y, nz, MOB_HALF_WIDTH) || solid_at_footprint(w, nx, base_y + 1, nz, MOB_HALF_WIDTH) {
            if s.mobs[idx].jump_cooldown == 0 {
                s.mobs[idx].vy = 0.32;
                s.mobs[idx].on_ground = false;
            }
        }
    }

    // Once jumped >= 0.50 blocks above base_y, check clearance at base_y+1 to land on the ledge.
    let eff_y = if !s.mobs[idx].on_ground && (s.mobs[idx].y - base_y) >= 0.50 { base_y + 1 } else { base_y };

    let probe_x = floor(nx + copysign(MOB_HALF_WIDTH, dx)) as i32;
    let probe_z = floor(nz + copysign(MOB_HALF_WIDTH, dz)) as i32;
    let blocked_feet = solid_at_footprint(w, nx, eff_y, nz, MOB_HALF_WIDTH);
    let blocked_head = solid_at_footprint(w, nx, eff_y + 1, nz, MOB_HALF_WIDTH);

    if !blocked_feet && !blocked_head {
        if eff_y > base_y && solid_at_footprint(w, nx, base_y, nz, MOB_HALF_WIDTH) {
            s.mobs[idx].y = base_y + 1;
            s.mobs[idx].vy = 0.0;
            s.mobs[idx].on_ground = true;
        }
        s.mobs[idx].stuck_ticks = 0;
        s.mobs[idx].x = nx;
        s.mobs[idx].z = nz;
        if s.mobs[idx].on_ground && s.mobs[idx].step_sound_cd <= 0 {
            s.mobs[idx].step_sound_cd = 12;
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Step, 0.15, 1.0);
        }
        return;
    }

    // Zombie-family door breaking on Hard difficulty (w.difficulty == 3).
    if blocked_feet && def.breaks_doors && w.difficulty >= 3 {
        let probe_blk = world::get_block(w, probe_x, base_y, probe_z);
        if pathfind::is_door_block(probe_blk) {
            world::set_block(w, probe_x, base_y, probe_z, blocks::AIR);
            if s.pending_door_breaks.len >= MAX_QUEUE_LEN { s.pending_door_breaks.clear(); }
            s.pending_door_breaks.push(QueuedDoorBreak { mob_id: s.mobs[idx].entity_id, x: probe_x, y: base_y, z: probe_z });
            push_sound(s, s.mobs[idx], def, sound::SoundKind.Attack, 1.0, 1.0);
            s.mobs[idx].stuck_ticks = 0;
            s.mobs[idx].x = nx;
            s.mobs[idx].z = nz;
            return;
        }
    }

    // Axis-independent wall sliding
    var slid = false;
    if abs(dx) > 0.0001 && !solid_at_footprint(w, nx, eff_y, s.mobs[idx].z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, eff_y + 1, s.mobs[idx].z, MOB_HALF_WIDTH) {
        s.mobs[idx].x = nx;
        slid = true;
    }
    if abs(dz) > 0.0001 && !solid_at_footprint(w, s.mobs[idx].x, eff_y, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, s.mobs[idx].x, eff_y + 1, nz, MOB_HALF_WIDTH) {
        s.mobs[idx].z = nz;
        slid = true;
    }

    // 1-block step-up jump
    if blocked_feet {
        let can_step_up = !solid_at_footprint(w, nx, base_y + 1, nz, MOB_HALF_WIDTH)
            && !solid_at_footprint(w, nx, base_y + 2, nz, MOB_HALF_WIDTH)
            && !solid_at_footprint(w, s.mobs[idx].x, base_y + 2, s.mobs[idx].z, MOB_HALF_WIDTH);
        if can_step_up && s.mobs[idx].jump_cooldown == 0 && (s.mobs[idx].on_ground || in_water) {
            jump_mob(s.mobs[idx]);
            s.mobs[idx].stuck_ticks = 0;
            return;
        }
        if !s.mobs[idx].on_ground && s.mobs[idx].vy > 0.0 && can_step_up {
            return;
        }
    }

    if slid {
        s.mobs[idx].stuck_ticks = 0;
        return;
    }

    s.mobs[idx].stuck_ticks++;
    if s.mobs[idx].stuck_ticks >= 4 {
        set_body_yaw(s.mobs[idx], (s.mobs[idx].yaw as f64) + 90.0);
        s.mobs[idx].stuck_ticks = 0;
    }
}

fn path_goal_stale(m: MobEntity&, gx: i32, gz: i32) -> bool {
    if m.path.len == 0 || m.path_idx >= (m.path.len as i32) { return true; }
    let last = m.path[m.path.len - 1];
    return abs(last.x - gx) > 2 || abs(last.z - gz) > 2;
}

fn replan_path(m: MobEntity&, def: MobDef, w: world::World&, gx: i32, gy: i32, gz: i32) {
    let sx = floor(m.x) as i32;
    let sy = floor(m.y) as i32;
    let sz = floor(m.z) as i32;
    let prof = pathfind::nav_profile_for_species(def.name);
    let res = pathfind::find_path_with_profile(w, sx, sy, sz, gx, gy, gz, 256, prof);
    m.path.clear();
    m.path_idx = 0;
    if res.found && res.nodes.len > 0 {
        let cap = if res.nodes.len < 48 { res.nodes.len } else { 48 };
        for i in cap {
            m.path.push(res.nodes[i]);
        }
        // Advance past starting cell so mob heads immediately toward waypoint 1.
        if m.path.len > 1 { m.path_idx = 1; }
        m.path_tick = 20;
    } else {
        m.path_tick = 10;
    }
}

fn navigate_to(s: Store&, idx: i64, def: MobDef, w: world::World&, tx: f64, ty: f64, tz: f64, speed: f64) {
    if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER {
        // Flying/hovering mobs glide smoothly in 3D toward target altitude.
        let dy = (ty + 1.5) - s.mobs[idx].y;
        let vstep = if dy > 0.12 { 0.12 } else if dy < -0.12 { -0.12 } else { dy };
        s.mobs[idx].y += vstep;
        step_horizontal(s, idx, def, w, tx - s.mobs[idx].x, tz - s.mobs[idx].z, speed, true);
        return;
    }

    let gx = floor(tx) as i32;
    let gy = floor(ty) as i32;
    let gz = floor(tz) as i32;
    if path_goal_stale(s.mobs[idx], gx, gz) || s.mobs[idx].path_tick <= 0 {
        replan_path(s.mobs[idx], def, w, gx, gy, gz);
    }

    var dx = tx - s.mobs[idx].x;
    var dz = tz - s.mobs[idx].z;
    if s.mobs[idx].path_idx < (s.mobs[idx].path.len as i32) {
        let wp = s.mobs[idx].path[s.mobs[idx].path_idx];
        let wx = wp.x + 0.5;
        let wz = wp.z + 0.5;
        let wdx = wx - s.mobs[idx].x;
        let wdz = wz - s.mobs[idx].z;
        if wdx * wdx + wdz * wdz < 0.35 {
            s.mobs[idx].path_idx++;
            if s.mobs[idx].path_idx < (s.mobs[idx].path.len as i32) {
                let nwp = s.mobs[idx].path[s.mobs[idx].path_idx];
                dx = (nwp.x + 0.5) - s.mobs[idx].x;
                dz = (nwp.z + 0.5) - s.mobs[idx].z;
                if nwp.y > (floor(s.mobs[idx].y) as i32) { jump_mob(s.mobs[idx]); }
            }
        } else {
            dx = wdx;
            dz = wdz;
            if wp.y > (floor(s.mobs[idx].y) as i32) { jump_mob(s.mobs[idx]); }
        }
    }
    step_horizontal(s, idx, def, w, dx, dz, speed, true);
}

fn flee_from(s: Store&, idx: i64, def: MobDef, w: world::World&, fx: f64, fz: f64, speed: f64, r: rng&) {
    if s.mobs[idx].walk_ticks <= 0 || s.mobs[idx].stuck_ticks >= 2 {
        let base_yaw = atan2(-(s.mobs[idx].x - fx), s.mobs[idx].z - fz) * RAD_TO_DEG;
        let spread = if (s.mobs[idx].ai_tick - s.mobs[idx].hurt_by_tick) <= 15 { 120.0 } else { 270.0 };
        let jitter = (r.rand_flt() - 0.5) * spread;
        s.mobs[idx].walk_ticks = 15 + (r.rand_int(22) as i32);
        set_body_yaw(s.mobs[idx], base_yaw + jitter);
        s.mobs[idx].head_yaw = s.mobs[idx].yaw;
        s.mobs[idx].head_pitch = 0.0;
    }
    s.mobs[idx].walk_ticks--;
    let rad = s.mobs[idx].yaw * DEG_TO_RAD;
    step_horizontal(s, idx, def, w, -sin(rad), cos(rad), speed, true);
    s.mobs[idx].head_yaw = s.mobs[idx].yaw;
}

fn wander_step(s: Store&, idx: i64, def: MobDef, w: world::World&, r: rng&) {
    let walk_chance = if s.mobs[idx].baby && !def.hostile { 0.03 } else { 0.0125 };
    let walk_len: i32 = if s.mobs[idx].baby && !def.hostile { 40 } else { 80 };
    let walk_jitter = if s.mobs[idx].baby && !def.hostile { 80 } else { 160 };

    if s.mobs[idx].baby && !def.hostile && s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 && r.rand_flt() < 0.01 {
        jump_mob(s.mobs[idx]);
    }
    if s.mobs[idx].walk_ticks <= 0 && r.rand_flt() < walk_chance {
        s.mobs[idx].walk_ticks = walk_len + (r.rand_int(walk_jitter) as i32);
        set_body_yaw(s.mobs[idx], r.rand_flt() * 360.0 - 180.0);
    }

    // Slime / Magma Cube hop rhythm
    if def.movement_mode == MOVE_HOP && s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 {
        let jump_every: i32 = if s.mobs[idx].size >= 4 { 20 } else if s.mobs[idx].size == 3 { 14 } else if s.mobs[idx].size == 2 { 10 } else { 6 };
        if s.mobs[idx].hop_cd <= 0 {
            s.mobs[idx].hop_cd = jump_every;
            jump_mob(s.mobs[idx]);
        }
    }

    if s.mobs[idx].walk_ticks > 0 {
        let rad = s.mobs[idx].yaw * DEG_TO_RAD;
        let dx = -sin(rad);
        let dz = cos(rad);
        // WaterAvoidingRandomStrollGoal: avoid walking off >2-block cliffs or into water when dry.
        if def.movement_mode != MOVE_SWIM && def.movement_mode != MOVE_FLY && def.movement_mode != MOVE_HOVER {
            let ahead_x = floor(s.mobs[idx].x + dx * 0.8) as i32;
            let ahead_z = floor(s.mobs[idx].z + dz * 0.8) as i32;
            let fy = floor(s.mobs[idx].y) as i32;
            let in_water_now = world::get_block(w, floor(s.mobs[idx].x) as i32, fy, floor(s.mobs[idx].z) as i32) == blocks::WATER;
            let ahead_water = world::get_block(w, ahead_x, fy, ahead_z) == blocks::WATER
                || world::get_block(w, ahead_x, fy - 1, ahead_z) == blocks::WATER;
            let has_ground = blocks::is_solid(world::get_block(w, ahead_x, fy, ahead_z))
                || blocks::is_solid(world::get_block(w, ahead_x, fy - 1, ahead_z))
                || blocks::is_solid(world::get_block(w, ahead_x, fy - 2, ahead_z));
            if (!in_water_now && ahead_water) || (!in_water_now && !has_ground) {
                set_body_yaw(s.mobs[idx], (s.mobs[idx].yaw as f64) + 120.0 + r.rand_flt() * 120.0);
                s.mobs[idx].walk_ticks = 0;
                return;
            }
        }
        s.mobs[idx].walk_ticks--;
        s.mobs[idx].wander_dx = dx * def.wander_speed * SPEED_TO_BLOCKS_PER_TICK;
        s.mobs[idx].wander_dz = dz * def.wander_speed * SPEED_TO_BLOCKS_PER_TICK;
        step_horizontal(s, idx, def, w, dx, dz, def.wander_speed, true);
    }
}
