// Java Edition Play-state movement, block interaction, and world-action dispatcher.
namespace java_proto;

import math;
import binary;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.container;
import gameplay.anticheat;
import world.world;
import world.weather;
import world.redstone;
import entity.player;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.play_world_break;
import protocol.java.play_world_place;

fn validate_java_move(
    c:         JavaConn&,
    nx:        f64,
    ny:        f64,
    nz:        f64,
    yaw:       f32,
    pitch:     f32,
    on_ground: bool,
    w:         world::World&,
    pmgr:      player::Manager&,
) -> bool {
    let now_ns = clock_ns();
    var just_acked_tp = false;
    if pmgr.players[c.player_idx].tp_pending {
        let tdx = nx - pmgr.players[c.player_idx].tp_x;
        let tdy = ny - pmgr.players[c.player_idx].tp_y;
        let tdz = nz - pmgr.players[c.player_idx].tp_z;
        let near_tp = (tdx * tdx + tdy * tdy + tdz * tdz) <= 4.0;
        let ac_ex_tp = pmgr.players[c.player_idx].gamemode == 1 || pmgr.players[c.player_idx].gamemode == 3 || pmgr.players[c.player_idx].ac_profile.exempt;
        if near_tp || ac_ex_tp {
            pmgr.players[c.player_idx].tp_pending = false;
            pmgr.players[c.player_idx].last_move_ns = now_ns;
            just_acked_tp = true;
        } else if now_ns < pmgr.players[c.player_idx].tp_grace_until_ns {
            return false;
        } else {
            pmgr.players[c.player_idx].tp_pending = false;
        }
    }
    let p0 = pmgr.players[c.player_idx];
    var move_dt: f64 = 0.05;
    if p0.last_move_ns > 0 && now_ns > p0.last_move_ns {
        let real_dt = ((now_ns - p0.last_move_ns) as f64) / 1000000000.0;
        if real_dt > move_dt { move_dt = real_dt; }
    }
    let ac_exempt = p0.gamemode == 1 || p0.gamemode == 3 || p0.ac_profile.exempt;
    let ac_mult = player::movement_anticheat_mult(pmgr.players[c.player_idx], w);
    if !just_acked_tp && !anticheat::check_player_move_dt(p0.username, p0.x, p0.y, p0.z, nx, ny, nz, yaw, pitch, p0.sprinting, p0.on_ground && on_ground, ac_exempt, move_dt, ac_mult) {
        player::mark_server_teleport(pmgr.players[c.player_idx], p0.x, p0.y, p0.z, 600000000);
        var sb: u8[>..] = [];
        java_packets::encode_sync_player_pos(sb, p0.x, p0.y, p0.z, p0.yaw, p0.pitch, 999);
        send_conn(c, sb);
        return false;
    }
    pmgr.players[c.player_idx].last_move_ns = now_ns;
    return true;
}

fn finish_java_move(
    s:         Server&,
    c:         JavaConn&,
    nx:        f64,
    ny:        f64,
    nz:        f64,
    on_ground: bool,
    with_head: bool,
    w:         world::World&,
    pmgr:      player::Manager&,
) {
    let fdmg = player::update_movement_in_world(pmgr.players[c.player_idx], w, nx, ny, nz, on_ground);
    if fdmg > 0.0 {
        var hpkt: u8[>..] = [];
        let p = pmgr.players[c.player_idx];
        java_packets::encode_set_health(hpkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
        send_conn(c, hpkt);
        var hurt: u8[>..] = [];
        java_packets::encode_hurt_animation(hurt, p.entity_id, 0.0);
        let fall_snd: const u8[:] = if fdmg > 4.0 { "minecraft:entity.player.big_fall" } else { "minecraft:entity.player.small_fall" };
        java_packets::encode_sound(hurt, fall_snd, 7, p.x, p.y, p.z, 1.0, 1.0, 0);
        broadcast_play(s, hurt);
    }
    let ncx = world::floor_div16(floor(nx) as i32);
    let ncz = world::floor_div16(floor(nz) as i32);
    if ncx != c.last_cx || ncz != c.last_cz {
        c.last_cx = ncx;
        c.last_cz = ncz;
        update_chunk_window(s, c, ncx, ncz);
        pump_chunk_queue(c, w, 4);
    }
    var mv: u8[>..] = [];
    let p_end = pmgr.players[c.player_idx];
    java_packets::encode_entity_position_sync(mv, p_end.entity_id, nx, ny, nz, p_end.yaw, p_end.pitch, on_ground);
    if with_head {
        java_packets::encode_rotate_head(mv, p_end.entity_id, p_end.yaw);
    }
    broadcast_play_except(s, c.fd, mv);
}

fn handle_play_use_item_on(
    s:          Server&,
    c:          JavaConn&,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    let _, bx, by, bz, face, cy, seq, ok = java_packets::decode_use_item_on_full(payload);
    if !ok { return; }
    var ack: u8[>..] = [];
    java_packets::encode_block_changed_ack(ack, seq);
    send_conn(c, ack);
    if !within_block_interact_reach(pmgr.players[c.player_idx], bx, by, bz) {
        return;
    }
    let target_blk = world::get_block(w, bx, by, bz);
    let sneaking = pmgr.players[c.player_idx].sneaking;
    if !sneaking {
        var tname: u8[>..] = [];
        blocks::append_name(target_blk, tname);
        if target_blk == blocks::CRAFTING_TABLE || tname == "minecraft:crafting_table" {
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = 12; // Crafting 3x3
            for i in 9 { c.craft_grid[i] = item::empty_stack(); }
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, 12, "Crafting");
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        let is_shulker = tname.len >= 11 && tname[tname.len - 11..] == "shulker_box";
        if target_blk == blocks::CHEST || tname == "minecraft:chest" || tname == "minecraft:trapped_chest" || tname == "minecraft:barrel" || tname == "minecraft:ender_chest" || is_shulker {
            let wtype: i32 = if is_shulker { 20 } else { 2 };
            let title: const u8[:] = if tname == "minecraft:barrel" {
                "Barrel"
            } else if tname == "minecraft:ender_chest" {
                "Ender Chest"
            } else if is_shulker {
                "Shulker Box"
            } else {
                "Chest"
            };
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = wtype;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            let cidx = container::ensure_chest(containers, bx, by, bz);
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, wtype, title);
            encode_chest_content(open_pkt, wid, c.state_id, containers.chests[cidx], pmgr.players[c.player_idx], c.cursor);
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if target_blk == blocks::FURNACE || target_blk == blocks::FURNACE_LIT || tname == "minecraft:furnace" || tname == "minecraft:blast_furnace" || tname == "minecraft:smoker" {
            let wtype: i32 = if tname == "minecraft:blast_furnace" {
                10
            } else if tname == "minecraft:smoker" {
                22
            } else {
                14
            };
            let title: const u8[:] = if wtype == 10 {
                "Blast Furnace"
            } else if wtype == 22 {
                "Smoker"
            } else {
                "Furnace"
            };
            let fkind = if wtype == 10 {
                container::FurnaceKind.BlastFurnace
            } else if wtype == 22 {
                container::FurnaceKind.Smoker
            } else {
                container::FurnaceKind.Regular
            };
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = wtype;
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            let fidx = container::ensure_furnace_kind(containers, bx, by, bz, fkind);
            let f = containers.furnaces[fidx];
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, wtype, title);
            encode_furnace_content(open_pkt, wid, c.state_id, containers.furnaces[fidx], pmgr.players[c.player_idx], c.cursor);
            java_packets::encode_set_container_data(open_pkt, wid, 0, f.burn_ticks as i16);
            java_packets::encode_set_container_data(open_pkt, wid, 1, f.burn_max as i16);
            java_packets::encode_set_container_data(open_pkt, wid, 2, f.cook_ticks as i16);
            java_packets::encode_set_container_data(open_pkt, wid, 3, container::cook_time_for(f.kind) as i16);
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if tname == "minecraft:enchanting_table" {
            let wid = next_container_window_id(c);
            c.open_window_id = wid;
            c.open_window_type = 13; // Enchanting Table
            c.open_bx = bx;
            c.open_by = by;
            c.open_bz = bz;
            c.enchant_slots[0] = item::empty_stack();
            c.enchant_slots[1] = item::empty_stack();
            // Count bookshelves in vanilla 5x5x2 ring (distance 2 horizontally, dy 0..1)
            var shelves: i32 = 0;
            var dz:      i32 = -2;
            while dz <= 2 {
                var dx: i32 = -2;
                while dx <= 2 {
                    if dx == -2 || dx == 2 || dz == -2 || dz == 2 {
                        for dy in 2 {
                            var sname: u8[>..] = [];
                            blocks::append_name(world::get_block(w, bx + dx, by + dy as i32, bz + dz), sname);
                            if sname == "minecraft:bookshelf" { shelves++; }
                        }
                    }
                    dx++;
                }
                dz++;
            }
            c.enchant_bookshelves = if shelves > 15 { 15 } else { shelves };
            var open_pkt: u8[>..] = [];
            java_packets::encode_open_screen(open_pkt, wid, 13, "Enchant");
            send_conn(c, open_pkt);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if player::is_bed_block(target_blk) {
            let tod = w.daytime % world::DAY_LENGTH_TICKS;
            let is_night = (tod >= 12541 && tod <= 23458) || w.weather_state.phase == weather::Phase.Thunder;
            let _ = player::start_sleep(pmgr.players[c.player_idx], bx, by, bz, target_blk, is_night);
            var sp_msg: u8[>..] = [];
            java_packets::encode_system_chat(sp_msg, "Respawn point set", false);
            send_conn(c, sp_msg);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
        if redstone::interact_block(w, bx, by, bz) {
            let new_st = world::get_block(w, bx, by, bz);
            broadcast_block_update(s, bx, by, bz, new_st);
            var new_name: u8[>..] = [];
            blocks::append_name(new_st, new_name);
            if is_java_door_name(new_name) {
                var new_canon: u8[>..] = [];
                blocks::append_canonical_state(new_st, new_canon);
                let other_y = if java_has_sub(new_canon, "half=lower") { by + 1 } else { by - 1 };
                if other_y >= -64 && other_y <= 319 {
                    broadcast_block_update(s, bx, other_y, bz, world::get_block(w, bx, other_y, bz));
                }
            }
            trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
            send_use_item_on_resync(c, w, bx, by, bz, face);
            return;
        }
    }
    let slot = pmgr.players[c.player_idx].selected_slot as i64;
    if try_use_java_bucket(s, c, slot, true, bx, by, bz, face, w, pmgr, drop_store) {
        send_use_item_on_resync(c, w, bx, by, bz, face);
        return;
    }
    place_java_block(s, c, slot, bx, by, bz, face, cy, target_blk, w, pmgr);
    send_use_item_on_resync(c, w, bx, by, bz, face);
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
    if pid == 0x00 {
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
            pmgr.players[c.player_idx].yaw = yaw;
            pmgr.players[c.player_idx].pitch = pitch;
            finish_java_move(s, c, nx, ny, nz, on_ground, true, w, pmgr);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_ROT {
        let yaw, pitch, on_ground, ok = java_packets::decode_move_rot(payload);
        if ok {
            pmgr.players[c.player_idx].yaw = yaw;
            pmgr.players[c.player_idx].pitch = pitch;
            pmgr.players[c.player_idx].on_ground = on_ground;
            var rot: u8[>..] = [];
            java_packets::encode_move_entity_rot(rot, pmgr.players[c.player_idx].entity_id, yaw, pitch, on_ground);
            java_packets::encode_rotate_head(rot, pmgr.players[c.player_idx].entity_id, yaw);
            broadcast_play_except(s, c.fd, rot);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_STATUS {
        let og, ok = java_packets::decode_move_status(payload);
        if ok {
            pmgr.players[c.player_idx].on_ground = og;
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_COMMAND {
        // Exact Java 26.3 ServerboundPlayerCommandPacket.Action ordinals:
        // 0=STOP_SLEEPING, 1=START_SPRINTING, 2=STOP_SPRINTING, 3=START_RIDING_JUMP, 4=STOP_RIDING_JUMP, 5=OPEN_INVENTORY, 6=START_FALL_FLYING
        let _, action, _, ok = java_packets::decode_player_command(payload);
        if ok {
            var changed = false;
            if action == 1 && !pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = true;
                changed = true;
            } else if action == 2 && pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = false;
                changed = true;
            }
            if changed {
                pmgr.players[c.player_idx].meta_dirty = true;
                var mp: u8[>..] = [];
                java_packets::encode_player_metadata(mp, pmgr.players[c.player_idx]);
                broadcast_play_except(s, c.fd, mp);
            }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_INPUT {
        let flags, ok = java_packets::decode_player_input(payload);
        if ok {
            let sneaking = (flags & 0x20) != 0;
            var changed = false;
            if pmgr.players[c.player_idx].sneaking != sneaking {
                pmgr.players[c.player_idx].sneaking = sneaking;
                changed = true;
            }
            if sneaking && pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = false;
                changed = true;
            } else if (flags & 0x40) != 0 && (flags & 0x01) != 0 && !sneaking && !pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = true;
                changed = true;
            } else if (flags & 0x01) == 0 && pmgr.players[c.player_idx].sprinting {
                pmgr.players[c.player_idx].sprinting = false;
                changed = true;
            }
            if changed {
                pmgr.players[c.player_idx].meta_dirty = true;
                var mp: u8[>..] = [];
                java_packets::encode_player_metadata(mp, pmgr.players[c.player_idx]);
                broadcast_play_except(s, c.fd, mp);
            }
        }
    } else if pid == java_packets::SB_PLAY_CLIENT_INFO {
        let _, n1, ok1 = codec::read_string(payload, 0, 32);
        if ok1 && n1 < payload.len {
            let vd = payload[n1] as i32;
            if vd > 0 { c.client_view_dist = vd; }
        }
    } else if pid == java_packets::SB_PLAY_PLAYER_ACTION {
        handle_play_player_action(s, c, payload, w, pmgr, drop_store, containers);
    } else if pid == java_packets::SB_PLAY_USE_ITEM_ON {
        handle_play_use_item_on(s, c, payload, w, pmgr, drop_store, containers);
    } else {
        return false;
    }
    return true;
}
