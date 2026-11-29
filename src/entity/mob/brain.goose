// Mob GoalSelector + Brain tick orchestration and spatial collision push resolution.
namespace mob;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.player;
import entity.spatial;
import entity.sound;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.lifecycle;
import entity.mob.physics;
import entity.mob.movement;
import entity.mob.targeting;

// --- GoalSelector + Brain Orchestration for a Single Mob Tick ---

fn tick_single_mob(s: Store&, idx: i64, w: world::World&, pmgr: player::Manager&, r: rng&, is_day: bool) {
    let def = def_by_id(s.mobs[idx].species);

    // 1. Advance per-mob timers
    s.mobs[idx].ai_tick++;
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
    if s.mobs[idx].baby {
        s.mobs[idx].age_ticks++;
        if s.mobs[idx].age_ticks >= 0 {
            s.mobs[idx].age_ticks = 0;
            s.mobs[idx].baby = false;
        }
    }

    // 2. Always-on systems (Knockback, Gravity/Water/Fly/Hover, Sunburn, WaterDamage, Despawn)
    knockback_system(s.mobs[idx], w);
    if apply_gravity(s, idx, def, w) { return; }
    if sunburn_system(s, idx, def, w, is_day) { return; }
    if water_damage_system(s, idx, def, w, r) { return; }
    if despawn_system(s.mobs[idx], def, pmgr, r) { return; }

    // 3. Sensors: refresh nearest player memory
    var nearest_pidx: i64 = -1;
    var nearest_sq:   f64 = 1.0e18;
    for pi in pmgr.players.len {
        if !pmgr.players[pi].online || !pmgr.players[pi].alive { continue; }
        let dx = pmgr.players[pi].x - s.mobs[idx].x;
        let dy = pmgr.players[pi].y - s.mobs[idx].y;
        let dz = pmgr.players[pi].z - s.mobs[idx].z;
        let sq = dx * dx + dy * dy + dz * dz;
        if sq < nearest_sq {
            nearest_sq = sq;
            nearest_pidx = pi;
        }
    }
    s.mobs[idx].nearest_player_id = if nearest_pidx >= 0 { pmgr.players[nearest_pidx].entity_id } else { -1 };

    // 4. Target Selector
    let target_idx = run_target_selector(s.mobs[idx], def, w, pmgr, is_day);

    // 5. Goal Selector (priority order with mutually exclusive FLAG_MOVE / FLAG_LOOK / FLAG_JUMP)
    s.mobs[idx].active_flags = 0;

    // Goal Priority 0: FloatGoal (FLAG_JUMP, non-aquatic mobs keep head above water)
    if def.movement_mode != MOVE_SWIM && def.movement_mode != MOVE_FLY && def.movement_mode != MOVE_HOVER {
        let sub_off = if mob_eye_height(s.mobs[idx], def) < 0.9 { 0.42 } else { 0.55 };
        let fx = floor(s.mobs[idx].x) as i32;
        let fz = floor(s.mobs[idx].z) as i32;
        if blocks::is_water(world::get_block(w, fx, floor(s.mobs[idx].y + sub_off) as i32, fz)) {
            s.mobs[idx].active_flags |= FLAG_JUMP;
            if s.mobs[idx].vy < 0.04 {
                s.mobs[idx].vy += 0.035;
                if s.mobs[idx].vy > 0.04 { s.mobs[idx].vy = 0.04; }
            }
            s.mobs[idx].on_ground = false;
        }
    }

    // Goal Priority 1: PanicGoal (passives when hurt or burning; FLAG_MOVE | FLAG_LOOK)
    if !def.hostile && !def.neutral && def.throw_damage == 0.0 {
        let panicking = s.mobs[idx].panic_ticks > 0 || s.mobs[idx].fire_ticks > 0;
        if panicking {
            s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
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
        } else if s.mobs[idx].hurt_by_entity_id >= 0 && (s.mobs[idx].ai_tick - s.mobs[idx].hurt_by_tick) > PANIC_DURATION_TICKS {
            s.mobs[idx].hurt_by_entity_id = -1;
        }
    }

    // Goal Priority 2: SwellGoal (Creeper fuse & detonation trigger; FLAG_MOVE | FLAG_LOOK)
    if def.has_explosion {
        var swelling = false;
        if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 && target_idx >= 0 {
            let tx = pmgr.players[target_idx].x;
            let ty = pmgr.players[target_idx].y;
            let tz = pmgr.players[target_idx].z;
            let dx = tx - s.mobs[idx].x;
            let dy = ty - s.mobs[idx].y;
            let dz = tz - s.mobs[idx].z;
            let d3_sq = dx * dx + dy * dy + dz * dz;
            let los = has_line_of_sight(w, s.mobs[idx].x, s.mobs[idx].y + 1.0, s.mobs[idx].z, tx, ty + 1.0, tz);
            let armed_now = s.mobs[idx].fuse_progress > 0;
            let start_swell = !armed_now && sqrt(dx * dx + dz * dz) <= 3.0 && abs(dy) <= 3.0 && los;
            let keep_swell = armed_now && d3_sq <= 49.0;

            if start_swell || keep_swell {
                s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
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
                        s.pending_explosions.push(QueuedExplosion {
                            mob_id: s.mobs[idx].entity_id,
                            x:      s.mobs[idx].x,
                            y:      s.mobs[idx].y + 1.0,
                            z:      s.mobs[idx].z,
                            power:  def.explosion_power,
                        });
                        s.mobs[idx].alive = false;
                        s.mobs[idx].despawn = true;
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
                if s.mobs[idx].ai_state == AIState.Fuse {
                    s.mobs[idx].ai_state = AIState.Idle;
                }
            }
        }
    }

    // Goal Priority 3a: RangedAttackGoal (Skeleton/Stray/Bogged/Drowned/Witch/Blaze/Ghast)
    if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 && def.has_ranged && target_idx >= 0 {
        s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
        let tx = pmgr.players[target_idx].x;
        let ty = pmgr.players[target_idx].y;
        let tz = pmgr.players[target_idx].z;
        let dx = tx - s.mobs[idx].x;
        let dz = tz - s.mobs[idx].z;
        let dist = sqrt(dx * dx + dz * dz);
        let max_range = sqrt(def.attack_range_sq);
        let min_range = if def.movement_mode == MOVE_FLY || def.movement_mode == MOVE_HOVER { 6.0 } else { 4.0 };
        look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, false);
        let los = has_line_of_sight(w, s.mobs[idx].x, s.mobs[idx].y + 1.6, s.mobs[idx].z, tx, ty + 1.0, tz);

        if dist > max_range || !los {
            s.mobs[idx].ai_state = AIState.Pursue;
            s.mobs[idx].draw_ticks = 0;
            navigate_to(s, idx, def, w, tx, ty, tz, def.chase_speed);
        } else if dist < min_range {
            s.mobs[idx].ai_state = AIState.Pursue;
            s.mobs[idx].draw_ticks = 0;
            flee_from(s, idx, def, w, tx, tz, def.wander_speed, r);
        } else {
            s.mobs[idx].ai_state = AIState.Shoot;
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
            if s.mobs[idx].draw_ticks == 0 && s.mobs[idx].attack_cooldown == 0 {
                s.mobs[idx].draw_ticks = if def.ranged_warmup_ticks > 0 { def.ranged_warmup_ticks } else { 20 };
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
    if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 && target_idx >= 0 && (def.attack_dmg > 0.0 || def.throw_damage > 0.0 || def.has_explosion) {
        s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
        let tx = pmgr.players[target_idx].x;
        let ty = pmgr.players[target_idx].y;
        let tz = pmgr.players[target_idx].z;
        let dx = tx - s.mobs[idx].x;
        let dz = tz - s.mobs[idx].z;
        let dist_sq = dx * dx + dz * dz;
        look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, true);

        // LeapAtTargetGoal for spiders (FLAG_JUMP, 2..4 blocks away while grounded; footprint-checked against walls)
        if (s.mobs[idx].active_flags & FLAG_JUMP) == 0 && def.movement_mode == MOVE_CLIMB
            && s.mobs[idx].on_ground && s.mobs[idx].jump_cooldown == 0 && dist_sq >= 4.0 && dist_sq <= 16.0 {
            let d = sqrt(dist_sq);
            let leap_nx = s.mobs[idx].x + (dx / d) * 0.4;
            let leap_nz = s.mobs[idx].z + (dz / d) * 0.4;
            let leap_fy = floor(s.mobs[idx].y) as i32;
            s.mobs[idx].active_flags |= FLAG_JUMP;
            s.mobs[idx].vy = 0.42;
            if !solid_at_footprint(w, leap_nx, leap_fy, s.mobs[idx].z, MOB_HALF_WIDTH)
                && !solid_at_footprint(w, leap_nx, leap_fy + 1, s.mobs[idx].z, MOB_HALF_WIDTH) {
                s.mobs[idx].x = leap_nx;
            }
            if !solid_at_footprint(w, s.mobs[idx].x, leap_fy, leap_nz, MOB_HALF_WIDTH)
                && !solid_at_footprint(w, s.mobs[idx].x, leap_fy + 1, leap_nz, MOB_HALF_WIDTH) {
                s.mobs[idx].z = leap_nz;
            }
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
        let los = has_line_of_sight(w, s.mobs[idx].x, s.mobs[idx].y + 1.0, s.mobs[idx].z, tx, ty + 1.0, tz);
        if dist_sq > eff_range_sq || !y_overlap || !los || def.has_explosion {
            s.mobs[idx].ai_state = AIState.Pursue;
            navigate_to(s, idx, def, w, tx, ty, tz, def.chase_speed);
        } else {
            s.mobs[idx].ai_state = AIState.Melee;
            if s.mobs[idx].attack_cooldown == 0 {
                player::record_damage_cause(pmgr.players[target_idx], "mob", def.name);
                let dealt, blocked = player::apply_melee_damage(pmgr.players[target_idx], def.attack_dmg, false, 0);
                if dealt > 0.0 {
                    let kdx = tx - s.mobs[idx].x;
                    let kdz = tz - s.mobs[idx].z;
                    let klen = sqrt(kdx * kdx + kdz * kdz);
                    let kx = if klen > 0.001 { (kdx / klen) * 0.4 } else { 0.0 };
                    let kz = if klen > 0.001 { (kdz / klen) * 0.4 } else { 0.0 };
                    let ky = if def.throw_damage > 0.0 { 0.65 } else { 0.36 };
                    pmgr.players[target_idx].pending_hurt = true;
                    pmgr.players[target_idx].pending_hurt_yaw = 0.0;
                    pmgr.players[target_idx].pending_kb = true;
                    pmgr.players[target_idx].pending_kb_x = kx;
                    pmgr.players[target_idx].pending_kb_y = ky;
                    pmgr.players[target_idx].pending_kb_z = kz;
                }
                push_sound(s, s.mobs[idx], def, sound::SoundKind.Attack, 1.0, 1.0);
                if !blocked && def.throw_damage > 0.0 {
                    pmgr.players[target_idx].push_vy += 0.65;
                    if s.pending_throws.len >= MAX_QUEUE_LEN { s.pending_throws.clear(); }
                    s.pending_throws.push(QueuedThrow {
                        mob_id:    s.mobs[idx].entity_id,
                        target_id: pmgr.players[target_idx].entity_id,
                        damage:    def.throw_damage,
                        vy:        0.65,
                    });
                }
                if !blocked && def.on_hit_effect != player::EFFECT_NONE {
                    let _ = player::apply_effect(pmgr.players[target_idx], def.on_hit_effect, def.on_hit_effect_amp, def.on_hit_effect_ticks);
                    if s.pending_hit_effects.len >= MAX_QUEUE_LEN { s.pending_hit_effects.clear(); }
                    s.pending_hit_effects.push(QueuedHitEffect {
                        mob_id:    s.mobs[idx].entity_id,
                        target_id: pmgr.players[target_idx].entity_id,
                        effect_id: def.on_hit_effect,
                        amplifier: def.on_hit_effect_amp,
                        ticks:     def.on_hit_effect_ticks,
                    });
                }
                s.mobs[idx].attack_cooldown = def.attack_cooldown;
            }
        }
    }

    // Goal Priority 4: BreedGoal (two in-love adults of same species approach and spawn a baby)
    if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 && s.mobs[idx].love_ticks > 0 && !s.mobs[idx].baby {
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
        if mate_idx >= 0 {
            s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
            s.mobs[idx].ai_state = AIState.Follow;
            let mx = s.mobs[mate_idx].x;
            let my = s.mobs[mate_idx].y;
            let mz = s.mobs[mate_idx].z;
            look_at(s.mobs[idx], def, mx, my + mob_eye_height(s.mobs[mate_idx], def), mz, false);
            if mate_sq <= BREED_MATE_RANGE_SQ {
                let bx = (s.mobs[idx].x + mx) * 0.5;
                let by = s.mobs[idx].y;
                let bz = (s.mobs[idx].z + mz) * 0.5;
                s.mobs[idx].love_ticks = 0;
                s.mobs[idx].breed_cooldown = BREEDING_COOLDOWN_TICKS;
                s.mobs[mate_idx].love_ticks = 0;
                s.mobs[mate_idx].breed_cooldown = BREEDING_COOLDOWN_TICKS;
                let _ = spawn_with_options(s, sp, bx, by, bz, 0, true);
            } else {
                navigate_to(s, idx, def, w, mx, my, mz, def.wander_speed);
            }
        }
    }

    // Goal Priority 5: TemptGoal (passive mobs follow player holding preferred food item)
    if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 && def.food_item.len > 0 {
        let tidx = find_tempting_player(s.mobs[idx], def, pmgr);
        if tidx >= 0 {
            s.mobs[idx].active_flags |= FLAG_MOVE | FLAG_LOOK;
            s.mobs[idx].ai_state = AIState.Follow;
            let tx = pmgr.players[tidx].x;
            let ty = pmgr.players[tidx].y;
            let tz = pmgr.players[tidx].z;
            let dx = tx - s.mobs[idx].x;
            let dz = tz - s.mobs[idx].z;
            look_at(s.mobs[idx], def, tx, ty + PLAYER_EYE_HEIGHT, tz, false);
            if dx * dx + dz * dz > 4.0 {
                navigate_to(s, idx, def, w, tx, ty, tz, def.wander_speed);
            }
        }
    }

    // Goal Priority 7: RandomStrollGoal (lowest-priority move goal)
    if (s.mobs[idx].active_flags & FLAG_MOVE) == 0 {
        s.mobs[idx].active_flags |= FLAG_MOVE;
        s.mobs[idx].ai_state = AIState.Idle;
        wander_step(s, idx, def, w, r);
    }

    // Goal Priority 8: LookAtPlayerGoal & RandomLookAroundGoal (FLAG_LOOK)
    if (s.mobs[idx].active_flags & FLAG_LOOK) == 0 {
        let look_range = if def.hostile { 8.0 } else { 6.0 };
        if s.mobs[idx].look_ticks > 0 {
            s.mobs[idx].active_flags |= FLAG_LOOK;
            s.mobs[idx].look_ticks--;
            if nearest_pidx >= 0 && nearest_sq <= look_range * look_range {
                look_at(
                    s.mobs[idx],
                    def,
                    pmgr.players[nearest_pidx].x,
                    pmgr.players[nearest_pidx].y + PLAYER_EYE_HEIGHT,
                    pmgr.players[nearest_pidx].z,
                    s.mobs[idx].walk_ticks <= 0,
                );
            } else {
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

fn tick_all(s: Store&, w: world::World&, pmgr: player::Manager&, r: rng&) {
    let is_day = w.daytime < 12000;

    let count = s.mobs.len;
    for i in count {
        if !s.mobs[i].alive {
            if (!s.mobs[i].spawned_net || s.mobs[i].despawn_notified) && s.mobs[i].dead_ticks < 1000 {
                s.mobs[i].dead_ticks++;
            }
            continue;
        }
        tick_single_mob(s, i, w, pmgr, r, is_day);
    }

    // 1. Player -> Mob soft collision pushing (mirrors internal/mobs/ai/systems/systems.go:470-518)
    for &m in s.mobs {
        if !m.alive { continue; }
        var rad: f64 = 0.95;
        if (m.species == MOB_SLIME || m.species == MOB_MAGMA_CUBE) && m.size > 1 {
            rad += ((m.size as i32) - 1) * 0.35;
        }
        let rad_sq = rad * rad;
        var push_x: f64 = 0.0;
        var push_z: f64 = 0.0;
        for p in pmgr.players {
            if !p.online || !p.alive || p.gamemode == 3 { continue; }
            if abs(p.y - m.y) >= 1.2 { continue; }
            var dx = m.x - p.x;
            var dz = m.z - p.z;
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
            let fy = floor(m.y) as i32;
            let nx = m.x + push_x;
            let nz = m.z + push_z;
            if !solid_at_footprint(w, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
                m.x = nx;
            }
            if !solid_at_footprint(w, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
                m.z = nz;
            }
        }
    }

    // 2. Spatial hash grid Mob <-> Mob soft collision pushing (allocation-free hot-path scratch reuse)
    s.push_bodies.clear();
    for m in s.mobs {
        if m.alive {
            let def = def_by_id(m.species);
            let bw, _ = mob_hitbox_size(m, def);
            s.push_bodies.push(spatial::Body { id: m.entity_id, x: m.x, y: m.y, z: m.z, radius: bw * 0.5 });
        }
    }
    if s.push_bodies.len > 1 {
        spatial::resolve_pushes_with_scratch(s.push_bodies, s.push_next);
        var bi: i64 = 0;
        for &m in s.mobs {
            if m.alive {
                let fy = floor(m.y) as i32;
                let nx = m.x + s.push_bodies[bi].push_x;
                let nz = m.z + s.push_bodies[bi].push_z;
                if !solid_at_footprint(w, nx, fy, m.z, MOB_HALF_WIDTH) && !solid_at_footprint(w, nx, fy + 1, m.z, MOB_HALF_WIDTH) {
                    m.x = nx;
                }
                if !solid_at_footprint(w, m.x, fy, nz, MOB_HALF_WIDTH) && !solid_at_footprint(w, m.x, fy + 1, nz, MOB_HALF_WIDTH) {
                    m.z = nz;
                }
                bi++;
            }
        }
    }
}
