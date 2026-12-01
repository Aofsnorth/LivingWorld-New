// Java Edition Play-state vehicle mounting, steering, horse jump, and dismount handlers.
namespace java_proto;

import math;
import binary;
import gameplay.blocks;
import gameplay.item;
import world.world;
import entity.player;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;

const TP_GRACE_NS_DISMOUNT: i64 = 1000000000;
const TP_ID_DISMOUNT:       i32 = 9;

fn compute_safe_dismount_y(w: world::World&, vx: f64, vy: f64, vz: f64) -> f64 {
    let bx = floor(vx) as i32;
    let by = floor(vy) as i32;
    let bz = floor(vz) as i32;
    if blocks::is_solid(world::get_block(w, bx, by, bz)) {
        return by + 1.0;
    }
    if blocks::is_solid(world::get_block(w, bx, by - 1, bz)) {
        return by;
    }
    return vy + 0.5;
}

fn handle_java_entity_interact(
    s:       Server&,
    c:       JavaConn&,
    payload: const u8[:],
    pmgr:    player::Manager&,
    mobs:    mob::Store&,
) {
    let target_id, _, ok_int = codec::read_i32(payload, 0);
    if !ok_int { return; }
    let bidx = boat::find_by_entity_id(target_id);
    if bidx >= 0 {
        let p_int = pmgr.players[c.player_idx];
        if p_int.alive && p_int.health > 0.0 && p_int.gamemode != GM_SPECTATOR {
            let bt = boat::g_boats[bidx];
            let bdx = bt.x - p_int.x;
            let bdy = bt.y - p_int.y;
            let bdz = bt.z - p_int.z;
            if (bdx * bdx + bdy * bdy + bdz * bdz) <= 42.25 && bt.passenger_id <= 0 {
                if p_int.riding_entity_id > 0 && p_int.riding_entity_id != target_id {
                    let old_vid = boat::dismount_player(p_int.entity_id, boat::ORIGIN_JAVA);
                    if old_vid > 0 {
                        var usp: u8[>..] = [];
                        java_packets::encode_set_passengers(usp, old_vid, 0);
                        broadcast_play(s, usp);
                    }
                }
                if boat::mount(bidx, p_int.entity_id, boat::ORIGIN_JAVA) {
                    pmgr.players[c.player_idx].riding_entity_id = target_id;
                    pmgr.players[c.player_idx].x = bt.x;
                    pmgr.players[c.player_idx].y = bt.y;
                    pmgr.players[c.player_idx].z = bt.z;
                    var sp: u8[>..] = [];
                    java_packets::encode_set_passengers(sp, target_id, p_int.entity_id);
                    broadcast_play(s, sp);
                }
            }
        }
    } else if minecart::mount_player(minecart::g_minecarts, target_id, pmgr.players[c.player_idx]) {
        var sp: u8[>..] = [];
        java_packets::encode_set_passengers(sp, target_id, pmgr.players[c.player_idx].entity_id);
        broadcast_play(s, sp);
    } else {
        let midx = mob::find_by_entity_id(mobs, target_id);
        if midx >= 0
            && mobs.mobs[midx].alive
            && mobs.mobs[midx].species == mob::MOB_HORSE
            && !mobs.mobs[midx].baby {
            let hslot = if pmgr.players[c.player_idx].selected_slot < player::HOTBAR_SIZE { pmgr.players[c.player_idx].selected_slot as i64 } else { 0 };
            let held = pmgr.players[c.player_idx].inventory[hslot];
            let saddle_id = item::id_by_name("minecraft:saddle");
            if !item::is_empty(held) && saddle_id != item::ITEM_AIR && held.item_id == saddle_id && !mobs.mobs[midx].saddled {
                mobs.mobs[midx].saddled = true;
                mobs.mobs[midx].tamed = true;
                if pmgr.players[c.player_idx].gamemode != GM_CREATIVE {
                    if pmgr.players[c.player_idx].inventory[hslot].count <= 1 {
                        pmgr.players[c.player_idx].inventory[hslot] = item::empty_stack();
                    } else {
                        pmgr.players[c.player_idx].inventory[hslot].count -= 1;
                    }
                    var sl: u8[>..] = [];
                    java_packets::encode_set_container_slot_stack(sl, 0, 1, (36 + hslot) as i16, pmgr.players[c.player_idx].inventory[hslot]);
                    send_conn(c, sl);
                    var eq: u8[>..] = [];
                    java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[hslot]);
                    broadcast_play_except(s, c.fd, eq);
                }
                var hm: u8[>..] = [];
                java_packets::encode_horse_metadata(hm, mobs.mobs[midx]);
                broadcast_play(s, hm);
            } else if mobs.mobs[midx].rider_entity_id <= 0 {
                pmgr.players[c.player_idx].riding_entity_id = target_id;
                pmgr.players[c.player_idx].x = mobs.mobs[midx].x;
                pmgr.players[c.player_idx].y = mobs.mobs[midx].y;
                pmgr.players[c.player_idx].z = mobs.mobs[midx].z;
                mobs.mobs[midx].rider_entity_id = pmgr.players[c.player_idx].entity_id;
                mobs.mobs[midx].tamed = true;
                var sp: u8[>..] = [];
                java_packets::encode_horse_metadata(sp, mobs.mobs[midx]);
                java_packets::encode_set_passengers(sp, target_id, pmgr.players[c.player_idx].entity_id);
                broadcast_play(s, sp);
            }
        }
    }
}

fn handle_java_move_vehicle(
    s:       Server&,
    c:       JavaConn&,
    payload: const u8[:],
    pmgr:    player::Manager&,
    mobs:    mob::Store&,
) {
    let vid = pmgr.players[c.player_idx].riding_entity_id;
    if vid <= 0 || payload.len < 32 { return; }
    let vx, ok1 = binary::read_f64be(payload, 0);
    let vy, ok2 = binary::read_f64be(payload, 8);
    let vz, ok3 = binary::read_f64be(payload, 16);
    let vyaw, ok4 = binary::read_f32be(payload, 24);
    let vpitch, ok5 = binary::read_f32be(payload, 28);
    if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 { return; }
    let bidx = boat::find_by_entity_id(vid);
    if bidx >= 0 {
        boat::move_to(bidx, vx, vy, vz, vyaw, boat::ORIGIN_JAVA);
        var bmv: u8[>..] = [];
        java_packets::encode_entity_teleport(bmv, vid, vx, vy, vz, vyaw, 0.0, true);
        broadcast_play_except(s, c.fd, bmv);
    } else {
        let midx = mob::find_by_entity_id(mobs, vid);
        if midx >= 0 && mobs.mobs[midx].alive && mobs.mobs[midx].species == mob::MOB_HORSE {
            mobs.mobs[midx].x = vx;
            mobs.mobs[midx].y = vy;
            mobs.mobs[midx].z = vz;
            mobs.mobs[midx].yaw = vyaw;
            mobs.mobs[midx].head_yaw = vyaw;
            mobs.mobs[midx].head_pitch = vpitch;
            var hmv: u8[>..] = [];
            java_packets::encode_entity_position_sync(hmv, vid, vx, vy, vz, vyaw, vpitch, true);
            java_packets::encode_rotate_head(hmv, vid, vyaw);
            broadcast_play_except(s, c.fd, hmv);
        } else if midx >= 0 {
            mobs.mobs[midx].x = vx;
            mobs.mobs[midx].y = vy;
            mobs.mobs[midx].z = vz;
            mobs.mobs[midx].yaw = vyaw;
            mobs.mobs[midx].head_yaw = vyaw;
            mobs.mobs[midx].head_pitch = vpitch;
        }
    }
    pmgr.players[c.player_idx].x = vx;
    pmgr.players[c.player_idx].y = vy;
    pmgr.players[c.player_idx].z = vz;
    pmgr.players[c.player_idx].yaw = vyaw;
    pmgr.players[c.player_idx].pitch = vpitch;
}

fn handle_java_vehicle_jump(
    s:       Server&,
    c:       JavaConn&,
    payload: const u8[:],
    pmgr:    player::Manager&,
    mobs:    mob::Store&,
) {
    let _, action, jump_boost, ok_cmd = java_packets::decode_player_command(payload);
    if !ok_cmd || action != PLAYER_CMD_START_RIDING_JUMP { return; }
    let vid = pmgr.players[c.player_idx].riding_entity_id;
    if vid <= 0 { return; }
    let midx = mob::find_by_entity_id(mobs, vid);
    if midx >= 0 && mobs.mobs[midx].alive && mobs.mobs[midx].species == mob::MOB_HORSE && mobs.mobs[midx].on_ground {
        let boost_clamped = if jump_boost < 0 { 0 } else if jump_boost > 100 { 100 } else { jump_boost };
        let jump_vy = 0.4 + 0.6 * ((boost_clamped as f64) / 100.0);
        mobs.mobs[midx].vy = jump_vy;
        mobs.mobs[midx].on_ground = false;
        var jp: u8[>..] = [];
        java_packets::encode_set_entity_motion(jp, vid, mobs.mobs[midx].vx, jump_vy, mobs.mobs[midx].vz);
        broadcast_play(s, jp);
    }
}

fn finish_java_dismount(
    s:      Server&,
    c:      JavaConn&,
    vid:    i32,
    vx:     f64,
    safe_y: f64,
    vz:     f64,
    pmgr:   player::Manager&,
) {
    pmgr.players[c.player_idx].x = vx;
    pmgr.players[c.player_idx].y = safe_y;
    pmgr.players[c.player_idx].z = vz;
    pmgr.players[c.player_idx].fall_distance = 0.0;
    player::mark_server_teleport(pmgr.players[c.player_idx], vx, safe_y, vz, TP_GRACE_NS_DISMOUNT);
    var sp: u8[>..] = [];
    java_packets::encode_set_passengers(sp, vid, 0);
    broadcast_play(s, sp);
    var tp_pkt: u8[>..] = [];
    java_packets::encode_sync_player_pos(tp_pkt, vx, safe_y, vz, pmgr.players[c.player_idx].yaw, pmgr.players[c.player_idx].pitch, TP_ID_DISMOUNT);
    send_conn(c, tp_pkt);
}

fn handle_java_vehicle_input(
    s:       Server&,
    c:       JavaConn&,
    payload: const u8[:],
    w:       world::World&,
    pmgr:    player::Manager&,
    mobs:    mob::Store&,
) {
    if payload.len < 1 || pmgr.players[c.player_idx].riding_entity_id <= 0 { return; }
    let flags = payload[0];
    if (flags & INPUT_FLAG_SNEAK) != 0 {
        let vid = pmgr.players[c.player_idx].riding_entity_id;
        var vx = pmgr.players[c.player_idx].x;
        var vy = pmgr.players[c.player_idx].y;
        var vz = pmgr.players[c.player_idx].z;
        let pre_bidx = boat::find_by_entity_id(vid);
        if pre_bidx >= 0 {
            vx = boat::g_boats[pre_bidx].x;
            vy = boat::g_boats[pre_bidx].y;
            vz = boat::g_boats[pre_bidx].z;
        } else {
            let pre_mc = minecart::find_by_id(minecart::g_minecarts, vid);
            if pre_mc >= 0 {
                vx = minecart::g_minecarts.items[pre_mc].x;
                vy = minecart::g_minecarts.items[pre_mc].y;
                vz = minecart::g_minecarts.items[pre_mc].z;
            } else {
                let pre_midx = mob::find_by_entity_id(mobs, vid);
                if pre_midx >= 0 {
                    vx = mobs.mobs[pre_midx].x;
                    vy = mobs.mobs[pre_midx].y;
                    vz = mobs.mobs[pre_midx].z;
                }
            }
        }
        let safe_y = compute_safe_dismount_y(w, vx, vy, vz);
        let dismounted_boat = boat::dismount_player(pmgr.players[c.player_idx].entity_id, boat::ORIGIN_JAVA);
        if dismounted_boat > 0 {
            pmgr.players[c.player_idx].riding_entity_id = -1;
            finish_java_dismount(s, c, dismounted_boat, vx, safe_y, vz, pmgr);
        } else {
            let dismounted_mc = minecart::dismount_player(minecart::g_minecarts, pmgr.players[c.player_idx]);
            if dismounted_mc > 0 {
                finish_java_dismount(s, c, dismounted_mc, vx, safe_y, vz, pmgr);
            } else {
                pmgr.players[c.player_idx].riding_entity_id = -1;
                let midx = mob::find_by_entity_id(mobs, vid);
                if midx >= 0 {
                    mobs.mobs[midx].rider_entity_id = -1;
                }
                finish_java_dismount(s, c, vid, vx, safe_y, vz, pmgr);
            }
        }
    } else {
        let fwd = (flags & INPUT_FLAG_FORWARD) != 0;
        let bwd = (flags & INPUT_FLAG_BACKWARD) != 0;
        if fwd || bwd {
            minecart::nudge_from_rider(
                minecart::g_minecarts,
                pmgr.players[c.player_idx].riding_entity_id,
                pmgr.players[c.player_idx].yaw,
                fwd,
                bwd,
            );
        }
    }
}
