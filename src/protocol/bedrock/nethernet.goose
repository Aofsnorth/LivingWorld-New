// NetherNet Facade & UDP Demux (STUN / DTLS 1.2 / SCTP DataChannel) for Bedrock 26.60+.
namespace bedrock_proto;

import std;
import os;
import binary;
import core.net;
import core.auth;
import core.logging;
import protocol.codec;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.stun;
import protocol.bedrock.nethernet.signaling;
import protocol.bedrock.nethernet.signaling_http;
import protocol.bedrock.nethernet.sctp_chunks;
import protocol.bedrock.nethernet.sctp;
import protocol.bedrock.nethernet.dtls;
import protocol.bedrock.nethernet.dtls_handshake;

fn nethernet_release_slot(nn_slot: i64) {
    if nn_slot >= 0 && nn_slot < NN_MAX_PEERS {
        dtls_reset_slot(nn_slot);
        g_nn.peers[nn_slot] = NetherNetPeer {};
    }
}

fn nethernet_try_handle_udp(
    s:            Server&,
    host:         const u8[:],
    rport:        i32,
    data:         const u8[:],
    game_msg_out: u8[>..]&,
) -> bool, i64 {
    game_msg_out.clear();

    if nn_is_stun_packet(data) {
        if nn_is_stun_binding_response(data) {
            // Server-initiated STUN check acknowledged (0x0101): refresh idle timer and stop redundant checks.
            let resp_slot = nn_find_peer_by_seen_addr(host, rport);
            if resp_slot >= 0 {
                g_nn.peers[resp_slot].last_active_ns = time_ns();
                var tx_match = true;
                for i in 12 {
                    if data[8 + i] != g_nn.peers[resp_slot].ice_srv_tx_id[i] {
                        tx_match = false;
                        break;
                    }
                }
                if tx_match {
                    g_nn.peers[resp_slot].ice_srv_check_acked = true;
                }
                let st_pidx = g_nn.peers[resp_slot].peer_idx;
                if st_pidx >= 0 && st_pidx < s.peers.len && s.peers[st_pidx].active {
                    s.peers[st_pidx].last_recv_ns = time_ns();
                }
            }
            return true, -1;
        }
        if nn_is_stun_binding_request(data) {
            let stun, ok_stun = nn_parse_stun_binding_request(data);
            var nn_slot: i64 = -1;
            if ok_stun && stun.has_username {
                nn_slot = nn_find_peer_by_ufrag(stun.remote_ufrag);
            }
            if nn_slot >= 0 && g_nn.peers[nn_slot].dtls_reset_pending {
                dtls_reset_slot(nn_slot);
                g_nn.peers[nn_slot].dtls_state = DTLS_STATE_INIT;
                g_nn.peers[nn_slot].dtls_reset_pending = false;
            }
            if nn_slot >= 0 {
                g_nn.peers[nn_slot].last_active_ns = time_ns();
                nn_record_seen_addr(nn_slot, host, rport);
                let dtls_in_init = g_nn.peers[nn_slot].dtls_state == DTLS_STATE_INIT
                    && (nn_slot >= g_dtls.len || g_dtls[nn_slot].state == DTLS_STATE_INIT);
                if stun.use_candidate {
                    g_nn.peers[nn_slot].nominated = true;
                }
                if g_nn.peers[nn_slot].port == 0 || dtls_in_init || stun.use_candidate {
                    nn_copy_u8_64(g_nn.peers[nn_slot].host, host);
                    g_nn.peers[nn_slot].port = rport;
                    let bpidx = g_nn.peers[nn_slot].peer_idx;
                    if bpidx >= 0 && bpidx < s.peers.len && s.peers[bpidx].active {
                        nn_copy_u8_64(s.peers[bpidx].host, host);
                        s.peers[bpidx].port = rport;
                    }
                }
            } else {
                nn_slot = nn_find_or_alloc_peer_by_addr(host, rport);
                if nn_slot >= 0 {
                    g_nn.peers[nn_slot].last_active_ns = time_ns();
                    nn_record_seen_addr(nn_slot, host, rport);
                }
                if nn_slot >= 0 && g_nn.peers[nn_slot].dtls_reset_pending {
                    dtls_reset_slot(nn_slot);
                    g_nn.peers[nn_slot].dtls_state = DTLS_STATE_INIT;
                    g_nn.peers[nn_slot].dtls_reset_pending = false;
                }
            }

            var resp: u8[>..] = [];
            if build_stun_binding_response(data[8..20], host, rport, g_nn.ice_pwd, resp) {
                let _ = net::udp_sendto(s.udp_fd, host, rport, resp);
            }

            // Full-ICE triggered check: send a server-initiated STUN Binding Request back to the client
            // when we have the peer's remote ICE credentials and our check has not yet been ACKed.
            var sent_srv_check = false;
            if nn_slot >= 0 && !g_nn.peers[nn_slot].ice_srv_check_acked
                && g_nn.peers[nn_slot].remote_ufrag.len > 0 && g_nn.peers[nn_slot].remote_pwd.len > 0 {
                var tx_id: u8[>..] = [];
                auth::random_bytes(12, tx_id);
                if tx_id.len == 12 {
                    var req: u8[>..] = [];
                    if build_stun_binding_request(
                        tx_id,
                        g_nn.peers[nn_slot].remote_ufrag,
                        g_nn.ice_ufrag,
                        g_nn.peers[nn_slot].remote_pwd,
                        req,
                    ) {
                        for i in 12 { g_nn.peers[nn_slot].ice_srv_tx_id[i] = tx_id[i]; }
                        let _ = net::udp_sendto(s.udp_fd, host, rport, req);
                        sent_srv_check = true;
                    }
                }
            }

            if nn_slot >= 0 {
                let st_pidx = g_nn.peers[nn_slot].peer_idx;
                if st_pidx >= 0 && st_pidx < s.peers.len && s.peers[st_pidx].active {
                    s.peers[st_pidx].last_recv_ns = time_ns();
                }
            }
            if nn_slot >= 0 && !g_nn.peers[nn_slot].stun_logged {
                g_nn.peers[nn_slot].stun_logged = true;
                var slog: u8[>..] = [];
                format(
                    slog,
                    "NetherNet STUN Binding Request from ", host, ":", rport,
                    if sent_srv_check { " -> 0x0101 + server check sent" } else { " -> 0x0101 sent" },
                );
                logging::info("bedrock", slog);
            }
        }
        return true, -1;
    }

    // Handle incoming DTLS 1.2 records (content_type 20..23, version 0xFE 0xFD or 0xFE 0xFF).
    if data.len >= 13 && data[0] >= 20 && data[0] <= 23 && data[1] == 0xFE && (data[2] == 0xFD || data[2] == 0xFF) {
        var nn_slot = nn_find_peer_by_addr(host, rport);
        if nn_slot < 0 {
            nn_slot = nn_find_peer_by_seen_addr(host, rport);
            if nn_slot >= 0 {
                nn_copy_u8_64(g_nn.peers[nn_slot].host, host);
                g_nn.peers[nn_slot].port = rport;
                let bpidx = g_nn.peers[nn_slot].peer_idx;
                if bpidx >= 0 && bpidx < s.peers.len && s.peers[bpidx].active {
                    nn_copy_u8_64(s.peers[bpidx].host, host);
                    s.peers[bpidx].port = rport;
                }
            }
        }
        if nn_slot < 0 {
            let rec_epoch, ok_ep = binary::read_u16be(data, 3);
            if !ok_ep || rec_epoch > 0 {
                return true, -1;
            }
            nn_slot = nn_find_or_alloc_peer_by_addr(host, rport);
        }
        if nn_slot < 0 || !dtls_ensure_slot(nn_slot) {
            return true, -1;
        }
        g_nn.peers[nn_slot].last_active_ns = time_ns();
        if g_nn.peers[nn_slot].dtls_reset_pending {
            dtls_reset_slot(nn_slot);
            g_nn.peers[nn_slot].dtls_state = DTLS_STATE_INIT;
            g_nn.peers[nn_slot].dtls_reset_pending = false;
        }
        let prev_cookie = g_dtls[nn_slot].cookie_set;
        let prev_state = g_dtls[nn_slot].state;
        var dtls_reply: u8[>..] = [];
        var app_data:   u8[>..] = [];
        let _ = dtls_handle_datagram(g_dtls[nn_slot], data, dtls_reply, app_data);
        g_nn.peers[nn_slot].dtls_state = g_dtls[nn_slot].state;

        if g_dtls[nn_slot].close_requested {
            let cpidx = g_nn.peers[nn_slot].peer_idx;
            if cpidx >= 0 && cpidx < s.peers.len && s.peers[cpidx].active {
                s.peers[cpidx].pending_disconnect = true;
            } else {
                dtls_reset_slot(nn_slot);
                g_nn.peers[nn_slot] = NetherNetPeer {};
            }
            return true, -1;
        }
        let active_pidx = g_nn.peers[nn_slot].peer_idx;
        if active_pidx >= 0 && active_pidx < s.peers.len && s.peers[active_pidx].active {
            s.peers[active_pidx].last_recv_ns = time_ns();
        }

        if dtls_reply.len > 0 {
            let _ = net::udp_sendto(s.udp_fd, host, rport, dtls_reply);
        }
        if !prev_cookie && g_dtls[nn_slot].cookie_set {
            var hlog: u8[>..] = [];
            format(hlog, "NetherNet DTLS ClientHello from ", host, ":", rport, " -> HelloVerifyRequest sent");
            logging::info("bedrock", hlog);
        }
        if prev_state != DTLS_STATE_HELLO_SENT && g_dtls[nn_slot].state == DTLS_STATE_HELLO_SENT {
            var shlog: u8[>..] = [];
            format(shlog, "NetherNet DTLS ClientHello verified (ems=", if g_dtls[nn_slot].use_ems { "true" } else { "false" }, ") -> ServerHello flight sent to ", host, ":", rport);
            logging::info("bedrock", shlog);
        }
        if prev_state != DTLS_STATE_ESTABLISHED && g_dtls[nn_slot].state == DTLS_STATE_ESTABLISHED {
            var dlog: u8[>..] = [];
            format(dlog, "NetherNet DTLS 1.2 session established with ", host, ":", rport);
            logging::info("bedrock", dlog);
        }

        if app_data.len >= SCTP_HEADER_LEN {
            let c_src, ok_s = binary::read_u16be(app_data, 0);
            let c_dst, ok_d = binary::read_u16be(app_data, 2);
            if ok_s && ok_d {
                g_dtls[nn_slot].sctp_src_port = c_dst;
                g_dtls[nn_slot].sctp_dst_port = c_src;
                var sctp_reply: u8[>..] = [];
                if sctp_handle_packet(g_dtls[nn_slot].sctp, c_dst, c_src, app_data, sctp_reply, game_msg_out) {
                    let was_ready = g_nn.peers[nn_slot].sctp_ready;
                    g_nn.peers[nn_slot].sctp_ready = g_dtls[nn_slot].sctp.established;
                    if sctp_reply.len > 0 {
                        var dtls_out: u8[>..] = [];
                        if dtls_encrypt_app_data(g_dtls[nn_slot], sctp_reply, dtls_out) {
                            let _ = net::udp_sendto(s.udp_fd, host, rport, dtls_out);
                        }
                    }
                    let is_sctp_reinit = app_data.len > SCTP_HEADER_LEN && app_data[SCTP_HEADER_LEN] == SCTP_CHUNK_INIT;
                    if was_ready && !g_dtls[nn_slot].sctp.established && !is_sctp_reinit {
                        let spidx = g_nn.peers[nn_slot].peer_idx;
                        if spidx >= 0 && spidx < s.peers.len && s.peers[spidx].active {
                            s.peers[spidx].pending_disconnect = true;
                        }
                        return true, -1;
                    }
                    if g_dtls[nn_slot].sctp.established || game_msg_out.len > 0 {
                        var pidx = g_nn.peers[nn_slot].peer_idx;
                        if pidx < 0 || pidx >= s.peers.len || !s.peers[pidx].active {
                            pidx = ensure_peer(s, host, rport);
                            if pidx >= 0 {
                                s.peers[pidx].is_nethernet = true;
                                s.peers[pidx].nn_slot = nn_slot;
                                s.peers[pidx].connected = true;
                                s.peers[pidx].compression_enabled = false;
                                g_nn.peers[nn_slot].peer_idx = pidx;
                            }
                        }
                        if !was_ready && g_nn.peers[nn_slot].sctp_ready {
                            var slog: u8[>..] = [];
                            format(slog, "NetherNet SCTP DataChannel established with ", host, ":", rport);
                            logging::info("bedrock", slog);
                        }
                        return true, pidx;
                    }
                }
            }
        }
        return true, -1;
    }

    return false, -1;
}

// --- Bedrock 26.66 (Protocol 2225) ChangeDimension (0x3D) & LoadingScreen (312) Codec + Handler ---
// Verified against official Mojang v1.26.66 JSON schemas:
//   ChangeDimensionPacket.json (id=61), ChangeDimensionPacketPayload.json,
//   ServerboundLoadingScreenPacket.json (id=312), PlayerActionType.json (ChangeDimensionAck=14).

const PK_CHANGE_DIMENSION_WIRE:           i32 = 0x3D; // 61
const PK_SERVERBOUND_LOADING_SCREEN_WIRE: i32 = 312;
const PLAYER_ACTION_CHANGE_DIMENSION_ACK: i32 = 14;
const LOADING_SCREEN_TYPE_UNKNOWN:        i32 = 0;
const LOADING_SCREEN_TYPE_START:          i32 = 1;
const LOADING_SCREEN_TYPE_END:            i32 = 2;
const BEDROCK_DIM_OVERWORLD:              i32 = 0;
const BEDROCK_DIM_NETHER:                 i32 = 1;
const BEDROCK_DIM_END:                    i32 = 2;

struct ChangeDimensionPayload {
    dimension_id:          i32  = 0,
    x:                     f32  = 0.0,
    y:                     f32  = 0.0,
    z:                     f32  = 0.0,
    respawn:               bool = false,
    has_loading_screen_id: bool = false,
    loading_screen_id:     u32  = 0,
}

struct LoadingScreenPayload {
    packet_type:           i32  = 0,
    has_loading_screen_id: bool = false,
    loading_screen_id:     u32  = 0,
}

struct ChangeDimensionState {
    in_progress:       bool = false,
    target_dim:        i32  = 0,
    target_x:          f32  = 0.0,
    target_y:          f32  = 0.0,
    target_z:          f32  = 0.0,
    loading_started:   bool = false,
    loading_ended:     bool = false,
    ack_received:      bool = false,
    has_expected_lsid: bool = false,
    expected_lsid:     u32  = 0,
    next_lsid:         u32  = 1,
}

fn encode_change_dimension(
    out:                   u8[>..]&,
    dimension_id:          i32,
    x:                     f32,
    y:                     f32,
    z:                     f32,
    respawn:               bool,
    has_loading_screen_id: bool,
    loading_screen_id:     u32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, dimension_id);
    binary::write_f32le(body, x);
    binary::write_f32le(body, y);
    binary::write_f32le(body, z);
    body.push(if respawn { 1 } else { 0 });
    if has_loading_screen_id {
        body.push(1);
        binary::write_u32le(body, loading_screen_id);
    } else {
        body.push(0);
    }
    bedrock_packets::wrap_game_batch(out, PK_CHANGE_DIMENSION_WIRE, body);
}

fn decode_change_dimension(body: const u8[:]) -> ChangeDimensionPayload, bool {
    var res = ChangeDimensionPayload {};
    var off: i64 = 0;
    let dim, n_dim, ok_dim = codec::read_zigzag32(body, off);
    if !ok_dim { return res, false; }
    off += n_dim;
    let x, ok_x = binary::read_f32le(body, off);
    let y, ok_y = binary::read_f32le(body, off + 4);
    let z, ok_z = binary::read_f32le(body, off + 8);
    if !ok_x || !ok_y || !ok_z { return res, false; }
    off += 12;
    if off + 2 > body.len { return res, false; }
    let respawn = body[off] != 0;
    let has_lsid = body[off + 1] != 0;
    off += 2;
    var lsid: u32 = 0;
    if has_lsid {
        let v, ok_ls = binary::read_u32le(body, off);
        if !ok_ls { return res, false; }
        lsid = v;
        off += 4;
    }
    if off != body.len { return res, false; }
    res.dimension_id = dim;
    res.x = x;
    res.y = y;
    res.z = z;
    res.respawn = respawn;
    res.has_loading_screen_id = has_lsid;
    res.loading_screen_id = lsid;
    return res, true;
}

fn encode_serverbound_loading_screen(
    out:                   u8[>..]&,
    packet_type:           i32,
    has_loading_screen_id: bool,
    loading_screen_id:     u32,
) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, packet_type);
    if has_loading_screen_id {
        body.push(1);
        binary::write_u32le(body, loading_screen_id);
    } else {
        body.push(0);
    }
    bedrock_packets::wrap_game_batch(out, PK_SERVERBOUND_LOADING_SCREEN_WIRE, body);
}

fn decode_serverbound_loading_screen(body: const u8[:]) -> LoadingScreenPayload, bool {
    var res = LoadingScreenPayload {};
    var off: i64 = 0;
    let ptype, n_pt, ok_pt = codec::read_zigzag32(body, off);
    if !ok_pt { return res, false; }
    off += n_pt;
    if off + 1 > body.len { return res, false; }
    let has_lsid = body[off] != 0;
    off++;
    var lsid: u32 = 0;
    if has_lsid {
        let v, ok_ls = binary::read_u32le(body, off);
        if !ok_ls { return res, false; }
        lsid = v;
        off += 4;
    }
    if off != body.len { return res, false; }
    res.packet_type = ptype;
    res.has_loading_screen_id = has_lsid;
    res.loading_screen_id = lsid;
    return res, true;
}

// Encodes S->C PlayerAction(ChangeDimensionAck = 14) per Mojang v1.26.66 PlayerActionType.json.
fn encode_change_dimension_ack(out: u8[>..]&, runtime_id: u64) {
    var body: u8[>..] = [];
    codec::write_i64(body, runtime_id as! i64);
    codec::write_zigzag32(body, PLAYER_ACTION_CHANGE_DIMENSION_ACK);
    // Block Position (0, 0, 0) + Result Pos (0, 0, 0) + Face (0)
    codec::write_zigzag32(body, 0);
    codec::write_u32(body, 0);
    codec::write_zigzag32(body, 0);
    codec::write_zigzag32(body, 0);
    codec::write_u32(body, 0);
    codec::write_zigzag32(body, 0);
    codec::write_zigzag32(body, 0);
    bedrock_packets::wrap_game_batch(out, bedrock_packets::PK_PLAYER_ACTION, body);
}

// Initiates a Bedrock 26.66 dimension transition: validates target dimension (0..2),
// allocates a unique non-zero loading_screen_id when alive (!respawn), updates state,
// and encodes the ChangeDimension (0x3D) packet into `pkt_out`.
fn begin_bedrock_change_dimension(
    st:         ChangeDimensionState&,
    target_dim: i32,
    x:          f32,
    y:          f32,
    z:          f32,
    respawn:    bool,
    pkt_out:    u8[>..]&,
) -> bool {
    pkt_out.clear();
    if target_dim < BEDROCK_DIM_OVERWORLD || target_dim > BEDROCK_DIM_END {
        return false;
    }
    st.in_progress = true;
    st.target_dim = target_dim;
    st.target_x = x;
    st.target_y = y;
    st.target_z = z;
    st.loading_started = false;
    st.loading_ended = false;
    st.ack_received = false;

    var has_lsid = false;
    var lsid: u32 = 0;
    if !respawn {
        if st.next_lsid == 0 { st.next_lsid = 1; }
        lsid = st.next_lsid;
        st.next_lsid = if st.next_lsid == 0xFFFFFFFF { 1 } else { st.next_lsid + 1 };
        has_lsid = true;
    }
    st.has_expected_lsid = has_lsid;
    st.expected_lsid = lsid;

    encode_change_dimension(pkt_out, target_dim, x, y, z, respawn, has_lsid, lsid);
    return true;
}

// Processes C->S ServerboundLoadingScreen (312). Returns false if the client sent an
// unexpected loading screen ID (per Mojang ServerboundLoadingScreenPacket.json contract).
fn handle_bedrock_loading_screen(st: ChangeDimensionState&, body: const u8[:]) -> bool {
    let ls, ok = decode_serverbound_loading_screen(body);
    if !ok { return false; }
    if ls.packet_type != LOADING_SCREEN_TYPE_START && ls.packet_type != LOADING_SCREEN_TYPE_END {
        return false;
    }
    if ls.has_loading_screen_id {
        if !st.in_progress || !st.has_expected_lsid || ls.loading_screen_id != st.expected_lsid {
            return false;
        }
    }
    if ls.packet_type == LOADING_SCREEN_TYPE_START {
        if !st.in_progress && ls.has_loading_screen_id { return false; }
        st.loading_started = true;
    } else if ls.packet_type == LOADING_SCREEN_TYPE_END {
        st.loading_ended = true;
    }
    return true;
}

// Processes C->S PlayerAction(ChangeDimensionAck = 14) and encodes the S->C response packets:
// PlayStatus(PLAYER_SPAWN) and S->C PlayerAction(ChangeDimensionAck).
fn handle_bedrock_change_dimension_ack(
    st:          ChangeDimensionState&,
    runtime_id:  u64,
    play_st_out: u8[>..]&,
    ack_pkt_out: u8[>..]&,
) -> bool {
    play_st_out.clear();
    ack_pkt_out.clear();
    if !st.in_progress { return false; }
    st.ack_received = true;
    st.in_progress = false;
    bedrock_packets::encode_play_status(play_st_out, bedrock_packets::PLAY_STATUS_PLAYER_SPAWN);
    encode_change_dimension_ack(ack_pkt_out, runtime_id);
    return true;
}
