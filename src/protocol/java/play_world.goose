// Java Edition Play-state movement, digging, block placement, and block-use handlers.
namespace java_proto;

import std;
import os;
import math;
import binary;
import core.net;
import core.version;
import core.config;
import core.logging;
import core.auth;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.experience;
import gameplay.loot;
import entity.drops;
import gameplay.permission;
import command.command;
import gameplay.crafting;
import gameplay.container;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.crack;
import world.hunger;
import world.weather;
import world.redstone;
import world.fluid;
import entity.player;
import entity.mob;
import entity.combat_sim;
import protocol.codec;
import protocol.java_packets;
import protocol.java_registries;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;

fn within_block_interact_reach(p: player::Player&, bx: i32, by: i32, bz: i32) -> bool {
    let eye_off = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    let dx = (bx + 0.5) - p.x;
    let dy = (by + 0.5) - (p.y + eye_off);
    let dz = (bz + 0.5) - p.z;
    return dx * dx + dy * dy + dz * dz <= 36.0;
}

fn next_container_window_id(c: JavaConn&) -> i32 {
    var wid = c.next_window_id;
    if wid < 1 || wid > 100 {
        wid = 1;
    }
    c.next_window_id = if wid >= 100 { 1 } else { wid + 1 };
    return wid;
}

fn send_use_item_on_resync(c: JavaConn&, w: world::World&, bx: i32, by: i32, bz: i32, face: i32) {
    var ax = bx;
    var ay = by;
    var az = bz;
    if face == 0 { ay--; }
    else if face == 1 { ay++; }
    else if face == 2 { az--; }
    else if face == 3 { az++; }
    else if face == 4 { ax--; }
    else if face == 5 { ax++; }
    var resync: u8[>..] = [];
    java_packets::encode_block_update(resync, bx, by, bz, world::get_block(w, bx, by, bz));
    if ax != bx || ay != by || az != bz {
        java_packets::encode_block_update(resync, ax, ay, az, world::get_block(w, ax, ay, az));
    }
    send_conn(c, resync);
}

fn encode_chest_content(
    out:      u8[>..]&,
    win_id:   i32,
    state_id: i32,
    ch:       container::ChestData&,
    p:        player::Player&,
    carried:  item::ItemStack,
) {
    var body: u8[>..] = [];
    codec::write_i32(body, win_id);
    codec::write_i32(body, state_id);
    codec::write_i32(body, 63); // 27 chest + 27 main inventory + 9 hotbar
    for i in 27 { java_packets::write_slot_stack(body, ch.slots[i]); }
    for i in 27 { java_packets::write_slot_stack(body, p.inventory[9 + i]); }
    for i in 9 { java_packets::write_slot_stack(body, p.inventory[i]); }
    java_packets::write_slot_stack(body, carried);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, body);
}

fn encode_furnace_content(
    out:      u8[>..]&,
    win_id:   i32,
    state_id: i32,
    f:        container::FurnaceData&,
    p:        player::Player&,
    carried:  item::ItemStack,
) {
    var body: u8[>..] = [];
    codec::write_i32(body, win_id);
    codec::write_i32(body, state_id);
    codec::write_i32(body, 39); // 3 furnace (input, fuel, output) + 27 main inventory + 9 hotbar
    java_packets::write_slot_stack(body, f.input);
    java_packets::write_slot_stack(body, f.fuel);
    java_packets::write_slot_stack(body, f.output);
    for i in 27 { java_packets::write_slot_stack(body, p.inventory[9 + i]); }
    for i in 9 { java_packets::write_slot_stack(body, p.inventory[i]); }
    java_packets::write_slot_stack(body, carried);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_CONTENT, body);
}

fn java_offset_by_face(bx: i32, by: i32, bz: i32, face: i32) -> i32, i32, i32 {
    if face == 0 { return bx, by - 1, bz; }
    if face == 1 { return bx, by + 1, bz; }
    if face == 2 { return bx, by, bz - 1; }
    if face == 3 { return bx, by, bz + 1; }
    if face == 4 { return bx - 1, by, bz; }
    if face == 5 { return bx + 1, by, bz; }
    return bx, by, bz;
}

fn try_use_java_bucket(
    s:          Server&,
    c:          JavaConn&,
    slot:       i64,
    has_block:  bool,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) -> bool {
    if slot < 0 || slot >= 9 { return false; }
    let held = pmgr.players[c.player_idx].inventory[slot];
    if item::is_empty(held) { return false; }
    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);

    let is_water_b = iname == "minecraft:water_bucket";
    let is_lava_b = iname == "minecraft:lava_bucket";
    let is_empty_b = iname == "minecraft:bucket";
    if !is_water_b && !is_lava_b && !is_empty_b { return false; }

    if is_water_b || is_lava_b {
        if !has_block { return false; }
        let target_blk = world::get_block(w, bx, by, bz);
        var px = bx;
        var py = by;
        var pz = bz;
        if !blocks::is_replaceable(target_blk) {
            let ox, oy, oz = java_offset_by_face(bx, by, bz, face);
            px = ox;
            py = oy;
            pz = oz;
        }
        let existing = world::get_block(w, px, py, pz);
        if !blocks::is_replaceable(existing) && !blocks::is_air_like(existing) {
            var rb: u8[>..] = [];
            java_packets::encode_block_update(rb, px, py, pz, existing);
            send_conn(c, rb);
            return true;
        }
        let place_blk = if is_lava_b { blocks::LAVA } else { blocks::WATER };
        let reach_ok = anticheat::check_player_block_reach(
            pmgr.players[c.player_idx].x,
            pmgr.players[c.player_idx].y,
            pmgr.players[c.player_idx].z,
            px,
            py,
            pz,
            pmgr.players[c.player_idx].gamemode == 1,
            pmgr.players[c.player_idx].ac_profile,
        );
        if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, place_blk) {
            var rb: u8[>..] = [];
            java_packets::encode_block_update(rb, px, py, pz, existing);
            send_conn(c, rb);
            return true;
        }
        world::set_block(w, px, py, pz, place_blk);
        broadcast_block_update(s, px, py, pz, place_blk);
        var snd: u8[>..] = [];
        let sname: const u8[:] = if is_lava_b { "minecraft:item.bucket.empty_lava" } else { "minecraft:item.bucket.empty" };
        java_packets::encode_sound(snd, sname, 4, px + 0.5, py + 0.5, pz + 0.5, 1.0, 1.0, 0);
        broadcast_play(s, snd);
        if pmgr.players[c.player_idx].gamemode != 1 {
            let empty_id = item::id_by_name("minecraft:bucket");
            pmgr.players[c.player_idx].inventory[slot] = item::ItemStack { item_id: empty_id, count: 1 };
            sync_hotbar(c, pmgr.players[c.player_idx]);
        }
        return true;
    }

    let p = pmgr.players[c.player_idx];
    let eye_off = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    var fx, fy, fz, fblk, found = fluid::raycast_source(w, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if !found && has_block {
        let cb = world::get_block(w, bx, by, bz);
        if cb == blocks::WATER || cb == blocks::LAVA {
            fx = bx; fy = by; fz = bz; fblk = cb; found = true;
        } else {
            let ox, oy, oz = java_offset_by_face(bx, by, bz, face);
            let ab = world::get_block(w, ox, oy, oz);
            if ab == blocks::WATER || ab == blocks::LAVA {
                fx = ox; fy = oy; fz = oz; fblk = ab; found = true;
            }
        }
    }
    if !found { return false; }
    let reach_ok = anticheat::check_player_block_reach(
        p.x, p.y, p.z, fx, fy, fz, p.gamemode == 1, pmgr.players[c.player_idx].ac_profile,
    );
    if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockBreak, p.username, fx, fy, fz, fblk) {
        var rb: u8[>..] = [];
        java_packets::encode_block_update(rb, fx, fy, fz, fblk);
        send_conn(c, rb);
        return true;
    }
    world::set_block(w, fx, fy, fz, blocks::AIR);
    broadcast_block_update(s, fx, fy, fz, blocks::AIR);
    var fsnd: u8[>..] = [];
    let fsname: const u8[:] = if fblk == blocks::LAVA { "minecraft:item.bucket.fill_lava" } else { "minecraft:item.bucket.fill" };
    java_packets::encode_sound(fsnd, fsname, 4, fx + 0.5, fy + 0.5, fz + 0.5, 1.0, 1.0, 0);
    broadcast_play(s, fsnd);
    if pmgr.players[c.player_idx].gamemode != 1 {
        let filled_id = item::id_by_name(if fblk == blocks::LAVA { "minecraft:lava_bucket" } else { "minecraft:water_bucket" });
        if pmgr.players[c.player_idx].inventory[slot].count <= 1 {
            pmgr.players[c.player_idx].inventory[slot] = item::ItemStack { item_id: filled_id, count: 1 };
        } else {
            pmgr.players[c.player_idx].inventory[slot].count--;
            let filled_st = item::ItemStack { item_id: filled_id, count: 1 };
            if !player::give_item(pmgr.players[c.player_idx], filled_st) {
                let _ = drops::spawn(drop_store, p.x, p.y + 0.5, p.z, filled_st);
            }
        }
        sync_hotbar(c, pmgr.players[c.player_idx]);
    }
    return true;
}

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
            java_packets::encode_entity_position_sync(mv, pmgr.players[c.player_idx].entity_id, nx, ny, nz, pmgr.players[c.player_idx].yaw, pmgr.players[c.player_idx].pitch, on_ground);
            broadcast_play_except(s, c.fd, mv);
        }
    } else if pid == java_packets::SB_PLAY_MOVE_POS_ROT {
        let nx, ny, nz, yaw, pitch, on_ground, ok = java_packets::decode_move_pos_rot(payload);
        if ok {
            if !validate_java_move(c, nx, ny, nz, yaw, pitch, on_ground, w, pmgr) {
                return true;
            }
            pmgr.players[c.player_idx].yaw = yaw;
            pmgr.players[c.player_idx].pitch = pitch;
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
            java_packets::encode_entity_position_sync(mv, pmgr.players[c.player_idx].entity_id, nx, ny, nz, yaw, pitch, on_ground);
            java_packets::encode_rotate_head(mv, pmgr.players[c.player_idx].entity_id, yaw);
            broadcast_play_except(s, c.fd, mv);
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
        let status, bx, by, bz, _, seq, ok = java_packets::decode_player_action(payload);
        if ok {
            // Exact 26.3 ordinals: 0=START_DESTROY, 1=CHANGE_DESTROY_DIR, 2=ABORT_DESTROY, 3=STOP_DESTROY,
            // 4=DROP_ALL, 5=DROP_ITEM, 6=RELEASE_USE, 7=SWAP_OFFHAND, 8=STAB
            if status >= 0 && status <= 3 {
                var ack: u8[>..] = [];
                java_packets::encode_block_changed_ack(ack, seq);
                send_conn(c, ack);
            }
            let cur_blk = world::get_block(w, bx, by, bz);
            let instant_zero = !blocks::is_air_like(cur_blk) && blocks::hardness(cur_blk) == 0.0;
            if status == 3 || (status == 0 && (pmgr.players[c.player_idx].gamemode == 1 || instant_zero)) {
                if !blocks::is_air_like(cur_blk) && (pmgr.players[c.player_idx].gamemode == 1 || cur_blk != blocks::BEDROCK) {
                    let reach_ok = anticheat::check_player_block_reach(
                        pmgr.players[c.player_idx].x,
                        pmgr.players[c.player_idx].y,
                        pmgr.players[c.player_idx].z,
                        bx,
                        by,
                        bz,
                        pmgr.players[c.player_idx].gamemode == 1,
                        pmgr.players[c.player_idx].ac_profile,
                    );
                    if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockBreak, pmgr.players[c.player_idx].username, bx, by, bz, cur_blk) {
                        var rb: u8[>..] = [];
                        java_packets::encode_block_update(rb, bx, by, bz, cur_blk);
                        send_conn(c, rb);
                        return true;
                    }
                    world::set_block(w, bx, by, bz, blocks::AIR);
                    broadcast_block_update(s, bx, by, bz, blocks::AIR);
                    if s.pending_effects.len < 32 {
                        s.pending_effects.push(JavaEffectRelay { kind: 1, entity_id: c.entity_id, x: bx, y: by, z: bz, data: 10 });
                    }
                    if s.pending_effects.len < 32 {
                        s.pending_effects.push(JavaEffectRelay { kind: 2, entity_id: c.entity_id, x: bx, y: by, z: bz, data: cur_blk });
                    }
                    // Clear paired upper/lower half of 2-block-tall plants (matches Bedrock break_block_bedrock).
                    if blocks::is_double_plant(cur_blk) {
                        var cur_name: u8[>..] = [];
                        blocks::append_name(cur_blk, cur_name);
                        let dys: i32[2] = [1, -1];
                        for di in 2 {
                            let oy = by + dys[di];
                            if oy < -64 || oy > 319 { continue; }
                            let ob = world::get_block(w, bx, oy, bz);
                            if ob == blocks::AIR { continue; }
                            var oname: u8[>..] = [];
                            blocks::append_name(ob, oname);
                            if oname == cur_name {
                                world::set_block(w, bx, oy, bz, blocks::AIR);
                                broadcast_block_update(s, bx, oy, bz, blocks::AIR);
                                if s.pending_effects.len < 32 {
                                    s.pending_effects.push(JavaEffectRelay { kind: 2, entity_id: c.entity_id, x: bx, y: oy, z: bz, data: ob });
                                }
                            }
                        }
                    }
                    var popped_list: crack::PoppedBlock[>..] = [];
                    let _ = crack::cascade_support_break_collect(w, bx, by, bz, popped_list);
                    for pb in popped_list {
                        broadcast_block_update(s, pb.x, pb.y, pb.z, blocks::AIR);
                        if pb.drop_loot {
                            let pld = loot::eval_block_loot(pb.old_state, false, 0, w.rng_state);
                            if !item::is_empty(pld.stack) {
                                let _ = drops::spawn(drop_store, pb.x + 0.5, pb.y + 0.5, pb.z + 0.5, pld.stack);
                            }
                        }
                    }
                    if redstone::is_redstone_block(cur_blk) {
                        trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
                    }
                    if cur_blk == blocks::CHEST {
                        let cidx = container::find_chest(containers, bx, by, bz);
                        if cidx >= 0 {
                            for si in 27 {
                                let st = containers.chests[cidx].slots[si];
                                if !item::is_empty(st) {
                                    let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, st);
                                }
                            }
                            let _ = container::remove_chest(containers, bx, by, bz);
                        }
                    } else if cur_blk == blocks::FURNACE || cur_blk == blocks::FURNACE_LIT {
                        let fidx = container::find_furnace(containers, bx, by, bz);
                        if fidx >= 0 {
                            if !item::is_empty(containers.furnaces[fidx].input) {
                                let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].input);
                            }
                            if !item::is_empty(containers.furnaces[fidx].fuel) {
                                let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].fuel);
                            }
                            if !item::is_empty(containers.furnaces[fidx].output) {
                                let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].output);
                            }
                            let _ = container::remove_furnace(containers, bx, by, bz);
                        }
                    }
                    if pmgr.players[c.player_idx].gamemode != 1 {
                        hunger::exhaust_break_block(pmgr.players[c.player_idx].hunger_state);
                        let held = pmgr.players[c.player_idx].inventory[pmgr.players[c.player_idx].selected_slot];
                        var tk = blocks::ToolKind.None;
                        var tier: u8 = 0;
                        var with_shears = false;
                        if !item::is_empty(held) {
                            let ip = item::props(held.item_id);
                            tk = ip.tool_kind;
                            tier = ip.tool_tier;
                            with_shears = match tk { Shears => true, _ => false };
                        }
                        if blocks::can_harvest(cur_blk, tk, tier) {
                            var out_drops: item::ItemStack[>..] = [];
                            let xp = loot::eval_block_loot_with_tool(cur_blk, with_shears, false, 0, w.rng_state, out_drops);
                            for ds in out_drops {
                                if !item::is_empty(ds) {
                                    let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, ds);
                                }
                            }
                            if xp > 0 {
                                pmgr.players[c.player_idx].xp_state = experience::add_points(pmgr.players[c.player_idx].xp_state, xp);
                                let xs = pmgr.players[c.player_idx].xp_state;
                                var xpkt: u8[>..] = [];
                                java_packets::encode_set_experience(xpkt, xs.progress, xs.level, xs.total_xp);
                                send_conn(c, xpkt);
                            }
                        }
                    }
                }
            } else if status == 4 || status == 5 {
                // 4 = DROP_ALL_ITEMS (Ctrl+Q), 5 = DROP_ITEM (Q)
                let slot = pmgr.players[c.player_idx].selected_slot as i64;
                let held = pmgr.players[c.player_idx].inventory[slot];
                if !item::is_empty(held) {
                    let drop_cnt: u8 = if status == 4 { held.count } else { 1 };
                    let dstack = item::ItemStack { item_id: held.item_id, count: drop_cnt, durability: held.durability };
                    let p = pmgr.players[c.player_idx];
                    let _ = drops::spawn_from_player(
                        drop_store,
                        p.x,
                        p.y + 1.32,
                        p.z,
                        p.pitch,
                        p.yaw,
                        dstack,
                    );
                    if drop_cnt >= held.count {
                        pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
                    } else {
                        pmgr.players[c.player_idx].inventory[slot].count -= drop_cnt;
                    }
                    sync_hotbar(c, pmgr.players[c.player_idx]);
                }
            } else if status == 7 {
                // 7 = SWAP_ITEM_WITH_OFFHAND (F)
                let slot = pmgr.players[c.player_idx].selected_slot as i64;
                let tmp = pmgr.players[c.player_idx].inventory[slot];
                pmgr.players[c.player_idx].inventory[slot] = pmgr.players[c.player_idx].inventory[40];
                pmgr.players[c.player_idx].inventory[40] = tmp;
                sync_hotbar(c, pmgr.players[c.player_idx]);
                var eq: u8[>..] = [];
                java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot]);
                java_packets::encode_set_equipment(eq, pmgr.players[c.player_idx].entity_id, 1, pmgr.players[c.player_idx].inventory[40]);
                broadcast_play_except(s, c.fd, eq);
            } else if status == 8 {
                // 8 = STAB
                pmgr.players[c.player_idx].pending_swing = true;
                var anim: u8[>..] = [];
                java_packets::encode_entity_animation(anim, pmgr.players[c.player_idx].entity_id, 0);
                broadcast_play_except(s, c.fd, anim);
            }
        }
    } else if pid == java_packets::SB_PLAY_USE_ITEM_ON {
        let _, bx, by, bz, face, cy, seq, ok = java_packets::decode_use_item_on_full(payload);
        if ok {
            var ack: u8[>..] = [];
            java_packets::encode_block_changed_ack(ack, seq);
            send_conn(c, ack);
            if !within_block_interact_reach(pmgr.players[c.player_idx], bx, by, bz) {
                return true;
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
                    return true;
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
                    return true;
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
                    return true;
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
                    return true;
                }
                if player::is_bed_block(target_blk) {
                    let tod = w.daytime % world::DAY_LENGTH_TICKS;
                    let is_night = (tod >= 12541 && tod <= 23458) || w.weather_state.phase == weather::Phase.Thunder;
                    let _ = player::start_sleep(pmgr.players[c.player_idx], bx, by, bz, target_blk, is_night);
                    var sp_msg: u8[>..] = [];
                    java_packets::encode_system_chat(sp_msg, "Respawn point set", false);
                    send_conn(c, sp_msg);
                    send_use_item_on_resync(c, w, bx, by, bz, face);
                    return true;
                }
                if redstone::interact_block(w, bx, by, bz) {
                    let new_st = world::get_block(w, bx, by, bz);
                    broadcast_block_update(s, bx, by, bz, new_st);
                    trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
                    send_use_item_on_resync(c, w, bx, by, bz, face);
                    return true;
                }
            }
            let slot = pmgr.players[c.player_idx].selected_slot as i64;
            if try_use_java_bucket(s, c, slot, true, bx, by, bz, face, w, pmgr, drop_store) {
                send_use_item_on_resync(c, w, bx, by, bz, face);
                return true;
            }
            let held = pmgr.players[c.player_idx].inventory[slot];
            let base_place = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
            if base_place != blocks::AIR {
                var bname: u8[>..] = [];
                blocks::append_name(base_place, bname);
                // 1. Try double-slab merge on clicked block first
                let merged = blocks::try_merge_double_slab(target_blk, bname, face, cy);
                if merged >= 0 {
                    if !player::can_place_block_at(pmgr, bx, by, bz, merged as u16) {
                        var rb_m: u8[>..] = [];
                        java_packets::encode_block_update(rb_m, bx, by, bz, target_blk);
                        send_conn(c, rb_m);
                        sync_hotbar(c, pmgr.players[c.player_idx]);
                        send_use_item_on_resync(c, w, bx, by, bz, face);
                        return true;
                    }
                    world::set_block(w, bx, by, bz, merged as u16);
                    broadcast_block_update(s, bx, by, bz, merged as u16);
                    if pmgr.players[c.player_idx].gamemode != 1 && pmgr.players[c.player_idx].inventory[slot].count > 0 {
                        pmgr.players[c.player_idx].inventory[slot].count--;
                        if pmgr.players[c.player_idx].inventory[slot].count == 0 {
                            pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
                        }
                        sync_hotbar(c, pmgr.players[c.player_idx]);
                    }
                    send_use_item_on_resync(c, w, bx, by, bz, face);
                    return true;
                }
                // 2. Resolve target cell (replace clicked block if replaceable, else offset by face)
                var px = bx;
                var py = by;
                var pz = bz;
                if !blocks::is_replaceable(target_blk) {
                    if face == 0 { py--; }
                    else if face == 1 { py++; }
                    else if face == 2 { pz--; }
                    else if face == 3 { pz++; }
                    else if face == 4 { px--; }
                    else if face == 5 { px++; }
                }
                let existing = world::get_block(w, px, py, pz);
                if blocks::is_replaceable(existing) {
                    let resolved = blocks::resolve_placement_state(
                        bname,
                        pmgr.players[c.player_idx].yaw,
                        pmgr.players[c.player_idx].pitch,
                        face,
                        0.5,
                        cy,
                        0.5,
                    );
                    let final_id = if resolved != blocks::AIR { resolved } else { base_place };
                    let place_reach_ok = anticheat::check_player_block_reach(
                        pmgr.players[c.player_idx].x,
                        pmgr.players[c.player_idx].y,
                        pmgr.players[c.player_idx].z,
                        px,
                        py,
                        pz,
                        pmgr.players[c.player_idx].gamemode == 1,
                        pmgr.players[c.player_idx].ac_profile,
                    );
                    if !place_reach_ok
                        || !player::can_place_block_at(pmgr, px, py, pz, final_id)
                        || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
                        var rb: u8[>..] = [];
                        java_packets::encode_block_update(rb, px, py, pz, existing);
                        send_conn(c, rb);
                        sync_hotbar(c, pmgr.players[c.player_idx]);
                        send_use_item_on_resync(c, w, bx, by, bz, face);
                        return true;
                    }
                    world::set_block(w, px, py, pz, final_id);
                    broadcast_block_update(s, px, py, pz, final_id);
                    if redstone::is_redstone_block(final_id) {
                        trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
                    }
                    if pmgr.players[c.player_idx].gamemode != 1 && pmgr.players[c.player_idx].inventory[slot].count > 0 {
                        pmgr.players[c.player_idx].inventory[slot].count--;
                        if pmgr.players[c.player_idx].inventory[slot].count == 0 {
                            pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
                        }
                        sync_hotbar(c, pmgr.players[c.player_idx]);
                    }
                } else {
                    // Rollback client prediction
                    var rb: u8[>..] = [];
                    java_packets::encode_block_update(rb, px, py, pz, existing);
                    send_conn(c, rb);
                }
            }
            send_use_item_on_resync(c, w, bx, by, bz, face);
        }
    } else {
        return false;
    }
    return true;
}
