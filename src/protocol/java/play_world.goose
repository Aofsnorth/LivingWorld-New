// Java Edition Play-state movement, block interaction, and world-action dispatcher.
namespace java_proto;

import binary;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.container;
import command.state.advancement;
import world.world;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.play_world_break;
import protocol.java.play_world_move;
import protocol.java.play_world_interact;
import protocol.java.play_world_place;
import protocol.java.play_actions_quickmove;

// Java 26.3 (Protocol 777) ServerboundPlayerCommandPacket.Action ordinals not in play_actions_quickmove.
const PLAYER_CMD_STOP_SLEEPING:     i32 = 0;
const PLAYER_CMD_STOP_RIDING_JUMP:  i32 = 4;
const PLAYER_CMD_OPEN_INVENTORY:    i32 = 5;
const PLAYER_CMD_START_FALL_FLYING: i32 = 6;
const JAVA_ANIM_WAKE_UP:            u8  = 0; // Protocol 777 java_packets::ANIMATE_ACTION_WAKE_UP

// Vanilla ServerGamePacketListenerImpl.containsInvalidValues coordinate bounds.
const MAX_ACCEPT_TP_XZ:     f64 = 30000000.0;
const MAX_ACCEPT_TP_Y:      f64 = 20000000.0;
const MAX_SERVER_VIEW_DIST: i32 = 12;

// Known server-issued SyncPlayerPosition teleport IDs across Java & crossplay senders
// (1=initial join, 2=command, 3=respawn, 9=dismount, 998=crossplay command, 999=snapback).
fn is_known_java_teleport_id(tp_id: i32) -> bool {
    return tp_id == 1 || tp_id == 2 || tp_id == 3 || tp_id == 9 || tp_id == 998 || tp_id == 999;
}

fn is_valid_java_coords(x: f64, y: f64, z: f64) -> bool {
    return x >= -MAX_ACCEPT_TP_XZ && x <= MAX_ACCEPT_TP_XZ
        && y >= -MAX_ACCEPT_TP_Y && y <= MAX_ACCEPT_TP_Y
        && z >= -MAX_ACCEPT_TP_XZ && z <= MAX_ACCEPT_TP_XZ;
}

fn is_valid_java_rot(yaw: f32, pitch: f32) -> bool {
    return (yaw - yaw) == 0.0 && (pitch - pitch) == 0.0;
}

fn handle_play_world(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) -> bool {
    var dummy_mobs = mob::Store {};
    return handle_play_world(s, c, pid, payload, w, pmgr, drop_store, dummy_mobs, containers);
}

fn handle_play_world(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) -> bool {
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return true; }
    if pid == java_packets::SB_PLAY_MOVE_POS {
        let nx, ny, nz, on_ground, ok = java_packets::decode_move_pos(payload);
        if ok && is_valid_java_coords(nx, ny, nz) {
            let yaw = pmgr.players[pidx].yaw;
            let pitch = pmgr.players[pidx].pitch;
            if !validate_java_move(c, nx, ny, nz, yaw, pitch, on_ground, w, pmgr) {
                return true;
            }
            finish_java_move(s, c, nx, ny, nz, on_ground, false, w, pmgr);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_POS_ROT {
        let nx, ny, nz, yaw, pitch, on_ground, ok = java_packets::decode_move_pos_rot(payload);
        if ok && is_valid_java_coords(nx, ny, nz) && is_valid_java_rot(yaw, pitch) {
            if !validate_java_move(c, nx, ny, nz, yaw, pitch, on_ground, w, pmgr) {
                return true;
            }
            let p .= pmgr.players[pidx];
            let rotation_changed = yaw != p.yaw || pitch != p.pitch;
            p.yaw = yaw;
            p.pitch = pitch;
            finish_java_move(s, c, nx, ny, nz, on_ground, rotation_changed, w, pmgr);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_ROT {
        let yaw, pitch, on_ground, ok = java_packets::decode_move_rot(payload);
        if ok && is_valid_java_rot(yaw, pitch) {
            let p .= pmgr.players[pidx];
            let rot_changed = yaw != p.yaw || pitch != p.pitch || on_ground != p.on_ground;
            p.yaw = yaw;
            p.pitch = pitch;
            let eid = p.entity_id;
            if !p.on_ground && on_ground {
                let px = p.x;
                let py = p.y;
                let pz = p.z;
                let fdmg = player::update_movement_in_world(p, w, px, py, pz, on_ground);
                if fdmg > 0.0 {
                    let fall_blk = player::step_block_under_feet_dim(w, p.dim, px, py, pz);
                    sync_player_fall_damage(s, pmgr, pidx, fdmg, fall_blk);
                }
            } else {
                p.on_ground = on_ground;
            }
            if rot_changed {
                broadcast_move_rot_fast(s, pmgr, p.dim, c.fd, eid, yaw, pitch, on_ground);
            }
        }
    } else if pid == java_packets::SB_PLAY_ACCEPT_TELEPORT {
        // SB 0x00: minecraft:accept_teleportation (Java 26.3 Protocol 777:
        // VarInt id, f64 x, f64 y, f64 z, f32 yRot, f32 xRot).
        // Enforce exact pending_teleport_id when tracked on JavaConn (fallback to known
        // server-issued teleport IDs for legacy callers), Vanilla containsInvalidValues
        // bounds/finiteness, and proximity to the pending teleport target.
        let tp_id, n1, ok1 = codec::read_i32(payload, 0);
        let id_matches = if c.pending_teleport_id > 0 {
            tp_id == c.pending_teleport_id
        } else {
            is_known_java_teleport_id(tp_id)
        };
        if ok1 && id_matches && n1 + 32 <= payload.len {
            let tx, ok_x = binary::read_f64be(payload, n1);
            let ty, ok_y = binary::read_f64be(payload, n1 + 8);
            let tz, ok_z = binary::read_f64be(payload, n1 + 16);
            let tyr, ok_yr = binary::read_f32be(payload, n1 + 24);
            let txr, ok_xr = binary::read_f32be(payload, n1 + 28);
            let coords_valid = ok_x && ok_y && ok_z && ok_yr && ok_xr
                && is_valid_java_coords(tx, ty, tz)
                && is_valid_java_rot(tyr, txr);
            if coords_valid {
                let p .= pmgr.players[pidx];
                if p.tp_pending {
                    let tdx = tx - p.tp_x;
                    let tdy = ty - p.tp_y;
                    let tdz = tz - p.tp_z;
                    if (tdx * tdx + tdy * tdy + tdz * tdz) <= 4.0 {
                        p.tp_pending = false;
                        c.pending_teleport_id = 0;
                        p.last_move_ns = clock_ns();
                    }
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_MOVE_STATUS {
        let og, ok = java_packets::decode_move_status(payload);
        if ok {
            let p .= pmgr.players[pidx];
            if !p.on_ground && og {
                let px = p.x;
                let py = p.y;
                let pz = p.z;
                let fdmg = player::update_movement_in_world(p, w, px, py, pz, og);
                if fdmg > 0.0 {
                    let fall_blk = player::step_block_under_feet_dim(w, p.dim, px, py, pz);
                    sync_player_fall_damage(s, pmgr, pidx, fdmg, fall_blk);
                }
            } else {
                p.on_ground = og;
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_ABILITIES {
        if payload.len >= 1 {
            let flags = payload[0];
            let p .= pmgr.players[pidx];
            let gm = p.gamemode;
            p.flying = (flags & ABILITY_FLAG_FLYING) != 0 && (gm == GM_CREATIVE || gm == GM_SPECTATOR);
            if p.flying {
                p.fall_distance = 0.0;
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_COMMAND {
        // Exact Java 26.3 (Protocol 777) ServerboundPlayerCommandPacket.Action ordinals
        // (sneaking moved to SB_PLAY_PLAYER_INPUT in 1.21.6+):
        // 0=STOP_SLEEPING, 1=START_SPRINTING, 2=STOP_SPRINTING,
        // 3=START_RIDING_JUMP, 4=STOP_RIDING_JUMP, 5=OPEN_INVENTORY, 6=START_FALL_FLYING
        let _, action, _, ok = java_packets::decode_player_command(payload);
        if ok {
            if action == PLAYER_CMD_START_RIDING_JUMP
                || action == PLAYER_CMD_STOP_RIDING_JUMP
                || action == PLAYER_CMD_OPEN_INVENTORY
            {
                // Fall through to handle_play_actions for downstream vehicle jump / inventory handling.
                return false;
            }
            let p .= pmgr.players[pidx];
            var changed = false;
            if action == PLAYER_CMD_STOP_SLEEPING {
                if p.sleeping {
                    player::wake_up(p);
                    g_pw_pkt.clear();
                    java_packets::encode_animate_effect(g_pw_pkt, p.entity_id, JAVA_ANIM_WAKE_UP);
                    broadcast_play_dim(s, pmgr, p.dim, g_pw_pkt);
                    changed = true;
                }
            } else if action == PLAYER_CMD_START_SPRINTING {
                if !p.sprinting {
                    p.sprinting = true;
                    changed = true;
                }
            } else if action == PLAYER_CMD_STOP_SPRINTING {
                if p.sprinting {
                    p.sprinting = false;
                    changed = true;
                }
            } else if action == PLAYER_CMD_START_FALL_FLYING {
                if !p.elytra_flying && player::can_start_elytra_glide(p, w) {
                    p.elytra_flying = true;
                    changed = true;
                }
            } else {
                // Unhandled ordinal: let handle_play_actions inspect instead of swallowing silently.
                return false;
            }
            if changed {
                p.meta_dirty = true;
                g_pw_pkt.clear();
                java_packets::encode_player_metadata(g_pw_pkt, p);
                broadcast_play_except_dim(s, pmgr, p.dim, c.fd, g_pw_pkt);
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_INPUT {
        let flags, ok = java_packets::decode_player_input(payload);
        if ok {
            let p .= pmgr.players[pidx];
            p.input_flags = flags;
            let sneaking = (flags & INPUT_FLAG_SNEAK) != 0;
            var changed = false;
            if p.sneaking != sneaking {
                p.sneaking = sneaking;
                changed = true;
            }
            if sneaking && p.sprinting {
                p.sprinting = false;
                changed = true;
            } else if (flags & INPUT_FLAG_SPRINT) != 0 && (flags & INPUT_FLAG_FORWARD) != 0 && !sneaking && !p.sprinting {
                p.sprinting = true;
                changed = true;
            } else if (flags & INPUT_FLAG_FORWARD) == 0 && p.sprinting {
                p.sprinting = false;
                changed = true;
            }
            if changed {
                p.meta_dirty = true;
                g_pw_pkt.clear();
                java_packets::encode_player_metadata(g_pw_pkt, p);
                broadcast_play_except_dim(s, pmgr, p.dim, c.fd, g_pw_pkt);
            }
            // Fall through to handle_play_actions for vehicle dismount / steering input
            if p.riding_entity_id > 0 {
                return false;
            }
        }
    } else if pid == SB_PLAY_CHUNK_BATCH_RECEIVED {
        // SB 11 (0x0B): minecraft:chunk_batch_received (f32be chunksPerTick)
        if payload.len >= 4 {
            let cpt, ok = binary::read_f32be(payload, 0);
            if ok && cpt == cpt && cpt >= 0.0 && cpt <= 1024.0 {
                record_chunk_batch_received(c.fd, cpt);
            }
        }
    } else if pid == java_packets::SB_PLAY_CLIENT_INFO {
        let _, n1, ok1 = codec::read_string(payload, 0, 32);
        if ok1 && n1 >= 0 && n1 < payload.len {
            let vd = payload[n1] as i32;
            if vd > 0 {
                var max_vd = s.view_dist;
                if max_vd < 1 { max_vd = 1; }
                if max_vd > MAX_SERVER_VIEW_DIST { max_vd = MAX_SERVER_VIEW_DIST; }
                c.client_view_dist = if vd > max_vd { max_vd } else { vd };
            }
            let _, n2, ok2 = codec::read_i32(payload, n1 + 1);
            if ok2 {
                let sp_off = n1 + 1 + n2 + 1;
                if sp_off >= 0 && sp_off < payload.len {
                    let skin_parts = payload[sp_off];
                    let p .= pmgr.players[pidx];
                    var main_hand = p.main_hand;
                    let mh, _, ok_mh = codec::read_i32(payload, sp_off + 1);
                    if ok_mh {
                        main_hand = if mh == 0 { 0 } else { 1 };
                    }
                    let meta_changed = p.skin_parts != skin_parts || p.main_hand != main_hand;
                    p.skin_parts = skin_parts;
                    p.main_hand = main_hand;
                    if meta_changed {
                        p.meta_dirty = true;
                        g_pw_pkt.clear();
                        java_packets::encode_player_metadata(g_pw_pkt, p);
                        broadcast_play_dim(s, pmgr, p.dim, g_pw_pkt);
                    }
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_ACTION {
        let act_st, abx, aby, abz, _, _, act_ok = java_packets::decode_player_action(payload);
        let p_dim = pmgr.players[pidx].dim;
        var prev_blk: u16 = blocks::AIR;
        if act_ok && (act_st == PLAYER_ACTION_START_DESTROY || act_st == PLAYER_ACTION_STOP_DESTROY) {
            prev_blk = world::get_block_dim(w, p_dim, abx, aby, abz);
        }
        handle_play_player_action(s, c, payload, w, pmgr, drop_store, containers);
        if act_ok && !blocks::is_air_like(prev_blk) && world::get_block_dim(w, p_dim, abx, aby, abz) == blocks::AIR {
            let prev_name = blocks::props(prev_blk).name;
            let p .= pmgr.players[pidx];
            if prev_name == "minecraft:stone" {
                let _ = command::trigger_inventory_changed(command::g_advancements, p.username, "cobblestone");
            } else if prev_name == "minecraft:deepslate" {
                let _ = command::trigger_inventory_changed(command::g_advancements, p.username, "cobbled_deepslate");
            } else if prev_name == "minecraft:diamond_ore" || prev_name == "minecraft:deepslate_diamond_ore" {
                let _ = command::trigger_inventory_changed(command::g_advancements, p.username, "diamond");
            } else {
                let _ = command::trigger_inventory_changed(command::g_advancements, p.username, prev_name);
            }
        }
    } else if pid == java_packets::SB_PLAY_USE_ITEM_ON {
        let hand, bx, by, bz, face, cy, seq, ok = java_packets::decode_use_item_on_full(payload);
        if ok {
            let p .= pmgr.players[pidx];
            let slot = p.selected_slot as i64;
            let empty_hand = slot < 0
                || slot >= player::HOTBAR_SIZE
                || item::is_empty(p.inventory[slot]);
            let in_reach = hand == 0 && within_block_interact_reach(p, bx, by, bz);
            let prev_next_wid = c.next_window_id;
            let prev_swing = p.pending_swing;
            let target_blk = if in_reach { world::get_block_dim(w, p.dim, bx, by, bz) } else { blocks::AIR };
            if in_reach && empty_hand {
                p.pending_swing = false;
            }
            handle_play_use_item_on_inner(s, c, hand, bx, by, bz, face, cy, w, pmgr, drop_store, mobs, containers);
            if in_reach && empty_hand {
                let p_after .= pmgr.players[pidx];
                let interacted = c.next_window_id != prev_next_wid
                    || p_after.pending_swing
                    || player::is_bed_block(target_blk);
                if prev_swing {
                    p_after.pending_swing = true;
                }
                if !interacted {
                    send_use_item_on_resync_dim(c, w, p_after.dim, bx, by, bz, face);
                }
            }
            // Send BlockChangedAck AFTER all BlockUpdate / container / inventory sync packets so
            // the Java 1.19+ BlockStatePredictionHandler confirms placed blocks instead of rolling them back.
            g_pw_pkt.clear();
            java_packets::encode_block_changed_ack(g_pw_pkt, seq);
            send_conn(c, g_pw_pkt);
        }
    } else {
        return false;
    }
    return true;
}
