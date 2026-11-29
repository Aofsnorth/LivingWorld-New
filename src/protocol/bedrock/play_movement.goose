// Bedrock Edition Protocol 2225 movement, PlayerAuthInput, and respawn handlers.
namespace bedrock_proto;

import std;
import os;
import gameplay.blocks;
import entity.drops;
import gameplay.container;
import gameplay.permission;
import gameplay.anticheat;
import world.world;
import world.hunger;
import entity.player;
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
    if flag_start_jump {
        hunger::exhaust_jump(pmgr.players[pidx].hunger_state, pmgr.players[pidx].sprinting);
    }
    if flag_missed_swing {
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
            handle_bedrock_click_block(s, peer_idx, pidx, ai.item_bx, ai.item_by, ai.item_bz, ai.item_face, ai.item_hotbar_slot, w, pmgr, drop_store, containers);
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
            apply_item_stack_request(s, peer_idx, pidx, req, pmgr, drop_store);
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
    let sx, sy, sz = world::find_safe_spawn(w);
    player::respawn_at_spawn_or_bed(pmgr.players[pidx], sx + 0.5, sy, sz + 0.5);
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
    var rsp: u8[>..] = [];
    bedrock_packets::encode_respawn(rsp, rx as f32, (ry + 1.62) as f32, rz as f32, bedrock_packets::RESPAWN_READY, eid);
    send_reliable(s, peer_idx, rsp);
    var tp: u8[>..] = [];
    bedrock_packets::encode_move_player_teleport(tp, eid, rx as f32, (ry + 1.62) as f32, rz as f32, 0.0, 0.0);
    send_reliable(s, peer_idx, tp);
    send_player_motion(s, pmgr.players[pidx].entity_id, 0.0, 0.0, 0.0, w.age as! u64);
    sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, true, true);
    send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
    sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
}
