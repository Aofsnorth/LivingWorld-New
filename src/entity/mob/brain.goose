// Mob GoalSelector + Brain tick orchestration and spatial collision push resolution.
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

fn goal_spec(kind: GoalKind) -> GoalSpec {
    return match kind {
        Float => GoalSpec { kind: GoalKind.Float, priority: 0, flags: FLAG_JUMP },
        Panic => GoalSpec { kind: GoalKind.Panic, priority: 1, flags: FLAG_MOVE | FLAG_LOOK },
        Swell => GoalSpec { kind: GoalKind.Swell, priority: 2, flags: FLAG_MOVE | FLAG_LOOK },
        RangedAttack => GoalSpec { kind: GoalKind.RangedAttack, priority: 3, flags: FLAG_MOVE | FLAG_LOOK },
        MeleeAttack => GoalSpec { kind: GoalKind.MeleeAttack, priority: 3, flags: FLAG_MOVE | FLAG_LOOK },
        LeapAtTarget => GoalSpec { kind: GoalKind.LeapAtTarget, priority: 3, flags: FLAG_JUMP },
        Breed => GoalSpec { kind: GoalKind.Breed, priority: 4, flags: FLAG_MOVE | FLAG_LOOK },
        Tempt => GoalSpec { kind: GoalKind.Tempt, priority: 5, flags: FLAG_MOVE | FLAG_LOOK },
        FollowOwner => GoalSpec { kind: GoalKind.FollowOwner, priority: 5, flags: FLAG_MOVE | FLAG_LOOK },
        SeekShade => GoalSpec { kind: GoalKind.SeekShade, priority: 6, flags: FLAG_MOVE | FLAG_LOOK },
        FollowParent => GoalSpec { kind: GoalKind.FollowParent, priority: 6, flags: FLAG_MOVE | FLAG_LOOK },
        EatGrass => GoalSpec { kind: GoalKind.EatGrass, priority: 6, flags: FLAG_MOVE },
        RandomStroll => GoalSpec { kind: GoalKind.RandomStroll, priority: 7, flags: FLAG_MOVE },
        LookAtPlayer => GoalSpec { kind: GoalKind.LookAtPlayer, priority: 8, flags: FLAG_LOOK },
        RandomLookAround => GoalSpec { kind: GoalKind.RandomLookAround, priority: 8, flags: FLAG_LOOK },
        None => GoalSpec { kind: GoalKind.None, priority: 255, flags: 0 },
    };
}

fn can_acquire_flags(active_flags: u8, required_flags: u8) -> bool {
    return (active_flags & required_flags) == 0;
}

fn try_acquire_goal(m: MobEntity&, kind: GoalKind) -> bool {
    let spec = goal_spec(kind);
    if !can_acquire_flags(m.active_flags, spec.flags) {
        return false;
    }
    m.active_flags |= spec.flags;
    if (spec.flags & FLAG_MOVE) != 0 { m.active_move_goal = kind; }
    if (spec.flags & FLAG_LOOK) != 0 { m.active_look_goal = kind; }
    if (spec.flags & FLAG_JUMP) != 0 { m.active_jump_goal = kind; }
    return true;
}

fn has_memory_hurt_by(m: MobEntity&) -> bool {
    return m.hurt_by_entity_id >= 0 && (m.ai_tick - m.hurt_by_tick) <= HURT_BY_FORGET_TICKS;
}

fn has_memory_anger(m: MobEntity&) -> bool {
    return m.anger_target_id >= 0 && m.ai_tick < m.anger_expire_tick;
}

fn has_memory_target(m: MobEntity&) -> bool {
    return m.target_entity_id >= 0;
}

fn expire_brain_memories(m: MobEntity&, def: MobDef, pmgr: player::Manager&) {
    // 1. MEM_HURT_BY expiration (100 ticks or attacker offline/dead)
    if m.hurt_by_entity_id >= 0 {
        let expired = (m.ai_tick - m.hurt_by_tick) > HURT_BY_FORGET_TICKS;
        let pidx = player::find_by_entity_id(pmgr, m.hurt_by_entity_id);
        let invalid = pidx < 0 || !pmgr.players[pidx].online || !pmgr.players[pidx].alive;
        if expired || invalid {
            m.hurt_by_entity_id = -1;
        }
    }

    // 2. MEM_ANGRY_AT expiration (600 ticks or target invalid)
    if m.anger_target_id >= 0 {
        let expired = m.ai_tick >= m.anger_expire_tick;
        let pidx = player::find_by_entity_id(pmgr, m.anger_target_id);
        let invalid = pidx < 0 || !is_valid_combat_target(pmgr.players[pidx]);
        if expired || invalid {
            let old_id = m.anger_target_id;
            m.anger_target_id = -1;
            if def.neutral && !def.aggravated_by_gaze {
                m.provoked = false;
            }
            if m.target_entity_id == old_id && !has_memory_hurt_by(m) {
                m.target_entity_id = -1;
            }
        }
    }

    // 3. MEM_ATTACK_TARGET validation (invalidate immediately if offline/dead/creative/spectator)
    if m.target_entity_id >= 0 {
        let pidx = player::find_by_entity_id(pmgr, m.target_entity_id);
        if pidx < 0 || !is_valid_combat_target(pmgr.players[pidx]) {
            m.target_entity_id = -1;
        }
    }
}

// --- GoalSelector + Brain Orchestration for a Single Mob Tick ---

// Horizontal simulation distance (96 blocks) beyond which mob AI & physics fast-path skip.
const SIM_DIST_SQ: f64 = 9216.0;

fn is_within_sim_dist(x: f64, z: f64, pmgr: player::Manager&) -> bool {
    for pi in pmgr.players.len {
        if !pmgr.players[pi].online { continue; }
        let dx = pmgr.players[pi].x - x;
        let dz = pmgr.players[pi].z - z;
        if (dx * dx + dz * dz) <= SIM_DIST_SQ { return true; }
    }
    return false;
}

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

    // Goal Priority 3b: MeleeAttackGoal (including Creeper approach, Iron Golem throw, and on-hit effects)
    if target_idx >= 0 && w.difficulty > 0 && (def.attack_dmg > 0.0 || def.throw_damage > 0.0 || def.has_explosion)
        && try_acquire_goal(s.mobs[idx], GoalKind.MeleeAttack) {
        let tx = pmgr.players[target_idx].x;
        let ty = pmgr.players[target_idx].y;
        let tz = pmgr.players[target_idx].z;
        let dx = tx - s.mobs[idx].x;
        let dz = tz - s.mobs[idx].z;
        let dist_sq = dx * dx + dz * dz;
        look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, true);

        // LeapAtTargetGoal for spiders (FLAG_JUMP, 2..4 blocks away while grounded; footprint-checked against walls)
        if def.movement_mode == MOVE_CLIMB
            && s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 && dist_sq >= 4.0 && dist_sq <= 16.0
            && try_acquire_goal(s.mobs[idx], GoalKind.LeapAtTarget) {
            let d = sqrt(dist_sq);
            s.mobs[idx].vy = 0.42;
            try_nudge_xz(s.mobs[idx], w, (dx / d) * 0.4, (dz / d) * 0.4);
            s.mobs[idx].on_ground = false;
            s.mobs[idx].jump_cooldown = 6;
        }

        let mw, mh = mob_hitbox_size(s.mobs[idx], def);
        // Vanilla 1.20.2+ (26.3) Mob.getAttackBoundingBox(): mob AABB inflated horizontally by sqrt(2.04) - 0.6 (~0.8284)
        // intersecting player AABB (width 0.6, height 1.8) with exact vertical overlap.
        let vanilla_reach = mw * 0.5 + 0.8284271247461903 + 0.3;
        let vanilla_reach_sq = vanilla_reach * vanilla_reach;
        let eff_range_sq = if def.attack_range_sq < vanilla_reach_sq { def.attack_range_sq } else { vanilla_reach_sq };
        let y_overlap = s.mobs[idx].y <= ty + 1.8 && ty <= s.mobs[idx].y + mh;
        let can_hit = !def.has_explosion && dist_sq <= eff_range_sq && y_overlap
            && has_line_of_sight(w, s.mobs[idx].x, s.mobs[idx].y + 1.0, s.mobs[idx].z, tx, ty + 1.0, tz);
        if !can_hit {
            s.mobs[idx].ai_state = AIState.Pursue;
            navigate_to_with_scratch(s, idx, def, w, tx, ty, tz, def.chase_speed, astar_sc);
            // 3D vertical flight steering for flying/hovering pursuers (Bee, Phantom, Blaze, Ghast)
            if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER {
                let desired_y = if def.species_id == MOB_GHAST {
                    ty + 6.0
                } else if def.species_id == MOB_BLAZE {
                    ty + 2.0
                } else {
                    ty + 0.5
                };
                let dy_fly = desired_y - s.mobs[idx].y;
                let max_vy: f64 = 0.16;
                let step_y = if dy_fly > max_vy { max_vy } else if dy_fly < -max_vy { -max_vy } else { dy_fly };
                let ny = s.mobs[idx].y + step_y;
                if !solid_at_footprint(w, s.mobs[idx].x, floor(ny) as i32, s.mobs[idx].z, MOB_HALF_WIDTH) {
                    s.mobs[idx].y = ny;
                }
            }
            // Enderman combat teleport when chasing a distant target (>16 blocks away)
            if def.species_id == MOB_ENDERMAN && dist_sq > 256.0 && s.mobs[idx].teleport_cd == 0 {
                if teleport_enderman_random(s, idx, w, r) {
                    s.mobs[idx].teleport_cd = 60;
                }
            }
        } else {
            s.mobs[idx].ai_state = AIState.Melee;
            if s.mobs[idx].attack_cooldown == 0 {
                player::record_damage_cause(pmgr.players[target_idx], "mob", def.name);
                // Vanilla difficulty scaling for mob melee damage: Easy = min(d/2+1, d), Normal = d, Hard = d*1.5
                var eff_dmg = def.attack_dmg;
                if def.species_id == MOB_IRON_GOLEM {
                    eff_dmg = iron_golem_roll_attack_damage(w.difficulty as u8, r);
                } else if w.difficulty == 1 {
                    let easy_d = eff_dmg * 0.5 + 1.0;
                    if easy_d < eff_dmg { eff_dmg = easy_d; }
                } else if w.difficulty >= 3 {
                    eff_dmg = eff_dmg * 1.5;
                }
                let dealt, blocked = player::apply_melee_damage(pmgr.players[target_idx], eff_dmg, false, 0);
                if dealt > 0.0 {
                    let klen = sqrt(dist_sq);
                    pmgr.players[target_idx].pending_hurt = true;
                    pmgr.players[target_idx].pending_hurt_yaw = 0.0;
                    pmgr.players[target_idx].pending_kb = true;
                    pmgr.players[target_idx].pending_kb_x = if klen > 0.001 { (dx / klen) * 0.4 } else { 0.0 };
                    pmgr.players[target_idx].pending_kb_y = if def.species_id == MOB_IRON_GOLEM {
                        IRON_GOLEM_FLING_VY
                    } else if def.throw_damage > 0.0 {
                        0.65
                    } else {
                        0.36
                    };
                    pmgr.players[target_idx].pending_kb_z = if klen > 0.001 { (dz / klen) * 0.4 } else { 0.0 };
                }
                push_sound(s, s.mobs[idx], def, sound::SoundKind.Attack, 1.0, 1.0);
                if !blocked && def.throw_damage > 0.0 {
                    let fling_vy = if def.species_id == MOB_IRON_GOLEM { IRON_GOLEM_FLING_VY } else { 0.65 };
                    pmgr.players[target_idx].push_vy += fling_vy;
                    if s.pending_throws.len >= MAX_QUEUE_LEN { s.pending_throws.clear(); }
                    s.pending_throws.push(QueuedThrow { mob_id: s.mobs[idx].entity_id, target_id: pmgr.players[target_idx].entity_id, damage: eff_dmg as f32, vy: fling_vy });
                }
                if !blocked && def.on_hit_effect != player::EFFECT_NONE {
                    let _ = player::apply_effect(pmgr.players[target_idx], def.on_hit_effect, def.on_hit_effect_amp, def.on_hit_effect_ticks);
                    if s.pending_hit_effects.len >= MAX_QUEUE_LEN { s.pending_hit_effects.clear(); }
                    s.pending_hit_effects.push(QueuedHitEffect { mob_id: s.mobs[idx].entity_id, target_id: pmgr.players[target_idx].entity_id, effect_id: def.on_hit_effect, amplifier: def.on_hit_effect_amp, ticks: def.on_hit_effect_ticks });
                }
                // Vanilla Bee sting: inflicts Poison (10s Normal / 18s Hard), loses stinger, clears aggro, dies 50-60s later
                if !blocked && def.species_id == MOB_BEE && !s.mobs[idx].has_stung {
                    let poison_ticks: i32 = if w.difficulty >= 3 { 360 } else if w.difficulty == 2 { 200 } else { 0 };
                    if poison_ticks > 0 {
                        let _ = player::apply_effect(pmgr.players[target_idx], player::EFFECT_POISON, 0, poison_ticks);
                        if s.pending_hit_effects.len >= MAX_QUEUE_LEN { s.pending_hit_effects.clear(); }
                        s.pending_hit_effects.push(QueuedHitEffect { mob_id: s.mobs[idx].entity_id, target_id: pmgr.players[target_idx].entity_id, effect_id: player::EFFECT_POISON, amplifier: 0, ticks: poison_ticks });
                    }
                    s.mobs[idx].has_stung = true;
                    s.mobs[idx].sting_death_ticks = 1000 + (r.rand_int(200) as i16);
                    s.mobs[idx].provoked = false;
                    s.mobs[idx].anger_target_id = -1;
                    s.mobs[idx].target_entity_id = -1;
                }
                s.mobs[idx].attack_cooldown = def.attack_cooldown;
            }
        }
    }

    // Goal Priority 4: BreedGoal (two in-love adults of same species approach and spawn a baby)
    if can_acquire_flags(s.mobs[idx].active_flags, FLAG_MOVE | FLAG_LOOK) && s.mobs[idx].love_ticks > 0 && !s.mobs[idx].baby {
        let breed_scan_due = s.mobs[idx].ai_tick <= 4
            || s.mobs[idx].ai_state == AIState.Follow
            || ((idx + s.mobs[idx].ai_tick) & 3) == 0;
        if breed_scan_due {
            var mate_idx: i64 = -1;
            var mate_sq = BREED_SEARCH_RANGE_SQ;
            let sp = s.mobs[idx].species;
            for mi in s.mobs.len {
                if mi == idx || !s.mobs[mi].alive || s.mobs[mi].species != sp { continue; }
                if s.mobs[mi].baby || s.mobs[mi].love_ticks <= 0 { continue; }
                let mdx = s.mobs[mi].x - s.mobs[idx].x;
                let mdy = s.mobs[mi].y - s.mobs[idx].y;
                let mdz = s.mobs[mi].z - s.mobs[idx].z;
                let msq = mdx * mdx + mdy * mdy + mdz * mdz;
                if msq <= mate_sq {
                    mate_sq = msq;
                    mate_idx = mi;
                }
            }
            if mate_idx >= 0 && try_acquire_goal(s.mobs[idx], GoalKind.Breed) {
                s.mobs[idx].ai_state = AIState.Follow;
                let mx = s.mobs[mate_idx].x;
                let my = s.mobs[mate_idx].y;
                let mz = s.mobs[mate_idx].z;
                look_at(s.mobs[idx], def, mx, my + mob_eye_height(s.mobs[mate_idx], def), mz, false);
                if mate_sq <= BREED_MATE_RANGE_SQ {
                    s.mobs[idx].love_ticks = 0;
                    s.mobs[idx].breed_cooldown = BREEDING_COOLDOWN_TICKS;
                    s.mobs[mate_idx].love_ticks = 0;
                    s.mobs[mate_idx].breed_cooldown = BREEDING_COOLDOWN_TICKS;
                    let _ = spawn_with_options(s, sp, (s.mobs[idx].x + mx) * 0.5, s.mobs[idx].y, (s.mobs[idx].z + mz) * 0.5, 0, true);
                } else {
                    navigate_to_with_scratch(s, idx, def, w, mx, my, mz, def.wander_speed, astar_sc);
                }
            }
        }
    }

    // Goal Priority 5: TemptGoal (passive mobs follow player holding preferred food item)
    if can_acquire_flags(s.mobs[idx].active_flags, FLAG_MOVE | FLAG_LOOK) && def.food_item.len > 0
        && nearest_pidx >= 0 && nearest_sq <= TEMPT_RANGE_SQ + 4.0 {
        let tempt_scan_due = s.mobs[idx].ai_tick <= 4
            || s.mobs[idx].ai_state == AIState.Follow
            || ((idx + s.mobs[idx].ai_tick) & 3) == 0;
        if tempt_scan_due {
            let tidx = find_tempting_player(s.mobs[idx], def, pmgr);
            if tidx >= 0 && try_acquire_goal(s.mobs[idx], GoalKind.Tempt) {
                s.mobs[idx].ai_state = AIState.Follow;
                let tx = pmgr.players[tidx].x;
                let ty = pmgr.players[tidx].y;
                let tz = pmgr.players[tidx].z;
                let dx = tx - s.mobs[idx].x;
                let dz = tz - s.mobs[idx].z;
                look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, false);
                if dx * dx + dz * dz > 4.0 {
                    navigate_to_with_scratch(s, idx, def, w, tx, ty, tz, def.wander_speed, astar_sc);
                }
            }
        }
    }

    // Goal Priority 5b: Tamed Wolf Sitting & FollowOwnerGoal (1:1 vanilla)
    if can_acquire_flags(s.mobs[idx].active_flags, FLAG_MOVE) && def.species_id == MOB_WOLF && s.mobs[idx].tamed {
        if s.mobs[idx].sitting {
            s.mobs[idx].active_flags |= FLAG_MOVE;
            s.mobs[idx].active_move_goal = GoalKind.FollowOwner;
            s.mobs[idx].ai_state = AIState.Idle;
        } else if s.mobs[idx].owner_entity_id >= 0 {
            let oidx = player::find_by_entity_id(pmgr, s.mobs[idx].owner_entity_id);
            if oidx >= 0 && pmgr.players[oidx].online && pmgr.players[oidx].alive {
                let ox = pmgr.players[oidx].x;
                let oy = pmgr.players[oidx].y;
                let oz = pmgr.players[oidx].z;
                let odx = ox - s.mobs[idx].x;
                let odz = oz - s.mobs[idx].z;
                let od_sq = odx * odx + odz * odz;
                if od_sq > 144.0 {
                    // Teleport near owner if >12 blocks away
                    let tx = floor(ox) as i32;
                    let tz = floor(oz) as i32;
                    let sy = world::surface_y(w, tx, tz) + 1;
                    s.mobs[idx].x = ox;
                    s.mobs[idx].y = sy;
                    s.mobs[idx].z = oz;
                    release_mob_path(s, idx);
                    s.mobs[idx].active_flags |= FLAG_MOVE;
                    s.mobs[idx].active_move_goal = GoalKind.FollowOwner;
                } else if od_sq > 16.0 && try_acquire_goal(s.mobs[idx], GoalKind.FollowOwner) {
                    s.mobs[idx].ai_state = AIState.Follow;
                    look_at(s.mobs[idx], def, ox, oy + PLAYER_EYE_HEIGHT, oz, false);
                    navigate_to_with_scratch(s, idx, def, w, ox, oy, oz, def.chase_speed, astar_sc);
                }
            }
        }
    }

    // Goal Priority 6a: Undead SeekShadeGoal in daylight when burning
    if can_acquire_flags(s.mobs[idx].active_flags, FLAG_MOVE | FLAG_LOOK) && def.burns_in_daylight && is_day && s.mobs[idx].fire_ticks > 0 {
        let bx = floor(s.mobs[idx].x) as i32;
        let by = floor(s.mobs[idx].y) as i32;
        let bz = floor(s.mobs[idx].z) as i32;
        let offs: i32[8] = [-4, 0, 4, 0, 0, -4, 0, 4];
        var shade_found = false;
        var sx: f64 = 0.0;
        var sz: f64 = 0.0;
        for oi in 4 {
            let cx = bx + offs[oi * 2];
            let cz = bz + offs[oi * 2 + 1];
            let cblk = world::get_block(w, cx, by, cz);
            if !is_sky_exposed(w, cx + 0.5, by, cz + 0.5) || is_block_wet(cblk) {
                sx = cx + 0.5;
                sz = cz + 0.5;
                shade_found = true;
                break;
            }
        }
        if shade_found && try_acquire_goal(s.mobs[idx], GoalKind.SeekShade) {
            s.mobs[idx].ai_state = AIState.Flee;
            navigate_to_with_scratch(s, idx, def, w, sx, s.mobs[idx].y, sz, def.chase_speed, astar_sc);
        }
    }

    // Goal Priority 6b: Baby Animal FollowParentGoal (1:1 vanilla)
    if can_acquire_flags(s.mobs[idx].active_flags, FLAG_MOVE | FLAG_LOOK) && s.mobs[idx].baby && !def.hostile && ((idx + s.mobs[idx].ai_tick) & 3) == 0 {
        var par_idx: i64 = -1;
        var par_sq:  f64 = 64.0; // 8-block search radius
        let sp = s.mobs[idx].species;
        for pi in s.mobs.len {
            if pi == idx || !s.mobs[pi].alive || s.mobs[pi].baby || s.mobs[pi].species != sp { continue; }
            let pdx = s.mobs[pi].x - s.mobs[idx].x;
            let pdz = s.mobs[pi].z - s.mobs[idx].z;
            let psq = pdx * pdx + pdz * pdz;
            if psq < par_sq {
                par_sq = psq;
                par_idx = pi;
            }
        }
        if par_idx >= 0 && par_sq > 9.0 && try_acquire_goal(s.mobs[idx], GoalKind.FollowParent) {
            s.mobs[idx].ai_state = AIState.Follow;
            look_at(s.mobs[idx], def, s.mobs[par_idx].x, s.mobs[par_idx].y + def.eye_height, s.mobs[par_idx].z, false);
            navigate_to_with_scratch(s, idx, def, w, s.mobs[par_idx].x, s.mobs[par_idx].y, s.mobs[par_idx].z, def.wander_speed * 1.1, astar_sc);
        }
    }

    // Goal Priority 6c: Sheep EatGrassGoal (turns grass_block -> dirt, regrows wool, accelerates baby growth)
    if can_acquire_flags(s.mobs[idx].active_flags, FLAG_MOVE) && def.species_id == MOB_SHEEP
        && s.mobs[idx].on_ground && s.mobs[idx].eat_grass_cd == 0 {
        let chance: f64 = if s.mobs[idx].baby { 0.02 } else { 0.001 };
        if r.rand_flt() < chance {
            let gx = floor(s.mobs[idx].x) as i32;
            let gy = (floor(s.mobs[idx].y) as i32) - 1;
            let gz = floor(s.mobs[idx].z) as i32;
            if world::get_block(w, gx, gy, gz) == blocks::GRASS_BLOCK && try_acquire_goal(s.mobs[idx], GoalKind.EatGrass) {
                world::set_block(w, gx, gy, gz, blocks::DIRT);
                s.mobs[idx].sheared = false;
                s.mobs[idx].eat_grass_cd = 40;
                if s.mobs[idx].baby {
                    s.mobs[idx].age_ticks += 1200;
                }
            }
        }
    }

    // Goal Priority 7: RandomStrollGoal (lowest-priority move goal)
    if try_acquire_goal(s.mobs[idx], GoalKind.RandomStroll) {
        s.mobs[idx].ai_state = AIState.Idle;
        wander_step(s, idx, def, w, r);
    }

    // Goal Priority 8: LookAtPlayerGoal & RandomLookAroundGoal (FLAG_LOOK)
    if can_acquire_flags(s.mobs[idx].active_flags, FLAG_LOOK) {
        let look_range = if def.hostile { 8.0 } else { 6.0 };
        if s.mobs[idx].look_ticks > 0 {
            s.mobs[idx].look_ticks--;
            if nearest_pidx >= 0 && nearest_sq <= look_range * look_range {
                let _ = try_acquire_goal(s.mobs[idx], GoalKind.LookAtPlayer);
                look_at(s.mobs[idx], def, pmgr.players[nearest_pidx].x, pmgr.players[nearest_pidx].y + PLAYER_EYE_HEIGHT, pmgr.players[nearest_pidx].z, s.mobs[idx].walk_ticks <= 0);
            } else {
                let _ = try_acquire_goal(s.mobs[idx], GoalKind.RandomLookAround);
                s.mobs[idx].head_yaw = approach_angle(s.mobs[idx].head_yaw, s.mobs[idx].look_yaw_target, MAX_HEAD_YAW_TURN) as f32;
                s.mobs[idx].head_pitch = approach_angle(s.mobs[idx].head_pitch, 0.0, MAX_HEAD_PITCH_TURN) as f32;
                clamp_head_to_body(s.mobs[idx]);
            }
        } else if nearest_pidx >= 0 && nearest_sq <= look_range * look_range && r.rand_flt() < 0.02 {
            s.mobs[idx].look_ticks = 40 + (r.rand_int(40) as i32);
        } else if r.rand_flt() < 0.02 {
            s.mobs[idx].look_yaw_target = s.mobs[idx].yaw + (r.rand_flt() - 0.5) * 150.0;
            s.mobs[idx].look_ticks = 20 + (r.rand_int(40) as i32);
        }
    }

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
