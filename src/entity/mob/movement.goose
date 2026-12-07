// Mob horizontal locomotion, path replanning, navigation, fleeing, and wandering.
namespace mob;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.pathfind;
import entity.sound;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.lifecycle;
import entity.mob.physics;

fn step_horizontal(s: Store&, idx: i64, def: MobDef, w: world::World&, dx: f64, dz: f64, speed: f64, face: bool) {
    if idx < 0 || idx >= s.mobs.len { return; }
    let m .= s.mobs[idx];
    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z)
        || !is_finite(dx) || !is_finite(dz) || !is_finite(speed) || speed <= 0.0 {
        return;
    }
    let dl = sqrt(dx * dx + dz * dz);
    if !is_finite(dl) || dl < 0.0001 { return; }

    var step = speed * SPEED_TO_BLOCKS_PER_TICK;
    if m.baby { step *= 1.5; }
    if !is_finite(step) || step <= 0.0 { return; }

    if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER {
        let nx = m.x + (dx / dl) * step;
        let nz = m.z + (dz / dl) * step;
        if is_finite(nx) && is_finite(nz) {
            m.x = nx;
            m.z = nz;
        }
        let min_y = mob_dim_min_y(m.dim);
        let max_y = mob_fly_max_y(m, def);
        if m.y > max_y { m.y = max_y; }
        else if m.y < min_y { m.y = min_y; }
        if face {
            set_body_yaw(m, atan2(-dx, dz) * RAD_TO_DEG);
        }
        return;
    }

    let fx = clamp_floor_i32(m.x);
    let fy = clamp_floor_i32(m.y);
    let fz = clamp_floor_i32(m.z);
    let feet_blk = world::get_block_dim(w, m.dim, fx, fy, fz);
    let mid_blk = world::get_block_dim(w, m.dim, fx, clamp_floor_i32(m.y + 0.4), fz);
    let in_water = is_block_wet(feet_blk) || is_block_wet(mid_blk);
    let in_lava = !in_water && (blocks::is_lava(feet_blk) || blocks::is_lava(mid_blk));
    if in_water && def.movement_mode != MOVE_SWIM {
        if !def.can_float || def.species_id == MOB_IRON_GOLEM {
            step *= 0.65;
        } else {
            step *= 0.55;
        }
    } else if in_lava {
        step *= LAVA_DRAG;
    }
    if !m.on_ground && !in_water && !in_lava && m.fall_distance > 1.5 {
        return;
    }

    let nx = m.x + (dx / dl) * step;
    let nz = m.z + (dz / dl) * step;
    if face {
        let target_yaw = atan2(-dx, dz) * RAD_TO_DEG;
        set_body_yaw(m, approach_angle(m.yaw, target_yaw, 30.0));
    }

    let base_y = clamp_floor_i32(m.y);
    if def.movement_mode == MOVE_CLIMB {
        if solid_at_footprint_dim(w, m.dim, nx, base_y, nz, MOB_HALF_WIDTH) || solid_at_footprint_dim(w, m.dim, nx, base_y + 1, nz, MOB_HALF_WIDTH) {
            if m.jump_cooldown == 0 {
                m.vy = 0.32;
                m.on_ground = false;
            }
        }
    }

    // Only clear a 1-block ledge once the mob has actually risen near or above the top of the block
    // (vanilla jump apex is ~1.25 blocks), and let gravity land it smoothly without snapping y upward.
    let eff_y = if !m.on_ground && (m.y - base_y) >= 0.95 { base_y + 1 } else { base_y };

    let probe_x = clamp_floor_i32(nx + copysign(MOB_HALF_WIDTH, dx));
    let probe_z = clamp_floor_i32(nz + copysign(MOB_HALF_WIDTH, dz));
    let blocked_feet = solid_at_footprint_dim(w, m.dim, nx, eff_y, nz, MOB_HALF_WIDTH);
    let blocked_head = solid_at_footprint_dim(w, m.dim, nx, eff_y + 1, nz, MOB_HALF_WIDTH);

    if !blocked_feet && !blocked_head {
        m.stuck_ticks = 0;
        m.x = nx;
        m.z = nz;
        if m.on_ground && m.step_sound_cd <= 0 {
            m.step_sound_cd = 12;
            push_sound(s, m, def, sound::SoundKind.Step, 0.15, 1.0);
        }
        return;
    }

    // Zombie-family door breaking on Hard difficulty (w.difficulty == 3).
    if blocked_feet && def.breaks_doors && w.difficulty >= 3 {
        let probe_blk = world::get_block_dim(w, m.dim, probe_x, base_y, probe_z);
        if pathfind::is_door_block(probe_blk) {
            world::set_block_dim(w, m.dim, probe_x, base_y, probe_z, blocks::AIR);
            if s.pending_door_breaks.len >= MAX_QUEUE_LEN { s.pending_door_breaks.clear(); }
            s.pending_door_breaks.push(QueuedDoorBreak { mob_id: m.entity_id, x: probe_x, y: base_y, z: probe_z, dim: m.dim });
            if s.pending_sounds.len >= MAX_QUEUE_LEN { s.pending_sounds.clear(); }
            s.pending_sounds.push(sound::make_emit_dim(
                m.entity_id,
                sound::SoundKind.Attack,
                "minecraft:entity.zombie.break_wooden_door",
                def.name,
                1.0,
                1.0,
                m.x,
                m.y,
                m.z,
                m.dim,
            ));
            m.stuck_ticks = 0;
            m.x = nx;
            m.z = nz;
            return;
        }
    }

    // Axis-independent wall sliding
    var slid = false;
    if abs(dx) > 0.0001 && !solid_at_footprint_dim(w, m.dim, nx, eff_y, m.z, MOB_HALF_WIDTH) && !solid_at_footprint_dim(w, m.dim, nx, eff_y + 1, m.z, MOB_HALF_WIDTH) {
        m.x = nx;
        slid = true;
    }
    if abs(dz) > 0.0001 && !solid_at_footprint_dim(w, m.dim, m.x, eff_y, nz, MOB_HALF_WIDTH) && !solid_at_footprint_dim(w, m.dim, m.x, eff_y + 1, nz, MOB_HALF_WIDTH) {
        m.z = nz;
        slid = true;
    }

    // 1-block step-up (direct step for >=1.0 step-height mobs like Horse/Iron Golem; jump for 0.6-step land mobs)
    if blocked_feet {
        let can_step_up = !solid_at_footprint_dim(w, m.dim, nx, base_y + 1, nz, MOB_HALF_WIDTH)
            && !solid_at_footprint_dim(w, m.dim, nx, base_y + 2, nz, MOB_HALF_WIDTH)
            && !solid_at_footprint_dim(w, m.dim, m.x, base_y + 2, m.z, MOB_HALF_WIDTH);
        if can_step_up && m.on_ground && mob_step_height(def) >= 1.0 {
            m.x = nx;
            m.z = nz;
            m.y = base_y + 1;
            m.vy = 0.0;
            m.stuck_ticks = 0;
            return;
        }
        if can_step_up && m.jump_cooldown == 0 {
            if m.on_ground {
                jump_mob(m);
                m.stuck_ticks = 0;
                return;
            } else if in_water && def.can_float && def.species_id != MOB_IRON_GOLEM && def.movement_mode != MOVE_SWIM {
                // Vanilla shoreline hop-out: allows floating land mobs to climb onto a 1-block dry bank.
                m.vy = 0.30;
                m.on_ground = false;
                m.jump_cooldown = 8;
                m.stuck_ticks = 0;
                return;
            }
        }
        if !m.on_ground && m.vy > 0.0 && can_step_up {
            return;
        }
    }

    if slid {
        m.stuck_ticks = 0;
        return;
    }

    m.stuck_ticks++;
    if m.stuck_ticks >= 4 {
        set_body_yaw(m, (m.yaw as f64) + 90.0);
        m.stuck_ticks = 0;
    }
}

fn path_goal_stale(s: Store&, idx: i64, gx: i32, gz: i32) -> bool {
    if idx < 0 || idx >= s.mobs.len { return true; }
    let m .= s.mobs[idx];
    let slot = m.path_slot;
    if slot < 0 || slot >= s.paths.len { return true; }
    let pnodes .= s.paths[slot].nodes;
    let plen = pnodes.len;
    if plen == 0 || m.path_idx >= plen { return true; }
    let last = pnodes[plen - 1];
    return abs(last.x - gx) > 2 || abs(last.z - gz) > 2;
}

fn replan_path_with_scratch(s: Store&, idx: i64, def: MobDef, w: world::World&, gx: i32, gy: i32, gz: i32, sc: pathfind::AStarScratch&) {
    if idx < 0 || idx >= s.mobs.len { return; }
    let m .= s.mobs[idx];
    let sx = clamp_floor_i32(m.x);
    let sy = clamp_floor_i32(m.y);
    let sz = clamp_floor_i32(m.z);
    let prof = pathfind::nav_profile_for_species(def.name);
    let found, _, _ = pathfind::find_path_into_scratch_dim(w, m.dim, sx, sy, sz, gx, gy, gz, 256, prof, sc);
    m.path_idx = 0;
    if found && sc.smoothed.len > 0 {
        var slot = m.path_slot;
        if slot < 0 || slot >= s.paths.len {
            slot = alloc_mob_path(s);
            m.path_slot = slot;
        } else {
            s.paths[slot].nodes.clear();
        }
        if slot >= 0 && slot < s.paths.len {
            let pnodes .= s.paths[slot].nodes;
            let cap = if sc.smoothed.len < 48 { sc.smoothed.len } else { 48 };
            for i in cap {
                pnodes.push(sc.smoothed[i]);
            }
            // Advance past starting cell so mob heads immediately toward waypoint 1.
            if pnodes.len > 1 { m.path_idx = 1; }
        }
        m.path_tick = 20;
    } else {
        release_mob_path(s, idx);
        m.path_tick = 10;
    }
}

fn replan_path(s: Store&, idx: i64, def: MobDef, w: world::World&, gx: i32, gy: i32, gz: i32) {
    var sc = pathfind::AStarScratch {};
    replan_path_with_scratch(s, idx, def, w, gx, gy, gz, sc);
}

fn navigate_to_with_scratch(
    s:     Store&,
    idx:   i64,
    def:   MobDef,
    w:     world::World&,
    tx:    f64,
    ty:    f64,
    tz:    f64,
    speed: f64,
    sc:    pathfind::AStarScratch&,
) {
    if idx < 0 || idx >= s.mobs.len { return; }
    let m .= s.mobs[idx];
    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z)
        || !is_finite(tx) || !is_finite(ty) || !is_finite(tz) || !is_finite(speed) {
        return;
    }
    if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER {
        // Flying/hovering mobs glide smoothly in 3D toward target altitude within dimension Y bounds.
        let min_y = mob_dim_min_y(m.dim);
        let max_y = mob_fly_max_y(m, def);
        var goal_y = ty + 1.5;
        if goal_y > max_y { goal_y = max_y; }
        else if goal_y < min_y { goal_y = min_y; }
        let dy = goal_y - m.y;
        let vstep = if dy > 0.12 { 0.12 } else if dy < -0.12 { -0.12 } else { dy };
        if is_finite(vstep) {
            m.y += vstep;
        }
        if m.y > max_y { m.y = max_y; }
        else if m.y < min_y { m.y = min_y; }
        step_horizontal(s, idx, def, w, tx - m.x, tz - m.z, speed, true);
        return;
    }

    if def.movement_mode == MOVE_SWIM {
        let fx = clamp_floor_i32(m.x);
        let fy = clamp_floor_i32(m.y);
        let fz = clamp_floor_i32(m.z);
        let in_water = is_block_wet(world::get_block_dim(w, m.dim, fx, fy, fz))
            || is_block_wet(world::get_block_dim(w, m.dim, fx, clamp_floor_i32(m.y + 0.4), fz));
        if in_water {
            // Aquatic 3D swimming: adjust vertical velocity smoothly toward target without bouncing out of water.
            let dy = ty - m.y;
            var dv = dy * 0.08;
            if dv > 0.04 { dv = 0.04; } else if dv < -0.04 { dv = -0.04; }
            if !is_finite(m.vy) { m.vy = 0.0; }
            m.vy += dv;
            if m.vy > 0.12 { m.vy = 0.12; }
            else if m.vy < -0.12 { m.vy = -0.12; }
            step_horizontal(s, idx, def, w, tx - m.x, tz - m.z, speed, true);
            return;
        }
    }

    let gx = clamp_floor_i32(tx);
    let gy = clamp_floor_i32(ty);
    let gz = clamp_floor_i32(tz);
    if path_goal_stale(s, idx, gx, gz) || m.path_tick <= 0 {
        replan_path_with_scratch(s, idx, def, w, gx, gy, gz, sc);
    }

    var dx = tx - m.x;
    var dz = tz - m.z;
    let slot = m.path_slot;
    if slot >= 0 && slot < s.paths.len {
        let pnodes .= s.paths[slot].nodes;
        let pidx = m.path_idx as i64;
        if pidx >= 0 && pidx < pnodes.len {
            let wp = pnodes[pidx];
            let wx = wp.x + 0.5;
            let wz = wp.z + 0.5;
            let wdx = wx - m.x;
            let wdz = wz - m.z;
            if wdx * wdx + wdz * wdz < 0.35 {
                m.path_idx++;
                let npidx = m.path_idx as i64;
                if npidx >= 0 && npidx < pnodes.len {
                    let nwp = pnodes[npidx];
                    dx = (nwp.x + 0.5) - m.x;
                    dz = (nwp.z + 0.5) - m.z;
                    if nwp.y > (floor(m.y) as i32) { jump_mob(m); }
                }
            } else {
                dx = wdx;
                dz = wdz;
                if wp.y > (floor(m.y) as i32) { jump_mob(m); }
            }
        }
    }
    step_horizontal(s, idx, def, w, dx, dz, speed, true);
}

fn navigate_to(s: Store&, idx: i64, def: MobDef, w: world::World&, tx: f64, ty: f64, tz: f64, speed: f64) {
    var sc = pathfind::AStarScratch {};
    navigate_to_with_scratch(s, idx, def, w, tx, ty, tz, speed, sc);
}

fn flee_from(s: Store&, idx: i64, def: MobDef, w: world::World&, fx: f64, fz: f64, speed: f64, r: rng&) {
    if idx < 0 || idx >= s.mobs.len { return; }
    let m .= s.mobs[idx];
    if m.walk_ticks <= 0 || m.stuck_ticks >= 2 {
        let base_yaw = atan2(-(m.x - fx), m.z - fz) * RAD_TO_DEG;
        let spread = if (m.ai_tick - m.hurt_by_tick) <= 15 { 120.0 } else { 270.0 };
        let jitter = (r.rand_flt() - 0.5) * spread;
        m.walk_ticks = 15 + (r.rand_int(22) as i32);
        set_body_yaw(m, base_yaw + jitter);
        m.head_yaw = m.yaw;
        m.head_pitch = 0.0;
    }
    m.walk_ticks--;
    let rad = m.yaw * DEG_TO_RAD;
    step_horizontal(s, idx, def, w, -sin(rad), cos(rad), speed, true);
    m.head_yaw = m.yaw;
}

fn wander_step(s: Store&, idx: i64, def: MobDef, w: world::World&, r: rng&) {
    if idx < 0 || idx >= s.mobs.len { return; }
    let m .= s.mobs[idx];
    if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) { return; }
    let fx0 = clamp_floor_i32(m.x);
    let fy0 = clamp_floor_i32(m.y);
    let fz0 = clamp_floor_i32(m.z);
    let in_water_cur = is_block_wet(world::get_block_dim(w, m.dim, fx0, fy0, fz0))
        || is_block_wet(world::get_block_dim(w, m.dim, fx0, clamp_floor_i32(m.y + 0.4), fz0));

    // Pure aquatic fish/sea mobs (non-undead MOVE_SWIM) flop helplessly on dry land.
    if def.movement_mode == MOVE_SWIM && !def.is_undead && !in_water_cur {
        if m.on_ground && m.jump_cooldown == 0 && r.rand_flt() < 0.25 {
            m.vy = 0.28;
            m.on_ground = false;
            m.jump_cooldown = 10;
            set_body_yaw(m, r.rand_flt() * 360.0 - 180.0);
            let rad = m.yaw * DEG_TO_RAD;
            try_nudge_xz(m, w, -sin(rad) * 0.15, cos(rad) * 0.15);
        }
        return;
    }

    if m.wander_timer > 0 {
        m.wander_timer--;
        return;
    }

    let walk_chance = if m.baby && !def.hostile { 0.03 } else if def.movement_mode == MOVE_SWIM && in_water_cur { 0.04 } else { 0.015 };
    let walk_len: i32 = if m.baby && !def.hostile { 30 } else { 40 };
    let walk_jitter = if m.baby && !def.hostile { 50 } else { 70 };

    if m.baby && !def.hostile && m.on_ground && m.jump_cooldown == 0 && r.rand_flt() < 0.01 {
        jump_mob(m);
    }
    if m.walk_ticks <= 0 && r.rand_flt() < walk_chance {
        m.walk_ticks = walk_len + (r.rand_int(walk_jitter) as i32);
        set_body_yaw(m, r.rand_flt() * 360.0 - 180.0);
    }

    // Slime / Magma Cube hop rhythm
    if def.movement_mode == MOVE_HOP && m.on_ground && m.jump_cooldown == 0 {
        let jump_every: i16 = if m.size >= 4 { 20 } else if m.size == 3 { 14 } else if m.size == 2 { 10 } else { 6 };
        if m.hop_cd <= 0 {
            m.hop_cd = jump_every;
            jump_mob(m);
        }
    }

    if m.walk_ticks > 0 {
        let rad = m.yaw * DEG_TO_RAD;
        let dx = -sin(rad);
        let dz = cos(rad);
        // Aquatic 3D wandering: keep inside water and smoothly adjust depth without breaching the surface.
        if def.movement_mode == MOVE_SWIM && in_water_cur {
            let ahead_x = floor(m.x + dx * 0.9) as i32;
            let ahead_z = floor(m.z + dz * 0.9) as i32;
            let ahead_wet = is_block_wet(world::get_block_dim(w, m.dim, ahead_x, fy0, ahead_z))
                || is_block_wet(world::get_block_dim(w, m.dim, ahead_x, fy0 + 1, ahead_z));
            if !ahead_wet {
                set_body_yaw(m, (m.yaw as f64) + 120.0 + r.rand_flt() * 120.0);
                m.walk_ticks = 0;
                return;
            }
            let above_wet = is_block_wet(world::get_block_dim(w, m.dim, fx0, fy0 + 2, fz0));
            let below_solid = blocks::is_solid(world::get_block_dim(w, m.dim, fx0, fy0 - 1, fz0));
            if !above_wet {
                m.vy -= 0.015;
            } else if below_solid {
                m.vy += 0.015;
            } else if r.rand_flt() < 0.08 {
                m.vy += (r.rand_flt() - 0.5) * 0.04;
            }
            if m.vy > 0.06 { m.vy = 0.06; }
            else if m.vy < -0.06 { m.vy = -0.06; }
        }
        // WaterAvoidingRandomStrollGoal: avoid walking off >2-block cliffs, into lava, or into water when dry.
        if def.movement_mode != MOVE_SWIM && def.movement_mode != MOVE_FLY && def.movement_mode != MOVE_HOVER {
            let ahead_x = clamp_floor_i32(m.x + dx * 0.8);
            let ahead_z = clamp_floor_i32(m.z + dz * 0.8);
            let ahead_b0 = world::get_block_dim(w, m.dim, ahead_x, fy0, ahead_z);
            let ahead_b1 = world::get_block_dim(w, m.dim, ahead_x, fy0 - 1, ahead_z);
            let ahead_water = is_block_wet(ahead_b0) || is_block_wet(ahead_b1);
            let in_lava_cur = blocks::is_lava(world::get_block_dim(w, m.dim, fx0, fy0, fz0));
            let ahead_lava = blocks::is_lava(ahead_b0) || blocks::is_lava(ahead_b1);
            let has_ground = blocks::is_solid(ahead_b0)
                || blocks::is_solid(ahead_b1)
                || blocks::is_solid(world::get_block_dim(w, m.dim, ahead_x, fy0 - 2, ahead_z));
            if (!in_water_cur && ahead_water) || (!in_lava_cur && ahead_lava) || (!in_water_cur && !has_ground) {
                set_body_yaw(m, (m.yaw as f64) + 120.0 + r.rand_flt() * 120.0);
                m.walk_ticks = 0;
                m.wander_timer = 15 + (r.rand_int(35) as i16);
                return;
            }
        }
        m.walk_ticks--;
        if m.walk_ticks == 0 && def.movement_mode != MOVE_SWIM {
            // Brief natural idle pause between strolls so mobs look around instead of walking non-stop.
            m.wander_timer = 20 + (r.rand_int(60) as i16);
        }
        m.wander_dx = dx * def.wander_speed * SPEED_TO_BLOCKS_PER_TICK;
        m.wander_dz = dz * def.wander_speed * SPEED_TO_BLOCKS_PER_TICK;
        step_horizontal(s, idx, def, w, dx, dz, def.wander_speed, true);
    }
}
