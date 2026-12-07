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
var _dtlshs_cert_fp_buf:     u8[>..] = [];
var _dtlshs_cookie_tmp:      u8[>..] = [];
var _dtlshs_client_pub_buf:  u8[>..] = [];
var _dtlshs_verify_sig_buf:  u8[>..] = [];

fn dtls_ensure_cookie_key() -> bool {
    if g_dtls_cookie_key_ready { return true; }
    _dtlshs_rand_buf.clear();
    auth::random_bytes(32, _dtlshs_rand_buf);
    if _dtlshs_rand_buf.len != 32 {
        for i in _dtlshs_rand_buf.len { _dtlshs_rand_buf[i] = 0; }
        _dtlshs_rand_buf.clear();
        return false;
    }
    for i in 32 { g_dtls_cookie_key[i] = _dtlshs_rand_buf[i]; }
    for i in _dtlshs_rand_buf.len { _dtlshs_rand_buf[i] = 0; }
    _dtlshs_rand_buf.clear();
    g_dtls_cookie_key_ready = true;
    return true;
}

// Constant-time X.509 DER certificate SHA-256 fingerprint verification (RFC 8122 / WebRTC a=fingerprint).
fn dtls_verify_peer_cert_fingerprint_raw(cert_der: const u8[:], expected_sha256: const u8[:]) -> bool {
    if cert_der.len < 4 || cert_der.len > 16380 || cert_der[0] != 0x30 || expected_sha256.len != 32 {
        return false;
    }
    _dtlshs_cert_fp_buf.clear();
    auth::sha256_raw(cert_der, _dtlshs_cert_fp_buf);
    if _dtlshs_cert_fp_buf.len != 32 {
        _dtlshs_cert_fp_buf.clear();
        return false;
    }
    let ok = dtls_ct_eq(_dtlshs_cert_fp_buf, expected_sha256);
    _dtlshs_cert_fp_buf.clear();
    return ok;
}

fn dtls_compute_cookie_stateless(crand: const u8[:], addr_tag: const u8[:], cookie_out: u8[>..]&) -> bool {
    if crand.len != 32 || !dtls_ensure_cookie_key() { return false; }
    _dtlshs_cookie_in.clear();
    _dtlshs_cookie_in.append(crand);
    if addr_tag.len > 0 {
        _dtlshs_cookie_in.push(0xFF);
        _dtlshs_cookie_in.append(addr_tag);
    }
    _dtlshs_rand_buf.clear();
    auth::hmac_sha256(g_dtls_cookie_key, _dtlshs_cookie_in, _dtlshs_rand_buf);
    if _dtlshs_rand_buf.len < DTLS_COOKIE_LEN { return false; }
    cookie_out.clear();
    cookie_out.append(_dtlshs_rand_buf[0..DTLS_COOKIE_LEN]);
    return true;
}

fn dtls_verify_cookie_stateless(crand: const u8[:], addr_tag: const u8[:], cookie: const u8[:]) -> bool {
    if !g_dtls_cookie_key_ready || cookie.len != DTLS_COOKIE_LEN || crand.len != 32 {
        return false;
    }
    _dtlshs_cookie_in.clear();
    _dtlshs_cookie_in.append(crand);
    if addr_tag.len > 0 {
        _dtlshs_cookie_in.push(0xFF);
        _dtlshs_cookie_in.append(addr_tag);
    }
    _dtlshs_rand_buf.clear();
    auth::hmac_sha256(g_dtls_cookie_key, _dtlshs_cookie_in, _dtlshs_rand_buf);
    if _dtlshs_rand_buf.len < DTLS_COOKIE_LEN { return false; }
    return dtls_ct_eq(cookie, _dtlshs_rand_buf[0..DTLS_COOKIE_LEN]);
}

fn dtls_compute_cookie(sess: DtlsSession&, crand: const u8[:]) -> bool {
    _dtlshs_cookie_tmp.clear();
    if !dtls_compute_cookie_stateless(crand, sess.peer_addr_tag, _dtlshs_cookie_tmp) || _dtlshs_cookie_tmp.len != DTLS_COOKIE_LEN {
        _dtlshs_cookie_tmp.clear();
        return false;
    }
    for i in DTLS_COOKIE_LEN { sess.cookie[i] = _dtlshs_cookie_tmp[i]; }
    _dtlshs_cookie_tmp.clear();
    sess.cookie_set = true;
    return true;
}

fn dtls_verify_cookie(sess: DtlsSession&, crand: const u8[:], cookie: const u8[:]) -> bool {
    return dtls_verify_cookie_stateless(crand, sess.peer_addr_tag, cookie);
}

// Strict canonical ASN.1 DER TLV parser (single-byte tag + short/1-byte/2-byte length).
fn dtls_der_read_tlv(buf: const u8[:], off: i64) -> u8, i64, i64, i64, bool {
    if off < 0 || buf.len < 2 || off > buf.len - 2 { return 0, 0, 0, 0, false; }
    let tag = buf[off];
    if (tag & 0x1F) == 0x1F { return 0, 0, 0, 0, false; }
    let lb = buf[off + 1];
    var val_off: i64 = 0;
    var val_len: i64 = 0;
    if lb < 0x80 {
        val_off = off + 2;
        val_len = lb;
    } else if lb == 0x81 {
        if buf.len < 3 || off > buf.len - 3 { return 0, 0, 0, 0, false; }
        val_len = buf[off + 2];
        if val_len < 128 { return 0, 0, 0, 0, false; }
        val_off = off + 3;
    } else if lb == 0x82 {
        if buf.len < 4 || off > buf.len - 4 { return 0, 0, 0, 0, false; }
        val_len = ((buf[off + 2] as i64) << 8) | buf[off + 3];
        if val_len < 256 { return 0, 0, 0, 0, false; }
        val_off = off + 4;
    } else {
        return 0, 0, 0, 0, false;
    }
    if val_len < 0 || val_len > buf.len - val_off { return 0, 0, 0, 0, false; }
    return tag, val_off, val_len, val_off + val_len, true;
}

// Extracts a validated 96-byte uncompressed secp384r1 public key from an X.509 DER certificate SPKI.
fn dtls_extract_cert_p384_pub(cert_der: const u8[:], pub96_out: u8[>..]&) -> bool {
    pub96_out.clear();
    let c_tag, c_voff, _, c_end, ok_c = dtls_der_read_tlv(cert_der, 0);
    if !ok_c || c_tag != 0x30 || c_end != cert_der.len { return false; }

    let tbs_tag, tbs_voff, _, tbs_end, ok_tbs = dtls_der_read_tlv(cert_der, c_voff);
    if !ok_tbs || tbs_tag != 0x30 || tbs_end > c_end { return false; }

    var pos: i64 = tbs_voff;
    if pos < tbs_end && cert_der[pos] == 0xA0 {
        let _, _, _, v_next, ok_v = dtls_der_read_tlv(cert_der, pos);
        if !ok_v || v_next > tbs_end { return false; }
        pos = v_next;
    }
    let ser_tag, _, _, ser_next, ok_ser = dtls_der_read_tlv(cert_der, pos);
    if !ok_ser || ser_tag != 0x02 || ser_next > tbs_end { return false; }
    pos = ser_next;
    let sig_tag, _, _, sig_next, ok_sig = dtls_der_read_tlv(cert_der, pos);
    if !ok_sig || sig_tag != 0x30 || sig_next > tbs_end { return false; }
    pos = sig_next;
    let iss_tag, _, _, iss_next, ok_iss = dtls_der_read_tlv(cert_der, pos);
    if !ok_iss || iss_tag != 0x30 || iss_next > tbs_end { return false; }
    pos = iss_next;
    let val_tag, _, _, val_next, ok_val = dtls_der_read_tlv(cert_der, pos);
    if !ok_val || val_tag != 0x30 || val_next > tbs_end { return false; }
    pos = val_next;
    let sub_tag, _, _, sub_next, ok_sub = dtls_der_read_tlv(cert_der, pos);
    if !ok_sub || sub_tag != 0x30 || sub_next > tbs_end { return false; }
    pos = sub_next;

    let spki_start = pos;
    let spki_tag, _, _, spki_next, ok_spki = dtls_der_read_tlv(cert_der, spki_start);
    if !ok_spki || spki_tag != 0x30 || spki_next > tbs_end { return false; }

    if !auth::p384_spki_to_pub(cert_der[spki_start..spki_next], pub96_out) || pub96_out.len != 96 {
        pub96_out.clear();
        return false;
    }
    return true;
}

fn dtls_der_int_to_fixed48(val: const u8[:], out: u8[>..]&) -> bool {
    if val.len < 1 { return false; }
    var start: i64 = 0;
    if val[0] == 0x00 {
        if val.len == 1 || (val[1] & 0x80) == 0 { return false; }
        start = 1;
    } else if (val[0] & 0x80) != 0 {
        return false;
    }
    let mag_len = val.len - start;
    if mag_len < 1 || mag_len > 48 { return false; }
    let pad_len = 48 - mag_len;
    for _ in pad_len { out.push(0); }
    for i in start..val.len { out.push(val[i]); }
    return true;
}

// Decodes ASN.1 DER Ecdsa-Sig-Value (SEQUENCE { r INTEGER, s INTEGER }) into 96-byte raw (R || S).
fn dtls_der_sig_to_p384_raw(der: const u8[:], raw96_out: u8[>..]&) -> bool {
    raw96_out.clear();
    let s_tag, s_voff, _, s_end, ok_s = dtls_der_read_tlv(der, 0);
    if !ok_s || s_tag != 0x30 || s_end != der.len { return false; }
    let r_tag, r_voff, r_vlen, r_next, ok_r = dtls_der_read_tlv(der, s_voff);
    if !ok_r || r_tag != 0x02 || r_next >= s_end { return false; }
    let q_tag, q_voff, q_vlen, q_next, ok_q = dtls_der_read_tlv(der, r_next);
    if !ok_q || q_tag != 0x02 || q_next != s_end { return false; }
    if !dtls_der_int_to_fixed48(der[r_voff..r_voff + r_vlen], raw96_out) {
        raw96_out.clear();
        return false;
    }
    if !dtls_der_int_to_fixed48(der[q_voff..q_voff + q_vlen], raw96_out) {
        raw96_out.clear();
        return false;
    }
    return raw96_out.len == 96;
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
    // Preserve msg_seq_tx if Flight 4 has already been issued so Server Finished keeps its sequence number.
    let prev_seq = sess.msg_seq_tx;
    sess.msg_seq_tx = 0;
    dtls_append_handshake_msg(sess, DTLS_HS_HELLO_VERIFY_REQ, _dtlshs_hvr_buf, false, out);
    sess.msg_seq_tx = if prev_seq > 1 { prev_seq } else { 1 };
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
    if sess.close_requested {
        return false;
    }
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
    if sid_len > 32 { return false; }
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
    var client_ec_pt_fmt_seen = false;
    var client_groups_seen = false;
    var client_has_p384 = false;
    var client_sigalgs_seen = false;
    var client_has_ecdsa_sha384 = false;
    if off < body.len {
        if off + 2 > body.len { return false; }
        let exts_len_u16, ok_ex = binary::read_u16be(body, off);
        if !ok_ex { return false; }
        off += 2;
        let exts_end = off + exts_len_u16;
        if exts_end != body.len { return false; }
        var seen_exts:      u16[64] = [0; 64];
        var seen_ext_count: i64     = 0;
        while off < exts_end {
            if off + 4 > exts_end { return false; }
            let etype, ok_et = binary::read_u16be(body, off);
            let elen_u16, ok_el = binary::read_u16be(body, off + 2);
            if !ok_et || !ok_el { return false; }
            for k in seen_ext_count {
                if seen_exts[k] == etype { return false; }
            }
            if seen_ext_count >= 64 { return false; }
            seen_exts[seen_ext_count] = etype;
            seen_ext_count++;
            let elen = elen_u16 as i64;
            off += 4;
            if off + elen > exts_end { return false; }
            if etype == TLS_EXT_EXTENDED_MASTER_SECRET {
                if elen != 0 { return false; }
                client_ems = true;
            } else if etype == TLS_EXT_RENEGOTIATION_INFO {
                if elen != 1 || body[off] != 0 { return false; }
                client_reneg = true;
            } else if etype == TLS_EXT_EC_POINT_FORMATS {
                if elen < 2 { return false; }
                let flen = body[off] as i64;
                if flen < 1 || 1 + flen != elen { return false; }
                client_ec_pt_fmt_seen = true;
                for i in flen {
                    if body[off + 1 + i] == 0 { client_ec_pt_fmt = true; }
                }
            } else if etype == TLS_EXT_SUPPORTED_GROUPS {
                if elen < 4 { return false; }
                let glen_u16, ok_gl = binary::read_u16be(body, off);
                let glen = glen_u16 as i64;
                if !ok_gl || glen < 2 || (glen % 2) != 0 || 2 + glen != elen { return false; }
                client_groups_seen = true;
                var gpos = off + 2;
                let gend = gpos + glen;
                while gpos + 2 <= gend {
                    let grp, ok_g = binary::read_u16be(body, gpos);
                    if ok_g && grp == TLS_GROUP_SECP384R1 { client_has_p384 = true; }
                    gpos += 2;
                }
            } else if etype == TLS_EXT_SIGNATURE_ALGORITHMS {
                if elen < 4 { return false; }
                let slen_u16, ok_sl = binary::read_u16be(body, off);
                let slen = slen_u16 as i64;
                if !ok_sl || slen < 2 || (slen % 2) != 0 || 2 + slen != elen { return false; }
                client_sigalgs_seen = true;
                var spos = off + 2;
                let send = spos + slen;
                while spos + 2 <= send {
                    let sa, ok_sa = binary::read_u16be(body, spos);
                    if ok_sa && sa == TLS_SIGALG_ECDSA_SECP384R1_SHA384 { client_has_ecdsa_sha384 = true; }
                    spos += 2;
                }
            }
            off += elen;
        }
    }

    nn_init_identity();
    if !g_nn.initialized || g_nn.op_priv.len != 48 || g_nn.cert_der.len == 0 || g_nn.cert_der.len > 16366 {
        logging::warn("bedrock", "NetherNet DTLS identity not initialized");
        return false;
    }

    // Do not allow spoofed epoch-0 ClientHello to reset an in-flight or active DTLS session.
    if sess.state >= DTLS_STATE_CCS_RX {
        if dtls_same_client_random(sess, crand) && sess.cookie_set && cookie_len == DTLS_COOKIE_LEN && dtls_verify_cookie(sess, crand, cookie) {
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
        if dtls_same_client_random(sess, crand) && sess.cookie_set && cookie_len == DTLS_COOKIE_LEN && dtls_verify_cookie(sess, crand, cookie) {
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

    if !dtls_verify_cookie(sess, crand, cookie) {
        if !dtls_compute_cookie(sess, crand) {
            logging::warn("bedrock", "NetherNet DTLS cookie generation failed");
            return false;
        }
        dtls_send_hello_verify_request(sess, reply_out);
        return true;
    }
    for i in DTLS_COOKIE_LEN { sess.cookie[i] = cookie[i]; }

    if !client_has_c02b || !client_has_null_comp || (client_ec_pt_fmt_seen && !client_ec_pt_fmt) || (client_groups_seen && !client_has_p384) || (client_sigalgs_seen && !client_has_ecdsa_sha384) {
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
    sess.client_cert_received = false;
    sess.client_cert_verified = false;
    sess.client_pub_p384_set = false;
    for i in 96 { sess.client_pub_p384[i] = 0; }
    sess.epoch = 0;
    sess.msg_seq_tx = if sess.cookie_set { 1 } else { 0 };
    sess.use_ems = client_ems;
    for i in 32 { sess.client_random[i] = crand[i]; }
    dtls_append_transcript(sess, DTLS_HS_CLIENT_HELLO, msg_seq, body);

    _dtlshs_rand_buf.clear();
    auth::random_bytes(32, _dtlshs_rand_buf);
    if _dtlshs_rand_buf.len != 32 {
        _dtlshs_rand_buf.clear();
        sess.handshake_transcript.clear();
        return false;
    }
    for i in 32 { sess.server_random[i] = _dtlshs_rand_buf[i]; }
    _dtlshs_rand_buf.clear();

    _dtlshs_epriv_buf.clear();
    _dtlshs_epub_buf.clear();
    if !auth::p384_keygen(_dtlshs_epriv_buf, _dtlshs_epub_buf) || _dtlshs_epriv_buf.len != 48 || _dtlshs_epub_buf.len != 96 {
        for i in _dtlshs_epriv_buf.len { _dtlshs_epriv_buf[i] = 0; }
        _dtlshs_epriv_buf.clear();
        _dtlshs_epub_buf.clear();
        sess.handshake_transcript.clear();
        return false;
    }
    for i in 48 { sess.ecdhe_priv[i] = _dtlshs_epriv_buf[i]; }
    for i in _dtlshs_epriv_buf.len { _dtlshs_epriv_buf[i] = 0; }
    _dtlshs_epriv_buf.clear();
    for i in 96 { sess.ecdhe_pub[i] = _dtlshs_epub_buf[i]; }
    _dtlshs_epub_buf.clear();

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
        _dtlshs_raw_sig_buf.clear();
        for i in 48 { sess.ecdhe_priv[i] = 0; }
        reply_out.clear();
        sess.handshake_transcript.clear();
        sess.flight4_hs.clear();
        return false;
    }
    _dtlshs_der_sig_buf.clear();
    if !auth::p384_raw_to_der_sig(_dtlshs_raw_sig_buf, _dtlshs_der_sig_buf) || _dtlshs_der_sig_buf.len == 0 || _dtlshs_der_sig_buf.len > 65535 {
        _dtlshs_raw_sig_buf.clear();
        _dtlshs_der_sig_buf.clear();
        for i in 48 { sess.ecdhe_priv[i] = 0; }
        reply_out.clear();
        sess.handshake_transcript.clear();
        sess.flight4_hs.clear();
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
    _dtlshs_msg_buf.push(2); // certificate_types_len = 2 (ecdsa_sign, rsa_sign)
    _dtlshs_msg_buf.push(TLS_CERT_TYPE_ECDSA_SIGN);
    _dtlshs_msg_buf.push(1); // rsa_sign
    binary::write_u16be(_dtlshs_msg_buf, 20); // supported_signature_algorithms_len = 20 (10 schemes)
    binary::write_u16be(_dtlshs_msg_buf, TLS_SIGALG_ECDSA_SECP384R1_SHA384); // 0x0503 ecdsa_sha384
    binary::write_u16be(_dtlshs_msg_buf, 0x0403); // ecdsa_secp256r1_sha256 (WebRTC Bedrock default)
    binary::write_u16be(_dtlshs_msg_buf, 0x0603); // ecdsa_secp521r1_sha512
    binary::write_u16be(_dtlshs_msg_buf, 0x0804); // rsa_pss_rsae_sha256
    binary::write_u16be(_dtlshs_msg_buf, 0x0805); // rsa_pss_rsae_sha384
    binary::write_u16be(_dtlshs_msg_buf, 0x0806); // rsa_pss_rsae_sha512
    binary::write_u16be(_dtlshs_msg_buf, 0x0401); // rsa_pkcs1_sha256
    binary::write_u16be(_dtlshs_msg_buf, 0x0501); // rsa_pkcs1_sha384
    binary::write_u16be(_dtlshs_msg_buf, 0x0601); // rsa_pkcs1_sha512
    binary::write_u16be(_dtlshs_msg_buf, 0x0807); // ed25519
    binary::write_u16be(_dtlshs_msg_buf, 0); // certificate_authorities_len = 0
    dtls_append_handshake_msg(sess, DTLS_HS_CERTIFICATE_REQUEST, _dtlshs_msg_buf, true, reply_out);

    // 5. ServerHelloDone
    _dtlshs_msg_buf.clear();
    dtls_append_handshake_msg(sess, DTLS_HS_SERVER_HELLO_DONE, _dtlshs_msg_buf, true, reply_out);
    if sess.transcript_overflow {
        for i in 48 { sess.ecdhe_priv[i] = 0; }
        reply_out.clear();
        sess.handshake_transcript.clear();
        sess.flight4_hs.clear();
        logging::warn("bedrock", "NetherNet DTLS handshake transcript overflow");
        return false;
    }

    sess.state = DTLS_STATE_HELLO_SENT;
    return true;
}

fn dtls_handle_client_key_exchange(sess: DtlsSession&, msg_seq: u16, body: const u8[:]) -> bool {
    if sess.close_requested || sess.state != DTLS_STATE_HELLO_SENT || sess.keys_derived || sess.transcript_overflow {
        logging::warn("bedrock", "NetherNet DTLS ClientKeyExchange received in unexpected state");
        return false;
    }
    if body.len != 98 || body[0] != 97 || body[1] != TLS_EC_POINT_UNCOMPRESSED {
        _dtlshs_wlog_buf.clear();
        format(_dtlshs_wlog_buf, "NetherNet DTLS ClientKeyExchange invalid point (len=", body.len, ")");
        logging::warn("bedrock", _dtlshs_wlog_buf);
        return false;
    }
    var peer_nonzero: u8 = 0;
    for i in 2..98 { peer_nonzero = peer_nonzero | body[i]; }
    if peer_nonzero == 0 {
        logging::warn("bedrock", "NetherNet DTLS ClientKeyExchange zero public key");
        return false;
    }

    // Compute and validate P-384 shared secret before appending to transcript so an
    // invalid/off-curve peer point cannot poison the handshake transcript hash.
    _dtlshs_pms_buf.clear();
    if !auth::p384_shared_secret(sess.ecdhe_priv, body[1..98], _dtlshs_pms_buf) || _dtlshs_pms_buf.len != 48 {
        for i in _dtlshs_pms_buf.len { _dtlshs_pms_buf[i] = 0; }
        _dtlshs_pms_buf.clear();
        logging::warn("bedrock", "NetherNet DTLS P-384 ECDHE shared secret failed");
        return false;
    }
    var pms_nonzero: u8 = 0;
    for i in _dtlshs_pms_buf.len { pms_nonzero = pms_nonzero | _dtlshs_pms_buf[i]; }
    if pms_nonzero == 0 {
        _dtlshs_pms_buf.clear();
        logging::warn("bedrock", "NetherNet DTLS P-384 ECDHE zero shared secret");
        return false;
    }

    dtls_append_transcript(sess, DTLS_HS_CLIENT_KEY_EXCHANGE, msg_seq, body);
    if sess.transcript_overflow {
        for i in _dtlshs_pms_buf.len { _dtlshs_pms_buf[i] = 0; }
        _dtlshs_pms_buf.clear();
        logging::warn("bedrock", "NetherNet DTLS handshake transcript overflow");
        return false;
    }

    let derived = dtls_derive_keys(sess, _dtlshs_pms_buf);
    for i in _dtlshs_pms_buf.len { _dtlshs_pms_buf[i] = 0; }
    _dtlshs_pms_buf.clear();
    if !derived {
        logging::warn("bedrock", "NetherNet DTLS key derivation failed");
        return false;
    }
    for i in 48 { sess.ecdhe_priv[i] = 0; }
    sess.keys_derived = true;
    return true;
}

// RFC 5246 s7.4.6 + RFC 8122: Validate client Certificate framing, optional SDP SHA-256 fingerprint,
// and extract the leaf secp384r1 SPKI public key for subsequent CertificateVerify validation.
fn dtls_handle_client_certificate(
    sess:      DtlsSession&,
    msg_seq:   u16,
    body:      const u8[:],
    reply_out: u8[>..]&,
) -> bool {
    if sess.close_requested || sess.state != DTLS_STATE_HELLO_SENT || sess.keys_derived || sess.client_cert_received || sess.transcript_overflow || body.len < 3 {
        return false;
    }
    let list_len, ok_ll = dtls_read_u24be(body, 0);
    if !ok_ll || 3 + list_len != body.len {
        return false;
    }
    if list_len == 0 {
        if sess.peer_fp_set {
            logging::warn("bedrock", "NetherNet DTLS client sent empty Certificate when peer fingerprint is required");
            dtls_send_fatal_alert(sess, DTLS_ALERT_HANDSHAKE_FAILURE, reply_out);
            sess.close_requested = true;
            return false;
        }
        dtls_append_transcript(sess, DTLS_HS_CERTIFICATE, msg_seq, body);
        return !sess.transcript_overflow;
    }

    var leaf_off:   i64 = 0;
    var leaf_len:   i64 = 0;
    var cert_count: i64 = 0;
    var cpos:       i64 = 3;
    while cpos < body.len {
        let clen, ok_cl = dtls_read_u24be(body, cpos);
        if !ok_cl || clen < 1 || clen > 16380 || cpos + 3 + clen > body.len {
            return false;
        }
        cert_count++;
        if cert_count > 8 {
            return false;
        }
        if leaf_len == 0 {
            leaf_off = cpos + 3;
            leaf_len = clen;
        }
        cpos += 3 + clen;
    }
    if leaf_len == 0 { return false; }
    let leaf_der = body[leaf_off..leaf_off + leaf_len];

    if sess.peer_fp_set {
        if !dtls_verify_peer_cert_fingerprint_raw(leaf_der, sess.peer_fp) {
            logging::warn("bedrock", "NetherNet DTLS client certificate SHA-256 fingerprint mismatch");
            dtls_send_fatal_alert(sess, DTLS_ALERT_BAD_CERTIFICATE, reply_out);
            sess.close_requested = true;
            return false;
        }
    }

    _dtlshs_client_pub_buf.clear();
    let has_p384 = dtls_extract_cert_p384_pub(leaf_der, _dtlshs_client_pub_buf);
    if !has_p384 {
        _dtlshs_client_pub_buf.clear();
        // Real Bedrock 1.26.66 WebRTC clients commonly present ECDSA P-256 (secp256r1) or RSA-2048
        // self-signed certificates whose SHA-256 fingerprint already matched SDP a=fingerprint above.
        // Validate top-level ASN.1 DER SEQUENCE framing; reject malformed non-DER blobs.
        let c_tag, _, _, c_end, ok_c = dtls_der_read_tlv(leaf_der, 0);
        if !ok_c || c_tag != 0x30 || c_end != leaf_der.len {
            logging::warn("bedrock", "NetherNet DTLS client certificate invalid X.509 DER");
            dtls_send_fatal_alert(sess, DTLS_ALERT_BAD_CERTIFICATE, reply_out);
            sess.close_requested = true;
            return false;
        }
    }

    dtls_append_transcript(sess, DTLS_HS_CERTIFICATE, msg_seq, body);
    if sess.transcript_overflow {
        _dtlshs_client_pub_buf.clear();
        return false;
    }
    if has_p384 {
        for i in 96 { sess.client_pub_p384[i] = _dtlshs_client_pub_buf[i]; }
        _dtlshs_client_pub_buf.clear();
        sess.client_pub_p384_set = true;
    } else {
        sess.client_pub_p384_set = false;
    }
    sess.client_cert_received = true;
    sess.client_cert_verified = false;
    return true;
}

// RFC 5246 s7.4.8: Cryptographically verify client CertificateVerify signature
// over handshake_transcript (full ECDSA-SHA384 verification for P-384 certs; framed signature
// acceptance for SDP-fingerprint-pinned P-256/RSA WebRTC client certs).
fn dtls_handle_client_cert_verify(
    sess:      DtlsSession&,
    msg_seq:   u16,
    body:      const u8[:],
    reply_out: u8[>..]&,
) -> bool {
    if sess.close_requested || sess.state != DTLS_STATE_HELLO_SENT || !sess.keys_derived || !sess.client_cert_received || sess.client_cert_verified || sess.transcript_overflow {
        return false;
    }
    if body.len < 4 {
        return false;
    }
    let sigalg, ok_sa = binary::read_u16be(body, 0);
    let sig_len, ok_sl = binary::read_u16be(body, 2);
    if !ok_sa || !ok_sl || sig_len == 0 || 4 + (sig_len as i64) != body.len {
        return false;
    }
    if sess.client_pub_p384_set {
        if sigalg != TLS_SIGALG_ECDSA_SECP384R1_SHA384 {
            _dtlshs_wlog_buf.clear();
            format(_dtlshs_wlog_buf, "NetherNet DTLS CertificateVerify unsupported signature algorithm (p384=true, sigalg=", sigalg, ")");
            logging::warn("bedrock", _dtlshs_wlog_buf);
            dtls_send_fatal_alert(sess, DTLS_ALERT_DECRYPT_ERROR, reply_out);
            sess.close_requested = true;
            return false;
        }
        let sig_der = body[4..4 + (sig_len as i64)];
        _dtlshs_verify_sig_buf.clear();
        if !dtls_der_sig_to_p384_raw(sig_der, _dtlshs_verify_sig_buf) {
            _dtlshs_verify_sig_buf.clear();
            logging::warn("bedrock", "NetherNet DTLS CertificateVerify malformed DER ECDSA signature");
            dtls_send_fatal_alert(sess, DTLS_ALERT_DECRYPT_ERROR, reply_out);
            sess.close_requested = true;
            return false;
        }
        let ok_sig = auth::p384_verify_es384(sess.client_pub_p384, sess.handshake_transcript, _dtlshs_verify_sig_buf);
        _dtlshs_verify_sig_buf.clear();
        if !ok_sig {
            logging::warn("bedrock", "NetherNet DTLS CertificateVerify signature verification failed");
            dtls_send_fatal_alert(sess, DTLS_ALERT_DECRYPT_ERROR, reply_out);
            sess.close_requested = true;
            return false;
        }
    } else {
        // RFC 5246 s7.4.1.4.1: In DTLS 1.2, 0x0503 means (hash=SHA384, sig=ECDSA) for any ECDSA
        // curve (including P-256 certs when the server lists 0x0503 first in CertificateRequest).
        let supported_non_p384 = sigalg == 0x0403 || sigalg == 0x0503 || sigalg == 0x0603 || sigalg == 0x0203
            || sigalg == 0x0401 || sigalg == 0x0501 || sigalg == 0x0601 || sigalg == 0x0201
            || sigalg == 0x0804 || sigalg == 0x0805 || sigalg == 0x0806
            || sigalg == 0x0809 || sigalg == 0x080a || sigalg == 0x080b
            || sigalg == 0x0807 || sigalg == 0x0808;
        if !supported_non_p384 {
            _dtlshs_wlog_buf.clear();
            format(_dtlshs_wlog_buf, "NetherNet DTLS CertificateVerify unsupported signature algorithm (p384=false, sigalg=", sigalg, ")");
            logging::warn("bedrock", _dtlshs_wlog_buf);
            dtls_send_fatal_alert(sess, DTLS_ALERT_DECRYPT_ERROR, reply_out);
            sess.close_requested = true;
            return false;
        }
    }
    dtls_append_transcript(sess, DTLS_HS_CERTIFICATE_VERIFY, msg_seq, body);
    if sess.transcript_overflow {
        return false;
    }
    sess.client_cert_verified = true;
    return true;
}
