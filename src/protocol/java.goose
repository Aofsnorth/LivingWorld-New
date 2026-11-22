// Native Minecraft: Java Edition TCP Server (Protocols 775-777).
// Handles Handshake, Status (SLP + Ping/Pong), Login, Configuration, and Play.
namespace java_proto;

import std;
import binary;
import core.net;
import core.version;
import core.config;
import core.logging;
import protocol.codec;
import protocol.java_packets;
import entity.player;

enum ConnState {
    Handshake,
    Status,
    Login,
    Configuration,
    Play,
    Closed,
}

struct JavaConn {
    fd:               i64        = -1,
    state:            ConnState  = ConnState.Handshake,
    protocol_version: i32        = 0,
    username:         u8[..32]   = "",
    player_idx:       i64        = -1,
    keep_alive_tick:  i64        = 0,
    rx_buf:           u8[..4096] = [],
}

root struct Server {
    listen_fd: i64           = -1,
    port:      i32           = 25565,
    motd:      u8[..128]     = "LivingWorld Server (Goose)",
    max_p:     i32           = 20,
    view_dist: i32           = 10,
    sim_dist:  i32           = 10,
    conns:     JavaConn[>..] = [],
}

fn start(s: Server&, cfg: config::Config) -> bool {
    s.port = cfg.java.port;
    s.max_p = cfg.java.max_players;
    s.view_dist = cfg.java.view_distance;
    s.sim_dist = cfg.java.simulation_distance;
    s.motd.clear();
    for i in cfg.motd.len {
        if i < 128 { s.motd.push(cfg.motd[i]); }
    }
    s.listen_fd = net::tcp_listen(cfg.java.bind, cfg.java.port);
    if s.listen_fd < 0 {
        logging::err("java", "failed to bind Java TCP listener");
        return false;
    }
    var msg: u8[>..] = [];
    format(msg, "Java Edition TCP listening on ", cfg.java.bind, ":", cfg.java.port);
    logging::info("java", msg);
    return true;
}

fn stop(s: Server&) {
    for &c in s.conns {
        if c.fd >= 0 {
            net::close(c.fd);
            c.fd = -1;
            c.state = ConnState.Closed;
        }
    }
    if s.listen_fd >= 0 {
        net::close(s.listen_fd);
        s.listen_fd = -1;
    }
}

fn build_slp_json(s: Server&, online: i32, out: u8[>..]&) {
    let cur = version::current();
    format(out, "{\"version\":{\"name\":\"LivingWorld ", cur.java_builds, "\",\"protocol\":", cur.java_protocol, "},\"players\":{\"max\":", s.max_p, ",\"online\":", online, "},\"description\":{\"text\":\"", s.motd, "\"}}");
}

fn broadcast_play(s: Server&, pkt: const u8[:]) {
    for c in s.conns {
        if c.fd >= 0 {
            match c.state {
                Play => { let _ = net::tcp_send(c.fd, pkt); },
                _ => {},
            }
        }
    }
}

fn broadcast_block_update(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    var pkt: u8[>..] = [];
    java_packets::encode_block_update(pkt, x, y, z, state);
    broadcast_play(s, pkt);
}

fn broadcast_system_chat(s: Server&, message: const u8[:]) {
    var pkt: u8[>..] = [];
    java_packets::encode_system_chat(pkt, message, false);
    broadcast_play(s, pkt);
}

fn send_initial_play(s: Server&, c: JavaConn&, pmgr: player::Manager&) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    let p = pmgr.players[c.player_idx];
    var wire: u8[>..] = [];
    java_packets::encode_login_play(wire, p.entity_id, s.max_p, s.view_dist, s.sim_dist, p.gamemode as u8, 0);
    java_packets::encode_sync_player_pos(wire, p.x, p.y, p.z, p.yaw, p.pitch, 1);
    java_packets::encode_set_health(wire, p.health, p.hunger_state.food, p.hunger_state.saturation);
    java_packets::encode_set_experience(wire, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
    let _ = net::tcp_send(c.fd, wire);
}

fn handle_packet(s: Server&, c: JavaConn&, pid: i32, payload: const u8[:], pmgr: player::Manager&) {
    match c.state {
        Handshake => {
            if pid != 0x00 { return; }
            let proto, n1, ok1 = codec::read_i32(payload, 0);
            if !ok1 { return; }
            let _, n2, ok2 = codec::read_string(payload, n1, 255);
            if !ok2 { return; }
            let _, ok3 = binary::read_u16be(payload, n1 + n2);
            if !ok3 { return; }
            let next_state, _, ok4 = codec::read_i32(payload, n1 + n2 + 2);
            if !ok4 { return; }
            c.protocol_version = proto;
            if next_state == 1 {
                c.state = ConnState.Status;
            } else if next_state == 2 {
                c.state = ConnState.Login;
            }
        },
        Status => {
            if pid == 0x00 {
                var json_buf: u8[>..] = [];
                build_slp_json(s, player::online_count(pmgr), json_buf);
                var body: u8[>..] = [];
                codec::write_string(body, json_buf);
                var pkt: u8[>..] = [];
                codec::frame_java_packet(pkt, 0x00, body);
                let _ = net::tcp_send(c.fd, pkt);
            } else if pid == 0x01 {
                let ts, ok = binary::read_i64be(payload, 0);
                if ok {
                    var body: u8[>..] = [];
                    binary::write_i64be(body, ts);
                    var pkt: u8[>..] = [];
                    codec::frame_java_packet(pkt, 0x01, body);
                    let _ = net::tcp_send(c.fd, pkt);
                }
            }
        },
        Login => {
            if pid == 0x00 {
                let uname, _, ok = codec::read_string(payload, 0, 16);
                if !ok { return; }
                let _, ver_ok = version::resolve(version::Edition.Java, c.protocol_version);
                if !ver_ok {
                    var body: u8[>..] = [];
                    codec::write_string(body, "{\"text\":\"Unsupported Java protocol version\"}");
                    var pkt: u8[>..] = [];
                    codec::frame_java_packet(pkt, 0x00, body);
                    let _ = net::tcp_send(c.fd, pkt);
                    net::close(c.fd);
                    c.fd = -1;
                    c.state = ConnState.Closed;
                    return;
                }
                c.username.clear();
                for i in uname.len {
                    if i < 32 { c.username.push(uname[i]); }
                }
                let pidx = player::spawn_player(pmgr, uname, version::Edition.Java, 0.0, 64.0, 0.0, 0);
                c.player_idx = pidx;
                var body: u8[>..] = [];
                for i in 16 { body.push(pmgr.players[pidx].uuid[i]); }
                codec::write_string(body, uname);
                codec::write_i32(body, 0);
                var pkt: u8[>..] = [];
                codec::frame_java_packet(pkt, 0x02, body);
                let _ = net::tcp_send(c.fd, pkt);
            } else if pid == 0x03 {
                // Login Acknowledged -> enter Configuration and send KnownPacks + FinishConfiguration
                c.state = ConnState.Configuration;
                var cfg_wire: u8[>..] = [];
                java_packets::encode_known_packs(cfg_wire);
                java_packets::encode_finish_configuration(cfg_wire);
                let _ = net::tcp_send(c.fd, cfg_wire);
            }
        },
        Configuration => {
            if pid == 0x03 {
                c.state = ConnState.Play;
                send_initial_play(s, c, pmgr);
            }
        },
        Play => {
            if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
            if pid == java_packets::SB_PLAY_MOVE_POS || pid == java_packets::SB_PLAY_MOVE_POS_ROT {
                let nx, ny, nz, on_ground, ok = java_packets::decode_move_pos(payload);
                if ok {
                    let _ = player::update_movement(pmgr.players[c.player_idx], nx, ny, nz, on_ground);
                }
            } else if pid == java_packets::SB_PLAY_CLIENT_CMD {
                let action, _, ok = codec::read_i32(payload, 0);
                if ok && action == 0 && !pmgr.players[c.player_idx].alive {
                    player::respawn(pmgr.players[c.player_idx], 0.0, 64.0, 0.0);
                    send_initial_play(s, c, pmgr);
                }
            } else if pid == java_packets::SB_PLAY_SET_HELD {
                let slot, ok = binary::read_i16be(payload, 0);
                if ok && slot >= 0 && slot < 9 {
                    pmgr.players[c.player_idx].selected_slot = slot as u8;
                }
            }
        },
        Closed => {},
    }
}

fn poll(s: Server&, pmgr: player::Manager&) {
    if s.listen_fd < 0 { return; }
    var accepted = 0;
    while accepted < 16 {
        let cfd = net::tcp_accept(s.listen_fd);
        if cfd < 0 { break; }
        s.conns.push(JavaConn { fd: cfd });
        accepted++;
    }

    for &c in s.conns {
        if c.fd < 0 { continue; }
        var tmp: u8[>..] = [];
        let n = net::tcp_recv(c.fd, tmp, 1024);
        if n < 0 {
            net::close(c.fd);
            c.fd = -1;
            c.state = ConnState.Closed;
            if c.player_idx >= 0 && c.player_idx < pmgr.players.len {
                pmgr.players[c.player_idx].online = false;
            }
            continue;
        }
        if n > 0 {
            for i in tmp.len {
                if c.rx_buf.len < 4096 { c.rx_buf.push(tmp[i]); }
            }
        }
        var consumed: i64 = 0;
        while consumed < c.rx_buf.len {
            let plen, vn, ok = codec::read_i32(c.rx_buf, consumed);
            if !ok || plen <= 0 { break; }
            if consumed + vn + plen > c.rx_buf.len { break; }
            let frame = c.rx_buf[consumed + vn..consumed + vn + plen];
            let pid, idn, idok = codec::read_i32(frame, 0);
            if idok {
                handle_packet(s, c, pid, frame[idn..], pmgr);
            }
            consumed += vn + plen;
        }
        if consumed > 0 {
            var rem: u8[..4096] = [];
            var i = consumed;
            while i < c.rx_buf.len {
                rem.push(c.rx_buf[i]);
                i++;
            }
            c.rx_buf = rem;
        }
    }
}
