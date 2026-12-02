// RakNet v11 MTU splitting, 1024-slot retransmission ring with timeout resend, ACK/NACK, and reassembler.
//
// Invariants:
// - `retx_store` ignores frames > 1500 B and indexes `g_retx[peer_idx]` via `seq & RETX_MASK` (511).
// - `tick_retx` resends un-ACKed RakNet frames after 250 ms, caps resends at 16 frames/peer/tick,
//   and evicts entries after 24 retries; NetherNet peers bypass RakNet via `dtls_send_nethernet_reliable`.
// - `send_reliable` clamps MTU split chunk size to [400, 1350] bytes.
namespace bedrock_proto;

import std;
import os;
import binary;
import core.net;
import core.version;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.dtls;

var g_rak_frame: u8[>..] = [];
var g_rak_ev:    u8[>..] = [];
var g_rak_ver:   u8[>..] = [];
var g_rak_motd:  u8[>..] = [];

fn has_active_peers(s: Server&) -> bool {
    for i in s.peers.len {
        if s.peers[i].active { return true; }
    }
    return false;
}

fn has_spawned_peers(s: Server&) -> bool {
    for i in s.peers.len {
        if s.peers[i].active && s.peers[i].spawned && s.peers[i].port > 0 { return true; }
    }
    return false;
}

fn retx_store(peer_idx: i64, seq: u32, frame: const u8[:]) {
    if peer_idx < 0 || peer_idx >= g_retx.len || frame.len > 1500 { return; }
    let slot = (seq & RETX_MASK) as i64;
    g_retx[peer_idx].entries[slot].valid = true;
    g_retx[peer_idx].entries[slot].seq = seq;
    g_retx[peer_idx].entries[slot].len = frame.len as u16;
    g_retx[peer_idx].entries[slot].retries = 0;
    g_retx[peer_idx].entries[slot].sent_ns = time_ns();
    for i in frame.len { g_retx[peer_idx].entries[slot].data[i] = frame[i]; }
}

fn handle_ack_nack(s: Server&, peer_idx: i64, data: const u8[:], is_nack: bool) {
    if peer_idx < 0 || peer_idx >= g_retx.len || data.len < 3 { return; }
    let rec_cnt, ok_c = binary::read_u16be(data, 1);
    if !ok_c { return; }
    let now = time_ns();
    var off: i64 = 3;
    for _ in rec_cnt {
        if off + 4 > data.len { break; }
        let single = data[off] != 0;
        off++;
        let start_seq, ok1 = bedrock_packets::read_u24le(data, off);
        if !ok1 { break; }
        off += 3;
        var end_seq = start_seq;
        if !single {
            let es, ok2 = bedrock_packets::read_u24le(data, off);
            if !ok2 { break; }
            off += 3;
            end_seq = es;
        }
        var seq = start_seq;
        var lim = 0;
        while seq <= end_seq && lim < 512 {
            let slot = (seq & RETX_MASK) as i64;
            if g_retx[peer_idx].entries[slot].valid && g_retx[peer_idx].entries[slot].seq == seq {
                if is_nack {
                    let flen = g_retx[peer_idx].entries[slot].len as i64;
                    g_retx[peer_idx].entries[slot].sent_ns = now;
                    let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, g_retx[peer_idx].entries[slot].data[..flen]);
                } else {
                    g_retx[peer_idx].entries[slot].valid = false;
                }
            }
            seq++;
            lim++;
        }
    }
}

// Periodically retransmit un-ACKed RakNet frames (after 250ms) so pausing/packet loss
// can never permanently stall ReliableOrdered channel 0.
fn tick_retx(s: Server&) {
    if s.udp_fd < 0 || !has_active_peers(s) { return; }
    let now = time_ns();
    for pi in s.peers.len {
        if !s.peers[pi].active || s.peers[pi].is_nethernet || s.peers[pi].port <= 0 || pi >= g_retx.len { continue; }
        var resent = 0;
        for slot in RETX_SLOTS {
            if !g_retx[pi].entries[slot].valid { continue; }
            if now - g_retx[pi].entries[slot].sent_ns < 250000000 { continue; }
            if g_retx[pi].entries[slot].retries >= 24 {
                g_retx[pi].entries[slot].valid = false;
                continue;
            }
            let flen = g_retx[pi].entries[slot].len as i64;
            g_retx[pi].entries[slot].sent_ns = now;
            g_retx[pi].entries[slot].retries++;
            let _ = net::udp_sendto(s.udp_fd, s.peers[pi].host, s.peers[pi].port, g_retx[pi].entries[slot].data[..flen]);
            resent++;
            if resent >= 16 { break; }
        }
    }
}

fn send_reliable(s: Server&, peer_idx: i64, payload: const u8[:]) {
    if s.udp_fd < 0 || peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || s.peers[peer_idx].port <= 0 { return; }
    if s.peers[peer_idx].is_nethernet {
        dtls_send_nethernet_reliable(s, peer_idx, payload);
        return;
    }
    var max_chunk: i64 = (s.peers[peer_idx].mtu as i64) - 64;
    if max_chunk < 400 { max_chunk = 400; }
    if max_chunk > 1350 { max_chunk = 1350; }
    if payload.len <= max_chunk {
        let seq = s.peers[peer_idx].send_seq;
        g_rak_frame.clear();
        bedrock_packets::encode_frameset_reliable_ordered(
            g_rak_frame,
            seq,
            s.peers[peer_idx].msg_idx,
            s.peers[peer_idx].order_idx,
            payload,
        );
        s.peers[peer_idx].send_seq++;
        s.peers[peer_idx].msg_idx++;
        s.peers[peer_idx].order_idx++;
        retx_store(peer_idx, seq, g_rak_frame);
        let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, g_rak_frame);
        return;
    }
    // Split oversized payloads into MTU-safe RakNet fragments
    let parts = ((payload.len + max_chunk - 1) / max_chunk) as u32;
    let sid = s.peers[peer_idx].next_split;
    s.peers[peer_idx].next_split++;
    let oidx = s.peers[peer_idx].order_idx;
    s.peers[peer_idx].order_idx++;
    var pi: u32 = 0;
    while pi < parts {
        let start = pi * max_chunk;
        let end = if start + max_chunk < payload.len { start + max_chunk } else { payload.len };
        let seq = s.peers[peer_idx].send_seq;
        g_rak_frame.clear();
        bedrock_packets::encode_frameset_reliable_ordered_split(
            g_rak_frame,
            seq,
            s.peers[peer_idx].msg_idx,
            oidx,
            parts,
            sid,
            pi,
            payload[start..end],
        );
        s.peers[peer_idx].send_seq++;
        s.peers[peer_idx].msg_idx++;
        retx_store(peer_idx, seq, g_rak_frame);
        let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, g_rak_frame);
        pi++;
    }
}

fn broadcast_weather(s: Server&, raining: bool, thundering: bool) {
    if s.udp_fd < 0 || !has_spawned_peers(s) { return; }
    let rain_ev = if raining { bedrock_packets::LEVEL_EVENT_START_RAIN } else { bedrock_packets::LEVEL_EVENT_STOP_RAIN };
    let rain_data = if raining { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA } else { 0 };
    g_rak_ev.clear();
    bedrock_packets::encode_level_event(g_rak_ev, rain_ev, 0.0, 0.0, 0.0, rain_data);
    broadcast_game_packet(s, g_rak_ev);
    let th_ev = if raining && thundering { bedrock_packets::LEVEL_EVENT_START_THUNDER } else { bedrock_packets::LEVEL_EVENT_STOP_THUNDER };
    let th_data = if raining && thundering { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA } else { 0 };
    g_rak_ev.clear();
    bedrock_packets::encode_level_event(g_rak_ev, th_ev, 0.0, 0.0, 0.0, th_data);
    broadcast_game_packet(s, g_rak_ev);
}

fn broadcast_game_packet(s: Server&, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if s.peers[i].active && s.peers[i].spawned && s.peers[i].port > 0 {
            send_reliable(s, i, batch_payload);
        }
    }
}

fn broadcast_game_packet_except(s: Server&, exclude_idx: i64, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if i != exclude_idx && s.peers[i].active && s.peers[i].spawned && s.peers[i].port > 0 {
            send_reliable(s, i, batch_payload);
        }
    }
}

fn has_magic(data: const u8[:], at: i64) -> bool {
    if at < 0 || at + 16 > data.len { return false; }
    for i in 16 {
        if data[at + i] != RAKNET_MAGIC[i] { return false; }
    }
    return true;
}

fn split_peer(peer: const u8[:]) -> const u8[:], i32 {
    var colon: i64 = -1;
    for i in peer.len {
        if peer[i] == ':' { colon = i; }
    }
    if colon < 0 { return peer, 0; }
    var host = peer[..colon];
    if host.len >= 2 && host[0] == '[' && host[host.len - 1] == ']' {
        host = host[1..host.len - 1];
    }
    let port_str = peer[colon + 1..];
    var port: i32 = 0;
    for i in port_str.len {
        let c = port_str[i];
        if c >= '0' && c <= '9' {
            port = port * 10 + (c - '0');
        }
    }
    return host, port;
}

fn build_unconnected_pong(s: Server&, ping_time: i64, online: i32, out: u8[>..]&) {
    let cur = version::current();
    let proto = if cur.bedrock_protocol >= bedrock_packets::BEDROCK_PROTOCOL_VERSION {
        cur.bedrock_protocol
    } else {
        bedrock_packets::BEDROCK_PROTOCOL_VERSION
    };
    g_rak_ver.clear();
    bedrock_version_string(g_rak_ver);
    g_rak_motd.clear();
    format(g_rak_motd, "MCPE;", s.motd, ";", proto, ";", g_rak_ver, ";", online, ";", s.max_p, ";", s.server_guid, ";", s.world_name, ";Survival;1;", s.port, ";", s.port, ";0;");

    out.push(ID_UNCONNECTED_PONG);
    binary::write_i64be(out, ping_time);
    binary::write_u64be(out, s.server_guid);
    for b in RAKNET_MAGIC { out.push(b); }
    binary::write_u16be(out, g_rak_motd.len as u16);
    out.append(g_rak_motd);
}
