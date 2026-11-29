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
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.nethernet;
import protocol.bedrock.session;
import protocol.bedrock.play;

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
            var acc: u8[>..] = [];
            bedrock_packets::encode_conn_request_accepted_host(acc, s.peers[peer_idx].host, s.peers[peer_idx].port as u16, req_time, time_ns() / 1000000);
            send_reliable(s, peer_idx, acc);
        }
    } else if pid == bedrock_packets::RAK_NEW_INCOMING_CONN {
        s.peers[peer_idx].connected = true;
        var clog: u8[>..] = [];
        format(clog, "RakNet session established with ", s.peers[peer_idx].host, ":", s.peers[peer_idx].port);
        logging::info("bedrock", clog);
    } else if pid == bedrock_packets::RAK_CONNECTED_PING && payload.len >= 9 {
        let ptime, ok_p = binary::read_i64be(payload, 1);
        if ok_p {
            var pong: u8[>..] = [];
            bedrock_packets::encode_connected_pong(pong, ptime, time_ns() / 1000000);
            send_reliable(s, peer_idx, pong);
        }
    } else if pid == bedrock_packets::RAK_DISCONNECT {
        s.peers[peer_idx].active = false;
        let pidx = s.peers[peer_idx].player_idx;
        if pidx >= 0 && pidx < pmgr.players.len {
            if w.persistence_on {
                var pdata_dir: u8[>..] = [];
                format(pdata_dir, w.save_dir, "/playerdata");
                let _ = player_persistence::save_player_by_uuid(pdata_dir, pmgr.players[pidx]);
            }
            pmgr.players[pidx].online = false;
            var dlog: u8[>..] = [];
            format(dlog, "Player ", pmgr.players[pidx].username, " disconnected (Bedrock)");
            logging::info("bedrock", dlog);
            var rem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(rem, pmgr.players[pidx].entity_id);
            broadcast_game_packet(s, rem);
            let _ = plugin::emit_actor(plugin::EventKind.PlayerLeave, pmgr.players[pidx].username);
            anticheat::forget(anticheat::g_engine, pmgr.players[pidx].username);
        }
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
        var full: u8[>..] = [];
        var pi:   u32     = 0;
        while pi < g_reasm[peer_idx].slots[si].count {
            let base = pi * SPLIT_PART_CAP;
            let plen = g_reasm[peer_idx].slots[si].part_lens[pi] as i64;
            for i in plen {
                full.push(g_reasm[peer_idx].slots[si].part_bufs[base + i]);
            }
            pi++;
        }
        g_reasm[peer_idx].slots[si].active = false;
        handle_connected_payload(s, peer_idx, full, w, pmgr, perms, drop_store, mobs, containers);
    }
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
    var count = 0;
    while count < 256 {
        var peer: u8[>..] = [];
        var data: u8[>..] = [];
        let n = net::udp_recvfrom(s.udp_fd, peer, data);
        if n <= 0 { break; }
        count++;

        let host, rport = split_peer(peer);
        if rport <= 0 { continue; }
        var nn_game_msg: u8[>..] = [];
        let nn_handled, nn_peer_idx = nethernet_try_handle_udp(s, host, rport, data, nn_game_msg);
        if nn_handled {
            if nn_game_msg.len > 0 && nn_peer_idx >= 0 {
                handle_game_packet(s, nn_peer_idx, nn_game_msg, w, pmgr, perms, drop_store, mobs, containers);
            }
            continue;
        }
        let pkt_id = data[0];

        if (pkt_id == ID_UNCONNECTED_PING || pkt_id == ID_UNCONNECTED_PING_OPEN) && data.len >= 25 && has_magic(data, 9) {
            let ping_time, ok = binary::read_i64be(data, 1);
            if ok {
                var resp: u8[>..] = [];
                build_unconnected_pong(s, ping_time, player::online_count(pmgr), resp);
                let sent = net::udp_sendto(s.udp_fd, host, rport, resp);
                if sent < 0 {
                    var wlog: u8[>..] = [];
                    format(wlog, "Failed to send UnconnectedPong MOTD to ", host, ":", rport);
                    logging::warn("bedrock", wlog);
                }
            }
        } else if pkt_id == ID_OPEN_CONN_REQ_1 && data.len >= 18 && has_magic(data, 1) {
            let rak_ver = data[17];
            if rak_ver != 11 {
                var inc: u8[>..] = [];
                inc.push(bedrock_packets::RAK_INCOMPATIBLE_PROTO);
                inc.push(11);
                for b in RAKNET_MAGIC { inc.push(b); }
                binary::write_u64be(inc, s.server_guid);
                let _ = net::udp_sendto(s.udp_fd, host, rport, inc);
                continue;
            }
            var resp: u8[>..] = [];
            resp.push(ID_OPEN_CONN_REPLY_1);
            for b in RAKNET_MAGIC { resp.push(b); }
            binary::write_u64be(resp, s.server_guid);
            resp.push(0);
            let raw_mtu = data.len + 28;
            let mtu: u16 = if raw_mtu < 576 { 576 } else if raw_mtu > 1492 { 1492 } else { raw_mtu as u16 };
            binary::write_u16be(resp, mtu);
            let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
        } else if pkt_id == bedrock_packets::RAK_ACK || pkt_id == bedrock_packets::RAK_NACK {
            let peer_idx = ensure_peer(s, host, rport);
            if peer_idx >= 0 {
                handle_ack_nack(s, peer_idx, data, pkt_id == bedrock_packets::RAK_NACK);
            }
        } else if pkt_id == ID_OPEN_CONN_REQ_2 && data.len >= 26 && has_magic(data, 1) {
            let pidx = ensure_peer(s, host, rport);
            let addr_len: i64 = if data[17] == 6 { 29 } else { 7 };
            let req_mtu, ok_m = binary::read_u16be(data, 17 + addr_len);
            let mtu: u16 = if ok_m && req_mtu >= 576 && req_mtu <= 1492 { req_mtu } else { 1400 };
            if pidx >= 0 {
                s.peers[pidx].mtu = mtu;
                s.peers[pidx].send_seq = 0;
                s.peers[pidx].msg_idx = 0;
                s.peers[pidx].order_idx = 0;
                s.peers[pidx].next_split = 0;
                s.peers[pidx].connected = false;
                s.peers[pidx].logged_in = false;
                s.peers[pidx].spawned = false;
                s.peers[pidx].initial_radius_sent = false;
                s.peers[pidx].player_idx = -1;
                s.peers[pidx].chunk_q_cx.clear();
                s.peers[pidx].chunk_q_cz.clear();
                s.peers[pidx].chunk_q_head = 0;
                s.peers[pidx].has_auth_tick = false;
                s.peers[pidx].last_auth_tick = 0;
                s.peers[pidx].compression_enabled = false;
                reset_peer_reasm(pidx);
                reset_peer_retx(pidx);
            }
            var resp: u8[>..] = [];
            resp.push(ID_OPEN_CONN_REPLY_2);
            for b in RAKNET_MAGIC { resp.push(b); }
            binary::write_u64be(resp, s.server_guid);
            bedrock_packets::write_raknet_ipv4_host(resp, host, rport as u16);
            binary::write_u16be(resp, mtu);
            resp.push(0);
            let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
        } else if pkt_id >= 0x80 && pkt_id <= 0x8F && data.len >= 4 {
            let peer_idx = ensure_peer(s, host, rport);
            let seq, ok_seq = bedrock_packets::read_u24le(data, 1);
            if ok_seq {
                var ack: u8[>..] = [];
                bedrock_packets::encode_ack_single(ack, false, seq);
                let _ = net::udp_sendto(s.udp_fd, host, rport, ack);
            }
            if peer_idx >= 0 {
                var foff: i64 = 4;
                while foff < data.len {
                    let pf = bedrock_packets::parse_frameset_frame(data, foff);
                    if !pf.ok { break; }
                    if pf.payload_len > 0 {
                        let frag = data[pf.payload_start..pf.payload_start + pf.payload_len];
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
    // Retransmit any un-ACKed RakNet frames (prevents ReliableOrdered stalls on pause/packet loss)
    // and pace queued chunk delivery so UDP receive buffers never overflow.
    tick_retx(s);
    for pi in s.peers.len {
        if s.peers[pi].active && s.peers[pi].spawned && s.peers[pi].chunk_q_head < s.peers[pi].chunk_q_cx.len {
            pump_peer_chunks(s, pi, w, 4);
        }
    }
}
