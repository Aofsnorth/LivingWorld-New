// Bedrock Edition Protocol 2225 melee attack, critical hit, sweep, and tool wear handlers.
namespace bedrock_proto;

import math;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import gameplay.experience;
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

const ANIMATE_CRITICAL_HIT: u8 = 4;

fn can_bedrock_crit_hit(p: player::Player&, w: world::World&, cd_strength: f64) -> bool {
    if !combat::is_bedrock_mechanics() && cd_strength <= combat::ATTACK_COOLDOWN_CRIT_THRESHOLD {
        return false;
    }
    if p.riding_entity_id > 0 || p.flying || p.swimming { return false; }
    if player::has_effect(p, player::EFFECT_BLINDNESS) || player::has_effect(p, player::EFFECT_SLOW_FALLING) {
        return false;
    }
    let in_water = player::is_player_in_water(w, p.x, p.y, p.z);
    let feet_blk = world::get_block(w, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32);
    if player::is_crit_blocking_block(feet_blk) { return false; }
    let falling = player::is_falling_for_crit(p);
    return combat::is_critical_hit(falling, false, p.sprinting, in_water);
}

fn apply_bedrock_sweep_mobs(
    s:          Server&,
    peer_idx:   i64,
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
    let atk_eid = pmgr.players[pidx].entity_id;
    for si in mobs.mobs.len {
        if si == skip_midx || !mobs.mobs[si].alive { continue; }
        let dy = mobs.mobs[si].y - cy;
        if dy > 1.0 || dy < -1.0 { continue; }
        let sdx = mobs.mobs[si].x - cx;
        let sdz = mobs.mobs[si].z - cz;
        if sdx * sdx + sdz * sdz > 1.0 { continue; }
        let _, sdealt, skilled = mob::damage_mob_by_attacker(mobs, si, atk_eid, sw_dmg as f32, 0.0, 0.0);
        if sdealt {
            var shurt: u8[>..] = [];
            bedrock_packets::encode_actor_event(shurt, mobs.mobs[si].entity_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
            broadcast_game_packet(s, shurt);
            if skilled {
                var sdrops: item::ItemStack[>..] = [];
                let sxp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[si].kind), w.rng_state, sdrops);
                for ds in sdrops {
                    if !item::is_empty(ds) {
                        let _ = drops::spawn(
                            drop_store,
                            mobs.mobs[si].x,
                            mobs.mobs[si].y + 0.5,
                            mobs.mobs[si].z,
                            ds,
                        );
                    }
                }
                if sxp > 0 {
                    let prev_lvl = pmgr.players[pidx].xp_state.level;
                    pmgr.players[pidx].xp_state = experience::add_points(pmgr.players[pidx].xp_state, sxp);
                    let xs = pmgr.players[pidx].xp_state;
                    let xp_p = pmgr.players[pidx];
                    var xpkt: u8[>..] = [];
                    bedrock_packets::encode_update_xp_attributes(
                        xpkt,
                        xp_p.entity_id as! u64,
                        xs.level,
                        xs.progress,
                        w.age as! u64,
                    );
                    send_reliable(s, peer_idx, xpkt);
                    let sname: const u8[:] = if xs.level > prev_lvl { "random.levelup" } else { "random.orb" };
                    let svol:  f32         = if xs.level > prev_lvl { 0.75 } else { 0.2 };
                    var xsnd: u8[>..] = [];
                    bedrock_packets::encode_play_sound(
                        xsnd,
                        sname,
                        xp_p.x as f32,
                        xp_p.y as f32,
                        xp_p.z as f32,
                        svol,
                        1.0,
                    );
                    send_reliable(s, peer_idx, xsnd);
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
    let p_atk = pmgr.players[pidx];
    if p_atk.health <= 0.0 || p_atk.gamemode == 3 { return; }
    broadcast_player_swing(s, peer_idx, pmgr, pidx);
    let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { p_atk.selected_slot };
    let held = p_atk.inventory[hslot];
    let held_id = if !item::is_empty(held) { held.item_id } else { item::ITEM_AIR };
    let base_dmg = combat::weapon_damage(held_id);
    let cd_strength = player::attack_cooldown_strength_for_item(pmgr.players[pidx], held_id);
    let cd_mult = player::attack_cooldown_multiplier_for_item(pmgr.players[pidx], held_id);
    let scaled_dmg = base_dmg * cd_mult;
    let is_crit = can_bedrock_crit_hit(pmgr.players[pidx], w, cd_strength);
    let final_dmg = if is_crit { combat::critical(scaled_dmg) } else { scaled_dmg };
    let kb = combat::knockback_vector(p_atk.yaw, p_atk.sprinting, 0);
    let target_id = tx.target_runtime as i32;
    var mc_old_rider: i32 = -1;
    var mc_x:         f64 = 0.0;
    var mc_y:         f64 = 0.0;
    var mc_z:         f64 = 0.0;
    let mc_pre_idx = minecart::find_by_id(minecart::g_minecarts, target_id);
    if mc_pre_idx >= 0 {
        mc_old_rider = minecart::g_minecarts.items[mc_pre_idx].rider_entity_id;
        mc_x = minecart::g_minecarts.items[mc_pre_idx].x;
        mc_y = minecart::g_minecarts.items[mc_pre_idx].y;
        mc_z = minecart::g_minecarts.items[mc_pre_idx].z;
    }
    let mc_hit, mc_broken = minecart::attack_minecart(
        minecart::g_minecarts,
        target_id,
        final_dmg as f32,
        p_atk.gamemode == 1,
        drop_store,
        pmgr,
    );
    if mc_hit {
        pmgr.players[pidx].attack_ticks = 0;
        if mc_broken && mc_old_rider > 0 {
            dismount_bedrock_rider_by_entity_id(s, pmgr, mc_old_rider, target_id, mc_x, mc_y, mc_z, w);
        }
        return;
    }
    let atk_exempt = p_atk.gamemode == 1 || p_atk.ac_profile.exempt;
    let bidx = boat::find_by_entity_id(target_id);
    if bidx >= 0 {
        let bt = boat::g_boats[bidx];
        let bdx = bt.x - p_atk.x;
        let bdy = bt.y - p_atk.y;
        let bdz = bt.z - p_atk.z;
        if !atk_exempt && (bdx * bdx + bdy * bdy + bdz * bdz) > 42.25 {
            return;
        }
        pmgr.players[pidx].attack_ticks = 0;
        let broken, old_rider, drop_item, bx, by, bz = boat::damage_boat(
            bidx,
            final_dmg as f32,
            p_atk.gamemode == 1,
            boat::ORIGIN_BEDROCK,
        );
        if broken {
            if old_rider > 0 {
                dismount_bedrock_rider_by_entity_id(s, pmgr, old_rider, target_id, bx, by, bz, w);
            }
            var rm: u8[>..] = [];
            bedrock_packets::encode_remove_actor(rm, target_id);
            broadcast_game_packet(s, rm);
            var snd: u8[>..] = [];
            bedrock_packets::encode_play_sound(snd, "dig.wood", bx as f32, by as f32, bz as f32, 0.8, 1.0);
            broadcast_game_packet(s, snd);
            if p_atk.gamemode != 1 && drop_item != item::ITEM_AIR {
                let _ = drops::spawn(drop_store, bx, by + 0.3, bz, item::ItemStack { item_id: drop_item, count: 1 });
            }
        } else {
            var bh: u8[>..] = [];
            bedrock_packets::encode_actor_event(bh, target_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
            broadcast_game_packet(s, bh);
            var snd: u8[>..] = [];
            bedrock_packets::encode_play_sound(snd, "hit.wood", bx as f32, by as f32, bz as f32, 0.8, 1.0);
            broadcast_game_packet(s, snd);
        }
        return;
    }
    let midx = mob::find_by_entity_id(mobs, target_id);
    if midx >= 0 {
        let m = mobs.mobs[midx];
        if !anticheat::check_player_attack(p_atk.username, p_atk.x, p_atk.y, p_atk.z, p_atk.yaw, p_atk.pitch, m.x, m.y + 0.9, m.z, atk_exempt) {
            return;
        }
        if !plugin::emit_attack(p_atk.username, "mob", final_dmg as f32) {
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
        let _, dealt, killed = mob::damage_mob_by_attacker(mobs, midx, p_atk.entity_id, final_dmg as f32, kb.x, kb.z);
        if dealt {
            if pmgr.players[pidx].gamemode != 1 {
                let wear = bedrock_melee_tool_wear(held_id);
                if wear > 0 {
                    apply_bedrock_tool_wear(s, peer_idx, pidx, hslot, wear, w, pmgr);
                }
            }
            var hurt: u8[>..] = [];
            bedrock_packets::encode_actor_event(hurt, target_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
            broadcast_game_packet(s, hurt);
            var mkb: u8[>..] = [];
            bedrock_packets::encode_set_actor_motion(
                mkb,
                target_id as! u64,
                mobs.mobs[midx].vx as f32,
                mobs.mobs[midx].vy as f32,
                mobs.mobs[midx].vz as f32,
                w.age as! u64,
            );
            broadcast_game_packet(s, mkb);
            if is_crit {
                var crit_pkt: u8[>..] = [];
                bedrock_packets::encode_animate(crit_pkt, ANIMATE_CRITICAL_HIT, target_id as! u64, "");
                broadcast_game_packet(s, crit_pkt);
            }
            if killed {
                if mobs.mobs[midx].rider_entity_id > 0 {
                    let old_rider = mobs.mobs[midx].rider_entity_id;
                    mobs.mobs[midx].rider_entity_id = -1;
                    dismount_bedrock_rider_by_entity_id(s, pmgr, old_rider, target_id, mobs.mobs[midx].x, mobs.mobs[midx].y, mobs.mobs[midx].z, w);
                }
                var mdrops: item::ItemStack[>..] = [];
                let xp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[midx].kind), w.rng_state, mdrops);
                for ds in mdrops {
                    if !item::is_empty(ds) {
                        let _ = drops::spawn(drop_store, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z, ds);
                    }
                }
                if xp > 0 {
                    let prev_lvl = pmgr.players[pidx].xp_state.level;
                    pmgr.players[pidx].xp_state = experience::add_points(pmgr.players[pidx].xp_state, xp);
                    let xs = pmgr.players[pidx].xp_state;
                    let xp_p = pmgr.players[pidx];
                    var xpkt: u8[>..] = [];
                    bedrock_packets::encode_update_xp_attributes(xpkt, xp_p.entity_id as! u64, xs.level, xs.progress, w.age as! u64);
                    send_reliable(s, peer_idx, xpkt);
                    let sname: const u8[:] = if xs.level > prev_lvl { "random.levelup" } else { "random.orb" };
                    let svol:  f32         = if xs.level > prev_lvl { 0.75 } else { 0.2 };
                    var xsnd: u8[>..] = [];
                    bedrock_packets::encode_play_sound(xsnd, sname, xp_p.x as f32, xp_p.y as f32, xp_p.z as f32, svol, 1.0);
                    send_reliable(s, peer_idx, xsnd);
                }
            }
            if combat::is_sweep_attack(held_id, cd_strength, p_atk.on_ground, is_crit, p_atk.sprinting) {
                let sw_dmg = combat::vanilla_sweep_damage(base_dmg, 0);
                if sw_dmg > 0.0 {
                    apply_bedrock_sweep_mobs(s, peer_idx, pidx, midx, m.x, m.y, m.z, sw_dmg, w, pmgr, drop_store, mobs);
                }
            }
        }
    } else {
        for ti in pmgr.players.len {
            if ti != pidx && pmgr.players[ti].online && pmgr.players[ti].entity_id == target_id {
                let vt = pmgr.players[ti];
                if !anticheat::check_player_attack(p_atk.username, p_atk.x, p_atk.y, p_atk.z, p_atk.yaw, p_atk.pitch, vt.x, vt.y + 1.0, vt.z, atk_exempt) {
                    break;
                }
                if !plugin::emit_attack(p_atk.username, vt.username, final_dmg as f32) {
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
                player::record_damage_cause(pmgr.players[ti], "player", p_atk.username);
                let dealt, _ = player::apply_melee_damage(pmgr.players[ti], scaled_dmg, is_crit, held_id);
                if dealt > 0.0 {
                    if pmgr.players[pidx].gamemode != 1 {
                        let wear = bedrock_melee_tool_wear(held_id);
                        if wear > 0 {
                            apply_bedrock_tool_wear(s, peer_idx, pidx, hslot, wear, w, pmgr);
                        }
                    }
                    // Broadcast hurt/crit/knockback immediately to Bedrock peers without waiting for tick sync
                    var bhurt: u8[>..] = [];
                    bedrock_packets::encode_actor_event(bhurt, target_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
                    broadcast_game_packet(s, bhurt);
                    if !pmgr.players[ti].alive || pmgr.players[ti].health <= 0.0 {
                        var bdie: u8[>..] = [];
                        bedrock_packets::encode_actor_event(bdie, target_id as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
                        broadcast_game_packet(s, bdie);
                    }
                    if is_crit {
                        var bcrit: u8[>..] = [];
                        bedrock_packets::encode_animate(bcrit, ANIMATE_CRITICAL_HIT, target_id as! u64, "");
                        broadcast_game_packet(s, bcrit);
                    }
                    var bkb: u8[>..] = [];
                    bedrock_packets::encode_set_actor_motion(
                        bkb,
                        target_id as! u64,
                        kb.x as f32,
                        kb.y as f32,
                        kb.z as f32,
                        w.age as! u64,
                    );
                    broadcast_game_packet(s, bkb);
                    match pmgr.players[ti].edition {
                        Bedrock => {
                            sync_player_vitals(s, pmgr.players[ti], w.age as! u64, false, true);
                        },
                        _ => {},
                    }
                    pmgr.players[ti].pending_kb = true;
                    pmgr.players[ti].pending_kb_x = kb.x;
                    pmgr.players[ti].pending_kb_y = kb.y;
                    pmgr.players[ti].pending_kb_z = kb.z;
                    pmgr.players[ti].pending_hurt = true;
                    pmgr.players[ti].pending_hurt_yaw = pmgr.players[pidx].yaw;
                    if is_crit { pmgr.players[ti].pending_crit = true; }
                    if combat::is_sweep_attack(held_id, cd_strength, p_atk.on_ground, is_crit, p_atk.sprinting) {
                        let sw_dmg = combat::vanilla_sweep_damage(base_dmg, 0);
                        if sw_dmg > 0.0 {
                            apply_bedrock_sweep_mobs(
                                s, peer_idx, pidx, -1, vt.x, vt.y, vt.z, sw_dmg, w, pmgr, drop_store, mobs,
                            );
                            for oi in pmgr.players.len {
                                if oi == pidx || oi == ti || !pmgr.players[oi].online || !pmgr.players[oi].alive {
                                    continue;
                                }
                                let dy = pmgr.players[oi].y - vt.y;
                                if dy > 1.0 || dy < -1.0 { continue; }
                                let sdx = pmgr.players[oi].x - vt.x;
                                let sdz = pmgr.players[oi].z - vt.z;
                                if sdx * sdx + sdz * sdz > 1.0 { continue; }
                                player::record_damage_cause(pmgr.players[oi], "player", p_atk.username);
                                let sdealt, _ = player::apply_melee_damage(pmgr.players[oi], sw_dmg, false, held_id);
                                if sdealt > 0.0 {
                                    let oeid = pmgr.players[oi].entity_id;
                                    var shurt: u8[>..] = [];
                                    bedrock_packets::encode_actor_event(shurt, oeid as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
                                    broadcast_game_packet(s, shurt);
                                    if !pmgr.players[oi].alive || pmgr.players[oi].health <= 0.0 {
                                        var sdie: u8[>..] = [];
                                        bedrock_packets::encode_actor_event(sdie, oeid as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
                                        broadcast_game_packet(s, sdie);
                                    }
                                    match pmgr.players[oi].edition {
                                        Bedrock => {
                                            sync_player_vitals(s, pmgr.players[oi], w.age as! u64, false, true);
                                        },
                                        _ => {},
                                    }
                                    pmgr.players[oi].pending_hurt = true;
                                    pmgr.players[oi].pending_hurt_yaw = pmgr.players[pidx].yaw;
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
