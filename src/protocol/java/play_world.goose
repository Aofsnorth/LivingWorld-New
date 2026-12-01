// Java Edition Play-state movement, block interaction, and world-action dispatcher.
namespace java_proto;

import binary;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.container;
import command.advancement;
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
    if pid == java_packets::SB_PLAY_ACCEPT_TELEPORT {
        // SB 0x00: minecraft:accept_teleportation (Java 26.3 Protocol 777:
        // VarInt id, f64 x, f64 y, f64 z, f32 yRot, f32 xRot)
        let _, n1, ok1 = codec::read_i32(payload, 0);
        if ok1 && n1 + 32 <= payload.len {
            let _, ok_x = binary::read_f64be(payload, n1);
            let _, ok_y = binary::read_f64be(payload, n1 + 8);
            let _, ok_z = binary::read_f64be(payload, n1 + 16);
            let _, ok_yr = binary::read_f32be(payload, n1 + 24);
            let _, ok_xr = binary::read_f32be(payload, n1 + 28);
            if ok_x && ok_y && ok_z && ok_yr && ok_xr {
                pmgr.players[c.player_idx].tp_pending = false;
                pmgr.players[c.player_idx].last_move_ns = clock_ns();
            }
        }
    } else if pid == java_packets::SB_PLAY_MOVE_POS {
        let nx, ny, nz, on_ground, ok = java_packets::decode_move_pos(payload);
        if ok {
            let p0 = pmgr.players[c.player_idx];
            if !validate_java_move(c, nx, ny, nz, p0.yaw, p0.pitch, on_ground, w, pmgr) {
                return true;
            }
            finish_java_move(s, c, nx, ny, nz, on_ground, false, w, pmgr);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_POS_ROT {
        let nx, ny, nz, yaw, pitch, on_ground, ok = java_packets::decode_move_pos_rot(payload);
        if ok {
            if !validate_java_move(c, nx, ny, nz, yaw, pitch, on_ground, w, pmgr) {
                return true;
            }
            let rotation_changed = yaw != pmgr.players[c.player_idx].yaw || pitch != pmgr.players[c.player_idx].pitch;
            pmgr.players[c.player_idx].yaw = yaw;
            pmgr.players[c.player_idx].pitch = pitch;
            finish_java_move(s, c, nx, ny, nz, on_ground, rotation_changed, w, pmgr);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_ROT {
        let yaw, pitch, on_ground, ok = java_packets::decode_move_rot(payload);
        if ok {
            pmgr.players[c.player_idx].yaw = yaw;
            pmgr.players[c.player_idx].pitch = pitch;
            if !pmgr.players[c.player_idx].on_ground && on_ground {
                let px = pmgr.players[c.player_idx].x;
                let py = pmgr.players[c.player_idx].y;
                let pz = pmgr.players[c.player_idx].z;
                let fdmg = player::update_movement_in_world(pmgr.players[c.player_idx], w, px, py, pz, on_ground);
                if fdmg > 0.0 {
                    let fall_blk = player::step_block_under_feet(w, px, py, pz);
                    sync_player_fall_damage(s, pmgr, c.player_idx, fdmg, fall_blk);
                }
            } else {
                pmgr.players[c.player_idx].on_ground = on_ground;
            }
            g_pw_pkt.clear();
            java_packets::encode_move_entity_rot(g_pw_pkt, pmgr.players[c.player_idx].entity_id, yaw, pitch, on_ground);
            java_packets::encode_rotate_head(g_pw_pkt, pmgr.players[c.player_idx].entity_id, yaw);
            broadcast_play_except(s, c.fd, g_pw_pkt);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_STATUS {
        let og, ok = java_packets::decode_move_status(payload);
        if ok {
            if !pmgr.players[c.player_idx].on_ground && og {
                let px = pmgr.players[c.player_idx].x;
                let py = pmgr.players[c.player_idx].y;
                let pz = pmgr.players[c.player_idx].z;
                let fdmg = player::update_movement_in_world(pmgr.players[c.player_idx], w, px, py, pz, og);
                if fdmg > 0.0 {
                    let fall_blk = player::step_block_under_feet(w, px, py, pz);
                    sync_player_fall_damage(s, pmgr, c.player_idx, fdmg, fall_blk);
                }
            } else {
                pmgr.players[c.player_idx].on_ground = og;
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_ABILITIES {
        if payload.len >= 1 {
            let flags = payload[0];
            let gm = pmgr.players[c.player_idx].gamemode;
            pmgr.players[c.player_idx].flying = (flags & ABILITY_FLAG_FLYING) != 0 && (gm == GM_CREATIVE || gm == GM_SPECTATOR);
            if pmgr.players[c.player_idx].flying {
                pmgr.players[c.player_idx].fall_distance = 0.0;
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_COMMAND {
        // Exact Java 26.3 ServerboundPlayerCommandPacket.Action ordinals:
        // 0=STOP_SLEEPING, 1=START_SPRINTING, 2=STOP_SPRINTING, 3=START_RIDING_JUMP, 4=STOP_RIDING_JUMP, 5=OPEN_INVENTORY, 6=START_FALL_FLYING
        let _, action, _, ok = java_packets::decode_player_command(payload);
        if ok {
            var changed = false;
            if action == PLAYER_CMD_START_SPRINTING && !pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = true;
                changed = true;
            } else if action == PLAYER_CMD_STOP_SPRINTING && pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = false;
                changed = true;
            }
            if changed {
                pmgr.players[c.player_idx].meta_dirty = true;
                g_pw_pkt.clear();
                java_packets::encode_player_metadata(g_pw_pkt, pmgr.players[c.player_idx]);
                broadcast_play_except(s, c.fd, g_pw_pkt);
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_INPUT {
        let flags, ok = java_packets::decode_player_input(payload);
        if ok {
            pmgr.players[c.player_idx].input_flags = flags;
            let sneaking = (flags & INPUT_FLAG_SNEAK) != 0;
            var changed = false;
            if pmgr.players[c.player_idx].sneaking != sneaking {
                pmgr.players[c.player_idx].sneaking = sneaking;
                changed = true;
            }
            if sneaking && pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = false;
                changed = true;
            } else if (flags & INPUT_FLAG_SPRINT) != 0 && (flags & INPUT_FLAG_FORWARD) != 0 && !sneaking && !pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = true;
                changed = true;
            } else if (flags & INPUT_FLAG_FORWARD) == 0 && pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = false;
                changed = true;
            }
            if changed {
                pmgr.players[c.player_idx].meta_dirty = true;
                g_pw_pkt.clear();
                java_packets::encode_player_metadata(g_pw_pkt, pmgr.players[c.player_idx]);
                broadcast_play_except(s, c.fd, g_pw_pkt);
            }
            // Fall through to handle_play_actions for vehicle dismount / steering input
            if pmgr.players[c.player_idx].riding_entity_id > 0 {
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
    } else if pid == SB_PLAY_CLIENT_TICK_END || pid == SB_PLAY_PLAYER_LOADED {
        // SB 13 (0x0D): minecraft:client_tick_end, SB 44 (0x2C): minecraft:player_loaded
    } else if pid == java_packets::SB_PLAY_CLIENT_INFO {
        let _, n1, ok1 = codec::read_string(payload, 0, 32);
        if ok1 && n1 < payload.len {
            let vd = payload[n1] as i32;
            if vd > 0 { c.client_view_dist = vd; }
            let _, n2, ok2 = codec::read_i32(payload, n1 + 1);
            if ok2 {
                let sp_off = n1 + 1 + n2 + 1;
                if sp_off < payload.len {
                    let skin_parts = payload[sp_off];
                    var main_hand = pmgr.players[c.player_idx].main_hand;
                    let mh, _, ok_mh = codec::read_i32(payload, sp_off + 1);
                    if ok_mh {
                        main_hand = if mh == 0 { 0 } else { 1 };
                    }
                    let meta_changed = pmgr.players[c.player_idx].skin_parts != skin_parts
                        || pmgr.players[c.player_idx].main_hand != main_hand;
                    pmgr.players[c.player_idx].skin_parts = skin_parts;
                    pmgr.players[c.player_idx].main_hand = main_hand;
                    if meta_changed {
                        pmgr.players[c.player_idx].meta_dirty = true;
                        var mp: u8[>..] = [];
                        java_packets::encode_player_metadata(mp, pmgr.players[c.player_idx]);
                        broadcast_play(s, mp);
                    }
                }
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_ACTION {
        let act_st, abx, aby, abz, _, _, act_ok = java_packets::decode_player_action(payload);
        var prev_blk: u16 = blocks::AIR;
        if act_ok && (act_st == PLAYER_ACTION_START_DESTROY || act_st == PLAYER_ACTION_STOP_DESTROY) {
            prev_blk = world::get_block(w, abx, aby, abz);
        }
        handle_play_player_action(s, c, payload, w, pmgr, drop_store, containers);
        if act_ok && !blocks::is_air_like(prev_blk) && world::get_block(w, abx, aby, abz) == blocks::AIR {
            var bname: u8[>..] = [];
            blocks::append_name(prev_blk, bname);
            if bname == "minecraft:stone" {
                let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, "cobblestone");
            } else if bname == "minecraft:deepslate" {
                let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, "cobbled_deepslate");
            } else if bname == "minecraft:diamond_ore" || bname == "minecraft:deepslate_diamond_ore" {
                let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, "diamond");
            } else {
                let _ = command::trigger_inventory_changed(command::g_advancements, pmgr.players[c.player_idx].username, bname);
            }
        }
    } else if pid == java_packets::SB_PLAY_USE_ITEM_ON {
        let hand, bx, by, bz, face, cy, seq, ok = java_packets::decode_use_item_on_full(payload);
        if ok {
            let slot = pmgr.players[c.player_idx].selected_slot as i64;
            let empty_hand = slot < 0
                || slot >= player::HOTBAR_SIZE
                || item::is_empty(pmgr.players[c.player_idx].inventory[slot]);
            let in_reach = hand == 0 && within_block_interact_reach(pmgr.players[c.player_idx], bx, by, bz);
            let prev_next_wid = c.next_window_id;
            let prev_swing = pmgr.players[c.player_idx].pending_swing;
            let target_blk = if in_reach { world::get_block(w, bx, by, bz) } else { blocks::AIR };
            if in_reach && empty_hand {
                pmgr.players[c.player_idx].pending_swing = false;
            }
            handle_play_use_item_on_inner(s, c, hand, bx, by, bz, face, cy, w, pmgr, drop_store, mobs, containers);
            if in_reach && empty_hand {
                let interacted = c.next_window_id != prev_next_wid
                    || pmgr.players[c.player_idx].pending_swing
                    || player::is_bed_block(target_blk);
                if prev_swing {
                    pmgr.players[c.player_idx].pending_swing = true;
                }
                if !interacted {
                    send_use_item_on_resync(c, w, bx, by, bz, face);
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
