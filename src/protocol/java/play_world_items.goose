// Java Edition Play-state minecart, boat, spawn egg, and fluid bucket placement/use handlers.
namespace java_proto;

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
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_world_place;

const DIFFICULTY_PEACEFUL: i32 = 0;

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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return false; }
    let p .= pmgr.players[pidx];
    if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return false; }
    if slot < 0 || slot >= player::HOTBAR_SIZE { return false; }
    let held = p.inventory[slot];
    if item::is_empty(held) { return false; }
    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);
    if !minecart::is_minecart_item(iname) { return false; }
    if !java_dim_y_in_bounds(p.dim, by) {
        sync_hotbar(c, p);
        return true;
    }

    let eye_h = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let reach_ok = anticheat::check_player_block_reach_dim_eye(
        p.dim, p.x, p.y, p.z, eye_h, p.dim, bx, by, bz, p.gamemode == GM_CREATIVE, p.ac_profile,
    );
    if !reach_ok {
        sync_hotbar(c, p);
        return true;
    }

    let target_blk = world::get_block_dim(w, p.dim, bx, by, bz);
    if !minecart::is_rail_state(target_blk) {
        return true;
    }

    let eid = minecart::place_on_rail_dim(minecart::g_minecarts, w, p.dim, bx, by, bz, iname);
    if eid < 0 {
        sync_hotbar(c, p);
        return true;
    }

    var sw_pkt: u8[>..] = [];
    java_packets::encode_entity_animation(sw_pkt, p.entity_id, ANIM_SWING_MAIN_HAND);
    broadcast_play_except_dim(s, pmgr, p.dim, c.fd, sw_pkt);
    p.pending_swing = true;

    if p.gamemode != GM_CREATIVE && p.inventory[slot].count > 0 {
        p.inventory[slot].count--;
        if p.inventory[slot].count == 0 {
            p.inventory[slot] = item::empty_stack();
        }
        c.state_id++;
        sync_hotbar(c, p);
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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return false; }
    let p .= pmgr.players[pidx];
    if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return false; }
    if slot < 0 || slot >= player::HOTBAR_SIZE { return false; }
    let held = p.inventory[slot];
    if item::is_empty(held) || !item::is_boat_item(held.item_id) { return false; }

    let eye_off = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    var sx:  f64 = 0.0;
    var sy:  f64 = 0.0;
    var sz:  f64 = 0.0;
    var rbx: i32 = bx;
    var rby: i32 = by;
    var rbz: i32 = bz;
    var placed = false;

    let fx, fy, fz, fblk, found = fluid::raycast_source_dim(w, p.dim, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if found && fblk == blocks::WATER {
        sx = fx + 0.5;
        sy = fy + 0.9;
        sz = fz + 0.5;
        rbx = fx;
        rby = fy;
        rbz = fz;
        placed = true;
    } else if has_block {
        let target_blk = world::get_block_dim(w, p.dim, bx, by, bz);
        if target_blk == blocks::WATER {
            sx = bx + 0.5;
            sy = by + 0.9;
            sz = bz + 0.5;
            placed = true;
        } else {
            let ox, oy, oz = java_offset_by_face(bx, by, bz, face);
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

    let reach_ok = anticheat::check_player_block_reach_dim_eye(
        p.dim, p.x, p.y, p.z, eye_off, p.dim, rbx, rby, rbz, p.gamemode == GM_CREATIVE, pmgr.players[c.player_idx].ac_profile,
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
    let eid = boat::spawn_dim(p.dim, held.item_id, is_chest, variant, sx, sy, sz, p.yaw, boat::ORIGIN_JAVA);
    if eid < 0 {
        sync_hotbar(c, pmgr.players[c.player_idx]);
        return true;
    }

    var pkt: u8[>..] = [];
    java_packets::encode_spawn_java_boat(pkt, eid, etype, sx, sy, sz, p.yaw);
    broadcast_play_dim(s, pmgr, p.dim, pkt);

    pmgr.players[c.player_idx].pending_swing = true;
    var anim: u8[>..] = [];
    java_packets::encode_entity_animation(anim, p.entity_id, ANIM_SWING_MAIN_HAND);
    broadcast_play_dim(s, pmgr, p.dim, anim);

    if pmgr.players[c.player_idx].gamemode != GM_CREATIVE && pmgr.players[c.player_idx].inventory[slot].count > 0 {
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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return false; }
    let p .= pmgr.players[pidx];
    if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return false; }
    if slot < 0 || slot >= player::HOTBAR_SIZE { return false; }
    let held = p.inventory[slot];
    if item::is_empty(held) { return false; }

    var mob_name: u8[>..] = [];
    if !item::spawn_egg_mob_name(held.item_id, mob_name) { return false; }

    let sp = mob::species_from_name(mob_name);
    let def = mob::def_by_id(sp);
    if def.name != mob_name {
        sync_hotbar(c, p);
        return true;
    }

    // Peaceful difficulty (0): do not spawn hostile mobs and do not consume the egg.
    if w.difficulty == DIFFICULTY_PEACEFUL && def.hostile {
        sync_hotbar(c, p);
        return true;
    }

    let target_blk = world::get_block_dim(w, p.dim, bx, by, bz);
    var px = bx;
    var py = by;
    var pz = bz;
    if !blocks::is_replaceable(target_blk) {
        let ox, oy, oz = java_offset_by_face(bx, by, bz, face);
        px = ox;
        py = oy;
        pz = oz;
    }

    let eye_h = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let reach_ok = anticheat::check_player_block_reach_dim_eye(
        p.dim, p.x, p.y, p.z, eye_h, p.dim, px, py, pz, p.gamemode == GM_CREATIVE, p.ac_profile,
    );
    if !reach_ok {
        sync_hotbar(c, p);
        return true;
    }

    let eid = mob::spawn_by_id_dim(mobs, sp, px + 0.5, py, pz + 0.5, p.dim);
    if eid < 0 {
        sync_hotbar(c, p);
        return true;
    }

    p.pending_swing = true;
    var anim: u8[>..] = [];
    java_packets::encode_entity_animation(anim, p.entity_id, ANIM_SWING_MAIN_HAND);
    broadcast_play_dim(s, pmgr, p.dim, anim);

    if p.gamemode != GM_CREATIVE && p.inventory[slot].count > 0 {
        p.inventory[slot].count--;
        if p.inventory[slot].count == 0 {
            p.inventory[slot] = item::empty_stack();
        }
        sync_hotbar(c, p);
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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return false; }
    let p .= pmgr.players[pidx];
    if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return false; }
    if slot < 0 || slot >= player::HOTBAR_SIZE { return false; }
    let held = p.inventory[slot];
    if item::is_empty(held) { return false; }
    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);

    let is_water_b = iname == "minecraft:water_bucket";
    let is_lava_b = iname == "minecraft:lava_bucket";
    let is_empty_b = iname == "minecraft:bucket";
    if !is_water_b && !is_lava_b && !is_empty_b { return false; }

    if is_water_b || is_lava_b {
        if !has_block { return false; }
        let pdim = p.dim;
        let target_blk = world::get_block_dim(w, pdim, bx, by, bz);
        var px = bx;
        var py = by;
        var pz = bz;
        if !blocks::is_replaceable(target_blk) {
            let ox, oy, oz = java_offset_by_face(bx, by, bz, face);
            px = ox;
            py = oy;
            pz = oz;
        }
        if !java_dim_y_in_bounds(pdim, py) {
            sync_hotbar(c, p);
            return true;
        }
        let existing = world::get_block_dim(w, pdim, px, py, pz);
        if !blocks::is_replaceable(existing) && !blocks::is_air_like(existing) {
            var rb: u8[>..] = [];
            java_packets::encode_block_update(rb, px, py, pz, existing);
            send_conn(c, rb);
            return true;
        }
        let place_blk = if is_lava_b { blocks::LAVA } else { blocks::WATER };
        let eye_h = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
        let reach_ok = anticheat::check_player_block_reach_dim_eye(
            p.dim,
            p.x,
            p.y,
            p.z,
            eye_h,
            pdim,
            px,
            py,
            pz,
            p.gamemode == GM_CREATIVE,
            p.ac_profile,
        );
        if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockPlace, p.username, px, py, pz, place_blk) {
            var rb: u8[>..] = [];
            java_packets::encode_block_update(rb, px, py, pz, existing);
            send_conn(c, rb);
            return true;
        }
        let evaporate = is_water_b && pdim == world::DIM_NETHER;
        if !evaporate {
            world::set_block_dim(w, pdim, px, py, pz, place_blk);
            broadcast_block_update_dim(s, pmgr, pdim, px, py, pz, world::get_block_dim(w, pdim, px, py, pz));
        }
        var snd: u8[>..] = [];
        let sname: const u8[:] = if evaporate {
            "minecraft:block.fire.extinguish"
        } else if is_lava_b {
            "minecraft:item.bucket.empty_lava"
        } else {
            "minecraft:item.bucket.empty"
        };
        java_packets::encode_sound(snd, sname, SOUND_CAT_BLOCKS, px + 0.5, py + 0.5, pz + 0.5, 1.0, 1.0, 0);
        broadcast_play_dim(s, pmgr, pdim, snd);
        if p.gamemode != GM_CREATIVE {
            let empty_id = item::id_by_name("minecraft:bucket");
            if p.inventory[slot].count <= 1 {
                p.inventory[slot] = item::ItemStack { item_id: empty_id, count: 1 };
            } else {
                p.inventory[slot].count--;
                let empty_st = item::ItemStack { item_id: empty_id, count: 1 };
                if !player::give_item(p, empty_st) {
                    let _ = drops::spawn_dim(drop_store, pdim, p.x, p.y + 0.5, p.z, empty_st);
                }
            }
            sync_hotbar(c, p);
        }
        return true;
    }

    let eye_off = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let pdim = p.dim;
    var fx, fy, fz, fblk, found = fluid::raycast_source_dim(w, pdim, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if !found && has_block {
        let cb = world::get_block_dim(w, pdim, bx, by, bz);
        if cb == blocks::WATER || cb == blocks::LAVA {
            fx = bx; fy = by; fz = bz; fblk = cb; found = true;
        } else {
            let ox, oy, oz = java_offset_by_face(bx, by, bz, face);
            let ab = world::get_block_dim(w, pdim, ox, oy, oz);
            if ab == blocks::WATER || ab == blocks::LAVA {
                fx = ox; fy = oy; fz = oz; fblk = ab; found = true;
            }
        }
    }
    if !found { return false; }
    let reach_ok = anticheat::check_player_block_reach_dim_eye(
        p.dim, p.x, p.y, p.z, eye_off, pdim, fx, fy, fz, p.gamemode == GM_CREATIVE, p.ac_profile,
    );
    if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockBreak, p.username, fx, fy, fz, fblk) {
        var rb: u8[>..] = [];
        java_packets::encode_block_update(rb, fx, fy, fz, fblk);
        send_conn(c, rb);
        return true;
    }
    world::set_block_dim(w, pdim, fx, fy, fz, blocks::AIR);
    broadcast_block_update_dim(s, pmgr, pdim, fx, fy, fz, blocks::AIR);
    var fsnd: u8[>..] = [];
    let fsname: const u8[:] = if fblk == blocks::LAVA { "minecraft:item.bucket.fill_lava" } else { "minecraft:item.bucket.fill" };
    java_packets::encode_sound(fsnd, fsname, SOUND_CAT_BLOCKS, fx + 0.5, fy + 0.5, fz + 0.5, 1.0, 1.0, 0);
    broadcast_play_dim(s, pmgr, pdim, fsnd);
    if p.gamemode != GM_CREATIVE {
        let filled_id = item::id_by_name(if fblk == blocks::LAVA { "minecraft:lava_bucket" } else { "minecraft:water_bucket" });
        if p.inventory[slot].count <= 1 {
            p.inventory[slot] = item::ItemStack { item_id: filled_id, count: 1 };
        } else {
            p.inventory[slot].count--;
            let filled_st = item::ItemStack { item_id: filled_id, count: 1 };
            if !player::give_item(p, filled_st) {
                let _ = drops::spawn_dim(drop_store, pdim, p.x, p.y + 0.5, p.z, filled_st);
            }
        }
        sync_hotbar(c, p);
    }
    return true;
}
