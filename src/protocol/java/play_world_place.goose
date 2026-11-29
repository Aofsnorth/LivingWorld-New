// Java Edition Play-state block placement, door placement/helpers, boat placement, spawn eggs, and bucket use.
namespace java_proto;

import binary;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import entity.drops;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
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

fn is_java_bed_name(name: const u8[:]) -> bool {
    return java_ends_with(name, "_bed");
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

fn resolve_bed_head_half(foot_id: u16) -> u16, i32, i32, bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(foot_id, st);
    let fdx, fdz, ok_f = world::state_facing_xz(st);
    if !ok_f { return blocks::AIR, 0, 0, false; }
    let old_prop: const u8[:] = "part=foot";
    let new_prop: const u8[:] = "part=head";
    if st.len < old_prop.len { return blocks::AIR, 0, 0, false; }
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
    if pos < 0 { return blocks::AIR, 0, 0, false; }
    var next: u8[>..] = [];
    next.append(st[..pos]);
    next.append(new_prop);
    next.append(st[pos + old_prop.len..]);
    let nid = blocks::id_by_state_str(next);
    if nid >= 0 { return nid as u16, fdx, fdz, true; }
    return blocks::AIR, 0, 0, false;
}

fn reject_java_placement(
    c:          JavaConn&,
    w:          world::World&,
    pmgr:       player::Manager&,
    px:         i32,
    py:         i32,
    pz:         i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    has_second: bool,
    sx:         i32,
    sy:         i32,
    sz:         i32,
) {
    var rb: u8[>..] = [];
    if py >= -64 && py <= 319 {
        java_packets::encode_block_update(rb, px, py, pz, world::get_block(w, px, py, pz));
    }
    if (bx != px || by != py || bz != pz) && by >= -64 && by <= 319 {
        java_packets::encode_block_update(rb, bx, by, bz, world::get_block(w, bx, by, bz));
    }
    if has_second && sy >= -64 && sy <= 319 {
        java_packets::encode_block_update(rb, sx, sy, sz, world::get_block(w, sx, sy, sz));
    }
    if rb.len > 0 {
        send_conn(c, rb);
    }
    sync_hotbar(c, pmgr.players[c.player_idx]);
}

fn try_place_java_minecart(
    s:    Server&,
    c:    JavaConn&,
    slot: i64,
    bx:   i32,
    by:   i32,
    bz:   i32,
    w:    world::World&,
    pmgr: player::Manager&,
) -> bool {
    if slot < 0 || slot >= 9 { return false; }
    let held = pmgr.players[c.player_idx].inventory[slot];
    if item::is_empty(held) { return false; }
    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);
    if !minecart::is_minecart_item(iname) { return false; }

    let target_blk = world::get_block(w, bx, by, bz);
    if !minecart::is_rail_state(target_blk) {
        return true;
    }

    let eid = minecart::place_on_rail(minecart::g_minecarts, w, bx, by, bz, iname);
    if eid < 0 { return true; }

    var sw_pkt: u8[>..] = [];
    java_packets::encode_entity_animation(sw_pkt, pmgr.players[c.player_idx].entity_id, 0);
    broadcast_play_except(s, c.fd, sw_pkt);
    pmgr.players[c.player_idx].pending_swing = true;

    if pmgr.players[c.player_idx].gamemode != 1 && pmgr.players[c.player_idx].inventory[slot].count > 0 {
        pmgr.players[c.player_idx].inventory[slot].count--;
        if pmgr.players[c.player_idx].inventory[slot].count == 0 {
            pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
        }
        c.state_id++;
        sync_hotbar(c, pmgr.players[c.player_idx]);
    }
    return true;
}

fn try_place_java_boat(
    s:         Server&,
    c:         JavaConn&,
    slot:      i64,
    has_block: bool,
    bx:        i32,
    by:        i32,
    bz:        i32,
    face:      i32,
    w:         world::World&,
    pmgr:      player::Manager&,
) -> bool {
    if slot < 0 || slot >= 9 { return false; }
    let held = pmgr.players[c.player_idx].inventory[slot];
    if item::is_empty(held) || !item::is_boat_item(held.item_id) { return false; }

    let p = pmgr.players[c.player_idx];
    let eye_off = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    var sx:  f64 = 0.0;
    var sy:  f64 = 0.0;
    var sz:  f64 = 0.0;
    var rbx: i32 = bx;
    var rby: i32 = by;
    var rbz: i32 = bz;
    var placed = false;

    let fx, fy, fz, fblk, found = fluid::raycast_source(w, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if found && fblk == blocks::WATER {
        sx = fx + 0.5;
        sy = fy + 0.9;
        sz = fz + 0.5;
        rbx = fx;
        rby = fy;
        rbz = fz;
        placed = true;
    } else if has_block {
        let target_blk = world::get_block(w, bx, by, bz);
        if target_blk == blocks::WATER {
            sx = bx + 0.5;
            sy = by + 0.9;
            sz = bz + 0.5;
            placed = true;
        } else {
            let ox, oy, oz = java_offset_by_face(bx, by, bz, face);
            let adj = world::get_block(w, ox, oy, oz);
            if adj == blocks::WATER {
                sx = ox + 0.5;
                sy = oy + 0.9;
                sz = oz + 0.5;
                rbx = ox;
                rby = oy;
                rbz = oz;
                placed = true;
            } else if blocks::is_replaceable(adj) || blocks::is_air_like(adj) {
                sx = ox + 0.5;
                sy = oy;
                sz = oz + 0.5;
                rbx = ox;
                rby = oy;
                rbz = oz;
                placed = true;
            }
        }
    }
    if !placed { return false; }

    let reach_ok = anticheat::check_player_block_reach(
        p.x, p.y, p.z, rbx, rby, rbz, p.gamemode == 1, pmgr.players[c.player_idx].ac_profile,
    );
    if !reach_ok {
        sync_hotbar(c, pmgr.players[c.player_idx]);
        return true;
    }

    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);
    let etype = java_packets::java_boat_entity_type(iname);
    let is_chest = item::is_chest_boat_item(held.item_id);
    let variant = item::boat_wood_variant(held.item_id);
    let eid = boat::spawn(held.item_id, is_chest, variant, sx, sy, sz, p.yaw, boat::ORIGIN_JAVA);

    var pkt: u8[>..] = [];
    java_packets::encode_spawn_java_boat(pkt, eid, etype, sx, sy, sz, p.yaw);
    broadcast_play(s, pkt);

    pmgr.players[c.player_idx].pending_swing = true;
    var anim: u8[>..] = [];
    java_packets::encode_entity_animation(anim, p.entity_id, 0);
    broadcast_play(s, anim);

    if pmgr.players[c.player_idx].gamemode != 1 && pmgr.players[c.player_idx].inventory[slot].count > 0 {
        pmgr.players[c.player_idx].inventory[slot].count--;
        if pmgr.players[c.player_idx].inventory[slot].count == 0 {
            pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
        }
        sync_hotbar(c, pmgr.players[c.player_idx]);
    }
    return true;
}

fn try_use_java_spawn_egg(
    s:    Server&,
    c:    JavaConn&,
    slot: i64,
    bx:   i32,
    by:   i32,
    bz:   i32,
    face: i32,
    w:    world::World&,
    pmgr: player::Manager&,
    mobs: mob::Store&,
) -> bool {
    if slot < 0 || slot >= 9 { return false; }
    let held = pmgr.players[c.player_idx].inventory[slot];
    if item::is_empty(held) { return false; }

    var mob_name: u8[>..] = [];
    if !item::spawn_egg_mob_name(held.item_id, mob_name) { return false; }

    let sp = mob::species_from_name(mob_name);
    let def = mob::def_by_id(sp);
    if def.name != mob_name {
        sync_hotbar(c, pmgr.players[c.player_idx]);
        return true;
    }

    // Peaceful difficulty (0): do not spawn hostile mobs and do not consume the egg.
    if w.difficulty == 0 && def.hostile {
        sync_hotbar(c, pmgr.players[c.player_idx]);
        return true;
    }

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

    let p = pmgr.players[c.player_idx];
    let reach_ok = anticheat::check_player_block_reach(
        p.x, p.y, p.z, px, py, pz, p.gamemode == 1, pmgr.players[c.player_idx].ac_profile,
    );
    if !reach_ok {
        sync_hotbar(c, pmgr.players[c.player_idx]);
        return true;
    }

    let _ = mob::spawn_by_id(mobs, sp, px + 0.5, py, pz + 0.5);

    pmgr.players[c.player_idx].pending_swing = true;
    var anim: u8[>..] = [];
    java_packets::encode_entity_animation(anim, p.entity_id, 0);
    broadcast_play(s, anim);

    if pmgr.players[c.player_idx].gamemode != 1 && pmgr.players[c.player_idx].inventory[slot].count > 0 {
        pmgr.players[c.player_idx].inventory[slot].count--;
        if pmgr.players[c.player_idx].inventory[slot].count == 0 {
            pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
        }
        sync_hotbar(c, pmgr.players[c.player_idx]);
    }
    return true;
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
    if try_place_java_boat(s, c, slot, has_block, bx, by, bz, face, w, pmgr) {
        return true;
    }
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
    containers: container::Store&,
) {
    if slot < 0 || slot >= 9 { return; }
    let held = pmgr.players[c.player_idx].inventory[slot];
    let base_place = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
    if base_place == blocks::AIR { return; }

    var bname: u8[>..] = [];
    blocks::append_name(base_place, bname);
    // 1. Try double-slab merge on clicked block first
    let merged = blocks::try_merge_double_slab(target_blk, bname, face, cy);
    if merged >= 0 {
        if !player::can_place_block_at(pmgr, bx, by, bz, merged as u16) {
            reject_java_placement(c, w, pmgr, bx, by, bz, bx, by, bz, false, 0, 0, 0);
            return;
        }
        world::set_block(w, bx, by, bz, merged as u16);
        broadcast_block_update(s, bx, by, bz, merged as u16);
        if pmgr.players[c.player_idx].gamemode != 1 && pmgr.players[c.player_idx].inventory[slot].count > 0 {
            pmgr.players[c.player_idx].inventory[slot].count--;
            if pmgr.players[c.player_idx].inventory[slot].count == 0 {
                pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
            }
            c.state_id++;
            sync_hotbar(c, pmgr.players[c.player_idx]);
        }
        return;
    }

    // 2. Resolve target cell (lily pad on water places above water; otherwise replace if replaceable, else offset by face)
    var px = bx;
    var py = by;
    var pz = bz;
    if bname == "minecraft:lily_pad" && blocks::is_water(target_blk) && !blocks::is_waterlogged(target_blk) {
        py = by + 1;
    } else if !blocks::is_replaceable(target_blk) {
        let ox, oy, oz = java_offset_by_face(bx, by, bz, face);
        px = ox;
        py = oy;
        pz = oz;
    }
    if py < -64 || py > 319 {
        reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, false, 0, 0, 0);
        return;
    }
    let existing = world::get_block(w, px, py, pz);
    let is_door = is_java_door_name(bname);
    let is_bed = is_java_bed_name(bname);
    if !blocks::is_replaceable(existing) {
        reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, is_door, px, py + 1, pz);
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
    let support_ok = world::can_place_block_support(w, px, py, pz, final_id, face);
    let is_double = blocks::is_double_plant(final_id);

    if is_door {
        let upper_id, upper_ok = resolve_door_upper_half(final_id);
        let can_both = player::can_place_block_at(pmgr, px, py, pz, final_id)
            && player::can_place_block_at(pmgr, px, py + 1, pz, upper_id);
        if !place_reach_ok
            || !support_ok
            || py >= 319
            || !upper_ok
            || !can_both
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, true, px, py + 1, pz);
            return;
        }
        world::set_block(w, px, py, pz, final_id);
        world::set_block(w, px, py + 1, pz, upper_id);
        broadcast_block_update(s, px, py, pz, final_id);
        broadcast_block_update(s, px, py + 1, pz, upper_id);
    } else if is_bed {
        let head_id, hdx, hdz, head_ok = resolve_bed_head_half(final_id);
        let hx = px + hdx;
        let hz = pz + hdz;
        let head_existing = world::get_block(w, hx, py, hz);
        let can_both = player::can_place_block_at(pmgr, px, py, pz, final_id)
            && player::can_place_block_at(pmgr, hx, py, hz, head_id);
        if !place_reach_ok
            || !support_ok
            || !head_ok
            || !blocks::is_replaceable(head_existing)
            || !can_both
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, head_ok, hx, py, hz);
            return;
        }
        world::set_block(w, px, py, pz, final_id);
        world::set_block(w, hx, py, hz, head_id);
        broadcast_block_update(s, px, py, pz, final_id);
        broadcast_block_update(s, hx, py, hz, head_id);
    } else if is_double {
        let upper_id, upper_ok = resolve_door_upper_half(final_id);
        if !place_reach_ok
            || !support_ok
            || py >= 319
            || !upper_ok
            || !player::can_place_block_at(pmgr, px, py, pz, final_id)
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, true, px, py + 1, pz);
            return;
        }
        world::set_block(w, px, py, pz, final_id);
        world::set_block(w, px, py + 1, pz, upper_id);
        broadcast_block_update(s, px, py, pz, final_id);
        broadcast_block_update(s, px, py + 1, pz, upper_id);
    } else {
        if !place_reach_ok
            || !support_ok
            || !player::can_place_block_at(pmgr, px, py, pz, final_id)
            || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[c.player_idx].username, px, py, pz, final_id) {
            reject_java_placement(c, w, pmgr, px, py, pz, bx, by, bz, false, 0, 0, 0);
            return;
        }
        world::set_block(w, px, py, pz, final_id);
        broadcast_block_update(s, px, py, pz, final_id);
        if bname == "minecraft:furnace" {
            let _ = container::ensure_furnace_kind(containers, px, py, pz, container::FurnaceKind.Regular);
        } else if bname == "minecraft:blast_furnace" {
            let _ = container::ensure_furnace_kind(containers, px, py, pz, container::FurnaceKind.BlastFurnace);
        } else if bname == "minecraft:smoker" {
            let _ = container::ensure_furnace_kind(containers, px, py, pz, container::FurnaceKind.Smoker);
        } else if bname == "minecraft:chest" || bname == "minecraft:trapped_chest" || bname == "minecraft:barrel" || bname == "minecraft:ender_chest" {
            let _ = container::ensure_chest(containers, px, py, pz);
        }
    }

    var sw_pkt: u8[>..] = [];
    java_packets::encode_entity_animation(sw_pkt, pmgr.players[c.player_idx].entity_id, 0);
    broadcast_play_except(s, c.fd, sw_pkt);
    pmgr.players[c.player_idx].pending_swing = true;

    if redstone::is_redstone_block(final_id) {
        trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
    }
    if pmgr.players[c.player_idx].gamemode != 1 && pmgr.players[c.player_idx].inventory[slot].count > 0 {
        pmgr.players[c.player_idx].inventory[slot].count--;
        if pmgr.players[c.player_idx].inventory[slot].count == 0 {
            pmgr.players[c.player_idx].inventory[slot] = item::empty_stack();
        }
        c.state_id++;
        sync_hotbar(c, pmgr.players[c.player_idx]);
        var eq_pkt: u8[>..] = [];
        java_packets::encode_set_equipment(eq_pkt, pmgr.players[c.player_idx].entity_id, 0, pmgr.players[c.player_idx].inventory[slot]);
        broadcast_play_except(s, c.fd, eq_pkt);
    }
}
