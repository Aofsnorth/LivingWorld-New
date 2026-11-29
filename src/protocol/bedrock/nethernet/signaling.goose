// Pure-Goose Bedrock 26.60+ NetherNet HTTP/1.1 Signaling (GET /v1/join, POST /v1/join/{id}),
// persistent P-384 operator identity (config/nethernet_key.bin), and RFC 8827 Server Identity Assertions.
namespace bedrock_proto;

import std;
import os;
import json;
import core.net;
import core.version;
import core.logging;
import core.auth;
import entity.player;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.stun;

const NN_KEY_FILE_PATH = "config/nethernet_key.bin";

// --- Persistent Operator Identity (P-384 ES384 JWT + Detached JWS a=identity) ---

fn nn_push_hex_upper(out: u8[..128]&, b: u8) {
    let hex = "0123456789ABCDEF";
    out.push(hex[(b >> 4) & 0x0F]);
    out.push(hex[b & 0x0F]);
}

fn nn_store_identity_keys(priv: const u8[:], pub: const u8[:]) {
    g_nn.op_priv.clear();
    for b in priv { g_nn.op_priv.push(b); }
    g_nn.op_pub.clear();
    for b in pub { g_nn.op_pub.push(b); }

    // Build and cache self-signed X.509 v3 DER certificate once so DTLS 1.2
    // Certificate matches SDP a=fingerprint:sha-256 and RFC 8827 a=identity 100%.
    g_nn.cert_der.clear();
    var cert_tmp: u8[>..] = [];
    if auth::p384_self_signed_cert_der(g_nn.op_priv, g_nn.op_pub, cert_tmp) {
        let clim = if cert_tmp.len < 1024 { cert_tmp.len } else { 1024 };
        for i in clim { g_nn.cert_der.push(cert_tmp[i]); }
    }

    var fp: u8[>..] = [];
    auth::sha256_raw(if g_nn.cert_der.len > 0 { g_nn.cert_der } else { pub }, fp);
    g_nn.dtls_fp_hex.clear();
    for i in fp.len {
        if i > 0 { g_nn.dtls_fp_hex.push(':'); }
        nn_push_hex_upper(g_nn.dtls_fp_hex, fp[i]);
    }
    g_nn.initialized = true;
}

fn nn_init_identity() {
    if g_nn.initialized { return; }

    // 1. Load persisted P-384 keypair (48B priv + 96B pub = 144B) if present
    var raw: u8[>..] = [];
    if read_file(NN_KEY_FILE_PATH, raw) && raw.len == 144 {
        nn_store_identity_keys(raw[..48], raw[48..144]);
        return;
    }

    // 2. Generate fresh P-384 keypair and persist to config/nethernet_key.bin
    var priv: u8[>..] = [];
    var pub:  u8[>..] = [];
    if auth::p384_keygen(priv, pub) && priv.len == 48 && pub.len == 96 {
        var key_blob: u8[>..] = [];
        key_blob.append(priv);
        key_blob.append(pub);
        let _ = write_file_atomic(NN_KEY_FILE_PATH, key_blob);
        nn_store_identity_keys(priv, pub);
    }
}

fn nn_build_identity_attr(out: u8[>..]&) -> bool {
    nn_init_identity();
    if !g_nn.initialized || g_nn.op_priv.len != 48 || g_nn.op_pub.len != 96 { return false; }

    var x_b64: u8[>..] = [];
    var y_b64: u8[>..] = [];
    auth::base64url_encode(g_nn.op_pub[..48], x_b64);
    auth::base64url_encode(g_nn.op_pub[48..96], y_b64);

    let now_s = time_ns() / 1000000000;
    let exp_s = now_s + 86400 * 30;

    // 1. Self-signed ES384 Server Identity JWT with cpk JWK
    var jwt_hdr_b64: u8[>..] = [];
    auth::base64url_encode("{\"alg\":\"ES384\",\"typ\":\"JWT\"}", jwt_hdr_b64);
    var jwt_pay: u8[>..] = [];
    format(
        jwt_pay,
        "{\"cpk\":{\"crv\":\"P-384\",\"kty\":\"EC\",\"x\":\"",
        x_b64,
        "\",\"y\":\"",
        y_b64,
        "\"},\"exp\":",
        exp_s,
        ",\"iat\":",
        now_s,
        ",\"iss\":\"livingworld\"}",
    );
    var jwt_pay_b64: u8[>..] = [];
    auth::base64url_encode(jwt_pay, jwt_pay_b64);

    var jwt_input: u8[>..] = [];
    format(jwt_input, jwt_hdr_b64, ".", jwt_pay_b64);
    var jwt_sig: u8[>..] = [];
    if !auth::p384_sign_es384(g_nn.op_priv, jwt_input, jwt_sig) { return false; }
    var jwt_sig_b64: u8[>..] = [];
    auth::base64url_encode(jwt_sig, jwt_sig_b64);

    var token: u8[>..] = [];
    format(token, jwt_input, ".", jwt_sig_b64);

    // 2. Detached JWS over canonical fingerprint JSON (RFC 7515 Appendix F / Mojang §5.2)
    var fp_json: u8[>..] = [];
    format(fp_json, "{\"fingerprint\":[{\"algorithm\":\"sha-256\",\"digest\":\"", g_nn.dtls_fp_hex, "\"}]}");
    var jws_hdr_b64: u8[>..] = [];
    auth::base64url_encode("{\"alg\":\"ES384\"}", jws_hdr_b64);
    var fp_b64: u8[>..] = [];
    auth::base64url_encode(fp_json, fp_b64);

    var jws_input: u8[>..] = [];
    format(jws_input, jws_hdr_b64, ".", fp_b64);
    var jws_sig: u8[>..] = [];
    if !auth::p384_sign_es384(g_nn.op_priv, jws_input, jws_sig) { return false; }
    var jws_sig_b64: u8[>..] = [];
    auth::base64url_encode(jws_sig, jws_sig_b64);

    var fp_jws: u8[>..] = [];
    format(fp_jws, jws_hdr_b64, "..", jws_sig_b64);

    // 3. Outer RFC 8827 envelope: base64({"idp":{"domain":"livingworld","protocol":"default"},"assertion":"{...}"})
    var assertion_raw: u8[>..] = [];
    format(assertion_raw, "{\"token\":\"", token, "\",\"fingerprints\":\"", fp_jws, "\"}");

    var envelope: u8[>..] = [];
    envelope.append("{\"idp\":{\"domain\":\"livingworld\",\"protocol\":\"default\"},\"assertion\":");
    json::format_string(envelope, assertion_raw);
    envelope.push('}');

    auth::base64_std_encode(envelope, true, out);
    return true;
}

// --- NetherNet HTTP Signaling Server (TCP) ---

fn nethernet_start_with_advertise(bind_host: const u8[:], port: i32, advertise_ip: const u8[:]) {
    if g_nn.tcp_fd >= 0 {
        net::close(g_nn.tcp_fd);
        g_nn.tcp_fd = -1;
    }
    for i in NN_MAX_HTTP_CONNS {
        if g_nn.conns[i].fd >= 0 {
            net::close(g_nn.conns[i].fd);
            g_nn.conns[i].fd = -1;
        }
        g_nn.conns[i].rx_buf.clear();
        g_nn.conns[i].tx_buf.clear();
        g_nn.conns[i].tx_off = 0;
        g_nn.conns[i].closing = false;
        g_nn.conns[i].idle_ticks = 0;
    }
    nn_reset_peers();
    nn_copy_u8_64(g_nn.advertise_ip, advertise_ip);
    nn_init_identity();
    g_nn.tcp_fd = net::tcp_listen(bind_host, port);
    if g_nn.tcp_fd >= 0 {
        var msg: u8[>..] = [];
        format(msg, "NetherNet HTTP signaling listening on http://", bind_host, ":", port, "/v1/join");
        logging::info("bedrock", msg);
    } else {
        var wmsg: u8[>..] = [];
        format(wmsg, "NetherNet HTTP signaling failed to bind TCP ", bind_host, ":", port);
        logging::warn("bedrock", wmsg);
    }
}

fn nethernet_start(bind_host: const u8[:], port: i32) {
    nethernet_start_with_advertise(bind_host, port, "");
}

fn nethernet_stop() {
    for i in NN_MAX_HTTP_CONNS {
        if g_nn.conns[i].fd >= 0 {
            net::close(g_nn.conns[i].fd);
            g_nn.conns[i].fd = -1;
        }
        g_nn.conns[i].rx_buf.clear();
        g_nn.conns[i].tx_buf.clear();
        g_nn.conns[i].tx_off = 0;
        g_nn.conns[i].closing = false;
    }
    nn_reset_peers();
    if g_nn.tcp_fd >= 0 {
        net::close(g_nn.tcp_fd);
        g_nn.tcp_fd = -1;
    }
}

// Builds exact Mojang NetherNet GET /v1/join JSON metadata payload.
fn build_nethernet_join_json(s: Server&, online: i32, out: u8[>..]&) {
    let cur = version::current();
    let proto = if cur.bedrock_protocol >= bedrock_packets::BEDROCK_PROTOCOL_VERSION {
        cur.bedrock_protocol
    } else {
        bedrock_packets::BEDROCK_PROTOCOL_VERSION
    };
    var ver_str: u8[>..] = [];
    bedrock_version_string(ver_str);

    out.push('{');
    json::format_key(out, "name"); json::format_string(out, s.motd); out.push(',');
    json::format_key(out, "protocol"); json::format_int(out, proto); out.push(',');
    json::format_key(out, "version"); json::format_string(out, ver_str); out.push(',');
    json::format_key(out, "level"); json::format_string(out, s.world_name); out.push(',');
    json::format_key(out, "players"); json::format_int(out, online); out.push(',');
    json::format_key(out, "maxPlayers"); json::format_int(out, s.max_p); out.push(',');
    json::format_key(out, "gameType"); json::format_int(out, s.default_gamemode);
    out.push('}');
}

fn nn_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        var ca = a[i];
        var cb = b[i];
        if ca >= 'A' && ca <= 'Z' { ca += 32; }
        if cb >= 'A' && cb <= 'Z' { cb += 32; }
        if ca != cb { return false; }
    }
    return true;
}

fn nn_resolve_candidate_ip(http_host: const u8[:], out: u8[>..]&) {
    if g_nn.advertise_ip.len > 0 {
        out.append(g_nn.advertise_ip);
        return;
    }
    if http_host.len > 0 {
        if nn_eq_ci(http_host, "localhost") || http_host == "0.0.0.0" || http_host == "::1" || http_host == "::" {
            out.append("127.0.0.1");
            return;
        }
        var oct: u8[4] = [0, 0, 0, 0];
        if nn_parse_ipv4_octets(http_host, oct) {
            out.append(http_host);
            return;
        }
    }
    out.append("127.0.0.1");
}

// Builds a full-ICE SDP answer with RFC 8827 a=identity for POST /v1/join/{networkId},
// echoing the offer's a=mid and a=sctp-port when present.
fn build_nethernet_sdp_answer_for_offer(
    s:            Server&,
    candidate_ip: const u8[:],
    offer_sdp:    const u8[:],
    out:          u8[>..]&,
) -> bool {
    var ident: u8[>..] = [];
    if !nn_build_identity_attr(ident) { return false; }
    var cand: u8[>..] = [];
    if candidate_ip.len > 0 {
        cand.append(candidate_ip);
    } else {
        nn_resolve_candidate_ip("", cand);
    }
    var mid: u8[>..] = [];
    if offer_sdp.len == 0 || !nn_parse_sdp_attr(offer_sdp, "a=mid:", mid) {
        mid.append("0");
    }
    var sctp_port: u8[>..] = [];
    if offer_sdp.len == 0 || !nn_parse_sdp_attr(offer_sdp, "a=sctp-port:", sctp_port) {
        sctp_port.append("5000");
    }
    format(
        out,
        "v=0\r\n",
        "o=- 987654321 2 IN IP4 ", cand, "\r\n",
        "s=-\r\n",
        "t=0 0\r\n",
        "a=group:BUNDLE ", mid, "\r\n",
        "a=extmap-allow-mixed\r\n",
        "a=msid-semantic: WMS\r\n",
        "a=fingerprint:sha-256 ", g_nn.dtls_fp_hex, "\r\n",
        "a=identity:", ident, "\r\n",
        "m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n",
        "c=IN IP4 0.0.0.0\r\n",
        "a=ice-ufrag:", g_nn.ice_ufrag, "\r\n",
        "a=ice-pwd:", g_nn.ice_pwd, "\r\n",
        "a=ice-options:trickle\r\n",
        "a=setup:passive\r\n",
        "a=mid:", mid, "\r\n",
        "a=sctp-port:", sctp_port, "\r\n",
        "a=max-message-size:262144\r\n",
        "a=candidate:1 1 udp 2130706431 ", cand, " ", s.port, " typ host generation 0\r\n",
        "a=end-of-candidates\r\n",
    );
    return true;
}

// Builds a full-ICE SDP answer with default mid=0 and sctp-port=5000.
fn build_nethernet_sdp_answer(s: Server&, candidate_ip: const u8[:], out: u8[>..]&) -> bool {
    return build_nethernet_sdp_answer_for_offer(s, candidate_ip, "", out);
}

fn nn_find_crlfcrlf(buf: const u8[:]) -> i64 {
    if buf.len < 4 { return -1; }
    let lim = buf.len - 3;
    for i in lim {
        if buf[i] == '\r' && buf[i + 1] == '\n' && buf[i + 2] == '\r' && buf[i + 3] == '\n' {
            return i;
        }
    }
    return -1;
}

fn nn_header_starts_with_ci(line: const u8[:], prefix: const u8[:]) -> bool {
    if line.len < prefix.len { return false; }
    for k in prefix.len {
        var c = line[k];
        if c >= 'A' && c <= 'Z' { c += 32; }
        if c != prefix[k] { return false; }
    }
    return true;
}

fn nn_parse_content_length(hdr: const u8[:]) -> i64 {
    var pos: i64 = 0;
    while pos < hdr.len {
        var eol = pos;
        while eol < hdr.len && hdr[eol] != '\r' && hdr[eol] != '\n' { eol++; }
        let line = hdr[pos..eol];
        if nn_header_starts_with_ci(line, "content-length:") {
            var j: i64 = 15;
            while j < line.len && (line[j] == ' ' || line[j] == '\t') { j++; }
            var val: i64 = 0;
            while j < line.len && line[j] >= '0' && line[j] <= '9' {
                val = val * 10 + (line[j] - '0');
                j++;
            }
            return val;
        }
        pos = eol + 1;
        if pos < hdr.len && hdr[pos] == '\n' { pos++; }
    }
    return 0;
}

// Extracts the HTTP Host header value with any trailing :port stripped.
fn nn_parse_http_host(hdr: const u8[:], out: u8[>..]&) {
    var pos: i64 = 0;
    while pos < hdr.len {
        var eol = pos;
        while eol < hdr.len && hdr[eol] != '\r' && hdr[eol] != '\n' { eol++; }
        let line = hdr[pos..eol];
        if nn_header_starts_with_ci(line, "host:") {
            var s: i64 = 5;
            while s < line.len && (line[s] == ' ' || line[s] == '\t') { s++; }
            var e = line.len;
            while e > s && (line[e - 1] == ' ' || line[e - 1] == '\t') { e--; }
            let raw_host = line[s..e];
            if raw_host.len == 0 { return; }
            if raw_host[0] == '[' {
                var close_b: i64 = -1;
                for i in 1..raw_host.len {
                    if raw_host[i] == ']' {
                        close_b = i;
                        break;
                    }
                }
                if close_b > 1 {
                    out.append(raw_host[1..close_b]);
                } else {
                    out.append(raw_host);
                }
                return;
            }
            var colon: i64 = -1;
            for i in raw_host.len {
                if raw_host[i] == ':' { colon = i; }
            }
            if colon > 0 {
                out.append(raw_host[..colon]);
            } else {
                out.append(raw_host);
            }
            return;
        }
        pos = eol + 1;
        if pos < hdr.len && hdr[pos] == '\n' { pos++; }
    }
}

// Extracts the value of an SDP attribute line (e.g. "a=ice-ufrag:" or "a=ice-pwd:").
fn nn_parse_sdp_attr(sdp: const u8[:], prefix: const u8[:], out: u8[>..]&) -> bool {
    var pos: i64 = 0;
    while pos < sdp.len {
        var eol = pos;
        while eol < sdp.len && sdp[eol] != '\r' && sdp[eol] != '\n' { eol++; }
        let line = sdp[pos..eol];
        if line.len > prefix.len && line[..prefix.len] == prefix {
            var s = prefix.len;
            var e = line.len;
            while s < e && (line[s] == ' ' || line[s] == '\t') { s++; }
            while e > s && (line[e - 1] == ' ' || line[e - 1] == '\t') { e--; }
            if e > s {
                out.append(line[s..e]);
                return true;
            }
        }
        pos = eol + 1;
        if pos < sdp.len && sdp[pos] == '\n' { pos++; }
    }
    return false;
}

fn nn_queue_http_response(
    conn:         NetherNetHttpConn&,
    status_line:  const u8[:],
    content_type: const u8[:],
    body:         const u8[:],
) {
    var resp: u8[>..] = [];
    format(
        resp,
        "HTTP/1.1 ", status_line, "\r\n",
        "Content-Type: ", content_type, "\r\n",
        "Content-Length: ", body.len, "\r\n",
        "Connection: close\r\n",
        "\r\n",
    );
    resp.append(body);
    conn.tx_buf.clear();
    conn.tx_off = 0;
    let lim = if resp.len < 8192 { resp.len } else { 8192 };
    for i in lim { conn.tx_buf.push(resp[i]); }
    conn.closing = true;
}

fn nn_handle_http_request(s: Server&, conn: NetherNetHttpConn&, online: i32) {
    let hdr_end = nn_find_crlfcrlf(conn.rx_buf);
    if hdr_end < 0 { return; }
    let hdr = conn.rx_buf[..hdr_end];
    let body_off = hdr_end + 4;
    let clen = nn_parse_content_length(hdr);
    if clen < 0 || clen > 14000 {
        nn_queue_http_response(conn, "413 Payload Too Large", "text/plain", "payload too large");
        return;
    }
    if conn.rx_buf.len < body_off + clen { return; }

    // Parse request line: METHOD SP PATH SP HTTP/...
    var sp1:      i64 = -1;
    var sp2:      i64 = -1;
    var line_end: i64 = 0;
    while line_end < hdr.len && hdr[line_end] != '\r' && hdr[line_end] != '\n' {
        if hdr[line_end] == ' ' {
            if sp1 < 0 { sp1 = line_end; }
            else if sp2 < 0 { sp2 = line_end; }
        }
        line_end++;
    }
    if sp1 <= 0 || sp2 <= sp1 + 1 {
        nn_queue_http_response(conn, "400 Bad Request", "text/plain", "bad request");
        return;
    }
    let method = hdr[..sp1];
    let path = hdr[sp1 + 1..sp2];

    if method == "GET" && (path == "/v1/join" || path == "/v1/join/") {
        var jbody: u8[>..] = [];
        build_nethernet_join_json(s, online, jbody);
        nn_queue_http_response(conn, "200 OK", "application/json", jbody);
        return;
    }
    if method == "POST" && path.len > 9 && path[..9] == "/v1/join/" {
        let net_id = path[9..];
        let body = conn.rx_buf[body_off..body_off + clen];

        var remote_ufrag: u8[>..] = [];
        var remote_pwd:   u8[>..] = [];
        var offer_mid:    u8[>..] = [];
        let _ = nn_parse_sdp_attr(body, "a=ice-ufrag:", remote_ufrag);
        let _ = nn_parse_sdp_attr(body, "a=ice-pwd:", remote_pwd);
        if !nn_parse_sdp_attr(body, "a=mid:", offer_mid) {
            offer_mid.append("0");
        }

        let slot = nn_find_or_alloc_peer(net_id);
        if slot >= 0 {
            g_nn.peers[slot].host.clear();
            g_nn.peers[slot].port = 0;
            g_nn.peers[slot].dtls_state = 0;
            g_nn.peers[slot].sctp_ready = false;
            g_nn.peers[slot].peer_idx = -1;
            g_nn.peers[slot].dtls_reset_pending = true;
            g_nn.peers[slot].stun_logged = false;
            nn_copy_u8_32(g_nn.peers[slot].remote_ufrag, remote_ufrag);
            nn_copy_u8_64(g_nn.peers[slot].remote_pwd, remote_pwd);
            nn_copy_u8_16(g_nn.peers[slot].local_ufrag, g_nn.ice_ufrag);
            nn_copy_u8_32(g_nn.peers[slot].local_pwd, g_nn.ice_pwd);
        }

        var http_host: u8[>..] = [];
        nn_parse_http_host(hdr, http_host);
        var cand_ip: u8[>..] = [];
        nn_resolve_candidate_ip(http_host, cand_ip);

        var plog: u8[>..] = [];
        format(
            plog,
            "NetherNet SDP offer received from networkId=", net_id,
            " (", clen, " bytes, mid=", offer_mid, ", cand=", cand_ip, ":", s.port, ")",
        );
        logging::info("bedrock", plog);

        var sdp_ans: u8[>..] = [];
        if build_nethernet_sdp_answer_for_offer(s, cand_ip, body, sdp_ans) {
            nn_queue_http_response(conn, "200 OK", "application/sdp", sdp_ans);
        } else {
            logging::warn("bedrock", "NetherNet SDP answer generation failed (identity key error)");
            nn_queue_http_response(conn, "500 Internal Server Error", "text/plain", "identity key error");
        }
        return;
    }
    nn_queue_http_response(conn, "404 Not Found", "text/plain", "not found");
}

fn nethernet_poll_http(s: Server&, pmgr: player::Manager&) {
    if g_nn.tcp_fd < 0 { return; }

    // Accept new non-blocking HTTP signaling connections
    var accepted = 0;
    while accepted < 8 {
        let cfd = net::tcp_accept(g_nn.tcp_fd);
        if cfd < 0 { break; }
        var slot: i64 = -1;
        for i in NN_MAX_HTTP_CONNS {
            if g_nn.conns[i].fd < 0 {
                slot = i;
                break;
            }
        }
        if slot >= 0 {
            g_nn.conns[slot].fd = cfd;
            g_nn.conns[slot].rx_buf.clear();
            g_nn.conns[slot].tx_buf.clear();
            g_nn.conns[slot].tx_off = 0;
            g_nn.conns[slot].closing = false;
            g_nn.conns[slot].idle_ticks = 0;
        } else {
            net::close(cfd);
        }
        accepted++;
    }

    let online = player::online_count(pmgr);
    for i in NN_MAX_HTTP_CONNS {
        let fd = g_nn.conns[i].fd;
        if fd < 0 { continue; }
        g_nn.conns[i].idle_ticks++;

        if !g_nn.conns[i].closing {
            var tmp: u8[>..] = [];
            let n = net::tcp_recv(fd, tmp, 4096);
            if n < 0 {
                net::close(fd);
                g_nn.conns[i].fd = -1;
                continue;
            }
            if n > 0 {
                g_nn.conns[i].idle_ticks = 0;
                for b in tmp {
                    if g_nn.conns[i].rx_buf.len < NN_HTTP_RX_CAP {
                        g_nn.conns[i].rx_buf.push(b);
                    }
                }
                // Immediately reject TLS ClientHello (0x16) when running plain HTTP signaling
                // so Bedrock 26.60+ clients fall back from HTTPS -> HTTP in <5ms instead of hanging.
                if g_nn.conns[i].rx_buf.len > 0 && g_nn.conns[i].rx_buf[0] == 0x16 {
                    net::close(fd);
                    g_nn.conns[i].fd = -1;
                    g_nn.conns[i].rx_buf.clear();
                    g_nn.conns[i].tx_buf.clear();
                    g_nn.conns[i].tx_off = 0;
                    g_nn.conns[i].closing = false;
                    continue;
                }
                nn_handle_http_request(s, g_nn.conns[i], online);
            }
        }

        if g_nn.conns[i].tx_off < g_nn.conns[i].tx_buf.len {
            let sent = net::tcp_send(fd, g_nn.conns[i].tx_buf[g_nn.conns[i].tx_off..]);
            if sent < 0 {
                net::close(fd);
                g_nn.conns[i].fd = -1;
                continue;
            }
            if sent > 0 {
                g_nn.conns[i].tx_off += sent;
                g_nn.conns[i].idle_ticks = 0;
            }
        }

        if (g_nn.conns[i].closing && g_nn.conns[i].tx_off >= g_nn.conns[i].tx_buf.len) || g_nn.conns[i].idle_ticks > 200 {
            net::close(fd);
            g_nn.conns[i].fd = -1;
            g_nn.conns[i].rx_buf.clear();
            g_nn.conns[i].tx_buf.clear();
            g_nn.conns[i].tx_off = 0;
            g_nn.conns[i].closing = false;
        }
    }
}
