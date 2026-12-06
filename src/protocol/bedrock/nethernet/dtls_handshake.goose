// Pure-Goose DTLS 1.2 Handshake Message Handlers (ClientHello, ServerHello Flight, ClientKeyExchange).
namespace bedrock_proto;

import std;
import binary;
import core.auth;
import core.logging;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.signaling;
import protocol.bedrock.nethernet.dtls;

// --- Module-Level Alias-Safe Scratch Buffers ---

var _dtlshs_hvr_buf:         u8[>..] = [];
var _dtlshs_rand_buf:        u8[>..] = [];
var _dtlshs_epriv_buf:       u8[>..] = [];
var _dtlshs_epub_buf:        u8[>..] = [];
var _dtlshs_msg_buf:         u8[>..] = [];
var _dtlshs_exts_buf:        u8[>..] = [];
var _dtlshs_params_buf:      u8[>..] = [];
var _dtlshs_to_sign_buf:     u8[>..] = [];
var _dtlshs_raw_sig_buf:     u8[>..] = [];
var _dtlshs_der_sig_buf:     u8[>..] = [];
var _dtlshs_wlog_buf:        u8[>..] = [];
var g_dtls_cookie_key_ready: bool    = false;
var g_dtls_cookie_key:       u8[32]  = [0; 32];
var _dtlshs_cookie_in:       u8[>..] = [];
var _dtlshs_alert_buf:       u8[>..] = [];
var _dtlshs_pms_buf:         u8[>..] = [];

fn dtls_ensure_cookie_key() -> bool {
    if g_dtls_cookie_key_ready { return true; }
    _dtlshs_rand_buf.clear();
    auth::random_bytes(32, _dtlshs_rand_buf);
    if _dtlshs_rand_buf.len != 32 { return false; }
    for i in 32 { g_dtls_cookie_key[i] = _dtlshs_rand_buf[i]; }
    g_dtls_cookie_key_ready = true;
    return true;
}

fn dtls_compute_cookie(sess: DtlsSession&, crand: const u8[:]) -> bool {
    if !dtls_ensure_cookie_key() { return false; }
    _dtlshs_cookie_in.clear();
    _dtlshs_cookie_in.append(crand);
    if sess.peer_addr_tag.len > 0 {
        _dtlshs_cookie_in.push(0xFF);
        for b in sess.peer_addr_tag { _dtlshs_cookie_in.push(b); }
    }
    _dtlshs_rand_buf.clear();
    auth::hmac_sha256(g_dtls_cookie_key, _dtlshs_cookie_in, _dtlshs_rand_buf);
    if _dtlshs_rand_buf.len < DTLS_COOKIE_LEN { return false; }
    for i in DTLS_COOKIE_LEN { sess.cookie[i] = _dtlshs_rand_buf[i]; }
    sess.cookie_set = true;
    return true;
}

fn dtls_send_fatal_alert(sess: DtlsSession&, desc: u8, out: u8[>..]&) {
    _dtlshs_alert_buf.clear();
    _dtlshs_alert_buf.push(DTLS_ALERT_LEVEL_FATAL);
    _dtlshs_alert_buf.push(desc);
    dtls_append_plain_record(sess, DTLS_CT_ALERT, _dtlshs_alert_buf, out);
}

// --- Handshake Message Handlers ---

fn dtls_send_hello_verify_request(sess: DtlsSession&, out: u8[>..]&) {
    _dtlshs_hvr_buf.clear();
    _dtlshs_hvr_buf.push(DTLS_VER_MAJOR);
    _dtlshs_hvr_buf.push(DTLS_VER_MINOR);
    _dtlshs_hvr_buf.push(DTLS_COOKIE_LEN as u8);
    for i in DTLS_COOKIE_LEN { _dtlshs_hvr_buf.push(sess.cookie[i]); }
    // RFC 6347 s4.2.2: HelloVerifyRequest always uses message_seq = 0 even on retransmits.
    sess.msg_seq_tx = 0;
    dtls_append_handshake_msg(sess, DTLS_HS_HELLO_VERIFY_REQ, _dtlshs_hvr_buf, false, out);
    sess.msg_seq_tx = 1;
}

fn dtls_reemit_flight4(sess: DtlsSession&, out: u8[>..]&) {
    var off: i64 = 0;
    while off + DTLS_HS_HDR_LEN <= sess.flight4_hs.len {
        let blen, ok_bl = dtls_read_u24be(sess.flight4_hs, off + 1);
        if !ok_bl || off + DTLS_HS_HDR_LEN + blen > sess.flight4_hs.len { break; }
        dtls_append_plain_record(sess, DTLS_CT_HANDSHAKE, sess.flight4_hs[off..off + DTLS_HS_HDR_LEN + blen], out);
        off += DTLS_HS_HDR_LEN + blen;
    }
}

fn dtls_same_client_random(sess: DtlsSession&, crand: const u8[:]) -> bool {
    if crand.len != 32 { return false; }
    for i in 32 {
        if sess.client_random[i] != crand[i] { return false; }
    }
    return true;
}

fn dtls_handle_client_hello(
    sess:      DtlsSession&,
    msg_seq:   u16,
    body:      const u8[:],
    reply_out: u8[>..]&,
) -> bool {
    // ClientHello: version(2) + random(32) + sid_len(1) + sid + cookie_len(1) + cookie + cs_len(2) + cs + comp_len(1) + comp [+ exts]
    if body.len < 38 {
        logging::warn("bedrock", "NetherNet DTLS ClientHello too short");
        return false;
    }
    if body[0] != DTLS_VER_MAJOR || (body[1] != DTLS_VER_MINOR && body[1] != DTLS_VER10_MINOR) {
        return false;
    }
    let crand = body[2..34];
    var off: i64 = 34;

    let sid_len = body[off] as i64;
    off += 1 + sid_len;
    if off >= body.len { return false; }

    let cookie_len = body[off] as i64;
    off++;
    if off + cookie_len > body.len { return false; }
    let cookie = body[off..off + cookie_len];
    off += cookie_len;

    if off + 2 > body.len { return false; }
    let cs_len_u16, ok_cs = binary::read_u16be(body, off);
    if !ok_cs || cs_len_u16 < 2 || (cs_len_u16 % 2) != 0 { return false; }
    let cs_start = off + 2;
    let cs_end = cs_start + cs_len_u16;
    if cs_end >= body.len { return false; }

    var client_has_c02b = false;
    var client_reneg = false;
    var cpos = cs_start;
    while cpos + 2 <= cs_end {
        let cs, ok_c = binary::read_u16be(body, cpos);
        if !ok_c { break; }
        if cs == TLS_CS_ECDHE_ECDSA_AES128_GCM_SHA256 { client_has_c02b = true; }
        if cs == TLS_CS_EMPTY_RENEG_INFO_SCSV { client_reneg = true; }
        cpos += 2;
    }
    off = cs_end;

    let comp_len = body[off] as i64;
    if comp_len < 1 || off + 1 + comp_len > body.len { return false; }
    var client_has_null_comp = false;
    for i in comp_len {
        if body[off + 1 + i] == 0 { client_has_null_comp = true; }
    }
    off += 1 + comp_len;

    var client_ems = false;
    var client_ec_pt_fmt = false;
    var client_groups_seen = false;
    var client_has_p384 = false;
    var client_sigalgs_seen = false;
    var client_has_ecdsa_sha384 = false;
    if off + 2 <= body.len {
        let exts_len_u16, ok_ex = binary::read_u16be(body, off);
        if ok_ex {
            off += 2;
            let exts_end = off + exts_len_u16;
            if exts_end <= body.len {
                while off + 4 <= exts_end {
                    let etype, ok_et = binary::read_u16be(body, off);
                    let elen, ok_el = binary::read_u16be(body, off + 2);
                    if !ok_et || !ok_el { break; }
                    off += 4;
                    if off + elen > exts_end { break; }
                    if etype == TLS_EXT_EXTENDED_MASTER_SECRET { client_ems = true; }
                    else if etype == TLS_EXT_RENEGOTIATION_INFO { client_reneg = true; }
                    else if etype == TLS_EXT_EC_POINT_FORMATS { client_ec_pt_fmt = true; }
                    else if etype == TLS_EXT_SUPPORTED_GROUPS && elen >= 2 {
                        client_groups_seen = true;
                        let glen, ok_gl = binary::read_u16be(body, off);
                        if ok_gl && 2 + (glen as i64) <= elen {
                            var gpos = off + 2;
                            let gend = gpos + glen;
                            while gpos + 2 <= gend {
                                let grp, ok_g = binary::read_u16be(body, gpos);
                                if ok_g && grp == TLS_GROUP_SECP384R1 { client_has_p384 = true; }
                                gpos += 2;
                            }
                        }
                    } else if etype == TLS_EXT_SIGNATURE_ALGORITHMS && elen >= 2 {
                        client_sigalgs_seen = true;
                        let slen, ok_sl = binary::read_u16be(body, off);
                        if ok_sl && 2 + (slen as i64) <= elen {
                            var spos = off + 2;
                            let send = spos + slen;
                            while spos + 2 <= send {
                                let sa, ok_sa = binary::read_u16be(body, spos);
                                if ok_sa && sa == TLS_SIGALG_ECDSA_SECP384R1_SHA384 { client_has_ecdsa_sha384 = true; }
                                spos += 2;
                            }
                        }
                    }
                    off += elen;
                }
            }
        }
    }

    nn_init_identity();
    if !g_nn.initialized || g_nn.op_priv.len != 48 || g_nn.cert_der.len == 0 {
        logging::warn("bedrock", "NetherNet DTLS identity not initialized");
        return false;
    }

    // Do not allow spoofed epoch-0 ClientHello to reset an in-flight or active DTLS session.
    if sess.state >= DTLS_STATE_CCS_RX {
        if dtls_same_client_random(sess, crand) && sess.cookie_set && cookie_len == DTLS_COOKIE_LEN && dtls_ct_eq(cookie, sess.cookie) {
            return true;
        }
        return false;
    }
    if sess.state == DTLS_STATE_HELLO_SENT {
        if cookie_len == 0 {
            if dtls_same_client_random(sess, crand) && sess.cookie_set {
                dtls_send_hello_verify_request(sess, reply_out);
                return true;
            }
            return false;
        }
        // RFC 6347 s4.2.4: Retransmitted ClientHello(cookie) with the SAME client_random
        // re-emits cached Flight 4 without regenerating server_random/ecdhe_priv.
        if dtls_same_client_random(sess, crand) && sess.cookie_set && cookie_len == DTLS_COOKIE_LEN && dtls_ct_eq(cookie, sess.cookie) {
            if sess.flight4_hs.len > 0 {
                dtls_reemit_flight4(sess, reply_out);
            }
            return true;
        }
        return false;
    }

    // RFC 6347 s4.2.1: Require HelloVerifyRequest cookie exchange (also reject unissued non-empty cookies).
    if cookie_len == 0 || !sess.cookie_set {
        if !dtls_compute_cookie(sess, crand) {
            logging::warn("bedrock", "NetherNet DTLS cookie generation failed");
            return false;
        }
        dtls_send_hello_verify_request(sess, reply_out);
        return true;
    }

    if cookie_len != DTLS_COOKIE_LEN || !dtls_ct_eq(cookie, sess.cookie) {
        dtls_send_hello_verify_request(sess, reply_out);
        return true;
    }

    if !client_has_c02b || !client_has_null_comp || (client_groups_seen && !client_has_p384) || (client_sigalgs_seen && !client_has_ecdsa_sha384) {
        if !client_has_c02b {
            logging::warn("bedrock", "NetherNet DTLS ClientHello did not offer cipher 0xC02B (ECDHE-ECDSA-AES128-GCM-SHA256)");
        }
        if !client_has_null_comp {
            logging::warn("bedrock", "NetherNet DTLS ClientHello did not offer null compression (0x00)");
        }
        if client_groups_seen && !client_has_p384 {
            logging::warn("bedrock", "NetherNet DTLS ClientHello supported_groups did not include secp384r1 (0x0018)");
        }
        if client_sigalgs_seen && !client_has_ecdsa_sha384 {
            logging::warn("bedrock", "NetherNet DTLS ClientHello signature_algorithms did not include ecdsa_secp384r1_sha384 (0x0503)");
        }
        dtls_send_fatal_alert(sess, DTLS_ALERT_HANDSHAKE_FAILURE, reply_out);
        return false;
    }

    // Verified ClientHello: start transcript fresh with this ClientHello (excluding HVR).
    sess.handshake_transcript.clear();
    sess.transcript_overflow = false;
    sess.flight4_hs.clear();
    sess.server_fin_flight.clear();
    sess.server_fin_vd_set = false;
    sess.client_fin_vd_set = false;
    sess.rx_replay_init = false;
    sess.rx_replay_top = 0;
    sess.rx_replay_mask = 0;
    sess.rx_msg_seq_mask = 0;
    sess.reasm_active = false;
    sess.keys_derived = false;
    sess.epoch = 0;
    sess.msg_seq_tx = if sess.cookie_set { 1 } else { 0 };
    sess.use_ems = client_ems;
    for i in 32 { sess.client_random[i] = crand[i]; }
    dtls_append_transcript(sess, DTLS_HS_CLIENT_HELLO, msg_seq, body);

    _dtlshs_rand_buf.clear();
    auth::random_bytes(32, _dtlshs_rand_buf);
    if _dtlshs_rand_buf.len != 32 { return false; }
    for i in 32 { sess.server_random[i] = _dtlshs_rand_buf[i]; }

    _dtlshs_epriv_buf.clear();
    _dtlshs_epub_buf.clear();
    if !auth::p384_keygen(_dtlshs_epriv_buf, _dtlshs_epub_buf) || _dtlshs_epriv_buf.len != 48 || _dtlshs_epub_buf.len != 96 {
        return false;
    }
    for i in 48 { sess.ecdhe_priv[i] = _dtlshs_epriv_buf[i]; }
    for i in _dtlshs_epriv_buf.len { _dtlshs_epriv_buf[i] = 0; }
    _dtlshs_epriv_buf.clear();
    for i in 96 { sess.ecdhe_pub[i] = _dtlshs_epub_buf[i]; }

    // 1. ServerHello (0xC02B = TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256)
    _dtlshs_msg_buf.clear();
    _dtlshs_msg_buf.push(DTLS_VER_MAJOR);
    _dtlshs_msg_buf.push(DTLS_VER_MINOR);
    for i in 32 { _dtlshs_msg_buf.push(sess.server_random[i]); }
    _dtlshs_msg_buf.push(0); // session_id length = 0
    binary::write_u16be(_dtlshs_msg_buf, TLS_CS_ECDHE_ECDSA_AES128_GCM_SHA256);
    _dtlshs_msg_buf.push(0); // compression_method = null

    // RFC 5246 s7.4.1.4: only echo extensions that the client offered in ClientHello.
    _dtlshs_exts_buf.clear();
    if client_reneg {
        binary::write_u16be(_dtlshs_exts_buf, TLS_EXT_RENEGOTIATION_INFO);
        binary::write_u16be(_dtlshs_exts_buf, 1);
        _dtlshs_exts_buf.push(0);
    }
    if client_ec_pt_fmt {
        binary::write_u16be(_dtlshs_exts_buf, TLS_EXT_EC_POINT_FORMATS);
        binary::write_u16be(_dtlshs_exts_buf, 2);
        _dtlshs_exts_buf.push(1);
        _dtlshs_exts_buf.push(0);
    }
    if sess.use_ems {
        binary::write_u16be(_dtlshs_exts_buf, TLS_EXT_EXTENDED_MASTER_SECRET);
        binary::write_u16be(_dtlshs_exts_buf, 0);
    }
    if _dtlshs_exts_buf.len > 0 {
        binary::write_u16be(_dtlshs_msg_buf, _dtlshs_exts_buf.len as u16);
        _dtlshs_msg_buf.append(_dtlshs_exts_buf);
    }
    dtls_append_handshake_msg(sess, DTLS_HS_SERVER_HELLO, _dtlshs_msg_buf, true, reply_out);

    // 2. Certificate (cached self-signed X.509 v3 P-384 DER matching SDP fingerprint)
    _dtlshs_msg_buf.clear();
    dtls_write_u24be(_dtlshs_msg_buf, 3 + g_nn.cert_der.len);
    dtls_write_u24be(_dtlshs_msg_buf, g_nn.cert_der.len);
    _dtlshs_msg_buf.append(g_nn.cert_der);
    dtls_append_handshake_msg(sess, DTLS_HS_CERTIFICATE, _dtlshs_msg_buf, true, reply_out);

    // 3. ServerKeyExchange (ECDHE secp384r1 + ECDSA-SHA384 DER signature)
    _dtlshs_params_buf.clear();
    _dtlshs_params_buf.push(TLS_EC_CURVE_NAMED);
    binary::write_u16be(_dtlshs_params_buf, TLS_GROUP_SECP384R1);
    _dtlshs_params_buf.push(97); // ECPoint length = 1 + 96
    _dtlshs_params_buf.push(TLS_EC_POINT_UNCOMPRESSED);
    for i in 96 { _dtlshs_params_buf.push(sess.ecdhe_pub[i]); }

    _dtlshs_to_sign_buf.clear();
    for i in 32 { _dtlshs_to_sign_buf.push(sess.client_random[i]); }
    for i in 32 { _dtlshs_to_sign_buf.push(sess.server_random[i]); }
    _dtlshs_to_sign_buf.append(_dtlshs_params_buf);

    _dtlshs_raw_sig_buf.clear();
    if !auth::p384_sign_es384(g_nn.op_priv, _dtlshs_to_sign_buf, _dtlshs_raw_sig_buf) || _dtlshs_raw_sig_buf.len != 96 {
        return false;
    }
    _dtlshs_der_sig_buf.clear();
    if !auth::p384_raw_to_der_sig(_dtlshs_raw_sig_buf, _dtlshs_der_sig_buf) || _dtlshs_der_sig_buf.len == 0 {
        return false;
    }

    _dtlshs_msg_buf.clear();
    _dtlshs_msg_buf.append(_dtlshs_params_buf);
    binary::write_u16be(_dtlshs_msg_buf, TLS_SIGALG_ECDSA_SECP384R1_SHA384);
    binary::write_u16be(_dtlshs_msg_buf, _dtlshs_der_sig_buf.len as u16);
    _dtlshs_msg_buf.append(_dtlshs_der_sig_buf);
    dtls_append_handshake_msg(sess, DTLS_HS_SERVER_KEY_EXCHANGE, _dtlshs_msg_buf, true, reply_out);

    // 4. CertificateRequest (RFC 5246 s7.4.4 / WebRTC mutual DTLS against SDP a=fingerprint)
    _dtlshs_msg_buf.clear();
    _dtlshs_msg_buf.push(1); // certificate_types_len = 1
    _dtlshs_msg_buf.push(TLS_CERT_TYPE_ECDSA_SIGN);
    binary::write_u16be(_dtlshs_msg_buf, 6); // supported_signature_algorithms_len = 6 (3 pairs)
    binary::write_u16be(_dtlshs_msg_buf, TLS_SIGALG_ECDSA_SECP384R1_SHA384);
    _dtlshs_msg_buf.push(0x04); _dtlshs_msg_buf.push(0x03); // ecdsa_secp256r1_sha256
    _dtlshs_msg_buf.push(0x04); _dtlshs_msg_buf.push(0x01); // rsa_pkcs1_sha256
    binary::write_u16be(_dtlshs_msg_buf, 0); // certificate_authorities_len = 0
    dtls_append_handshake_msg(sess, DTLS_HS_CERTIFICATE_REQUEST, _dtlshs_msg_buf, true, reply_out);

    // 5. ServerHelloDone
    _dtlshs_msg_buf.clear();
    dtls_append_handshake_msg(sess, DTLS_HS_SERVER_HELLO_DONE, _dtlshs_msg_buf, true, reply_out);
    if sess.transcript_overflow {
        logging::warn("bedrock", "NetherNet DTLS handshake transcript overflow");
        return false;
    }

    sess.state = DTLS_STATE_HELLO_SENT;
    return true;
}

fn dtls_handle_client_key_exchange(sess: DtlsSession&, msg_seq: u16, body: const u8[:]) -> bool {
    if sess.state != DTLS_STATE_HELLO_SENT {
        logging::warn("bedrock", "NetherNet DTLS ClientKeyExchange received in unexpected state");
        return false;
    }
    if body.len != 98 || body[0] != 97 || body[1] != TLS_EC_POINT_UNCOMPRESSED {
        _dtlshs_wlog_buf.clear();
        format(_dtlshs_wlog_buf, "NetherNet DTLS ClientKeyExchange invalid point (len=", body.len, ")");
        logging::warn("bedrock", _dtlshs_wlog_buf);
        return false;
    }

    dtls_append_transcript(sess, DTLS_HS_CLIENT_KEY_EXCHANGE, msg_seq, body);
    if sess.transcript_overflow {
        logging::warn("bedrock", "NetherNet DTLS handshake transcript overflow");
        return false;
    }

    _dtlshs_pms_buf.clear();
    if !auth::p384_shared_secret(sess.ecdhe_priv, body[1..98], _dtlshs_pms_buf) || _dtlshs_pms_buf.len != 48 {
        for i in _dtlshs_pms_buf.len { _dtlshs_pms_buf[i] = 0; }
        _dtlshs_pms_buf.clear();
        logging::warn("bedrock", "NetherNet DTLS P-384 ECDHE shared secret failed");
        return false;
    }
    let derived = dtls_derive_keys(sess, _dtlshs_pms_buf);
    for i in _dtlshs_pms_buf.len { _dtlshs_pms_buf[i] = 0; }
    _dtlshs_pms_buf.clear();
    if !derived {
        logging::warn("bedrock", "NetherNet DTLS key derivation failed");
        return false;
    }
    sess.keys_derived = true;
    return true;
}
