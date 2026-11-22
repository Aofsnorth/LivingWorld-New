// Native Minecraft: Bedrock Edition UDP / RakNet Server (Protocols 1001 & 2193).
// Handles RakNet Unconnected Ping/Pong MOTD, Open Connection 1/2, connected peer
// tracking, FrameSet ACK replies, and GamePacket broadcasting.
namespace bedrock_proto;

import std;
import binary;
import core.net;
import core.version;
import core.config;
import core.logging;
import protocol.bedrock_packets;
import entity.player;

const RAKNET_MAGIC: u8[16] = [
    0x00, 0xFF, 0xFF, 0x00, 0xFE, 0xFE, 0xFE, 0xFE,
    0xFD, 0xFD, 0xFD, 0xFD, 0x12, 0x34, 0x56, 0x78,
];

const ID_UNCONNECTED_PING:      u8 = 0x01;
const ID_UNCONNECTED_PING_OPEN: u8 = 0x02;
const ID_OPEN_CONN_REQ_1:       u8 = 0x05;
const ID_OPEN_CONN_REPLY_1:     u8 = 0x06;
const ID_OPEN_CONN_REQ_2:       u8 = 0x07;
const ID_OPEN_CONN_REPLY_2:     u8 = 0x08;
const ID_UNCONNECTED_PONG:      u8 = 0x1C;

struct BedrockPeer {
    host:      u8[..32] = "",
    port:      i32      = 0,
    send_seq:  u32      = 0,
    msg_idx:   u32      = 0,
    order_idx: u32      = 0,
    active:    bool     = true,
}

struct Server {
    udp_fd:      i64               = -1,
    port:        i32               = 19132,
    server_guid: u64               = 0x4C57474F4F534501,
    motd:        u8[..128]         = "LivingWorld Server (Goose)",
    world_name:  u8[..64]          = "LivingWorld",
    max_p:       i32               = 20,
    peers:       BedrockPeer[..32] = [],
}

fn start(s: Server&, cfg: config::Config) -> bool {
    s.port = cfg.bedrock.port;
    s.max_p = cfg.bedrock.max_players;
    s.motd.clear();
    for i in cfg.motd.len {
        if i < 128 { s.motd.push(cfg.motd[i]); }
    }
    s.udp_fd = net::udp_bind(cfg.bedrock.bind, cfg.bedrock.port);
    if s.udp_fd < 0 {
        logging::err("bedrock", "failed to bind Bedrock UDP listener");
        return false;
    }
    var msg: u8[>..] = [];
    format(msg, "Bedrock Edition UDP/RakNet listening on ", cfg.bedrock.bind, ":", cfg.bedrock.port);
    logging::info("bedrock", msg);
    return true;
}

fn stop(s: Server&) {
    s.peers.clear();
    if s.udp_fd >= 0 {
        net::close(s.udp_fd);
        s.udp_fd = -1;
    }
}

fn ensure_peer(s: Server&, host: const u8[:], port: i32) {
    for p in s.peers {
        if p.active && p.port == port && p.host == host { return; }
    }
    if s.peers.len < 32 {
        var peer = BedrockPeer { host: "", port: port, active: true };
        let n = if host.len < 32 { host.len } else { 32 };
        for i in n { peer.host.push(host[i]); }
        s.peers.push(peer);
    }
}

fn broadcast_game_packet(s: Server&, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for &p in s.peers {
        if !p.active || p.port <= 0 { continue; }
        var frame: u8[>..] = [];
        bedrock_packets::encode_frameset_reliable_ordered(frame, p.send_seq, p.msg_idx, p.order_idx, batch_payload);
        p.send_seq++;
        p.msg_idx++;
        p.order_idx++;
        let _ = net::udp_sendto(s.udp_fd, p.host, p.port, frame);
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
    let host = peer[..colon];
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
    var motd_str: u8[>..] = [];
    format(motd_str, "MCPE;", s.motd, ";", cur.bedrock_protocol, ";26.52;", online, ";", s.max_p, ";", s.server_guid, ";", s.world_name, ";Survival;1;", s.port, ";", s.port, ";");

    out.push(ID_UNCONNECTED_PONG);
    binary::write_i64be(out, ping_time);
    binary::write_u64be(out, s.server_guid);
    for b in RAKNET_MAGIC { out.push(b); }
    binary::write_u16be(out, motd_str.len as u16);
    out.append(motd_str);
}

fn poll(s: Server&, pmgr: player::Manager&) {
    if s.udp_fd < 0 { return; }
    var count = 0;
    while count < 32 {
        var peer: u8[>..] = [];
        var data: u8[>..] = [];
        let n = net::udp_recvfrom(s.udp_fd, peer, data);
        if n <= 0 { break; }
        count++;

        let host, rport = split_peer(peer);
        if rport <= 0 { continue; }
        let pkt_id = data[0];

        if (pkt_id == ID_UNCONNECTED_PING || pkt_id == ID_UNCONNECTED_PING_OPEN) && data.len >= 25 && has_magic(data, 9) {
            let ping_time, ok = binary::read_i64be(data, 1);
            if ok {
                var resp: u8[>..] = [];
                build_unconnected_pong(s, ping_time, player::online_count(pmgr), resp);
                let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
            }
        } else if pkt_id == ID_OPEN_CONN_REQ_1 && data.len >= 18 && has_magic(data, 1) {
            var resp: u8[>..] = [];
            resp.push(ID_OPEN_CONN_REPLY_1);
            for b in RAKNET_MAGIC { resp.push(b); }
            binary::write_u64be(resp, s.server_guid);
            resp.push(0);
            let mtu: u16 = if data.len < 1492 { data.len as u16 } else { 1492 };
            binary::write_u16be(resp, mtu);
            let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
        } else if pkt_id == ID_OPEN_CONN_REQ_2 && data.len >= 26 && has_magic(data, 1) {
            ensure_peer(s, host, rport);
            var resp: u8[>..] = [];
            resp.push(ID_OPEN_CONN_REPLY_2);
            for b in RAKNET_MAGIC { resp.push(b); }
            binary::write_u64be(resp, s.server_guid);
            resp.push(4);
            resp.push(128); resp.push(255); resp.push(255); resp.push(254);
            binary::write_u16be(resp, rport as u16);
            binary::write_u16be(resp, 1400);
            resp.push(0);
            let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
        } else if pkt_id >= 0x80 && pkt_id <= 0x8F && data.len >= 4 {
            // RakNet FrameSet received -> immediately acknowledge sequence number
            ensure_peer(s, host, rport);
            let seq, ok_seq = bedrock_packets::read_u24le(data, 1);
            if ok_seq {
                var ack: u8[>..] = [];
                bedrock_packets::encode_ack_single(ack, false, seq);
                let _ = net::udp_sendto(s.udp_fd, host, rport, ack);
            }
        }
    }
}
