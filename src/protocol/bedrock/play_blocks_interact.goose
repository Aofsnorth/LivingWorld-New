// Bedrock Edition Protocol 2225 container opening, workstations, bells, functional blocks, and redstone interactions.
namespace bedrock_proto;

import gameplay.blocks;
import gameplay.item;
import entity.drops;
import entity.mob;
import entity.combat_sim;
import gameplay.container;
import gameplay.anticheat;
import world.world;
import world.hunger;
import world.redstone;
import world.interact;
import entity.player;
import entity.sound;
import command.state.advancement;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_blocks_rules;

// Module-level reusable non-aliasing scratch buffers for Bedrock block interaction hot paths.
var g_bint_pkt:       u8[>..]  = [];
var g_bint_name:      u8[>..]  = [];
var g_bint_state:     u8[>..]  = [];
var g_bint_near_blks: u16[>..] = [];

fn find_matching_bedrock_chest_partner_dim(
    w:           world::World&,
    dim:         i32,
    containers:  container::Store&,
    bx:          i32,
    by:          i32,
    bz:          i32,
    target_name: const u8[:],
) -> i64 {
    if target_name != "minecraft:chest" && target_name != "minecraft:trapped_chest" { return -1; }
    let dxs: i32[4] = [1, -1, 0, 0];
    let dzs: i32[4] = [0, 0, 1, -1];
    for di in 4 {
        let nx = bx + dxs[di];
        let nz = bz + dzs[di];
        let pidx = container::find_chest_dim(containers, dim, nx, by, nz);
        if pidx < 0 { continue; }
        let nb = world::get_block_dim(w, dim, nx, by, nz);
        g_bint_state.clear();
        blocks::append_name(nb, g_bint_state);
        if g_bint_state == target_name {
            return pidx;
        }
    }
    return -1;
}

fn find_matching_bedrock_chest_partner(
    w:           world::World&,
    containers:  container::Store&,
    bx:          i32,
    by:          i32,
    bz:          i32,
    target_name: const u8[:],
) -> i64 {
    return find_matching_bedrock_chest_partner_dim(w, world::DIM_OVERWORLD, containers, bx, by, bz, target_name);
}

fn bint_y_in_bounds(dim: i32, y: i32) -> bool {
    if dim == world::DIM_NETHER { return y >= 0 && y <= 127; }
    if dim == world::DIM_END { return y >= 0 && y <= 255; }
    return y >= -64 && y <= 319;
}

fn bint_can_interact_block(pmgr: player::Manager&, pidx: i64, bx: i32, by: i32, bz: i32) -> bool {
    if pidx < 0 || pidx >= pmgr.players.len { return false; }
    if !pmgr.players[pidx].alive || pmgr.players[pidx].gamemode == 3 {
        return false;
    }
    let pdim = pmgr.players[pidx].dim;
    if !bint_y_in_bounds(pdim, by) {
        return false;
    }
    return anticheat::check_player_block_reach_dim_eye(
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
        pmgr.players[pidx].gamemode == 1,
        pmgr.players[pidx].ac_profile,
    );
}

fn try_open_bedrock_container_or_bed(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    bx:         i32,
    by:         i32,
    bz:         i32,
    target_blk: u16,
    w:          world::World&,
    pmgr:       player::Manager&,
    containers: container::Store&,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len { return false; }
    if !bint_can_interact_block(pmgr, pidx, bx, by, bz) { return true; }
    if pmgr.players[pidx].sneaking { return false; }
    g_bint_name.clear();
    blocks::append_name(target_blk, g_bint_name);
    let is_shulker = g_bint_name.len >= 11 && g_bint_name[g_bint_name.len - 11..] == "shulker_box";
    if target_blk == blocks::CHEST
        || g_bint_name == "minecraft:chest"
        || g_bint_name == "minecraft:trapped_chest"
        || g_bint_name == "minecraft:barrel"
        || g_bint_name == "minecraft:ender_chest"
        || is_shulker {
        let is_ender = g_bint_name == "minecraft:ender_chest";
        if is_ender {
            s.peers[peer_idx].open_window_id = WINDOW_ID_CHEST;
            s.peers[peer_idx].open_container_type = CONTAINER_TYPE_CHEST;
            s.peers[peer_idx].open_is_ender_chest = true;
            s.peers[peer_idx].open_partner_checked = true;
            s.peers[peer_idx].open_has_partner = false;
            s.peers[peer_idx].open_bx = bx;
            s.peers[peer_idx].open_by = by;
            s.peers[peer_idx].open_bz = bz;
            record_peer_open_dim(s, peer_idx, pmgr.players[pidx].dim);
            resync_block_to_peer_dim(s, peer_idx, w, pmgr.players[pidx].dim, bx, by, bz);
            g_bint_pkt.clear();
            bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_CHEST, CONTAINER_TYPE_CHEST, bx, by, bz, -1);
            send_reliable(s, peer_idx, g_bint_pkt);
            var e_ids: u16[27] = [0; 27];
            var e_cnt: u8[27]  = [0; 27];
            var e_dmg: i16[27] = [0; 27];
            for si in 27 {
                let st = pmgr.players[pidx].ender_chest[si];
                e_ids[si] = st.item_id;
                e_cnt[si] = st.count;
                e_dmg[si] = st.durability;
            }
            g_bint_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_bint_pkt, WINDOW_ID_CHEST, e_ids, e_cnt, e_dmg, BEDROCK_SLOT_CHEST_BASE as i32);
            send_reliable(s, peer_idx, g_bint_pkt);
            return true;
        }
        let existed = container::find_chest_dim(containers, pmgr.players[pidx].dim, bx, by, bz) >= 0;
        let cidx = container::ensure_chest_dim(containers, pmgr.players[pidx].dim, bx, by, bz);
        if !existed && !is_shulker {
            g_bint_near_blks.clear();
            var dy: i32 = -2;
            while dy <= 1 {
                var dz: i32 = -2;
                while dz <= 2 {
                    var dx: i32 = -2;
                    while dx <= 2 {
                        if dx != 0 || dy != 0 || dz != 0 {
                            g_bint_near_blks.push(world::get_block_dim(w, pmgr.players[pidx].dim, bx + dx, by + dy, bz + dz));
                        }
                        dx++;
                    }
                    dz++;
                }
                dy++;
            }
            let skind = container::classify_structure_chest_kind(g_bint_near_blks, by);
            container::populate_structure_chest_loot(containers.chests[cidx], skind, w.seed as! u64);
            containers.dirty = true;
        }
        let is_chest_block = target_blk == blocks::CHEST
            || g_bint_name == "minecraft:chest"
            || g_bint_name == "minecraft:trapped_chest";
        let partner_idx: i64 = if is_chest_block {
            find_matching_bedrock_chest_partner_dim(w, pmgr.players[pidx].dim, containers, bx, by, bz, g_bint_name)
        } else {
            -1
        };
        s.peers[peer_idx].open_window_id = WINDOW_ID_CHEST;
        // Bedrock ContainerOpen (0x2E) uses CONTAINER_TYPE_CHEST (0) for shulker boxes;
        // bedrock_packets::CONTAINER_SHULKER_BOX (30) is an ItemStackRequest ContainerEnumName only.
        s.peers[peer_idx].open_container_type = CONTAINER_TYPE_CHEST;
        s.peers[peer_idx].open_is_ender_chest = false;
        s.peers[peer_idx].open_partner_checked = true;
        s.peers[peer_idx].open_has_partner = partner_idx >= 0;
        if partner_idx >= 0 {
            s.peers[peer_idx].open_partner_bx = containers.chests[partner_idx].x;
            s.peers[peer_idx].open_partner_by = containers.chests[partner_idx].y;
            s.peers[peer_idx].open_partner_bz = containers.chests[partner_idx].z;
        }
        s.peers[peer_idx].open_bx = bx;
        s.peers[peer_idx].open_by = by;
        s.peers[peer_idx].open_bz = bz;
        record_peer_open_dim(s, peer_idx, pmgr.players[pidx].dim);
        resync_block_to_peer_dim(s, peer_idx, w, pmgr.players[pidx].dim, bx, by, bz);
        if partner_idx >= 0 {
            let ptx = containers.chests[partner_idx].x;
            let pty = containers.chests[partner_idx].y;
            let ptz = containers.chests[partner_idx].z;
            let self_lead = bx < ptx || (bx == ptx && bz < ptz);
            g_bint_pkt.clear();
            bedrock_packets::encode_chest_pair_block_actor_data(g_bint_pkt, bx, by, bz, ptx, ptz, self_lead);
            send_reliable(s, peer_idx, g_bint_pkt);
            g_bint_pkt.clear();
            bedrock_packets::encode_chest_pair_block_actor_data(g_bint_pkt, ptx, pty, ptz, bx, bz, !self_lead);
            send_reliable(s, peer_idx, g_bint_pkt);
        }
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_CHEST, CONTAINER_TYPE_CHEST, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        g_bint_pkt.clear();
        if partner_idx >= 0 {
            var d_ids: u16[54] = [0; 54];
            var d_cnt: u8[54]  = [0; 54];
            var d_dmg: i16[54] = [0; 54];
            for si in 54 {
                let st = container::double_chest_get_slot(containers, cidx, partner_idx, si as i32);
                d_ids[si] = st.item_id;
                d_cnt[si] = st.count;
                d_dmg[si] = st.durability;
            }
            bedrock_packets::encode_inventory_content_damaged(g_bint_pkt, WINDOW_ID_CHEST, d_ids, d_cnt, d_dmg, BEDROCK_SLOT_CHEST_BASE as i32);
        } else {
            var c_ids: u16[27] = [0; 27];
            var c_cnt: u8[27]  = [0; 27];
            var c_dmg: i16[27] = [0; 27];
            for si in 27 {
                let st = containers.chests[cidx].slots[si];
                c_ids[si] = st.item_id;
                c_cnt[si] = st.count;
                c_dmg[si] = st.durability;
            }
            bedrock_packets::encode_inventory_content_damaged(g_bint_pkt, WINDOW_ID_CHEST, c_ids, c_cnt, c_dmg, BEDROCK_SLOT_CHEST_BASE as i32);
        }
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }
    if target_blk == blocks::CRAFTING_TABLE || g_bint_name == "minecraft:crafting_table" {
        s.peers[peer_idx].inv_opened = true;
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_CRAFTING, CONTAINER_TYPE_WORKBENCH, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }
    if target_blk == blocks::FURNACE
        || target_blk == blocks::FURNACE_LIT
        || g_bint_name == "minecraft:furnace"
        || g_bint_name == "minecraft:blast_furnace"
        || g_bint_name == "minecraft:smoker" {
        let fkind = if g_bint_name == "minecraft:blast_furnace" {
            container::FurnaceKind.BlastFurnace
        } else if g_bint_name == "minecraft:smoker" {
            container::FurnaceKind.Smoker
        } else {
            container::FurnaceKind.Regular
        };
        let ctype: u8 = if g_bint_name == "minecraft:blast_furnace" {
            CONTAINER_TYPE_BLAST_FURNACE
        } else if g_bint_name == "minecraft:smoker" {
            CONTAINER_TYPE_SMOKER
        } else {
            CONTAINER_TYPE_FURNACE
        };
        let fidx = container::ensure_furnace_kind_dim(containers, pmgr.players[pidx].dim, bx, by, bz, fkind);
        s.peers[peer_idx].open_window_id = WINDOW_ID_FURNACE;
        s.peers[peer_idx].open_container_type = ctype;
        s.peers[peer_idx].open_is_ender_chest = false;
        s.peers[peer_idx].open_partner_checked = false;
        s.peers[peer_idx].open_has_partner = false;
        s.peers[peer_idx].open_bx = bx;
        s.peers[peer_idx].open_by = by;
        s.peers[peer_idx].open_bz = bz;
        record_peer_open_dim(s, peer_idx, pmgr.players[pidx].dim);
        resync_block_to_peer_dim(s, peer_idx, w, pmgr.players[pidx].dim, bx, by, bz);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_FURNACE, ctype, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        let f = containers.furnaces[fidx];
        var f_ids: u16[3] = [f.input.item_id, f.fuel.item_id, f.output.item_id];
        var f_cnt: u8[3]  = [f.input.count, f.fuel.count, f.output.count];
        g_bint_pkt.clear();
        bedrock_packets::encode_inventory_content(g_bint_pkt, WINDOW_ID_FURNACE, f_ids, f_cnt, BEDROCK_SLOT_FURNACE_INPUT as i32);
        send_reliable(s, peer_idx, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_set_data(g_bint_pkt, WINDOW_ID_FURNACE, 0, f.cook_ticks);
        send_reliable(s, peer_idx, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_set_data(g_bint_pkt, WINDOW_ID_FURNACE, 1, f.burn_ticks);
        send_reliable(s, peer_idx, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_set_data(g_bint_pkt, WINDOW_ID_FURNACE, 2, f.burn_max);
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }
    if player::is_bed_block(target_blk) {
        let pdim = pmgr.players[pidx].dim;
        if pdim != world::DIM_OVERWORLD {
            // Nether/End beds fall through to try_interact_bedrock_block_with_mobs for vanilla explosion.
            return false;
        }
        // Canonical helper wraps w.daytime modulo world::DAY_LENGTH_TICKS (including negative values)
        // and enforces vanilla Clear/Rain/Thunder sleep windows.
        let is_night = world::can_sleep(w);
        let prev_has_rp = pmgr.players[pidx].has_respawn_point;
        let prev_rdim = pmgr.players[pidx].respawn_dim;
        let prev_rx = pmgr.players[pidx].respawn_x;
        let prev_ry = pmgr.players[pidx].respawn_y;
        let prev_rz = pmgr.players[pidx].respawn_z;
        let _ = player::start_sleep(pmgr.players[pidx], bx, by, bz, target_blk, is_night);
        let target_rx: f64 = bx + 0.5;
        let target_ry: f64 = by + 1.0;
        let target_rz: f64 = bz + 0.5;
        let respawn_changed = pmgr.players[pidx].has_respawn_point
            && pmgr.players[pidx].respawn_dim == world::DIM_OVERWORLD
            && pmgr.players[pidx].respawn_x == target_rx
            && pmgr.players[pidx].respawn_y == target_ry
            && pmgr.players[pidx].respawn_z == target_rz
            && (!prev_has_rp
                || prev_rdim != world::DIM_OVERWORLD
                || prev_rx != target_rx
                || prev_ry != target_ry
                || prev_rz != target_rz);
        if respawn_changed {
            g_bint_pkt.clear();
            bedrock_packets::encode_text(g_bint_pkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", "Respawn point set");
            send_reliable(s, peer_idx, g_bint_pkt);
        }
        return true;
    }
    return false;
}

fn try_interact_bedrock_block(
    s:                    Server&,
    peer_idx:             i64,
    pidx:                 i64,
    bx:                   i32,
    by:                   i32,
    bz:                   i32,
    face:                 i32,
    hslot:                i64,
    has_held_item:        bool,
    allow_block_interact: bool,
    target_blk:           u16,
    w:                    world::World&,
    pmgr:                 player::Manager&,
    drop_store:           drops::Store&,
    containers:           container::Store&,
) -> bool {
    var empty_mobs = mob::Store {};
    return try_interact_bedrock_block_with_mobs(
        s, peer_idx, pidx, bx, by, bz, face, hslot, has_held_item, allow_block_interact, target_blk, w, pmgr, drop_store, empty_mobs, containers,
    );
}

fn try_interact_bedrock_block_with_mobs(
    s:                    Server&,
    peer_idx:             i64,
    pidx:                 i64,
    bx:                   i32,
    by:                   i32,
    bz:                   i32,
    face:                 i32,
    hslot:                i64,
    has_held_item:        bool,
    allow_block_interact: bool,
    target_blk:           u16,
    w:                    world::World&,
    pmgr:                 player::Manager&,
    drop_store:           drops::Store&,
    mobs:                 mob::Store&,
    containers:           container::Store&,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len { return false; }
    if !bint_can_interact_block(pmgr, pidx, bx, by, bz) { return true; }
    if !allow_block_interact { return false; }
    // Ring Bell (BlockEvent + Bell BlockActorData + sound + crossplay relay)
    if redstone::is_bell(target_blk) {
        var bell_dir: i32 = if face >= 2 && face <= 5 { face } else { 2 };
        if face < 2 || face > 5 {
            g_bint_state.clear();
            blocks::append_canonical_state(target_blk, g_bint_state);
            if name_contains(g_bint_state, "facing=south") { bell_dir = 3; }
            else if name_contains(g_bint_state, "facing=west") { bell_dir = 4; }
            else if name_contains(g_bint_state, "facing=east") { bell_dir = 5; }
        }
        let bell_dim = pmgr.players[pidx].dim;
        g_bint_pkt.clear();
        bedrock_packets::encode_block_event(g_bint_pkt, bx, by, bz, bedrock_packets::BLOCK_EVENT_BELL_RING, bell_dir);
        broadcast_game_packet_dim(s, bell_dim, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_bell_block_actor_data(g_bint_pkt, bx, by, bz, bell_dir);
        broadcast_game_packet_dim(s, bell_dim, g_bint_pkt);
        g_bint_pkt.clear();
        bedrock_packets::encode_play_sound(g_bint_pkt, "block.bell.hit", bx + 0.5, by + 0.5, bz + 0.5, 2.0, 1.0);
        broadcast_game_packet_dim(s, bell_dim, g_bint_pkt);
        broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
        if s.pending_effects.len < 32 {
            s.pending_effects.push(BedrockEffectRelay { kind: 4, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: bell_dir, dim: bell_dim });
        }
        return true;
    }

    g_bint_name.clear();
    blocks::append_name(target_blk, g_bint_name);
    if g_bint_name == "minecraft:enchanting_table" {
        s.peers[peer_idx].inv_opened = true;
        s.peers[peer_idx].open_window_id = WINDOW_ID_WORKSTATION;
        s.peers[peer_idx].open_container_type = CONTAINER_TYPE_ENCHANTMENT;
        s.peers[peer_idx].open_bx = bx;
        s.peers[peer_idx].open_by = by;
        s.peers[peer_idx].open_bz = bz;
        s.peers[peer_idx].open_is_ender_chest = false;
        s.peers[peer_idx].open_partner_checked = false;
        s.peers[peer_idx].open_has_partner = false;
        record_peer_open_dim(s, peer_idx, pmgr.players[pidx].dim);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_WORKSTATION, CONTAINER_TYPE_ENCHANTMENT, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }
    let _, ws_btype, _, is_ws = interact::workstation_menu_info(g_bint_name);
    if is_ws {
        s.peers[peer_idx].inv_opened = true;
        s.peers[peer_idx].open_window_id = WINDOW_ID_WORKSTATION;
        s.peers[peer_idx].open_container_type = ws_btype;
        s.peers[peer_idx].open_bx = bx;
        s.peers[peer_idx].open_by = by;
        s.peers[peer_idx].open_bz = bz;
        s.peers[peer_idx].open_is_ender_chest = false;
        s.peers[peer_idx].open_partner_checked = false;
        s.peers[peer_idx].open_has_partner = false;
        record_peer_open_dim(s, peer_idx, pmgr.players[pidx].dim);
        g_bint_pkt.clear();
        bedrock_packets::encode_container_open(g_bint_pkt, WINDOW_ID_WORKSTATION, ws_btype, bx, by, bz, -1);
        send_reliable(s, peer_idx, g_bint_pkt);
        return true;
    }

    g_bint_name.clear();
    blocks::append_name(target_blk, g_bint_name);
    let held_id: u16 = if has_held_item && hslot >= 0 && hslot < 9 { pmgr.players[pidx].inventory[hslot].item_id } else { item::ITEM_AIR };
    let pdim = pmgr.players[pidx].dim;
    let bc_before = w.block_changes.len;
    // interact_functional_blocks_part3 calls interact_bed with DIM_OVERWORLD; dispatch Nether/End beds with pdim directly.
    let fres = if pdim != world::DIM_OVERWORLD && player::is_bed_block(target_blk) {
        interact::interact_bed(w, pdim, bx, by, bz)
    } else {
        interact::interact_functional_block_dim(
            w,
            pdim,
            bx,
            by,
            bz,
            held_id,
            pmgr.players[pidx].hunger_state.food,
            pmgr.players[pidx].gamemode == 1,
            false,
        )
    };
    if fres.handled {
        if fres.block_changed {
            emit_block_change_dim(s, pdim, bx, by, bz, fres.new_state);
            if g_bint_name == "minecraft:campfire" || g_bint_name == "minecraft:soul_campfire" {
                let _ = container::campfire_set_lit_dim(containers, pdim, bx, by, bz, redstone::get_prop_bool(fres.new_state, "lit"));
            }
        }
        if fres.has_second_block {
            emit_block_change_dim(s, pdim, fres.second_x, fres.second_y, fres.second_z, fres.second_state);
        }
        // Sync extra world block changes (such as the 3x3 End Portal interior placed on ring ignition).
        let bc_after_interact = w.block_changes.len;
        for bci in bc_before..bc_after_interact {
            let bc = w.block_changes[bci];
            if bc.dim != pdim { continue; }
            if fres.block_changed && bc.x == bx && bc.y == by && bc.z == bz { continue; }
            if fres.has_second_block && bc.x == fres.second_x && bc.y == fres.second_y && bc.z == fres.second_z { continue; }
            emit_block_change_dim(s, pdim, bc.x, bc.y, bc.z, bc.new_state);
        }
        if fres.has_sound && fres.bedrock_sound.len > 0 {
            g_bint_pkt.clear();
            bedrock_packets::encode_play_sound(g_bint_pkt, fres.bedrock_sound, bx + 0.5, by + 0.5, bz + 0.5, fres.sound_volume, fres.sound_pitch);
            broadcast_game_packet_dim(s, pdim, g_bint_pkt);
        }
        if fres.add_food > 0 {
            hunger::eat(pmgr.players[pidx].hunger_state, fres.add_food, fres.add_saturation);
            sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, false, true);
        }
        if fres.set_respawn {
            pmgr.players[pidx].has_respawn_point = true;
            pmgr.players[pidx].respawn_dim = pdim;
            pmgr.players[pidx].respawn_x = bx + 0.5;
            pmgr.players[pidx].respawn_y = by + 1.0;
            pmgr.players[pidx].respawn_z = bz + 0.5;
        }
        if fres.chat_message.len > 0 {
            g_bint_pkt.clear();
            bedrock_packets::encode_text(g_bint_pkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", fres.chat_message);
            send_reliable(s, peer_idx, g_bint_pkt);
        }
        if fres.anger_bees {
            mob::queue_bee_hive_anger_dim(pdim, bx, by, bz, pmgr.players[pidx].entity_id, 2);
        }
        if fres.safely_harvested_honey {
            let hidx = command::find_advancement_index("minecraft:husbandry/safely_harvest_honey");
            if hidx >= 0 {
                let hlo, hhi = command::adv_bit_at(hidx);
                let _ = command::adv_apply_masks(command::g_advancements, pmgr.players[pidx].username, hlo, hhi, true);
            }
        }
        var inv_dirty = false;
        if pmgr.players[pidx].gamemode != 1 && hslot >= 0 && hslot < 9 {
            if fres.replace_held_id != item::ITEM_AIR {
                if pmgr.players[pidx].inventory[hslot].count <= 1 {
                    pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                } else {
                    pmgr.players[pidx].inventory[hslot].count--;
                    let rep_st = item::ItemStack { item_id: fres.replace_held_id, count: 1 };
                    let rep_rem = player::give_item_remainder(pmgr.players[pidx], rep_st);
                    if rep_rem > 0 {
                        let p_r = pmgr.players[pidx];
                        let _ = drops::spawn_dim(drop_store, p_r.dim, p_r.x, p_r.y + 0.5, p_r.z, item::ItemStack { item_id: fres.replace_held_id, count: rep_rem });
                    }
                }
                inv_dirty = true;
            } else if fres.consume_held && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                inv_dirty = true;
            }
        }
        if fres.give_item_id != item::ITEM_AIR && fres.give_item_count > 0 {
            let gst = item::ItemStack { item_id: fres.give_item_id, count: fres.give_item_count };
            let rem = player::give_item_remainder(pmgr.players[pidx], gst);
            if rem > 0 {
                let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.8, bz + 0.5, item::ItemStack { item_id: fres.give_item_id, count: rem });
            }
            inv_dirty = true;
        }
        if inv_dirty {
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
        if fres.trigger_explosion {
            let ex:    f64 = bx + 0.5;
            let ey:    f64 = by + 0.5;
            let ez:    f64 = bz + 0.5;
            let power: f32 = if fres.explosion_power > 0.0 { fres.explosion_power } else { 5.0 };
            let bc_before_exp = w.block_changes.len;
            let eres = combat_sim::explode_detailed_dim(w, pdim, pmgr, mobs, ex, ey, ez, power, true);
            for tnt_hit in eres.tnt_ignitions {
                let _ = combat_sim::spawn_primed_tnt_chain_dim(combat_sim::g_primed_tnt, w, pdim, tnt_hit.x, tnt_hit.y, tnt_hit.z);
            }
            let bc_after_exp = w.block_changes.len;
            for bci in bc_before_exp..bc_after_exp {
                let bc = w.block_changes[bci];
                if bc.dim != pdim { continue; }
                emit_block_change_dim(s, pdim, bc.x, bc.y, bc.z, bc.new_state);
            }
            let bdim: u8 = if pdim == world::DIM_NETHER {
                bedrock_packets::BEDROCK_DIM_NETHER as u8
            } else if pdim == world::DIM_END {
                bedrock_packets::BEDROCK_DIM_END as u8
            } else {
                bedrock_packets::BEDROCK_DIM_OVERWORLD as u8
            };
            g_bint_pkt.clear();
            bedrock_packets::encode_spawn_particle_effect(
                g_bint_pkt,
                bdim,
                -1,
                ex as f32,
                ey as f32,
                ez as f32,
                "minecraft:huge_explosion_emitter",
            );
            broadcast_game_packet_dim(s, pdim, g_bint_pkt);
            if !fres.has_sound || fres.bedrock_sound.len == 0 {
                g_bint_pkt.clear();
                bedrock_packets::encode_level_sound_event(
                    g_bint_pkt,
                    "explode",
                    ex as f32,
                    ey as f32,
                    ez as f32,
                    -1,
                    "",
                    -1,
                );
                broadcast_game_packet_dim(s, pdim, g_bint_pkt);
            }
            for hi in eres.players.len {
                let hp_idx = eres.players[hi].player_idx;
                if hp_idx >= 0 && hp_idx < pmgr.players.len && pmgr.players[hp_idx].online {
                    sync_player_vitals(s, pmgr.players[hp_idx], w.age as! u64, true, true);
                }
            }
            for mi_hit in eres.mobs.len {
                let mh = eres.mobs[mi_hit];
                if mh.damage <= 0.0 || mh.mob_idx < 0 || mh.mob_idx >= mobs.mobs.len { continue; }
                let m .= mobs.mobs[mh.mob_idx];
                if m.entity_id != mh.entity_id || m.dim != pdim { continue; }
                g_bint_pkt.clear();
                bedrock_packets::encode_actor_event(g_bint_pkt, mh.entity_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
                broadcast_game_packet_dim(s, pdim, g_bint_pkt);
                if m.alive {
                    g_bint_pkt.clear();
                    bedrock_packets::encode_set_actor_motion(
                        g_bint_pkt,
                        mh.entity_id as! u64,
                        m.vx as f32,
                        m.vy as f32,
                        m.vz as f32,
                        w.age as! u64,
                    );
                    broadcast_game_packet_dim(s, pdim, g_bint_pkt);
                } else if !m.death_notified {
                    g_bint_pkt.clear();
                    bedrock_packets::encode_actor_event(g_bint_pkt, mh.entity_id as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
                    broadcast_game_packet_dim(s, pdim, g_bint_pkt);
                }
            }
        }
        if fres.trigger_redstone {
            trigger_redstone_and_tnt_dim(s, w, pmgr, pdim, bx, by, bz);
        }
        broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
        return true;
    }

    if (g_bint_name == "minecraft:campfire" || g_bint_name == "minecraft:soul_campfire") && held_id != item::ITEM_AIR {
        if container::campfire_add_item_dim(containers, pdim, bx, by, bz, held_id) {
            let _ = container::campfire_set_lit_dim(containers, pdim, bx, by, bz, redstone::get_prop_bool(target_blk, "lit"));
            if pmgr.players[pidx].gamemode != 1 && hslot >= 0 && hslot < 9 && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
            }
            broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
            return true;
        }
    }

    // Interact with redstone/doors/trapdoors/fence gates/levers when not sneaking with an item
    let rdim = pmgr.players[pidx].dim;
    if redstone::interact_block_dim(w, rdim, bx, by, bz) {
        let new_st = world::get_block_dim(w, rdim, bx, by, bz);
        emit_block_change_dim(s, rdim, bx, by, bz, new_st);
        g_bint_name.clear();
        blocks::append_name(new_st, g_bint_name);
        g_bint_state.clear();
        blocks::append_canonical_state(new_st, g_bint_state);
        if is_door_name(g_bint_name) {
            let other_y = if name_contains(g_bint_state, "half=lower") { by + 1 } else { by - 1 };
            if bint_y_in_bounds(rdim, other_y) {
                emit_block_change_dim(s, rdim, bx, other_y, bz, world::get_block_dim(w, rdim, bx, other_y, bz));
            }
        }
        let is_open_now = name_contains(g_bint_state, "open=true");
        let sname = sound::bedrock_door_toggle_sound(g_bint_name, is_open_now);
        if sname.len > 0 {
            g_bint_pkt.clear();
            bedrock_packets::encode_play_sound(g_bint_pkt, sname, bx + 0.5, by + 0.5, bz + 0.5, 1.0, 1.0);
            broadcast_game_packet_dim(s, rdim, g_bint_pkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(BedrockEffectRelay { kind: 5, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: new_st, dim: rdim });
            }
        }
        broadcast_player_build_swing(s, peer_idx, pmgr, pidx);
        trigger_redstone_and_tnt_dim(s, w, pmgr, rdim, bx, by, bz);
        return true;
    }
    return false;
}
