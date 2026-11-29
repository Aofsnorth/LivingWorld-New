// RakNet v11 MTU splitting, 1024-slot retransmission ring with timeout resend, ACK/NACK, and reassembler.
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
    if s.udp_fd < 0 { return; }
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
        var frame: u8[>..] = [];
        bedrock_packets::encode_frameset_reliable_ordered(
            frame,
            seq,
            s.peers[peer_idx].msg_idx,
            s.peers[peer_idx].order_idx,
            payload,
        );
        s.peers[peer_idx].send_seq++;
        s.peers[peer_idx].msg_idx++;
        s.peers[peer_idx].order_idx++;
        retx_store(peer_idx, seq, frame);
        let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, frame);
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
        var frame: u8[>..] = [];
        bedrock_packets::encode_frameset_reliable_ordered_split(
            frame,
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
        retx_store(peer_idx, seq, frame);
        let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, frame);
        pi++;
    }
}

fn broadcast_weather(s: Server&, raining: bool, thundering: bool) {
    var ev: u8[>..] = [];
    bedrock_packets::encode_level_event(ev, if raining { 3001 } else { 3003 }, 0.0, 0.0, 0.0, if raining { 65535 } else { 0 });
    broadcast_game_packet(s, ev);
    var tev: u8[>..] = [];
    bedrock_packets::encode_level_event(tev, if raining && thundering { 3002 } else { 3004 }, 0.0, 0.0, 0.0, if raining && thundering { 65535 } else { 0 });
    broadcast_game_packet(s, tev);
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
    if at + 16 > data.len { return false; }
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
    var ver_str: u8[>..] = [];
    bedrock_version_string(ver_str);
    var motd_str: u8[>..] = [];
    format(motd_str, "MCPE;", s.motd, ";", proto, ";", ver_str, ";", online, ";", s.max_p, ";", s.server_guid, ";", s.world_name, ";Survival;1;", s.port, ";", s.port, ";0;");

    out.push(ID_UNCONNECTED_PONG);
    binary::write_i64be(out, ping_time);
    binary::write_u64be(out, s.server_guid);
    for b in RAKNET_MAGIC { out.push(b); }
    binary::write_u16be(out, motd_str.len as u16);
    out.append(motd_str);
}
