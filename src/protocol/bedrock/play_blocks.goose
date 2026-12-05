// Bedrock Edition Protocol 2225 ClickBlock dispatch and block placement handlers.
namespace bedrock_proto;

import gameplay.blocks;
import gameplay.item;
import entity.drops;
import entity.mob;
import entity.combat_sim;
import gameplay.container;
import gameplay.anticheat;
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
var g_bblk_bname: u8[>..] = [];
var g_bblk_psnd:  u8[>..] = [];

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
    let target_blk = world::get_block_dim(w, pdim, bx, by, bz);
    if try_open_bedrock_container_or_bed(s, peer_idx, pidx, bx, by, bz, target_blk, w, pmgr, containers) {
        return;
    }

    let hslot: i64 = if hotbar_slot >= 0 && hotbar_slot < 9 { hotbar_slot } else { pmgr.players[pidx].selected_slot };
    let has_held_item = hslot >= 0 && hslot < 9 && !item::is_empty(pmgr.players[pidx].inventory[hslot]);
    let allow_block_interact = !pmgr.players[pidx].sneaking || !has_held_item;

    if try_interact_bedrock_block_with_mobs(s, peer_idx, pidx, bx, by, bz, face, hslot, has_held_item, allow_block_interact, target_blk, w, pmgr, drop_store, mobs, containers) {
        return;
    }

    if target_blk == blocks::TNT && hslot >= 0 && hslot < 9 {
        let held_ign = pmgr.players[pidx].inventory[hslot];
        if !item::is_empty(held_ign) {
            if held_ign.item_id == item::id_by_name("minecraft:flint_and_steel") || held_ign.item_id == item::id_by_name("minecraft:fire_charge") {
                let _ = combat_sim::spawn_primed_tnt_default_dim(combat_sim::g_primed_tnt, w, pdim, bx, by, bz);
                emit_block_change_dim(s, pdim, bx, by, bz, blocks::AIR);
                broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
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
        // 1. Try double-slab merge on clicked block first
        let merged = blocks::try_merge_double_slab(target_blk, g_bblk_bname, face, 0.5);
        if merged >= 0 {
            if !player::can_place_block_at_dim(pmgr, pdim, bx, by, bz, merged as u16) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            world::set_block_dim(w, pdim, bx, by, bz, merged as u16);
            emit_block_change_dim(s, pdim, bx, by, bz, merged as u16);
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
        if g_bblk_bname == "minecraft:lily_pad" && blocks::is_water(target_blk) && !blocks::is_waterlogged(target_blk) {
            py = by + 1;
        } else if !blocks::is_replaceable(target_blk) {
            if face == 0 { py--; }
            else if face == 1 { py++; }
            else if face == 2 { pz--; }
            else if face == 3 { pz++; }
            else if face == 4 { px--; }
            else if face == 5 { px++; }
        }
        if py < -64 || py > 319 {
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return;
        }
        let is_door = is_door_name(g_bblk_bname);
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
                if (is_door || blocks::is_double_plant(place_id)) && py + 1 <= 319 {
                    resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py + 1, pz);
                }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            var door_upper_id: u16 = blocks::AIR;
            if is_door {
                let below = if py > -64 { world::get_block_dim(w, pdim, px, py - 1, pz) } else { blocks::AIR };
                let support_ok = py > -64 && is_solid_top_support(below);
                let above_ok = py + 1 <= 319 && blocks::is_replaceable(world::get_block_dim(w, pdim, px, py + 1, pz));
                door_upper_id = resolve_door_upper_state(place_id);
                if !support_ok || !above_ok || door_upper_id == blocks::AIR {
                    resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
                    if py + 1 <= 319 { resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py + 1, pz); }
                    resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                    return;
                }
            }
            let place_reach_ok = anticheat::check_player_block_reach_dim(
                pdim,
                pmgr.players[pidx].x,
                pmgr.players[pidx].y,
                pmgr.players[pidx].z,
                pdim,
                px,
                py,
                pz,
                pmgr.players[pidx].gamemode == 1,
                pmgr.players[pidx].ac_profile,
            );
            let upper_place_ok = !is_door || player::can_place_block_at_dim(pmgr, pdim, px, py + 1, pz, door_upper_id);
            if !place_reach_ok
                || !player::can_place_block_at_dim(pmgr, pdim, px, py, pz, place_id)
                || !upper_place_ok
                || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, px, py, pz, place_id) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py, pz);
                if is_door && py + 1 <= 319 { resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py + 1, pz); }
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
            emit_block_change_dim(s, pdim, px, py, pz, existing);
            if is_door && py + 1 <= 319 {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, px, py + 1, pz);
            }
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        }
    } else {
        let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
    }
}
