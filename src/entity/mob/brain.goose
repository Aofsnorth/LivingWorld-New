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
import world.world;
import entity.player;
import entity.spatial;
import entity.pathfind;
import entity.sound;
import entity.piglin;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.vanilla_registry;
import entity.mob.lifecycle;
import entity.mob.physics;
import entity.mob.movement;
import entity.mob.targeting;
import entity.mob.golem;
import entity.mob.hostile_a;

// --- GoalSelector Priority & Mutex Framework + Brain Memory Expiration ---

import entity.mob.brain_goals;

const SIM_DIST: f64 = 96.0;

struct MobProximity {
    valid:            bool = false,
    entity_id:        i32  = -1,
    dim:              i32  = 0,
    min_online_xz_sq: f64  = 1.0e18,
    min_push_xz_sq:   f64  = 1.0e18,
    start_x:          f64  = 0.0,
    start_z:          f64  = 0.0,
}

fn dim_slot(dim: i32) -> i32 {
    if dim == world::DIM_OVERWORLD { return 0; }
    if dim == world::DIM_NETHER { return 1; }
    if dim == world::DIM_END { return 2; }
    return -1;
}

fn tick_single_mob_inner(
    s:                Store&,
    idx:              i64,
    w:                world::World&,
    pmgr:             player::Manager&,
    r:                rng&,
    is_day:           bool,
    astar_sc:         pathfind::AStarScratch&,
    prox:             MobProximity&,
    skip_player_scan: bool,
) {
    prox.valid = false;
    prox.entity_id = -1;
    prox.dim = 0;
    prox.min_online_xz_sq = 1.0e18;
    prox.min_push_xz_sq = 1.0e18;
    prox.start_x = 0.0;
    prox.start_z = 0.0;
    if idx < 0 || idx >= s.mobs.len { return; }
    let m .= s.mobs[idx];
    if !m.is_living {
        m.ai_tick++;
        return;
    }
    var def = def_by_id(m.species);
    if m.rider_entity_id > 0 {
        let ridx = player::find_by_entity_id(pmgr, m.rider_entity_id);
        if ridx < 0 || ridx >= pmgr.players.len || !pmgr.players[ridx].online || !pmgr.players[ridx].alive
            || pmgr.players[ridx].riding_entity_id != m.entity_id || pmgr.players[ridx].dim != m.dim {
            if ridx >= 0 && ridx < pmgr.players.len && pmgr.players[ridx].riding_entity_id == m.entity_id && pmgr.players[ridx].dim != m.dim {
                pmgr.players[ridx].riding_entity_id = -1;
            }
            m.rider_entity_id = -1;
            m.jump_charge = 0.0;
        } else {
            let rp .= pmgr.players[ridx];
            // Ridden mob (e.g. Horse): skip autonomous wander/panic/target AI,
            // advance timers + temper taming, and apply gravity/hazard damage so jumps land smoothly.
            m.ai_tick++;
            if m.invuln_ticks > 0 {
                m.invuln_ticks--;
                if m.invuln_ticks == 0 { m.last_hurt_dmg = 0.0; }
            }
            if m.hurt_ticks > 0 { m.hurt_ticks--; }
            if m.jump_cooldown > 0 { m.jump_cooldown--; }
            if m.fire_ticks > 0 { m.fire_ticks--; }
            if m.species == MOB_HORSE && !m.tamed && (m.ai_tick % 20) == 0 {
                if (r.rand_int(100) as i32) < m.temper {
                    m.tamed = true;
                    m.owner_entity_id = rp.entity_id;
                    m.persistence_required = true;
                    push_sound(s, m, def, sound::SoundKind.Ambient, 1.0, 1.15);
                } else {
                    m.temper += 5;
                    if m.temper > 100 { m.temper = 100; }
                }
            }
            if apply_gravity(s, idx, def, w) || lava_and_fire_damage_system(s, idx, def, w) || cactus_damage_system(s, idx, def, w) {
                if idx >= 0 && idx < s.mobs.len { s.mobs[idx].rider_entity_id = -1; }
                rp.riding_entity_id = -1;
                return;
            }
            if idx < 0 || idx >= s.mobs.len {
                rp.riding_entity_id = -1;
                return;
            }
            let rm .= s.mobs[idx];
            if rm.on_ground && rm.jump_charge > 0.0 {
                rm.jump_charge = 0.0;
            }
            let _, rbh = mob_hitbox_size(rm, def);
            rp.x = rm.x;
            rp.y = rm.y + rbh * 0.75;
            rp.z = rm.z;
            rp.fall_distance = 0.0;
            prox.valid = true;
            prox.entity_id = rm.entity_id;
            prox.dim = rm.dim;
            prox.min_online_xz_sq = 0.0;
            prox.min_push_xz_sq = 0.0;
            prox.start_x = rm.x;
            prox.start_z = rm.z;
            return;
        }
    }

    // 0. Fast-path proximity sensor & simulation-distance (>96 blocks XZ) skip
    var nearest_pidx: i64 = -1;
    var nearest_sq:   f64 = 1.0e18;
    var has_online = false;
    var min_dist_sq:    f64 = 1.0e18;
    var min_xz_sq:      f64 = 1.0e18;
    var min_push_xz_sq: f64 = 1.0e18;
    var has_despawn_player = false;
    var despawn_min_dist_sq: f64 = 1.0e18;
    let mx0 = m.x;
    let my0 = m.y;
    let mz0 = m.z;
    if !skip_player_scan {
        for pi in pmgr.players.len {
            let p .= pmgr.players[pi];
            if !p.online || p.dim != m.dim { continue; }
            has_online = true;
            let dx = p.x - mx0;
            let dy = p.y - my0;
            let dz = p.z - mz0;
            let xz_sq = dx * dx + dz * dz;
            if xz_sq < min_xz_sq { min_xz_sq = xz_sq; }
            let sq = xz_sq + dy * dy;
            if sq < min_dist_sq { min_dist_sq = sq; }
            if p.alive && p.gamemode != 3 {
                if xz_sq < min_push_xz_sq { min_push_xz_sq = xz_sq; }
                if is_finite(sq) {
                    has_despawn_player = true;
                    if sq < despawn_min_dist_sq { despawn_min_dist_sq = sq; }
                }
                if sq < nearest_sq {
                    nearest_sq = sq;
                    nearest_pidx = pi;
                }
            }
        }
    }
    m.nearest_player_id = if nearest_pidx >= 0 && nearest_pidx < pmgr.players.len { pmgr.players[nearest_pidx].entity_id } else { -1 };
    prox.valid = true;
    prox.entity_id = m.entity_id;
    prox.dim = m.dim;
    prox.min_online_xz_sq = min_xz_sq;
    prox.min_push_xz_sq = min_push_xz_sq;
    prox.start_x = mx0;
    prox.start_z = mz0;

    if has_online && min_xz_sq > SIM_DIST_SQ {
        m.ai_tick++;
        expire_brain_memories(m, def, pmgr);
        let _ = despawn_system_with_dist(m, def, has_despawn_player, despawn_min_dist_sq, r);
        return;
    }

    // 1. Advance per-mob timers & expire Brain memories
    m.ai_tick++;
    expire_brain_memories(m, def, pmgr);
    if m.attack_cooldown > 0 { m.attack_cooldown--; }
    if m.panic_ticks > 0 { m.panic_ticks--; }
    if m.invuln_ticks > 0 {
        m.invuln_ticks--;
        if m.invuln_ticks == 0 { m.last_hurt_dmg = 0.0; }
    }
    if m.hurt_ticks > 0 { m.hurt_ticks--; }
    if m.jump_cooldown > 0 { m.jump_cooldown--; }
    if m.hop_cd > 0 { m.hop_cd--; }
    if m.path_tick > 0 { m.path_tick--; }
    if m.fire_ticks > 0 { m.fire_ticks--; }
    if m.step_sound_cd > 0 { m.step_sound_cd--; }
    if m.love_ticks > 0 { m.love_ticks--; }
    if m.breed_cooldown > 0 { m.breed_cooldown--; }
    if m.strafe_ticks > 0 { m.strafe_ticks--; }
    if m.eat_grass_cd > 0 { m.eat_grass_cd--; }
    if m.teleport_cd > 0 { m.teleport_cd--; }
    // Vanilla Bee dies ~50-60s (1000-1200 ticks) after losing its stinger.
    if m.has_stung && m.sting_death_ticks > 0 {
        m.sting_death_ticks--;
        if m.sting_death_ticks == 0 {
            let _ = damage_mob(s, idx, m.health + 10.0);
            return;
        }
    }
    if m.baby {
        m.age_ticks++;
        if m.age_ticks >= 0 {
            m.age_ticks = 0;
            m.baby = false;
        }
    }
    if m.species == MOB_PIGLIN {
        if !m.baby && m.admiring_gold {
            var ps = piglin::PiglinState {
                id:            m.entity_id,
                x:             m.x,
                y:             m.y,
                z:             m.z,
                is_baby:       m.baby,
                admiring_gold: m.admiring_gold,
                admire_ticks:  m.admire_ticks,
                barters_done:  m.barters_done,
            };
            let br, bartered = piglin::tick_piglin(ps, r);
            m.admiring_gold = ps.admiring_gold;
            m.admire_ticks = ps.admire_ticks;
            m.barters_done = ps.barters_done;
            if bartered {
                if s.pending_barters.len >= MAX_QUEUE_LEN { s.pending_barters.clear(); }
                s.pending_barters.push(QueuedBarter {
                    mob_id:                  m.entity_id,
                    x:                       m.x,
                    y:                       m.y,
                    z:                       m.z,
                    item_id:                 br.item_id,
                    count:                   br.count,
                    is_fire_resistance:      br.is_fire_resistance,
                    is_soul_speed_enchanted: br.is_soul_speed_enchanted,
                    dim:                     m.dim,
                });
            }
        }
        // Both adult and baby Piglins zombify after 300 ticks outside the Nether.
        if piglin::tick_nether_zombification(m.zombify_ticks, m.dim == world::DIM_NETHER, m.immune_zombify) {
            m.species = MOB_ZOMBIFIED_PIGLIN;
            m.kind = kind_from_id(MOB_ZOMBIFIED_PIGLIN);
            m.vanilla_entity_id = species_to_vanilla_entity_id(MOB_ZOMBIFIED_PIGLIN);
            m.max_health = 20.0;
            m.health = 20.0;
            m.admiring_gold = false;
            m.admire_ticks = 0;
            m.zombify_ticks = 0;
            m.provoked = false;
            m.anger_target_id = -1;
            m.target_entity_id = -1;
            def = def_by_id(MOB_ZOMBIFIED_PIGLIN);
        }
    }

    // 2. Always-on systems (Knockback, Gravity/Water/Lava/Fly/Hover, Sunburn, Lava/Fire, WaterDamage, Despawn)
    knockback_system(m, w);
    if apply_gravity(s, idx, def, w) { return; }
    if sunburn_system(s, idx, def, w, is_day) { return; }
    if lava_and_fire_damage_system(s, idx, def, w) { return; }
    if water_damage_system(s, idx, def, w, r) { return; }
    if cactus_damage_system(s, idx, def, w) { return; }
    if despawn_system_with_dist(m, def, has_despawn_player, despawn_min_dist_sq, r) { return; }

    // 3. PaperMC-style Entity Activation Range (EAR) throttling
    if has_online && min_dist_sq > 1024.0 {
        let damaged_or_burning = m.hurt_ticks > 0 || m.panic_ticks > 0 || m.fire_ticks > 0;
        let phase = idx + m.ai_tick;
        if min_dist_sq <= 4096.0 {
            let targeting = m.target_entity_id >= 0 || m.fuse_progress > 0;
            if !damaged_or_burning && !targeting && (phase & 3) != 0 { return; }
        } else if !damaged_or_burning && (phase % 20) != 0 {
            return;
        }
    }

    // 4. Target Selector & Goal Selector channel reset
    m.active_flags = 0;
    m.active_move_goal = GoalKind.None;
    m.active_look_goal = GoalKind.None;
    m.active_jump_goal = GoalKind.None;
    let target_idx = run_target_selector(m, def, w, pmgr, is_day);
    if target_idx >= 0 {
        m.active_flags |= FLAG_TARGET;
    }

    // 5. Goal Selector (priority order with mutually exclusive FLAG_MOVE / FLAG_LOOK / FLAG_JUMP)

    // Goal Priority 0: FloatGoal (FLAG_JUMP, floating land mobs bob naturally at water surface; Iron Golems sink)
    if def.can_float && def.species_id != MOB_IRON_GOLEM
        && def.movement_mode != MOVE_SWIM && def.movement_mode != MOVE_FLY && def.movement_mode != MOVE_HOVER {
        let sub_off = if mob_eye_height(m, def) < 0.9 { 0.35 } else { 0.45 };
        let fx = clamp_floor_i32(m.x);
        let fz = clamp_floor_i32(m.z);
        if is_block_wet(world::get_block_dim(w, m.dim, fx, clamp_floor_i32(m.y + sub_off), fz))
            && try_acquire_goal(m, GoalKind.Float) {
            if m.vy < WATER_SWIM_MAX_VY {
                m.vy += WATER_SWIM_IMPULSE;
                if m.vy > WATER_SWIM_MAX_VY { m.vy = WATER_SWIM_MAX_VY; }
            }
            m.on_ground = false;
        }
    }

    // Goal Priority 1: PanicGoal (passives when hurt or burning; FLAG_MOVE | FLAG_LOOK)
    if !def.hostile && !def.neutral && def.throw_damage == 0.0 {
        let panicking = m.panic_ticks > 0 || m.fire_ticks > 0;
        if panicking && try_acquire_goal(m, GoalKind.Panic) {
            m.ai_state = AIState.Flee;
            var fx = m.x - sin(m.yaw * DEG_TO_RAD);
            var fz = m.z + cos(m.yaw * DEG_TO_RAD);
            if m.hurt_by_entity_id >= 0 {
                let aidx = player::find_by_entity_id(pmgr, m.hurt_by_entity_id);
                if aidx >= 0 && aidx < pmgr.players.len && pmgr.players[aidx].dim == m.dim {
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
        if can_acquire_flags(m.active_flags, FLAG_MOVE | FLAG_LOOK) && target_idx >= 0 && target_idx < pmgr.players.len {
            let tp .= pmgr.players[target_idx];
            let tx = tp.x;
            let ty = tp.y;
            let tz = tp.z;
            let dx = tx - m.x;
            let dy = ty - m.y;
            let dz = tz - m.z;
            let d_xz_sq = dx * dx + dz * dz;
            let d3_sq = d_xz_sq + dy * dy;
            let armed_now = m.fuse_progress > 0;
            let in_start_range = !armed_now && d3_sq < 9.0;
            let keep_swell = armed_now && d3_sq <= 49.0;
            let los = if in_start_range || keep_swell {
                let tp_eye = if tp.sneaking { 1.27 } else { PLAYER_EYE_HEIGHT };
                has_line_of_sight_dim(w, m.dim, m.x, m.y + mob_eye_height(m, def), m.z, tx, ty + tp_eye, tz)
            } else {
                false
            };
            let start_swell = in_start_range && los;

            if (start_swell || keep_swell) && try_acquire_goal(m, GoalKind.Swell) {
                look_at(m, def, tx, ty + PLAYER_EYE_HEIGHT, tz, true);
                if !armed_now {
                    push_sound(s, m, def, sound::SoundKind.Fuse, 1.0, 1.0);
                }
                if los && d3_sq <= 49.0 {
                    swelling = true;
                    m.ai_state = AIState.Fuse;
                    m.fuse_progress++;
                    if m.fuse_progress >= def.fuse_ticks {
                        if s.pending_explosions.len >= MAX_QUEUE_LEN { s.pending_explosions.clear(); }
                        s.pending_explosions.push(QueuedExplosion { mob_id: m.entity_id, x: m.x, y: m.y + 1.0, z: m.z, power: def.explosion_power, dim: m.dim });
                        m.alive = false;
                        m.despawn = true;
                        release_mob_path(s, idx);
                        return;
                    }
                }
            }
        }
        // Decay fuse cleanly whenever target is lost, out of range, or out of line-of-sight.
        if !swelling && m.fuse_progress > 0 {
            m.fuse_progress--;
            if m.fuse_progress <= 0 {
                m.fuse_progress = 0;
                if m.ai_state == AIState.Fuse { m.ai_state = AIState.Idle; }
            }
        }
    }

    // Goal Priority 3a: RangedAttackGoal (Skeleton/Stray/Bogged/Drowned/Witch/Blaze/Ghast)
    if def.has_ranged && target_idx >= 0 && target_idx < pmgr.players.len && try_acquire_goal(m, GoalKind.RangedAttack) {
        let tp .= pmgr.players[target_idx];
        let tx = tp.x;
        let ty = tp.y;
        let tz = tp.z;
        let dx = tx - m.x;
        let dy = ty - m.y;
        let dz = tz - m.z;
        let dist_sq = dx * dx + dz * dz;
        let dist3_sq = dist_sq + dy * dy;
        let min_range = if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER { 6.0 } else { 4.0 };
        let tp_eye = if tp.sneaking { 1.27 } else { PLAYER_EYE_HEIGHT };
        look_at(m, def, tx, ty + tp_eye, tz, false);
        let in_range = dist3_sq <= def.attack_range_sq;
        let los = if in_range {
            has_line_of_sight_dim(w, m.dim, m.x, m.y + mob_eye_height(m, def), m.z, tx, ty + tp_eye, tz)
        } else {
            false
        };

        if !in_range || !los {
            m.ai_state = AIState.Pursue;
            m.draw_ticks = 0;
            navigate_to_with_scratch(s, idx, def, w, tx, ty, tz, def.chase_speed, astar_sc);
        } else {
            m.ai_state = AIState.Shoot;
            if dist_sq < min_range * min_range {
                // Back away from close target while continuing to draw and fire (vanilla Skeleton/Blaze behavior).
                step_horizontal(s, idx, def, w, -dx, -dz, def.wander_speed * 0.65, false);
            } else {
                // Vanilla bow mobs (Skeleton/Stray/Bogged) strafe sideways while drawing.
                let is_bow_mob = def.ranged_proj_kind == RANGED_ARROW
                    || def.ranged_proj_kind == RANGED_ARROW_SLOWNESS
                    || def.ranged_proj_kind == RANGED_ARROW_POISON;
                if is_bow_mob {
                    if m.strafe_ticks <= 0 {
                        m.strafe_ticks = 20;
                        if r.rand_flt() < 0.3 {
                            m.strafe_dir = -m.strafe_dir;
                        }
                    }
                    let sd = m.strafe_dir as f64;
                    step_horizontal(s, idx, def, w, -dz * sd, dx * sd, def.wander_speed * 0.5, false);
                }
            }
            if m.draw_ticks == 0 && m.attack_cooldown == 0 {
                m.draw_ticks = if def.ranged_warmup_ticks > 0 { def.ranged_warmup_ticks as i16 } else { 20 };
            }
            if m.draw_ticks > 0 {
                m.draw_ticks--;
                if m.draw_ticks == 0 && m.attack_cooldown == 0 {
                    enqueue_ranged_shot(s, idx, def, tp);
                    let is_skel = def.species_id == MOB_SKELETON || def.species_id == MOB_STRAY || def.species_id == MOB_BOGGED;
                    m.attack_cooldown = if is_skel { skeleton_attack_interval(def.species_id, w.difficulty) } else { def.attack_cooldown };
                }
            }
        }
    }

    tick_mob_melee_and_passive_goals(s, idx, def, w, pmgr, r, is_day, target_idx, nearest_pidx, nearest_sq, astar_sc);

    // Re-index by idx: BreedGoal inside tick_mob_melee_and_passive_goals may push and reallocate s.mobs.
    if idx < 0 || idx >= s.mobs.len { return; }
    let m_post .= s.mobs[idx];

    // 6. Body Rotation Control
    body_rotation_system(m_post);

    // 7. Ambient Sound Emission (vanilla ~0.0025 per-tick chance when not hurt)
    if m_post.hurt_ticks == 0 && r.rand_flt() < 0.0025 {
        let pitch = 0.95 + r.rand_f32() * 0.1;
        push_sound(s, m_post, def, sound::SoundKind.Ambient, 0.8, pitch);
    }
}

var g_tick_astar_sc = pathfind::AStarScratch {};
var g_push_mob_indices: i64[>..]          = [];
var g_mob_prox:         MobProximity[>..] = [];

fn tick_single_mob_with_scratch(
    s:        Store&,
    idx:      i64,
    w:        world::World&,
    pmgr:     player::Manager&,
    r:        rng&,
    is_day:   bool,
    astar_sc: pathfind::AStarScratch&,
) {
    var prox = MobProximity {};
    tick_single_mob_inner(s, idx, w, pmgr, r, is_day, astar_sc, prox, false);
}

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
    let is_day = is_bright_daylight(w);

    var has_push_player = false;
    var dim_has_online:      bool[3] = [false, false, false];
    var dim_has_push_player: bool[3] = [false, false, false];
    for pi in pmgr.players.len {
        if !pmgr.players[pi].online { continue; }
        let ds = dim_slot(pmgr.players[pi].dim);
        if ds >= 0 {
            dim_has_online[ds] = true;
        }
        if pmgr.players[pi].alive && pmgr.players[pi].gamemode != 3 {
            has_push_player = true;
            if ds >= 0 {
                dim_has_push_player[ds] = true;
            }
        }
    }

    g_mob_prox.clear();
    let count = s.mobs.len;
    for i in count {
        if i >= s.mobs.len { break; }
        g_mob_prox.push(MobProximity {});
        let m .= s.mobs[i];
        if !m.alive {
            if m.spawned_net && m.death_anim_ticks > 0 {
                m.death_anim_ticks--;
            }
            if (!m.spawned_net || m.despawn_notified) && m.dead_ticks < 1000 {
                m.dead_ticks++;
            }
            continue;
        }
        let ds = dim_slot(m.dim);
        let skip_player_scan = ds >= 0 && !dim_has_online[ds];
        tick_single_mob_inner(s, i, w, pmgr, r, is_day, g_tick_astar_sc, g_mob_prox[i], skip_player_scan);
    }

    if s.mobs.len == 0 { return; }

    // 1. Player -> Mob soft collision pushing (mirrors internal/mobs/ai/systems/systems.go:470-518)
    //    Gated by cached Step-0 proximity via triangle inequality to avoid rescanning distant players.
    if has_push_player {
        for i in s.mobs.len {
            let m .= s.mobs[i];
            if !m.alive || !m.is_living || m.nearest_player_id < 0 { continue; }
            let ds = dim_slot(m.dim);
            if ds >= 0 && !dim_has_push_player[ds] { continue; }
            let pdef = def_by_id(m.species);
            let bw, bh = mob_hitbox_size(m, pdef);
            let rad: f64 = bw * 0.5 + 0.3;
            let rad_sq = rad * rad;
            if i < g_mob_prox.len && g_mob_prox[i].valid && g_mob_prox[i].entity_id == m.entity_id && g_mob_prox[i].dim == m.dim {
                let pr .= g_mob_prox[i];
                let mdx = m.x - pr.start_x;
                let mdz = m.z - pr.start_z;
                let moved_sq = mdx * mdx + mdz * mdz;
                if moved_sq == 0.0 {
                    if pr.min_push_xz_sq >= rad_sq { continue; }
                } else {
                    let reach = rad + sqrt(moved_sq);
                    if pr.min_push_xz_sq >= reach * reach { continue; }
                }
            }
            var push_x: f64 = 0.0;
            var push_z: f64 = 0.0;
            for pi in pmgr.players.len {
                if !pmgr.players[pi].online || !pmgr.players[pi].alive || pmgr.players[pi].gamemode == 3 || pmgr.players[pi].dim != m.dim { continue; }
                if m.rider_entity_id == pmgr.players[pi].entity_id { continue; }
                if pmgr.players[pi].y >= m.y + bh || m.y >= pmgr.players[pi].y + 1.8 { continue; }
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

    // 2. Spatial hash grid Mob <-> Mob soft collision pushing, isolated per dimension
    //    (allocation-free hot-path scratch reuse; skips dimensions with < 2 living mobs
    //     and reuses Step-0 cached sim-distance membership via triangle inequality).
    if s.mobs.len < 2 { return; }
    var dim_living_cnt: i32[3] = [0, 0, 0];
    for &m in s.mobs {
        if !m.alive || !m.is_living { continue; }
        let ds = dim_slot(m.dim);
        if ds >= 0 {
            dim_living_cnt[ds]++;
        }
    }

    let push_dims: i32[3] = [world::DIM_OVERWORLD, world::DIM_NETHER, world::DIM_END];
    for di in 3 {
        if dim_living_cnt[di] < 2 { continue; }
        let pdim = push_dims[di];
        let has_dim_online = dim_has_online[di];
        s.push_bodies.clear();
        g_push_mob_indices.clear();
        for i in s.mobs.len {
            if s.mobs[i].alive && s.mobs[i].is_living && s.mobs[i].dim == pdim {
                var in_sim = !has_dim_online;
                if has_dim_online {
                    if i < g_mob_prox.len && g_mob_prox[i].valid && g_mob_prox[i].entity_id == s.mobs[i].entity_id && g_mob_prox[i].dim == pdim {
                        let pr .= g_mob_prox[i];
                        let mdx = s.mobs[i].x - pr.start_x;
                        let mdz = s.mobs[i].z - pr.start_z;
                        let moved_sq = mdx * mdx + mdz * mdz;
                        if moved_sq == 0.0 {
                            in_sim = pr.min_online_xz_sq <= SIM_DIST_SQ;
                        } else {
                            let dm = sqrt(moved_sq);
                            let inner = SIM_DIST - dm;
                            let outer = SIM_DIST + dm;
                            if inner > 0.0 && pr.min_online_xz_sq <= inner * inner {
                                in_sim = true;
                            } else if pr.min_online_xz_sq > outer * outer {
                                in_sim = false;
                            } else {
                                in_sim = is_within_sim_dist_dim(pdim, s.mobs[i].x, s.mobs[i].z, pmgr);
                            }
                        }
                    } else {
                        in_sim = is_within_sim_dist_dim(pdim, s.mobs[i].x, s.mobs[i].z, pmgr);
                    }
                }
                if in_sim {
                    let def = def_by_id(s.mobs[i].species);
                    let bw, bh = mob_hitbox_size(s.mobs[i], def);
                    s.push_bodies.push(spatial::Body { id: s.mobs[i].entity_id, x: s.mobs[i].x, y: s.mobs[i].y, z: s.mobs[i].z, radius: bw * 0.5, height: bh, dim: pdim });
                    g_push_mob_indices.push(i);
                }
            }
        }
        if s.push_bodies.len > 1 {
            spatial::resolve_pushes_with_scratch(s.push_bodies, s.push_next);
            for bi in g_push_mob_indices.len {
                let mi = g_push_mob_indices[bi];
                if mi < 0 || mi >= s.mobs.len || !s.mobs[mi].alive { continue; }
                let px = s.push_bodies[bi].push_x;
                let pz = s.push_bodies[bi].push_z;
                let ov = s.push_bodies[bi].overlaps;
                if px != 0.0 || pz != 0.0 {
                    try_nudge_xz(s.mobs[mi], w, px, pz);
                }
                // Vanilla Java 26.3 LivingEntity.pushEntities entity cramming:
                // >= 24 other overlapping non-passenger pushable entities -> 1-in-4 chance/tick of 6.0 HP damage.
                if ov >= spatial::DEFAULT_MAX_ENTITY_CRAMMING
                    && s.mobs[mi].rider_entity_id <= 0
                    && s.mobs[mi].invuln_ticks <= 0
                {
                    let rand_mod4 = r.rand_int(4) as i32;
                    if spatial::should_apply_cramming(ov, spatial::DEFAULT_MAX_ENTITY_CRAMMING, rand_mod4) {
                        let cram_dmg = spatial::cramming_damage(ov, spatial::DEFAULT_MAX_ENTITY_CRAMMING, rand_mod4) as f32;
                        let _ = damage_mob(s, mi, cram_dmg);
                        if mi < s.mobs.len && s.mobs[mi].alive {
                            s.mobs[mi].invuln_ticks = 10;
                        }
                    }
                }
            }
        }
    }
}
