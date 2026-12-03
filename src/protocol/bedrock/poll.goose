// Bedrock Edition RakNet connected payload dispatcher, 4-slot split reassembler, and UDP poll loop.
namespace bedrock_proto;

import std;
import os;
import binary;
import core.net;
import core.logging;
import entity.drops;
import gameplay.container;
import gameplay.permission;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import entity.player;
import entity.player.persistence;
import entity.mob;
import entity.boat;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.nethernet;
import protocol.bedrock.session;
import protocol.bedrock.play;

const MAX_UDP_DATAGRAMS_PER_TICK: i32 = 128; // cap per-tick UDP recv loop so bursts cannot starve 20 Hz tick

var g_poll_peer:   u8[>..] = [];
var g_poll_data:   u8[>..] = [];
var g_poll_nn_msg: u8[>..] = [];
var g_poll_resp:   u8[>..] = [];
var g_poll_ack:    u8[>..] = [];
var g_poll_full:   u8[>..] = [];
var g_poll_pkt:    u8[>..] = [];

fn disconnect_bedrock_peer(
    s:        Server&,
    peer_idx: i64,
    w:        world::World&,
    pmgr:     player::Manager&,
    reason:   const u8[:],
) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active { return; }
    let was_nn = s.peers[peer_idx].is_nethernet;
    let nn_slot = s.peers[peer_idx].nn_slot;
    let pidx = s.peers[peer_idx].player_idx;
    let has_cuuid = s.peers[peer_idx].has_client_uuid;
    let cuuid = s.peers[peer_idx].client_uuid;
    s.peers[peer_idx].active = false;
    s.peers[peer_idx].connected = false;
    s.peers[peer_idx].spawned = false;
    s.peers[peer_idx].rp_stack_sent = false;
    s.peers[peer_idx].start_game_sent = false;
    s.peers[peer_idx].pack_downloads.clear();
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
    reset_peer_reasm(peer_idx);
    reset_peer_retx(peer_idx);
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
                broadcast_game_packet(s, g_poll_pkt);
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
            broadcast_game_packet(s, g_poll_pkt);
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
    if payload.len == 0 { return; }
    let pid = payload[0];
    if pid == bedrock_packets::RAK_CONN_REQUEST && payload.len >= 17 {
        let req_time, ok_t = binary::read_i64be(payload, 9);
        if ok_t {
            g_poll_pkt.clear();
            bedrock_packets::encode_conn_request_accepted_host(g_poll_pkt, s.peers[peer_idx].host, s.peers[peer_idx].port as u16, req_time, time_ns() / 1000000);
            send_reliable(s, peer_idx, g_poll_pkt);
        }
    } else if pid == bedrock_packets::RAK_NEW_INCOMING_CONN {
        s.peers[peer_idx].connected = true;
        g_poll_pkt.clear();
        format(g_poll_pkt, "RakNet session established with ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port);
        logging::info("bedrock", g_poll_pkt);
    } else if pid == bedrock_packets::RAK_CONNECTED_PING && payload.len >= 9 {
        let ptime, ok_p = binary::read_i64be(payload, 1);
        if ok_p {
            g_poll_pkt.clear();
            bedrock_packets::encode_connected_pong(g_poll_pkt, ptime, time_ns() / 1000000);
            send_reliable(s, peer_idx, g_poll_pkt);
        }
    } else if pid == bedrock_packets::RAK_DISCONNECT {
        disconnect_bedrock_peer(s, peer_idx, w, pmgr, "client disconnect");
    } else if pid == bedrock_packets::RAK_GAME_BATCH {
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
    if peer_idx < 0 || peer_idx >= g_reasm.len { return; }
    if split_count == 0 || split_count > (MAX_SPLIT_PARTS as u32) || split_index >= split_count { return; }
    if frag.len > SPLIT_PART_CAP { return; }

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
    nethernet_poll_http(s, pmgr);
    var count: i32 = 0;
    while count < MAX_UDP_DATAGRAMS_PER_TICK {
        g_poll_peer.clear();
        g_poll_data.clear();
        let n = net::udp_recvfrom(s.udp_fd, g_poll_peer, g_poll_data);
        if n <= 0 { break; }
        count++;

        let host, rport = split_peer(g_poll_peer);
        if rport <= 0 { continue; }
        g_poll_nn_msg.clear();
        let nn_handled, nn_peer_idx = nethernet_try_handle_udp(s, host, rport, g_poll_data, g_poll_nn_msg);
        if nn_handled {
            if g_poll_nn_msg.len > 0 && nn_peer_idx >= 0 {
                handle_game_packet(s, nn_peer_idx, g_poll_nn_msg, w, pmgr, perms, drop_store, mobs, containers);
            }
            continue;
        }
        let pkt_id = g_poll_data[0];

        if (pkt_id == ID_UNCONNECTED_PING || pkt_id == ID_UNCONNECTED_PING_OPEN) && g_poll_data.len >= 25 && has_magic(g_poll_data, 9) {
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
            let peer_idx = ensure_peer(s, host, rport);
            if peer_idx >= 0 {
                s.peers[peer_idx].last_recv_ns = time_ns();
                handle_ack_nack(s, peer_idx, g_poll_data, pkt_id == bedrock_packets::RAK_NACK);
            }
        } else if pkt_id == ID_OPEN_CONN_REQ_2 && g_poll_data.len >= 26 && has_magic(g_poll_data, 1) {
            let pidx = ensure_peer(s, host, rport);
            let addr_len: i64 = if g_poll_data[17] == 6 { 29 } else { 7 };
            let req_mtu, ok_m = binary::read_u16be(g_poll_data, 17 + addr_len);
            let mtu: u16 = if ok_m && req_mtu >= 576 && req_mtu <= 1492 { req_mtu } else { 1400 };
            if pidx >= 0 {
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
                reset_peer_reasm(pidx);
                reset_peer_retx(pidx);
            }
            g_poll_resp.clear();
            g_poll_resp.push(ID_OPEN_CONN_REPLY_2);
            for b in RAKNET_MAGIC { g_poll_resp.push(b); }
            binary::write_u64be(g_poll_resp, s.server_guid);
            bedrock_packets::write_raknet_ipv4_host(g_poll_resp, host, rport as u16);
            binary::write_u16be(g_poll_resp, mtu);
            g_poll_resp.push(0);
            let _ = net::udp_sendto(s.udp_fd, host, rport, g_poll_resp);
        } else if pkt_id >= 0x80 && pkt_id <= 0x8F && g_poll_data.len >= 4 {
            let peer_idx = ensure_peer(s, host, rport);
            if peer_idx >= 0 {
                s.peers[peer_idx].last_recv_ns = time_ns();
            }
            let seq, ok_seq = bedrock_packets::read_u24le(g_poll_data, 1);
            if ok_seq {
                g_poll_ack.clear();
                bedrock_packets::encode_ack_single(g_poll_ack, false, seq);
                let _ = net::udp_sendto(s.udp_fd, host, rport, g_poll_ack);
            }
            if peer_idx >= 0 {
                var foff: i64 = 4;
                while foff < g_poll_data.len {
                    let pf = bedrock_packets::parse_frameset_frame(g_poll_data, foff);
                    if !pf.ok { break; }
                    if pf.payload_len > 0 {
                        let frag = g_poll_data[pf.payload_start..pf.payload_start + pf.payload_len];
                        if pf.is_split {
                            feed_split_fragment(s, peer_idx, pf.split_count, pf.split_id, pf.split_index, frag, w, pmgr, perms, drop_store, mobs, containers);
                        } else {
                            handle_connected_payload(s, peer_idx, frag, w, pmgr, perms, drop_store, mobs, containers);
                        }
                    }
                    foff = pf.next_off;
                }
            }
        }
    }
    if !has_active_peers(s) { return; }
    // Retransmit any un-ACKed RakNet frames (prevents ReliableOrdered stalls on pause/packet loss),
    // disconnect closed/timed-out peers (DTLS close_notify/fatal, SCTP shutdown/abort, or 20s idle),
    // initiate Bedrock death -> Respawn handshake on player death, and pace queued chunk delivery.
    tick_retx(s);
    dtls_tick_sctp_retx(s);
    let now_ns = time_ns();
    for pi in s.peers.len {
        if !s.peers[pi].active { continue; }
        if s.peers[pi].pending_disconnect {
            disconnect_bedrock_peer(s, pi, w, pmgr, "transport closed");
            continue;
        }
        if s.peers[pi].last_recv_ns > 0 && (now_ns - s.peers[pi].last_recv_ns) > 20000000000 {
            disconnect_bedrock_peer(s, pi, w, pmgr, "timed out");
            continue;
        }
        if s.peers[pi].spawned {
            let pidx = s.peers[pi].player_idx;
            if pidx >= 0 && pidx < pmgr.players.len {
                let dp = pmgr.players[pidx];
                if (!dp.alive || dp.health <= 0.0) && !s.peers[pi].death_sent {
                    s.peers[pi].death_sent = true;
                    sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, false, true);
                    g_poll_pkt.clear();
                    bedrock_packets::encode_actor_event(g_poll_pkt, dp.entity_id as! u64, 3, 0);
                    broadcast_game_packet(s, g_poll_pkt);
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
            if s.peers[pi].chunk_q_head < s.peers[pi].chunk_q_cx.len {
                pump_peer_chunks(s, pi, w, 16);
            }
        }
    }
}
