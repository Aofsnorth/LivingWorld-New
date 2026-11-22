// Native Minecraft: Bedrock Edition UDP / RakNet Server (Protocols 1001 & 2193).
// Handles RakNet Unconnected Ping/Pong MOTD, OpenConnection 1/2, FrameSet ACK,
// ConnectedPing/Pong, ConnectionRequest/Accepted, NewIncomingConnection, and full
// GamePacket (0xFE) Login -> ResourcePacks -> StartGame -> LevelChunk -> Play loop.
namespace bedrock_proto;

import std;
import os;
import binary;
import core.net;
import core.version;
import core.config;
import core.logging;
import gameplay.permission;
import gameplay.command;
import world.world;
import protocol.codec;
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
    host:       u8[..32] = "",
    port:       i32      = 0,
    send_seq:   u32      = 0,
    msg_idx:    u32      = 0,
    order_idx:  u32      = 0,
    connected:  bool     = false,
    logged_in:  bool     = false,
    player_idx: i64      = -1,
    active:     bool     = true,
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

fn ensure_peer(s: Server&, host: const u8[:], port: i32) -> i64 {
    for i in s.peers.len {
        if s.peers[i].active && s.peers[i].port == port && s.peers[i].host == host {
            return i;
        }
    }
    if s.peers.len < 32 {
        var peer = BedrockPeer { host: "", port: port, active: true };
        let n = if host.len < 32 { host.len } else { 32 };
        for i in n { peer.host.push(host[i]); }
        let idx = s.peers.len;
        s.peers.push(peer);
        return idx;
    }
    return -1;
}

fn send_reliable(s: Server&, peer_idx: i64, payload: const u8[:]) {
    if s.udp_fd < 0 || peer_idx < 0 || peer_idx >= s.peers.len { return; }
    if !s.peers[peer_idx].active || s.peers[peer_idx].port <= 0 { return; }
    var frame: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(
        frame,
        s.peers[peer_idx].send_seq,
        s.peers[peer_idx].msg_idx,
        s.peers[peer_idx].order_idx,
        payload,
    );
    s.peers[peer_idx].send_seq++;
    s.peers[peer_idx].msg_idx++;
    s.peers[peer_idx].order_idx++;
    let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, frame);
}

fn broadcast_game_packet(s: Server&, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if s.peers[i].active && s.peers[i].port > 0 {
            send_reliable(s, i, batch_payload);
        }
    }
}

fn broadcast_game_packet_except(s: Server&, exclude_idx: i64, batch_payload: const u8[:]) {
    if s.udp_fd < 0 { return; }
    for i in s.peers.len {
        if i != exclude_idx && s.peers[i].active && s.peers[i].port > 0 {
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

fn send_start_game_sequence(s: Server&, peer_idx: i64, w: world::World&, pmgr: player::Manager&) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p = pmgr.players[pidx];

    var sg: u8[>..] = [];
    bedrock_packets::encode_start_game(sg, p.entity_id, p.gamemode, p.x as f32, p.y as f32, p.z as f32, w.seed, s.world_name);
    send_reliable(s, peer_idx, sg);

    var st: u8[>..] = [];
    bedrock_packets::encode_set_time(st, w.daytime as i32);
    send_reliable(s, peer_idx, st);

    // Send spawn chunk (0, 0)
    let cidx = world::ensure_chunk(w, 0, 0);
    var lc: u8[>..] = [];
    bedrock_packets::encode_level_chunk_column(lc, w.chunks[cidx]);
    send_reliable(s, peer_idx, lc);

    var ps: u8[>..] = [];
    bedrock_packets::encode_play_status(ps, bedrock_packets::PLAY_STATUS_PLAYER_SPAWN);
    send_reliable(s, peer_idx, ps);
}

fn handle_game_packet(
    s:        Server&,
    peer_idx: i64,
    batch:    const u8[:],
    w:        world::World&,
    pmgr:     player::Manager&,
    perms:    permission::Engine&,
) {
    let pk_id, boff, blen, ok = bedrock_packets::unwrap_game_batch(batch);
    if !ok { return; }
    let body = batch[boff..boff + blen];

    if pk_id == bedrock_packets::PK_REQUEST_NETWORK_SETTINGS {
        var ns: u8[>..] = [];
        bedrock_packets::encode_network_settings(ns, 1, 0xFFFF); // no compression for low-latency local
        send_reliable(s, peer_idx, ns);
    } else if pk_id == bedrock_packets::PK_LOGIN {
        // Parse optional protocol(i32be) + username string if provided, else default "BedrockPlayer"
        var uname: u8[..32] = "BedrockPlayer";
        if body.len > 6 {
            let s_in, _, s_ok = codec::read_string(body, 4, 32);
            if s_ok && s_in.len > 0 && s_in[0] >= ' ' && s_in[0] <= '~' {
                uname.clear();
                for i in s_in.len {
                    if i < 32 { uname.push(s_in[i]); }
                }
            }
        }
        let sy = world::surface_y(w, 0, 0) + 1.0;
        let pidx = player::spawn_player(pmgr, uname, version::Edition.Bedrock, 0.5, sy, 0.5, 0);
        s.peers[peer_idx].player_idx = pidx;
        s.peers[peer_idx].logged_in = true;

        var ps: u8[>..] = [];
        bedrock_packets::encode_play_status(ps, bedrock_packets::PLAY_STATUS_LOGIN_SUCCESS);
        send_reliable(s, peer_idx, ps);

        var rpi: u8[>..] = [];
        bedrock_packets::encode_resource_packs_info(rpi);
        send_reliable(s, peer_idx, rpi);
    } else if pk_id == bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP {
        if body.len >= 1 {
            let status = body[0];
            if status == 3 {
                var stack: u8[>..] = [];
                bedrock_packets::encode_resource_pack_stack(stack);
                send_reliable(s, peer_idx, stack);
            } else if status == 4 {
                send_start_game_sequence(s, peer_idx, w, pmgr);
            }
        }
    } else if pk_id == bedrock_packets::PK_PLAYER_AUTH_INPUT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let ai, ok_ai = bedrock_packets::decode_player_auth_input(body);
        if ok_ai {
            pmgr.players[pidx].yaw = ai.yaw;
            pmgr.players[pidx].pitch = ai.pitch;
            let _ = player::update_movement(pmgr.players[pidx], ai.x, ai.y, ai.z, true);
            var mv: u8[>..] = [];
            bedrock_packets::encode_move_player(mv, pmgr.players[pidx].entity_id as! u64, ai.x, ai.y, ai.z, ai.pitch, ai.yaw, true);
            broadcast_game_packet_except(s, peer_idx, mv);
        }
    } else if pk_id == bedrock_packets::PK_TEXT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len || body.len < 3 { return; }
        let msg, _, ok_m = codec::read_string(body, 2, 256);
        if ok_m && msg.len > 0 {
            var line: u8[>..] = [];
            format(line, "<", pmgr.players[pidx].username, "> ", msg);
            var txt: u8[>..] = [];
            bedrock_packets::encode_text(txt, 0, "", line);
            broadcast_game_packet(s, txt);
        }
    } else if pk_id == bedrock_packets::PK_COMMAND_REQUEST {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let cmd_str, _, ok_c = codec::read_string(body, 0, 256);
        if ok_c && cmd_str.len > 0 {
            let res = command::dispatch(pmgr.players[pidx].username, false, cmd_str, w, pmgr, perms);
            if res.output.len > 0 {
                var txt: u8[>..] = [];
                bedrock_packets::encode_text(txt, 5, "", res.output);
                send_reliable(s, peer_idx, txt);
            }
            if res.request_stop {
                net::request_stop();
            }
        }
    } else if pk_id == bedrock_packets::PK_RESPAWN {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        if body.len >= 13 && body[12] == bedrock_packets::RESPAWN_CLIENT_READY {
            let sy = world::surface_y(w, 0, 0) + 1.0;
            player::respawn(pmgr.players[pidx], 0.5, sy, 0.5);
            var rsp: u8[>..] = [];
            bedrock_packets::encode_respawn(rsp, 0.5, sy as f32, 0.5, bedrock_packets::RESPAWN_READY, pmgr.players[pidx].entity_id as! u64);
            send_reliable(s, peer_idx, rsp);
        }
    }
}

fn handle_connected_payload(
    s:        Server&,
    peer_idx: i64,
    payload:  const u8[:],
    w:        world::World&,
    pmgr:     player::Manager&,
    perms:    permission::Engine&,
) {
    if payload.len == 0 { return; }
    let pid = payload[0];
    if pid == bedrock_packets::RAK_CONN_REQUEST && payload.len >= 17 {
        let req_time, ok_t = binary::read_i64be(payload, 9);
        if ok_t {
            var acc: u8[>..] = [];
            bedrock_packets::encode_conn_request_accepted(acc, s.peers[peer_idx].port as u16, req_time, time_ns() / 1000000);
            send_reliable(s, peer_idx, acc);
        }
    } else if pid == bedrock_packets::RAK_NEW_INCOMING_CONN {
        s.peers[peer_idx].connected = true;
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
            pmgr.players[pidx].online = false;
            var rem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(rem, pmgr.players[pidx].entity_id);
            broadcast_game_packet(s, rem);
        }
    } else if pid == bedrock_packets::RAK_GAME_BATCH {
        handle_game_packet(s, peer_idx, payload, w, pmgr, perms);
    }
}

fn poll(
    s:     Server&,
    w:     world::World&,
    pmgr:  player::Manager&,
    perms: permission::Engine&,
) {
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
            let _ = ensure_peer(s, host, rport);
            var resp: u8[>..] = [];
            resp.push(ID_OPEN_CONN_REPLY_2);
            for b in RAKNET_MAGIC { resp.push(b); }
            binary::write_u64be(resp, s.server_guid);
            bedrock_packets::write_raknet_ipv4(resp, rport as u16);
            binary::write_u16be(resp, 1400);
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
                let poff, plen, ok_p = bedrock_packets::extract_frameset_first_payload(data);
                if ok_p && plen > 0 {
                    handle_connected_payload(s, peer_idx, data[poff..poff + plen], w, pmgr, perms);
                }
            }
        }
    }
}
