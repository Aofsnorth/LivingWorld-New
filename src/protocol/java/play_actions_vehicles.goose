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

// Vanilla ServerGamePacketListenerImpl.handleMoveVehicle bounds (Protocol 777).
const VEH_MAX_COORD_XZ:         f64 = 30000000.0;
const VEH_MAX_COORD_Y:          f64 = 20000000.0;
const VEH_MAX_STEP_XZ_SQ:       f64 = 100.0;
const VEH_MAX_STEP_Y:           f64 = 16.0;
const VEH_CMD_STOP_RIDING_JUMP: i32 = 4;
const VEH_CMD_OPEN_INVENTORY:   i32 = 5;

var g_veh_pkt: u8[>..] = [];

fn is_valid_vehicle_move(vx: f64, vy: f64, vz: f64, vyaw: f32, vpitch: f32) -> bool {
    return (vx - vx) == 0.0
        && (vy - vy) == 0.0
        && (vz - vz) == 0.0
        && (vyaw - vyaw) == 0.0
        && (vpitch - vpitch) == 0.0
        && vx >= -VEH_MAX_COORD_XZ && vx <= VEH_MAX_COORD_XZ
        && vy >= -VEH_MAX_COORD_Y && vy <= VEH_MAX_COORD_Y
        && vz >= -VEH_MAX_COORD_XZ && vz <= VEH_MAX_COORD_XZ;
}

fn is_within_vehicle_step(vx: f64, vy: f64, vz: f64, cur_x: f64, cur_y: f64, cur_z: f64) -> bool {
    let dx = vx - cur_x;
    let dy = vy - cur_y;
    let dz = vz - cur_z;
    let horiz_sq = dx * dx + dz * dz;
    return horiz_sq <= VEH_MAX_STEP_XZ_SQ && dy >= -VEH_MAX_STEP_Y && dy <= VEH_MAX_STEP_Y;
}

fn resync_java_vehicle(
    c:        JavaConn&,
    vid:      i32,
    is_boat:  bool,
    is_horse: bool,
    vx:       f64,
    vy:       f64,
    vz:       f64,
    yaw:      f32,
    pitch:    f32,
) {
    g_veh_pkt.clear();
    if is_boat {
        java_packets::encode_entity_teleport(g_veh_pkt, vid, vx, vy, vz, yaw, 0.0, true);
    } else if is_horse {
        java_packets::encode_entity_position_sync(g_veh_pkt, vid, vx, vy, vz, yaw, pitch, true);
        java_packets::encode_rotate_head(g_veh_pkt, vid, yaw);
    } else {
        java_packets::encode_entity_teleport(g_veh_pkt, vid, vx, vy, vz, yaw, pitch, true);
    }
    send_conn(c, g_veh_pkt);
}

fn compute_safe_dismount_y_dim(w: world::World&, dim: i32, vx: f64, vy: f64, vz: f64) -> f64 {
    let bx = floor(vx) as i32;
    let by = floor(vy) as i32;
    let bz = floor(vz) as i32;
    if blocks::is_solid(world::get_block_dim(w, dim, bx, by, bz)) {
        return by + 1.0;
    }
    if blocks::is_solid(world::get_block_dim(w, dim, bx, by - 1, bz)) {
        return by;
    }
    return vy + 0.5;
}

fn compute_safe_dismount_y(w: world::World&, vx: f64, vy: f64, vz: f64) -> f64 {
    return compute_safe_dismount_y_dim(w, world::DIM_OVERWORLD, vx, vy, vz);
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
    if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return; }
    let bidx = boat::find_by_entity_id_dim(p.dim, target_id);
    if bidx >= 0 && bidx < boat::g_boats.len {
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
                    broadcast_play_dim(s, pmgr, p.dim, usp);
                }
            }
            if boat::mount_dim(bidx, p.dim, p.entity_id, boat::ORIGIN_JAVA) {
                p.riding_entity_id = target_id;
                p.x = bt.x;
                p.y = bt.y;
                p.z = bt.z;
                var sp: u8[>..] = [];
                java_packets::encode_set_passengers(sp, target_id, p.entity_id);
                broadcast_play_dim(s, pmgr, bt.dim, sp);
            }
        }
    } else if minecart::mount_player(minecart::g_minecarts, target_id, p) {
        var sp: u8[>..] = [];
        java_packets::encode_set_passengers(sp, target_id, p.entity_id);
        broadcast_play_dim(s, pmgr, p.dim, sp);
    } else {
        let midx = mob::find_by_entity_id(mobs, target_id);
        if midx >= 0 && midx < mobs.mobs.len {
            let m .= mobs.mobs[midx];
            let mdx = m.x - p.x;
            let mdy = m.y - p.y;
            let mdz = m.z - p.z;
            if m.alive && m.dim == p.dim && m.species == mob::MOB_HORSE && !m.baby && (mdx * mdx + mdy * mdy + mdz * mdz) <= 42.25 {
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
                        broadcast_play_except_dim(s, pmgr, p.dim, c.fd, eq);
                    }
                    var hm: u8[>..] = [];
                    java_packets::encode_horse_metadata(hm, m);
                    broadcast_play_dim(s, pmgr, m.dim, hm);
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
                    broadcast_play_dim(s, pmgr, m.dim, sp);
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
    if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return; }
    let vid = p.riding_entity_id;
    if vid <= 0 || payload.len < 32 { return; }
    let vx, ok1 = binary::read_f64be(payload, 0);
    let vy, ok2 = binary::read_f64be(payload, 8);
    let vz, ok3 = binary::read_f64be(payload, 16);
    let vyaw, ok4 = binary::read_f32be(payload, 24);
    let vpitch, ok5 = binary::read_f32be(payload, 28);
    if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 { return; }
    let bidx = boat::find_by_entity_id_dim(p.dim, vid);
    if bidx >= 0 && bidx < boat::g_boats.len {
        let cur_x = boat::g_boats[bidx].x;
        let cur_y = boat::g_boats[bidx].y;
        let cur_z = boat::g_boats[bidx].z;
        let cur_yaw = boat::g_boats[bidx].yaw;
        if !is_valid_vehicle_move(vx, vy, vz, vyaw, vpitch) || !is_within_vehicle_step(vx, vy, vz, cur_x, cur_y, cur_z) {
            resync_java_vehicle(c, vid, true, false, cur_x, cur_y, cur_z, cur_yaw, 0.0);
            return;
        }
        boat::move_to_dim(bidx, p.dim, vx, vy, vz, vyaw, boat::ORIGIN_JAVA);
        g_veh_pkt.clear();
        java_packets::encode_entity_teleport(g_veh_pkt, vid, vx, vy, vz, vyaw, 0.0, true);
        broadcast_play_except_dim(s, pmgr, boat::g_boats[bidx].dim, c.fd, g_veh_pkt);
    } else {
        let midx = mob::find_by_entity_id(mobs, vid);
        if midx >= 0 && midx < mobs.mobs.len && mobs.mobs[midx].dim == p.dim {
            let m .= mobs.mobs[midx];
            let is_horse = m.alive && m.species == mob::MOB_HORSE;
            if !is_valid_vehicle_move(vx, vy, vz, vyaw, vpitch) || !is_within_vehicle_step(vx, vy, vz, m.x, m.y, m.z) {
                resync_java_vehicle(c, vid, false, is_horse, m.x, m.y, m.z, m.yaw, m.head_pitch);
                return;
            }
            m.x = vx;
            m.y = vy;
            m.z = vz;
            m.yaw = vyaw;
            m.head_yaw = vyaw;
            m.head_pitch = vpitch;
            if is_horse {
                g_veh_pkt.clear();
                java_packets::encode_entity_position_sync(g_veh_pkt, vid, vx, vy, vz, vyaw, vpitch, true);
                java_packets::encode_rotate_head(g_veh_pkt, vid, vyaw);
                broadcast_play_except_dim(s, pmgr, m.dim, c.fd, g_veh_pkt);
            }
        } else if !is_valid_vehicle_move(vx, vy, vz, vyaw, vpitch) || !is_within_vehicle_step(vx, vy, vz, p.x, p.y, p.z) {
            resync_java_vehicle(c, vid, false, false, p.x, p.y, p.z, p.yaw, p.pitch);
            return;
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
    if !ok_cmd { return; }
    let vid = pmgr.players[pidx].riding_entity_id;
    if vid <= 0 { return; }
    if action == VEH_CMD_OPEN_INVENTORY {
        // No Protocol 777 horse/mount screen encoder exists in java_packets yet.
        return;
    }
    if action != PLAYER_CMD_START_RIDING_JUMP && action != VEH_CMD_STOP_RIDING_JUMP { return; }
    let midx = mob::find_by_entity_id(mobs, vid);
    if midx >= 0 && midx < mobs.mobs.len {
        let m .= mobs.mobs[midx];
        if !m.alive || m.dim != pmgr.players[pidx].dim || m.species != mob::MOB_HORSE { return; }
        if action == VEH_CMD_STOP_RIDING_JUMP {
            m.jump_charge = 0.0;
            return;
        }
        if m.on_ground {
            let boost_clamped = if jump_boost < 0 { 0 } else if jump_boost > 100 { 100 } else { jump_boost };
            let charge = (boost_clamped as f32) / 100.0;
            let jump_vy = 0.4 + 0.6 * ((boost_clamped as f64) / 100.0);
            m.jump_charge = charge;
            m.vy = jump_vy;
            m.on_ground = false;
            g_veh_pkt.clear();
            java_packets::encode_set_entity_motion(g_veh_pkt, vid, m.vx, jump_vy, m.vz);
            broadcast_play_dim(s, pmgr, m.dim, g_veh_pkt);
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
    broadcast_play_dim(s, pmgr, p.dim, sp);
    var tp_pkt: u8[>..] = [];
    java_packets::encode_sync_player_pos(tp_pkt, vx, safe_y, vz, p.yaw, p.pitch, TP_ID_DISMOUNT);
    c.pending_teleport_id = TP_ID_DISMOUNT;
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
        let pdim = pmgr.players[pidx].dim;
        let vid = pmgr.players[pidx].riding_entity_id;
        var vx = pmgr.players[pidx].x;
        var vy = pmgr.players[pidx].y;
        var vz = pmgr.players[pidx].z;
        let pre_bidx = boat::find_by_entity_id_dim(pdim, vid);
        if pre_bidx >= 0 && pre_bidx < boat::g_boats.len {
            vx = boat::g_boats[pre_bidx].x;
            vy = boat::g_boats[pre_bidx].y;
            vz = boat::g_boats[pre_bidx].z;
        } else {
            let pre_mc = minecart::find_by_id_dim(minecart::g_minecarts, pdim, vid);
            if pre_mc >= 0 && pre_mc < minecart::g_minecarts.items.len {
                vx = minecart::g_minecarts.items[pre_mc].x;
                vy = minecart::g_minecarts.items[pre_mc].y;
                vz = minecart::g_minecarts.items[pre_mc].z;
            } else {
                let pre_midx = mob::find_by_entity_id(mobs, vid);
                if pre_midx >= 0 && pre_midx < mobs.mobs.len && mobs.mobs[pre_midx].dim == pdim {
                    vx = mobs.mobs[pre_midx].x;
                    vy = mobs.mobs[pre_midx].y;
                    vz = mobs.mobs[pre_midx].z;
                }
            }
        }
        let safe_y = compute_safe_dismount_y_dim(w, pdim, vx, vy, vz);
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
                    mobs.mobs[midx].jump_charge = 0.0;
                }
                finish_java_dismount(s, c, vid, vx, safe_y, vz, pmgr);
            }
        }
    } else {
        let fwd = (flags & INPUT_FLAG_FORWARD) != 0;
        let bwd = (flags & INPUT_FLAG_BACKWARD) != 0;
        if fwd || bwd {
            minecart::nudge_from_rider_dim(
                minecart::g_minecarts,
                pmgr.players[pidx].dim,
                pmgr.players[pidx].riding_entity_id,
                pmgr.players[pidx].yaw,
                fwd,
                bwd,
            );
        }
    }
}
