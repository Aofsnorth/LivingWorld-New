// Mob TargetSelector, Enderman stare detection, food tempting, ranged shots, and body rotation.
namespace mob;

import std;
import math;
import gameplay.item;
import world.world;
import entity.player;
import entity.sound;
import entity.piglin;
import entity.mob.types;
import entity.mob.registry;
import entity.mob.lifecycle;
import entity.mob.physics;
import entity.mob.movement;
import entity.mob.hostile_a;
import entity.mob.hostile_b;

// --- Target Acquisition Goals (TargetSelector) ---

var g_carved_pumpkin_cached: bool = false;
var g_carved_pumpkin_id:     u16  = 0;

fn mtgt_pos_finite(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

fn mtgt_safe_follow_range(r: f64) -> f64 {
    return if is_finite(r) && r > 0.0 { r } else { 0.0 };
}

fn mtgt_max_f64(a: f64, b: f64) -> f64 {
    return if a > b { a } else { b };
}

fn mtgt_slot_item_id(st: item::ItemStack) -> u16 {
    return if item::is_empty(st) { 0 } else { st.item_id };
}

fn carved_pumpkin_item_id() -> u16 {
    if !g_carved_pumpkin_cached {
        g_carved_pumpkin_id = item::id_by_name("minecraft:carved_pumpkin");
        if g_carved_pumpkin_id != 0 {
            g_carved_pumpkin_cached = true;
        }
    }
    return g_carved_pumpkin_id;
}

fn is_valid_combat_target(p: player::Player&) -> bool {
    return p.online
        && p.alive
        && is_finite(p.health)
        && p.health > 0.0
        && p.gamemode != 1
        && p.gamemode != 3
        && mtgt_pos_finite(p.x, p.y, p.z);
}

// Vanilla LivingEntity.getVisibilityPercent: sneaking (0.8x) and invisibility (0.7 * max(armor_pct, 0.1)).
fn target_visibility_scale(p: player::Player&) -> f64 {
    var mod: f64 = 1.0;
    if p.sneaking { mod *= 0.8; }
    if player::has_effect(p, player::EFFECT_INVISIBILITY) {
        var armor_pct: f64 = 0.0;
        if !item::is_empty(p.inventory[player::SLOT_HELMET]) { armor_pct += 0.25; }
        if !item::is_empty(p.inventory[player::SLOT_CHESTPLATE]) { armor_pct += 0.25; }
        if !item::is_empty(p.inventory[player::SLOT_LEGGINGS]) { armor_pct += 0.25; }
        if !item::is_empty(p.inventory[player::SLOT_BOOTS]) { armor_pct += 0.25; }
        if armor_pct < 0.1 { armor_pct = 0.1; }
        mod *= 0.7 * armor_pct;
    }
    return mod;
}

// Vanilla TargetingConditions.test: Math.max(follow_range * visibility_percent, 2.0).
fn effective_follow_range(base_range: f64, p: player::Player&) -> f64 {
    if !is_finite(base_range) || base_range <= 0.0 { return 0.0; }
    var eff = base_range * target_visibility_scale(p);
    if !is_finite(eff) || eff < 2.0 { eff = 2.0; }
    return eff;
}

fn is_spider_bright_daylight(m: MobEntity&, def: MobDef, w: world::World&, is_day: bool) -> bool {
    if !def.aggressive_at_night || !is_day || m.dim != world::DIM_OVERWORLD { return false; }
    if !mtgt_pos_finite(m.x, m.y, m.z) { return false; }
    return is_sky_exposed_dim(w, m.dim, m.x, m.y, m.z);
}

fn player_wearing_gold_for_piglin(p: player::Player&) -> bool {
    if player::wearing_gold(p) { return true; }
    return piglin::is_wearing_gold_armor(
        mtgt_slot_item_id(p.inventory[player::SLOT_HELMET]),
        mtgt_slot_item_id(p.inventory[player::SLOT_CHESTPLATE]),
        mtgt_slot_item_id(p.inventory[player::SLOT_LEGGINGS]),
        mtgt_slot_item_id(p.inventory[player::SLOT_BOOTS]),
    );
}

// Enderman gaze sensor: returns player index if a survival/adventure player (without carved pumpkin)
// is staring at the Enderman's head using vanilla's distance-dependent cone (dot > 1.0 - 0.025 / dist).
fn find_staring_player(m: MobEntity&, w: world::World&, pmgr: player::Manager&) -> i64 {
    if !mtgt_pos_finite(m.x, m.y, m.z) { return -1; }
    var best_idx: i64 = -1;
    var best_dist_sq = GAZE_MAX_DIST * GAZE_MAX_DIST;
    let pumpkin_id = carved_pumpkin_item_id();
    let hx = m.x;
    let hy = m.y + 1.5;
    let hz = m.z;
    for i in pmgr.players.len {
        if i >= pmgr.players.len { break; }
        let p .= pmgr.players[i];
        if !is_valid_combat_target(p) || p.dim != m.dim { continue; }
        if !is_finite(p.yaw) || !is_finite(p.pitch) { continue; }
        let helm = p.inventory[player::SLOT_HELMET];
        if !item::is_empty(helm) && pumpkin_id != 0 && helm.item_id == pumpkin_id { continue; }
        let ex = p.x;
        let ey = p.y + (if p.sneaking { 1.27 } else { PLAYER_EYE_HEIGHT });
        let ez = p.z;
        let dx = hx - ex;
        let dy = hy - ey;
        let dz = hz - ez;
        let dist_sq = dx * dx + dy * dy + dz * dz;
        let eff_gaze = effective_follow_range(GAZE_MAX_DIST, p);
        if !is_finite(dist_sq)
            || dist_sq < 0.000001
            || dist_sq > eff_gaze * eff_gaze
            || dist_sq > best_dist_sq
            || (best_idx >= 0 && dist_sq >= best_dist_sq)
        {
            continue;
        }
        let dist = sqrt(dist_sq);
        if !is_finite(dist) || dist <= 0.0 { continue; }
        let yaw_r = p.yaw * DEG_TO_RAD;
        let pitch_r = p.pitch * DEG_TO_RAD;
        let lx = -sin(yaw_r) * cos(pitch_r);
        let ly = -sin(pitch_r);
        let lz = cos(yaw_r) * cos(pitch_r);
        let dot = (dx * lx + dy * ly + dz * lz) / dist;
        if !is_finite(dot) || !enderman_is_stared_at(false, dot, dist, true) { continue; }
        if !has_line_of_sight_dim(w, m.dim, ex, ey, ez, hx, hy, hz) {
            continue;
        }
        best_idx = i;
        best_dist_sq = dist_sq;
    }
    return best_idx;
}

fn record_target_seen(m: MobEntity&, p: player::Player&) {
    m.last_seen_x = p.x;
    m.last_seen_y = p.y;
    m.last_seen_z = p.z;
    m.last_seen_expire_tick = m.ai_tick + TARGET_UNSEEN_TICKS;
}

// TargetSelector pass: HurtByTargetGoal (prio 1), EndermanGazeGoal (prio 2), NearestAttackableTargetGoal (prio 2).
fn run_target_selector(m: MobEntity&, def: MobDef, w: world::World&, pmgr: player::Manager&, is_day: bool) -> i64 {
    let can_combat = def.attack_dmg > 0.0 || def.throw_damage > 0.0 || def.has_ranged || def.has_explosion;
    if !can_combat || !mtgt_pos_finite(m.x, m.y, m.z) {
        m.target_entity_id = -1;
        return -1;
    }
    if w.difficulty <= 0 {
        m.target_entity_id = -1;
        m.anger_target_id = -1;
        m.hurt_by_entity_id = -1;
        m.provoked = false;
        return -1;
    }
    let follow_r = mtgt_safe_follow_range(def.follow_range);
    // Stagger expensive full player/LOS scans across ticks (every 4 ticks after initial 4-tick spawn window).
    let scan_due = m.ai_tick <= 4 || ((m.entity_id + m.ai_tick) & 3) == 0;

    let cannot_retaliate = (m.species == MOB_WOLF && m.baby)
        || (m.species == MOB_BEE && (m.baby || m.has_stung));

    // Priority 1: HurtByTargetGoal (retaliation within 100 ticks or neutral provocation)
    if !cannot_retaliate
        && m.hurt_by_entity_id >= 0
        && m.ai_tick >= m.hurt_by_tick
        && (m.ai_tick - m.hurt_by_tick) <= HURT_BY_FORGET_TICKS
    {
        let pidx = player::find_by_entity_id(pmgr, m.hurt_by_entity_id);
        if pidx >= 0 && pidx < pmgr.players.len {
            let p .= pmgr.players[pidx];
            let is_own_owner = m.species == MOB_WOLF && m.tamed && m.owner_entity_id == p.entity_id;
            if is_valid_combat_target(p) && p.dim == m.dim && !is_own_owner {
                let hdx = p.x - m.x;
                let hdy = p.y - m.y;
                let hdz = p.z - m.z;
                let hdist_sq = hdx * hdx + hdy * hdy + hdz * hdz;
                let hmax = if def.neutral && follow_r < 32.0 { 32.0 } else { follow_r + 4.0 };
                if is_finite(hdist_sq) && hdist_sq <= hmax * hmax {
                    m.target_entity_id = m.hurt_by_entity_id;
                    record_target_seen(m, p);
                    return pidx;
                }
            }
        }
    }

    // Priority 2a: EndermanGazeGoal (brain anger memory + gaze sensor; expires cleanly after 600 ticks)
    if def.aggravated_by_gaze {
        if m.anger_target_id >= 0 {
            if m.ai_tick < m.anger_expire_tick {
                let pidx = player::find_by_entity_id(pmgr, m.anger_target_id);
                if pidx >= 0 && pidx < pmgr.players.len {
                    let p .= pmgr.players[pidx];
                    if is_valid_combat_target(p) && p.dim == m.dim {
                        let edx = p.x - m.x;
                        let edy = p.y - m.y;
                        let edz = p.z - m.z;
                        let edist_sq = edx * edx + edy * edy + edz * edz;
                        let emax = mtgt_max_f64(follow_r, GAZE_MAX_DIST) + 4.0;
                        if is_finite(edist_sq) && edist_sq <= emax * emax {
                            if scan_due && find_staring_player(m, w, pmgr) == pidx {
                                m.anger_expire_tick = m.ai_tick + GAZE_ANGER_TICKS;
                            }
                            m.target_entity_id = m.anger_target_id;
                            record_target_seen(m, p);
                            return pidx;
                        }
                    }
                }
            }
            m.anger_target_id = -1;
            m.target_entity_id = -1;
        }
        if scan_due {
            let stare_idx = find_staring_player(m, w, pmgr);
            if stare_idx >= 0 && stare_idx < pmgr.players.len {
                let sp .= pmgr.players[stare_idx];
                let eid = sp.entity_id;
                m.anger_target_id = eid;
                m.anger_expire_tick = m.ai_tick + GAZE_ANGER_TICKS;
                m.target_entity_id = eid;
                record_target_seen(m, sp);
                return stare_idx;
            }
        }
        if !m.provoked {
            m.target_entity_id = -1;
            return -1;
        }
    }

    // Priority 2b: Neutral mob anger memory (Wolf, Zombified Piglin, Iron Golem, Bee)
    if def.neutral && !def.aggravated_by_gaze {
        if cannot_retaliate {
            m.anger_target_id = -1;
            m.provoked = false;
            m.target_entity_id = -1;
            return -1;
        }
        if m.anger_target_id >= 0 {
            if m.ai_tick < m.anger_expire_tick {
                let pidx = player::find_by_entity_id(pmgr, m.anger_target_id);
                if pidx >= 0 && pidx < pmgr.players.len {
                    let p .= pmgr.players[pidx];
                    let is_own_owner = m.species == MOB_WOLF && m.tamed && m.owner_entity_id == p.entity_id;
                    if is_valid_combat_target(p) && p.dim == m.dim && !is_own_owner {
                        let ndx = p.x - m.x;
                        let ndy = p.y - m.y;
                        let ndz = p.z - m.z;
                        let ndist_sq = ndx * ndx + ndy * ndy + ndz * ndz;
                        let nmax = if follow_r < 32.0 { 32.0 } else { follow_r + 4.0 };
                        if is_finite(ndist_sq) && ndist_sq <= nmax * nmax {
                            m.target_entity_id = m.anger_target_id;
                            record_target_seen(m, p);
                            return pidx;
                        }
                    }
                }
            }
            m.anger_target_id = -1;
            m.provoked = false;
            m.target_entity_id = -1;
            return -1;
        }
        if !m.provoked {
            m.target_entity_id = -1;
            return -1;
        }
    }

    // Priority 2c: NearestAttackableTargetGoal (with Spider daylight neutrality & Piglin gold neutrality)
    if !cannot_retaliate && (def.hostile || (def.neutral && m.provoked)) {
        if def.aggressive_at_night {
            let sp_light: i32 = if is_spider_bright_daylight(m, def, w, is_day) { 15 } else { 0 };
            if !is_spider_hostile(sp_light, m.provoked) {
                m.target_entity_id = -1;
                return -1;
            }
        }
        if def.aggressive_unless_gold && (m.baby || m.admiring_gold) && !m.provoked {
            m.target_entity_id = -1;
            return -1;
        }

        // Floor LOS origin at +1.0 for short mobs (e.g. Spider) to preserve the 1-block
        // foot-wall LOS contract in tests/test_entity.goose:1013-1023 (sub-1.0 deferred).
        let raw_eye = mob_eye_height(m, def);
        let m_eye_y = m.y + (if !is_finite(raw_eye) || raw_eye < 1.0 { 1.0 } else { raw_eye });

        // Keep existing valid target if within follow_range + 4 (3D) and either visible or within unseen memory TTL (60t)
        if m.target_entity_id >= 0 {
            let cur_idx = player::find_by_entity_id(pmgr, m.target_entity_id);
            if cur_idx >= 0 && cur_idx < pmgr.players.len {
                let cp .= pmgr.players[cur_idx];
                let is_own_owner = m.species == MOB_WOLF && m.tamed && m.owner_entity_id == cp.entity_id;
                if is_valid_combat_target(cp) && cp.dim == m.dim && !is_own_owner {
                    let keep_gold_ok = !def.aggressive_unless_gold || !player_wearing_gold_for_piglin(cp) || m.provoked;
                    let dx = cp.x - m.x;
                    let dy = cp.y - m.y;
                    let dz = cp.z - m.z;
                    let cur_dist_sq = dx * dx + dy * dy + dz * dz;
                    let max_r = follow_r + 4.0;
                    if keep_gold_ok && is_finite(cur_dist_sq) && cur_dist_sq <= max_r * max_r {
                        let cp_eye_y = cp.y + (if cp.sneaking { 1.27 } else { PLAYER_EYE_HEIGHT });
                        let cur_los = has_line_of_sight_dim(
                            w,
                            m.dim,
                            m.x,
                            m_eye_y,
                            m.z,
                            cp.x,
                            cp_eye_y,
                            cp.z,
                        );
                        if cur_los {
                            record_target_seen(m, cp);
                            return cur_idx;
                        }
                        if m.ai_tick < m.last_seen_expire_tick {
                            return cur_idx;
                        }
                    }
                }
            }
            m.target_entity_id = -1;
        }

        // Stagger expensive new-target player & LOS scan across ticks
        if !scan_due {
            m.target_entity_id = -1;
            return -1;
        }

        var best_idx:     i64 = -1;
        var best_dist_sq: f64 = 1.0e18;
        let mx = m.x;
        let my = m.y;
        let mz = m.z;
        for i in pmgr.players.len {
            if i >= pmgr.players.len { break; }
            let p .= pmgr.players[i];
            if !is_valid_combat_target(p) || p.dim != m.dim { continue; }
            if m.species == MOB_WOLF && m.tamed && m.owner_entity_id == p.entity_id { continue; }
            if def.aggressive_unless_gold && player_wearing_gold_for_piglin(p) && !m.provoked {
                continue;
            }
            let dx = p.x - mx;
            let dy = p.y - my;
            let dz = p.z - mz;
            let dist_sq = dx * dx + dy * dy + dz * dz;
            let eff_r = effective_follow_range(follow_r, p);
            if !is_finite(dist_sq) || eff_r <= 0.0 || dist_sq > eff_r * eff_r || dist_sq >= best_dist_sq { continue; }
            let p_eye_y = p.y + (if p.sneaking { 1.27 } else { PLAYER_EYE_HEIGHT });
            if !has_line_of_sight_dim(w, m.dim, mx, m_eye_y, mz, p.x, p_eye_y, p.z) {
                continue;
            }
            best_dist_sq = dist_sq;
            best_idx = i;
        }
        if best_idx >= 0 && best_idx < pmgr.players.len {
            let bp .= pmgr.players[best_idx];
            m.target_entity_id = bp.entity_id;
            record_target_seen(m, bp);
            return best_idx;
        }
    }

    m.target_entity_id = -1;
    return -1;
}

// Checks whether a player holds a food item in mainhand or offhand matching def.food_item (TemptGoal).
fn stack_matches_food(st: item::ItemStack, target_id: u16, food_name: const u8[:]) -> bool {
    if item::is_empty(st) { return false; }
    if target_id != 0 { return st.item_id == target_id; }
    return item::props(st.item_id).name == food_name;
}

fn player_holds_food(p: player::Player&, food_name: const u8[:]) -> bool {
    if food_name.len == 0 { return false; }
    let target_id = item::id_by_name(food_name);
    return stack_matches_food(player::held_item(p), target_id, food_name)
        || stack_matches_food(player::offhand_item(p), target_id, food_name);
}

fn find_tempting_player(m: MobEntity&, def: MobDef, pmgr: player::Manager&) -> i64 {
    if def.food_item.len == 0 || !mtgt_pos_finite(m.x, m.y, m.z) { return -1; }
    let target_id = item::id_by_name(def.food_item);
    var best_idx: i64 = -1;
    var best_sq = TEMPT_RANGE_SQ;
    for i in pmgr.players.len {
        let p .= pmgr.players[i];
        if !p.online
            || !p.alive
            || !is_finite(p.health)
            || p.health <= 0.0
            || p.gamemode == 3
            || p.dim != m.dim
            || !mtgt_pos_finite(p.x, p.y, p.z)
        {
            continue;
        }
        let dx = p.x - m.x;
        let dy = p.y - m.y;
        let dz = p.z - m.z;
        let sq = dx * dx + dy * dy + dz * dz;
        if !is_finite(sq) || sq > best_sq || (best_idx >= 0 && sq >= best_sq) { continue; }
        let matches = stack_matches_food(player::held_item(p), target_id, def.food_item)
            || stack_matches_food(player::offhand_item(p), target_id, def.food_item);
        if matches {
            best_sq = sq;
            best_idx = i;
        }
    }
    return best_idx;
}

// Queues a ranged projectile instead of dealing instant hitscan damage.
fn enqueue_ranged_shot(s: Store&, idx: i64, def: MobDef, target_p: player::Player&) {
    if idx < 0 || idx >= s.mobs.len { return; }
    if s.pending_projectiles.len >= MAX_QUEUE_LEN { return; }
    let m .= s.mobs[idx];
    if !mtgt_pos_finite(m.x, m.y, m.z) { return; }
    if !is_valid_combat_target(target_p) || target_p.dim != m.dim { return; }
    let eye_h = mob_eye_height(m, def);
    let sx = m.x;
    let sy = m.y + (if is_finite(eye_h) { eye_h } else { 1.0 });
    let sz = m.z;
    let dx = target_p.x - sx;
    let dz = target_p.z - sz;
    let horiz_sq = dx * dx + dz * dz;
    let dist = sqrt(horiz_sq);
    let dy = (target_p.y + 1.0) - sy;
    if !is_finite(horiz_sq) || !is_finite(dist) || !is_finite(dy) { return; }
    let yaw = atan2(-dx, dz) * RAD_TO_DEG;
    let arc_comp = if def.ranged_proj_kind == RANGED_SMALL_FIREBALL || def.ranged_proj_kind == RANGED_LARGE_FIREBALL { 0.0 } else { 0.18 * dist };
    let pitch = -atan2(dy + arc_comp, if dist > 0.001 { dist } else { 0.001 }) * RAD_TO_DEG;
    if !is_finite(yaw) || !is_finite(pitch) { return; }

    var dmg = if is_finite(def.fireball_damage) && def.fireball_damage > 0.0 { def.fireball_damage as f64 } else { def.attack_dmg };
    if !is_finite(dmg) || dmg < 0.0 { dmg = 0.0; }
    if dmg <= 0.0 && def.ranged_proj_kind == RANGED_SPLASH_POTION { dmg = 2.0; }
    var eff_id:    u8  = player::EFFECT_NONE;
    var eff_amp:   u8  = 0;
    var eff_ticks: i32 = 0;
    if def.ranged_proj_kind == RANGED_ARROW_SLOWNESS {
        eff_id = player::EFFECT_SLOWNESS;
        eff_ticks = 600;
    } else if def.ranged_proj_kind == RANGED_ARROW_POISON {
        eff_id = player::EFFECT_POISON;
        eff_ticks = 100;
    } else if def.ranged_proj_kind == RANGED_SPLASH_POTION {
        let raw_seed: u64 = ((m.entity_id as u64) * 2654435761) ^ ((m.ai_tick as u64) + 1);
        var wr = rng { if raw_seed == 0 { 1 } else { raw_seed } };
        let pot = witch_choose_attack_potion(
            horiz_sq,
            target_p.health,
            player::has_effect(target_p, player::EFFECT_SLOWNESS),
            player::has_effect(target_p, player::EFFECT_POISON),
            player::has_effect(target_p, player::EFFECT_WEAKNESS),
            wr,
        );
        if pot == WitchPotionKind.Slowness {
            eff_id = player::EFFECT_SLOWNESS;
            eff_ticks = 1800;
            dmg = 0.0;
        } else if pot == WitchPotionKind.Poison {
            eff_id = player::EFFECT_POISON;
            eff_ticks = 900;
            dmg = 0.0;
        } else if pot == WitchPotionKind.Weakness {
            eff_id = player::EFFECT_WEAKNESS;
            eff_ticks = 1800;
            dmg = 0.0;
        } else {
            eff_id = player::EFFECT_INSTANT_DAMAGE;
            eff_ticks = 1;
            dmg = 6.0;
        }
    }

    let blast_power: f32 = if is_finite(def.fireball_radius) && def.fireball_radius > 0.0 { def.fireball_radius as f32 } else { 0.0 };
    s.pending_projectiles.push(QueuedProjectile {
        shooter_id:   m.entity_id,
        target_id:    target_p.entity_id,
        ranged_kind:  def.ranged_proj_kind,
        x:            sx,
        y:            sy,
        z:            sz,
        yaw:          yaw,
        pitch:        pitch,
        damage:       dmg,
        blast_power:  blast_power,
        effect_id:    eff_id,
        effect_amp:   eff_amp,
        effect_ticks: eff_ticks,
        dim:          m.dim,
    });
    push_sound(s, m, def, sound::SoundKind.Shoot, 1.0, 1.0);
    set_body_yaw(m, yaw);
}

// BodyRotationSystem (mirrors vanilla BodyRotationControl / systems.go:392).
fn body_rotation_system(m: MobEntity&) {
    if !is_finite(m.yaw) { m.yaw = 0.0; }
    if !is_finite(m.head_yaw) { m.head_yaw = 0.0; }
    if !is_finite(m.head_pitch) { m.head_pitch = 0.0; }
    let look_active = (m.active_flags & FLAG_LOOK) != 0;
    if m.walk_ticks > 0 {
        m.head_still_ticks = 0;
        if !look_active {
            m.head_yaw = approach_angle(m.head_yaw, m.yaw, MAX_HEAD_YAW_TURN) as f32;
            m.head_pitch = approach_angle(m.head_pitch, 0.0, MAX_HEAD_PITCH_TURN) as f32;
        }
        return;
    }
    if m.head_still_ticks < 30000 {
        m.head_still_ticks++;
    }
    if m.head_still_ticks > BODY_FOLLOW_DELAY {
        let diff = wrap_degrees((m.head_yaw as f64) - m.yaw);
        var step = diff * 0.167;
        if diff > 0.0 {
            if step < 1.0 { step = if diff < 1.0 { diff } else { 1.0 }; }
        } else if diff < 0.0 {
            if step > -1.0 { step = if diff > -1.0 { diff } else { -1.0 }; }
        }
        m.yaw = wrap_degrees(m.yaw + step) as f32;
    }
    clamp_head_to_body(m);
    if !look_active {
        m.head_yaw = approach_angle(m.head_yaw, m.yaw, MAX_HEAD_YAW_TURN) as f32;
        m.head_pitch = approach_angle(m.head_pitch, 0.0, MAX_HEAD_PITCH_TURN) as f32;
    }
}
