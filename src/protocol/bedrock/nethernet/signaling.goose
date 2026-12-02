// Pure-Goose Bedrock 26.66 (Protocol 2225) NetherNet Operator Identity (P-384 ES384 JWT + RFC 8827),
// SDP Answer Generation, Join Metadata, and Signaling Server Lifecycle.
//
// Invariants:
// - Operator P-384 keypair (48 B priv + 96 B pub = 144 B) is persisted atomically at
//   `config/nethernet_key.bin`; the cached self-signed X.509 DER cert (`<= 1024` B) binds DTLS
//   `Certificate`, SDP `a=fingerprint:sha-256`, and BDS `1.26.66.1`-format `a=identity idp.domain=self`.
namespace bedrock_proto;

import std;
import os;
import json;
import core.net;
import core.version;
import core.logging;
import core.auth;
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
    if !auth::p384_self_signed_cert_der(g_nn.op_priv, g_nn.op_pub, cert_tmp) || cert_tmp.len == 0 {
        g_nn.initialized = false;
        return;
    }
    let clim = if cert_tmp.len < 1024 { cert_tmp.len } else { 1024 };
    for i in clim { g_nn.cert_der.push(cert_tmp[i]); }

    var fp: u8[>..] = [];
    auth::sha256_raw(g_nn.cert_der, fp);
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

    // 1. Self-signed ES384 Server Identity JWT matching real BDS 1.26.66.1 byte-for-byte
    //    (header: {"alg":"ES384","x5u":"..."}, payload: {"cpk":{...},"exp":...,"iat":...})
    var spki_der: u8[>..] = [];
    var x5u_b64:  u8[>..] = [];
    if auth::p384_pub_to_spki(g_nn.op_pub, spki_der) && spki_der.len > 0 {
        auth::base64_std_encode(spki_der, true, x5u_b64);
    }
    var jwt_hdr_json: u8[>..] = [];
    if x5u_b64.len > 0 {
        format(jwt_hdr_json, "{\"alg\":\"ES384\",\"x5u\":\"", x5u_b64, "\"}");
    } else {
        jwt_hdr_json.append("{\"alg\":\"ES384\"}");
    }
    var jwt_hdr_b64: u8[>..] = [];
    auth::base64url_encode(jwt_hdr_json, jwt_hdr_b64);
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
        "}",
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

    // 3. Outer RFC 8827 envelope matching real BDS 1.26.66.1: base64({"idp":{"domain":"self","protocol":"default"},"assertion":"{...}"})
    var assertion_raw: u8[>..] = [];
    format(assertion_raw, "{\"fingerprints\":\"", fp_jws, "\",\"token\":\"", token, "\"}");

    var envelope: u8[>..] = [];
    envelope.append("{\"assertion\":");
    json::format_string(envelope, assertion_raw);
    envelope.append(",\"idp\":{\"domain\":\"self\",\"protocol\":\"default\"}}");

    auth::base64_std_encode(envelope, true, out);
    return true;
}

// --- NetherNet Signaling Server Lifecycle (TCP) ---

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

fn nn_ensure_nonce() {
    let now_ns = time_ns();
    // BDS refreshes the status nonce every 300s (300_000_000_000 ns).
    if g_nn.nonce.len > 0 && now_ns - g_nn.nonce_created < 300000000000 {
        return;
    }
    var rnd: u8[>..] = [];
    auth::random_bytes(8, rnd);
    g_nn.nonce.clear();
    let hex = "0123456789abcdef";
    if rnd.len == 8 {
        for b in rnd {
            g_nn.nonce.push(hex[(b >> 4) & 0x0F]);
            g_nn.nonce.push(hex[b & 0x0F]);
        }
    } else {
        g_nn.nonce.append("4c57323636363031");
    }
    g_nn.nonce_created = now_ns;
}

// Builds exact BDS 1.26.66 NetherNetServerLocator::ServerData JSON for GET /v1/join.
fn build_nethernet_join_json(s: Server&, online: i32, out: u8[>..]&) {
    let cur = version::current();
    let proto = if cur.bedrock_protocol >= bedrock_packets::BEDROCK_PROTOCOL_VERSION {
        cur.bedrock_protocol
    } else {
        bedrock_packets::BEDROCK_PROTOCOL_VERSION
    };
    var ver_str: u8[>..] = [];
    bedrock_version_string(ver_str);
    nn_ensure_nonce();

    out.push('{');
    json::format_key(out, "dataVersion"); json::format_int(out, 7); out.push(',');
    json::format_key(out, "name"); json::format_string(out, s.motd); out.push(',');
    json::format_key(out, "protocol"); json::format_int(out, proto); out.push(',');
    json::format_key(out, "version"); json::format_string(out, ver_str); out.push(',');
    json::format_key(out, "level"); json::format_string(out, s.world_name); out.push(',');
    json::format_key(out, "players"); json::format_int(out, online); out.push(',');
    json::format_key(out, "maxPlayers"); json::format_int(out, s.max_p); out.push(',');
    json::format_key(out, "gameType"); json::format_int(out, s.default_gamemode); out.push(',');
    json::format_key(out, "editor"); json::format_bool(out, false); out.push(',');
    json::format_key(out, "hardcore"); json::format_bool(out, false); out.push(',');
    json::format_key(out, "onlineAuth"); json::format_bool(out, !s.auth_disabled); out.push(',');
    json::format_key(out, "selfSignedAuth"); json::format_bool(out, true); out.push(',');
    json::format_key(out, "nonce"); json::format_string(out, g_nn.nonce); out.push(',');
    json::format_key(out, "connection"); json::format_int(out, 4);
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

fn nn_is_safe_sdp_mid(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 32 { return false; }
    for i in s.len {
        let c = s[i];
        let ok = (c >= '0' && c <= '9')
            || (c >= 'a' && c <= 'z')
            || (c >= 'A' && c <= 'Z')
            || c == '-'
            || c == '_';
        if !ok { return false; }
    }
    return true;
}

fn nn_is_valid_sdp_port(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 5 { return false; }
    var v: i32 = 0;
    for i in s.len {
        let c = s[i];
        if c < '0' || c > '9' { return false; }
        v = v * 10 + (c - '0');
    }
    return v >= 1 && v <= 65535;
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
    if offer_sdp.len == 0 || !nn_parse_sdp_attr(offer_sdp, "a=mid:", mid) || !nn_is_safe_sdp_mid(mid) {
        mid.clear();
        mid.append("0");
    }
    var sctp_port: u8[>..] = [];
    if offer_sdp.len == 0 || !nn_parse_sdp_attr(offer_sdp, "a=sctp-port:", sctp_port) || !nn_is_valid_sdp_port(sctp_port) {
        sctp_port.clear();
        sctp_port.append("5000");
    }
    var lan_ip: u8[>..] = [];
    let has_lan = net::local_ipv4(lan_ip) && lan_ip.len > 0 && lan_ip != cand;
    var primary_ip: u8[>..] = [];
    if cand == "127.0.0.1" && has_lan {
        primary_ip.append(lan_ip);
    } else {
        primary_ip.append(cand);
    }
    format(
        out,
        "v=0\r\n",
        "o=- 987654321 2 IN IP4 ", primary_ip, "\r\n",
        "s=-\r\n",
        "t=0 0\r\n",
        "a=group:BUNDLE ", mid, "\r\n",
        "a=extmap-allow-mixed\r\n",
        "a=msid-semantic: WMS\r\n",
        "a=identity:", ident, "\r\n",
        "m=application ", s.port, " UDP/DTLS/SCTP webrtc-datachannel\r\n",
        "c=IN IP4 ", primary_ip, "\r\n",
        "a=ice-ufrag:", g_nn.ice_ufrag, "\r\n",
        "a=ice-pwd:", g_nn.ice_pwd, "\r\n",
        "a=ice-options:trickle\r\n",
        "a=fingerprint:sha-256 ", g_nn.dtls_fp_hex, "\r\n",
        "a=setup:passive\r\n",
        "a=mid:", mid, "\r\n",
        "a=sctp-port:", sctp_port, "\r\n",
        "a=max-message-size:262144\r\n",
        "a=candidate:1 1 udp 2130706431 ", primary_ip, " ", s.port, " typ host generation 0\r\n",
    );
    if has_lan {
        if cand == "127.0.0.1" {
            format(out, "a=candidate:2 1 udp 2130706430 127.0.0.1 ", s.port, " typ host generation 0\r\n");
        } else {
            format(out, "a=candidate:2 1 udp 2130706430 ", lan_ip, " ", s.port, " typ host generation 0\r\n");
        }
    }
    out.append("a=end-of-candidates\r\n");
    return true;
}

// Builds a full-ICE SDP answer with default mid=0 and sctp-port=5000.
fn build_nethernet_sdp_answer(s: Server&, candidate_ip: const u8[:], out: u8[>..]&) -> bool {
    return build_nethernet_sdp_answer_for_offer(s, candidate_ip, "", out);
}
