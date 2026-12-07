// Bedrock Edition Protocol 2225 boat, minecart, spawn egg, and bucket usage handlers.
namespace bedrock_proto;

import gameplay.blocks;
import gameplay.item;
import entity.drops;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.fluid;
import entity.player;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_blocks_rules;

fn try_place_bedrock_boat(
    s:         Server&,
    peer_idx:  i64,
    pidx:      i64,
    hslot:     i64,
    has_block: bool,
    bx:        i32,
    by:        i32,
    bz:        i32,
    face:      i32,
    w:         world::World&,
    pmgr:      player::Manager&,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || pidx < 0 || pidx >= pmgr.players.len || hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) || !item::is_boat_item(held.item_id) { return false; }

    let p = pmgr.players[pidx];
    if !p.alive || !(p.health > 0.0) || p.gamemode == 3 || p.gamemode == 2 {
        if p.gamemode == 2 && p.alive && p.health > 0.0 {
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        }
        return true;
    }
    let eye_off = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    var sx:  f64 = 0.0;
    var sy:  f64 = 0.0;
    var sz:  f64 = 0.0;
    var rbx: i32 = bx;
    var rby: i32 = by;
    var rbz: i32 = bz;
    var placed = false;

    let fx, fy, fz, fblk, found = fluid::raycast_source_dim(w, p.dim, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if found && fblk == blocks::WATER && bedrock_y_in_bounds(p.dim, fy) {
        sx = fx + 0.5;
        sy = fy + 0.9;
        sz = fz + 0.5;
        rbx = fx;
        rby = fy;
        rbz = fz;
        placed = true;
    } else if has_block {
        if !bedrock_y_in_bounds(p.dim, by) {
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return true;
        }
        let target_blk = world::get_block_dim(w, p.dim, bx, by, bz);
        if target_blk == blocks::WATER {
            sx = bx + 0.5;
            sy = by + 0.9;
            sz = bz + 0.5;
            placed = true;
        } else {
            let ox, oy, oz, ok = try_offset_block_by_face(bx, by, bz, face);
            if !ok || !bedrock_y_in_bounds(p.dim, oy) {
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return true;
            }
            let adj = world::get_block_dim(w, p.dim, ox, oy, oz);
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
    if !bedrock_y_in_bounds(p.dim, rby) {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let reach_ok = anticheat::check_player_block_reach_dim_eye(
        p.dim,
        p.x,
        p.y,
        p.z,
        eye_off,
        p.dim,
        rbx,
        rby,
        rbz,
        p.gamemode == 1,
        pmgr.players[pidx].ac_profile,
    );
    if !reach_ok {
        resync_block_to_peer_dim(s, peer_idx, w, p.dim, rbx, rby, rbz);
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let is_chest = item::is_chest_boat_item(held.item_id);
    let variant = item::boat_wood_variant(held.item_id);
    let eid = boat::spawn_dim(p.dim, held.item_id, is_chest, variant, sx, sy, sz, p.yaw, boat::ORIGIN_BEDROCK);
    if eid < 0 {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    var pkt: u8[>..] = [];
    bedrock_packets::encode_add_actor_boat(pkt, eid, is_chest, variant, sx as f32, sy as f32, sz as f32, p.yaw);
    broadcast_game_packet_dim(s, p.dim, pkt);

    broadcast_player_build_swing(s, peer_idx, pmgr, pidx);

    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
    return true;
}

fn try_place_bedrock_minecart(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    hslot:    i64,
    bx:       i32,
    by:       i32,
    bz:       i32,
    w:        world::World&,
    pmgr:     player::Manager&,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || pidx < 0 || pidx >= pmgr.players.len || hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }
    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);
    if !minecart::is_minecart_item(iname) { return false; }

    let p = pmgr.players[pidx];
    if !p.alive || !(p.health > 0.0) || p.gamemode == 3 || p.gamemode == 2 {
        if p.gamemode == 2 && p.alive && p.health > 0.0 {
            if bedrock_y_in_bounds(p.dim, by) {
                resync_block_to_peer_dim(s, peer_idx, w, p.dim, bx, by, bz);
            }
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        }
        return true;
    }
    if !bedrock_y_in_bounds(p.dim, by) {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let target_blk = world::get_block_dim(w, p.dim, bx, by, bz);
    if !minecart::is_rail_state(target_blk) {
        resync_block_to_peer_dim(s, peer_idx, w, p.dim, bx, by, bz);
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let reach_ok = anticheat::check_player_block_reach_dim_eye(
        p.dim,
        p.x,
        p.y,
        p.z,
        anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping),
        p.dim,
        bx,
        by,
        bz,
        p.gamemode == 1,
        pmgr.players[pidx].ac_profile,
    );
    if !reach_ok {
        resync_block_to_peer_dim(s, peer_idx, w, p.dim, bx, by, bz);
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let eid = minecart::place_on_rail_dim(minecart::g_minecarts, w, p.dim, bx, by, bz, iname);
    if eid < 0 {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    broadcast_player_build_swing(s, peer_idx, pmgr, pidx);

    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
    return true;
}

fn try_use_bedrock_spawn_egg(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    hslot:    i64,
    bx:       i32,
    by:       i32,
    bz:       i32,
    face:     i32,
    w:        world::World&,
    pmgr:     player::Manager&,
    mobs:     mob::Store&,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || pidx < 0 || pidx >= pmgr.players.len || hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }

    var mob_name: u8[>..] = [];
    if !item::spawn_egg_mob_name(held.item_id, mob_name) { return false; }

    let p = pmgr.players[pidx];
    if !p.alive || !(p.health > 0.0) || p.gamemode == 3 || p.gamemode == 2 {
        if p.gamemode == 2 && p.alive && p.health > 0.0 {
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        }
        return true;
    }

    let sp = mob::species_from_name(mob_name);
    let def = mob::def_by_id(sp);
    if def.name != mob_name {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    // Peaceful difficulty (0): do not spawn hostile mobs and do not consume the egg.
    if w.difficulty == 0 && def.hostile {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    if !bedrock_y_in_bounds(p.dim, by) {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let target_blk = world::get_block_dim(w, p.dim, bx, by, bz);
    var px = bx;
    var py = by;
    var pz = bz;
    if !blocks::is_replaceable(target_blk) {
        let ox, oy, oz, ok = try_offset_block_by_face(bx, by, bz, face);
        if !ok || !bedrock_y_in_bounds(p.dim, oy) {
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return true;
        }
        px = ox;
        py = oy;
        pz = oz;
    }

    let reach_ok = anticheat::check_player_block_reach_dim_eye(
        p.dim,
        p.x,
        p.y,
        p.z,
        anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping),
        p.dim,
        px,
        py,
        pz,
        p.gamemode == 1,
        pmgr.players[pidx].ac_profile,
    );
    if !reach_ok {
        resync_block_to_peer_dim(s, peer_idx, w, p.dim, px, py, pz);
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    let eid = mob::spawn_by_id_dim(mobs, sp, px + 0.5, py, pz + 0.5, p.dim);
    if eid < 0 {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }

    broadcast_player_build_swing(s, peer_idx, pmgr, pidx);

    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
    return true;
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
    if try_place_bedrock_boat(s, peer_idx, pidx, hslot, has_block, bx, by, bz, face, w, pmgr) {
        return true;
    }
    if peer_idx < 0 || peer_idx >= s.peers.len || pidx < 0 || pidx >= pmgr.players.len || hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }
    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);

    let is_water_b = iname == "minecraft:water_bucket";
    let is_lava_b = iname == "minecraft:lava_bucket";
    let is_empty_b = iname == "minecraft:bucket";
    if !is_water_b && !is_lava_b && !is_empty_b { return false; }

    let p = pmgr.players[pidx];
    let pdim = p.dim;
    if !p.alive || !(p.health > 0.0) || p.gamemode == 3 || p.gamemode == 2 {
        if p.gamemode == 2 && p.alive && p.health > 0.0 {
            if has_block && bedrock_y_in_bounds(pdim, by) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
                let rox, roy, roz, rok = try_offset_block_by_face(bx, by, bz, face);
                if rok && bedrock_y_in_bounds(pdim, roy) {
                    resync_block_to_peer_dim(s, peer_idx, w, pdim, rox, roy, roz);
                }
            }
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        }
        return true;
    }

    if is_water_b || is_lava_b {
        if !has_block { return false; }
        if !bedrock_y_in_bounds(pdim, by) {
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return true;
        }
        let target_blk = world::get_block_dim(w, pdim, bx, by, bz);
        var px = bx;
        var py = by;
        var pz = bz;
        if !blocks::is_replaceable(target_blk) {
            let ox, oy, oz, ok = try_offset_block_by_face(bx, by, bz, face);
            if !ok || !bedrock_y_in_bounds(pdim, oy) {
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return true;
            }
            px = ox;
            py = oy;
            pz = oz;
        }
        let existing = world::get_block_dim(w, pdim, px, py, pz);
        if !blocks::is_replaceable(existing) && !blocks::is_air_like(existing) {
            resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return true;
        }
        let place_blk = if is_lava_b { blocks::LAVA } else { blocks::WATER };
        let reach_ok = anticheat::check_player_block_reach_dim_eye(
            pdim,
            pmgr.players[pidx].x,
            pmgr.players[pidx].y,
            pmgr.players[pidx].z,
            anticheat::player_eye_height(
                pmgr.players[pidx].sneaking,
                pmgr.players[pidx].swimming,
                pmgr.players[pidx].elytra_flying,
                pmgr.players[pidx].sleeping,
            ),
            pdim,
            px,
            py,
            pz,
            pmgr.players[pidx].gamemode == 1,
            pmgr.players[pidx].ac_profile,
        );
        if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, px, py, pz, place_blk) {
            resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return true;
        }
        let evaporate = is_water_b && pdim == world::DIM_NETHER;
        if !evaporate {
            world::set_block_dim(w, pdim, px, py, pz, place_blk);
            emit_block_change_dim(s, pdim, px, py, pz, world::get_block_dim(w, pdim, px, py, pz));
        }
        var psnd: u8[>..] = [];
        let sname: const u8[:] = if evaporate {
            "random.fizz"
        } else if is_lava_b {
            "bucket.empty_lava"
        } else {
            "bucket.empty_water"
        };
        bedrock_packets::encode_play_sound(psnd, sname, px + 0.5, py + 0.5, pz + 0.5, 1.0, 1.0);
        send_reliable(s, peer_idx, psnd);
        broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
        if pmgr.players[pidx].gamemode != 1 {
            let empty_id = item::id_by_name("minecraft:bucket");
            if pmgr.players[pidx].inventory[hslot].count <= 1 {
                pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: empty_id, count: 1 };
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            } else {
                pmgr.players[pidx].inventory[hslot].count--;
                let empty_st = item::ItemStack { item_id: empty_id, count: 1 };
                if !player::give_item(pmgr.players[pidx], empty_st) {
                    let _ = drops::spawn_dim(drop_store, pdim, p.x, p.y + 0.5, p.z, empty_st);
                }
                sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
            }
            broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
        }
        return true;
    }

    // Empty bucket: scoop water or lava source via eye raycast or clicked cell.
    let eye_off = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    var fx, fy, fz, fblk, found = fluid::raycast_source_dim(w, pdim, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if !found && has_block && bedrock_y_in_bounds(pdim, by) {
        let cb = world::get_block_dim(w, pdim, bx, by, bz);
        if cb == blocks::WATER || cb == blocks::LAVA {
            fx = bx; fy = by; fz = bz; fblk = cb; found = true;
        } else {
            let ox, oy, oz, ok = try_offset_block_by_face(bx, by, bz, face);
            if ok && bedrock_y_in_bounds(pdim, oy) {
                let ab = world::get_block_dim(w, pdim, ox, oy, oz);
                if ab == blocks::WATER || ab == blocks::LAVA {
                    fx = ox; fy = oy; fz = oz; fblk = ab; found = true;
                }
            }
        }
    }
    if !found { return false; }
    if !bedrock_y_in_bounds(pdim, fy) {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }
    let reach_ok = anticheat::check_player_block_reach_dim_eye(
        pdim,
        p.x,
        p.y,
        p.z,
        eye_off,
        pdim,
        fx,
        fy,
        fz,
        p.gamemode == 1,
        pmgr.players[pidx].ac_profile,
    );
    if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockBreak, p.username, fx, fy, fz, fblk) {
        resync_block_to_peer_dim(s, peer_idx, w, pdim, fx, fy, fz);
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }
    world::set_block_dim(w, pdim, fx, fy, fz, blocks::AIR);
    emit_block_change_dim(s, pdim, fx, fy, fz, blocks::AIR);
    var fsnd: u8[>..] = [];
    let fsname: const u8[:] = if fblk == blocks::LAVA { "bucket.fill_lava" } else { "bucket.fill_water" };
    bedrock_packets::encode_play_sound(fsnd, fsname, fx + 0.5, fy + 0.5, fz + 0.5, 1.0, 1.0);
    send_reliable(s, peer_idx, fsnd);
    broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
    if pmgr.players[pidx].gamemode != 1 {
        let filled_id = item::id_by_name(if fblk == blocks::LAVA { "minecraft:lava_bucket" } else { "minecraft:water_bucket" });
        if pmgr.players[pidx].inventory[hslot].count <= 1 {
            pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: filled_id, count: 1 };
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        } else {
            pmgr.players[pidx].inventory[hslot].count--;
            let filled_st = item::ItemStack { item_id: filled_id, count: 1 };
            if !player::give_item(pmgr.players[pidx], filled_st) {
                let _ = drops::spawn_dim(drop_store, pdim, p.x, p.y + 0.5, p.z, filled_st);
            }
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
    return true;
}
