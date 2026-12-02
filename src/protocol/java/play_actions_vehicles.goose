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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p .= pmgr.players[pidx];
    let target_id, _, ok_int = codec::read_i32(payload, 0);
    if !ok_int { return; }
    let bidx = boat::find_by_entity_id(target_id);
    if bidx >= 0 && bidx < boat::g_boats.len {
        if p.alive && p.health > 0.0 && p.gamemode != GM_SPECTATOR {
            let bt .= boat::g_boats[bidx];
            let bdx = bt.x - p.x;
            let bdy = bt.y - p.y;
            let bdz = bt.z - p.z;
            if (bdx * bdx + bdy * bdy + bdz * bdz) <= 42.25 && bt.passenger_id <= 0 {
                if p.riding_entity_id > 0 && p.riding_entity_id != target_id {
                    let old_vid = boat::dismount_player(p.entity_id, boat::ORIGIN_JAVA);
                    if old_vid > 0 {
                        var usp: u8[>..] = [];
                        java_packets::encode_set_passengers(usp, old_vid, 0);
                        broadcast_play(s, usp);
                    }
                }
                if boat::mount(bidx, p.entity_id, boat::ORIGIN_JAVA) {
                    p.riding_entity_id = target_id;
                    p.x = bt.x;
                    p.y = bt.y;
                    p.z = bt.z;
                    var sp: u8[>..] = [];
                    java_packets::encode_set_passengers(sp, target_id, p.entity_id);
                    broadcast_play(s, sp);
                }
            }
        }
    } else if minecart::mount_player(minecart::g_minecarts, target_id, p) {
        var sp: u8[>..] = [];
        java_packets::encode_set_passengers(sp, target_id, p.entity_id);
        broadcast_play(s, sp);
    } else {
        let midx = mob::find_by_entity_id(mobs, target_id);
        if midx >= 0 && midx < mobs.mobs.len {
            let m .= mobs.mobs[midx];
            if m.alive && m.species == mob::MOB_HORSE && !m.baby {
                let hslot = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot as i64 } else { 0 };
                let held = p.inventory[hslot];
                let saddle_id = item::id_by_name("minecraft:saddle");
                if !item::is_empty(held) && saddle_id != item::ITEM_AIR && held.item_id == saddle_id && !m.saddled {
                    m.saddled = true;
                    m.tamed = true;
                    if p.gamemode != GM_CREATIVE {
                        if p.inventory[hslot].count <= 1 {
                            p.inventory[hslot] = item::empty_stack();
                        } else {
                            p.inventory[hslot].count -= 1;
                        }
                        var sl: u8[>..] = [];
                        java_packets::encode_set_container_slot_stack(sl, 0, 1, (36 + hslot) as i16, p.inventory[hslot]);
                        send_conn(c, sl);
                        var eq: u8[>..] = [];
                        java_packets::encode_set_equipment(eq, p.entity_id, 0, p.inventory[hslot]);
                        broadcast_play_except(s, c.fd, eq);
                    }
                    var hm: u8[>..] = [];
                    java_packets::encode_horse_metadata(hm, m);
                    broadcast_play(s, hm);
                } else if m.rider_entity_id <= 0 {
                    p.riding_entity_id = target_id;
                    p.x = m.x;
                    p.y = m.y;
                    p.z = m.z;
                    m.rider_entity_id = p.entity_id;
                    m.tamed = true;
                    var sp: u8[>..] = [];
                    java_packets::encode_horse_metadata(sp, m);
                    java_packets::encode_set_passengers(sp, target_id, p.entity_id);
                    broadcast_play(s, sp);
                }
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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p .= pmgr.players[pidx];
    let vid = p.riding_entity_id;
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
        if midx >= 0 && midx < mobs.mobs.len {
            let m .= mobs.mobs[midx];
            m.x = vx;
            m.y = vy;
            m.z = vz;
            m.yaw = vyaw;
            m.head_yaw = vyaw;
            m.head_pitch = vpitch;
            if m.alive && m.species == mob::MOB_HORSE {
                var hmv: u8[>..] = [];
                java_packets::encode_entity_position_sync(hmv, vid, vx, vy, vz, vyaw, vpitch, true);
                java_packets::encode_rotate_head(hmv, vid, vyaw);
                broadcast_play_except(s, c.fd, hmv);
            }
        }
    }
    p.x = vx;
    p.y = vy;
    p.z = vz;
    p.yaw = vyaw;
    p.pitch = vpitch;
}

fn handle_java_vehicle_jump(
    s:       Server&,
    c:       JavaConn&,
    payload: const u8[:],
    pmgr:    player::Manager&,
    mobs:    mob::Store&,
) {
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let _, action, jump_boost, ok_cmd = java_packets::decode_player_command(payload);
    if !ok_cmd || action != PLAYER_CMD_START_RIDING_JUMP { return; }
    let vid = pmgr.players[pidx].riding_entity_id;
    if vid <= 0 { return; }
    let midx = mob::find_by_entity_id(mobs, vid);
    if midx >= 0 && midx < mobs.mobs.len {
        let m .= mobs.mobs[midx];
        if m.alive && m.species == mob::MOB_HORSE && m.on_ground {
            let boost_clamped = if jump_boost < 0 { 0 } else if jump_boost > 100 { 100 } else { jump_boost };
            let jump_vy = 0.4 + 0.6 * ((boost_clamped as f64) / 100.0);
            m.vy = jump_vy;
            m.on_ground = false;
            var jp: u8[>..] = [];
            java_packets::encode_set_entity_motion(jp, vid, m.vx, jump_vy, m.vz);
            broadcast_play(s, jp);
        }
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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p .= pmgr.players[pidx];
    p.x = vx;
    p.y = safe_y;
    p.z = vz;
    p.fall_distance = 0.0;
    player::mark_server_teleport(p, vx, safe_y, vz, TP_GRACE_NS_DISMOUNT);
    var sp: u8[>..] = [];
    java_packets::encode_set_passengers(sp, vid, 0);
    broadcast_play(s, sp);
    var tp_pkt: u8[>..] = [];
    java_packets::encode_sync_player_pos(tp_pkt, vx, safe_y, vz, p.yaw, p.pitch, TP_ID_DISMOUNT);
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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if payload.len < 1 || pmgr.players[pidx].riding_entity_id <= 0 { return; }
    let flags = payload[0];
    if (flags & INPUT_FLAG_SNEAK) != 0 {
        let vid = pmgr.players[pidx].riding_entity_id;
        var vx = pmgr.players[pidx].x;
        var vy = pmgr.players[pidx].y;
        var vz = pmgr.players[pidx].z;
        let pre_bidx = boat::find_by_entity_id(vid);
        if pre_bidx >= 0 && pre_bidx < boat::g_boats.len {
            vx = boat::g_boats[pre_bidx].x;
            vy = boat::g_boats[pre_bidx].y;
            vz = boat::g_boats[pre_bidx].z;
        } else {
            let pre_mc = minecart::find_by_id(minecart::g_minecarts, vid);
            if pre_mc >= 0 && pre_mc < minecart::g_minecarts.items.len {
                vx = minecart::g_minecarts.items[pre_mc].x;
                vy = minecart::g_minecarts.items[pre_mc].y;
                vz = minecart::g_minecarts.items[pre_mc].z;
            } else {
                let pre_midx = mob::find_by_entity_id(mobs, vid);
                if pre_midx >= 0 && pre_midx < mobs.mobs.len {
                    vx = mobs.mobs[pre_midx].x;
                    vy = mobs.mobs[pre_midx].y;
                    vz = mobs.mobs[pre_midx].z;
                }
            }
        }
        let safe_y = compute_safe_dismount_y(w, vx, vy, vz);
        let dismounted_boat = boat::dismount_player(pmgr.players[pidx].entity_id, boat::ORIGIN_JAVA);
        if dismounted_boat > 0 {
            pmgr.players[pidx].riding_entity_id = -1;
            finish_java_dismount(s, c, dismounted_boat, vx, safe_y, vz, pmgr);
        } else {
            let dismounted_mc = minecart::dismount_player(minecart::g_minecarts, pmgr.players[pidx]);
            if dismounted_mc > 0 {
                finish_java_dismount(s, c, dismounted_mc, vx, safe_y, vz, pmgr);
            } else {
                pmgr.players[pidx].riding_entity_id = -1;
                let midx = mob::find_by_entity_id(mobs, vid);
                if midx >= 0 && midx < mobs.mobs.len {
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
                pmgr.players[pidx].riding_entity_id,
                pmgr.players[pidx].yaw,
                fwd,
                bwd,
            );
        }
    }
}
