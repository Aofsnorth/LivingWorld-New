// Bedrock Edition Protocol 2225 movement, PlayerAuthInput, and respawn handlers.
namespace bedrock_proto;

import std;
import os;
import math;
import gameplay.blocks;
import entity.drops;
import gameplay.container;
import gameplay.permission;
import gameplay.anticheat;
import world.world;
import world.hunger;
import world.redstone;
import world.interact;
import entity.player;
import entity.mob;
import entity.boat;
import entity.sound;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_break;
import protocol.bedrock.play_blocks;

fn is_solid_support_block(blk: u16) -> bool {
    if blk == blocks::AIR || blocks::is_replaceable(blk) || blocks::is_fluid(blk) || blocks::is_fall_reset(blk) {
        return false;
    }
    if interact::is_big_dripleaf_full_tilt(blk) {
        return false;
    }
    return true;
}

fn is_solid_ground_at(w: world::World&, x: f64, feet_y: f64, z: f64) -> bool {
    let ox: f64[5] = [0.0, -0.29, -0.29, 0.29, 0.29];
    let oz: f64[5] = [0.0, -0.29, 0.29, -0.29, 0.29];

    // Full-block top surface check (mirrors Go isSolidGroundAt)
    let by = floor(feet_y - 0.20) as i32;
    let top_diff = feet_y - (by + 1);
    if top_diff >= -0.12 && top_diff <= 0.22 {
        for i in 5 {
            let bx = floor(x + ox[i]) as i32;
            let bz = floor(z + oz[i]) as i32;
            if !is_solid_support_block(world::get_block(w, bx, by, bz)) {
                continue;
            }
            if is_solid_support_block(world::get_block(w, bx, by + 1, bz)) {
                continue;
            }
            return true;
        }
    }

    // Half-slab / stair mid-block surface check around Y + 0.5
    let by_slab = floor(feet_y - 0.05) as i32;
    let slab_frac = feet_y - by_slab;
    let slab_diff = if slab_frac >= 0.5 { slab_frac - 0.5 } else { 0.5 - slab_frac };
    if slab_diff <= 0.15 {
        for i in 5 {
            let bx = floor(x + ox[i]) as i32;
            let bz = floor(z + oz[i]) as i32;
            let blk = world::get_block(w, bx, by_slab, bz);
            if !is_solid_support_block(blk) { continue; }
            var bname: u8[>..] = [];
            blocks::append_name(blk, bname);
            if name_contains(bname, "slab") || name_contains(bname, "stairs") {
                return true;
            }
        }
    }
    return false;
}

fn count_bedrock_players_on_plate(pmgr: player::Manager&, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == 3 { continue; }
        let px = floor(p.x) as i32;
        let py = floor(p.y + 0.05) as i32;
        let pz = floor(p.z) as i32;
        if px == bx && py == by && pz == bz && (p.y - py) < 0.25 {
            count++;
        }
    }
    return count;
}

fn check_bedrock_pressure_plate(
    s:     Server&,
    pidx:  i64,
    old_x: f64,
    old_y: f64,
    old_z: f64,
    nx:    f64,
    ny:    f64,
    nz:    f64,
    w:     world::World&,
    pmgr:  player::Manager&,
) {
    let ox = floor(old_x) as i32;
    let oy = floor(old_y + 0.05) as i32;
    let oz = floor(old_z) as i32;
    let old_touch = (old_y - oy) < 0.25;

    let px = floor(nx) as i32;
    let py = floor(ny + 0.05) as i32;
    let pz = floor(nz) as i32;
    let new_touch = (ny - py) < 0.25;

    // Step-off check: if the player left a pressure plate cell, schedule vanilla release when unoccupied.
    if old_touch && (!new_touch || ox != px || oy != py || oz != pz) {
        let old_blk = world::get_block(w, ox, oy, oz);
        if redstone::is_pressure_plate(old_blk) {
            let rem = count_bedrock_players_on_plate(pmgr, ox, oy, oz);
            if redstone::release_pressure_plate(w, ox, oy, oz, rem, true) {
                emit_block_change(s, ox, oy, oz, world::get_block(w, ox, oy, oz));
                trigger_redstone_and_tnt(s, w, pmgr, ox, oy, oz);
            }
        }
    }

    // Step-on check: spectators/dead players do not depress pressure plates.
    let p_cur = pmgr.players[pidx];
    if !new_touch || p_cur.gamemode == 3 || !p_cur.alive || p_cur.health <= 0.0 { return; }
    let new_blk = world::get_block(w, px, py, pz);
    if !redstone::is_pressure_plate(new_blk) { return; }

    let cnt = count_bedrock_players_on_plate(pmgr, px, py, pz);
    let eff_cnt: i32 = if cnt > 0 { cnt } else { 1 };
    if redstone::press_pressure_plate(w, px, py, pz, eff_cnt, true) {
        let new_st = world::get_block(w, px, py, pz);
        emit_block_change(s, px, py, pz, new_st);
        var psnd: u8[>..] = [];
        bedrock_packets::encode_play_sound(psnd, "random.click", px + 0.5, py + 0.5, pz + 0.5, 0.3, 0.6);
        broadcast_game_packet(s, psnd);
        trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
    }
}

fn count_bedrock_players_on_dripleaf(pmgr: player::Manager&, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == 3 { continue; }
        let px = floor(p.x) as i32;
        let py = floor(p.y - 0.1) as i32;
        let py2 = floor(p.y + 0.05) as i32;
        let pz = floor(p.z) as i32;
        if px == bx && pz == bz && (py == by || py2 == by) {
            count++;
        }
    }
    return count;
}

fn check_bedrock_big_dripleaf(
    s:     Server&,
    pidx:  i64,
    old_x: f64,
    old_y: f64,
    old_z: f64,
    nx:    f64,
    ny:    f64,
    nz:    f64,
    w:     world::World&,
    pmgr:  player::Manager&,
) {
    let ox = floor(old_x) as i32;
    let oy = floor(old_y - 0.1) as i32;
    let oz = floor(old_z) as i32;
    let px = floor(nx) as i32;
    let py = floor(ny - 0.1) as i32;
    let pz = floor(nz) as i32;

    var evs: interact::DripleafEvent[>..] = [];
    if ox != px || oy != py || oz != pz {
        if interact::is_big_dripleaf(world::get_block(w, ox, oy, oz)) && count_bedrock_players_on_dripleaf(pmgr, ox, oy, oz) == 0 {
            let _ = interact::step_big_dripleaf(w, ox, oy, oz, false, evs);
        }
    }

    let p_cur = pmgr.players[pidx];
    if p_cur.gamemode != 3 && p_cur.alive && p_cur.health > 0.0 {
        if interact::is_big_dripleaf(world::get_block(w, px, py, pz)) {
            let _ = interact::step_big_dripleaf(w, px, py, pz, true, evs);
        } else {
            let py2 = floor(ny + 0.05) as i32;
            if py2 != py && interact::is_big_dripleaf(world::get_block(w, px, py2, pz)) {
                let _ = interact::step_big_dripleaf(w, px, py2, pz, true, evs);
            }
        }
    }

    for &ev in evs {
        emit_block_change(s, ev.x, ev.y, ev.z, ev.new_state);
        if ev.has_sound && ev.bedrock_sound.len > 0 {
            var dsnd: u8[>..] = [];
            bedrock_packets::encode_play_sound(dsnd, ev.bedrock_sound, ev.x + 0.5, ev.y + 0.5, ev.z + 0.5, ev.volume, ev.pitch);
            broadcast_game_packet(s, dsnd);
        }
    }
}

fn handle_player_auth_input(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    var dummy_mobs = mob::Store {};
    handle_player_auth_input(s, peer_idx, body, w, pmgr, perms, drop_store, dummy_mobs, containers);
}

fn handle_player_auth_input(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if !pmgr.players[pidx].alive || pmgr.players[pidx].health <= 0.0 { return; }
    let ai, ok_ai = bedrock_packets::decode_player_auth_input(body);
    if !ok_ai { return; }
    // Drop duplicate or out-of-order RakNet retransmissions so stale packets never roll
    // back player coordinates or trigger false anticheat speed spikes.
    if s.peers[peer_idx].has_auth_tick && ai.tick > 0 && ai.tick <= s.peers[peer_idx].last_auth_tick {
        return;
    }
    var tick_delta: u64 = 1;
    if s.peers[peer_idx].has_auth_tick && ai.tick > s.peers[peer_idx].last_auth_tick {
        tick_delta = ai.tick - s.peers[peer_idx].last_auth_tick;
    }
    if ai.tick > 0 {
        s.peers[peer_idx].has_auth_tick = true;
        s.peers[peer_idx].last_auth_tick = ai.tick;
    }
    let now_ns = clock_ns();
    // Bedrock PlayerAuthInput.Position.Y is eye height (+1.62); convert to canonical feet Y.
    let feet_y = (ai.y as f64) - 1.62;
    let one: u64 = 1;
    let flag_jump_input = (ai.flags & (one << 3)) != 0 || (ai.flags & (one << 6)) != 0 || (ai.flags & (one << 31)) != 0;
    let flag_sprint_down = (ai.flags & (one << 4)) != 0;
    let flag_sneak = ((ai.flags & (one << 8)) != 0 || (ai.flags & (one << 27)) != 0) && (ai.flags & (one << 28)) == 0;
    let flag_sprint = ((ai.flags & (one << 20)) != 0 || (ai.flags & (one << 25)) != 0) && (ai.flags & (one << 26)) == 0 && !flag_sneak;
    let flag_start_swim = (ai.flags & (one << 29)) != 0;
    let flag_stop_swim = (ai.flags & (one << 30)) != 0;
    let flag_start_jump = (ai.flags & (one << 31)) != 0;
    let flag_handled_tp = (ai.flags & (one << 37)) != 0;
    let flag_missed_swing = (ai.flags & (one << 39)) != 0;
    let flag_fly_toggle = (ai.flags & (one << 42)) != 0 || (ai.flags & (one << 43)) != 0;
    let flag_vert_coll = (ai.flags & (one << 50)) != 0;

    // Reconcile pending server-initiated teleports/setbacks before speed checks so
    // in-flight pre-teleport packets cannot trigger cascading rollbacks.
    var just_acked_tp = false;
    if pmgr.players[pidx].tp_pending {
        let tdx = ai.x - pmgr.players[pidx].tp_x;
        let tdy = feet_y - pmgr.players[pidx].tp_y;
        let tdz = ai.z - pmgr.players[pidx].tp_z;
        let near_tp = (tdx * tdx + tdy * tdy + tdz * tdz) <= 4.0;
        let ac_ex_tp = pmgr.players[pidx].gamemode == 1 || pmgr.players[pidx].gamemode == 3 || pmgr.players[pidx].ac_profile.exempt;
        if flag_handled_tp || near_tp || ac_ex_tp {
            pmgr.players[pidx].tp_pending = false;
            pmgr.players[pidx].last_move_ns = now_ns;
            just_acked_tp = true;
        } else if now_ns < pmgr.players[pidx].tp_grace_until_ns {
            return;
        } else {
            pmgr.players[pidx].tp_grace_until_ns = now_ns + 500000000;
            var sb_re: u8[>..] = [];
            bedrock_packets::encode_move_player_teleport(
                sb_re,
                pmgr.players[pidx].entity_id as! u64,
                pmgr.players[pidx].tp_x as f32,
                (pmgr.players[pidx].tp_y + 1.62) as f32,
                pmgr.players[pidx].tp_z as f32,
                pmgr.players[pidx].pitch,
                pmgr.players[pidx].yaw,
            );
            send_reliable(s, peer_idx, sb_re);
            return;
        }
    }

    // Boat riding: handle steering and sneak-dismount before walking movement / anticheat.
    let riding_vid = pmgr.players[pidx].riding_entity_id;
    if riding_vid > 0 {
        let bidx = boat::find_by_entity_id(riding_vid);
        if bidx >= 0 {
            pmgr.players[pidx].last_move_ns = now_ns;
            if flag_sneak {
                let _ = boat::dismount(bidx, pmgr.players[pidx].entity_id, boat::ORIGIN_BEDROCK);
                pmgr.players[pidx].riding_entity_id = -1;
                pmgr.players[pidx].y = boat::g_boats[bidx].y + 0.6;
                var ulnk: u8[>..] = [];
                bedrock_packets::encode_set_actor_link(ulnk, riding_vid, pmgr.players[pidx].entity_id, 0);
                broadcast_game_packet(s, ulnk);
                return;
            }
            let bt = boat::g_boats[bidx];
            var nyaw = bt.yaw;
            if ai.move_x > 0.05 || ai.move_x < -0.05 {
                nyaw -= ai.move_x * 4.5;
                if nyaw > 180.0 { nyaw -= 360.0; }
                else if nyaw < -180.0 { nyaw += 360.0; }
            }
            var nx = bt.x;
            let ny = bt.y;
            var nz = bt.z;
            if ai.move_z > 0.05 || ai.move_z < -0.05 {
                let b_under = world::get_block(w, floor(bt.x) as i32, floor(bt.y - 0.5) as i32, floor(bt.z) as i32);
                let b_here = world::get_block(w, floor(bt.x) as i32, floor(bt.y) as i32, floor(bt.z) as i32);
                let in_water = b_under == blocks::WATER || b_here == blocks::WATER;
                let speed: f64 = if in_water { 0.35 } else { 0.12 };
                let rad:   f64 = nyaw * 0.017453292519943295;
                let cand_x = bt.x - sin(rad) * ai.move_z * speed;
                let cand_z = bt.z + cos(rad) * ai.move_z * speed;
                let dst_blk = world::get_block(w, floor(cand_x) as i32, floor(bt.y + 0.2) as i32, floor(cand_z) as i32);
                if !is_solid_support_block(dst_blk) {
                    nx = cand_x;
                    nz = cand_z;
                }
            }
            if nx != bt.x || ny != bt.y || nz != bt.z || nyaw != bt.yaw {
                boat::move_to(bidx, nx, ny, nz, nyaw, boat::ORIGIN_BEDROCK);
                var bmv: u8[>..] = [];
                bedrock_packets::encode_move_actor_absolute(bmv, riding_vid as! u64, nx as f32, ny as f32, nz as f32, 0.0, nyaw, true);
                broadcast_game_packet(s, bmv);
            }
            pmgr.players[pidx].x = nx;
            pmgr.players[pidx].y = ny;
            pmgr.players[pidx].z = nz;
            pmgr.players[pidx].yaw = ai.yaw;
            pmgr.players[pidx].pitch = ai.pitch;
            return;
        }
    }

    let p0 = pmgr.players[pidx];
    let ascending = (feet_y > p0.y + 0.02) || (p0.fall_distance == 0.0 && flag_start_jump);
    let solid_below = is_solid_ground_at(w, ai.x, feet_y, ai.z);
    let on_ground = !ascending && solid_below && (flag_vert_coll || feet_y <= p0.y + 0.02);

    var move_dt = (tick_delta as f64) * 0.05;
    if p0.last_move_ns > 0 && now_ns > p0.last_move_ns {
        let real_dt = ((now_ns - p0.last_move_ns) as f64) / 1000000000.0;
        if real_dt > move_dt { move_dt = real_dt; }
    }
    let ac_exempt = p0.gamemode == 1 || p0.gamemode == 3 || p0.ac_profile.exempt;
    let ac_sprinting = flag_sprint || flag_sprint_down || p0.sprinting;
    let ac_grounded = p0.on_ground && on_ground && !flag_jump_input;
    let ac_mult = player::movement_anticheat_mult(pmgr.players[pidx], w);
    if !just_acked_tp && !anticheat::check_player_move_dt(
        p0.username,
        p0.x,
        p0.y,
        p0.z,
        ai.x,
        feet_y,
        ai.z,
        ai.yaw,
        ai.pitch,
        ac_sprinting,
        ac_grounded,
        ac_exempt,
        move_dt,
        ac_mult,
    ) {
        player::mark_server_teleport(pmgr.players[pidx], p0.x, p0.y, p0.z, 600000000);
        var sb: u8[>..] = [];
        bedrock_packets::encode_move_player_teleport(
            sb,
            p0.entity_id as! u64,
            p0.x as f32,
            (p0.y + 1.62) as f32,
            p0.z as f32,
            p0.pitch,
            p0.yaw,
        );
        send_reliable(s, peer_idx, sb);
        return;
    }
    pmgr.players[pidx].last_move_ns = now_ns;
    let moved = pmgr.players[pidx].x != ai.x
        || pmgr.players[pidx].y != feet_y
        || pmgr.players[pidx].z != ai.z
        || pmgr.players[pidx].yaw != ai.yaw
        || pmgr.players[pidx].pitch != ai.pitch;
    pmgr.players[pidx].yaw = ai.yaw;
    pmgr.players[pidx].pitch = ai.pitch;
    let fdmg = player::update_movement_in_world(pmgr.players[pidx], w, ai.x, feet_y, ai.z, on_ground);
    check_bedrock_pressure_plate(s, pidx, p0.x, p0.y, p0.z, ai.x, feet_y, ai.z, w, pmgr);
    check_bedrock_big_dripleaf(s, pidx, p0.x, p0.y, p0.z, ai.x, feet_y, ai.z, w, pmgr);
    if fdmg > 0.0 {
        sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, false, true);
        var hurt_ev: u8[>..] = [];
        bedrock_packets::encode_actor_event(hurt_ev, pmgr.players[pidx].entity_id as! u64, 2, 0);
        broadcast_game_packet(s, hurt_ev);
    }
    // Sync sneaking/sprinting/swimming state decoded from PlayerAuthInput flags above.
    var new_swim = pmgr.players[pidx].swimming;
    if flag_start_swim { new_swim = true; } else if flag_stop_swim { new_swim = false; }
    if pmgr.players[pidx].sneaking != flag_sneak || pmgr.players[pidx].sprinting != flag_sprint || pmgr.players[pidx].swimming != new_swim {
        pmgr.players[pidx].sneaking = flag_sneak;
        pmgr.players[pidx].sprinting = flag_sprint;
        pmgr.players[pidx].swimming = new_swim;
        pmgr.players[pidx].meta_dirty = true;
        var ad: u8[>..] = [];
        let p = pmgr.players[pidx];
        bedrock_packets::encode_set_actor_data_player(
            ad,
            p.entity_id as! u64,
            p.air_supply,
            p.breathing,
            p.sneaking,
            p.sprinting,
            p.swimming,
            p.on_fire,
            w.age as! u64,
        );
        broadcast_game_packet_except(s, peer_idx, ad);
    }
    if player::advance_step_distance(pmgr.players[pidx], p0.x, p0.z, ai.x, ai.z, on_ground) {
        let step_blk = player::step_block_under_feet(w, ai.x, feet_y, ai.z);
        if step_blk != blocks::AIR {
            var sbname: u8[>..] = [];
            blocks::append_name(step_blk, sbname);
            let bsnd = sound::bedrock_block_step_sound(sbname);
            var spkt: u8[>..] = [];
            bedrock_packets::encode_play_sound(spkt, bsnd, ai.x, feet_y as f32, ai.z, 0.25, 1.0);
            broadcast_game_packet(s, spkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(BedrockEffectRelay {
                    kind:      3,
                    entity_id: pmgr.players[pidx].entity_id,
                    x:         floor(ai.x) as i32,
                    y:         floor(feet_y) as i32,
                    z:         floor(ai.z) as i32,
                    data:      step_blk,
                });
            }
        }
    }
    if flag_start_jump {
        hunger::exhaust_jump(pmgr.players[pidx].hunger_state, pmgr.players[pidx].sprinting);
    }
    if flag_missed_swing {
        pmgr.players[pidx].attack_ticks = 0;
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
    }
    if flag_fly_toggle {
        let gm = pmgr.players[pidx].gamemode;
        if gm != 1 && gm != 3 && !permission::is_op(perms, pmgr.players[pidx].username) {
            send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
        }
    }
    let ncx = world::floor_div16(floor(ai.x as f64) as i32);
    let ncz = world::floor_div16(floor(ai.z as f64) as i32);
    if ncx != s.peers[peer_idx].last_cx || ncz != s.peers[peer_idx].last_cz {
        let old_cx = s.peers[peer_idx].last_cx;
        let old_cz = s.peers[peer_idx].last_cz;
        s.peers[peer_idx].last_cx = ncx;
        s.peers[peer_idx].last_cz = ncz;
        let r = if s.peers[peer_idx].view_dist > 10 { 10 } else { s.peers[peer_idx].view_dist };
        var pub: u8[>..] = [];
        bedrock_packets::encode_network_chunk_publisher_update(pub, ncx * 16 + 8, floor(feet_y) as i32, ncz * 16 + 8, ((r + 2) * 16) as u32);
        send_reliable(s, peer_idx, pub);
        var dz = -r;
        while dz <= r {
            var dx = -r;
            while dx <= r {
                let cx = ncx + dx;
                let cz = ncz + dz;
                if cx < old_cx - r || cx > old_cx + r || cz < old_cz - r || cz > old_cz + r {
                    enqueue_peer_chunk(s, peer_idx, cx, cz);
                }
                dx++;
            }
            dz++;
        }
        pump_peer_chunks(s, peer_idx, w, 2);
    }
    if moved {
        var mv: u8[>..] = [];
        bedrock_packets::encode_move_player_tick(mv, pmgr.players[pidx].entity_id as! u64, ai.x, ai.y, ai.z, ai.pitch, ai.yaw, on_ground, w.age as! u64);
        broadcast_game_packet_except(s, peer_idx, mv);
    }
    // Process ServerAuthoritativeBlockBreaking actions from PlayerAuthInput.BlockActions
    for ba in ai.block_actions {
        handle_bedrock_break_action(s, peer_idx, pidx, ba.action, ba.x, ba.y, ba.z, ba.face, w, pmgr, perms, drop_store, containers);
    }
    // Process embedded ItemInteractionData (InputFlagPerformItemInteraction = bit 34)
    if ai.has_item_tx {
        if ai.item_action_type == 2 {
            // UseItemActionBreakBlock
            broadcast_player_swing(s, peer_idx, pmgr, pidx);
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            break_block_bedrock(s, pidx, ai.item_bx, ai.item_by, ai.item_bz, w, pmgr, drop_store, containers);
        } else if ai.item_action_type == 0 {
            // UseItemActionClickBlock -> redstone interact / bucket / double-slab / block placement / food fallback
            handle_bedrock_click_block(s, peer_idx, pidx, ai.item_bx, ai.item_by, ai.item_bz, ai.item_face, ai.item_hotbar_slot, w, pmgr, drop_store, mobs, containers);
        } else if ai.item_action_type == 1 {
            // UseItemActionClickAir -> bucket fluid scoop or eating food
            let hslot: i64 = if ai.item_hotbar_slot >= 0 && ai.item_hotbar_slot < 9 { ai.item_hotbar_slot } else { pmgr.players[pidx].selected_slot };
            if !try_use_bedrock_bucket(s, peer_idx, pidx, hslot, false, 0, 0, 0, 1, w, pmgr, drop_store) {
                let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
            }
        }
    }
    // Process embedded ItemStackRequest (InputFlagPerformItemStackRequest = bit 36)
    if ai.stack_req_off >= 0 {
        let req, _, ok_sr = bedrock_packets::decode_single_item_stack_request(body, ai.stack_req_off);
        if ok_sr {
            apply_item_stack_request_in_world(s, peer_idx, pidx, req, pmgr, drop_store, containers, w.rng_state, w.age as! u64);
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
    }
}

fn handle_bedrock_respawn(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    w:        world::World&,
    pmgr:     player::Manager&,
    perms:    permission::Engine&,
) {
    // Bedrock clients often send both Respawn(ClientReady) and PlayerAction(Respawn);
    // guard so the second packet is cleanly ignored once already respawned.
    if pmgr.players[pidx].alive && pmgr.players[pidx].health > 0.0 && !s.peers[peer_idx].death_sent {
        return;
    }
    let sx, sy, sz = world::find_safe_spawn(w);
    player::respawn_at_spawn_or_bed(pmgr.players[pidx], sx + 0.5, sy, sz + 0.5);
    s.peers[peer_idx].death_sent = false;
    pmgr.players[pidx].meta_dirty = true;
    pmgr.players[pidx].java_spawned = false;
    let rx = pmgr.players[pidx].x;
    let ry = pmgr.players[pidx].y;
    let rz = pmgr.players[pidx].z;
    s.peers[peer_idx].has_auth_tick = false;
    s.peers[peer_idx].last_auth_tick = 0;
    let ncx = world::floor_div16(floor(rx) as i32);
    let ncz = world::floor_div16(floor(rz) as i32);
    s.peers[peer_idx].last_cx = ncx;
    s.peers[peer_idx].last_cz = ncz;
    let r = if s.peers[peer_idx].view_dist > 10 { 10 } else { s.peers[peer_idx].view_dist };
    var pub: u8[>..] = [];
    bedrock_packets::encode_network_chunk_publisher_update(pub, ncx * 16 + 8, floor(ry) as i32, ncz * 16 + 8, ((r + 2) * 16) as u32);
    send_reliable(s, peer_idx, pub);
    var dz = -r;
    while dz <= r {
        var dx = -r;
        while dx <= r {
            enqueue_peer_chunk(s, peer_idx, ncx + dx, ncz + dz);
            dx++;
        }
        dz++;
    }
    pump_peer_chunks(s, peer_idx, w, 12);
    let eid = pmgr.players[pidx].entity_id as! u64;
    sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, true, true);
    var rsp: u8[>..] = [];
    bedrock_packets::encode_respawn(rsp, rx as f32, (ry + 1.62) as f32, rz as f32, bedrock_packets::RESPAWN_READY, eid);
    send_reliable(s, peer_idx, rsp);
    var tp: u8[>..] = [];
    bedrock_packets::encode_move_player_teleport(tp, eid, rx as f32, (ry + 1.62) as f32, rz as f32, 0.0, 0.0);
    send_reliable(s, peer_idx, tp);
    send_player_motion(s, pmgr.players[pidx].entity_id, 0.0, 0.0, 0.0, w.age as! u64);
    send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
    sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);

    // Re-spawn player entity for other online Bedrock players
    let rp = pmgr.players[pidx];
    let p_uuid = if s.peers[peer_idx].has_client_uuid { s.peers[peer_idx].client_uuid } else { rp.uuid };
    var rem: u8[>..] = [];
    bedrock_packets::encode_remove_actor(rem, rp.entity_id);
    broadcast_game_packet_except(s, peer_idx, rem);
    var addp: u8[>..] = [];
    bedrock_packets::encode_add_player(addp, p_uuid, rp.username, rp.entity_id, rx as f32, ry as f32, rz as f32, rp.pitch, rp.yaw, rp.gamemode);
    broadcast_game_packet_except(s, peer_idx, addp);
    var ad: u8[>..] = [];
    bedrock_packets::encode_set_actor_data_player(ad, eid, rp.air_supply, rp.breathing, rp.sneaking, rp.sprinting, rp.swimming, rp.on_fire, w.age as! u64);
    broadcast_game_packet_except(s, peer_idx, ad);
}
