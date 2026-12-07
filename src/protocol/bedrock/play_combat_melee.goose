// Bedrock Edition Protocol 2225 melee attack, critical hit, sweep, and tool wear handlers.
namespace bedrock_proto;

import math;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import entity.drops;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.hunger;
import entity.player;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_break;
import protocol.bedrock.play_movement_world;

const ANIMATE_CRITICAL_HIT:  u8  = 4;
const MAX_RUNTIME_ENTITY_ID: u64 = 2147483647;
const BEDROCK_SWEEP_PARTICLE_ID = "livingworld:sweep_attack";
const BEDROCK_SWEEP_RANGE_SQ:                  f64 = 1024.0; // 32.0 * 32.0 (Vanilla normal particle range)
const BEDROCK_DEG_TO_RAD:                      f64 = 0.017453292519943295;
const BEDROCK_SWEEP_EYE_MULT:                  f64 = 0.55;
const BEDROCK_MACE_HEAVY_SMASH_FALL_THRESHOLD: f64 = 5.0;

// Module-level reusable scratch buffers for Bedrock melee combat packet encoding and mob drops.
var g_bmelee_pkt:   u8[>..]              = [];
var g_bsweep_pkt:   u8[>..]              = [];
var g_bmelee_drops: item::ItemStack[>..] = [];

// Compute Java 26.3 Player.sweepAttack() world-space crescent origin 1 block ahead of attacker.
fn bedrock_sweep_particle_pos(p: player::Player&) -> f64, f64, f64 {
    let safe_yaw: f32 = if is_finite(p.yaw) { p.yaw } else { 0.0 };
    let yaw_rad:  f64 = safe_yaw * BEDROCK_DEG_TO_RAD;
    let eye_h = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let sx = p.x - sin(yaw_rad);
    let sy = p.y + eye_h * BEDROCK_SWEEP_EYE_MULT;
    let sz = p.z + cos(yaw_rad);
    return sx, sy, sz;
}

// Broadcast Bedrock custom sweep crescent particle (`livingworld:sweep_attack`, 0x76)
// to the attacker and all connected Bedrock peers in the same dimension within 32 blocks.
// Note: Vanilla Bedrock 1.26.66 defines no sweep sound event (only Java `entity.player.attack.sweep`).
fn emit_bedrock_sweep_fx(s: Server&, attacker_peer_idx: i64, pidx: i64, pmgr: player::Manager&) {
    if s.udp_fd < 0 || pidx < 0 || pidx >= pmgr.players.len { return; }
    let atk_dim = pmgr.players[pidx].dim;
    let sx, sy, sz = bedrock_sweep_particle_pos(pmgr.players[pidx]);
    if !is_finite(sx) || !is_finite(sy) || !is_finite(sz) { return; }
    let dim_u8: u8 = if atk_dim == world::DIM_NETHER {
        bedrock_packets::BEDROCK_DIM_NETHER as u8
    } else if atk_dim == world::DIM_END {
        bedrock_packets::BEDROCK_DIM_END as u8
    } else {
        bedrock_packets::BEDROCK_DIM_OVERWORLD as u8
    };
    g_bsweep_pkt.clear();
    bedrock_packets::encode_spawn_particle_effect(
        g_bsweep_pkt,
        dim_u8,
        -1,
        sx as f32,
        sy as f32,
        sz as f32,
        BEDROCK_SWEEP_PARTICLE_ID,
    );
    for pi in s.peers.len {
        if !s.peers[pi].active || !s.peers[pi].spawned
            || s.peers[pi].port <= 0 || s.peers[pi].current_dim != atk_dim {
            continue;
        }
        if pi == attacker_peer_idx {
            send_reliable(s, pi, g_bsweep_pkt);
            continue;
        }
        let vp_idx = s.peers[pi].player_idx;
        if vp_idx < 0 || vp_idx >= pmgr.players.len { continue; }
        if pmgr.players[vp_idx].dim != atk_dim { continue; }
        let dx = pmgr.players[vp_idx].x - sx;
        let dy = pmgr.players[vp_idx].y - sy;
        let dz = pmgr.players[vp_idx].z - sz;
        if dx * dx + dy * dy + dz * dz <= BEDROCK_SWEEP_RANGE_SQ {
            send_reliable(s, pi, g_bsweep_pkt);
        }
    }
}

fn can_bedrock_crit_hit(p: player::Player&, w: world::World&, cd_strength: f64) -> bool {
    if !combat::is_bedrock_mechanics() && !(cd_strength > combat::ATTACK_COOLDOWN_CRIT_THRESHOLD) {
        return false;
    }
    if !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) { return false; }
    if p.riding_entity_id > 0 || p.flying || p.swimming { return false; }
    if player::has_effect(p, player::EFFECT_BLINDNESS) || player::has_effect(p, player::EFFECT_SLOW_FALLING) {
        return false;
    }
    let in_water = player::is_player_in_water_dim(w, p.dim, p.x, p.y, p.z);
    let feet_blk = world::get_block_dim(w, p.dim, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32);
    if player::is_crit_blocking_block(feet_blk) { return false; }
    let falling = player::is_falling_for_crit(p);
    return combat::is_critical_hit(falling, false, p.sprinting, in_water);
}

fn apply_bedrock_sweep_mobs(
    s:          Server&,
    pidx:       i64,
    skip_midx:  i64,
    cx:         f64,
    cy:         f64,
    cz:         f64,
    sw_dmg:     f64,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    if pidx < 0 || pidx >= pmgr.players.len || !is_finite(sw_dmg) || !(sw_dmg > 0.0) { return; }
    let atk_eid = pmgr.players[pidx].entity_id;
    let atk_dim = pmgr.players[pidx].dim;
    for si in mobs.mobs.len {
        if si == skip_midx || !mobs.mobs[si].alive || mobs.mobs[si].dim != atk_dim { continue; }
        let dy = mobs.mobs[si].y - cy;
        if !(dy >= -1.0 && dy <= 1.0) { continue; }
        let sdx = mobs.mobs[si].x - cx;
        let sdz = mobs.mobs[si].z - cz;
        let sd2 = sdx * sdx + sdz * sdz;
        if !(sd2 <= 1.0) { continue; }
        let _, sdealt, skilled = mob::damage_mob_by_attacker(mobs, si, atk_eid, sw_dmg as f32, 0.0, 0.0);
        if sdealt {
            g_bmelee_pkt.clear();
            bedrock_packets::encode_actor_event(g_bmelee_pkt, mobs.mobs[si].entity_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
            broadcast_game_packet_dim(s, mobs.mobs[si].dim, g_bmelee_pkt);
            if skilled {
                if mobs.mobs[si].rider_entity_id > 0 {
                    let old_rider = mobs.mobs[si].rider_entity_id;
                    mobs.mobs[si].rider_entity_id = -1;
                    dismount_bedrock_rider_by_entity_id(s, pmgr, old_rider, mobs.mobs[si].entity_id, mobs.mobs[si].x, mobs.mobs[si].y, mobs.mobs[si].z, w);
                }
                g_bmelee_drops.clear();
                let sxp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[si].kind), w.rng_state, g_bmelee_drops);
                for ds in g_bmelee_drops {
                    if !item::is_empty(ds) {
                        let _ = drops::spawn_dim(
                            drop_store,
                            mobs.mobs[si].dim,
                            mobs.mobs[si].x,
                            mobs.mobs[si].y + 0.5,
                            mobs.mobs[si].z,
                            ds,
                        );
                    }
                }
                if sxp > 0 {
                    let _ = drops::spawn_xp_split_dim(drop_store, mobs.mobs[si].dim, sxp, mobs.mobs[si].x, mobs.mobs[si].y + 0.5, mobs.mobs[si].z);
                }
            }
        }
    }
}

fn bedrock_melee_tool_wear(item_id: u16) -> i32 {
    if item_id == item::ITEM_AIR || !item::is_damageable(item_id) || item::armor_slot(item_id) > 0 {
        return 0;
    }
    let ip = item::props(item_id);
    return match ip.tool_kind {
        Sword => 1,
        Pickaxe => 2,
        Axe => 2,
        Shovel => 2,
        Shears => 0,
        _ => if item::is_hoe(item_id) { 2 } else if ip.attack_damage > 1.0 { 1 } else { 0 },
    };
}

// Centralized Density enchantment level lookup matching Java item_density_level
// (play_actions_combat.goose). Once ItemStack carries an EnchantSet, read enchant::ENCH_DENSITY here.
fn bedrock_item_density_level(stack: item::ItemStack) -> i32 {
    if item::is_empty(stack) { return 0; }
    return 0;
}

// Vanilla melee damage order for LivingEntity targets:
// 1. Scale base weapon + Strength/Weakness damage by cooldown multiplier.
// 2. Add unscaled Mace smash bonus (piecewise fall distance + Density).
// 3. Apply 1.5x critical hit multiplier to `(scaled_dmg + bonus)` before armor/EPF/resistance.
fn resolve_bedrock_mace_smash(
    held_id:       u16,
    fall_distance: f64,
    elytra_flying: bool,
    density_lvl:   i32,
    scaled_dmg:    f64,
    is_crit:       bool,
) -> bool, f64, f64 {
    let is_smash = combat::can_mace_smash(held_id, fall_distance, elytra_flying);
    var bonus = if is_smash { combat::mace_smash_bonus_damage(fall_distance, density_lvl) } else { 0.0 };
    if !is_finite(bonus) || bonus < 0.0 { bonus = 0.0; }
    var pre_crit = scaled_dmg + bonus;
    if !is_finite(pre_crit) || pre_crit < 0.0 { pre_crit = 0.0; }
    var final_dmg = if is_crit { combat::critical(pre_crit) } else { pre_crit };
    if !is_finite(final_dmg) || final_dmg < 0.0 { final_dmg = 0.0; }
    return is_smash, pre_crit, final_dmg;
}

// Vanilla Bedrock Mace smash sound selection:
// - Airborne target -> mace.smash_air
// - Grounded target with pre-reset fall_distance > 5.0 -> mace.heavy_smash_ground
// - Grounded target with pre-reset fall_distance <= 5.0 -> mace.smash_ground
fn select_bedrock_mace_smash_sound(pre_reset_fall_distance: f64, target_on_ground: bool) -> const u8[:] {
    if !target_on_ground {
        return "mace.smash_air";
    }
    if is_finite(pre_reset_fall_distance) && pre_reset_fall_distance > BEDROCK_MACE_HEAVY_SMASH_FALL_THRESHOLD {
        return "mace.heavy_smash_ground";
    }
    return "mace.smash_ground";
}

fn broadcast_bedrock_mace_smash_sound(
    s:                       Server&,
    dim:                     i32,
    x:                       f64,
    y:                       f64,
    z:                       f64,
    pre_reset_fall_distance: f64,
    target_on_ground:        bool,
) {
    if s.udp_fd < 0 || !is_finite(x) || !is_finite(y) || !is_finite(z) { return; }
    let snd_name = select_bedrock_mace_smash_sound(pre_reset_fall_distance, target_on_ground);
    g_bmelee_pkt.clear();
    bedrock_packets::encode_play_sound(g_bmelee_pkt, snd_name, x as f32, y as f32, z as f32, 1.0, 1.0);
    broadcast_game_packet_dim(s, dim, g_bmelee_pkt);
}

fn handle_bedrock_attack_entity(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    tx:         bedrock_packets::InvTx,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
) {
    // Attack minecart, boat, mob, or player
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if !pmgr.players[pidx].alive || !(pmgr.players[pidx].health > 0.0) || pmgr.players[pidx].gamemode == 3 { return; }
    if tx.target_runtime == 0 || tx.target_runtime > MAX_RUNTIME_ENTITY_ID { return; }
    let atk_gm = pmgr.players[pidx].gamemode;
    let atk_eid = pmgr.players[pidx].entity_id;
    let atk_x = pmgr.players[pidx].x;
    let atk_y = pmgr.players[pidx].y;
    let atk_z = pmgr.players[pidx].z;
    let atk_yaw = pmgr.players[pidx].yaw;
    let atk_pitch = pmgr.players[pidx].pitch;
    let atk_sprinting = pmgr.players[pidx].sprinting;
    let atk_on_ground = pmgr.players[pidx].on_ground;
    let atk_fall_dist = pmgr.players[pidx].fall_distance;
    let atk_elytra_flying = pmgr.players[pidx].elytra_flying;
    let atk_exempt = atk_gm == 1 || pmgr.players[pidx].ac_profile.exempt;
    broadcast_player_swing(s, peer_idx, pmgr, pidx);
    let cur_slot: i64 = if pmgr.players[pidx].selected_slot < 9 { pmgr.players[pidx].selected_slot } else { 0 };
    let hslot:    i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { cur_slot };
    if hslot != cur_slot {
        pmgr.players[pidx].selected_slot = hslot as u8;
        pmgr.players[pidx].attack_ticks = 0;
        pmgr.players[pidx].swing_saved_tick = -1;
        pmgr.players[pidx].swing_saved_attack_ticks = 0;
    }
    let held = pmgr.players[pidx].inventory[hslot];
    let held_id = if !item::is_empty(held) { held.item_id } else { item::ITEM_AIR };
    var base_dmg = combat::weapon_damage(held_id) + player::melee_damage_modifier(pmgr.players[pidx]);
    if !is_finite(base_dmg) || base_dmg < 0.0 { base_dmg = 0.0; }
    if pmgr.players[pidx].swing_saved_tick >= 0
        && (w.age - pmgr.players[pidx].swing_saved_tick) <= 2
        && pmgr.players[pidx].swing_saved_attack_ticks > pmgr.players[pidx].attack_ticks {
        pmgr.players[pidx].attack_ticks = pmgr.players[pidx].swing_saved_attack_ticks;
    }
    pmgr.players[pidx].swing_saved_tick = -1;
    let cd_strength = player::attack_cooldown_strength_for_item(pmgr.players[pidx], held_id);
    let cd_mult = player::attack_cooldown_multiplier_for_item(pmgr.players[pidx], held_id);
    let scaled_dmg = base_dmg * cd_mult;
    let is_crit = can_bedrock_crit_hit(pmgr.players[pidx], w, cd_strength);
    let final_dmg = if is_crit { combat::critical(scaled_dmg) } else { scaled_dmg };
    let safe_yaw: f32 = if is_finite(atk_yaw) { atk_yaw } else { 0.0 };
    let kb = combat::knockback_vector(safe_yaw, atk_sprinting, 0);
    let target_id = tx.target_runtime as i32;
    let atk_dim = pmgr.players[pidx].dim;
    let mc_pre_idx = minecart::find_by_id_dim(minecart::g_minecarts, atk_dim, target_id);
    if mc_pre_idx >= 0 {
        let mc_old_rider = minecart::g_minecarts.items[mc_pre_idx].rider_entity_id;
        let mc_dim = minecart::g_minecarts.items[mc_pre_idx].dim;
        let mc_x = minecart::g_minecarts.items[mc_pre_idx].x;
        let mc_y = minecart::g_minecarts.items[mc_pre_idx].y;
        let mc_z = minecart::g_minecarts.items[mc_pre_idx].z;
        let mdx = mc_x - atk_x;
        let mdy = mc_y - atk_y;
        let mdz = mc_z - atk_z;
        let md2 = mdx * mdx + mdy * mdy + mdz * mdz;
        if !atk_exempt && !(md2 <= 42.25) {
            return;
        }
        let mc_hit, mc_broken = minecart::attack_minecart_dim(
            minecart::g_minecarts,
            atk_dim,
            target_id,
            final_dmg as f32,
            atk_gm == 1,
            drop_store,
            pmgr,
        );
        if mc_hit {
            pmgr.players[pidx].attack_ticks = 0;
            if mc_broken {
                if mc_old_rider > 0 {
                    dismount_bedrock_rider_by_entity_id(s, pmgr, mc_old_rider, target_id, mc_x, mc_y, mc_z, w);
                }
            } else {
                g_bmelee_pkt.clear();
                bedrock_packets::encode_actor_event(g_bmelee_pkt, target_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
                broadcast_game_packet_dim(s, mc_dim, g_bmelee_pkt);
            }
            return;
        }
    }
    let bidx = boat::find_by_entity_id_dim(atk_dim, target_id);
    if bidx >= 0 {
        let bdim = boat::g_boats[bidx].dim;
        let bdx = boat::g_boats[bidx].x - atk_x;
        let bdy = boat::g_boats[bidx].y - atk_y;
        let bdz = boat::g_boats[bidx].z - atk_z;
        let bd2 = bdx * bdx + bdy * bdy + bdz * bdz;
        if !atk_exempt && !(bd2 <= 42.25) {
            return;
        }
        pmgr.players[pidx].attack_ticks = 0;
        let broken, old_rider, drop_item, bx, by, bz = boat::damage_boat_dim(
            bidx,
            atk_dim,
            final_dmg as f32,
            atk_gm == 1,
            boat::ORIGIN_BEDROCK,
        );
        if broken {
            if old_rider > 0 {
                dismount_bedrock_rider_by_entity_id(s, pmgr, old_rider, target_id, bx, by, bz, w);
            }
            g_bmelee_pkt.clear();
            bedrock_packets::encode_remove_actor(g_bmelee_pkt, target_id);
            broadcast_game_packet_dim(s, bdim, g_bmelee_pkt);
            g_bmelee_pkt.clear();
            bedrock_packets::encode_play_sound(g_bmelee_pkt, "dig.wood", bx as f32, by as f32, bz as f32, 0.8, 1.0);
            broadcast_game_packet_dim(s, bdim, g_bmelee_pkt);
            if atk_gm != 1 && drop_item != item::ITEM_AIR {
                let _ = drops::spawn_dim(drop_store, bdim, bx, by + 0.3, bz, item::ItemStack { item_id: drop_item, count: 1 });
            }
        } else {
            g_bmelee_pkt.clear();
            bedrock_packets::encode_actor_event(g_bmelee_pkt, target_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
            broadcast_game_packet_dim(s, bdim, g_bmelee_pkt);
            g_bmelee_pkt.clear();
            bedrock_packets::encode_play_sound(g_bmelee_pkt, "hit.wood", bx as f32, by as f32, bz as f32, 0.8, 1.0);
            broadcast_game_packet_dim(s, bdim, g_bmelee_pkt);
        }
        return;
    }
    let midx = mob::find_by_entity_id(mobs, target_id);
    if midx >= 0 && mobs.mobs[midx].alive {
        let mx = mobs.mobs[midx].x;
        let my = mobs.mobs[midx].y;
        let mz = mobs.mobs[midx].z;
        let m_on_ground = mobs.mobs[midx].on_ground;
        if !anticheat::check_player_attack_dim(pmgr.players[pidx].username, atk_dim, atk_x, atk_y, atk_z, atk_yaw, atk_pitch, mobs.mobs[midx].dim, mx, my + 0.9, mz, atk_exempt) {
            return;
        }
        let density_lvl = bedrock_item_density_level(held);
        let is_mace_smash, _, mob_dmg = resolve_bedrock_mace_smash(
            held_id, atk_fall_dist, atk_elytra_flying, density_lvl, scaled_dmg, is_crit,
        );
        if !plugin::emit_attack(pmgr.players[pidx].username, "mob", mob_dmg as f32) {
            return;
        }
        pmgr.players[pidx].attack_ticks = 0;
        if pmgr.players[pidx].gamemode != 1 {
            hunger::exhaust_attack(pmgr.players[pidx].hunger_state);
        }
        if pmgr.players[pidx].sprinting {
            pmgr.players[pidx].sprinting = false;
            pmgr.players[pidx].meta_dirty = true;
        }
        let _, dealt, killed = mob::damage_mob_by_attacker(mobs, midx, atk_eid, mob_dmg as f32, kb.x, kb.z);
        if dealt {
            if is_mace_smash {
                let pre_reset_fall = atk_fall_dist;
                pmgr.players[pidx].fall_distance = 0.0;
                pmgr.players[pidx].last_fall_distance = 0.0;
                broadcast_bedrock_mace_smash_sound(s, atk_dim, atk_x, atk_y, atk_z, pre_reset_fall, m_on_ground);
            }
            if pmgr.players[pidx].gamemode != 1 {
                let wear = bedrock_melee_tool_wear(held_id);
                if wear > 0 {
                    apply_bedrock_tool_wear(s, peer_idx, pidx, hslot, wear, w, pmgr);
                }
            }
            g_bmelee_pkt.clear();
            bedrock_packets::encode_actor_event(g_bmelee_pkt, target_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
            broadcast_game_packet_dim(s, mobs.mobs[midx].dim, g_bmelee_pkt);
            g_bmelee_pkt.clear();
            bedrock_packets::encode_set_actor_motion(
                g_bmelee_pkt,
                target_id as! u64,
                mobs.mobs[midx].vx as f32,
                mobs.mobs[midx].vy as f32,
                mobs.mobs[midx].vz as f32,
                w.age as! u64,
            );
            broadcast_game_packet_dim(s, mobs.mobs[midx].dim, g_bmelee_pkt);
            if is_crit {
                g_bmelee_pkt.clear();
                bedrock_packets::encode_animate(g_bmelee_pkt, ANIMATE_CRITICAL_HIT, target_id as! u64, "");
                broadcast_game_packet_dim(s, mobs.mobs[midx].dim, g_bmelee_pkt);
            }
            if killed {
                if mobs.mobs[midx].rider_entity_id > 0 {
                    let old_rider = mobs.mobs[midx].rider_entity_id;
                    mobs.mobs[midx].rider_entity_id = -1;
                    dismount_bedrock_rider_by_entity_id(s, pmgr, old_rider, target_id, mobs.mobs[midx].x, mobs.mobs[midx].y, mobs.mobs[midx].z, w);
                }
                g_bmelee_drops.clear();
                let xp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[midx].kind), w.rng_state, g_bmelee_drops);
                for ds in g_bmelee_drops {
                    if !item::is_empty(ds) {
                        let _ = drops::spawn_dim(drop_store, mobs.mobs[midx].dim, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z, ds);
                    }
                }
                if xp > 0 {
                    let _ = drops::spawn_xp_split_dim(drop_store, mobs.mobs[midx].dim, xp, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z);
                }
            }
            if combat::is_sweep_attack(held_id, cd_strength, atk_on_ground, is_crit, atk_sprinting) {
                emit_bedrock_sweep_fx(s, peer_idx, pidx, pmgr);
                let sw_dmg = combat::vanilla_sweep_damage(base_dmg, 0);
                if sw_dmg > 0.0 {
                    apply_bedrock_sweep_mobs(s, pidx, midx, mx, my, mz, sw_dmg, w, pmgr, drop_store, mobs);
                }
            }
        }
    } else {
        for ti in pmgr.players.len {
            if ti != pidx && pmgr.players[ti].online && pmgr.players[ti].alive
                && pmgr.players[ti].health > 0.0 && pmgr.players[ti].gamemode != 3
                && pmgr.players[ti].entity_id == target_id {
                let vt_x = pmgr.players[ti].x;
                let vt_y = pmgr.players[ti].y;
                let vt_z = pmgr.players[ti].z;
                let vt_on_ground = pmgr.players[ti].on_ground;
                if !anticheat::check_player_attack_dim(pmgr.players[pidx].username, atk_dim, atk_x, atk_y, atk_z, atk_yaw, atk_pitch, pmgr.players[ti].dim, vt_x, vt_y + 1.0, vt_z, atk_exempt) {
                    break;
                }
                let density_lvl = bedrock_item_density_level(held);
                let is_mace_smash, pvp_pre_crit_dmg, pvp_final_dmg = resolve_bedrock_mace_smash(
                    held_id, atk_fall_dist, atk_elytra_flying, density_lvl, scaled_dmg, is_crit,
                );
                if !plugin::emit_attack(pmgr.players[pidx].username, pmgr.players[ti].username, pvp_final_dmg as f32) {
                    break;
                }
                pmgr.players[pidx].attack_ticks = 0;
                if pmgr.players[pidx].gamemode != 1 {
                    hunger::exhaust_attack(pmgr.players[pidx].hunger_state);
                }
                if pmgr.players[pidx].sprinting {
                    pmgr.players[pidx].sprinting = false;
                    pmgr.players[pidx].meta_dirty = true;
                }
                let pvp_cause: const u8[:] = if is_mace_smash { "mace_smash" } else { "player" };
                player::record_damage_cause(pmgr.players[ti], pvp_cause, pmgr.players[pidx].username);
                let dealt, _ = player::apply_melee_damage_from(pmgr.players[ti], pvp_pre_crit_dmg, is_crit, held_id, atk_x, atk_z);
                if dealt > 0.0 {
                    if is_mace_smash {
                        let pre_reset_fall = atk_fall_dist;
                        pmgr.players[pidx].fall_distance = 0.0;
                        pmgr.players[pidx].last_fall_distance = 0.0;
                        broadcast_bedrock_mace_smash_sound(s, atk_dim, atk_x, atk_y, atk_z, pre_reset_fall, vt_on_ground);
                    }
                    if pmgr.players[pidx].gamemode != 1 {
                        let wear = bedrock_melee_tool_wear(held_id);
                        if wear > 0 {
                            apply_bedrock_tool_wear(s, peer_idx, pidx, hslot, wear, w, pmgr);
                        }
                    }
                    // Queue PvP hurt/crit/knockback/vitals for unified single-delivery broadcast in crossplay::sync_player_combat
                    pmgr.players[ti].pending_kb = true;
                    pmgr.players[ti].kb_grace_ticks = 10;
                    pmgr.players[ti].pending_kb_x = kb.x;
                    pmgr.players[ti].pending_kb_y = kb.y;
                    pmgr.players[ti].pending_kb_z = kb.z;
                    pmgr.players[ti].pending_hurt = true;
                    pmgr.players[ti].pending_hurt_yaw = safe_yaw;
                    if is_crit { pmgr.players[ti].pending_crit = true; }
                    if combat::is_sweep_attack(held_id, cd_strength, atk_on_ground, is_crit, atk_sprinting) {
                        emit_bedrock_sweep_fx(s, peer_idx, pidx, pmgr);
                        let sw_dmg = combat::vanilla_sweep_damage(base_dmg, 0);
                        if sw_dmg > 0.0 {
                            apply_bedrock_sweep_mobs(
                                s, pidx, -1, vt_x, vt_y, vt_z, sw_dmg, w, pmgr, drop_store, mobs,
                            );
                            for oi in pmgr.players.len {
                                if oi == pidx || oi == ti || !pmgr.players[oi].online || !pmgr.players[oi].alive
                                    || !(pmgr.players[oi].health > 0.0)
                                    || pmgr.players[oi].dim != atk_dim || pmgr.players[oi].gamemode == 1 || pmgr.players[oi].gamemode == 3 {
                                    continue;
                                }
                                let dy = pmgr.players[oi].y - vt_y;
                                if !(dy >= -1.0 && dy <= 1.0) { continue; }
                                let sdx = pmgr.players[oi].x - vt_x;
                                let sdz = pmgr.players[oi].z - vt_z;
                                let sd2 = sdx * sdx + sdz * sdz;
                                if !(sd2 <= 1.0) { continue; }
                                player::record_damage_cause(pmgr.players[oi], "player", pmgr.players[pidx].username);
                                let sdealt, _ = player::apply_melee_damage_from(pmgr.players[oi], sw_dmg, false, held_id, atk_x, atk_z);
                                if sdealt > 0.0 {
                                    pmgr.players[oi].pending_hurt = true;
                                    pmgr.players[oi].pending_hurt_yaw = safe_yaw;
                                }
                            }
                        }
                    }
                }
                break;
            }
        }
    }
}
