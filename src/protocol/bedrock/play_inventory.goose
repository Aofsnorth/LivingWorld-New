// Bedrock Edition Protocol 2225 inventory slot access, container moves, food consumption, and shared play helpers.
namespace bedrock_proto;

import std;
import gameplay.item;
import gameplay.container;
import gameplay.experience;
import gameplay.permission;
import gameplay.anticheat;
import entity.drops;
import entity.combat_sim;
import world.world;
import world.hunger;
import entity.player;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;

// Internal virtual slot indices unifying player inventory, cursor, crafting grid, furnace, and chest slots.
const BEDROCK_SLOT_CURSOR:         i64 = 50;
const BEDROCK_SLOT_CRAFT_BASE:     i64 = 60;
const BEDROCK_SLOT_CREATED_OUTPUT: i64 = 70;
const BEDROCK_SLOT_FURNACE_INPUT:  i64 = 80;
const BEDROCK_SLOT_FURNACE_FUEL:   i64 = 81;
const BEDROCK_SLOT_FURNACE_OUTPUT: i64 = 82;
const BEDROCK_SLOT_CHEST_BASE:     i64 = 100;

// Module-level non-aliasing scratch buffers for Bedrock inventory/play packet encoding.
var g_play_inv_anim_pkt:     u8[>..] = [];
var g_play_inv_equip_pkt:    u8[>..] = [];
var g_play_inv_block_pkt:    u8[>..] = [];
var g_play_inv_slot_pkt:     u8[>..] = [];
var g_play_inv_gamemode_pkt: u8[>..] = [];
var g_play_inv_xp_pkt:       u8[>..] = [];
var g_play_inv_vitals_pkt:   u8[>..] = [];

fn broadcast_player_swing(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    pmgr.players[pidx].pending_swing = true;
    g_play_inv_anim_pkt.clear();
    bedrock_packets::encode_animate(g_play_inv_anim_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "attack");
    let dim = if peer_idx >= 0 && peer_idx < s.peers.len { s.peers[peer_idx].current_dim } else { pmgr.players[pidx].dim };
    broadcast_game_packet_except_dim(s, dim, peer_idx, g_play_inv_anim_pkt);
}

fn broadcast_player_build_swing(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    pmgr.players[pidx].pending_swing = true;
    g_play_inv_anim_pkt.clear();
    bedrock_packets::encode_animate(g_play_inv_anim_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
    let dim = if peer_idx >= 0 && peer_idx < s.peers.len { s.peers[peer_idx].current_dim } else { pmgr.players[pidx].dim };
    broadcast_game_packet_except_dim(s, dim, peer_idx, g_play_inv_anim_pkt);
}

fn broadcast_bedrock_equipment(s: Server&, peer_idx: i64, p: player::Player&) {
    let dim = if peer_idx >= 0 && peer_idx < s.peers.len { s.peers[peer_idx].current_dim } else { p.dim };
    let hs = if p.selected_slot < 9 { p.selected_slot } else { 0 };
    let hst = p.inventory[hs];
    g_play_inv_equip_pkt.clear();
    bedrock_packets::encode_mob_equipment(g_play_inv_equip_pkt, p.entity_id as! u64, hst.item_id, hst.count, hs, hs, WINDOW_ID_INVENTORY);
    broadcast_game_packet_except_dim(s, dim, peer_idx, g_play_inv_equip_pkt);
    let off = player::offhand_item(p);
    g_play_inv_equip_pkt.clear();
    bedrock_packets::encode_mob_equipment(g_play_inv_equip_pkt, p.entity_id as! u64, off.item_id, off.count, 0, 0, WINDOW_ID_OFFHAND);
    broadcast_game_packet_except_dim(s, dim, peer_idx, g_play_inv_equip_pkt);
    g_play_inv_equip_pkt.clear();
    bedrock_packets::encode_mob_armour_equipment(
        g_play_inv_equip_pkt,
        p.entity_id as! u64,
        p.inventory[player::SLOT_HELMET].item_id,
        p.inventory[player::SLOT_CHESTPLATE].item_id,
        p.inventory[player::SLOT_LEGGINGS].item_id,
        p.inventory[player::SLOT_BOOTS].item_id,
    );
    broadcast_game_packet_except_dim(s, dim, peer_idx, g_play_inv_equip_pkt);
}

fn resync_block_to_peer_dim(
    s:        Server&,
    peer_idx: i64,
    w:        world::World&,
    dim:      i32,
    bx:       i32,
    by:       i32,
    bz:       i32,
) {
    let cur = world::get_block_dim(w, dim, bx, by, bz);
    g_play_inv_block_pkt.clear();
    bedrock_packets::encode_update_block(g_play_inv_block_pkt, bx, by, bz, cur);
    send_reliable(s, peer_idx, g_play_inv_block_pkt);
}

fn resync_block_to_peer(s: Server&, peer_idx: i64, w: world::World&, bx: i32, by: i32, bz: i32) {
    resync_block_to_peer_dim(s, peer_idx, w, world::DIM_OVERWORLD, bx, by, bz);
}

fn resync_hotbar_slot_to_peer(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, hslot: i64) {
    if pidx < 0 || pidx >= pmgr.players.len || hslot < 0 || hslot >= 9 { return; }
    let st = pmgr.players[pidx].inventory[hslot];
    let net_id: i32 = if !item::is_empty(st) { (hslot as! i32) + 1 } else { 0 };
    let dmg:    i32 = if st.durability > 0 { st.durability } else { 0 };
    g_play_inv_slot_pkt.clear();
    bedrock_packets::encode_inventory_slot_damaged(g_play_inv_slot_pkt, WINDOW_ID_INVENTORY, hslot as! u32, st.item_id, st.count, net_id, dmg);
    send_reliable(s, peer_idx, g_play_inv_slot_pkt);
}

fn sync_inv_slot_to_peer(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, slot: i64) {
    if pidx < 0 || pidx >= pmgr.players.len || slot < 0 || slot >= 36 { return; }
    let st = pmgr.players[pidx].inventory[slot];
    let net_id: i32 = if !item::is_empty(st) { (slot as i32) + 1 } else { 0 };
    let dmg:    i32 = if st.durability > 0 { st.durability } else { 0 };
    g_play_inv_slot_pkt.clear();
    bedrock_packets::encode_inventory_slot_damaged(g_play_inv_slot_pkt, WINDOW_ID_INVENTORY, slot as! u32, st.item_id, st.count, net_id, dmg);
    send_reliable(s, peer_idx, g_play_inv_slot_pkt);
}

fn send_authoritative_gamemode(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, perms: permission::Engine&) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let gm = pmgr.players[pidx].gamemode;
    // Matches `bedrock_wire_gamemode` in play.goose (importing play.goose here would create a DAG cycle):
    // internal Spectator (3) maps to Bedrock wire GameType 6; 0..2 unchanged; invalid falls back to 0.
    let wire_gm: i32 = if gm == 3 { 6 } else if gm >= 0 && gm <= 2 { gm } else { 0 };
    g_play_inv_gamemode_pkt.clear();
    bedrock_packets::encode_set_player_game_type(g_play_inv_gamemode_pkt, wire_gm);
    send_reliable(s, peer_idx, g_play_inv_gamemode_pkt);
    g_play_inv_gamemode_pkt.clear();
    bedrock_packets::encode_update_abilities(g_play_inv_gamemode_pkt, pmgr.players[pidx].entity_id, gm, permission::is_op(perms, pmgr.players[pidx].username));
    send_reliable(s, peer_idx, g_play_inv_gamemode_pkt);
}

fn name_contains(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

fn name_ends_with(hay: const u8[:], suffix: const u8[:]) -> bool {
    if suffix.len == 0 || hay.len < suffix.len { return false; }
    let base = hay.len - suffix.len;
    for i in suffix.len {
        if hay[base + i] != suffix[i] { return false; }
    }
    return true;
}

fn drop_held_bedrock_item(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p = pmgr.players[pidx];
    if !p.alive || !(p.health > 0.0) || p.gamemode == 3 { return; }
    let hslot = p.selected_slot;
    if hslot >= 9 { return; }
    let held = p.inventory[hslot];
    if item::is_empty(held) { return; }
    var drop_st = held;
    drop_st.count = 1;
    let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
    broadcast_player_swing(s, peer_idx, pmgr, pidx);
    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        pmgr.players[pidx].attack_ticks = 0;
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
}

fn bedrock_internal_slot(cid: u8, slot: u8) -> i64 {
    if cid == bedrock_packets::CONTAINER_HOTBAR
        || cid == bedrock_packets::CONTAINER_INVENTORY
        || cid == bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY
        || cid == bedrock_packets::CONTAINER_COMBINED {
        if slot < 36 { return slot; }
    } else if cid == bedrock_packets::CONTAINER_ARMOR {
        if slot < 4 { return player::SLOT_HELMET - slot; }
    } else if cid == bedrock_packets::CONTAINER_OFFHAND {
        return player::SLOT_OFFHAND_LEGACY;
    } else if cid == bedrock_packets::CONTAINER_CURSOR {
        return BEDROCK_SLOT_CURSOR;
    } else if cid == bedrock_packets::CONTAINER_CRAFTING_INPUT {
        // 2x2 inventory grid: slots 28..31 -> 60..63; 3x3 crafting table grid: slots 32..40 -> 60..68.
        if slot >= 28 && slot <= 31 { return BEDROCK_SLOT_CRAFT_BASE + (slot - 28); }
        if slot >= 32 && slot <= 40 { return BEDROCK_SLOT_CRAFT_BASE + (slot - 32); }
        if slot < 9 { return BEDROCK_SLOT_CRAFT_BASE + slot; }
    } else if cid == bedrock_packets::CONTAINER_CREATED_OUTPUT {
        return BEDROCK_SLOT_CREATED_OUTPUT;
    } else if cid == bedrock_packets::CONTAINER_FURNACE_INGREDIENT
        || cid == bedrock_packets::CONTAINER_BLAST_FURNACE_INGREDIENT
        || cid == bedrock_packets::CONTAINER_SMOKER_INGREDIENT {
        return BEDROCK_SLOT_FURNACE_INPUT;
    } else if cid == bedrock_packets::CONTAINER_FURNACE_FUEL {
        return BEDROCK_SLOT_FURNACE_FUEL;
    } else if cid == bedrock_packets::CONTAINER_FURNACE_RESULT {
        return BEDROCK_SLOT_FURNACE_OUTPUT;
    } else if cid == bedrock_packets::CONTAINER_LEVEL_ENTITY {
        if slot < 54 { return BEDROCK_SLOT_CHEST_BASE + slot; }
    } else if cid == bedrock_packets::CONTAINER_BARREL
        || cid == bedrock_packets::CONTAINER_SHULKER_BOX {
        if slot < 27 { return BEDROCK_SLOT_CHEST_BASE + slot; }
    }
    return -1;
}

fn award_bedrock_furnace_xp(
    s:          Server&,
    peer_idx:   i64,
    p:          player::Player&,
    containers: container::Store&,
    fidx:       i64,
    r:          rng&,
    tick:       u64,
) {
    let gained = container::extract_furnace_xp(containers, fidx, r);
    if gained <= 0 { return; }
    let prev_lvl = p.xp_state.level;
    p.xp_state = experience::add_points(p.xp_state, gained);
    let xs = p.xp_state;
    g_play_inv_xp_pkt.clear();
    bedrock_packets::encode_update_xp_attributes(g_play_inv_xp_pkt, p.entity_id as! u64, xs.level, xs.progress, tick);
    send_reliable(s, peer_idx, g_play_inv_xp_pkt);
    let sname: const u8[:] = if xs.level > prev_lvl { "random.levelup" } else { "random.orb" };
    let svol:  f32         = if xs.level > prev_lvl { 0.75 } else { 0.2 };
    g_play_inv_xp_pkt.clear();
    bedrock_packets::encode_play_sound(g_play_inv_xp_pkt, sname, p.x as f32, p.y as f32, p.z as f32, svol, 1.0);
    send_reliable(s, peer_idx, g_play_inv_xp_pkt);
}

// Vanilla ServerPlayer.canInteractWithBlock(pos, pad):
// Creative BLOCK_INTERACTION_RANGE (5.0) + pad; Survival/Adventure (4.5) + pad.
// Strict `<` also rejects NaN and +/-Inf player coordinates.
fn bedrock_block_in_reach(p: player::Player&, bx: i32, by: i32, bz: i32, reach_pad: f64) -> bool {
    let eye_off = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let ex = p.x;
    let ey = p.y + eye_off;
    let ez = p.z;
    let min_x = bx + 0.0;
    let max_x = bx + 1.0;
    let min_y = by + 0.0;
    let max_y = by + 1.0;
    let min_z = bz + 0.0;
    let max_z = bz + 1.0;
    let cx = if ex < min_x { min_x } else if ex > max_x { max_x } else { ex };
    let cy = if ey < min_y { min_y } else if ey > max_y { max_y } else { ey };
    let cz = if ez < min_z { min_z } else if ez > max_z { max_z } else { ez };
    let dx = cx - ex;
    let dy = cy - ey;
    let dz = cz - ez;
    let max_range = (if p.gamemode == 1 { 5.0 } else { 4.5 }) + reach_pad;
    return dx * dx + dy * dy + dz * dz < max_range * max_range;
}

// Vanilla Container.stillValidBlockEntity(be, player, 4.0) + open-dimension verification.
fn bedrock_open_container_in_reach(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || pidx < 0 || pidx >= pmgr.players.len { return false; }
    let open_dim = peer_open_dim(s, peer_idx);
    if pmgr.players[pidx].dim != open_dim || s.peers[peer_idx].current_dim != open_dim { return false; }
    if bedrock_block_in_reach(pmgr.players[pidx], s.peers[peer_idx].open_bx, s.peers[peer_idx].open_by, s.peers[peer_idx].open_bz, 4.0) {
        return true;
    }
    if s.peers[peer_idx].open_window_id == WINDOW_ID_CHEST
        && !s.peers[peer_idx].open_is_ender_chest
        && s.peers[peer_idx].open_partner_checked
        && s.peers[peer_idx].open_has_partner {
        return bedrock_block_in_reach(
            pmgr.players[pidx],
            s.peers[peer_idx].open_partner_bx,
            s.peers[peer_idx].open_partner_by,
            s.peers[peer_idx].open_partner_bz,
            4.0,
        );
    }
    return false;
}

fn is_bedrock_world_container_slot(islot: i64) -> bool {
    return (islot >= BEDROCK_SLOT_CHEST_BASE && islot < BEDROCK_SLOT_CHEST_BASE + 54)
        || (islot >= BEDROCK_SLOT_FURNACE_INPUT && islot <= BEDROCK_SLOT_FURNACE_OUTPUT);
}

fn open_bedrock_chest_idx(s: Server&, peer_idx: i64, containers: container::Store&) -> i64 {
    if peer_idx < 0 || peer_idx >= s.peers.len { return -1; }
    if s.peers[peer_idx].open_window_id != WINDOW_ID_CHEST { return -1; }
    if s.peers[peer_idx].open_is_ender_chest { return -1; }
    let open_dim = peer_open_dim(s, peer_idx);
    if s.peers[peer_idx].current_dim != open_dim { return -1; }
    return container::find_chest_dim(
        containers,
        open_dim,
        s.peers[peer_idx].open_bx,
        s.peers[peer_idx].open_by,
        s.peers[peer_idx].open_bz,
    );
}

fn open_bedrock_chest_partner_idx(s: Server&, peer_idx: i64, containers: container::Store&) -> i64 {
    if peer_idx < 0 || peer_idx >= s.peers.len { return -1; }
    if s.peers[peer_idx].open_window_id != WINDOW_ID_CHEST { return -1; }
    if s.peers[peer_idx].open_is_ender_chest { return -1; }
    let dim = peer_open_dim(s, peer_idx);
    if s.peers[peer_idx].current_dim != dim { return -1; }
    if s.peers[peer_idx].open_partner_checked {
        if !s.peers[peer_idx].open_has_partner { return -1; }
        return container::find_chest_dim(
            containers,
            dim,
            s.peers[peer_idx].open_partner_bx,
            s.peers[peer_idx].open_partner_by,
            s.peers[peer_idx].open_partner_bz,
        );
    }
    let bx = s.peers[peer_idx].open_bx;
    let by = s.peers[peer_idx].open_by;
    let bz = s.peers[peer_idx].open_bz;
    if !container::is_double_chest_dim(containers, dim, bx, by, bz) { return -1; }
    return container::find_adjacent_chest_dim(containers, dim, bx, by, bz);
}

fn is_valid_bedrock_chest_slot(s: Server&, peer_idx: i64, islot: i64, containers: container::Store&) -> bool {
    if islot < BEDROCK_SLOT_CHEST_BASE || islot >= BEDROCK_SLOT_CHEST_BASE + 54 { return true; }
    if peer_idx < 0 || peer_idx >= s.peers.len { return false; }
    if s.peers[peer_idx].open_window_id == WINDOW_ID_CHEST && s.peers[peer_idx].open_is_ender_chest {
        if s.peers[peer_idx].current_dim != peer_open_dim(s, peer_idx) { return false; }
        return islot < BEDROCK_SLOT_CHEST_BASE + 27;
    }
    if open_bedrock_chest_idx(s, peer_idx, containers) < 0 { return false; }
    if islot >= BEDROCK_SLOT_CHEST_BASE + 27 {
        return open_bedrock_chest_partner_idx(s, peer_idx, containers) >= 0;
    }
    return true;
}

fn open_bedrock_furnace_idx(s: Server&, peer_idx: i64, containers: container::Store&) -> i64 {
    if peer_idx < 0 || peer_idx >= s.peers.len { return -1; }
    if s.peers[peer_idx].open_window_id != WINDOW_ID_FURNACE { return -1; }
    let open_dim = peer_open_dim(s, peer_idx);
    if s.peers[peer_idx].current_dim != open_dim { return -1; }
    return container::find_furnace_dim(
        containers,
        open_dim,
        s.peers[peer_idx].open_bx,
        s.peers[peer_idx].open_by,
        s.peers[peer_idx].open_bz,
    );
}

fn is_valid_bedrock_furnace_slot(s: Server&, peer_idx: i64, islot: i64, containers: container::Store&) -> bool {
    if islot < BEDROCK_SLOT_FURNACE_INPUT || islot > BEDROCK_SLOT_FURNACE_OUTPUT { return true; }
    return open_bedrock_furnace_idx(s, peer_idx, containers) >= 0;
}

fn get_bedrock_slot_ext(
    s:          Server&,
    peer_idx:   i64,
    pmgr:       player::Manager&,
    pidx:       i64,
    islot:      i64,
    containers: container::Store&,
) -> item::ItemStack {
    if islot >= BEDROCK_SLOT_CHEST_BASE && islot < BEDROCK_SLOT_CHEST_BASE + 54 {
        if !bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx) { return item::empty_stack(); }
        let cslot = islot - BEDROCK_SLOT_CHEST_BASE;
        if s.peers[peer_idx].open_window_id == WINDOW_ID_CHEST && s.peers[peer_idx].open_is_ender_chest {
            if cslot < 27 { return pmgr.players[pidx].ender_chest[cslot]; }
            return item::empty_stack();
        }
        let cidx = open_bedrock_chest_idx(s, peer_idx, containers);
        if cidx < 0 { return item::empty_stack(); }
        if cslot < 27 {
            return container::double_chest_get_slot(containers, cidx, -1, cslot as i32);
        }
        let partner_idx = open_bedrock_chest_partner_idx(s, peer_idx, containers);
        if partner_idx < 0 { return item::empty_stack(); }
        return container::double_chest_get_slot(containers, cidx, partner_idx, cslot as i32);
    }
    if islot >= BEDROCK_SLOT_FURNACE_INPUT && islot <= BEDROCK_SLOT_FURNACE_OUTPUT {
        if !bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx) { return item::empty_stack(); }
        let fidx = open_bedrock_furnace_idx(s, peer_idx, containers);
        if fidx < 0 { return item::empty_stack(); }
        if islot == BEDROCK_SLOT_FURNACE_INPUT { return containers.furnaces[fidx].input; }
        if islot == BEDROCK_SLOT_FURNACE_FUEL { return containers.furnaces[fidx].fuel; }
        return containers.furnaces[fidx].output;
    }
    return get_bedrock_slot(s, peer_idx, pmgr, pidx, islot);
}

fn set_bedrock_slot_ext(
    s:          Server&,
    peer_idx:   i64,
    pmgr:       player::Manager&,
    pidx:       i64,
    islot:      i64,
    st:         item::ItemStack,
    containers: container::Store&,
) {
    if islot >= BEDROCK_SLOT_CHEST_BASE && islot < BEDROCK_SLOT_CHEST_BASE + 54 {
        if !bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx) { return; }
        let cslot = islot - BEDROCK_SLOT_CHEST_BASE;
        let clean = if st.item_id == item::ITEM_AIR || st.count == 0 { item::empty_stack() } else { st };
        if s.peers[peer_idx].open_window_id == WINDOW_ID_CHEST && s.peers[peer_idx].open_is_ender_chest {
            if cslot < 27 {
                pmgr.players[pidx].ender_chest[cslot] = clean;
            }
            return;
        }
        let open_dim = peer_open_dim(s, peer_idx);
        let cidx = open_bedrock_chest_idx(s, peer_idx, containers);
        if cidx < 0 { return; }
        var partner_idx: i64 = -1;
        if cslot >= 27 {
            partner_idx = open_bedrock_chest_partner_idx(s, peer_idx, containers);
            if partner_idx < 0 { return; }
        }
        if !container::double_chest_set_slot(containers, cidx, partner_idx, cslot as i32, clean) { return; }
        if s.pending_container_slots.len < 32 {
            if cslot < 27 {
                s.pending_container_slots.push(BedrockContainerSlotRelay {
                    bx:    s.peers[peer_idx].open_bx,
                    by:    s.peers[peer_idx].open_by,
                    bz:    s.peers[peer_idx].open_bz,
                    slot:  cslot as i32,
                    stack: clean,
                    dim:   open_dim,
                });
            } else {
                s.pending_container_slots.push(BedrockContainerSlotRelay {
                    bx:    containers.chests[partner_idx].x,
                    by:    containers.chests[partner_idx].y,
                    bz:    containers.chests[partner_idx].z,
                    slot:  (cslot - 27) as i32,
                    stack: clean,
                    dim:   containers.chests[partner_idx].dim,
                });
            }
        }
        return;
    }
    if islot >= BEDROCK_SLOT_FURNACE_INPUT && islot <= BEDROCK_SLOT_FURNACE_OUTPUT {
        if !bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx) { return; }
        let fidx = open_bedrock_furnace_idx(s, peer_idx, containers);
        if fidx < 0 { return; }
        let clean = if st.item_id == item::ITEM_AIR || st.count == 0 { item::empty_stack() } else { st };
        if islot == BEDROCK_SLOT_FURNACE_INPUT {
            containers.furnaces[fidx].input = clean;
        } else if islot == BEDROCK_SLOT_FURNACE_FUEL {
            containers.furnaces[fidx].fuel = clean;
        } else {
            containers.furnaces[fidx].output = clean;
        }
        containers.dirty = true;
        return;
    }
    set_bedrock_slot(s, peer_idx, pmgr, pidx, islot, st);
}

fn get_bedrock_slot(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, islot: i64) -> item::ItemStack {
    if peer_idx < 0 || peer_idx >= s.peers.len || pidx < 0 || pidx >= pmgr.players.len { return item::empty_stack(); }
    if islot == BEDROCK_SLOT_CURSOR { return s.peers[peer_idx].cursor_item; }
    if islot >= BEDROCK_SLOT_CRAFT_BASE && islot < BEDROCK_SLOT_CRAFT_BASE + 9 { return s.peers[peer_idx].craft_grid[islot - BEDROCK_SLOT_CRAFT_BASE]; }
    if islot == BEDROCK_SLOT_CREATED_OUTPUT { return s.peers[peer_idx].created_output; }
    if islot >= 0 && islot < player::INVENTORY_SIZE { return pmgr.players[pidx].inventory[islot]; }
    return item::empty_stack();
}

fn set_bedrock_slot(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, islot: i64, st: item::ItemStack) {
    if peer_idx < 0 || peer_idx >= s.peers.len || pidx < 0 || pidx >= pmgr.players.len { return; }
    let clean = if st.item_id == item::ITEM_AIR || st.count == 0 { item::empty_stack() } else { st };
    if islot == BEDROCK_SLOT_CURSOR {
        s.peers[peer_idx].cursor_item = clean;
    } else if islot >= BEDROCK_SLOT_CRAFT_BASE && islot < BEDROCK_SLOT_CRAFT_BASE + 9 {
        s.peers[peer_idx].craft_grid[islot - BEDROCK_SLOT_CRAFT_BASE] = clean;
    } else if islot == BEDROCK_SLOT_CREATED_OUTPUT {
        s.peers[peer_idx].created_output = clean;
    } else if islot >= 0 && islot < player::INVENTORY_SIZE {
        let hs: i64 = if pmgr.players[pidx].selected_slot < 9 { pmgr.players[pidx].selected_slot } else { 0 };
        let prev = pmgr.players[pidx].inventory[islot];
        pmgr.players[pidx].inventory[islot] = clean;
        if islot == hs && (prev.item_id != clean.item_id || prev.count != clean.count) {
            pmgr.players[pidx].attack_ticks = 0;
        }
    }
}

fn record_touched_slot(touched_cid: u8[..32]&, touched_slot: u8[..32]&, cid: u8, slot: u8) {
    if cid == bedrock_packets::CONTAINER_CREATED_OUTPUT { return; }
    for i in touched_cid.len {
        if touched_cid[i] == cid && touched_slot[i] == slot { return; }
    }
    if touched_cid.len < 32 {
        touched_cid.push(cid);
        touched_slot.push(slot);
    }
}

fn bedrock_armor_slot_for_item(item_id: u16) -> i64 {
    if item_id == item::ITEM_AIR { return -1; }
    let nm = item::props(item_id).name;
    if name_ends_with(nm, "_helmet") || nm == "minecraft:turtle_helmet" || nm == "minecraft:carved_pumpkin" {
        return player::SLOT_HELMET;
    }
    if name_ends_with(nm, "_chestplate") || nm == "minecraft:elytra" {
        return player::SLOT_CHESTPLATE;
    }
    if name_ends_with(nm, "_leggings") {
        return player::SLOT_LEGGINGS;
    }
    if name_ends_with(nm, "_boots") {
        return player::SLOT_BOOTS;
    }
    return -1;
}

fn brin_is_armor_slot(inv_idx: i64) -> bool {
    return inv_idx >= player::SLOT_BOOTS && inv_idx <= player::SLOT_HELMET;
}

fn bedrock_can_place_in_armor_slot(inv_idx: i64, item_id: u16) -> bool {
    if !brin_is_armor_slot(inv_idx) { return true; }
    if item_id == item::ITEM_AIR { return true; }
    return bedrock_armor_slot_for_item(item_id) == inv_idx;
}

fn move_bedrock_stacks_ext(
    s:          Server&,
    peer_idx:   i64,
    pmgr:       player::Manager&,
    pidx:       i64,
    src_slot:   i64,
    dst_slot:   i64,
    req_cnt:    u8,
    containers: container::Store&,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || pidx < 0 || pidx >= pmgr.players.len { return false; }
    if src_slot < 0 || dst_slot < 0 || src_slot == dst_slot || req_cnt == 0 { return false; }
    // Furnace output slot and created/creative output slot are take-only
    if dst_slot == BEDROCK_SLOT_FURNACE_OUTPUT || dst_slot == BEDROCK_SLOT_CREATED_OUTPUT { return false; }
    // Reject chest/furnace slots outside an active, in-reach container so moves cannot void source items
    if !is_valid_bedrock_chest_slot(s, peer_idx, src_slot, containers)
        || !is_valid_bedrock_chest_slot(s, peer_idx, dst_slot, containers)
        || !is_valid_bedrock_furnace_slot(s, peer_idx, src_slot, containers)
        || !is_valid_bedrock_furnace_slot(s, peer_idx, dst_slot, containers) {
        return false;
    }
    if (is_bedrock_world_container_slot(src_slot) || is_bedrock_world_container_slot(dst_slot))
        && !bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx) {
        return false;
    }
    var src = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, containers);
    if item::is_empty(src) { return false; }
    if !bedrock_can_place_in_armor_slot(dst_slot, src.item_id) { return false; }
    let dst_is_armor = brin_is_armor_slot(dst_slot);
    let cnt: u8 = if req_cnt > src.count { src.count } else { req_cnt };
    var dst = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_slot, containers);
    if item::is_empty(dst) {
        let mv: u8 = if dst_is_armor && cnt > 1 { 1 } else { cnt };
        var moved = src;
        moved.count = mv;
        set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_slot, moved, containers);
        if mv == src.count {
            set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, item::empty_stack(), containers);
        } else {
            src.count -= mv;
            set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, src, containers);
        }
        return true;
    }
    if dst.item_id == src.item_id && dst.durability == src.durability && dst.potion_id == src.potion_id {
        let max_st: u8 = if dst_is_armor { 1 } else { item::props(src.item_id).max_stack };
        if dst.count < max_st {
            let space = max_st - dst.count;
            let mv = if cnt > space { space } else { cnt };
            dst.count += mv;
            set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_slot, dst, containers);
            if mv == src.count {
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, item::empty_stack(), containers);
            } else {
                src.count -= mv;
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, src, containers);
            }
            return true;
        }
        return false;
    }
    if cnt == src.count && src_slot != BEDROCK_SLOT_FURNACE_OUTPUT && src_slot != BEDROCK_SLOT_CREATED_OUTPUT {
        if !bedrock_can_place_in_armor_slot(src_slot, dst.item_id) { return false; }
        if (dst_is_armor && src.count > 1) || (brin_is_armor_slot(src_slot) && dst.count > 1) { return false; }
        set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_slot, dst, containers);
        set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_slot, src, containers);
        return true;
    }
    return false;
}

fn try_throw_bedrock_projectile(
    s:          Server&,
    peer_idx:   i64,
    pmgr:       player::Manager&,
    pidx:       i64,
    hslot:      i64,
    proj_kind:  u8,
    now_tick:   i64,
    sound_name: const u8[:],
) -> bool {
    if pidx < 0 || pidx >= pmgr.players.len || hslot < 0 || hslot >= 9 { return false; }
    let p = pmgr.players[pidx];
    if !p.alive || !(p.health > 0.0) || p.gamemode == 3 { return false; }
    let cd_ticks = combat_sim::item_cooldown_ticks_for_kind(proj_kind);
    if cd_ticks > 0 && combat_sim::is_projectile_on_cooldown(combat_sim::g_proj_cooldowns, p.entity_id, proj_kind, now_tick) {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }
    let eye_h = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
    let sy = p.y + eye_h;
    let pid = if proj_kind == combat_sim::PROJ_ENDER_PEARL {
        combat_sim::spawn_ender_pearl_dim(combat_sim::g_projectiles, p.entity_id, p.x, sy, p.z, p.yaw, p.pitch, p.dim)
    } else {
        combat_sim::spawn_wind_charge_dim(combat_sim::g_projectiles, p.entity_id, false, p.x, sy, p.z, p.yaw, p.pitch, p.dim)
    };
    if pid < 0 {
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        return true;
    }
    if cd_ticks > 0 {
        combat_sim::start_projectile_cooldown(combat_sim::g_proj_cooldowns, p.entity_id, proj_kind, now_tick, cd_ticks);
    }
    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
            if hslot == pmgr.players[pidx].selected_slot {
                pmgr.players[pidx].attack_ticks = 0;
            }
        }
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
    if s.peers.len > 0 && sound_name.len > 0 {
        g_play_inv_anim_pkt.clear();
        bedrock_packets::encode_play_sound(g_play_inv_anim_pkt, sound_name, p.x as f32, sy as f32, p.z as f32, 0.5, 0.45);
        broadcast_game_packet_dim(s, p.dim, g_play_inv_anim_pkt);
    }
    return true;
}

fn try_eat_bedrock_food(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    hslot:    i64,
    w:        world::World&,
    pmgr:     player::Manager&,
) -> bool {
    if pidx < 0 || pidx >= pmgr.players.len || hslot < 0 || hslot >= 9 { return false; }
    if !pmgr.players[pidx].alive || !(pmgr.players[pidx].health > 0.0) || pmgr.players[pidx].gamemode == 3 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }
    let pot_item = item::id_by_name("minecraft:potion");
    let splash_item = item::id_by_name("minecraft:splash_potion");
    let linger_item = item::id_by_name("minecraft:lingering_potion");
    if held.item_id == pot_item {
        let _ = player::apply_potion_effects(pmgr.players[pidx], held.potion_id, false, false);
        if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
            let bottle_id = item::id_by_name("minecraft:glass_bottle");
            if pmgr.players[pidx].inventory[hslot].count <= 1 {
                pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: bottle_id, count: 1 };
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            } else {
                pmgr.players[pidx].inventory[hslot].count--;
                let _ = player::give_item(pmgr.players[pidx], item::ItemStack { item_id: bottle_id, count: 1 });
                sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
            }
            broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
        }
        return true;
    }
    if held.item_id == splash_item || held.item_id == linger_item {
        let p = pmgr.players[pidx];
        let eye_h = anticheat::player_eye_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
        let spawned_id = combat_sim::spawn_thrown_potion_dim(
            combat_sim::g_projectiles,
            p.entity_id,
            p.x,
            p.y + eye_h,
            p.z,
            p.yaw,
            p.pitch,
            held.potion_id,
            held.item_id == linger_item,
            p.dim,
        );
        if spawned_id < 0 {
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            return true;
        }
        if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
            pmgr.players[pidx].inventory[hslot].count--;
            if pmgr.players[pidx].inventory[hslot].count == 0 {
                pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                if hslot == pmgr.players[pidx].selected_slot {
                    pmgr.players[pidx].attack_ticks = 0;
                }
            }
            resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
        }
        return true;
    }
    let pearl_item = item::id_by_name("minecraft:ender_pearl");
    let wind_item = item::id_by_name("minecraft:wind_charge");
    if pearl_item != item::ITEM_AIR && held.item_id == pearl_item {
        return try_throw_bedrock_projectile(s, peer_idx, pmgr, pidx, hslot, combat_sim::PROJ_ENDER_PEARL, w.age, "random.bow");
    }
    if wind_item != item::ITEM_AIR && held.item_id == wind_item {
        return try_throw_bedrock_projectile(s, peer_idx, pmgr, pidx, hslot, combat_sim::PROJ_WIND_CHARGE, w.age, "random.bow");
    }
    let pr = item::props(held.item_id);
    if pr.food_points <= 0 { return false; }
    let always = item::always_edible(held.item_id);
    if pmgr.players[pidx].gamemode != 1 && !always && pmgr.players[pidx].hunger_state.food >= 20 { return false; }
    hunger::eat(pmgr.players[pidx].hunger_state, pr.food_points, pr.food_saturation);
    let gapple_id = item::id_by_name("minecraft:golden_apple");
    let egapple_id = item::id_by_name("minecraft:enchanted_golden_apple");
    if gapple_id != item::ITEM_AIR && held.item_id == gapple_id {
        let _ = player::apply_effect(pmgr.players[pidx], player::EFFECT_REGENERATION, 1, 100);
        let _ = player::apply_effect(pmgr.players[pidx], player::EFFECT_ABSORPTION, 0, 2400);
    } else if egapple_id != item::ITEM_AIR && held.item_id == egapple_id {
        let _ = player::apply_effect(pmgr.players[pidx], player::EFFECT_REGENERATION, 1, 400);
        let _ = player::apply_effect(pmgr.players[pidx], player::EFFECT_RESISTANCE, 0, 6000);
        let _ = player::apply_effect(pmgr.players[pidx], player::EFFECT_FIRE_RESISTANCE, 0, 6000);
        let _ = player::apply_effect(pmgr.players[pidx], player::EFFECT_ABSORPTION, 3, 2400);
    }
    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
            if hslot == pmgr.players[pidx].selected_slot {
                pmgr.players[pidx].attack_ticks = 0;
            }
        }
        resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
    g_play_inv_vitals_pkt.clear();
    let ep = pmgr.players[pidx];
    bedrock_packets::encode_update_vitals_attributes(
        g_play_inv_vitals_pkt,
        ep.entity_id as! u64,
        ep.health,
        ep.max_health,
        ep.hunger_state.food,
        ep.hunger_state.saturation,
        w.age as! u64,
    );
    send_reliable(s, peer_idx, g_play_inv_vitals_pkt);
    return true;
}
