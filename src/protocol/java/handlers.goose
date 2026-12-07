// Java Edition Packet Dispatch Router (delegates to handshake, play_world, play_actions).
//
// Invariants:
// - Dispatches Play packets strictly when `c.state == ConnState.Play` and `c.player_idx` is in
//   bounds for `pmgr.players`; `Closed` connections ignore all payloads.
// - Non-Play, non-Closed states (`Handshake`, `Status`, `Login`, `Configuration`) route exclusively
//   to `handle_pre_play`, preventing Play handlers from running before Login/Configuration completes.
namespace java_proto;

import binary;
import entity.drops;
import gameplay.permission;
import gameplay.container;
import world.world;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.nbt;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.handshake;
import protocol.java.play_world;
import protocol.java.play_actions;
import protocol.java.play_actions_quickmove;

const JVHD_CB_PLAY_DISCONNECT:    i32 = 32; // MC 26.3 play/clientbound/minecraft:disconnect
const JVHD_SB_PLAY_PING_REQUEST:  i32 = 38; // MC 26.3 play/serverbound/minecraft:ping_request
const JVHD_CB_PLAY_PONG_RESPONSE: i32 = 63; // MC 26.3 play/clientbound/minecraft:pong_response

// Hoisted non-aliasing scratch buffers for Play dispatch validation and packet replies.
var g_jh_adv_tab_buf: u8[>..] = [];
var g_jvhd_body_buf:  u8[>..] = [];
var g_jvhd_pkt_buf:   u8[>..] = [];

fn jvhd_handle_play_keep_alive(s: Server&, c: JavaConn&, payload: const u8[:]) {
    let ka_id, ok = binary::read_i64be(payload, 0);
    if ok && payload.len == 8 && c.last_keep_alive_id >= 0 && ka_id == c.last_keep_alive_id {
        c.keep_alive_tick = s.tick_count;
        c.last_keep_alive_id = -1;
        return;
    }
    g_jvhd_body_buf.clear();
    nbt::begin_network_compound(g_jvhd_body_buf);
    nbt::write_string(g_jvhd_body_buf, "translate", "disconnect.timeout");
    nbt::end_compound(g_jvhd_body_buf);
    g_jvhd_pkt_buf.clear();
    codec::frame_java_packet(g_jvhd_pkt_buf, JVHD_CB_PLAY_DISCONNECT, g_jvhd_body_buf);
    send_conn(c, g_jvhd_pkt_buf);
    c.tx_error = true;
}

fn jvhd_handle_play_ping_request(c: JavaConn&, payload: const u8[:]) {
    if payload.len != 8 { return; }
    let ts, ok = binary::read_i64be(payload, 0);
    if !ok { return; }
    g_jvhd_body_buf.clear();
    binary::write_i64be(g_jvhd_body_buf, ts);
    g_jvhd_pkt_buf.clear();
    codec::frame_java_packet(g_jvhd_pkt_buf, JVHD_CB_PLAY_PONG_RESPONSE, g_jvhd_body_buf);
    send_conn(c, g_jvhd_pkt_buf);
}

fn handle_packet(
    s:          Server&,
    c:          JavaConn&,
    pid:        i32,
    payload:    const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if c.tx_error { return; }
    match c.state {
        Play => {
            if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
            if pid == SB_PLAY_CLIENT_TICK_END { return; }
            if pid == java_packets::SB_PLAY_KEEP_ALIVE {
                jvhd_handle_play_keep_alive(s, c, payload);
                return;
            }
            if pid == JVHD_SB_PLAY_PING_REQUEST {
                jvhd_handle_play_ping_request(c, payload);
                return;
            }
            if handle_play_world(s, c, pid, payload, w, pmgr, drop_store, mobs, containers) {
                return;
            }
            if pid == SB_PLAY_PLAYER_LOADED {
                // Protocol 777 (0x2C minecraft:player_loaded): empty payload signals client terrain load complete.
                if payload.len == 0 && c.loaded_chunks.len > 0 {
                    c.initial_chunk_sent = true;
                }
                return;
            }
            if pid == java_packets::SB_PLAY_SEEN_ADVANCEMENTS {
                g_jh_adv_tab_buf.clear();
                let _, _ = java_packets::decode_seen_advancements(payload, g_jh_adv_tab_buf);
                return;
            }
            handle_play_actions(s, c, pid, payload, w, pmgr, perms, drop_store, mobs, containers);
        },
        Closed => {},
        _ => {
            let was_config = c.state == ConnState.Configuration;
            handle_pre_play(s, c, pid, payload, w, pmgr, drop_store, mobs);
            if was_config && c.state == ConnState.Play {
                c.last_keep_alive_id = -1;
            }
        },
    }
}
