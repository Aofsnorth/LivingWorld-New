// Bedrock Edition RakNet connected payload dispatcher, 2-slot split reassembler, and UDP poll loop.
namespace bedrock_proto;

import std;
import os;
import binary;
import core.net;
import core.logging;
import gameplay.item;
import entity.drops;
import gameplay.container;
import gameplay.permission;
import gameplay.anticheat;
import command.command;
import plugin.plugin;
import world.world;
import entity.player;
import entity.player.persistence;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.nethernet;
import protocol.bedrock.handshake_packs;
import protocol.bedrock.session;
import protocol.bedrock.play;
import protocol.bedrock.play_break;
import protocol.bedrock.play_dimension;

const MAX_UDP_DATAGRAMS_PER_TICK:    i32 = 128; // cap per-tick UDP recv loop so bursts cannot starve 20 Hz tick
const POLL_UDP_RECV_BUDGET_NS:       i64 = 10000000; // 10ms cap for inbound UDP recv loop
const POLL_TOTAL_BUDGET_NS:          i64 = 20000000; // 20ms total poll() budget across HTTP, UDP, retx, and pumps
const UNCONNECTED_PING_WINDOW_NS:    i64 = 1000000000;
const UNCONNECTED_PING_HOST_LIMIT:   i32 = 8;
const UNCONNECTED_PING_GLOBAL_LIMIT: i32 = 64;
const UNCONNECTED_PING_RATE_SLOTS:   i64 = 16;
const POLL_ACK_BATCH_CAP:            i64 = 128;
const PENDING_DISCONNECT_FLUSH_NS:   i64 = 750000000; // 750ms window for reliable Disconnect ACK/retx before slot drop
const PREAUTH_IDLE_TIMEOUT_NS:       i64 = 5000000000; // 5s idle timeout for unauthenticated pre-handshake peers
const CONNECTED_IDLE_TIMEOUT_NS:     i64 = 20000000000; // 20s idle timeout for connected/authenticated peers

struct PingRateSlot {
    host:      u8[..64] = "",
    window_ns: i64      = 0,
    count:     i32      = 0,
}

struct PeerRecvWinOwner {
    valid:       bool     = false,
    server_port: i32      = 0,
    udp_fd:      i64      = -1,
    peer_port:   i32      = 0,
    peer_host:   u8[..64] = "",
}

struct PeerAckBatch {
    count: i64      = 0,
    seqs:  u32[128] = [0; 128],
}

var g_poll_peer:        u8[>..]              = [];
var g_poll_data:        u8[>..]              = [];
var g_poll_nn_msg:      u8[>..]              = [];
var g_poll_resp:        u8[>..]              = [];
var g_poll_ack:         u8[>..]              = [];
var g_poll_full:        u8[>..]              = [];
var g_poll_pkt:         u8[>..]              = [];
var g_peer_recv_win:    RakRecvWindow[32]    = [RakRecvWindow {}; 32];
var g_peer_recv_owner:  PeerRecvWinOwner[32] = [PeerRecvWinOwner {}; 32];
var g_poll_ack_batches: PeerAckBatch[32]     = [PeerAckBatch {}; 32];
var g_peer_dc_since_ns: i64[32]              = [0; 32];
var g_ping_rate_slots:  PingRateSlot[16]     = [PingRateSlot {}; 16];
var g_ping_rate_evict:  i64                  = 0;
var g_ping_global_init: bool                 = false;
var g_ping_global_win:  i64                  = 0;
var g_ping_global_cnt:  i32                  = 0;

fn find_active_peer(s: Server&, host: const u8[:], port: i32) -> i64 {
    for i in s.peers.len {
        if s.peers[i].active && s.peers[i].port == port && s.peers[i].host == host {
            return i;
        }
    }
    return -1;
}

fn reset_peer_recv_win(peer_idx: i64) {
    if peer_idx < 0 || peer_idx >= RAKNET_MAX_PEERS { return; }
    rak_recv_window_reset(g_peer_recv_win[peer_idx]);
    g_peer_recv_owner[peer_idx].valid = false;
    g_poll_ack_batches[peer_idx].count = 0;
    g_peer_dc_since_ns[peer_idx] = 0;
}

fn flush_peer_ack_batch(s: Server&, peer_idx: i64) {
    if peer_idx < 0 || peer_idx >= RAKNET_MAX_PEERS { return; }
    let cnt = g_poll_ack_batches[peer_idx].count;
    if cnt <= 0 { return; }
    g_poll_ack_batches[peer_idx].count = 0;
    if s.udp_fd < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].is_nethernet || s.peers[peer_idx].port <= 0 {
        return;
    }
    let mtu = s.peers[peer_idx].mtu as i64;
    let max_bytes: i64 = if mtu > 540 { mtu - 28 } else { 512 };
    var rem: i64 = cnt;
    while rem > 0 {
        let chunk_n = if rem > 512 { 512 } else { rem };
        g_poll_ack.clear();
        let rec_cnt, consumed = encode_ack_nack_merged_consumed(g_poll_ack, false, g_poll_ack_batches[peer_idx].seqs[0..chunk_n], max_bytes);
        if rec_cnt <= 0 || consumed <= 0 { break; }
        let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, g_poll_ack);
        let tail_sorted = chunk_n - consumed;
        for ti in tail_sorted {
            g_poll_ack_batches[peer_idx].seqs[ti] = g_ack_sort[consumed + ti];
        }
        let extra = rem - chunk_n;
        for ei in extra {
            g_poll_ack_batches[peer_idx].seqs[tail_sorted + ei] = g_poll_ack_batches[peer_idx].seqs[chunk_n + ei];
        }
        rem = tail_sorted + extra;
    }
}

fn queue_peer_ack(s: Server&, peer_idx: i64, host: const u8[:], rport: i32, seq: u32) {
    if peer_idx < 0 || peer_idx >= RAKNET_MAX_PEERS {
        g_poll_ack.clear();
        bedrock_packets::encode_ack_single(g_poll_ack, false, seq);
        let _ = net::udp_sendto(s.udp_fd, host, rport, g_poll_ack);
        return;
    }
    if g_poll_ack_batches[peer_idx].count >= POLL_ACK_BATCH_CAP {
        flush_peer_ack_batch(s, peer_idx);
    }
    let idx = g_poll_ack_batches[peer_idx].count;
    g_poll_ack_batches[peer_idx].seqs[idx] = seq;
    g_poll_ack_batches[peer_idx].count = idx + 1;
}

fn ensure_peer_recv_win_owner(peer_idx: i64, s: Server&, host: const u8[:], port: i32) {
    if peer_idx < 0 || peer_idx >= RAKNET_MAX_PEERS { return; }
    let o = g_peer_recv_owner[peer_idx];
    if o.valid && o.server_port == s.port && o.udp_fd == s.udp_fd && o.peer_port == port && o.peer_host == host {
        return;
    }
    rak_recv_window_reset(g_peer_recv_win[peer_idx]);
    g_poll_ack_batches[peer_idx].count = 0;
    g_peer_dc_since_ns[peer_idx] = 0;
    g_peer_recv_owner[peer_idx].valid = true;
    g_peer_recv_owner[peer_idx].server_port = s.port;
    g_peer_recv_owner[peer_idx].udp_fd = s.udp_fd;
    g_peer_recv_owner[peer_idx].peer_port = port;
    g_peer_recv_owner[peer_idx].peer_host.clear();
    let hlen = if host.len < 64 { host.len } else { 64 };
    for i in hlen { g_peer_recv_owner[peer_idx].peer_host.push(host[i]); }
}

fn allow_unconnected_ping(host: const u8[:], now_ns: i64) -> bool {
    if !g_ping_global_init || now_ns < g_ping_global_win || (now_ns - g_ping_global_win) >= UNCONNECTED_PING_WINDOW_NS {
        g_ping_global_init = true;
        g_ping_global_win = now_ns;
        g_ping_global_cnt = 0;
    }
    if g_ping_global_cnt >= UNCONNECTED_PING_GLOBAL_LIMIT {
        return false;
    }
    var found:   i64 = -1;
    var expired: i64 = -1;
    for i in UNCONNECTED_PING_RATE_SLOTS {
        if g_ping_rate_slots[i].count > 0 && g_ping_rate_slots[i].host == host {
            found = i;
            break;
        }
        if expired < 0 && (g_ping_rate_slots[i].count == 0 || now_ns < g_ping_rate_slots[i].window_ns || (now_ns - g_ping_rate_slots[i].window_ns) >= UNCONNECTED_PING_WINDOW_NS) {
            expired = i;
        }
    }
    if found >= 0 {
        if now_ns < g_ping_rate_slots[found].window_ns || (now_ns - g_ping_rate_slots[found].window_ns) >= UNCONNECTED_PING_WINDOW_NS {
            g_ping_rate_slots[found].window_ns = now_ns;
            g_ping_rate_slots[found].count = 0;
        }
        if g_ping_rate_slots[found].count >= UNCONNECTED_PING_HOST_LIMIT {
            return false;
        }
        g_ping_rate_slots[found].count++;
        g_ping_global_cnt++;
        return true;
    }
    let chosen = if expired >= 0 {
        expired
    } else {
        let ev = g_ping_rate_evict % UNCONNECTED_PING_RATE_SLOTS;
        g_ping_rate_evict = (ev + 1) % UNCONNECTED_PING_RATE_SLOTS;
        ev
    };
    g_ping_rate_slots[chosen].host.clear();
    let hlen = if host.len < 64 { host.len } else { 64 };
    for i in hlen { g_ping_rate_slots[chosen].host.push(host[i]); }
    g_ping_rate_slots[chosen].window_ns = now_ns;
    g_ping_rate_slots[chosen].count = 1;
    g_ping_global_cnt++;
    return true;
}

fn disconnect_bedrock_peer_with_world(
    s:          Server&,
    peer_idx:   i64,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    reason:     const u8[:],
) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active { return; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx >= 0 && pidx < pmgr.players.len {
        if !item::is_empty(s.peers[peer_idx].cursor_item) {
            let cur = s.peers[peer_idx].cursor_item;
            s.peers[peer_idx].cursor_item = item::empty_stack();
            let rem = player::give_item_remainder(pmgr.players[pidx], cur);
            if rem > 0 {
                let p = pmgr.players[pidx];
                var dstack = cur;
                dstack.count = rem;
                let _ = drops::spawn_dim(drop_store, p.dim, p.x, p.y + 1.3, p.z, dstack);
            }
        }
        for gi in 9 {
            if !item::is_empty(s.peers[peer_idx].craft_grid[gi]) {
                let gst = s.peers[peer_idx].craft_grid[gi];
                s.peers[peer_idx].craft_grid[gi] = item::empty_stack();
                let rem = player::give_item_remainder(pmgr.players[pidx], gst);
                if rem > 0 {
                    let p = pmgr.players[pidx];
                    var dstack = gst;
                    dstack.count = rem;
                    let _ = drops::spawn_dim(drop_store, p.dim, p.x, p.y + 1.3, p.z, dstack);
                }
            }
        }
        s.peers[peer_idx].created_output = item::empty_stack();
        let vid = pmgr.players[pidx].riding_entity_id;
        if vid > 0 {
            let midx = mob::find_by_entity_id(mobs, vid);
            if midx >= 0 && mobs.mobs[midx].rider_entity_id == pmgr.players[pidx].entity_id {
                mobs.mobs[midx].rider_entity_id = -1;
            }
        }
    }
    disconnect_bedrock_peer(s, peer_idx, w, pmgr, reason);
}

fn disconnect_bedrock_peer(
    s:        Server&,
    peer_idx: i64,
    w:        world::World&,
    pmgr:     player::Manager&,
    reason:   const u8[:],
) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active { return; }
    flush_peer_ack_batch(s, peer_idx);
    let was_nn = s.peers[peer_idx].is_nethernet;
    let nn_slot = s.peers[peer_idx].nn_slot;
    let pidx = s.peers[peer_idx].player_idx;
    let has_cuuid = s.peers[peer_idx].has_client_uuid;
    let cuuid = s.peers[peer_idx].client_uuid;
    if pidx >= 0 && pidx < pmgr.players.len {
        if !item::is_empty(s.peers[peer_idx].cursor_item) {
            let cur = s.peers[peer_idx].cursor_item;
            let _ = player::give_item_remainder(pmgr.players[pidx], cur);
        }
        for gi in 9 {
            if !item::is_empty(s.peers[peer_idx].craft_grid[gi]) {
                let gst = s.peers[peer_idx].craft_grid[gi];
                let _ = player::give_item_remainder(pmgr.players[pidx], gst);
            }
        }
    }
    s.peers[peer_idx].active = false;
    if pidx >= 0 && pidx < pmgr.players.len && s.peers[peer_idx].breaking {
        clear_peer_crack(s, peer_idx, pmgr, pidx);
    } else {
        clear_peer_break_slot(peer_idx);
    }
    s.peers[peer_idx].connected = false;
    s.peers[peer_idx].logged_in = false;
    s.peers[peer_idx].spawned = false;
    s.peers[peer_idx].initial_radius_sent = false;
    s.peers[peer_idx].rp_stack_sent = false;
    s.peers[peer_idx].start_game_sent = false;
    s.peers[peer_idx].pack_downloads.clear();
    s.peers[peer_idx].inv_opened = false;
    s.peers[peer_idx].open_window_id = 0;
    s.peers[peer_idx].open_container_type = 0;
    s.peers[peer_idx].open_is_ender_chest = false;
    s.peers[peer_idx].open_partner_checked = false;
    s.peers[peer_idx].open_has_partner = false;
    s.peers[peer_idx].open_partner_bx = 0;
    s.peers[peer_idx].open_partner_by = 0;
    s.peers[peer_idx].open_partner_bz = 0;
    s.peers[peer_idx].open_bx = 0;
    s.peers[peer_idx].open_by = 0;
    s.peers[peer_idx].open_bz = 0;
    s.peers[peer_idx].cursor_item = item::empty_stack();
    for gi in 9 { s.peers[peer_idx].craft_grid[gi] = item::empty_stack(); }
    s.peers[peer_idx].created_output = item::empty_stack();
    s.peers[peer_idx].breaking = false;
    s.peers[peer_idx].break_x = 0;
    s.peers[peer_idx].break_y = 0;
    s.peers[peer_idx].break_z = 0;
    s.peers[peer_idx].break_ticks = 0;
    s.peers[peer_idx].break_elapsed = 0;
    s.peers[peer_idx].break_stage = -1;
    s.peers[peer_idx].has_client_uuid = false;
    s.peers[peer_idx].entity_id = 0;
    s.peers[peer_idx].last_recv_ns = 0;
    s.peers[peer_idx].chunk_q_cx.clear();
    s.peers[peer_idx].chunk_q_cz.clear();
    s.peers[peer_idx].chunk_q_head = 0;
    s.peers[peer_idx].has_auth_tick = false;
    s.peers[peer_idx].last_auth_tick = 0;
    s.peers[peer_idx].compression_enabled = false;
    s.peers[peer_idx].is_nethernet = false;
    s.peers[peer_idx].nn_slot = -1;
    s.peers[peer_idx].cooldown_hud_enabled = false;
    s.peers[peer_idx].cooldown_hud_active = false;
    s.peers[peer_idx].cooldown_hud_step = -1;
    s.peers[peer_idx].pending_disconnect = false;
    s.peers[peer_idx].death_sent = false;
    s.peers[peer_idx].current_dim = world::DIM_OVERWORLD;
    s.peers[peer_idx].dim_change = ChangeDimensionState {};
    s.peers[peer_idx].portal_ticks = 0;
    s.peers[peer_idx].portal_cooldown = 0;
    s.peers[peer_idx].player_idx = -1;
    clear_peer_open_dim(peer_idx);
    reset_peer_dim_ambience(peer_idx);
    reset_peer_reasm(peer_idx);
    reset_peer_retx(peer_idx);
    reset_retx_window(peer_idx);
    reset_peer_recv_win(peer_idx);
    reset_peer_pack_state(peer_idx);
    shrink_idle_peer_buffers(s);
    if was_nn && nn_slot >= 0 {
        nethernet_release_slot(nn_slot);
    }
    if pidx >= 0 && pidx < pmgr.players.len {
        if w.persistence_on {
            g_poll_pkt.clear();
            format(g_poll_pkt, w.save_dir, "/playerdata");
            let _ = player_persistence::save_player_by_uuid(g_poll_pkt, pmgr.players[pidx]);
        }
        pmgr.players[pidx].online = false;
        player::release_skin_slot(pmgr, pidx);
        let dc_boat = boat::dismount_player(pmgr.players[pidx].entity_id, boat::ORIGIN_BEDROCK);
        if dc_boat > 0 {
            pmgr.players[pidx].riding_entity_id = -1;
            if has_spawned_peers(s) {
                g_poll_pkt.clear();
                bedrock_packets::encode_set_actor_link(g_poll_pkt, dc_boat, pmgr.players[pidx].entity_id, 0);
                broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_poll_pkt);
            }
        } else {
            let dc_mc = minecart::dismount_player(minecart::g_minecarts, pmgr.players[pidx]);
            if dc_mc > 0 {
                pmgr.players[pidx].riding_entity_id = -1;
                if has_spawned_peers(s) {
                    g_poll_pkt.clear();
                    bedrock_packets::encode_set_actor_link(g_poll_pkt, dc_mc, pmgr.players[pidx].entity_id, 0);
                    broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_poll_pkt);
                }
            } else if pmgr.players[pidx].riding_entity_id > 0 {
                let dc_mob = pmgr.players[pidx].riding_entity_id;
                pmgr.players[pidx].riding_entity_id = -1;
                if has_spawned_peers(s) {
                    g_poll_pkt.clear();
                    bedrock_packets::encode_set_actor_link(g_poll_pkt, dc_mob, pmgr.players[pidx].entity_id, 0);
                    broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_poll_pkt);
                }
            }
        }
        g_poll_pkt.clear();
        if reason.len > 0 {
            format(g_poll_pkt, "Player ", pmgr.players[pidx].username, " disconnected (Bedrock: ", reason, ")");
        } else {
            format(g_poll_pkt, "Player ", pmgr.players[pidx].username, " disconnected (Bedrock)");
        }
        logging::info("bedrock", g_poll_pkt);
        if has_spawned_peers(s) {
            g_poll_pkt.clear();
            bedrock_packets::encode_remove_actor(g_poll_pkt, pmgr.players[pidx].entity_id);
            broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_poll_pkt);
            g_poll_pkt.clear();
            bedrock_packets::encode_player_list_remove(g_poll_pkt, if has_cuuid { cuuid } else { pmgr.players[pidx].uuid });
            broadcast_game_packet(s, g_poll_pkt);
            g_poll_resp.clear();
            format(g_poll_resp, "§e", pmgr.players[pidx].username, " left the game");
            g_poll_pkt.clear();
            bedrock_packets::encode_text(g_poll_pkt, 0, "", g_poll_resp);
            broadcast_game_packet(s, g_poll_pkt);
        }
        let _ = plugin::emit_actor(plugin::EventKind.PlayerLeave, pmgr.players[pidx].username);
        anticheat::forget(anticheat::g_engine, pmgr.players[pidx].username);
    }
}

fn peer_item_has_vanishing_curse(stack: item::ItemStack) -> bool {
    if item::is_empty(stack) { return false; }
    return false;
}

fn drop_peer_transient_items_on_death(peer: BedrockPeer&, p: player::Player&, drop_store: drops::Store&) {
    if command::g_gamerules.keep_inventory { return; }
    let drop_y = p.y + 0.5;
    if !item::is_empty(peer.cursor_item) {
        let cur = peer.cursor_item;
        peer.cursor_item = item::empty_stack();
        if !peer_item_has_vanishing_curse(cur) {
            let _ = drops::spawn_dim(drop_store, p.dim, p.x, drop_y, p.z, cur);
        }
    }
    for gi in 9 {
        if !item::is_empty(peer.craft_grid[gi]) {
            let gst = peer.craft_grid[gi];
            peer.craft_grid[gi] = item::empty_stack();
            if !peer_item_has_vanishing_curse(gst) {
                let _ = drops::spawn_dim(drop_store, p.dim, p.x, drop_y, p.z, gst);
            }
        }
    }
    peer.created_output = item::empty_stack();
}

fn handle_connected_payload(
    s:          Server&,
    peer_idx:   i64,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if payload.len == 0 || peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active { return; }
    let pid = payload[0];
    if s.peers[peer_idx].pending_disconnect && pid != bedrock_packets::RAK_DISCONNECT { return; }
    if pid == bedrock_packets::RAK_CONN_REQUEST && payload.len >= 17 {
        let req_time, ok_t = binary::read_i64be(payload, 9);
        if ok_t {
            ensure_peer_retx(peer_idx);
            g_poll_pkt.clear();
            bedrock_packets::encode_conn_request_accepted_host(g_poll_pkt, s.peers[peer_idx].host, s.peers[peer_idx].port as u16, req_time, time_ns() / 1000000);
            send_reliable(s, peer_idx, g_poll_pkt);
        }
    } else if pid == bedrock_packets::RAK_NEW_INCOMING_CONN {
        ensure_peer_retx(peer_idx);
        s.peers[peer_idx].connected = true;
        g_poll_pkt.clear();
        format(g_poll_pkt, "RakNet session established with ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port);
        logging::info("bedrock", g_poll_pkt);
    } else if pid == bedrock_packets::RAK_CONNECTED_PING && payload.len >= 9 {
        let ptime, ok_p = binary::read_i64be(payload, 1);
        if ok_p {
            ensure_peer_retx(peer_idx);
            g_poll_pkt.clear();
            bedrock_packets::encode_connected_pong(g_poll_pkt, ptime, time_ns() / 1000000);
            send_reliable(s, peer_idx, g_poll_pkt);
        }
    } else if pid == bedrock_packets::RAK_DISCONNECT {
        disconnect_bedrock_peer_with_world(s, peer_idx, w, pmgr, drop_store, mobs, "client disconnect");
    } else if pid == bedrock_packets::RAK_GAME_BATCH {
        ensure_peer_retx(peer_idx);
        handle_game_packet(s, peer_idx, payload, w, pmgr, perms, drop_store, mobs, containers);
    }
}

fn find_or_alloc_reasm_slot(peer_idx: i64, split_id: u16, split_count: u32) -> i64 {
    var free_slot: i64 = -1;
    for si in REASM_SLOTS {
        if g_reasm[peer_idx].slots[si].active && g_reasm[peer_idx].slots[si].split_id == split_id && g_reasm[peer_idx].slots[si].count == split_count {
            return si;
        }
        if !g_reasm[peer_idx].slots[si].active && free_slot < 0 {
            free_slot = si;
        }
    }
    let chosen = if free_slot >= 0 { free_slot } else {
        let ev = g_reasm[peer_idx].next_evict % REASM_SLOTS;
        g_reasm[peer_idx].next_evict = (ev + 1) % REASM_SLOTS;
        ev
    };
    g_reasm[peer_idx].slots[chosen].active = true;
    g_reasm[peer_idx].slots[chosen].split_id = split_id;
    g_reasm[peer_idx].slots[chosen].count = split_count;
    g_reasm[peer_idx].slots[chosen].received = 0;
    for wi in 2 { g_reasm[peer_idx].slots[chosen].got_mask[wi] = 0; }
    return chosen;
}

fn feed_split_fragment(
    s:           Server&,
    peer_idx:    i64,
    split_count: u32,
    split_id:    u16,
    split_index: u32,
    frag:        const u8[:],
    w:           world::World&,
    pmgr:        player::Manager&,
    perms:       permission::Engine&,
    drop_store:  drops::Store&,
    mobs:        mob::Store&,
    containers:  container::Store&,
) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active { return; }
    if split_count == 0 || split_count > (MAX_SPLIT_PARTS as u32) || split_index >= split_count { return; }
    if frag.len > SPLIT_PART_CAP { return; }
    ensure_peer_reasm(peer_idx);
    if peer_idx >= g_reasm.len { return; }

    let si = find_or_alloc_reasm_slot(peer_idx, split_id, split_count);
    let word_idx = (split_index >> 6) as i64;
    let one_u64: u64 = 1;
    let bit:     u64 = one_u64 << (split_index & 63);
    var already_got = false;
    if (g_reasm[peer_idx].slots[si].got_mask[word_idx] & bit) != 0 {
        already_got = true;
    } else {
        g_reasm[peer_idx].slots[si].got_mask[word_idx] = g_reasm[peer_idx].slots[si].got_mask[word_idx] | bit;
    }
    if !already_got {
        g_reasm[peer_idx].slots[si].received++;
        g_reasm[peer_idx].slots[si].part_lens[split_index] = frag.len as u16;
        let base = split_index * SPLIT_PART_CAP;
        for i in frag.len {
            g_reasm[peer_idx].slots[si].part_bufs[base + i] = frag[i];
        }
    }

    if g_reasm[peer_idx].slots[si].received == g_reasm[peer_idx].slots[si].count {
        g_poll_full.clear();
        var pi: u32 = 0;
        while pi < g_reasm[peer_idx].slots[si].count {
            let base = pi * SPLIT_PART_CAP;
            let plen = g_reasm[peer_idx].slots[si].part_lens[pi] as i64;
            for i in plen {
                g_poll_full.push(g_reasm[peer_idx].slots[si].part_bufs[base + i]);
            }
            pi++;
        }
        g_reasm[peer_idx].slots[si].active = false;
        handle_connected_payload(s, peer_idx, g_poll_full, w, pmgr, perms, drop_store, mobs, containers);
    }
}

fn poll_nethernet_http(s: Server&, pmgr: player::Manager&) {
    if s.udp_fd < 0 { return; }
    nethernet_poll_http(s, pmgr);
}

fn poll(
    s:          Server&,
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if s.udp_fd < 0 { return; }
    let poll_t0 = clock_ns();
    nethernet_poll_http(s, pmgr);
    var count: i32 = 0;
    while count < MAX_UDP_DATAGRAMS_PER_TICK {
        let elapsed_ns = clock_ns() - poll_t0;
        if count > 0 && elapsed_ns >= POLL_UDP_RECV_BUDGET_NS { break; }
        if count == 0 && elapsed_ns >= POLL_TOTAL_BUDGET_NS { break; }
        g_poll_peer.clear();
        g_poll_data.clear();
        let n = net::udp_recvfrom(s.udp_fd, g_poll_peer, g_poll_data);
        if n <= 0 { break; }
        count++;

        let host, rport = split_peer(g_poll_peer);
        if rport <= 0 { continue; }
        if command::is_ip_banned(host) { continue; }
        g_poll_nn_msg.clear();
        let nn_handled, nn_peer_idx = nethernet_try_handle_udp(s, host, rport, g_poll_data, g_poll_nn_msg);
        if nn_handled {
            // Refresh idle timer on every authenticated SCTP packet (including SACK/HEARTBEAT
            // with g_poll_nn_msg.len == 0) so long 29+ MB pack transfers never trip the 20s idle timeout.
            if nn_peer_idx >= 0 && nn_peer_idx < s.peers.len && s.peers[nn_peer_idx].active {
                s.peers[nn_peer_idx].last_recv_ns = time_ns();
            }
            if g_poll_nn_msg.len > 0 && nn_peer_idx >= 0 && nn_peer_idx < s.peers.len && s.peers[nn_peer_idx].active && !s.peers[nn_peer_idx].pending_disconnect {
                handle_game_packet(s, nn_peer_idx, g_poll_nn_msg, w, pmgr, perms, drop_store, mobs, containers);
            }
            continue;
        }
        let pkt_id = g_poll_data[0];

        if (pkt_id == ID_UNCONNECTED_PING || pkt_id == ID_UNCONNECTED_PING_OPEN) && g_poll_data.len >= 25 && has_magic(g_poll_data, 9) {
            if !allow_unconnected_ping(host, time_ns()) {
                continue;
            }
            let ping_time, ok = binary::read_i64be(g_poll_data, 1);
            if ok {
                g_poll_resp.clear();
                build_unconnected_pong(s, ping_time, player::online_count(pmgr), g_poll_resp);
                let sent = net::udp_sendto(s.udp_fd, host, rport, g_poll_resp);
                if sent < 0 {
                    g_poll_pkt.clear();
                    format(g_poll_pkt, "Failed to send UnconnectedPong MOTD to ", host, ":", rport);
                    logging::warn("bedrock", g_poll_pkt);
                }
            }
        } else if pkt_id == ID_OPEN_CONN_REQ_1 && g_poll_data.len >= 18 && has_magic(g_poll_data, 1) {
            let rak_ver = g_poll_data[17];
            if rak_ver != 11 {
                g_poll_resp.clear();
                g_poll_resp.push(bedrock_packets::RAK_INCOMPATIBLE_PROTO);
                g_poll_resp.push(11);
                for b in RAKNET_MAGIC { g_poll_resp.push(b); }
                binary::write_u64be(g_poll_resp, s.server_guid);
                let _ = net::udp_sendto(s.udp_fd, host, rport, g_poll_resp);
                continue;
            }
            g_poll_resp.clear();
            g_poll_resp.push(ID_OPEN_CONN_REPLY_1);
            for b in RAKNET_MAGIC { g_poll_resp.push(b); }
            binary::write_u64be(g_poll_resp, s.server_guid);
            g_poll_resp.push(0);
            let raw_mtu = g_poll_data.len + 28;
            let mtu: u16 = if raw_mtu < 576 { 576 } else if raw_mtu > 1492 { 1492 } else { raw_mtu as u16 };
            binary::write_u16be(g_poll_resp, mtu);
            let _ = net::udp_sendto(s.udp_fd, host, rport, g_poll_resp);
        } else if pkt_id == bedrock_packets::RAK_ACK || pkt_id == bedrock_packets::RAK_NACK {
            let peer_idx = find_active_peer(s, host, rport);
            if peer_idx >= 0 && !s.peers[peer_idx].is_nethernet {
                let is_nack = pkt_id == bedrock_packets::RAK_NACK;
                if !is_nack || s.peers[peer_idx].connected {
                    s.peers[peer_idx].last_recv_ns = time_ns();
                    handle_ack_nack(s, peer_idx, g_poll_data, is_nack);
                }
            }
        } else if pkt_id == ID_OPEN_CONN_REQ_2 && g_poll_data.len >= 26 && has_magic(g_poll_data, 1) {
            let existing = find_active_peer(s, host, rport);
            if existing >= 0 && (
                s.peers[existing].connected
                || s.peers[existing].logged_in
                || s.peers[existing].spawned
                || s.peers[existing].is_nethernet
                || s.peers[existing].player_idx >= 0
            ) {
                continue;
            }
            let pidx = if existing >= 0 { existing } else { ensure_peer_preauth(s, host, rport) };
            if pidx < 0 { continue; }
            let addr_len: i64 = if g_poll_data[17] == 6 { 29 } else { 7 };
            let req_mtu, ok_m = binary::read_u16be(g_poll_data, 17 + addr_len);
            let mtu: u16 = if ok_m && req_mtu >= 576 && req_mtu <= 1492 { req_mtu } else { 1400 };
            s.peers[pidx].mtu = mtu;
            s.peers[pidx].send_seq = 0;
            s.peers[pidx].msg_idx = 0;
            s.peers[pidx].order_idx = 0;
            s.peers[pidx].next_split = 0;
            s.peers[pidx].connected = false;
            s.peers[pidx].logged_in = false;
            s.peers[pidx].rp_stack_sent = false;
            s.peers[pidx].start_game_sent = false;
            s.peers[pidx].pack_downloads.clear();
            s.peers[pidx].spawned = false;
            s.peers[pidx].initial_radius_sent = false;
            s.peers[pidx].player_idx = -1;
            s.peers[pidx].chunk_q_cx.clear();
            s.peers[pidx].chunk_q_cz.clear();
            s.peers[pidx].chunk_q_head = 0;
            s.peers[pidx].has_auth_tick = false;
            s.peers[pidx].last_auth_tick = 0;
            s.peers[pidx].compression_enabled = false;
            s.peers[pidx].death_sent = false;
            s.peers[pidx].pending_disconnect = false;
            s.peers[pidx].last_recv_ns = time_ns();
            clear_peer_open_dim(pidx);
            clear_peer_break_slot(pidx);
            reset_peer_dim_ambience(pidx);
            reset_peer_reasm(pidx);
            reset_peer_retx(pidx);
            reset_retx_window(pidx);
            reset_peer_recv_win(pidx);
            reset_peer_pack_state(pidx);
            g_poll_resp.clear();
            g_poll_resp.push(ID_OPEN_CONN_REPLY_2);
            for b in RAKNET_MAGIC { g_poll_resp.push(b); }
            binary::write_u64be(g_poll_resp, s.server_guid);
            bedrock_packets::write_raknet_ipv4_host(g_poll_resp, host, rport as u16);
            binary::write_u16be(g_poll_resp, mtu);
            g_poll_resp.push(0);
            let _ = net::udp_sendto(s.udp_fd, host, rport, g_poll_resp);
        } else if pkt_id >= 0x80 && pkt_id <= 0x8F && g_poll_data.len >= 4 {
            let existing = find_active_peer(s, host, rport);
            if existing >= 0 && s.peers[existing].is_nethernet {
                continue;
            }
            if existing < 0 && !s.auth_disabled {
                continue;
            }
            // Headless tests (tests/test_crossplay.goose:814-832, tests/test_server.goose:366-376)
            // send raw FrameSet PK_LOGIN without ID_OPEN_CONN_REQ_2 when auth_disabled is true;
            // allocate only a lightweight pre-auth slot until a valid RakNet/GamePacket payload arrives.
            let peer_idx = if existing >= 0 { existing } else { ensure_peer_preauth(s, host, rport) };
            if peer_idx < 0 { continue; }
            if existing < 0 {
                clear_peer_break_slot(peer_idx);
                reset_peer_dim_ambience(peer_idx);
                reset_retx_window(peer_idx);
                reset_peer_recv_win(peer_idx);
                reset_peer_pack_state(peer_idx);
            }
            let seq, ok_seq = bedrock_packets::read_u24le(g_poll_data, 1);
            if !ok_seq { continue; }
            if peer_idx < RAKNET_MAX_PEERS {
                ensure_peer_recv_win_owner(peer_idx, s, host, rport);
            }
            let win_res = if peer_idx < RAKNET_MAX_PEERS {
                rak_recv_window_accept(g_peer_recv_win[peer_idx], seq)
            } else {
                RAK_SEQ_ACCEPT
            };
            if win_res == RAK_SEQ_OUT_OF_WINDOW {
                continue;
            }
            s.peers[peer_idx].last_recv_ns = time_ns();
            queue_peer_ack(s, peer_idx, host, rport, seq);
            if win_res == RAK_SEQ_DUPLICATE || s.peers[peer_idx].pending_disconnect {
                continue;
            }
            var foff: i64 = 4;
            while foff < g_poll_data.len {
                if !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { break; }
                let pf = bedrock_packets::parse_frameset_frame(g_poll_data, foff);
                if !pf.ok { break; }
                if pf.payload_len > 0 {
                    let frag = g_poll_data[pf.payload_start..pf.payload_start + pf.payload_len];
                    if pf.is_split {
                        feed_split_fragment(s, peer_idx, pf.split_count, pf.split_id, pf.split_index, frag, w, pmgr, perms, drop_store, mobs, containers);
                    } else {
                        handle_connected_payload(s, peer_idx, frag, w, pmgr, perms, drop_store, mobs, containers);
                    }
                    if !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect { break; }
                }
                foff = pf.next_off;
            }
        }
    }
    for pi in s.peers.len {
        if pi >= RAKNET_MAX_PEERS { break; }
        if g_poll_ack_batches[pi].count > 0 {
            flush_peer_ack_batch(s, pi);
        }
    }
    if !has_active_peers(s) {
        shrink_idle_peers(s);
        return;
    }
    // Retransmit any un-ACKed RakNet frames (prevents ReliableOrdered stalls on pause/packet loss),
    // disconnect closed/timed-out peers (DTLS close_notify/fatal, SCTP shutdown/abort, or 20s idle),
    // initiate Bedrock death -> Respawn handshake on player death, and pace queued chunk delivery.
    if (clock_ns() - poll_t0) < POLL_TOTAL_BUDGET_NS {
        tick_retx(s);
    }
    if (clock_ns() - poll_t0) < POLL_TOTAL_BUDGET_NS {
        dtls_tick_sctp_retx(s);
    }
    if (clock_ns() - poll_t0) < POLL_TOTAL_BUDGET_NS {
        pump_pack_chunks(s);
    }
    let now_ns = time_ns();
    for pi in s.peers.len {
        if !s.peers[pi].active { continue; }
        if s.peers[pi].pending_disconnect {
            if pi >= RAKNET_MAX_PEERS {
                disconnect_bedrock_peer_with_world(s, pi, w, pmgr, drop_store, mobs, "transport closed");
                continue;
            }
            if g_peer_dc_since_ns[pi] == 0 {
                g_peer_dc_since_ns[pi] = now_ns;
            }
            // ICR-W11-06-01: Hold both RakNet and live NetherNet pending_disconnect slots until
            // in-flight bytes (retx_in_flight / sctp.cc.flight_size) drain or 750ms expires.
            let acked = if s.peers[pi].is_nethernet {
                dtls_sctp_flight_size(s.peers[pi].nn_slot) <= 0
            } else {
                retx_in_flight(pi) <= 0
            };
            let expired = now_ns < g_peer_dc_since_ns[pi] || (now_ns - g_peer_dc_since_ns[pi]) >= PENDING_DISCONNECT_FLUSH_NS;
            if acked || expired {
                disconnect_bedrock_peer_with_world(s, pi, w, pmgr, drop_store, mobs, "transport closed");
            }
            continue;
        }
        let idle_limit_ns = if s.peers[pi].connected || s.peers[pi].logged_in || s.peers[pi].is_nethernet {
            CONNECTED_IDLE_TIMEOUT_NS
        } else {
            PREAUTH_IDLE_TIMEOUT_NS
        };
        if s.peers[pi].last_recv_ns > now_ns {
            s.peers[pi].last_recv_ns = now_ns;
        }
        if s.peers[pi].last_recv_ns > 0 && (now_ns - s.peers[pi].last_recv_ns) > idle_limit_ns {
            disconnect_bedrock_peer_with_world(s, pi, w, pmgr, drop_store, mobs, "timed out");
            continue;
        }
        if s.peers[pi].spawned {
            let pidx = s.peers[pi].player_idx;
            if pidx >= 0 && pidx < pmgr.players.len {
                let dp = pmgr.players[pidx];
                if (!dp.alive || dp.health <= 0.0) && !s.peers[pi].death_sent {
                    s.peers[pi].death_sent = true;
                    drop_peer_transient_items_on_death(s.peers[pi], pmgr.players[pidx], drop_store);
                    sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, false, true);
                    g_poll_pkt.clear();
                    bedrock_packets::encode_actor_event(g_poll_pkt, dp.entity_id as! u64, 3, 0);
                    broadcast_game_packet_dim(s, dp.dim, g_poll_pkt);
                    var rx: f64 = 0.0;
                    var ry: f64 = 64.0;
                    var rz: f64 = 0.0;
                    if dp.has_respawn_point {
                        rx = dp.respawn_x;
                        ry = dp.respawn_y;
                        rz = dp.respawn_z;
                    } else {
                        let sx, sy, sz = world::find_safe_spawn(w);
                        rx = sx + 0.5;
                        ry = sy;
                        rz = sz + 0.5;
                    }
                    g_poll_pkt.clear();
                    bedrock_packets::encode_respawn(g_poll_pkt, rx as f32, (ry + 1.62) as f32, rz as f32, bedrock_packets::RESPAWN_SEARCHING, dp.entity_id as! u64);
                    send_reliable(s, pi, g_poll_pkt);
                    g_poll_pkt.clear();
                    bedrock_packets::encode_respawn(g_poll_pkt, rx as f32, (ry + 1.62) as f32, rz as f32, bedrock_packets::RESPAWN_READY, dp.entity_id as! u64);
                    send_reliable(s, pi, g_poll_pkt);
                }
            }
        }
    }
    shrink_idle_peers(s);
    if (clock_ns() - poll_t0) < POLL_TOTAL_BUDGET_NS {
        pump_queued_chunks(s, w);
    }
}
