// Mob GoalSelector + Brain tick orchestration and spatial collision push resolution.
//
// Invariants:
// - Mobs beyond `SIM_DIST_SQ` (96 blocks XZ) from all online players skip full AI/pathfinding and
//   only advance timers, expire brain memories, and evaluate despawn rules.
// - Ridden mobs validate their rider's `online && alive && riding_entity_id == entity_id` link
//   before syncing rider position, clearing stale rider links if desynchronized.
// - `astar_sc` is caller-owned reusable scratch so 20 Hz mob ticks stay allocation-free.
namespace mob;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.player;
import entity.spatial;
import entity.pathfind;
import entity.sound;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.lifecycle;
import entity.mob.physics;
import entity.mob.movement;
import entity.mob.targeting;
import entity.mob.golem;

// --- GoalSelector Priority & Mutex Framework + Brain Memory Expiration ---

import entity.mob.brain_goals;

fn tick_single_mob_with_scratch(
    s:        Store&,
    idx:      i64,
    w:        world::World&,
    pmgr:     player::Manager&,
    r:        rng&,
    is_day:   bool,
    astar_sc: pathfind::AStarScratch&,
) {
    let def = def_by_id(s.mobs[idx].species);
    if s.mobs[idx].rider_entity_id > 0 {
        let ridx = player::find_by_entity_id(pmgr, s.mobs[idx].rider_entity_id);
        if ridx < 0 || !pmgr.players[ridx].online || !pmgr.players[ridx].alive
            || pmgr.players[ridx].riding_entity_id != s.mobs[idx].entity_id {
            s.mobs[idx].rider_entity_id = -1;
            s.mobs[idx].jump_charge = 0.0;
        } else {
            // Ridden mob (e.g. Horse): skip autonomous wander/panic/target AI,
            // advance timers + temper taming, and apply gravity so jumps land smoothly.
            s.mobs[idx].ai_tick++;
            if s.mobs[idx].invuln_ticks > 0 { s.mobs[idx].invuln_ticks--; }
            if s.mobs[idx].hurt_ticks > 0 { s.mobs[idx].hurt_ticks--; }
            if s.mobs[idx].jump_cooldown > 0 { s.mobs[idx].jump_cooldown--; }
            if s.mobs[idx].fire_ticks > 0 { s.mobs[idx].fire_ticks--; }
            if s.mobs[idx].species == MOB_HORSE && !s.mobs[idx].tamed {
                if (s.mobs[idx].ai_tick % 10) == 0 {
                    s.mobs[idx].temper += 15;
                    if s.mobs[idx].temper >= 100 {
                        s.mobs[idx].temper = 100;
                        s.mobs[idx].tamed = true;
                        push_sound(s, s.mobs[idx], def, sound::SoundKind.Ambient, 1.0, 1.15);
                    }
                }
            }
            if apply_gravity(s, idx, def, w) {
                s.mobs[idx].rider_entity_id = -1;
                pmgr.players[ridx].riding_entity_id = -1;
                return;
            }
            if s.mobs[idx].on_ground && s.mobs[idx].jump_charge > 0.0 {
                s.mobs[idx].jump_charge = 0.0;
            }
            pmgr.players[ridx].x = s.mobs[idx].x;
            pmgr.players[ridx].y = s.mobs[idx].y + 0.85;
            pmgr.players[ridx].z = s.mobs[idx].z;
            pmgr.players[ridx].fall_distance = 0.0;
            return;
        }
    }

    // 0. Fast-path proximity sensor & simulation-distance (>96 blocks XZ) skip
    var nearest_pidx: i64 = -1;
    var nearest_sq:   f64 = 1.0e18;
    var has_online = false;
    var min_dist_sq: f64 = 1.0e18;
    var min_xz_sq:   f64 = 1.0e18;
    let mx0 = s.mobs[idx].x;
    let my0 = s.mobs[idx].y;
    let mz0 = s.mobs[idx].z;
    for pi in pmgr.players.len {
        if !pmgr.players[pi].online { continue; }
        has_online = true;
        let dx = pmgr.players[pi].x - mx0;
        let dy = pmgr.players[pi].y - my0;
        let dz = pmgr.players[pi].z - mz0;
        let xz_sq = dx * dx + dz * dz;
        if xz_sq < min_xz_sq { min_xz_sq = xz_sq; }
        let sq = xz_sq + dy * dy;
        if sq < min_dist_sq { min_dist_sq = sq; }
        if pmgr.players[pi].alive && pmgr.players[pi].gamemode != 3 && sq < nearest_sq {
            nearest_sq = sq;
            nearest_pidx = pi;
        }
    }
    s.mobs[idx].nearest_player_id = if nearest_pidx >= 0 { pmgr.players[nearest_pidx].entity_id } else { -1 };

    if has_online && min_xz_sq > SIM_DIST_SQ {
        s.mobs[idx].ai_tick++;
        expire_brain_memories(s.mobs[idx], def, pmgr);
        let _ = despawn_system(s.mobs[idx], def, pmgr, r);
        return;
    }

    // 1. Advance per-mob timers & expire Brain memories
    s.mobs[idx].ai_tick++;
    expire_brain_memories(s.mobs[idx], def, pmgr);
    if s.mobs[idx].attack_cooldown > 0 { s.mobs[idx].attack_cooldown--; }
    if s.mobs[idx].panic_ticks > 0 { s.mobs[idx].panic_ticks--; }
    if s.mobs[idx].invuln_ticks > 0 { s.mobs[idx].invuln_ticks--; }
    if s.mobs[idx].hurt_ticks > 0 { s.mobs[idx].hurt_ticks--; }
    if s.mobs[idx].jump_cooldown > 0 { s.mobs[idx].jump_cooldown--; }
    if s.mobs[idx].hop_cd > 0 { s.mobs[idx].hop_cd--; }
    if s.mobs[idx].path_tick > 0 { s.mobs[idx].path_tick--; }
    if s.mobs[idx].fire_ticks > 0 { s.mobs[idx].fire_ticks--; }
    if s.mobs[idx].step_sound_cd > 0 { s.mobs[idx].step_sound_cd--; }
    if s.mobs[idx].love_ticks > 0 { s.mobs[idx].love_ticks--; }
    if s.mobs[idx].breed_cooldown > 0 { s.mobs[idx].breed_cooldown--; }
    if s.mobs[idx].strafe_ticks > 0 { s.mobs[idx].strafe_ticks--; }
    if s.mobs[idx].eat_grass_cd > 0 { s.mobs[idx].eat_grass_cd--; }
    if s.mobs[idx].teleport_cd > 0 { s.mobs[idx].teleport_cd--; }
    // Vanilla Bee dies ~50-60s (1000-1200 ticks) after losing its stinger.
    if s.mobs[idx].has_stung && s.mobs[idx].sting_death_ticks > 0 {
        s.mobs[idx].sting_death_ticks--;
        if s.mobs[idx].sting_death_ticks == 0 {
            let _ = damage_mob(s, idx, s.mobs[idx].health + 10.0);
            return;
        }
    }
    if s.mobs[idx].baby {
        s.mobs[idx].age_ticks++;
        if s.mobs[idx].age_ticks >= 0 {
            s.mobs[idx].age_ticks = 0;
            s.mobs[idx].baby = false;
        }
    }

    // 2. Always-on systems (Knockback, Gravity/Water/Lava/Fly/Hover, Sunburn, Lava/Fire, WaterDamage, Despawn)
    knockback_system(s.mobs[idx], w);
    if apply_gravity(s, idx, def, w) { return; }
    if sunburn_system(s, idx, def, w, is_day) { return; }
    if lava_and_fire_damage_system(s, idx, def, w) { return; }
    if water_damage_system(s, idx, def, w, r) { return; }
    if cactus_damage_system(s, idx, def, w) { return; }
    if despawn_system(s.mobs[idx], def, pmgr, r) { return; }

    // 3. PaperMC-style Entity Activation Range (EAR) throttling
    if has_online && min_dist_sq > 1024.0 {
        let damaged_or_burning = s.mobs[idx].hurt_ticks > 0 || s.mobs[idx].panic_ticks > 0 || s.mobs[idx].fire_ticks > 0;
        let phase = idx + s.mobs[idx].ai_tick;
        if min_dist_sq <= 4096.0 {
            let targeting = s.mobs[idx].target_entity_id >= 0 || s.mobs[idx].fuse_progress > 0;
            if !damaged_or_burning && !targeting && (phase & 3) != 0 { return; }
        } else if !damaged_or_burning && (phase % 20) != 0 {
            return;
        }
    }

    // 4. Target Selector & Goal Selector channel reset
    s.mobs[idx].active_flags = 0;
    s.mobs[idx].active_move_goal = GoalKind.None;
    s.mobs[idx].active_look_goal = GoalKind.None;
    s.mobs[idx].active_jump_goal = GoalKind.None;
    let target_idx = run_target_selector(s.mobs[idx], def, w, pmgr, is_day);
    if target_idx >= 0 {
        s.mobs[idx].active_flags |= FLAG_TARGET;
    }

    // 5. Goal Selector (priority order with mutually exclusive FLAG_MOVE / FLAG_LOOK / FLAG_JUMP)

    // Goal Priority 0: FloatGoal (FLAG_JUMP, floating land mobs bob naturally at water surface; Iron Golems sink)
    if def.can_float && def.species_id != MOB_IRON_GOLEM
        && def.movement_mode != MOVE_SWIM && def.movement_mode != MOVE_FLY && def.movement_mode != MOVE_HOVER {
        let sub_off = if mob_eye_height(s.mobs[idx], def) < 0.9 { 0.35 } else { 0.45 };
        let fx = floor(s.mobs[idx].x) as i32;
        let fz = floor(s.mobs[idx].z) as i32;
        if is_block_wet(world::get_block(w, fx, floor(s.mobs[idx].y + sub_off) as i32, fz))
            && try_acquire_goal(s.mobs[idx], GoalKind.Float) {
            if s.mobs[idx].vy < WATER_SWIM_MAX_VY {
                s.mobs[idx].vy += WATER_SWIM_IMPULSE;
                if s.mobs[idx].vy > WATER_SWIM_MAX_VY { s.mobs[idx].vy = WATER_SWIM_MAX_VY; }
            }
            s.mobs[idx].on_ground = false;
        }
    }

    // Goal Priority 1: PanicGoal (passives when hurt or burning; FLAG_MOVE | FLAG_LOOK)
    if !def.hostile && !def.neutral && def.throw_damage == 0.0 {
        let panicking = s.mobs[idx].panic_ticks > 0 || s.mobs[idx].fire_ticks > 0;
        if panicking && try_acquire_goal(s.mobs[idx], GoalKind.Panic) {
            s.mobs[idx].ai_state = AIState.Flee;
            var fx = s.mobs[idx].x - sin(s.mobs[idx].yaw * DEG_TO_RAD);
            var fz = s.mobs[idx].z + cos(s.mobs[idx].yaw * DEG_TO_RAD);
            if s.mobs[idx].hurt_by_entity_id >= 0 {
                let aidx = player::find_by_entity_id(pmgr, s.mobs[idx].hurt_by_entity_id);
                if aidx >= 0 {
                    fx = pmgr.players[aidx].x;
                    fz = pmgr.players[aidx].z;
                }
            }
            flee_from(s, idx, def, w, fx, fz, def.wander_speed * PANIC_SPEED_MUL, r);
        }
    }

    // Goal Priority 2: SwellGoal (Creeper fuse & detonation trigger; FLAG_MOVE | FLAG_LOOK)
    if def.has_explosion {
        var swelling = false;
        if can_acquire_flags(s.mobs[idx].active_flags, FLAG_MOVE | FLAG_LOOK) && target_idx >= 0 {
            let tx = pmgr.players[target_idx].x;
            let ty = pmgr.players[target_idx].y;
            let tz = pmgr.players[target_idx].z;
            let dx = tx - s.mobs[idx].x;
            let dy = ty - s.mobs[idx].y;
            let dz = tz - s.mobs[idx].z;
            let d_xz_sq = dx * dx + dz * dz;
            let d3_sq = d_xz_sq + dy * dy;
            let armed_now = s.mobs[idx].fuse_progress > 0;
            let in_start_range = !armed_now && d_xz_sq <= 9.0 && abs(dy) <= 3.0;
            let keep_swell = armed_now && d3_sq <= 49.0;
            let los = if in_start_range || keep_swell {
                has_line_of_sight(w, s.mobs[idx].x, s.mobs[idx].y + 1.0, s.mobs[idx].z, tx, ty + 1.0, tz)
            } else {
                false
            };
            let start_swell = in_start_range && los;

            if (start_swell || keep_swell) && try_acquire_goal(s.mobs[idx], GoalKind.Swell) {
                look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, true);
                if !armed_now {
                    push_sound(s, s.mobs[idx], def, sound::SoundKind.Fuse, 1.0, 1.0);
                }
                if los && d3_sq <= 49.0 {
                    swelling = true;
                    s.mobs[idx].ai_state = AIState.Fuse;
                    s.mobs[idx].fuse_progress++;
                    if s.mobs[idx].fuse_progress >= def.fuse_ticks {
                        if s.pending_explosions.len >= MAX_QUEUE_LEN { s.pending_explosions.clear(); }
                        s.pending_explosions.push(QueuedExplosion { mob_id: s.mobs[idx].entity_id, x: s.mobs[idx].x, y: s.mobs[idx].y + 1.0, z: s.mobs[idx].z, power: def.explosion_power });
                        s.mobs[idx].alive = false;
                        s.mobs[idx].despawn = true;
                        release_mob_path(s, idx);
                        return;
                    }
                }
            }
        }
        // Decay fuse cleanly whenever target is lost, out of range, or out of line-of-sight.
        if !swelling && s.mobs[idx].fuse_progress > 0 {
            s.mobs[idx].fuse_progress--;
            if s.mobs[idx].fuse_progress <= 0 {
                s.mobs[idx].fuse_progress = 0;
                if s.mobs[idx].ai_state == AIState.Fuse { s.mobs[idx].ai_state = AIState.Idle; }
            }
        }
    }

    // Goal Priority 3a: RangedAttackGoal (Skeleton/Stray/Bogged/Drowned/Witch/Blaze/Ghast)
    if def.has_ranged && target_idx >= 0 && try_acquire_goal(s.mobs[idx], GoalKind.RangedAttack) {
        let tx = pmgr.players[target_idx].x;
        let ty = pmgr.players[target_idx].y;
        let tz = pmgr.players[target_idx].z;
        let dx = tx - s.mobs[idx].x;
        let dz = tz - s.mobs[idx].z;
        let dist_sq = dx * dx + dz * dz;
        let min_range = if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER { 6.0 } else { 4.0 };
        look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, false);
        let in_range = dist_sq <= def.attack_range_sq;
        let los = if in_range {
            has_line_of_sight(w, s.mobs[idx].x, s.mobs[idx].y + 1.6, s.mobs[idx].z, tx, ty + 1.0, tz)
        } else {
            false
        };

        if !in_range || !los {
            s.mobs[idx].ai_state = AIState.Pursue;
            s.mobs[idx].draw_ticks = 0;
            navigate_to_with_scratch(s, idx, def, w, tx, ty, tz, def.chase_speed, astar_sc);
        } else {
            s.mobs[idx].ai_state = AIState.Shoot;
            if dist_sq < min_range * min_range {
                // Back away from close target while continuing to draw and fire (vanilla Skeleton/Blaze behavior).
                step_horizontal(s, idx, def, w, -dx, -dz, def.wander_speed * 0.65, false);
            } else {
                // Vanilla bow mobs (Skeleton/Stray/Bogged) strafe sideways while drawing.
                let is_bow_mob = def.ranged_proj_kind == RANGED_ARROW
                    || def.ranged_proj_kind == RANGED_ARROW_SLOWNESS
                    || def.ranged_proj_kind == RANGED_ARROW_POISON;
                if is_bow_mob {
                    if s.mobs[idx].strafe_ticks <= 0 {
                        s.mobs[idx].strafe_ticks = 20;
                        if r.rand_flt() < 0.3 {
                            s.mobs[idx].strafe_dir = -s.mobs[idx].strafe_dir;
                        }
                    }
                    let sd = s.mobs[idx].strafe_dir as f64;
                    step_horizontal(s, idx, def, w, -dz * sd, dx * sd, def.wander_speed * 0.5, false);
                }
            }
            if s.mobs[idx].draw_ticks == 0 && s.mobs[idx].attack_cooldown == 0 {
                s.mobs[idx].draw_ticks = if def.ranged_warmup_ticks > 0 { def.ranged_warmup_ticks as i16 } else { 20 };
            }
            if s.mobs[idx].draw_ticks > 0 {
                s.mobs[idx].draw_ticks--;
                if s.mobs[idx].draw_ticks == 0 && s.mobs[idx].attack_cooldown == 0 {
                    enqueue_ranged_shot(s, idx, def, pmgr.players[target_idx]);
                    s.mobs[idx].attack_cooldown = def.attack_cooldown;
                }
            }
        }
    }

    tick_mob_melee_and_passive_goals(s, idx, def, w, pmgr, r, is_day, target_idx, nearest_pidx, nearest_sq, astar_sc);

    // 6. Body Rotation Control
    body_rotation_system(s.mobs[idx]);

    // 7. Ambient Sound Emission (vanilla ~0.0025 per-tick chance when not hurt)
    if s.mobs[idx].hurt_ticks == 0 && r.rand_flt() < 0.0025 {
        let pitch = 0.95 + r.rand_f32() * 0.1;
        push_sound(s, s.mobs[idx], def, sound::SoundKind.Ambient, 0.8, pitch);
    }
}

var g_tick_astar_sc = pathfind::AStarScratch {};

fn tick_single_mob(s: Store&, idx: i64, w: world::World&, pmgr: player::Manager&, r: rng&, is_day: bool) {
    tick_single_mob_with_scratch(s, idx, w, pmgr, r, is_day, g_tick_astar_sc);
}

fn tick_all(s: Store&, w: world::World&, pmgr: player::Manager&, r: rng&) {
    flush_pending_bee_anger(s);
    if w.difficulty <= 0 {
        let _ = despawn_hostile_in_peaceful(s, w);
        for &m in s.mobs {
            if m.alive && (m.provoked || m.anger_target_id >= 0 || m.target_entity_id >= 0) {
                m.provoked = false;
                m.anger_target_id = -1;
                m.hurt_by_entity_id = -1;
                m.target_entity_id = -1;
            }
        }
    }
    let tod = w.daytime % 24000;
    let is_day = tod >= 0 && tod < 12000;

    let count = s.mobs.len;
    for i in count {
        if !s.mobs[i].alive {
            if s.mobs[i].spawned_net && s.mobs[i].death_anim_ticks > 0 {
                s.mobs[i].death_anim_ticks--;
            }
            if (!s.mobs[i].spawned_net || s.mobs[i].despawn_notified) && s.mobs[i].dead_ticks < 1000 {
                s.mobs[i].dead_ticks++;
            }
            continue;
        }
        tick_single_mob_with_scratch(s, i, w, pmgr, r, is_day, g_tick_astar_sc);
    }

    var has_online = false;
    var has_push_player = false;
    for pi in pmgr.players.len {
        if pmgr.players[pi].online {
            has_online = true;
            if pmgr.players[pi].alive && pmgr.players[pi].gamemode != 3 {
                has_push_player = true;
                break;
            }
        }
    }

    // 1. Player -> Mob soft collision pushing (mirrors internal/mobs/ai/systems/systems.go:470-518)
    if has_push_player {
        for &m in s.mobs {
            if !m.alive || m.nearest_player_id < 0 { continue; }
            var rad: f64 = 0.95;
            if (m.species == MOB_SLIME || m.species == MOB_MAGMA_CUBE) && m.size > 1 {
                rad += ((m.size as i32) - 1) * 0.35;
            }
            let rad_sq = rad * rad;
            var push_x: f64 = 0.0;
            var push_z: f64 = 0.0;
            for pi in pmgr.players.len {
                if !pmgr.players[pi].online || !pmgr.players[pi].alive || pmgr.players[pi].gamemode == 3 { continue; }
                if abs(pmgr.players[pi].y - m.y) >= 1.2 { continue; }
                var dx = m.x - pmgr.players[pi].x;
                var dz = m.z - pmgr.players[pi].z;
                var dist_sq = dx * dx + dz * dz;
                if dist_sq >= rad_sq { continue; }
                if dist_sq < 0.000001 {
                    dx = 0.01;
                    dz = 0.0;
                    dist_sq = 0.0001;
                }
                let dist = sqrt(dist_sq);
                let overlap = (rad - dist) / rad;
                var strength = 0.06 + overlap * 0.16;
                if strength > 0.22 { strength = 0.22; }
                push_x += (dx / dist) * strength;
                push_z += (dz / dist) * strength;
            }
            if push_x != 0.0 || push_z != 0.0 {
                if push_x > 0.22 { push_x = 0.22; } else if push_x < -0.22 { push_x = -0.22; }
                if push_z > 0.22 { push_z = 0.22; } else if push_z < -0.22 { push_z = -0.22; }
                try_nudge_xz(m, w, push_x, push_z);
            }
        }
    }

    // 2. Spatial hash grid Mob <-> Mob soft collision pushing (allocation-free hot-path scratch reuse; skips mobs > 96b)
    s.push_bodies.clear();
    for i in s.mobs.len {
        if s.mobs[i].alive && (!has_online || is_within_sim_dist(s.mobs[i].x, s.mobs[i].z, pmgr)) {
            let def = def_by_id(s.mobs[i].species);
            let bw, _ = mob_hitbox_size(s.mobs[i], def);
            s.push_bodies.push(spatial::Body { id: s.mobs[i].entity_id, x: s.mobs[i].x, y: s.mobs[i].y, z: s.mobs[i].z, radius: bw * 0.5 });
        }
    }
    if s.push_bodies.len > 1 {
        spatial::resolve_pushes_with_scratch(s.push_bodies, s.push_next);
        var bi: i64 = 0;
        for &m in s.mobs {
            if m.alive && (!has_online || is_within_sim_dist(m.x, m.z, pmgr)) {
                if s.push_bodies[bi].push_x != 0.0 || s.push_bodies[bi].push_z != 0.0 {
                    try_nudge_xz(m, w, s.push_bodies[bi].push_x, s.push_bodies[bi].push_z);
                }
                bi++;
            }
        }
    }
}
