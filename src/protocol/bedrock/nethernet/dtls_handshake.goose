// Pure-Goose DTLS 1.2 Handshake State Machine & Datagram Dispatch (RFC 6347 + RFC 5246).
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
    body.push(16);
    for i in 16 { body.push(sess.cookie[i]); }
    // RFC 6347 s4.2.2: HelloVerifyRequest always uses message_seq = 0 even on retransmits.
    sess.msg_seq_tx = 0;
    dtls_append_handshake_msg(sess, DTLS_HS_HELLO_VERIFY_REQ, body, false, out);
    sess.msg_seq_tx = 1;
}

fn dtls_reemit_flight4(sess: DtlsSession&, out: u8[>..]&) {
    var off: i64 = 0;
    while off + 12 <= sess.flight4_hs.len {
        let blen, ok_bl = dtls_read_u24be(sess.flight4_hs, off + 1);
        if !ok_bl || off + 12 + blen > sess.flight4_hs.len { break; }
        dtls_append_plain_record(sess, DTLS_CT_HANDSHAKE, sess.flight4_hs[off..off + 12 + blen], out);
        off += 12 + blen;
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
        if cs == 0xC02B { client_has_c02b = true; }
        if cs == 0x00FF { client_reneg = true; }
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
                    if etype == 0x0017 { client_ems = true; }
                    else if etype == 0xFF01 { client_reneg = true; }
                    else if etype == 0x000B { client_ec_pt_fmt = true; }
                    else if etype == 0x000A && elen >= 2 {
                        client_groups_seen = true;
                        let glen, ok_gl = binary::read_u16be(body, off);
                        if ok_gl && 2 + (glen as i64) <= elen {
                            var gpos = off + 2;
                            let gend = gpos + glen;
                            while gpos + 2 <= gend {
                                let grp, ok_g = binary::read_u16be(body, gpos);
                                if ok_g && grp == 0x0018 { client_has_p384 = true; }
                                gpos += 2;
                            }
                        }
                    } else if etype == 0x000D && elen >= 2 {
                        client_sigalgs_seen = true;
                        let slen, ok_sl = binary::read_u16be(body, off);
                        if ok_sl && 2 + (slen as i64) <= elen {
                            var spos = off + 2;
                            let send = spos + slen;
                            while spos + 2 <= send {
                                let sa, ok_sa = binary::read_u16be(body, spos);
                                if ok_sa && sa == 0x0503 { client_has_ecdsa_sha384 = true; }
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
        if mac.len >= 16 {
            for i in 16 { sess.cookie[i] = mac[i]; }
        } else {
            var rb: u8[>..] = [];
            auth::random_bytes(16, rb);
            if rb.len == 16 {
                for i in 16 { sess.cookie[i] = rb[i]; }
            }
        }
        sess.cookie_set = true;
        dtls_send_hello_verify_request(sess, reply_out);
        return true;
    }

    if sess.cookie_set && (cookie_len != 16 || cookie != sess.cookie) {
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
    sh.push(0);    // session_id length = 0
    sh.push(0xC0); // cipher_suite hi
    sh.push(0x2B); // cipher_suite lo
    sh.push(0);    // compression_method = null

    // RFC 5246 s7.4.1.4: only echo extensions that the client offered in ClientHello.
    var exts: u8[>..] = [];
    if client_reneg {
        binary::write_u16be(exts, 0xFF01);
        binary::write_u16be(exts, 1);
        exts.push(0);
    }
    if client_ec_pt_fmt {
        binary::write_u16be(exts, 0x000B);
        binary::write_u16be(exts, 2);
        exts.push(1);
        exts.push(0);
    }
    if sess.use_ems {
        binary::write_u16be(exts, 0x0017);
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
    params.push(3);    // ECCurveType.named_curve
    params.push(0x00); // NamedCurve.secp384r1 hi
    params.push(0x18); // NamedCurve.secp384r1 lo (24)
    params.push(97);   // ECPoint length = 1 + 96
    params.push(0x04); // uncompressed point indicator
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
    ske.push(0x05); // HashAlgorithm.sha384
    ske.push(0x03); // SignatureAlgorithm.ecdsa
    binary::write_u16be(ske, der_sig.len as u16);
    ske.append(der_sig);
    dtls_append_handshake_msg(sess, DTLS_HS_SERVER_KEY_EXCHANGE, ske, true, reply_out);

    // 4. CertificateRequest (RFC 5246 s7.4.4 / WebRTC mutual DTLS against SDP a=fingerprint)
    var creq: u8[>..] = [];
    creq.push(1);    // certificate_types_len = 1
    creq.push(64);   // ecdsa_sign
    binary::write_u16be(creq, 6); // supported_signature_algorithms_len = 6 (3 pairs)
    creq.push(0x05); creq.push(0x03); // ecdsa_secp384r1_sha384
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
    if body.len < 98 || body[0] != 97 || body[1] != 0x04 {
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

fn dtls_handle_client_finished(
    sess:      DtlsSession&,
    msg_seq:   u16,
    body:      const u8[:],
    reply_out: u8[>..]&,
) -> bool {
    // RFC 6347 s4.2.4: If our Server CCS+Finished flight was lost over UDP and the client
    // retransmits ClientFinished after we reached ESTABLISHED, re-emit with fresh monotonically
    // increasing record sequence numbers (falling back to legacy cached bytes if vd was not saved).
    if sess.state == DTLS_STATE_ESTABLISHED && body.len == 12 {
        if sess.server_fin_vd_set {
            // Re-emit CCS on epoch 0 with fresh epoch0_tx_seq
            let saved_epoch = sess.epoch;
            let saved_tx = sess.tx_seq;
            sess.epoch = 0;
            sess.tx_seq = sess.epoch0_tx_seq;
            let ccs: u8[1] = [0x01];
            dtls_append_plain_record(sess, DTLS_CT_CCS, ccs, reply_out);
            sess.epoch0_tx_seq = sess.tx_seq;
            // Re-emit Finished on epoch 1 with fresh tx_seq
            sess.epoch = saved_epoch;
            sess.tx_seq = saved_tx;
            var fin_hs: u8[>..] = [];
            fin_hs.push(DTLS_HS_FINISHED);
            dtls_write_u24be(fin_hs, 12);
            binary::write_u16be(fin_hs, sess.server_fin_msg_seq);
            dtls_write_u24be(fin_hs, 0);
            dtls_write_u24be(fin_hs, 12);
            for i in 12 { fin_hs.push(sess.server_fin_vd[i]); }
            return dtls_encrypt_record(sess, DTLS_CT_HANDSHAKE, fin_hs, reply_out);
        }
        if sess.server_fin_flight.len > 0 {
            for b in sess.server_fin_flight {
                reply_out.push(b);
            }
            return true;
        }
    }
    if sess.state != DTLS_STATE_CCS_RX || !sess.keys_derived || body.len != 12 {
        logging::warn("bedrock", "NetherNet DTLS ClientFinished invalid state or length");
        return false;
    }

    var chash: u8[>..] = [];
    auth::sha256_raw(sess.handshake_transcript, chash);
    if chash.len != 32 { return false; }

    var expected: u8[>..] = [];
    auth::tls12_prf_sha256(sess.master_secret, "client finished", chash, 12, expected);
    if expected.len != 12 || body != expected {
        logging::warn("bedrock", "NetherNet DTLS ClientFinished verify_data mismatch");
        return false;
    }

    dtls_append_transcript(sess, DTLS_HS_FINISHED, msg_seq, body);

    var shash: u8[>..] = [];
    auth::sha256_raw(sess.handshake_transcript, shash);
    if shash.len != 32 { return false; }

    var server_vd: u8[>..] = [];
    auth::tls12_prf_sha256(sess.master_secret, "server finished", shash, 12, server_vd);
    if server_vd.len != 12 { return false; }

    var flight: u8[>..] = [];
    // 1. ChangeCipherSpec (epoch 0)
    let ccs: u8[1] = [0x01];
    dtls_append_plain_record(sess, DTLS_CT_CCS, ccs, flight);
    sess.epoch0_tx_seq = sess.tx_seq;

    // 2. Advance to epoch 1, tx_seq 0, and send AES-128-GCM encrypted Finished
    sess.epoch = 1;
    sess.tx_seq = 0;

    let mseq = sess.msg_seq_tx;
    sess.msg_seq_tx++;
    sess.server_fin_msg_seq = mseq;
    for i in 12 { sess.server_fin_vd[i] = server_vd[i]; }
    sess.server_fin_vd_set = true;

    var fin_hs: u8[>..] = [];
    fin_hs.push(DTLS_HS_FINISHED);
    dtls_write_u24be(fin_hs, 12);
    binary::write_u16be(fin_hs, mseq);
    dtls_write_u24be(fin_hs, 0);
    dtls_write_u24be(fin_hs, 12);
    fin_hs.append(server_vd);

    if !dtls_encrypt_record(sess, DTLS_CT_HANDSHAKE, fin_hs, flight) {
        return false;
    }

    sess.server_fin_flight.clear();
    if flight.len <= 128 {
        for b in flight { sess.server_fin_flight.push(b); }
    }
    reply_out.append(flight);

    sess.state = DTLS_STATE_ESTABLISHED;
    return true;
}

fn dtls_dispatch_handshake_msg(
    sess:      DtlsSession&,
    msg_type:  u8,
    msg_seq:   u16,
    hbody:     const u8[:],
    reply_out: u8[>..]&,
) {
    if msg_type == DTLS_HS_CLIENT_HELLO {
        let _ = dtls_handle_client_hello(sess, msg_seq, hbody, reply_out);
        return;
    }
    // Deduplicate Flight 5 handshake messages (Certificate, ClientKeyExchange, CertificateVerify)
    // by msg_seq so retransmits never double-append to handshake_transcript.
    if msg_seq < 64 {
        let bit: u64 = (1 as u64) << msg_seq;
        if (sess.rx_msg_seq_mask & bit) != 0 {
            return;
        }
        sess.rx_msg_seq_mask |= bit;
    }
    if msg_type == DTLS_HS_CLIENT_KEY_EXCHANGE {
        let _ = dtls_handle_client_key_exchange(sess, msg_seq, hbody);
    } else if msg_type == DTLS_HS_CERTIFICATE || msg_type == DTLS_HS_CERTIFICATE_VERIFY {
        dtls_append_transcript(sess, msg_type, msg_seq, hbody);
    }
}

// --- Public DTLS 1.2 Datagram Processing ---

fn dtls_handle_datagram(
    sess:         DtlsSession&,
    data:         const u8[:],
    reply_out:    u8[>..]&,
    app_data_out: u8[>..]&,
) -> bool {
    reply_out.clear();
    app_data_out.clear();
    if data.len < 13 { return false; }

    var rec_off: i64  = 0;
    var handled: bool = false;
    while rec_off + 13 <= data.len {
        let ct = data[rec_off];
        let ver_maj = data[rec_off + 1];
        let ver_min = data[rec_off + 2];
        if ver_maj != DTLS_VER_MAJOR || (ver_min != DTLS_VER_MINOR && ver_min != 0xFF) {
            return handled;
        }
        let rec_epoch, ok_ep = binary::read_u16be(data, rec_off + 3);
        let rec_seq, ok_sq = dtls_read_u48be(data, rec_off + 5);
        let rec_len_u16, ok_rl = binary::read_u16be(data, rec_off + 11);
        if !ok_ep || !ok_sq || !ok_rl { return handled; }
        let rec_len = rec_len_u16 as i64;
        if rec_off + 13 + rec_len > data.len { return handled; }

        let frag = data[rec_off + 13..rec_off + 13 + rec_len];
        rec_off += 13 + rec_len;
        handled = true;

        if rec_epoch == 0 {
            if ct == DTLS_CT_ALERT {
                if frag.len >= 2 {
                    let level = frag[0];
                    let desc = frag[1];
                    var alog: u8[>..] = [];
                    format(alog, "NetherNet DTLS Alert (epoch 0): level=", level as i32, ", desc=", desc as i32);
                    logging::warn("bedrock", alog);
                    if desc == 0 || level == 2 {
                        sess.close_requested = true;
                    }
                }
            } else if ct == DTLS_CT_CCS {
                if frag.len >= 1 && frag[0] == 0x01 && sess.state == DTLS_STATE_HELLO_SENT && sess.keys_derived {
                    sess.state = DTLS_STATE_CCS_RX;
                    sess.rx_seq = 0;
                }
            } else if ct == DTLS_CT_HANDSHAKE {
                var hoff: i64 = 0;
                while hoff + 12 <= frag.len {
                    let msg_type = frag[hoff];
                    let body_len, ok_bl = dtls_read_u24be(frag, hoff + 1);
                    let msg_seq, ok_ms = binary::read_u16be(frag, hoff + 4);
                    let frag_off, ok_fo = dtls_read_u24be(frag, hoff + 6);
                    let frag_len, ok_fl = dtls_read_u24be(frag, hoff + 9);
                    if !ok_bl || !ok_ms || !ok_fo || !ok_fl { break; }
                    if hoff + 12 + frag_len > frag.len { break; }
                    let hbody = frag[hoff + 12..hoff + 12 + frag_len];
                    hoff += 12 + frag_len;

                    if frag_off != 0 || frag_len != body_len {
                        // Reassemble fragmented DTLS handshake messages (e.g. ClientHello or Client Certificate).
                        if body_len <= 0 || body_len > DTLS_REASM_CAP || frag_off < 0 || frag_len <= 0 || frag_off + frag_len > body_len {
                            continue;
                        }
                        if !sess.reasm_active || sess.reasm_type != msg_type || sess.reasm_seq != msg_seq || sess.reasm_total != body_len {
                            sess.reasm_active = true;
                            sess.reasm_type = msg_type;
                            sess.reasm_seq = msg_seq;
                            sess.reasm_total = body_len;
                            sess.reasm_got = 0;
                            sess.reasm_buf.clear();
                            for _ in body_len { sess.reasm_buf.push(0); }
                        }
                        if frag_off == sess.reasm_got {
                            for fi in frag_len {
                                sess.reasm_buf[frag_off + fi] = hbody[fi];
                            }
                            sess.reasm_got = frag_off + frag_len;
                        }
                        if sess.reasm_got >= sess.reasm_total {
                            var full_hs: u8[>..] = [];
                            for fi in sess.reasm_total { full_hs.push(sess.reasm_buf[fi]); }
                            let rtype = sess.reasm_type;
                            let rseq = sess.reasm_seq;
                            sess.reasm_active = false;
                            sess.reasm_buf.clear();
                            dtls_dispatch_handshake_msg(sess, rtype, rseq, full_hs, reply_out);
                        }
                        continue;
                    }
                    dtls_dispatch_handshake_msg(sess, msg_type, msg_seq, hbody, reply_out);
                }
            }
        } else {
            if rec_epoch != 1 || !sess.keys_derived || sess.state < DTLS_STATE_CCS_RX {
                continue;
            }
            var plain: u8[>..] = [];
            if !dtls_decrypt_record(sess, ct, ver_maj, ver_min, rec_epoch, rec_seq, frag, plain) {
                var dlog: u8[>..] = [];
                format(dlog, "NetherNet DTLS decrypt failed: ct=", ct as i32, ", epoch=", rec_epoch, ", seq=", rec_seq, ", len=", frag.len);
                logging::warn("bedrock", dlog);
                continue;
            }
            sess.rx_seq = rec_seq + 1;
            if ct == DTLS_CT_ALERT {
                if plain.len >= 2 {
                    let level = plain[0];
                    let desc = plain[1];
                    var alog: u8[>..] = [];
                    format(alog, "NetherNet DTLS Alert (epoch ", rec_epoch, "): level=", level as i32, ", desc=", desc as i32);
                    logging::warn("bedrock", alog);
                    if desc == 0 || level == 2 {
                        sess.close_requested = true;
                    }
                }
            } else if ct == DTLS_CT_HANDSHAKE {
                if plain.len >= 12 {
                    let msg_type = plain[0];
                    let body_len, ok_bl = dtls_read_u24be(plain, 1);
                    let msg_seq, ok_ms = binary::read_u16be(plain, 4);
                    let frag_off, ok_fo = dtls_read_u24be(plain, 6);
                    let frag_len, ok_fl = dtls_read_u24be(plain, 9);
                    if ok_bl && ok_ms && ok_fo && ok_fl && frag_off == 0 && frag_len == body_len && 12 + frag_len <= plain.len {
                        if msg_type == DTLS_HS_FINISHED {
                            let _ = dtls_handle_client_finished(sess, msg_seq, plain[12..12 + frag_len], reply_out);
                        }
                    }
                }
            } else if ct == DTLS_CT_APP_DATA {
                app_data_out.append(plain);
            }
        }
    }
    return handled;
}
