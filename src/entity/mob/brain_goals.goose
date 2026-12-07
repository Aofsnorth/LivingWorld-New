// Mob GoalSelector + Brain tick orchestration and spatial collision push resolution.
namespace mob;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.player;
import entity.pathfind;
import entity.sound;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.lifecycle;
import entity.mob.physics;
import entity.mob.movement;
import entity.mob.targeting;
import entity.mob.golem;
import entity.mob.hostile_a;
import entity.mob.hostile_b;

const GOAL_CACHE_SIZE:        i64 = 512;
const GOAL_CACHE_MASK:        i64 = 511;
const BREED_SEARCH_RANGE:     f64 = 8.0;
const FOLLOW_PARENT_RANGE:    f64 = 8.0;
const FOLLOW_PARENT_RANGE_SQ: f64 = 64.0;
const FOLLOW_PARENT_STOP_SQ:  f64 = 9.0;

var g_breed_owner_id:  i32[GOAL_CACHE_SIZE] = [-1; GOAL_CACHE_SIZE];
var g_breed_mate_id:   i32[GOAL_CACHE_SIZE] = [-1; GOAL_CACHE_SIZE];
var g_breed_mate_idx:  i64[GOAL_CACHE_SIZE] = [-1; GOAL_CACHE_SIZE];
var g_parent_owner_id: i32[GOAL_CACHE_SIZE] = [-1; GOAL_CACHE_SIZE];
var g_parent_mob_id:   i32[GOAL_CACHE_SIZE] = [-1; GOAL_CACHE_SIZE];
var g_parent_mob_idx:  i64[GOAL_CACHE_SIZE] = [-1; GOAL_CACHE_SIZE];

fn clear_breed_cache_for(eid: i32) {
    let slot = eid & GOAL_CACHE_MASK;
    if g_breed_owner_id[slot] == eid {
        g_breed_mate_id[slot] = -1;
        g_breed_mate_idx[slot] = -1;
    }
}

fn find_breed_mate_idx(s: Store&, idx: i64, m: MobEntity&) -> i64, f64 {
    let slot = m.entity_id & GOAL_CACHE_MASK;
    let sp = m.species;
    let mx = m.x;
    let my = m.y;
    let mz = m.z;
    let mdim = m.dim;
    if g_breed_owner_id[slot] == m.entity_id && g_breed_mate_id[slot] >= 0 {
        let ci = g_breed_mate_idx[slot];
        if ci >= 0 && ci < s.mobs.len && ci != idx {
            let cm .= s.mobs[ci];
            if cm.entity_id == g_breed_mate_id[slot] && cm.alive && cm.love_ticks > 0 && !cm.baby && cm.species == sp && cm.dim == mdim {
                let mdx = cm.x - mx;
                let mdz = cm.z - mz;
                if mdx <= BREED_SEARCH_RANGE && mdx >= -BREED_SEARCH_RANGE && mdz <= BREED_SEARCH_RANGE && mdz >= -BREED_SEARCH_RANGE {
                    let mdy = cm.y - my;
                    if mdy <= BREED_SEARCH_RANGE && mdy >= -BREED_SEARCH_RANGE {
                        let csq = mdx * mdx + mdy * mdy + mdz * mdz;
                        if csq <= BREED_SEARCH_RANGE_SQ {
                            return ci, csq;
                        }
                    }
                }
            }
        }
        g_breed_mate_id[slot] = -1;
        g_breed_mate_idx[slot] = -1;
    }
    var mate_idx: i64 = -1;
    var mate_sq = BREED_SEARCH_RANGE_SQ;
    for mi in s.mobs.len {
        if mi == idx { continue; }
        let om .= s.mobs[mi];
        if !om.alive || om.love_ticks <= 0 || om.baby || om.species != sp || om.dim != mdim { continue; }
        let mdx = om.x - mx;
        if mdx > BREED_SEARCH_RANGE || mdx < -BREED_SEARCH_RANGE { continue; }
        let mdz = om.z - mz;
        if mdz > BREED_SEARCH_RANGE || mdz < -BREED_SEARCH_RANGE { continue; }
        let mdy = om.y - my;
        if mdy > BREED_SEARCH_RANGE || mdy < -BREED_SEARCH_RANGE { continue; }
        let msq = mdx * mdx + mdy * mdy + mdz * mdz;
        if msq <= mate_sq {
            mate_sq = msq;
            mate_idx = mi;
            if msq <= BREED_MATE_RANGE_SQ { break; }
        }
    }
    if mate_idx >= 0 {
        g_breed_owner_id[slot] = m.entity_id;
        g_breed_mate_id[slot] = s.mobs[mate_idx].entity_id;
        g_breed_mate_idx[slot] = mate_idx;
    }
    return mate_idx, mate_sq;
}

fn find_follow_parent_idx(s: Store&, idx: i64, m: MobEntity&) -> i64, f64 {
    let slot = m.entity_id & GOAL_CACHE_MASK;
    let sp = m.species;
    let mx = m.x;
    let mz = m.z;
    let mdim = m.dim;
    if g_parent_owner_id[slot] == m.entity_id && g_parent_mob_id[slot] >= 0 {
        let ci = g_parent_mob_idx[slot];
        if ci >= 0 && ci < s.mobs.len && ci != idx {
            let cm .= s.mobs[ci];
            if cm.entity_id == g_parent_mob_id[slot] && cm.alive && !cm.baby && cm.species == sp && cm.dim == mdim {
                let pdx = cm.x - mx;
                let pdz = cm.z - mz;
                if pdx < FOLLOW_PARENT_RANGE && pdx > -FOLLOW_PARENT_RANGE && pdz < FOLLOW_PARENT_RANGE && pdz > -FOLLOW_PARENT_RANGE {
                    let csq = pdx * pdx + pdz * pdz;
                    if csq < FOLLOW_PARENT_RANGE_SQ && (csq <= FOLLOW_PARENT_STOP_SQ || ((idx + m.ai_tick) & 15) != 0) {
                        return ci, csq;
                    }
                }
            }
        }
        g_parent_mob_id[slot] = -1;
        g_parent_mob_idx[slot] = -1;
    }
    var par_idx: i64 = -1;
    var par_sq = FOLLOW_PARENT_RANGE_SQ;
    for pi in s.mobs.len {
        if pi == idx { continue; }
        let pm .= s.mobs[pi];
        if !pm.alive || pm.baby || pm.species != sp || pm.dim != mdim { continue; }
        let pdx = pm.x - mx;
        if pdx >= FOLLOW_PARENT_RANGE || pdx <= -FOLLOW_PARENT_RANGE { continue; }
        let pdz = pm.z - mz;
        if pdz >= FOLLOW_PARENT_RANGE || pdz <= -FOLLOW_PARENT_RANGE { continue; }
        let psq = pdx * pdx + pdz * pdz;
        if psq < par_sq {
            par_sq = psq;
            par_idx = pi;
            if psq <= FOLLOW_PARENT_STOP_SQ { break; }
        }
    }
    if par_idx >= 0 {
        g_parent_owner_id[slot] = m.entity_id;
        g_parent_mob_id[slot] = s.mobs[par_idx].entity_id;
        g_parent_mob_idx[slot] = par_idx;
    }
    return par_idx, par_sq;
}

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
    // 1. MEM_HURT_BY expiration (100 ticks or attacker offline/dead/other dim)
    if m.hurt_by_entity_id >= 0 {
        let expired = (m.ai_tick - m.hurt_by_tick) > HURT_BY_FORGET_TICKS;
        let pidx = player::find_by_entity_id(pmgr, m.hurt_by_entity_id);
        let invalid = pidx < 0 || pidx >= pmgr.players.len || !pmgr.players[pidx].online || !pmgr.players[pidx].alive || pmgr.players[pidx].dim != m.dim;
        if expired || invalid {
            m.hurt_by_entity_id = -1;
        }
    }

    // 2. MEM_ANGRY_AT expiration (600 ticks or target invalid/other dim)
    if m.anger_target_id >= 0 {
        let expired = m.ai_tick >= m.anger_expire_tick;
        let pidx = player::find_by_entity_id(pmgr, m.anger_target_id);
        let invalid = pidx < 0 || pidx >= pmgr.players.len || !is_valid_combat_target(pmgr.players[pidx]) || pmgr.players[pidx].dim != m.dim;
        if expired || invalid {
            let old_id = m.anger_target_id;
            m.anger_target_id = -1;
            if def.neutral || def.aggravated_by_gaze || def.aggressive_unless_gold {
                m.provoked = false;
            }
            if m.target_entity_id == old_id && !has_memory_hurt_by(m) {
                m.target_entity_id = -1;
            }
        }
    }

    // 3. MEM_ATTACK_TARGET validation (invalidate immediately if offline/dead/creative/spectator/other dim)
    if m.target_entity_id >= 0 {
        let pidx = player::find_by_entity_id(pmgr, m.target_entity_id);
        if pidx < 0 || pidx >= pmgr.players.len || !is_valid_combat_target(pmgr.players[pidx]) || pmgr.players[pidx].dim != m.dim {
            m.target_entity_id = -1;
        }
    }
}

// --- GoalSelector + Brain Orchestration for a Single Mob Tick ---

// Horizontal simulation distance (96 blocks) beyond which mob AI & physics fast-path skip.
const SIM_DIST_SQ: f64 = 9216.0;

fn is_within_sim_dist_dim(dim: i32, x: f64, z: f64, pmgr: player::Manager&) -> bool {
    for pi in pmgr.players.len {
        if !pmgr.players[pi].online || pmgr.players[pi].dim != dim { continue; }
        let dx = pmgr.players[pi].x - x;
        let dz = pmgr.players[pi].z - z;
        if (dx * dx + dz * dz) <= SIM_DIST_SQ { return true; }
    }
    return false;
}

fn is_within_sim_dist(x: f64, z: f64, pmgr: player::Manager&) -> bool {
    return is_within_sim_dist_dim(world::DIM_OVERWORLD, x, z, pmgr);
}

fn tick_mob_melee_and_passive_goals(
    s:            Store&,
    idx:          i64,
    def:          MobDef,
    w:            world::World&,
    pmgr:         player::Manager&,
    r:            rng&,
    is_day:       bool,
    target_idx:   i64,
    nearest_pidx: i64,
    nearest_sq:   f64,
    astar_sc:     pathfind::AStarScratch&,
) {
    if idx < 0 || idx >= s.mobs.len { return; }
    let m .= s.mobs[idx];

    // Vanilla 26.3 Witch self-defense potion drinking (FireResistance / Healing).
    if def.species_id == MOB_WITCH && m.alive {
        let in_water = is_block_wet(world::get_block_dim(w, m.dim, clamp_floor_i32(m.x), clamp_floor_i32(m.y + mob_eye_height(m, def)), clamp_floor_i32(m.z)));
        var t_sq: f64 = 0.0;
        if target_idx >= 0 && target_idx < pmgr.players.len {
            let wdx = pmgr.players[target_idx].x - m.x;
            let wdy = pmgr.players[target_idx].y - m.y;
            let wdz = pmgr.players[target_idx].z - m.z;
            t_sq = wdx * wdx + wdy * wdy + wdz * wdz;
        }
        let self_pot = witch_choose_self_potion(in_water, m.fire_ticks > 0, m.health, m.max_health, t_sq, false, r);
        if self_pot == WitchPotionKind.FireResistance {
            m.fire_ticks = 0;
        } else if self_pot == WitchPotionKind.Healing {
            m.health += 4.0;
            if m.health > m.max_health { m.health = m.max_health; }
        }
    }

    // Goal Priority 3b: MeleeAttackGoal (including Creeper approach, Iron Golem throw, and on-hit effects)
    if target_idx >= 0 && target_idx < pmgr.players.len && w.difficulty > 0 && (def.attack_dmg > 0.0 || def.throw_damage > 0.0 || def.has_explosion)
        && try_acquire_goal(m, GoalKind.MeleeAttack) {
        let tp .= pmgr.players[target_idx];
        let tx = tp.x;
        let ty = tp.y;
        let tz = tp.z;
        let dx = tx - m.x;
        let dz = tz - m.z;
        let dist_sq = dx * dx + dz * dz;
        look_at(m, def, tx, ty + PLAYER_EYE_HEIGHT, tz, true);

        // LeapAtTargetGoal for spiders (FLAG_JUMP, 2..4 blocks away while grounded; footprint-checked against walls)
        if def.movement_mode == MOVE_CLIMB
            && m.on_ground && m.jump_cooldown == 0 && dist_sq >= 4.0 && dist_sq <= 16.0
            && try_acquire_goal(m, GoalKind.LeapAtTarget) {
            let d = sqrt(dist_sq);
            m.vy = 0.42;
            try_nudge_xz(m, w, (dx / d) * 0.4, (dz / d) * 0.4);
            m.on_ground = false;
            m.jump_cooldown = 6;
        }

        let mw, mh = mob_hitbox_size(m, def);
        // Vanilla 1.20.2+ (26.3) Mob.getAttackBoundingBox(): mob AABB inflated horizontally by sqrt(2.04) - 0.6 (~0.8284)
        // intersecting player AABB (width 0.6, height 1.8) with exact vertical overlap.
        let vanilla_reach = mw * 0.5 + 0.8284271247461903 + 0.3;
        let vanilla_reach_sq = vanilla_reach * vanilla_reach;
        let eff_range_sq = if def.attack_range_sq < vanilla_reach_sq { def.attack_range_sq } else { vanilla_reach_sq };
        let tp_h = if tp.sneaking { 1.5 } else { 1.8 };
        let y_overlap = m.y <= ty + tp_h && ty <= m.y + mh;
        let raw_eye = mob_eye_height(m, def);
        let m_eye_y = m.y + (if raw_eye < 1.0 { 1.0 } else { raw_eye });
        let tp_eye_y = ty + (if tp.sneaking { 1.27 } else { PLAYER_EYE_HEIGHT });
        let can_hit = !def.has_explosion && dist_sq <= eff_range_sq && y_overlap
            && has_line_of_sight_dim(w, m.dim, m.x, m_eye_y, m.z, tx, tp_eye_y, tz);
        if !can_hit {
            m.ai_state = AIState.Pursue;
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
                let dy_fly = desired_y - m.y;
                let max_vy: f64 = 0.16;
                let step_y = if dy_fly > max_vy { max_vy } else if dy_fly < -max_vy { -max_vy } else { dy_fly };
                let ny = m.y + step_y;
                if !solid_at_footprint_dim(w, m.dim, m.x, floor(ny) as i32, m.z, MOB_HALF_WIDTH) {
                    m.y = ny;
                }
            }
            // Enderman combat teleport when chasing a distant target (>16 blocks away)
            if def.species_id == MOB_ENDERMAN && dist_sq > 256.0 && m.teleport_cd == 0 {
                if teleport_enderman_random(s, idx, w, r) {
                    m.teleport_cd = 60;
                }
            }
        } else {
            m.ai_state = AIState.Melee;
            if m.attack_cooldown == 0 {
                player::record_damage_cause(tp, "mob", def.name);
                // Vanilla difficulty scaling for mob melee damage: Easy = min(d/2+1, d), Normal = d, Hard = d*1.5
                var eff_dmg = def.attack_dmg;
                if def.species_id == MOB_SLIME || def.species_id == MOB_MAGMA_CUBE {
                    eff_dmg = slime_attack_damage(def.species_id, m.size);
                }
                if def.species_id == MOB_IRON_GOLEM {
                    eff_dmg = iron_golem_roll_attack_damage(w.difficulty as u8, r);
                } else if eff_dmg > 0.0 && w.difficulty == 1 {
                    let easy_d = eff_dmg * 0.5 + 1.0;
                    if easy_d < eff_dmg { eff_dmg = easy_d; }
                } else if eff_dmg > 0.0 && w.difficulty >= 3 {
                    eff_dmg = eff_dmg * 1.5;
                }
                if eff_dmg <= 0.0 {
                    m.attack_cooldown = def.attack_cooldown;
                    return;
                }
                let dealt, blocked = player::apply_melee_damage_from(tp, eff_dmg, false, 0, m.x, m.z);
                if dealt > 0.0 {
                    let klen = sqrt(dist_sq);
                    tp.pending_hurt = true;
                    tp.pending_hurt_yaw = 0.0;
                    tp.pending_kb = true;
                    tp.pending_kb_x = if klen > 0.001 { (dx / klen) * 0.4 } else { 0.0 };
                    tp.pending_kb_y = if def.species_id == MOB_IRON_GOLEM {
                        IRON_GOLEM_FLING_VY
                    } else if def.throw_damage > 0.0 {
                        0.65
                    } else {
                        0.36
                    };
                    tp.pending_kb_z = if klen > 0.001 { (dz / klen) * 0.4 } else { 0.0 };
                }
                push_sound(s, m, def, sound::SoundKind.Attack, 1.0, 1.0);
                if !blocked && dealt > 0.0 && def.throw_damage > 0.0 {
                    let fling_vy = if def.species_id == MOB_IRON_GOLEM { IRON_GOLEM_FLING_VY } else { 0.65 };
                    tp.push_vy += fling_vy;
                    if s.pending_throws.len >= MAX_QUEUE_LEN { s.pending_throws.clear(); }
                    s.pending_throws.push(QueuedThrow { mob_id: m.entity_id, target_id: tp.entity_id, damage: eff_dmg as f32, vy: fling_vy });
                }
                if !blocked && dealt > 0.0 && def.on_hit_effect != player::EFFECT_NONE {
                    let eff_ticks = if def.species_id == MOB_CAVE_SPIDER {
                        cave_spider_poison_ticks(w.difficulty)
                    } else {
                        def.on_hit_effect_ticks
                    };
                    if eff_ticks > 0 {
                        let _ = player::apply_effect(tp, def.on_hit_effect, def.on_hit_effect_amp, eff_ticks);
                        if s.pending_hit_effects.len >= MAX_QUEUE_LEN { s.pending_hit_effects.clear(); }
                        s.pending_hit_effects.push(QueuedHitEffect { mob_id: m.entity_id, target_id: tp.entity_id, effect_id: def.on_hit_effect, amplifier: def.on_hit_effect_amp, ticks: eff_ticks });
                    }
                }
                // Vanilla Bee sting: inflicts Poison (10s Normal / 18s Hard), loses stinger, clears aggro, dies 50-60s later
                if !blocked && def.species_id == MOB_BEE && !m.has_stung {
                    let poison_ticks: i32 = if w.difficulty >= 3 { 360 } else if w.difficulty == 2 { 200 } else { 0 };
                    if poison_ticks > 0 {
                        let _ = player::apply_effect(tp, player::EFFECT_POISON, 0, poison_ticks);
                        if s.pending_hit_effects.len >= MAX_QUEUE_LEN { s.pending_hit_effects.clear(); }
                        s.pending_hit_effects.push(QueuedHitEffect { mob_id: m.entity_id, target_id: tp.entity_id, effect_id: player::EFFECT_POISON, amplifier: 0, ticks: poison_ticks });
                    }
                    m.has_stung = true;
                    m.sting_death_ticks = 1000 + (r.rand_int(200) as i16);
                    m.provoked = false;
                    m.anger_target_id = -1;
                    m.target_entity_id = -1;
                }
                m.attack_cooldown = def.attack_cooldown;
            }
        }
    }

    // Goal Priority 4: BreedGoal (two in-love adults of same species approach and spawn a baby)
    if m.love_ticks > 0 && !m.baby && can_acquire_flags(m.active_flags, FLAG_MOVE | FLAG_LOOK) {
        let breed_scan_due = m.ai_tick <= 4
            || m.ai_state == AIState.Follow
            || ((idx + m.ai_tick) & 3) == 0;
        if breed_scan_due {
            let mate_idx, mate_sq = find_breed_mate_idx(s, idx, m);
            if mate_idx >= 0 && mate_idx < s.mobs.len && try_acquire_goal(m, GoalKind.Breed) {
                let sp = m.species;
                let mate .= s.mobs[mate_idx];
                m.ai_state = AIState.Follow;
                let mx = mate.x;
                let my = mate.y;
                let mz = mate.z;
                look_at(m, def, mx, my + mob_eye_height(mate, def), mz, false);
                if mate_sq <= BREED_MATE_RANGE_SQ {
                    m.love_ticks = 0;
                    m.breed_cooldown = BREEDING_COOLDOWN_TICKS;
                    mate.love_ticks = 0;
                    mate.breed_cooldown = BREEDING_COOLDOWN_TICKS;
                    clear_breed_cache_for(m.entity_id);
                    clear_breed_cache_for(mate.entity_id);
                    let parent_dim = m.dim;
                    let baby_x = (m.x + mx) * 0.5;
                    let baby_y = m.y;
                    let baby_z = (m.z + mz) * 0.5;
                    let _ = spawn_with_options_dim(s, sp, baby_x, baby_y, baby_z, 0, true, parent_dim);
                } else {
                    navigate_to_with_scratch(s, idx, def, w, mx, my, mz, def.wander_speed, astar_sc);
                }
            }
        }
    }

    // Re-index s.mobs[idx] in a fresh helper: BreedGoal's spawn_with_options_dim may push and reallocate s.mobs.
    tick_mob_post_breed_goals(s, idx, def, w, pmgr, r, is_day, nearest_pidx, nearest_sq, astar_sc);
}

fn tick_mob_post_breed_goals(
    s:            Store&,
    idx:          i64,
    def:          MobDef,
    w:            world::World&,
    pmgr:         player::Manager&,
    r:            rng&,
    is_day:       bool,
    nearest_pidx: i64,
    nearest_sq:   f64,
    astar_sc:     pathfind::AStarScratch&,
) {
    if idx < 0 || idx >= s.mobs.len { return; }
    let m .= s.mobs[idx];

    // Goal Priority 5: TemptGoal (passive mobs follow player holding preferred food item)
    if can_acquire_flags(m.active_flags, FLAG_MOVE | FLAG_LOOK) && def.food_item.len > 0
        && nearest_pidx >= 0 && nearest_sq <= TEMPT_RANGE_SQ + 4.0 {
        let tempt_scan_due = m.ai_tick <= 4
            || m.ai_state == AIState.Follow
            || ((idx + m.ai_tick) & 3) == 0;
        if tempt_scan_due {
            let tidx = find_tempting_player(m, def, pmgr);
            if tidx >= 0 && tidx < pmgr.players.len && try_acquire_goal(m, GoalKind.Tempt) {
                let tp .= pmgr.players[tidx];
                m.ai_state = AIState.Follow;
                let tx = tp.x;
                let ty = tp.y;
                let tz = tp.z;
                let dx = tx - m.x;
                let dz = tz - m.z;
                look_at(m, def, tx, ty + PLAYER_EYE_HEIGHT, tz, false);
                if dx * dx + dz * dz > 4.0 {
                    navigate_to_with_scratch(s, idx, def, w, tx, ty, tz, def.wander_speed, astar_sc);
                }
            }
        }
    }

    // Goal Priority 5b: Tamed Wolf Sitting & FollowOwnerGoal (1:1 vanilla)
    if can_acquire_flags(m.active_flags, FLAG_MOVE) && def.species_id == MOB_WOLF && m.tamed {
        if m.sitting {
            m.active_flags |= FLAG_MOVE;
            m.active_move_goal = GoalKind.FollowOwner;
            m.ai_state = AIState.Idle;
        } else if m.owner_entity_id >= 0 {
            let oidx = player::find_by_entity_id(pmgr, m.owner_entity_id);
            if oidx >= 0 && oidx < pmgr.players.len && pmgr.players[oidx].online && pmgr.players[oidx].alive && pmgr.players[oidx].dim == m.dim {
                let op .= pmgr.players[oidx];
                let ox = op.x;
                let oy = op.y;
                let oz = op.z;
                let odx = ox - m.x;
                let ody = oy - m.y;
                let odz = oz - m.z;
                let od_sq = odx * odx + ody * ody + odz * odz;
                if od_sq >= 144.0 {
                    // Vanilla FollowOwnerGoal: search up to 10 safe spots near owner (never Nether/cave roof).
                    let obx = floor(ox) as i32;
                    let oby = floor(oy) as i32;
                    let obz = floor(oz) as i32;
                    var tp_found = false;
                    var tp_x: i32 = obx;
                    var tp_y: i32 = oby;
                    var tp_z: i32 = obz;
                    for _ in 10 {
                        let ddx = (r.rand_int(7) as i32) - 3;
                        let ddy = (r.rand_int(3) as i32) - 1;
                        let ddz = (r.rand_int(7) as i32) - 3;
                        if ddx >= -1 && ddx <= 1 && ddz >= -1 && ddz <= 1 { continue; }
                        let cx = obx + ddx;
                        let cy = oby + ddy;
                        let cz = obz + ddz;
                        let below = world::get_block_dim(w, m.dim, cx, cy - 1, cz);
                        let b0 = world::get_block_dim(w, m.dim, cx, cy, cz);
                        let b1 = world::get_block_dim(w, m.dim, cx, cy + 1, cz);
                        if blocks::is_solid(below) && !blocks::is_fluid(below)
                            && !pathfind::is_fence_or_wall_block(below)
                            && !pathfind::is_fire_hazard_block(below)
                            && !pathfind::is_damage_other_block(below)
                            && !blocks::is_solid(b0) && !blocks::is_fluid(b0)
                            && !pathfind::is_fire_hazard_block(b0)
                            && !pathfind::is_damage_other_block(b0)
                            && !blocks::is_solid(b1) && !blocks::is_fluid(b1) {
                            tp_x = cx;
                            tp_y = cy;
                            tp_z = cz;
                            tp_found = true;
                            break;
                        }
                    }
                    if tp_found {
                        m.x = tp_x + 0.5;
                        m.y = tp_y;
                        m.z = tp_z + 0.5;
                        m.vx = 0.0;
                        m.vy = 0.0;
                        m.vz = 0.0;
                        m.fall_distance = 0.0;
                        release_mob_path(s, idx);
                        m.active_flags |= FLAG_MOVE;
                        m.active_move_goal = GoalKind.FollowOwner;
                    }
                } else if od_sq > 16.0 && try_acquire_goal(m, GoalKind.FollowOwner) {
                    m.ai_state = AIState.Follow;
                    look_at(m, def, ox, oy + PLAYER_EYE_HEIGHT, oz, false);
                    navigate_to_with_scratch(s, idx, def, w, ox, oy, oz, def.chase_speed, astar_sc);
                }
            }
        }
    }

    // Goal Priority 6a: Undead SeekShadeGoal in daylight when burning
    if can_acquire_flags(m.active_flags, FLAG_MOVE | FLAG_LOOK) && m.dim == world::DIM_OVERWORLD && def.burns_in_daylight && is_day && m.fire_ticks > 0 {
        let bx = floor(m.x) as i32;
        let by = floor(m.y) as i32;
        let bz = floor(m.z) as i32;
        let offs: i32[8] = [-4, 0, 4, 0, 0, -4, 0, 4];
        var shade_found = false;
        var sx: f64 = 0.0;
        var sz: f64 = 0.0;
        for oi in 4 {
            let cx = bx + offs[oi * 2];
            let cz = bz + offs[oi * 2 + 1];
            let cblk = world::get_block_dim(w, m.dim, cx, by, cz);
            if !is_sky_exposed_dim(w, m.dim, cx + 0.5, by, cz + 0.5) || is_block_wet(cblk) {
                sx = cx + 0.5;
                sz = cz + 0.5;
                shade_found = true;
                break;
            }
        }
        if shade_found && try_acquire_goal(m, GoalKind.SeekShade) {
            m.ai_state = AIState.Flee;
            navigate_to_with_scratch(s, idx, def, w, sx, m.y, sz, def.chase_speed, astar_sc);
        }
    }

    // Goal Priority 6b: Baby Animal FollowParentGoal (1:1 vanilla)
    if m.baby && !def.hostile && ((idx + m.ai_tick) & 3) == 0 && can_acquire_flags(m.active_flags, FLAG_MOVE | FLAG_LOOK) {
        let par_idx, par_sq = find_follow_parent_idx(s, idx, m);
        if par_idx >= 0 && par_idx < s.mobs.len && par_sq > FOLLOW_PARENT_STOP_SQ && try_acquire_goal(m, GoalKind.FollowParent) {
            let par .= s.mobs[par_idx];
            m.ai_state = AIState.Follow;
            look_at(m, def, par.x, par.y + def.eye_height, par.z, false);
            navigate_to_with_scratch(s, idx, def, w, par.x, par.y, par.z, def.wander_speed * 1.1, astar_sc);
        }
    }

    // Goal Priority 6c: Sheep EatGrassGoal (turns grass_block -> dirt, regrows wool, accelerates baby growth)
    if can_acquire_flags(m.active_flags, FLAG_MOVE) && def.species_id == MOB_SHEEP
        && m.on_ground && m.eat_grass_cd == 0 {
        let chance: f64 = if m.baby { 0.02 } else { 0.001 };
        if r.rand_flt() < chance {
            let gx = floor(m.x) as i32;
            let feet_y = floor(m.y) as i32;
            let gz = floor(m.z) as i32;
            let at_feet = world::get_block_dim(w, m.dim, gx, feet_y, gz);
            let ate_short = at_feet == blocks::SHORT_GRASS;
            let can_eat_block = !ate_short && world::get_block_dim(w, m.dim, gx, feet_y - 1, gz) == blocks::GRASS_BLOCK;
            if (ate_short || can_eat_block) && try_acquire_goal(m, GoalKind.EatGrass) {
                if ate_short {
                    world::set_block_dim(w, m.dim, gx, feet_y, gz, blocks::AIR);
                } else {
                    world::set_block_dim(w, m.dim, gx, feet_y - 1, gz, blocks::DIRT);
                }
                m.sheared = false;
                m.eat_grass_cd = 40;
                if m.baby {
                    m.age_ticks += 1200;
                    if m.age_ticks >= 0 {
                        m.age_ticks = 0;
                        m.baby = false;
                    }
                }
            }
        }
    }

    // Goal Priority 7: RandomStrollGoal (lowest-priority move goal)
    if try_acquire_goal(m, GoalKind.RandomStroll) {
        m.ai_state = AIState.Idle;
        wander_step(s, idx, def, w, r);
    }

    // Goal Priority 8: LookAtPlayerGoal & RandomLookAroundGoal (FLAG_LOOK)
    if can_acquire_flags(m.active_flags, FLAG_LOOK) {
        let look_range = if def.hostile { 8.0 } else { 6.0 };
        if m.look_ticks > 0 {
            m.look_ticks--;
            if nearest_pidx >= 0 && nearest_pidx < pmgr.players.len && nearest_sq <= look_range * look_range {
                let np .= pmgr.players[nearest_pidx];
                let _ = try_acquire_goal(m, GoalKind.LookAtPlayer);
                look_at(m, def, np.x, np.y + PLAYER_EYE_HEIGHT, np.z, m.walk_ticks <= 0);
            } else {
                let _ = try_acquire_goal(m, GoalKind.RandomLookAround);
                m.head_yaw = approach_angle(m.head_yaw, m.look_yaw_target, MAX_HEAD_YAW_TURN) as f32;
                m.head_pitch = approach_angle(m.head_pitch, 0.0, MAX_HEAD_PITCH_TURN) as f32;
                clamp_head_to_body(m);
            }
        } else if nearest_pidx >= 0 && nearest_sq <= look_range * look_range && r.rand_flt() < 0.02 {
            m.look_ticks = 40 + (r.rand_int(40) as i32);
        } else if r.rand_flt() < 0.02 {
            m.look_yaw_target = m.yaw + (r.rand_flt() - 0.5) * 150.0;
            m.look_ticks = 20 + (r.rand_int(40) as i32);
        }
    }
}
