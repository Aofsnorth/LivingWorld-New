// Bedrock Edition Protocol 2225 ClickBlock dispatch and block placement handlers.
namespace bedrock_proto;

import core.access;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import entity.mob;
import entity.combat_sim;
import gameplay.container;
import gameplay.anticheat;
import gameplay.permission;
import plugin.plugin;
import world.world;
import world.redstone;
import entity.player;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_blocks_rules;
import protocol.bedrock.play_blocks_items;
import protocol.bedrock.play_blocks_interact;

struct BedrockClickDedup {
    tick:  i64 = -1,
    bx:    i32 = 0,
    by:    i32 = 0,
    bz:    i32 = 0,
    face:  i32 = -1,
    py_cm: i32 = 0,
}

var g_bedrock_last_click: BedrockClickDedup[32] = [BedrockClickDedup {}; 32];

// Module-level reusable scratch buffers for zero-allocation Bedrock block-placement paths.
const BEDROCK_DEFAULT_SPAWN_PROTECTION: i32 = 16;

var g_bblk_bname: u8[>..] = [];
var g_bblk_psnd:  u8[>..] = [];
var g_bblk_spawn_perms = permission::Engine {};

// Vanilla DedicatedServer.isUnderSpawnProtection via shared permission::Engine SSoT
// (Overworld only; disabled when radius <= 0, no ops exist, or player has op_level >= 1).
fn is_bedrock_spawn_protected_with_perms(
    w:        world::World&,
    perms:    permission::Engine&,
    dim:      i32,
    username: const u8[:],
    bx:       i32,
    bz:       i32,
    radius:   i32,
) -> bool {
    return permission::is_protected_spawn_block_in_dim(
        perms,
        username,
        dim,
        bx,
        bz,
        w.spawn_x,
        w.spawn_z,
        radius,
    );
}

fn sync_bedrock_spawn_perms_from_ops() {
    g_bblk_spawn_perms.users.clear();
    for entry in access::g_ops.entries {
        if entry.len > 0 {
            permission::set_op(g_bblk_spawn_perms, entry, true);
        }
    }
}

// Mirrors Java play_world_place.goose::is_java_spawn_protected (BH-R1-006 / ICR-PL08-03):
// projects access::g_ops into a hoisted scratch Engine and delegates rule evaluation to
// permission::is_protected_spawn_block_in_dim.
fn is_bedrock_spawn_protected(
    w:        world::World&,
    dim:      i32,
    username: const u8[:],
    bx:       i32,
    bz:       i32,
) -> bool {
    if BEDROCK_DEFAULT_SPAWN_PROTECTION <= 0 || dim != world::DIM_OVERWORLD { return false; }
    if access::g_ops.entries.len == 0 { return false; }
    sync_bedrock_spawn_perms_from_ops();
    return is_bedrock_spawn_protected_with_perms(
        w,
        g_bblk_spawn_perms,
        dim,
        username,
        bx,
        bz,
        BEDROCK_DEFAULT_SPAWN_PROTECTION,
    );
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
    var dummy_mobs = mob::Store {};
    handle_bedrock_click_block(s, peer_idx, pidx, bx, by, bz, face, hotbar_slot, w, pmgr, drop_store, dummy_mobs, containers);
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
    mobs:        mob::Store&,
    containers:  container::Store&,
) {
    sync_bedrock_spawn_perms_from_ops();
    handle_bedrock_click_block_with_perms(
        s,
        peer_idx,
        pidx,
        bx,
        by,
        bz,
        face,
        hotbar_slot,
        w,
        pmgr,
        drop_store,
        mobs,
        containers,
        g_bblk_spawn_perms,
        BEDROCK_DEFAULT_SPAWN_PROTECTION,
    );
}

fn handle_bedrock_click_block_with_perms(
    s:                Server&,
    peer_idx:         i64,
    pidx:             i64,
    bx:               i32,
    by:               i32,
    bz:               i32,
    face:             i32,
    hotbar_slot:      i32,
    w:                world::World&,
    pmgr:             player::Manager&,
    drop_store:       drops::Store&,
    mobs:             mob::Store&,
    containers:       container::Store&,
    perms:            permission::Engine&,
    spawn_protection: i32,
) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let gm = pmgr.players[pidx].gamemode;
    if !pmgr.players[pidx].alive || pmgr.players[pidx].health <= 0.0 || gm == 3 {
        return;
    }

    // Deduplicate same-tick identical ClickBlock triggers (e.g. PlayerAuthInput + legacy InventoryTransaction)
    // so rapid placement does not double-trigger a failed placement rollback.
    if peer_idx >= 0 && peer_idx < 32 {
        let cur_py_cm = (pmgr.players[pidx].y * 100.0) as! i32;
        let prev = g_bedrock_last_click[peer_idx];
        if prev.tick == w.age && prev.bx == bx && prev.by == by && prev.bz == bz && prev.face == face && prev.py_cm == cur_py_cm {
            return;
        }
        g_bedrock_last_click[peer_idx] = BedrockClickDedup {
            tick:  w.age,
            bx:    bx,
            by:    by,
            bz:    bz,
            face:  face,
            py_cm: cur_py_cm,
        };
    }

    let pdim = pmgr.players[pidx].dim;
    let min_y = bedrock_dim_min_y(pdim);
    let max_y = bedrock_dim_max_y(pdim);
    let clicked_in_y = by >= min_y && by <= max_y;
    let target_blk = if clicked_in_y { world::get_block_dim(w, pdim, bx, by, bz) } else { blocks::AIR };
    if clicked_in_y && try_open_bedrock_container_or_bed(s, peer_idx, pidx, bx, by, bz, target_blk, w, pmgr, containers) {
        return;
    }

    let hslot: i64 = if hotbar_slot >= 0 && hotbar_slot < 9 { hotbar_slot } else { pmgr.players[pidx].selected_slot };
    let valid_hslot = hslot >= 0 && hslot < 9;
    let has_held_item = valid_hslot && !item::is_empty(pmgr.players[pidx].inventory[hslot]);
    let allow_block_interact = !pmgr.players[pidx].sneaking || !has_held_item;

    if clicked_in_y && try_interact_bedrock_block_with_mobs(s, peer_idx, pidx, bx, by, bz, face, hslot, has_held_item, allow_block_interact, target_blk, w, pmgr, drop_store, mobs, containers) {
        return;
    }
    if !valid_hslot {
        return;
    }

    if clicked_in_y && target_blk == blocks::TNT {
        let held_ign = pmgr.players[pidx].inventory[hslot];
        if !item::is_empty(held_ign) {
            let flint_id = item::id_by_name("minecraft:flint_and_steel");
            let fire_id = item::id_by_name("minecraft:fire_charge");
            let is_flint = flint_id != item::ITEM_AIR && held_ign.item_id == flint_id;
            let is_fire_charge = fire_id != item::ITEM_AIR && held_ign.item_id == fire_id;
            if is_flint || is_fire_charge {
                if gm == 2 {
                    resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
                    resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                    return;
                }
                let tnt_reach_ok = anticheat::check_player_block_reach_dim_eye(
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
                    bx,
                    by,
                    bz,
                    gm == 1,
                    pmgr.players[pidx].ac_profile,
                );
                if !tnt_reach_ok
                    || is_bedrock_spawn_protected_with_perms(w, perms, pdim, pmgr.players[pidx].username, bx, bz, spawn_protection) {
                    resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
                    resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                    return;
                }
                let _ = combat_sim::spawn_primed_tnt_default_dim(combat_sim::g_primed_tnt, w, pdim, bx, by, bz);
                emit_block_change_dim(s, pdim, bx, by, bz, blocks::AIR);
                broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
                if gm != 1 {
                    if is_fire_charge {
                        if pmgr.players[pidx].inventory[hslot].count > 0 {
                            pmgr.players[pidx].inventory[hslot].count--;
                            if pmgr.players[pidx].inventory[hslot].count == 0 {
                                pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                                broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
                            }
                            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                        }
                    } else if is_flint {
                        let broke = item::damage_stack(pmgr.players[pidx].inventory[hslot], 1, 0, w.rng_state);
                        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                        if broke {
                            g_bblk_psnd.clear();
                            bedrock_packets::encode_play_sound(
                                g_bblk_psnd,
                                "random.break",
                                pmgr.players[pidx].x as f32,
                                (pmgr.players[pidx].y + 1.0) as f32,
                                pmgr.players[pidx].z as f32,
                                1.0,
                                0.9,
                            );
                            broadcast_game_packet_dim(s, pdim, g_bblk_psnd);
                            broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
                        }
                    }
                }
                return;
            }
        }
    }
    if try_place_bedrock_minecart(s, peer_idx, pidx, hslot, bx, by, bz, w, pmgr) {
        return;
    }
    if try_use_bedrock_spawn_egg(s, peer_idx, pidx, hslot, bx, by, bz, face, w, pmgr, mobs) {
        return;
    }
    if try_use_bedrock_bucket(s, peer_idx, pidx, hslot, true, bx, by, bz, face, w, pmgr, drop_store) {
        return;
    }

    let held = pmgr.players[pidx].inventory[hslot];
    let base_place = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
    if base_place != blocks::AIR {
        g_bblk_bname.clear();
        blocks::append_name(base_place, g_bblk_bname);
        if gm == 2 {
            if clicked_in_y {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
            }
            let rox, roy, roz, rok = try_offset_block_by_face(bx, by, bz, face);
            if rok && roy >= min_y && roy <= max_y {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, rox, roy, roz);
                if (is_door_name(g_bblk_bname) || blocks::is_double_plant(base_place)) && roy < max_y {
                    resync_block_to_peer_dim(s, peer_idx, w, pdim, rox, roy + 1, roz);
                }
            }
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return;
        }
        // 1. Try double-slab merge on clicked block first
        let merged = if clicked_in_y { blocks::try_merge_double_slab(target_blk, g_bblk_bname, face, 0.5) } else { -1 };
        if merged >= 0 {
            let merged_u16 = merged as u16;
            let slab_reach_ok = anticheat::check_player_block_reach_dim_eye(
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
                bx,
                by,
                bz,
                gm == 1,
                pmgr.players[pidx].ac_profile,
            );
            if !slab_reach_ok
                || is_bedrock_spawn_protected_with_perms(w, perms, pdim, pmgr.players[pidx].username, bx, bz, spawn_protection)
                || !player::can_place_block_at_dim(pmgr, pdim, bx, by, bz, merged_u16)
                || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, bx, by, bz, merged_u16) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            world::set_block_dim(w, pdim, bx, by, bz, merged_u16);
            emit_block_change_dim(s, pdim, bx, by, bz, merged_u16);
            g_bblk_psnd.clear();
            bedrock_packets::encode_play_sound(g_bblk_psnd, bedrock_packets::place_sound_for_block(g_bblk_bname), bx + 0.5, by + 0.5, bz + 0.5, 1.0, 0.79);
            send_reliable(s, peer_idx, g_bblk_psnd);
            broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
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
        var offset_ok = true;
        if clicked_in_y && g_bblk_bname == "minecraft:lily_pad" && blocks::is_water(target_blk) && !blocks::is_waterlogged(target_blk) {
            if by == BLK_I32_MAX {
                offset_ok = false;
            } else {
                py = by + 1;
            }
        } else if !blocks::is_replaceable(target_blk) {
            let ox, oy, oz, ok = try_offset_block_by_face(bx, by, bz, face);
            px = ox;
            py = oy;
            pz = oz;
            offset_ok = ok;
        }
        if !offset_ok || py < min_y || py > max_y {
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return;
        }
        let is_door = is_door_name(g_bblk_bname);
        if is_bedrock_spawn_protected_with_perms(w, perms, pdim, pmgr.players[pidx].username, px, pz, spawn_protection) {
            resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
            if (bx != px || by != py || bz != pz) && clicked_in_y {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
            }
            if (is_door || blocks::is_double_plant(base_place)) && py < max_y {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py + 1, pz);
            }
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return;
        }
        let existing = world::get_block_dim(w, pdim, px, py, pz);
        if blocks::is_replaceable(existing) {
            let resolved = blocks::resolve_placement_state(
                g_bblk_bname,
                pmgr.players[pidx].yaw,
                pmgr.players[pidx].pitch,
                face,
                0.5,
                0.5,
                0.5,
            );
            let place_id = if resolved != blocks::AIR { resolved } else { base_place };
            if !can_place_vanilla_block_dim(w, pdim, px, py, pz, face, g_bblk_bname, place_id, existing) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
                if (is_door || blocks::is_double_plant(place_id)) && py < max_y {
                    resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py + 1, pz);
                }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            var door_upper_id: u16 = blocks::AIR;
            if is_door {
                let below = if py > min_y { world::get_block_dim(w, pdim, px, py - 1, pz) } else { blocks::AIR };
                let support_ok = py > min_y && is_solid_top_support(below);
                let above_ok = py < max_y && blocks::is_replaceable(world::get_block_dim(w, pdim, px, py + 1, pz));
                door_upper_id = resolve_door_upper_state(place_id);
                if !support_ok || !above_ok || door_upper_id == blocks::AIR {
                    resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
                    if py < max_y { resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py + 1, pz); }
                    resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                    return;
                }
            }
            let place_reach_ok = anticheat::check_player_block_reach_dim_eye(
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
                gm == 1,
                pmgr.players[pidx].ac_profile,
            );
            let upper_place_ok = !is_door || player::can_place_block_at_dim(pmgr, pdim, px, py + 1, pz, door_upper_id);
            if !place_reach_ok
                || !player::can_place_block_at_dim(pmgr, pdim, px, py, pz, place_id)
                || !upper_place_ok
                || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, px, py, pz, place_id) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
                if is_door && py < max_y { resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py + 1, pz); }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            world::set_block_dim(w, pdim, px, py, pz, place_id);
            emit_block_change_dim(s, pdim, px, py, pz, place_id);
            if s.udp_fd < 0 {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
            }
            if g_bblk_bname == "minecraft:furnace" {
                let _ = container::ensure_furnace_kind_dim(containers, pdim, px, py, pz, container::FurnaceKind.Regular);
            } else if g_bblk_bname == "minecraft:blast_furnace" {
                let _ = container::ensure_furnace_kind_dim(containers, pdim, px, py, pz, container::FurnaceKind.BlastFurnace);
            } else if g_bblk_bname == "minecraft:smoker" {
                let _ = container::ensure_furnace_kind_dim(containers, pdim, px, py, pz, container::FurnaceKind.Smoker);
            } else if g_bblk_bname == "minecraft:chest" || g_bblk_bname == "minecraft:trapped_chest" || g_bblk_bname == "minecraft:barrel" {
                let _ = container::ensure_chest_dim(containers, pdim, px, py, pz);
                if g_bblk_bname == "minecraft:chest" || g_bblk_bname == "minecraft:trapped_chest" {
                    let pidx_pair = find_matching_bedrock_chest_partner_dim(w, pdim, containers, px, py, pz, g_bblk_bname);
                    if pidx_pair >= 0 {
                        let ptx = containers.chests[pidx_pair].x;
                        let pty = containers.chests[pidx_pair].y;
                        let ptz = containers.chests[pidx_pair].z;
                        let self_lead = px < ptx || (px == ptx && pz < ptz);
                        g_bblk_psnd.clear();
                        bedrock_packets::encode_chest_pair_block_actor_data(g_bblk_psnd, px, py, pz, ptx, ptz, self_lead);
                        broadcast_game_packet_dim(s, pdim, g_bblk_psnd);
                        g_bblk_psnd.clear();
                        bedrock_packets::encode_chest_pair_block_actor_data(g_bblk_psnd, ptx, pty, ptz, px, pz, !self_lead);
                        broadcast_game_packet_dim(s, pdim, g_bblk_psnd);
                    }
                }
            }
            if is_door {
                world::set_block_dim(w, pdim, px, py + 1, pz, door_upper_id);
                emit_block_change_dim(s, pdim, px, py + 1, pz, door_upper_id);
            }
            // Guaranteed place-sound + local/foreign arm swing (mirrors Go handler_packets.go)
            g_bblk_psnd.clear();
            bedrock_packets::encode_play_sound(
                g_bblk_psnd,
                bedrock_packets::place_sound_for_block(g_bblk_bname),
                px + 0.5,
                py + 0.5,
                pz + 0.5,
                1.0,
                0.79,
            );
            send_reliable(s, peer_idx, g_bblk_psnd);
            broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
            if redstone::is_redstone_block(place_id) {
                trigger_redstone_and_tnt_dim(s, w, pmgr, pdim, px, py, pz);
            }
            if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
            }
        } else {
            resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
            if is_door && py < max_y {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py + 1, pz);
            }
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        }
    } else {
        let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
    }
}
