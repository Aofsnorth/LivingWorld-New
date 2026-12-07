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
const NNSG_MAX_SDP_ATTR_LEN: i64 = 512;

// Reusable non-aliasing scratch buffers (cleared before reuse).
var g_nn_sig_cert_tmp:       u8[>..] = [];
var g_nn_sig_fp:             u8[>..] = [];
var g_nn_sig_key_raw:        u8[>..] = [];
var g_nn_sig_priv:           u8[>..] = [];
var g_nn_sig_pub:            u8[>..] = [];
var g_nn_sig_id_a:           u8[>..] = [];
var g_nn_sig_id_b:           u8[>..] = [];
var g_nn_sig_id_c:           u8[>..] = [];
var g_nn_sig_id_d:           u8[>..] = [];
var g_nn_sig_id_token:       u8[>..] = [];
var g_nn_sig_log_msg:        u8[>..] = [];
var g_nn_sig_nonce_rnd:      u8[>..] = [];
var g_nn_sig_ice_rnd:        u8[>..] = [];
var g_nn_sig_ver_str:        u8[>..] = [];
var g_nn_sig_sdp_ident:      u8[>..] = [];
var g_nn_sig_sdp_cand:       u8[>..] = [];
var g_nn_sig_sdp_mid:        u8[>..] = [];
var g_nn_sig_sdp_sctp_port:  u8[>..] = [];
var g_nn_sig_sdp_lan_ip:     u8[>..] = [];
var g_nn_sig_sdp_primary_ip: u8[>..] = [];

// --- Persistent Operator Identity (P-384 ES384 JWT + Detached JWS a=identity) ---

fn nn_push_hex_upper(out: u8[..128]&, b: u8) {
    let hex = "0123456789ABCDEF";
    out.push(hex[(b >> 4) & 0x0F]);
    out.push(hex[b & 0x0F]);
}

fn nn_store_identity_keys(priv: const u8[:], pub: const u8[:]) {
    if priv.len != 48 || pub.len != 96 {
        g_nn.initialized = false;
        return;
    }
    g_nn.op_priv.clear();
    for b in priv { g_nn.op_priv.push(b); }
    g_nn.op_pub.clear();
    for b in pub { g_nn.op_pub.push(b); }

    // Build and cache self-signed X.509 v3 DER certificate once so DTLS 1.2
    // Certificate matches SDP a=fingerprint:sha-256 and RFC 8827 a=identity 100%.
    g_nn.cert_der.clear();
    g_nn_sig_cert_tmp.clear();
    if !auth::p384_self_signed_cert_der(g_nn.op_priv, g_nn.op_pub, g_nn_sig_cert_tmp) || g_nn_sig_cert_tmp.len == 0 || g_nn_sig_cert_tmp.len > 1024 {
        logging::warn("bedrock", "NetherNet self-signed X.509 DER cert generation failed or exceeded 1024 bytes");
        g_nn.initialized = false;
        return;
    }
    for i in g_nn_sig_cert_tmp.len { g_nn.cert_der.push(g_nn_sig_cert_tmp[i]); }

    g_nn_sig_fp.clear();
    auth::sha256_raw(g_nn.cert_der, g_nn_sig_fp);
    if g_nn_sig_fp.len != 32 {
        g_nn.cert_der.clear();
        g_nn.dtls_fp_hex.clear();
        g_nn.initialized = false;
        return;
    }
    g_nn.dtls_fp_hex.clear();
    for i in g_nn_sig_fp.len {
        if i > 0 { g_nn.dtls_fp_hex.push(':'); }
        nn_push_hex_upper(g_nn.dtls_fp_hex, g_nn_sig_fp[i]);
    }
    g_nn.initialized = true;
}

fn nn_init_identity() {
    if g_nn.initialized { return; }

    // 1. Load persisted P-384 keypair (48B priv + 96B pub = 144B) if present
    g_nn_sig_key_raw.clear();
    if read_file(NN_KEY_FILE_PATH, g_nn_sig_key_raw) && g_nn_sig_key_raw.len == 144 {
        nn_store_identity_keys(g_nn_sig_key_raw[..48], g_nn_sig_key_raw[48..144]);
        for i in g_nn_sig_key_raw.len { g_nn_sig_key_raw[i] = 0; }
        g_nn_sig_key_raw.clear();
        return;
    }

    // 2. Generate fresh P-384 keypair and persist to config/nethernet_key.bin
    g_nn_sig_priv.clear();
    g_nn_sig_pub.clear();
    if auth::p384_keygen(g_nn_sig_priv, g_nn_sig_pub) && g_nn_sig_priv.len == 48 && g_nn_sig_pub.len == 96 {
        g_nn_sig_key_raw.clear();
        g_nn_sig_key_raw.append(g_nn_sig_priv);
        g_nn_sig_key_raw.append(g_nn_sig_pub);
        let _ = write_file_atomic(NN_KEY_FILE_PATH, g_nn_sig_key_raw);
        nn_store_identity_keys(g_nn_sig_priv, g_nn_sig_pub);
    }
    for i in g_nn_sig_key_raw.len { g_nn_sig_key_raw[i] = 0; }
    for i in g_nn_sig_priv.len { g_nn_sig_priv[i] = 0; }
    g_nn_sig_key_raw.clear();
    g_nn_sig_priv.clear();
    g_nn_sig_pub.clear();
}

fn nn_build_identity_attr(out: u8[>..]&) -> bool {
    nn_init_identity();
    if !g_nn.initialized || g_nn.op_priv.len != 48 || g_nn.op_pub.len != 96 || g_nn.dtls_fp_hex.len == 0 { return false; }

    g_nn_sig_id_a.clear(); // x_b64
    g_nn_sig_id_b.clear(); // y_b64
    auth::base64url_encode(g_nn.op_pub[..48], g_nn_sig_id_a);
    auth::base64url_encode(g_nn.op_pub[48..96], g_nn_sig_id_b);

    let now_s = time_ns() / 1000000000;
    let exp_s = now_s + 86400 * 30;

    // 1. Self-signed ES384 Server Identity JWT matching real BDS 1.26.66.1 byte-for-byte
    //    (header: {"alg":"ES384","x5u":"..."}, payload: {"cpk":{...},"exp":...,"iat":...})
    g_nn_sig_id_c.clear(); // spki_der
    g_nn_sig_id_d.clear(); // x5u_b64
    if auth::p384_pub_to_spki(g_nn.op_pub, g_nn_sig_id_c) && g_nn_sig_id_c.len > 0 {
        auth::base64_std_encode(g_nn_sig_id_c, true, g_nn_sig_id_d);
    }
    g_nn_sig_id_c.clear(); // jwt_hdr_json
    if g_nn_sig_id_d.len > 0 {
        format(g_nn_sig_id_c, "{\"alg\":\"ES384\",\"x5u\":\"", g_nn_sig_id_d, "\"}");
    } else {
        g_nn_sig_id_c.append("{\"alg\":\"ES384\"}");
    }
    g_nn_sig_id_d.clear(); // jwt_hdr_b64
    auth::base64url_encode(g_nn_sig_id_c, g_nn_sig_id_d);
    g_nn_sig_id_c.clear(); // jwt_pay
    format(
        g_nn_sig_id_c,
        "{\"cpk\":{\"crv\":\"P-384\",\"kty\":\"EC\",\"x\":\"",
        g_nn_sig_id_a,
        "\",\"y\":\"",
        g_nn_sig_id_b,
        "\"},\"exp\":",
        exp_s,
        ",\"iat\":",
        now_s,
        "}",
    );
    g_nn_sig_id_a.clear(); // jwt_pay_b64
    auth::base64url_encode(g_nn_sig_id_c, g_nn_sig_id_a);

    g_nn_sig_id_b.clear(); // jwt_input
    format(g_nn_sig_id_b, g_nn_sig_id_d, ".", g_nn_sig_id_a);
    g_nn_sig_id_c.clear(); // jwt_sig
    if !auth::p384_sign_es384(g_nn.op_priv, g_nn_sig_id_b, g_nn_sig_id_c) { return false; }
    g_nn_sig_id_a.clear(); // jwt_sig_b64
    auth::base64url_encode(g_nn_sig_id_c, g_nn_sig_id_a);

    g_nn_sig_id_token.clear();
    format(g_nn_sig_id_token, g_nn_sig_id_b, ".", g_nn_sig_id_a);

    // 2. Detached JWS over canonical fingerprint JSON (RFC 7515 Appendix F / Mojang §5.2)
    g_nn_sig_id_a.clear(); // fp_json
    format(g_nn_sig_id_a, "{\"fingerprint\":[{\"algorithm\":\"sha-256\",\"digest\":\"", g_nn.dtls_fp_hex, "\"}]}");
    g_nn_sig_id_b.clear(); // jws_hdr_b64
    auth::base64url_encode("{\"alg\":\"ES384\"}", g_nn_sig_id_b);
    g_nn_sig_id_c.clear(); // fp_b64
    auth::base64url_encode(g_nn_sig_id_a, g_nn_sig_id_c);

    g_nn_sig_id_a.clear(); // jws_input
    format(g_nn_sig_id_a, g_nn_sig_id_b, ".", g_nn_sig_id_c);
    g_nn_sig_id_c.clear(); // jws_sig
    if !auth::p384_sign_es384(g_nn.op_priv, g_nn_sig_id_a, g_nn_sig_id_c) { return false; }
    g_nn_sig_id_a.clear(); // jws_sig_b64
    auth::base64url_encode(g_nn_sig_id_c, g_nn_sig_id_a);

    g_nn_sig_id_c.clear(); // fp_jws
    format(g_nn_sig_id_c, g_nn_sig_id_b, "..", g_nn_sig_id_a);

    // 3. Outer RFC 8827 envelope matching real BDS 1.26.66.1: base64({"idp":{"domain":"self","protocol":"default"},"assertion":"{...}"})
    g_nn_sig_id_a.clear(); // assertion_raw
    format(g_nn_sig_id_a, "{\"fingerprints\":\"", g_nn_sig_id_c, "\",\"token\":\"", g_nn_sig_id_token, "\"}");

    g_nn_sig_id_b.clear(); // envelope
    g_nn_sig_id_b.append("{\"assertion\":");
    json::format_string(g_nn_sig_id_b, g_nn_sig_id_a);
    g_nn_sig_id_b.append(",\"idp\":{\"domain\":\"self\",\"protocol\":\"default\"}}");

    auth::base64_std_encode(g_nn_sig_id_b, true, out);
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
        g_nn.conns[i].last_active_ns = 0;
    }
    nn_reset_peers();
    for i in NN_MAX_PEERS {
        g_nn.peers[i].dtls_reset_pending = true;
    }
    let _ = nn_generate_ice_credentials(g_nn.ice_ufrag, g_nn.ice_pwd);
    nn_copy_u8_64(g_nn.advertise_ip, advertise_ip);
    nn_init_identity();
    g_nn.tcp_fd = net::tcp_listen(bind_host, port);
    if g_nn.tcp_fd >= 0 {
        g_nn_sig_log_msg.clear();
        format(g_nn_sig_log_msg, "NetherNet HTTP signaling listening on http://", bind_host, ":", port, "/v1/join");
        logging::info("bedrock", g_nn_sig_log_msg);
    } else {
        g_nn_sig_log_msg.clear();
        format(g_nn_sig_log_msg, "NetherNet HTTP signaling failed to bind TCP ", bind_host, ":", port);
        logging::warn("bedrock", g_nn_sig_log_msg);
    }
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
        g_nn.conns[i].last_active_ns = 0;
    }
    nn_reset_peers();
    for i in NN_MAX_PEERS {
        g_nn.peers[i].dtls_reset_pending = true;
    }
    g_nn.ice_ufrag.clear();
    g_nn.ice_pwd.clear();
    if g_nn.tcp_fd >= 0 {
        net::close(g_nn.tcp_fd);
        g_nn.tcp_fd = -1;
    }
}

fn nn_ensure_nonce() {
    let now_ns = time_ns();
    // BDS refreshes the status nonce every 300s (300_000_000_000 ns).
    if g_nn.nonce.len > 0 && now_ns >= g_nn.nonce_created && now_ns - g_nn.nonce_created < 300000000000 {
        return;
    }
    g_nn_sig_nonce_rnd.clear();
    auth::random_bytes(8, g_nn_sig_nonce_rnd);
    g_nn.nonce.clear();
    let hex = "0123456789abcdef";
    if g_nn_sig_nonce_rnd.len == 8 {
        for b in g_nn_sig_nonce_rnd {
            g_nn.nonce.push(hex[(b >> 4) & 0x0F]);
            g_nn.nonce.push(hex[b & 0x0F]);
        }
    } else {
        var fallback_in: u8[>..] = [];
        format(fallback_in, "lw2666:", now_ns, ":", g_nn.nonce_created);
        g_nn_sig_nonce_rnd.clear();
        auth::sha256_raw(fallback_in, g_nn_sig_nonce_rnd);
        if g_nn_sig_nonce_rnd.len >= 8 {
            for i in 8 {
                let b = g_nn_sig_nonce_rnd[i];
                g_nn.nonce.push(hex[(b >> 4) & 0x0F]);
                g_nn.nonce.push(hex[b & 0x0F]);
            }
        } else {
            g_nn.nonce.append("4c57323636363031");
        }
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
    g_nn_sig_ver_str.clear();
    bedrock_version_string(g_nn_sig_ver_str);
    nn_ensure_nonce();

    out.push('{');
    json::format_key(out, "dataVersion"); json::format_int(out, 7); out.push(',');
    json::format_key(out, "name"); json::format_string(out, s.motd); out.push(',');
    json::format_key(out, "protocol"); json::format_int(out, proto); out.push(',');
    json::format_key(out, "version"); json::format_string(out, g_nn_sig_ver_str); out.push(',');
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

fn nn_is_safe_sdp_host(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 64 { return false; }
    for i in s.len {
        let c = s[i];
        let ok = (c >= '0' && c <= '9')
            || (c >= 'a' && c <= 'z')
            || (c >= 'A' && c <= 'Z')
            || c == '.'
            || c == '-'
            || c == ':';
        if !ok { return false; }
    }
    return true;
}

fn nn_resolve_candidate_ip(http_host: const u8[:], out: u8[>..]&) {
    if g_nn.advertise_ip.len > 0 && nn_is_safe_sdp_host(g_nn.advertise_ip)
        && g_nn.advertise_ip != "0.0.0.0" && g_nn.advertise_ip != "::" {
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
    if prefix.len == 0 || sdp.len == 0 { return false; }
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
            if e > s && (e - s) <= NNSG_MAX_SDP_ATTR_LEN {
                out.append(line[s..e]);
                return true;
            }
        }
        if eol < sdp.len && sdp[eol] == '\r' && eol + 1 < sdp.len && sdp[eol + 1] == '\n' {
            pos = eol + 2;
        } else {
            pos = eol + 1;
        }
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

// Generates fresh per-session RFC 8445 §5.4 ICE credentials via CSPRNG:
// 48 bits (12 hex chars, >= 24 bits) for ice-ufrag and 128 bits (32 hex chars, >= 128 bits) for ice-pwd.
fn nn_generate_ice_credentials(ufrag_out: u8[..16]&, pwd_out: u8[..32]&) -> bool {
    g_nn_sig_ice_rnd.clear();
    auth::random_bytes(22, g_nn_sig_ice_rnd);
    if g_nn_sig_ice_rnd.len != 22 {
        for i in g_nn_sig_ice_rnd.len { g_nn_sig_ice_rnd[i] = 0; }
        g_nn_sig_ice_rnd.clear();
        logging::warn("bedrock", "NetherNet CSPRNG ICE credential generation failed");
        return false;
    }
    ufrag_out.clear();
    pwd_out.clear();
    let hex = "0123456789abcdef";
    for i in 6 {
        let b = g_nn_sig_ice_rnd[i];
        ufrag_out.push(hex[(b >> 4) & 0x0F]);
        ufrag_out.push(hex[b & 0x0F]);
    }
    for i in 16 {
        let b = g_nn_sig_ice_rnd[6 + i];
        pwd_out.push(hex[(b >> 4) & 0x0F]);
        pwd_out.push(hex[b & 0x0F]);
    }
    for i in g_nn_sig_ice_rnd.len { g_nn_sig_ice_rnd[i] = 0; }
    g_nn_sig_ice_rnd.clear();
    return true;
}

// Builds a full-ICE SDP answer with RFC 8827 a=identity for POST /v1/join/{networkId},
// echoing the offer's a=mid and a=sctp-port when present.
fn build_nethernet_sdp_answer_for_offer(
    s:            Server&,
    candidate_ip: const u8[:],
    offer_sdp:    const u8[:],
    out:          u8[>..]&,
) -> bool {
    if s.port <= 0 || s.port > 65535 { return false; }
    g_nn_sig_sdp_ident.clear();
    if !nn_build_identity_attr(g_nn_sig_sdp_ident) { return false; }
    if !nn_generate_ice_credentials(g_nn.ice_ufrag, g_nn.ice_pwd) { return false; }
    g_nn_sig_sdp_cand.clear();
    if candidate_ip.len > 0 && nn_is_safe_sdp_host(candidate_ip) {
        g_nn_sig_sdp_cand.append(candidate_ip);
    } else {
        nn_resolve_candidate_ip("", g_nn_sig_sdp_cand);
    }
    g_nn_sig_sdp_mid.clear();
    if offer_sdp.len == 0 || !nn_parse_sdp_attr(offer_sdp, "a=mid:", g_nn_sig_sdp_mid) || !nn_is_safe_sdp_mid(g_nn_sig_sdp_mid) {
        g_nn_sig_sdp_mid.clear();
        g_nn_sig_sdp_mid.append("0");
    }
    g_nn_sig_sdp_sctp_port.clear();
    if offer_sdp.len == 0 || !nn_parse_sdp_attr(offer_sdp, "a=sctp-port:", g_nn_sig_sdp_sctp_port) || !nn_is_valid_sdp_port(g_nn_sig_sdp_sctp_port) {
        g_nn_sig_sdp_sctp_port.clear();
        g_nn_sig_sdp_sctp_port.append("5000");
    }
    g_nn_sig_sdp_lan_ip.clear();
    let has_lan = net::local_ipv4(g_nn_sig_sdp_lan_ip) && nn_is_safe_sdp_host(g_nn_sig_sdp_lan_ip) && g_nn_sig_sdp_lan_ip != g_nn_sig_sdp_cand;
    g_nn_sig_sdp_primary_ip.clear();
    if g_nn_sig_sdp_cand == "127.0.0.1" && has_lan {
        g_nn_sig_sdp_primary_ip.append(g_nn_sig_sdp_lan_ip);
    } else {
        g_nn_sig_sdp_primary_ip.append(g_nn_sig_sdp_cand);
    }
    var primary_is_ipv6 = false;
    for i in g_nn_sig_sdp_primary_ip.len {
        if g_nn_sig_sdp_primary_ip[i] == ':' {
            primary_is_ipv6 = true;
            break;
        }
    }
    let sdp_addr_type: const u8[:] = if primary_is_ipv6 { "IP6" } else { "IP4" };
    format(
        out,
        "v=0\r\n",
        "o=- 987654321 2 IN ", sdp_addr_type, " ", g_nn_sig_sdp_primary_ip, "\r\n",
        "s=-\r\n",
        "t=0 0\r\n",
        "a=group:BUNDLE ", g_nn_sig_sdp_mid, "\r\n",
        "a=extmap-allow-mixed\r\n",
        "a=msid-semantic: WMS\r\n",
        "a=identity:", g_nn_sig_sdp_ident, "\r\n",
        "m=application ", s.port, " UDP/DTLS/SCTP webrtc-datachannel\r\n",
        "c=IN ", sdp_addr_type, " ", g_nn_sig_sdp_primary_ip, "\r\n",
        "a=ice-ufrag:", g_nn.ice_ufrag, "\r\n",
        "a=ice-pwd:", g_nn.ice_pwd, "\r\n",
        "a=ice-options:trickle\r\n",
        "a=fingerprint:sha-256 ", g_nn.dtls_fp_hex, "\r\n",
        "a=setup:passive\r\n",
        "a=mid:", g_nn_sig_sdp_mid, "\r\n",
        "a=sctp-port:", g_nn_sig_sdp_sctp_port, "\r\n",
        "a=max-message-size:262144\r\n",
        "a=candidate:1 1 udp 2130706431 ", g_nn_sig_sdp_primary_ip, " ", s.port, " typ host generation 0\r\n",
    );
    if has_lan {
        if g_nn_sig_sdp_cand == "127.0.0.1" {
            format(out, "a=candidate:2 1 udp 2130706430 127.0.0.1 ", s.port, " typ host generation 0\r\n");
        } else {
            format(out, "a=candidate:2 1 udp 2130706430 ", g_nn_sig_sdp_lan_ip, " ", s.port, " typ host generation 0\r\n");
        }
    }
    out.append("a=end-of-candidates\r\n");
    return true;
}

// Builds a full-ICE SDP answer with default mid=0 and sctp-port=5000.
fn build_nethernet_sdp_answer(s: Server&, candidate_ip: const u8[:], out: u8[>..]&) -> bool {
    return build_nethernet_sdp_answer_for_offer(s, candidate_ip, "", out);
}
