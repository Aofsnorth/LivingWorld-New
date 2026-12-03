// Bedrock Edition Protocol 2225 chunk streaming, player/world sync, and redstone/block relay.
namespace bedrock_proto;

import std;
import os;
import core.config;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import world.world;
import world.redstone;
import entity.player;
import entity.combat_sim;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;

const BEDROCK_CHUNK_PUMP_BUDGET_NS:     i64 = 8000000;
const BEDROCK_MAX_CHUNK_LOADS_PER_TICK: i32 = 2;

// Bedrock container window IDs used across session, inventory, block interaction, and combat handlers.
const WINDOW_ID_INVENTORY:   u8 = 0;
const WINDOW_ID_CHEST:       u8 = 1;
const WINDOW_ID_FURNACE:     u8 = 2;
const WINDOW_ID_CRAFTING:    u8 = 3;
const WINDOW_ID_WORKSTATION: u8 = 4;
const WINDOW_ID_OFFHAND:     u8 = 119;
const WINDOW_ID_ARMOR:       u8 = 120;
const WINDOW_ID_UI:          u8 = 124;

// Bedrock container types for ContainerOpen (0x2E).
const CONTAINER_TYPE_CHEST:         u8 = 0;
const CONTAINER_TYPE_WORKBENCH:     u8 = 1;
const CONTAINER_TYPE_FURNACE:       u8 = 2;
const CONTAINER_TYPE_ENCHANTMENT:   u8 = 3;
const CONTAINER_TYPE_BLAST_FURNACE: u8 = 27;
const CONTAINER_TYPE_SMOKER:        u8 = 28;
const CONTAINER_TYPE_INVENTORY:     u8 = 0xFF;

// MobEffect operation constants.
const MOB_EFFECT_OP_REMOVE: u8 = 3;

var g_sess_lc:        u8[>..]                     = [];
var g_sess_pkt:       u8[>..]                     = [];
var g_bed_rs_changed: redstone::ChangedBlock[>..] = [];
var g_bed_rs_tnt:     redstone::ChangedBlock[>..] = [];

fn enqueue_peer_chunk(s: Server&, peer_idx: i64, cx: i32, cz: i32) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let peer .= s.peers[peer_idx];
    if peer.chunk_q_cx.len >= 512 && peer.chunk_q_head > 0 {
        let keep = peer.chunk_q_cx.len - peer.chunk_q_head;
        for i in keep {
            peer.chunk_q_cx[i] = peer.chunk_q_cx[peer.chunk_q_head + i];
            peer.chunk_q_cz[i] = peer.chunk_q_cz[peer.chunk_q_head + i];
        }
        peer.chunk_q_cx.resize(keep);
        peer.chunk_q_cz.resize(keep);
        peer.chunk_q_head = 0;
    }
    if peer.chunk_q_cx.len >= 512 { return; }
    peer.chunk_q_cx.push(cx);
    peer.chunk_q_cz.push(cz);
}

fn begin_chunk_tick(s: Server&) {
    s.chunk_pump_ns = 0;
    s.chunk_pump_loads = 0;
}

fn pump_peer_chunks(s: Server&, peer_idx: i64, w: world::World&, max_send: i32) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let peer .= s.peers[peer_idx];
    if !peer.active || !peer.spawned || peer.chunk_q_head >= peer.chunk_q_cx.len { return; }
    if s.chunk_pump_ns >= BEDROCK_CHUNK_PUMP_BUDGET_NS { return; }
    let t_start = clock_ns();
    var sent: i32 = 0;
    while sent < max_send && peer.chunk_q_head < peer.chunk_q_cx.len {
        if s.chunk_pump_ns + clock_ns() - t_start >= BEDROCK_CHUNK_PUMP_BUDGET_NS { break; }
        let cx = peer.chunk_q_cx[peer.chunk_q_head];
        let cz = peer.chunk_q_cz[peer.chunk_q_head];
        var cidx = world::find_chunk(w, cx, cz);
        if cidx < 0 {
            if s.chunk_pump_loads >= BEDROCK_MAX_CHUNK_LOADS_PER_TICK { break; }
            cidx = world::ensure_chunk(w, cx, cz);
            s.chunk_pump_loads++;
        }
        peer.chunk_q_head++;
        g_sess_lc.clear();
        bedrock_packets::encode_level_chunk_subchunk_mode(g_sess_lc, w.chunks[cidx]);
        send_reliable(s, peer_idx, g_sess_lc);
        sent++;
    }
    if peer.chunk_q_head >= peer.chunk_q_cx.len {
        peer.chunk_q_cx.clear();
        peer.chunk_q_cz.clear();
        peer.chunk_q_head = 0;
        if sent > 0 {
            let send_r = if peer.view_dist > 10 { 10 } else { peer.view_dist };
            let pub_r = ((send_r + 4) * 16) as u32;
            g_sess_lc.clear();
            bedrock_packets::encode_network_chunk_publisher_update(
                g_sess_lc,
                peer.last_cx * 16 + 8,
                64,
                peer.last_cz * 16 + 8,
                if pub_r < 96 { 96 } else { pub_r },
            );
            send_reliable(s, peer_idx, g_sess_lc);
        }
    }
    s.chunk_pump_ns += clock_ns() - t_start;
}

fn pump_queued_chunks(s: Server&, w: world::World&) {
    let count = s.peers.len;
    if count == 0 { return; }
    let first = s.chunk_pump_cursor % count;
    for i in count {
        if s.chunk_pump_ns >= BEDROCK_CHUNK_PUMP_BUDGET_NS { break; }
        let peer_idx = (first + i) % count;
        let loads_before = s.chunk_pump_loads;
        pump_peer_chunks(s, peer_idx, w, 16);
        if s.chunk_pump_loads > loads_before || s.chunk_pump_ns >= BEDROCK_CHUNK_PUMP_BUDGET_NS {
            s.chunk_pump_cursor = (peer_idx + 1) % count;
        }
    }
}

fn sync_player_vitals(s: Server&, p: player::Player&, tick: u64, send_meta: bool, send_attrs: bool) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == p.entity_id {
            if send_meta {
                g_sess_pkt.clear();
                bedrock_packets::encode_set_actor_data_player(
                    g_sess_pkt,
                    p.entity_id as! u64,
                    p.air_supply,
                    p.breathing,
                    p.sneaking,
                    p.sprinting,
                    p.swimming,
                    p.on_fire,
                    tick,
                );
                send_reliable(s, i, g_sess_pkt);
            }
            if send_attrs {
                g_sess_pkt.clear();
                bedrock_packets::encode_update_vitals_attributes(
                    g_sess_pkt,
                    p.entity_id as! u64,
                    p.health,
                    p.max_health,
                    p.hunger_state.food,
                    p.hunger_state.saturation,
                    tick,
                );
                send_reliable(s, i, g_sess_pkt);
            }
            return;
        }
    }
}

fn sync_player_xp_packet(s: Server&, entity_id: i32, pkt: const u8[:]) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            send_reliable(s, i, pkt);
            return;
        }
    }
}

fn sync_open_furnaces(s: Server&, containers: container::Store&) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].open_window_id != WINDOW_ID_FURNACE { continue; }
        let fidx = container::find_furnace(containers, s.peers[i].open_bx, s.peers[i].open_by, s.peers[i].open_bz);
        if fidx < 0 { continue; }
        let f = containers.furnaces[fidx];
        var f_ids: u16[3] = [f.input.item_id, f.fuel.item_id, f.output.item_id];
        var f_cnt: u8[3]  = [f.input.count, f.fuel.count, f.output.count];
        g_sess_pkt.clear();
        bedrock_packets::encode_inventory_content(g_sess_pkt, WINDOW_ID_FURNACE, f_ids, f_cnt, 80);
        send_reliable(s, i, g_sess_pkt);
        g_sess_pkt.clear();
        bedrock_packets::encode_container_set_data(g_sess_pkt, WINDOW_ID_FURNACE, 0, f.cook_ticks);
        send_reliable(s, i, g_sess_pkt);
        g_sess_pkt.clear();
        bedrock_packets::encode_container_set_data(g_sess_pkt, WINDOW_ID_FURNACE, 1, f.burn_ticks);
        send_reliable(s, i, g_sess_pkt);
        g_sess_pkt.clear();
        bedrock_packets::encode_container_set_data(g_sess_pkt, WINDOW_ID_FURNACE, 2, f.burn_max);
        send_reliable(s, i, g_sess_pkt);
    }
}

fn sync_player_inventory(s: Server&, entity_id: i32, p: player::Player&) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            var main_ids: u16[36] = [0; 36];
            var main_cnt: u8[36]  = [0; 36];
            var main_dmg: i16[36] = [0; 36];
            for slot in 36 {
                main_ids[slot] = p.inventory[slot].item_id;
                main_cnt[slot] = p.inventory[slot].count;
                main_dmg[slot] = p.inventory[slot].durability;
            }
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_sess_pkt, WINDOW_ID_INVENTORY, main_ids, main_cnt, main_dmg, 0);
            send_reliable(s, i, g_sess_pkt);

            // Armor: Bedrock slots 0..3 = helmet(39), chestplate(38), leggings(37), boots(36)
            var arm_ids: u16[4] = [0; 4];
            var arm_cnt: u8[4]  = [0; 4];
            var arm_dmg: i16[4] = [0; 4];
            for a in 4 {
                let st = p.inventory[player::SLOT_HELMET - a];
                arm_ids[a] = st.item_id;
                arm_cnt[a] = st.count;
                arm_dmg[a] = st.durability;
            }
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_sess_pkt, WINDOW_ID_ARMOR, arm_ids, arm_cnt, arm_dmg, player::SLOT_BOOTS as i32);
            send_reliable(s, i, g_sess_pkt);

            // Offhand: shared slot 40 (matches Java inventory[40] and Go drops.go)
            var off_ids: u16[1] = [p.inventory[player::SLOT_OFFHAND_LEGACY].item_id];
            var off_cnt: u8[1]  = [p.inventory[player::SLOT_OFFHAND_LEGACY].count];
            var off_dmg: i16[1] = [p.inventory[player::SLOT_OFFHAND_LEGACY].durability];
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_content_damaged(g_sess_pkt, WINDOW_ID_OFFHAND, off_ids, off_cnt, off_dmg, player::SLOT_OFFHAND_LEGACY as i32);
            send_reliable(s, i, g_sess_pkt);
            return;
        }
    }
}

// Sync a single main-inventory slot (0..35) to a Bedrock player via InventorySlot (0x32)
// so non-held slot updates (such as item pickups) never overwrite the held hotbar slot
// or interrupt first-person hand swing animations.
fn sync_player_inventory_slot(s: Server&, entity_id: i32, slot: i64, p: player::Player&) {
    if slot < 0 || slot >= 36 { return; }
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            let st = p.inventory[slot];
            let nid: i32 = if !item::is_empty(st) { (slot as i32) + 1 } else { 0 };
            let dmg: i32 = if st.durability > 0 { st.durability } else { 0 };
            g_sess_pkt.clear();
            bedrock_packets::encode_inventory_slot_damaged(g_sess_pkt, WINDOW_ID_INVENTORY, slot as! u32, st.item_id, st.count, nid, dmg);
            send_reliable(s, i, g_sess_pkt);
            return;
        }
    }
}

// Send initial/respawn MobEquipment to the local Bedrock player so their active hotbar slot is selected.
// Kept separate from sync_player_inventory because sending self-MobEquipment on routine inventory updates
// replays the first-person equip-rise bob and makes hand swing animations look choppy.
fn sync_player_held_equipment(s: Server&, entity_id: i32, p: player::Player&) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            let hs = if p.selected_slot < 9 { p.selected_slot } else { 0 };
            let st = p.inventory[hs];
            let hs_dmg: i32 = if st.durability > 0 { st.durability } else { 0 };
            g_sess_pkt.clear();
            bedrock_packets::encode_mob_equipment_damaged(g_sess_pkt, p.entity_id as! u64, st.item_id, st.count, hs_dmg, hs, hs, WINDOW_ID_INVENTORY);
            send_reliable(s, i, g_sess_pkt);
            return;
        }
    }
}

fn send_player_motion(s: Server&, entity_id: i32, vx: f32, vy: f32, vz: f32, tick: u64) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            g_sess_pkt.clear();
            bedrock_packets::encode_set_actor_motion(g_sess_pkt, entity_id as! u64, vx, vy, vz, tick);
            send_reliable(s, i, g_sess_pkt);
            return;
        }
    }
}

fn send_mob_effect(
    s:            Server&,
    entity_id:    i32,
    operation:    u8,
    effect_type:  i32,
    amplifier:    i32,
    duration_sec: i32,
    tick:         u64,
) {
    for i in s.peers.len {
        if !s.peers[i].active || !s.peers[i].spawned { continue; }
        if s.peers[i].entity_id == entity_id {
            g_sess_pkt.clear();
            bedrock_packets::encode_mob_effect(g_sess_pkt, entity_id as! u64, operation, effect_type, amplifier, operation != MOB_EFFECT_OP_REMOVE, duration_sec, tick);
            send_reliable(s, i, g_sess_pkt);
            return;
        }
    }
}

fn send_boss_event(
    s:               Server&,
    target_actor_id: i64,
    event_type:      u8,
    name:            const u8[:],
    filtered_name:   const u8[:],
    health_percent:  f32,
    color:           u8,
    overlay:         u8,
) {
    if !has_spawned_peers(s) { return; }
    g_sess_pkt.clear();
    bedrock_packets::encode_boss_event(g_sess_pkt, target_actor_id, event_type, name, filtered_name, health_percent, color, overlay);
    broadcast_game_packet(s, g_sess_pkt);
}

fn kick_player(s: Server&, pmgr: player::Manager&, username: const u8[:], reason: const u8[:]) -> bool {
    for i in s.peers.len {
        if !s.peers[i].active { continue; }
        let pidx = s.peers[i].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len && config::eq_ignore_case(pmgr.players[pidx].username, username) {
            g_sess_pkt.clear();
            bedrock_packets::encode_disconnect(g_sess_pkt, reason);
            send_reliable(s, i, g_sess_pkt);
            pmgr.players[pidx].online = false;
            s.peers[i].active = false;
            return true;
        }
    }
    return false;
}

fn emit_block_change(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    if s.udp_fd >= 0 && has_spawned_peers(s) {
        g_sess_pkt.clear();
        bedrock_packets::encode_update_block(g_sess_pkt, x, y, z, state);
        broadcast_game_packet(s, g_sess_pkt);
    }
    if s.pending_blocks.len < 32 {
        s.pending_blocks.push(BedrockBlockRelay { x: x, y: y, z: z, state: state });
    }
}

fn trigger_redstone_and_tnt(s: Server&, w: world::World&, pmgr: player::Manager&, x: i32, y: i32, z: i32) {
    g_bed_rs_changed.clear();
    g_bed_rs_tnt.clear();
    let _ = redstone::propagate_collect(w, x, y, z, g_bed_rs_changed, g_bed_rs_tnt);
    for ch in g_bed_rs_changed {
        emit_block_change(s, ch.x, ch.y, ch.z, ch.state);
        if redstone::is_bell(ch.state) && redstone::get_prop_bool(ch.state, "powered") {
            g_sess_pkt.clear();
            bedrock_packets::encode_block_event(g_sess_pkt, ch.x, ch.y, ch.z, bedrock_packets::BLOCK_EVENT_BELL_RING, 2);
            broadcast_game_packet(s, g_sess_pkt);
            g_sess_pkt.clear();
            bedrock_packets::encode_bell_block_actor_data(g_sess_pkt, ch.x, ch.y, ch.z, 2);
            broadcast_game_packet(s, g_sess_pkt);
            g_sess_pkt.clear();
            bedrock_packets::encode_play_sound(g_sess_pkt, "block.bell.hit", ch.x + 0.5, ch.y + 0.5, ch.z + 0.5, 2.0, 1.0);
            broadcast_game_packet(s, g_sess_pkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(BedrockEffectRelay { kind: 4, entity_id: 0, x: ch.x, y: ch.y, z: ch.z, data: 2 });
            }
        }
    }
    for tnt in g_bed_rs_tnt {
        let _ = combat_sim::spawn_primed_tnt_default(combat_sim::g_primed_tnt, w, tnt.x, tnt.y, tnt.z);
        emit_block_change(s, tnt.x, tnt.y, tnt.z, blocks::AIR);
    }
}
