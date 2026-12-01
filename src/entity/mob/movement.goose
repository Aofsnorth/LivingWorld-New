// Mob horizontal locomotion, path replanning, navigation, fleeing, and wandering.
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
import entity.mob.physics;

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
    let feet_blk = world::get_block(w, fx, fy, fz);
    let mid_blk = world::get_block(w, fx, floor(s.mobs[idx].y + 0.4) as i32, fz);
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
    if !s.mobs[idx].on_ground && !in_water && !in_lava && s.mobs[idx].fall_distance > 1.5 {
        return;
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

    // Only clear a 1-block ledge once the mob has actually risen near or above the top of the block
    // (vanilla jump apex is ~1.25 blocks), and let gravity land it smoothly without snapping y upward.
    let eff_y = if !s.mobs[idx].on_ground && (s.mobs[idx].y - base_y) >= 0.95 { base_y + 1 } else { base_y };

    let probe_x = floor(nx + copysign(MOB_HALF_WIDTH, dx)) as i32;
    let probe_z = floor(nz + copysign(MOB_HALF_WIDTH, dz)) as i32;
    let blocked_feet = solid_at_footprint(w, nx, eff_y, nz, MOB_HALF_WIDTH);
    let blocked_head = solid_at_footprint(w, nx, eff_y + 1, nz, MOB_HALF_WIDTH);

    if !blocked_feet && !blocked_head {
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
            if s.pending_sounds.len >= MAX_QUEUE_LEN { s.pending_sounds.clear(); }
            s.pending_sounds.push(sound::make_emit(
                s.mobs[idx].entity_id,
                sound::SoundKind.Attack,
                "minecraft:entity.zombie.break_wooden_door",
                def.name,
                1.0,
                1.0,
                s.mobs[idx].x,
                s.mobs[idx].y,
                s.mobs[idx].z,
            ));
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

    // 1-block step-up (direct step for >=1.0 step-height mobs like Horse/Iron Golem; jump for 0.6-step land mobs)
    if blocked_feet {
        let can_step_up = !solid_at_footprint(w, nx, base_y + 1, nz, MOB_HALF_WIDTH)
            && !solid_at_footprint(w, nx, base_y + 2, nz, MOB_HALF_WIDTH)
            && !solid_at_footprint(w, s.mobs[idx].x, base_y + 2, s.mobs[idx].z, MOB_HALF_WIDTH);
        if can_step_up && s.mobs[idx].on_ground && mob_step_height(def) >= 1.0 {
            s.mobs[idx].x = nx;
            s.mobs[idx].z = nz;
            s.mobs[idx].y = base_y + 1;
            s.mobs[idx].vy = 0.0;
            s.mobs[idx].stuck_ticks = 0;
            return;
        }
        if can_step_up && s.mobs[idx].jump_cooldown == 0 {
            if s.mobs[idx].on_ground {
                jump_mob(s.mobs[idx]);
                s.mobs[idx].stuck_ticks = 0;
                return;
            } else if in_water && def.can_float && def.species_id != MOB_IRON_GOLEM && def.movement_mode != MOVE_SWIM {
                // Vanilla shoreline hop-out: allows floating land mobs to climb onto a 1-block dry bank.
                s.mobs[idx].vy = 0.30;
                s.mobs[idx].on_ground = false;
                s.mobs[idx].jump_cooldown = 8;
                s.mobs[idx].stuck_ticks = 0;
                return;
            }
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

fn path_goal_stale(s: Store&, idx: i64, gx: i32, gz: i32) -> bool {
    let slot = s.mobs[idx].path_slot;
    if slot < 0 || slot >= s.paths.len { return true; }
    let plen = s.paths[slot].nodes.len;
    if plen == 0 || s.mobs[idx].path_idx >= plen { return true; }
    let last = s.paths[slot].nodes[plen - 1];
    return abs(last.x - gx) > 2 || abs(last.z - gz) > 2;
}

fn replan_path_with_scratch(s: Store&, idx: i64, def: MobDef, w: world::World&, gx: i32, gy: i32, gz: i32, sc: pathfind::AStarScratch&) {
    let sx = floor(s.mobs[idx].x) as i32;
    let sy = floor(s.mobs[idx].y) as i32;
    let sz = floor(s.mobs[idx].z) as i32;
    let prof = pathfind::nav_profile_for_species(def.name);
    let found, _, _ = pathfind::find_path_into_scratch(w, sx, sy, sz, gx, gy, gz, 256, prof, sc);
    s.mobs[idx].path_idx = 0;
    if found && sc.smoothed.len > 0 {
        var slot = s.mobs[idx].path_slot;
        if slot < 0 || slot >= s.paths.len {
            slot = alloc_mob_path(s);
            s.mobs[idx].path_slot = slot;
        } else {
            s.paths[slot].nodes.clear();
        }
        let cap = if sc.smoothed.len < 48 { sc.smoothed.len } else { 48 };
        for i in cap {
            s.paths[slot].nodes.push(sc.smoothed[i]);
        }
        // Advance past starting cell so mob heads immediately toward waypoint 1.
        if s.paths[slot].nodes.len > 1 { s.mobs[idx].path_idx = 1; }
        s.mobs[idx].path_tick = 20;
    } else {
        release_mob_path(s, idx);
        s.mobs[idx].path_tick = 10;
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
    if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER {
        // Flying/hovering mobs glide smoothly in 3D toward target altitude.
        let dy = (ty + 1.5) - s.mobs[idx].y;
        let vstep = if dy > 0.12 { 0.12 } else if dy < -0.12 { -0.12 } else { dy };
        s.mobs[idx].y += vstep;
        step_horizontal(s, idx, def, w, tx - s.mobs[idx].x, tz - s.mobs[idx].z, speed, true);
        return;
    }

    if def.movement_mode == MOVE_SWIM {
        let fx = floor(s.mobs[idx].x) as i32;
        let fy = floor(s.mobs[idx].y) as i32;
        let fz = floor(s.mobs[idx].z) as i32;
        let in_water = is_block_wet(world::get_block(w, fx, fy, fz))
            || is_block_wet(world::get_block(w, fx, floor(s.mobs[idx].y + 0.4) as i32, fz));
        if in_water {
            // Aquatic 3D swimming: adjust vertical velocity smoothly toward target without bouncing out of water.
            let dy = ty - s.mobs[idx].y;
            var dv = dy * 0.08;
            if dv > 0.04 { dv = 0.04; } else if dv < -0.04 { dv = -0.04; }
            s.mobs[idx].vy += dv;
            if s.mobs[idx].vy > 0.12 { s.mobs[idx].vy = 0.12; }
            else if s.mobs[idx].vy < -0.12 { s.mobs[idx].vy = -0.12; }
            step_horizontal(s, idx, def, w, tx - s.mobs[idx].x, tz - s.mobs[idx].z, speed, true);
            return;
        }
    }

    let gx = floor(tx) as i32;
    let gy = floor(ty) as i32;
    let gz = floor(tz) as i32;
    if path_goal_stale(s, idx, gx, gz) || s.mobs[idx].path_tick <= 0 {
        replan_path_with_scratch(s, idx, def, w, gx, gy, gz, sc);
    }

    var dx = tx - s.mobs[idx].x;
    var dz = tz - s.mobs[idx].z;
    let slot = s.mobs[idx].path_slot;
    if slot >= 0 && slot < s.paths.len && s.mobs[idx].path_idx < s.paths[slot].nodes.len {
        let wp = s.paths[slot].nodes[s.mobs[idx].path_idx];
        let wx = wp.x + 0.5;
        let wz = wp.z + 0.5;
        let wdx = wx - s.mobs[idx].x;
        let wdz = wz - s.mobs[idx].z;
        if wdx * wdx + wdz * wdz < 0.35 {
            s.mobs[idx].path_idx++;
            if s.mobs[idx].path_idx < s.paths[slot].nodes.len {
                let nwp = s.paths[slot].nodes[s.mobs[idx].path_idx];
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

fn navigate_to(s: Store&, idx: i64, def: MobDef, w: world::World&, tx: f64, ty: f64, tz: f64, speed: f64) {
    var sc = pathfind::AStarScratch {};
    navigate_to_with_scratch(s, idx, def, w, tx, ty, tz, speed, sc);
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
    let fx0 = floor(s.mobs[idx].x) as i32;
    let fy0 = floor(s.mobs[idx].y) as i32;
    let fz0 = floor(s.mobs[idx].z) as i32;
    let in_water_cur = is_block_wet(world::get_block(w, fx0, fy0, fz0))
        || is_block_wet(world::get_block(w, fx0, floor(s.mobs[idx].y + 0.4) as i32, fz0));

    // Pure aquatic fish/sea mobs (non-undead MOVE_SWIM) flop helplessly on dry land.
    if def.movement_mode == MOVE_SWIM && !def.is_undead && !in_water_cur {
        if s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 && r.rand_flt() < 0.25 {
            s.mobs[idx].vy = 0.28;
            s.mobs[idx].on_ground = false;
            s.mobs[idx].jump_cooldown = 10;
            set_body_yaw(s.mobs[idx], r.rand_flt() * 360.0 - 180.0);
            let rad = s.mobs[idx].yaw * DEG_TO_RAD;
            try_nudge_xz(s.mobs[idx], w, -sin(rad) * 0.15, cos(rad) * 0.15);
        }
        return;
    }

    if s.mobs[idx].wander_timer > 0 {
        s.mobs[idx].wander_timer--;
        return;
    }

    let walk_chance = if s.mobs[idx].baby && !def.hostile { 0.03 } else if def.movement_mode == MOVE_SWIM && in_water_cur { 0.04 } else { 0.015 };
    let walk_len: i32 = if s.mobs[idx].baby && !def.hostile { 30 } else { 40 };
    let walk_jitter = if s.mobs[idx].baby && !def.hostile { 50 } else { 70 };

    if s.mobs[idx].baby && !def.hostile && s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 && r.rand_flt() < 0.01 {
        jump_mob(s.mobs[idx]);
    }
    if s.mobs[idx].walk_ticks <= 0 && r.rand_flt() < walk_chance {
        s.mobs[idx].walk_ticks = walk_len + (r.rand_int(walk_jitter) as i32);
        set_body_yaw(s.mobs[idx], r.rand_flt() * 360.0 - 180.0);
    }

    // Slime / Magma Cube hop rhythm
    if def.movement_mode == MOVE_HOP && s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 {
        let jump_every: i16 = if s.mobs[idx].size >= 4 { 20 } else if s.mobs[idx].size == 3 { 14 } else if s.mobs[idx].size == 2 { 10 } else { 6 };
        if s.mobs[idx].hop_cd <= 0 {
            s.mobs[idx].hop_cd = jump_every;
            jump_mob(s.mobs[idx]);
        }
    }

    if s.mobs[idx].walk_ticks > 0 {
        let rad = s.mobs[idx].yaw * DEG_TO_RAD;
        let dx = -sin(rad);
        let dz = cos(rad);
        // Aquatic 3D wandering: keep inside water and smoothly adjust depth without breaching the surface.
        if def.movement_mode == MOVE_SWIM && in_water_cur {
            let ahead_x = floor(s.mobs[idx].x + dx * 0.9) as i32;
            let ahead_z = floor(s.mobs[idx].z + dz * 0.9) as i32;
            let ahead_wet = is_block_wet(world::get_block(w, ahead_x, fy0, ahead_z))
                || is_block_wet(world::get_block(w, ahead_x, fy0 + 1, ahead_z));
            if !ahead_wet {
                set_body_yaw(s.mobs[idx], (s.mobs[idx].yaw as f64) + 120.0 + r.rand_flt() * 120.0);
                s.mobs[idx].walk_ticks = 0;
                return;
            }
            let above_wet = is_block_wet(world::get_block(w, fx0, fy0 + 2, fz0));
            let below_solid = blocks::is_solid(world::get_block(w, fx0, fy0 - 1, fz0));
            if !above_wet {
                s.mobs[idx].vy -= 0.015;
            } else if below_solid {
                s.mobs[idx].vy += 0.015;
            } else if r.rand_flt() < 0.08 {
                s.mobs[idx].vy += (r.rand_flt() - 0.5) * 0.04;
            }
            if s.mobs[idx].vy > 0.06 { s.mobs[idx].vy = 0.06; }
            else if s.mobs[idx].vy < -0.06 { s.mobs[idx].vy = -0.06; }
        }
        // WaterAvoidingRandomStrollGoal: avoid walking off >2-block cliffs or into water when dry.
        if def.movement_mode != MOVE_SWIM && def.movement_mode != MOVE_FLY && def.movement_mode != MOVE_HOVER {
            let ahead_x = floor(s.mobs[idx].x + dx * 0.8) as i32;
            let ahead_z = floor(s.mobs[idx].z + dz * 0.8) as i32;
            let ahead_water = is_block_wet(world::get_block(w, ahead_x, fy0, ahead_z))
                || is_block_wet(world::get_block(w, ahead_x, fy0 - 1, ahead_z));
            let has_ground = blocks::is_solid(world::get_block(w, ahead_x, fy0, ahead_z))
                || blocks::is_solid(world::get_block(w, ahead_x, fy0 - 1, ahead_z))
                || blocks::is_solid(world::get_block(w, ahead_x, fy0 - 2, ahead_z));
            if (!in_water_cur && ahead_water) || (!in_water_cur && !has_ground) {
                set_body_yaw(s.mobs[idx], (s.mobs[idx].yaw as f64) + 120.0 + r.rand_flt() * 120.0);
                s.mobs[idx].walk_ticks = 0;
                s.mobs[idx].wander_timer = 15 + (r.rand_int(35) as i16);
                return;
            }
        }
        s.mobs[idx].walk_ticks--;
        if s.mobs[idx].walk_ticks == 0 && def.movement_mode != MOVE_SWIM {
            // Brief natural idle pause between strolls so mobs look around instead of walking non-stop.
            s.mobs[idx].wander_timer = 20 + (r.rand_int(60) as i16);
        }
        s.mobs[idx].wander_dx = dx * def.wander_speed * SPEED_TO_BLOCKS_PER_TICK;
        s.mobs[idx].wander_dz = dz * def.wander_speed * SPEED_TO_BLOCKS_PER_TICK;
        step_horizontal(s, idx, def, w, dx, dz, def.wander_speed, true);
    }
}
