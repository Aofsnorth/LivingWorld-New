// Bedrock Edition Protocol 2225 block placement, bucket usage, door toggling, and block interaction handlers.
namespace bedrock_proto;

import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.container;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.redstone;
import world.fluid;
import entity.player;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;

fn is_door_name(name: const u8[:]) -> bool {
    return name_ends_with(name, "_door") && !name_ends_with(name, "_trapdoor");
}

fn resolve_door_upper_state(lower_id: u16) -> u16 {
    var st: u8[>..] = [];
    blocks::append_canonical_state(lower_id, st);
    let needle: const u8[:] = "half=lower";
    let repl:   const u8[:] = "half=upper";
    if st.len < needle.len { return blocks::AIR; }
    var pos: i64 = -1;
    let limit = st.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if st[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched {
            pos = i;
            break;
        }
    }
    if pos < 0 { return blocks::AIR; }
    var upper_st: u8[>..] = [];
    for i in pos { upper_st.push(st[i]); }
    for b in repl { upper_st.push(b); }
    var k = pos + needle.len;
    while k < st.len {
        upper_st.push(st[k]);
        k++;
    }
    let uid = blocks::id_by_state_str(upper_st);
    if uid <= 0 { return blocks::AIR; }
    return uid as u16;
}

fn offset_block_by_face(bx: i32, by: i32, bz: i32, face: i32) -> i32, i32, i32 {
    if face == 0 { return bx, by - 1, bz; }
    if face == 1 { return bx, by + 1, bz; }
    if face == 2 { return bx, by, bz - 1; }
    if face == 3 { return bx, by, bz + 1; }
    if face == 4 { return bx - 1, by, bz; }
    if face == 5 { return bx + 1, by, bz; }
    return bx, by, bz;
}

fn try_use_bedrock_bucket(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    hslot:      i64,
    has_block:  bool,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) -> bool {
    if hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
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
            let ox, oy, oz = offset_block_by_face(bx, by, bz, face);
            px = ox;
            py = oy;
            pz = oz;
        }
        let existing = world::get_block(w, px, py, pz);
        if !blocks::is_replaceable(existing) && !blocks::is_air_like(existing) {
            emit_block_change(s, px, py, pz, existing);
            return true;
        }
        let place_blk = if is_lava_b { blocks::LAVA } else { blocks::WATER };
        let reach_ok = anticheat::check_player_block_reach(
            pmgr.players[pidx].x,
            pmgr.players[pidx].y,
            pmgr.players[pidx].z,
            px,
            py,
            pz,
            pmgr.players[pidx].gamemode == 1,
            pmgr.players[pidx].ac_profile,
        );
        if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, px, py, pz, place_blk) {
            emit_block_change(s, px, py, pz, existing);
            return true;
        }
        world::set_block(w, px, py, pz, place_blk);
        emit_block_change(s, px, py, pz, place_blk);
        var psnd: u8[>..] = [];
        let sname: const u8[:] = if is_lava_b { "bucket.empty_lava" } else { "bucket.empty_water" };
        bedrock_packets::encode_play_sound(psnd, sname, px + 0.5, py + 0.5, pz + 0.5, 1.0, 1.0);
        send_reliable(s, peer_idx, psnd);
        var sw: u8[>..] = [];
        bedrock_packets::encode_animate(sw, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
        broadcast_game_packet(s, sw);
        if pmgr.players[pidx].gamemode != 1 {
            let empty_id = item::id_by_name("minecraft:bucket");
            pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: empty_id, count: 1 };
            var spkt: u8[>..] = [];
            bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, empty_id, 1);
            send_reliable(s, peer_idx, spkt);
        }
        return true;
    }

    // Empty bucket: scoop water or lava source via eye raycast or clicked cell.
    let p = pmgr.players[pidx];
    let eye_off = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    var fx, fy, fz, fblk, found = fluid::raycast_source(w, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if !found && has_block {
        let cb = world::get_block(w, bx, by, bz);
        if cb == blocks::WATER || cb == blocks::LAVA {
            fx = bx; fy = by; fz = bz; fblk = cb; found = true;
        } else {
            let ox, oy, oz = offset_block_by_face(bx, by, bz, face);
            let ab = world::get_block(w, ox, oy, oz);
            if ab == blocks::WATER || ab == blocks::LAVA {
                fx = ox; fy = oy; fz = oz; fblk = ab; found = true;
            }
        }
    }
    if !found { return false; }
    let reach_ok = anticheat::check_player_block_reach(
        p.x, p.y, p.z, fx, fy, fz, p.gamemode == 1, pmgr.players[pidx].ac_profile,
    );
    if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockBreak, p.username, fx, fy, fz, fblk) {
        emit_block_change(s, fx, fy, fz, fblk);
        return true;
    }
    world::set_block(w, fx, fy, fz, blocks::AIR);
    emit_block_change(s, fx, fy, fz, blocks::AIR);
    var fsnd: u8[>..] = [];
    let fsname: const u8[:] = if fblk == blocks::LAVA { "bucket.fill_lava" } else { "bucket.fill_water" };
    bedrock_packets::encode_play_sound(fsnd, fsname, fx + 0.5, fy + 0.5, fz + 0.5, 1.0, 1.0);
    send_reliable(s, peer_idx, fsnd);
    var sw2: u8[>..] = [];
    bedrock_packets::encode_animate(sw2, bedrock_packets::ANIMATE_SWING_ARM, p.entity_id as! u64, "build");
    broadcast_game_packet(s, sw2);
    if pmgr.players[pidx].gamemode != 1 {
        let filled_id = item::id_by_name(if fblk == blocks::LAVA { "minecraft:lava_bucket" } else { "minecraft:water_bucket" });
        if pmgr.players[pidx].inventory[hslot].count <= 1 {
            pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: filled_id, count: 1 };
            var spkt: u8[>..] = [];
            bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, filled_id, 1);
            send_reliable(s, peer_idx, spkt);
        } else {
            pmgr.players[pidx].inventory[hslot].count--;
            let filled_st = item::ItemStack { item_id: filled_id, count: 1 };
            if !player::give_item(pmgr.players[pidx], filled_st) {
                let _ = drops::spawn(drop_store, p.x, p.y + 0.5, p.z, filled_st);
            }
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
    }
    return true;
}

fn handle_bedrock_click_block(
    s:           Server&,
    peer_idx:    i64,
    pidx:        i64,
    bx:          i32,
    by:          i32,
    bz:          i32,
    face:        i32,
    hotbar_slot: i32,
    w:           world::World&,
    pmgr:        player::Manager&,
    drop_store:  drops::Store&,
    containers:  container::Store&,
) {
    // Open containers (chest / furnace) when not sneaking
    let target_blk = world::get_block(w, bx, by, bz);
    if !pmgr.players[pidx].sneaking {
        if target_blk == blocks::CHEST {
            let _ = container::ensure_chest(containers, bx, by, bz);
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 1, 0, bx, by, bz, -1);
            send_reliable(s, peer_idx, cop);
            return;
        }
        if target_blk == blocks::FURNACE || target_blk == blocks::FURNACE_LIT {
            let _ = container::ensure_furnace(containers, bx, by, bz);
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 2, 2, bx, by, bz, -1);
            send_reliable(s, peer_idx, cop);
            return;
        }
        if player::is_bed_block(target_blk) {
            let tod = w.daytime % world::DAY_LENGTH_TICKS;
            let is_night = (tod >= 12541 && tod <= 23458) || w.weather_state.phase == weather::Phase.Thunder;
            let _ = player::start_sleep(pmgr.players[pidx], bx, by, bz, target_blk, is_night);
            var sp_msg: u8[>..] = [];
            bedrock_packets::encode_text(sp_msg, 0, "", "Respawn point set");
            send_reliable(s, peer_idx, sp_msg);
            return;
        }
    }
    // Interact with redstone/doors/levers when not sneaking (matches Java play_world.goose & Go handler_packets.go)
    if !pmgr.players[pidx].sneaking && redstone::interact_block(w, bx, by, bz) {
        let new_st = world::get_block(w, bx, by, bz);
        emit_block_change(s, bx, by, bz, new_st);
        var dname: u8[>..] = [];
        blocks::append_name(new_st, dname);
        if is_door_name(dname) {
            var cst: u8[>..] = [];
            blocks::append_canonical_state(new_st, cst);
            let other_y = if name_contains(cst, "half=lower") { by + 1 } else { by - 1 };
            if other_y >= -64 && other_y <= 319 {
                emit_block_change(s, bx, other_y, bz, world::get_block(w, bx, other_y, bz));
            }
            var dsnd: u8[>..] = [];
            let sname: const u8[:] = if name_contains(cst, "open=true") { "random.door_open" } else { "random.door_close" };
            bedrock_packets::encode_play_sound(dsnd, sname, bx + 0.5, by + 0.5, bz + 0.5, 1.0, 1.0);
            send_reliable(s, peer_idx, dsnd);
        }
        trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
        return;
    }
    let hslot: i64 = if hotbar_slot >= 0 && hotbar_slot < 9 { hotbar_slot } else { pmgr.players[pidx].selected_slot };
    if try_use_bedrock_bucket(s, peer_idx, pidx, hslot, true, bx, by, bz, face, w, pmgr, drop_store) {
        return;
    }
    let held = pmgr.players[pidx].inventory[hslot];
    let base_place = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
    if base_place != blocks::AIR {
        var bname: u8[>..] = [];
        blocks::append_name(base_place, bname);
        // 1. Try double-slab merge on clicked block first
        let merged = blocks::try_merge_double_slab(target_blk, bname, face, 0.5);
        if merged >= 0 {
            if !player::can_place_block_at(pmgr, bx, by, bz, merged as u16) {
                resync_block_to_peer(s, peer_idx, w, bx, by, bz);
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            world::set_block(w, bx, by, bz, merged as u16);
            emit_block_change(s, bx, by, bz, merged as u16);
            var psnd_m: u8[>..] = [];
            bedrock_packets::encode_play_sound(psnd_m, bedrock_packets::place_sound_for_block(bname), bx + 0.5, by + 0.5, bz + 0.5, 1.0, 0.79);
            send_reliable(s, peer_idx, psnd_m);
            var sw_m: u8[>..] = [];
            bedrock_packets::encode_animate(sw_m, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
            broadcast_game_packet(s, sw_m);
            if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            }
            return;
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
        let is_door = is_door_name(bname);
        let existing = world::get_block(w, px, py, pz);
        if blocks::is_replaceable(existing) {
            let resolved = blocks::resolve_placement_state(
                bname,
                pmgr.players[pidx].yaw,
                pmgr.players[pidx].pitch,
                face,
                0.5,
                0.5,
                0.5,
            );
            let place_id = if resolved != blocks::AIR { resolved } else { base_place };
            var door_upper_id: u16 = blocks::AIR;
            if is_door {
                let below = if py > -64 { world::get_block(w, px, py - 1, pz) } else { blocks::AIR };
                let support_ok = !blocks::is_air_like(below) && !blocks::is_replaceable(below);
                let above_ok = py + 1 <= 319 && blocks::is_replaceable(world::get_block(w, px, py + 1, pz));
                door_upper_id = resolve_door_upper_state(place_id);
                if !support_ok || !above_ok || door_upper_id == blocks::AIR {
                    resync_block_to_peer(s, peer_idx, w, px, py, pz);
                    if py + 1 <= 319 { resync_block_to_peer(s, peer_idx, w, px, py + 1, pz); }
                    resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                    return;
                }
            }
            let place_reach_ok = anticheat::check_player_block_reach(
                pmgr.players[pidx].x,
                pmgr.players[pidx].y,
                pmgr.players[pidx].z,
                px,
                py,
                pz,
                pmgr.players[pidx].gamemode == 1,
                pmgr.players[pidx].ac_profile,
            );
            let upper_place_ok = !is_door || player::can_place_block_at(pmgr, px, py + 1, pz, door_upper_id);
            if !place_reach_ok
                || !player::can_place_block_at(pmgr, px, py, pz, place_id)
                || !upper_place_ok
                || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, px, py, pz, place_id) {
                resync_block_to_peer(s, peer_idx, w, px, py, pz);
                if is_door && py + 1 <= 319 { resync_block_to_peer(s, peer_idx, w, px, py + 1, pz); }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            world::set_block(w, px, py, pz, place_id);
            emit_block_change(s, px, py, pz, place_id);
            if is_door {
                world::set_block(w, px, py + 1, pz, door_upper_id);
                emit_block_change(s, px, py + 1, pz, door_upper_id);
            }
            // Guaranteed place-sound + local/foreign arm swing (mirrors Go handler_packets.go)
            var psnd: u8[>..] = [];
            bedrock_packets::encode_play_sound(
                psnd,
                bedrock_packets::place_sound_for_block(bname),
                px + 0.5,
                py + 0.5,
                pz + 0.5,
                1.0,
                0.79,
            );
            send_reliable(s, peer_idx, psnd);
            var sw_pkt: u8[>..] = [];
            bedrock_packets::encode_animate(sw_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
            broadcast_game_packet(s, sw_pkt);
            if redstone::is_redstone_block(place_id) {
                trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
            }
            if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                var spkt: u8[>..] = [];
                let rem = pmgr.players[pidx].inventory[hslot];
                bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, rem.item_id, rem.count);
                send_reliable(s, peer_idx, spkt);
            }
        } else {
            emit_block_change(s, px, py, pz, existing);
            if is_door && py + 1 <= 319 {
                resync_block_to_peer(s, peer_idx, w, px, py + 1, pz);
            }
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        }
    } else {
        let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
    }
}
