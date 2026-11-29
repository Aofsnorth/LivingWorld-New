// Java Edition Play-state block placement, door placement/helpers, and bucket use.
namespace java_proto;

import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import entity.drops;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.redstone;
import world.fluid;
import entity.player;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;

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

fn java_offset_by_face(bx: i32, by: i32, bz: i32, face: i32) -> i32, i32, i32 {
    if face == 0 { return bx, by - 1, bz; }
    if face == 1 { return bx, by + 1, bz; }
    if face == 2 { return bx, by, bz - 1; }
    if face == 3 { return bx, by, bz + 1; }
    if face == 4 { return bx - 1, by, bz; }
    if face == 5 { return bx + 1, by, bz; }
    return bx, by, bz;
}

fn java_ends_with(s: const u8[:], suf: const u8[:]) -> bool {
    if s.len < suf.len { return false; }
    return s[s.len - suf.len..] == suf;
}

fn java_has_sub(s: const u8[:], sub: const u8[:]) -> bool {
    if sub.len == 0 { return true; }
    if s.len < sub.len { return false; }
    var i: i64 = 0;
    while i + sub.len <= s.len {
        if s[i..i + sub.len] == sub { return true; }
        i++;
    }
    return false;
}

fn is_java_door_name(name: const u8[:]) -> bool {
    return java_ends_with(name, "_door") && !java_ends_with(name, "_trapdoor");
}

fn resolve_door_upper_half(lower_id: u16) -> u16, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(lower_id, st);
    let old_prop: const u8[:] = "half=lower";
    let new_prop: const u8[:] = "half=upper";
    if st.len < old_prop.len { return blocks::AIR, false; }
    var pos: i64 = -1;
    var i:   i64 = 0;
    while i + old_prop.len <= st.len {
        if st[i..i + old_prop.len] == old_prop {
            if i == 0 || st[i - 1] == '[' || st[i - 1] == ',' {
                let end = i + old_prop.len;
                if end == st.len || st[end] == ',' || st[end] == ']' {
                    pos = i;
                    break;
                }
            }
        }
        i++;
    }
    if pos < 0 { return blocks::AIR, false; }
    var next: u8[>..] = [];
    next.append(st[..pos]);
    next.append(new_prop);
    next.append(st[pos + old_prop.len..]);
    let nid = blocks::id_by_state_str(next);
    if nid >= 0 { return nid as u16, true; }
    return blocks::AIR, false;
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

fn place_java_block(
    s:          Server&,
    c:          JavaConn&,
    slot:       i64,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    cy:         f32,
    target_blk: u16,
    w:          world::World&,
    pmgr:       player::Manager&,
) {
    let held = pmgr.players[c.player_idx].inventory[slot];
    let base_place = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
    if base_place == blocks::AIR { return; }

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
            return;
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
        return;
    }

    // 2. Resolve target cell (replace clicked block if replaceable, else offset by face)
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
    let is_door = is_java_door_name(bname);
    if !blocks::is_replaceable(existing) {
        // Rollback client prediction
        var rb: u8[>..] = [];
        java_packets::encode_block_update(rb, px, py, pz, existing);
        if is_door && py < 319 {
            java_packets::encode_block_update(rb, px, py + 1, pz, world::get_block(w, px, py + 1, pz));
        }
        send_conn(c, rb);
        if is_door {
            sync_hotbar(c, pmgr.players[c.player_idx]);
        }
        return;
    }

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

    if is_door {
        let below = if py > -64 { world::get_block(w, px, py - 1, pz) } else { blocks::AIR };
        let floor_ok = py > -64 && !blocks::is_air_like(below) && !blocks::is_replaceable(below);
        let above = if py < 319 { world::get_block(w, px, py + 1, pz) } else { blocks::BEDROCK };
        let head_ok = py < 319 && blocks::is_replaceable(above);
        let upper_id, upper_ok = resolve_door_upper_half(final_id);
        let can_both = player::can_place_block_at(pmgr, px, py, pz, final_id)
            && player::can_place_block_at(pmgr, px, py + 1, pz, upper_id);
        if !place_reach_ok
            || !floor_ok
            || !head_ok
            || !upper_ok
            || !can_both
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            var rb: u8[>..] = [];
            java_packets::encode_block_update(rb, px, py, pz, existing);
            if py < 319 {
                java_packets::encode_block_update(rb, px, py + 1, pz, above);
            }
            send_conn(c, rb);
            sync_hotbar(c, pmgr.players[c.player_idx]);
            return;
        }
        world::set_block(w, px, py, pz, final_id);
        world::set_block(w, px, py + 1, pz, upper_id);
        broadcast_block_update(s, px, py, pz, final_id);
        broadcast_block_update(s, px, py + 1, pz, upper_id);
    } else {
        if !place_reach_ok
            || !player::can_place_block_at(pmgr, px, py, pz, final_id)
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            var rb: u8[>..] = [];
            java_packets::encode_block_update(rb, px, py, pz, existing);
            send_conn(c, rb);
            sync_hotbar(c, pmgr.players[c.player_idx]);
            return;
        }
        world::set_block(w, px, py, pz, final_id);
        broadcast_block_update(s, px, py, pz, final_id);
    }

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
}
