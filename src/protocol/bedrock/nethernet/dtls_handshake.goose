// Pure-Goose DTLS 1.2 Handshake Message Handlers (ClientHello, ServerHello Flight, ClientKeyExchange).
namespace bedrock_proto;

import std;
import binary;
import core.auth;
import core.logging;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.signaling;
import protocol.bedrock.nethernet.dtls;

// --- Handshake Message Handlers ---

fn dtls_send_hello_verify_request(sess: DtlsSession&, out: u8[>..]&) {
    var body: u8[>..] = [];
    body.push(DTLS_VER_MAJOR);
    body.push(DTLS_VER_MINOR);
    body.push(DTLS_COOKIE_LEN as u8);
    for i in DTLS_COOKIE_LEN { body.push(sess.cookie[i]); }
    // RFC 6347 s4.2.2: HelloVerifyRequest always uses message_seq = 0 even on retransmits.
    sess.msg_seq_tx = 0;
    dtls_append_handshake_msg(sess, DTLS_HS_HELLO_VERIFY_REQ, body, false, out);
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
    if !ok_cs { return false; }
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
    off += 1 + comp_len;
    if off > body.len { return false; }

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

    // RFC 6347 s4.2.1: Send HelloVerifyRequest on initial ClientHello without cookie.
    if cookie_len == 0 {
        var mac: u8[>..] = [];
        auth::hmac_sha256(g_nn.op_priv, crand, mac);
        if mac.len >= DTLS_COOKIE_LEN {
            for i in DTLS_COOKIE_LEN { sess.cookie[i] = mac[i]; }
        } else {
            var rb: u8[>..] = [];
            auth::random_bytes(DTLS_COOKIE_LEN, rb);
            if rb.len == DTLS_COOKIE_LEN {
                for i in DTLS_COOKIE_LEN { sess.cookie[i] = rb[i]; }
            }
        }
        sess.cookie_set = true;
        dtls_send_hello_verify_request(sess, reply_out);
        return true;
    }

    if sess.cookie_set && (cookie_len != DTLS_COOKIE_LEN || cookie != sess.cookie) {
        dtls_send_hello_verify_request(sess, reply_out);
        return true;
    }

    // RFC 6347 s4.2.4: Retransmitted ClientHello(cookie) with the SAME client_random must NOT
    // regenerate server_random/ecdhe_priv or wipe an active session; re-emit cached Flight 4 instead.
    if dtls_same_client_random(sess, crand) {
        if sess.state == DTLS_STATE_HELLO_SENT && sess.flight4_hs.len > 0 {
            dtls_reemit_flight4(sess, reply_out);
            return true;
        }
        if sess.state >= DTLS_STATE_CCS_RX {
            return true;
        }
    }

    if !client_has_c02b {
        logging::warn("bedrock", "NetherNet DTLS ClientHello did not offer cipher 0xC02B (ECDHE-ECDSA-AES128-GCM-SHA256)");
    }
    if client_groups_seen && !client_has_p384 {
        logging::warn("bedrock", "NetherNet DTLS ClientHello supported_groups did not include secp384r1 (0x0018)");
    }
    if client_sigalgs_seen && !client_has_ecdsa_sha384 {
        logging::warn("bedrock", "NetherNet DTLS ClientHello signature_algorithms did not include ecdsa_secp384r1_sha384 (0x0503)");
    }

    // Verified ClientHello: start transcript fresh with this ClientHello (excluding HVR).
    sess.handshake_transcript.clear();
    sess.flight4_hs.clear();
    sess.server_fin_flight.clear();
    sess.server_fin_vd_set = false;
    sess.rx_msg_seq_mask = 0;
    sess.reasm_active = false;
    sess.keys_derived = false;
    sess.epoch = 0;
    sess.msg_seq_tx = if sess.cookie_set { 1 } else { 0 };
    sess.use_ems = client_ems;
    for i in 32 { sess.client_random[i] = crand[i]; }
    dtls_append_transcript(sess, DTLS_HS_CLIENT_HELLO, msg_seq, body);

    var srand: u8[>..] = [];
    auth::random_bytes(32, srand);
    if srand.len != 32 { return false; }
    for i in 32 { sess.server_random[i] = srand[i]; }

    var epriv: u8[>..] = [];
    var epub:  u8[>..] = [];
    if !auth::p384_keygen(epriv, epub) || epriv.len != 48 || epub.len != 96 {
        return false;
    }
    for i in 48 { sess.ecdhe_priv[i] = epriv[i]; }
    for i in 96 { sess.ecdhe_pub[i] = epub[i]; }

    // 1. ServerHello (0xC02B = TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256)
    var sh: u8[>..] = [];
    sh.push(DTLS_VER_MAJOR);
    sh.push(DTLS_VER_MINOR);
    for i in 32 { sh.push(sess.server_random[i]); }
    sh.push(0); // session_id length = 0
    binary::write_u16be(sh, TLS_CS_ECDHE_ECDSA_AES128_GCM_SHA256);
    sh.push(0); // compression_method = null

    // RFC 5246 s7.4.1.4: only echo extensions that the client offered in ClientHello.
    var exts: u8[>..] = [];
    if client_reneg {
        binary::write_u16be(exts, TLS_EXT_RENEGOTIATION_INFO);
        binary::write_u16be(exts, 1);
        exts.push(0);
    }
    if client_ec_pt_fmt {
        binary::write_u16be(exts, TLS_EXT_EC_POINT_FORMATS);
        binary::write_u16be(exts, 2);
        exts.push(1);
        exts.push(0);
    }
    if sess.use_ems {
        binary::write_u16be(exts, TLS_EXT_EXTENDED_MASTER_SECRET);
        binary::write_u16be(exts, 0);
    }
    if exts.len > 0 {
        binary::write_u16be(sh, exts.len as u16);
        sh.append(exts);
    }
    dtls_append_handshake_msg(sess, DTLS_HS_SERVER_HELLO, sh, true, reply_out);

    // 2. Certificate (cached self-signed X.509 v3 P-384 DER matching SDP fingerprint)
    var cert_msg: u8[>..] = [];
    dtls_write_u24be(cert_msg, 3 + g_nn.cert_der.len);
    dtls_write_u24be(cert_msg, g_nn.cert_der.len);
    cert_msg.append(g_nn.cert_der);
    dtls_append_handshake_msg(sess, DTLS_HS_CERTIFICATE, cert_msg, true, reply_out);

    // 3. ServerKeyExchange (ECDHE secp384r1 + ECDSA-SHA384 DER signature)
    var params: u8[>..] = [];
    params.push(TLS_EC_CURVE_NAMED);
    binary::write_u16be(params, TLS_GROUP_SECP384R1);
    params.push(97); // ECPoint length = 1 + 96
    params.push(TLS_EC_POINT_UNCOMPRESSED);
    for i in 96 { params.push(sess.ecdhe_pub[i]); }

    var to_sign: u8[>..] = [];
    for i in 32 { to_sign.push(sess.client_random[i]); }
    for i in 32 { to_sign.push(sess.server_random[i]); }
    to_sign.append(params);

    var raw_sig: u8[>..] = [];
    if !auth::p384_sign_es384(g_nn.op_priv, to_sign, raw_sig) || raw_sig.len != 96 {
        return false;
    }
    var der_sig: u8[>..] = [];
    if !auth::p384_raw_to_der_sig(raw_sig, der_sig) || der_sig.len == 0 {
        return false;
    }

    var ske: u8[>..] = [];
    ske.append(params);
    binary::write_u16be(ske, TLS_SIGALG_ECDSA_SECP384R1_SHA384);
    binary::write_u16be(ske, der_sig.len as u16);
    ske.append(der_sig);
    dtls_append_handshake_msg(sess, DTLS_HS_SERVER_KEY_EXCHANGE, ske, true, reply_out);

    // 4. CertificateRequest (RFC 5246 s7.4.4 / WebRTC mutual DTLS against SDP a=fingerprint)
    var creq: u8[>..] = [];
    creq.push(1); // certificate_types_len = 1
    creq.push(TLS_CERT_TYPE_ECDSA_SIGN);
    binary::write_u16be(creq, 6); // supported_signature_algorithms_len = 6 (3 pairs)
    binary::write_u16be(creq, TLS_SIGALG_ECDSA_SECP384R1_SHA384);
    creq.push(0x04); creq.push(0x03); // ecdsa_secp256r1_sha256
    creq.push(0x04); creq.push(0x01); // rsa_pkcs1_sha256
    binary::write_u16be(creq, 0); // certificate_authorities_len = 0
    dtls_append_handshake_msg(sess, DTLS_HS_CERTIFICATE_REQUEST, creq, true, reply_out);

    // 5. ServerHelloDone
    var empty_body: u8[>..] = [];
    dtls_append_handshake_msg(sess, DTLS_HS_SERVER_HELLO_DONE, empty_body, true, reply_out);

    sess.state = DTLS_STATE_HELLO_SENT;
    return true;
}

fn dtls_handle_client_key_exchange(sess: DtlsSession&, msg_seq: u16, body: const u8[:]) -> bool {
    if sess.state != DTLS_STATE_HELLO_SENT {
        logging::warn("bedrock", "NetherNet DTLS ClientKeyExchange received in unexpected state");
        return false;
    }
    if body.len < 98 || body[0] != 97 || body[1] != TLS_EC_POINT_UNCOMPRESSED {
        var wlog: u8[>..] = [];
        format(wlog, "NetherNet DTLS ClientKeyExchange invalid point (len=", body.len, ")");
        logging::warn("bedrock", wlog);
        return false;
    }

    dtls_append_transcript(sess, DTLS_HS_CLIENT_KEY_EXCHANGE, msg_seq, body);

    var pms: u8[>..] = [];
    if !auth::p384_shared_secret(sess.ecdhe_priv, body[1..98], pms) || pms.len != 48 {
        logging::warn("bedrock", "NetherNet DTLS P-384 ECDHE shared secret failed");
        return false;
    }
    if !dtls_derive_keys(sess, pms) {
        logging::warn("bedrock", "NetherNet DTLS key derivation failed");
        return false;
    }
    sess.keys_derived = true;
    return true;
}
