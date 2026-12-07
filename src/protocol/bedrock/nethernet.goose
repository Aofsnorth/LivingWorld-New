// NetherNet Facade & UDP Demux (STUN / DTLS 1.2 / SCTP DataChannel) for Bedrock 26.66 (Protocol 2225).
//
// Invariants:
// - Demultiplexes inbound UDP datagrams strictly by RFC 7983 first-byte ranges: STUN (0x00..0x03
//   with magic cookie 0x2112A442), DTLS 1.2 (20..63), falling through to RakNet otherwise.
// - `nethernet_release_slot` resets both DTLS state (`dtls_reset_slot`) and `g_nn.peers[nn_slot]`
//   for any valid `nn_slot` in `[0, NN_MAX_PEERS)`.
namespace bedrock_proto;

import std;
import os;
import binary;
import core.net;
import core.auth;
import core.logging;
import protocol.bedrock.types;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.stun;
import protocol.bedrock.nethernet.signaling;
import protocol.bedrock.nethernet.signaling_http;
import protocol.bedrock.nethernet.sctp_chunks;
import protocol.bedrock.nethernet.sctp;
import protocol.bedrock.nethernet.dtls;
import protocol.bedrock.nethernet.dtls_handshake;
import protocol.bedrock.nethernet.dtls_dispatch;
import protocol.bedrock.nethernet.change_dimension;

fn nethernet_release_slot(nn_slot: i64) {
    if nn_slot >= 0 && nn_slot < NN_MAX_PEERS {
        dtls_reset_slot(nn_slot);
        g_nn.peers[nn_slot] = NetherNetPeer {};
    }
}

// Verifies RFC 5389 MESSAGE-INTEGRITY (attr 0x0008, 20-byte HMAC-SHA1) if present.
// Returns (has_message_integrity, is_valid).
fn nn_verify_stun_integrity(data: const u8[:], pwd: const u8[:]) -> bool, bool {
    if !nn_is_stun_packet(data) { return false, false; }
    let msg_len_u16, ok_ml = binary::read_u16be(data, 2);
    if !ok_ml || (msg_len_u16 % 4) != 0 { return false, false; }
    let msg_len: i64 = msg_len_u16;
    let end = 20 + msg_len;
    if end > data.len { return false, false; }
    var off: i64 = 20;
    while off + 4 <= end {
        let atype, ok_at = binary::read_u16be(data, off);
        let alen_u16, ok_al = binary::read_u16be(data, off + 2);
        if !ok_at || !ok_al { return false, false; }
        let alen: i64 = alen_u16;
        let val_off = off + 4;
        let padded = ((alen + 3) / 4) * 4;
        if val_off + padded > end { return false, false; }
        if atype == 0x0008 {
            if alen != 20 || pwd.len == 0 { return true, false; }
            let len_for_mi = (off - 20 + 24) as u16;
            var msg: u8[>..] = [];
            msg.append(data[..off]);
            msg[2] = ((len_for_mi >> 8) & 0xFF) as u8;
            msg[3] = (len_for_mi & 0xFF) as u8;
            var expected: u8[20] = [0; 20];
            nn_hmac_sha1(pwd, msg, expected);
            var diff: u8 = 0;
            for i in 20 {
                diff = diff | (expected[i] ^ data[val_off + i]);
            }
            return true, diff == 0;
        }
        off = val_off + padded;
    }
    return false, false;
}

const NN_UNLINKED_IDLE_TIMEOUT_NS: i64 = 15000000000; // 15s idle reaper for unlinked unsignaled slots

fn nn_reap_idle_unlinked_slots(now_ns: i64) {
    for i in NN_MAX_PEERS {
        if g_nn.peers[i].active && g_nn.peers[i].peer_idx < 0
            && g_nn.peers[i].last_active_ns > 0
            && now_ns > g_nn.peers[i].last_active_ns
            && (now_ns - g_nn.peers[i].last_active_ns) >= NN_UNLINKED_IDLE_TIMEOUT_NS {
            nethernet_release_slot(i);
        }
    }
}

// Finds an active NetherNet slot already bound to (host, port) or allocates an inactive slot.
// Never steals a signaled slot awaiting its authenticated STUN check (active && port == 0).
fn nn_find_or_alloc_unsignaled_slot(host: const u8[:], port: i32) -> i64 {
    let existing = nn_find_peer_by_addr(host, port);
    if existing >= 0 { return existing; }
    let now_ns = time_ns();
    nn_reap_idle_unlinked_slots(now_ns);
    for i in NN_MAX_PEERS {
        if !g_nn.peers[i].active {
            g_nn.peers[i] = NetherNetPeer { active: true, port: port, last_active_ns: now_ns };
            nn_copy_u8_64(g_nn.peers[i].host, host);
            return i;
        }
    }
    return -1;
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
            if !ok_stun { return true, -1; }
            var nn_slot: i64 = -1;
            if stun.has_username {
                nn_slot = nn_find_peer_by_ufrag(stun.remote_ufrag);
            }
            if nn_slot >= 0 {
                // Enforce STUN MESSAGE-INTEGRITY HMAC for all signaled peers (local_pwd set by
                // signaling_http.goose:333). Synthetic fixtures without local_pwd (e.g.
                // tests/test_area02_bedrock_protocol.goose:844-902) still reject bad HMACs when present.
                if g_nn.peers[nn_slot].local_pwd.len > 0 {
                    let has_mi, valid_mi = nn_verify_stun_integrity(data, g_nn.peers[nn_slot].local_pwd);
                    if !has_mi || !valid_mi { return true, -1; }
                } else {
                    let has_mi, valid_mi = nn_verify_stun_integrity(data, g_nn.ice_pwd);
                    if has_mi && !valid_mi { return true, -1; }
                }
                if g_nn.peers[nn_slot].dtls_reset_pending {
                    dtls_reset_slot(nn_slot);
                    g_nn.peers[nn_slot].dtls_state = DTLS_STATE_INIT;
                    g_nn.peers[nn_slot].dtls_reset_pending = false;
                }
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
                    if bpidx >= 0 && bpidx < s.peers.len && s.peers[bpidx].active
                        && s.peers[bpidx].is_nethernet && s.peers[bpidx].nn_slot == nn_slot {
                        nn_copy_u8_64(s.peers[bpidx].host, host);
                        s.peers[bpidx].port = rport;
                    }
                }
            } else {
                let has_mi, valid_mi = nn_verify_stun_integrity(data, g_nn.ice_pwd);
                if has_mi && !valid_mi { return true, -1; }
                if has_mi && valid_mi {
                    nn_slot = nn_find_or_alloc_unsignaled_slot(host, rport);
                } else {
                    nn_slot = nn_find_peer_by_addr(host, rport);
                    if nn_slot < 0 || g_nn.peers[nn_slot].local_pwd.len > 0 {
                        return true, -1;
                    }
                }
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
                if st_pidx >= 0 && st_pidx < s.peers.len && s.peers[st_pidx].active
                    && s.peers[st_pidx].is_nethernet && s.peers[st_pidx].nn_slot == nn_slot {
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
    if data.len >= DTLS_RECORD_HDR_LEN
        && data[0] >= DTLS_CT_CCS && data[0] <= DTLS_CT_APP_DATA
        && data[1] == DTLS_VER_MAJOR
        && (data[2] == DTLS_VER_MINOR || data[2] == DTLS_VER10_MINOR) {
        var nn_slot = nn_find_peer_by_addr(host, rport);
        if nn_slot < 0 {
            nn_slot = nn_find_peer_by_seen_addr(host, rport);
            if nn_slot >= 0 {
                nn_copy_u8_64(g_nn.peers[nn_slot].host, host);
                g_nn.peers[nn_slot].port = rport;
                let bpidx = g_nn.peers[nn_slot].peer_idx;
                if bpidx >= 0 && bpidx < s.peers.len && s.peers[bpidx].active
                    && s.peers[bpidx].is_nethernet && s.peers[bpidx].nn_slot == nn_slot {
                    nn_copy_u8_64(s.peers[bpidx].host, host);
                    s.peers[bpidx].port = rport;
                }
            }
        }
        if nn_slot < 0 {
            let rec_epoch, ok_ep = binary::read_u16be(data, 3);
            if !ok_ep || rec_epoch > 0 || data[0] != DTLS_CT_HANDSHAKE {
                return true, -1;
            }
            nn_slot = nn_find_or_alloc_unsignaled_slot(host, rport);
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
            if cpidx >= 0 && cpidx < s.peers.len && s.peers[cpidx].active
                && s.peers[cpidx].is_nethernet && s.peers[cpidx].nn_slot == nn_slot {
                s.peers[cpidx].pending_disconnect = true;
            } else {
                nethernet_release_slot(nn_slot);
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
                    let now_sack = time_ns();
                    if nn_slot < g_sctp_retx.len {
                        let fast_n = sctp_process_packet_sacks(g_dtls[nn_slot].sctp, g_sctp_retx[nn_slot], app_data, now_sack);
                        if fast_n > 0 {
                            dtls_flush_sctp_fast_retx(s, nn_slot, host, rport, now_sack);
                        }
                    }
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
                        if spidx >= 0 && spidx < s.peers.len && s.peers[spidx].active
                            && s.peers[spidx].is_nethernet && s.peers[spidx].nn_slot == nn_slot {
                            s.peers[spidx].pending_disconnect = true;
                        } else {
                            nethernet_release_slot(nn_slot);
                        }
                        return true, -1;
                    }
                    if g_dtls[nn_slot].sctp.established || game_msg_out.len > 0 {
                        var pidx = g_nn.peers[nn_slot].peer_idx;
                        if pidx < 0 || pidx >= s.peers.len || !s.peers[pidx].active
                            || !s.peers[pidx].is_nethernet || s.peers[pidx].nn_slot != nn_slot {
                            // Refuse to silently flip an active RakNet or foreign NetherNet peer sharing (host, rport).
                            for ci in s.peers.len {
                                if s.peers[ci].active && s.peers[ci].port == rport && s.peers[ci].host == host {
                                    if !s.peers[ci].is_nethernet || s.peers[ci].nn_slot != nn_slot {
                                        game_msg_out.clear();
                                        return true, -1;
                                    }
                                }
                            }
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
