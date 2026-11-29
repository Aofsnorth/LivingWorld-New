// Pure-Goose DTLS 1.2 Server (RFC 6347 + RFC 5246 + RFC 5289 + RFC 4492 + RFC 7627)
// Cipher suite: TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256 (0xC02B) on secp384r1 (P-384).
namespace bedrock_proto;

import std;
import binary;
import core.net;
import core.auth;
import core.logging;
import protocol.bedrock.types;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.sctp;
import protocol.bedrock.nethernet.signaling;

const DTLS_VER_MAJOR: u8 = 0xFE;
const DTLS_VER_MINOR: u8 = 0xFD;

const DTLS_CT_CCS:       u8 = 20;
const DTLS_CT_ALERT:     u8 = 21;
const DTLS_CT_HANDSHAKE: u8 = 22;
const DTLS_CT_APP_DATA:  u8 = 23;

const DTLS_HS_CLIENT_HELLO:        u8 = 1;
const DTLS_HS_SERVER_HELLO:        u8 = 2;
const DTLS_HS_HELLO_VERIFY_REQ:    u8 = 3;
const DTLS_HS_CERTIFICATE:         u8 = 11;
const DTLS_HS_SERVER_KEY_EXCHANGE: u8 = 12;
const DTLS_HS_SERVER_HELLO_DONE:   u8 = 14;
const DTLS_HS_CLIENT_KEY_EXCHANGE: u8 = 16;
const DTLS_HS_FINISHED:            u8 = 20;

const DTLS_STATE_INIT:        u8 = 0;
const DTLS_STATE_HELLO_SENT:  u8 = 1;
const DTLS_STATE_CCS_RX:      u8 = 2;
const DTLS_STATE_ESTABLISHED: u8 = 3;

const DTLS_TRANSCRIPT_CAP: i64 = 8192;
const DTLS_SCTP_SEG_MAX:   i64 = 1100;

struct DtlsSession {
    epoch:                u16        = 0,
    tx_seq:               u64        = 0,
    rx_seq:               u64        = 0,
    state:                u8         = 0, // 0=init, 1=hello_sent, 2=ccs_rx, 3=established
    use_ems:              bool       = false,
    cookie_set:           bool       = false,
    cookie:               u8[16]     = [0; 16],
    client_random:        u8[32]     = [0; 32],
    server_random:        u8[32]     = [0; 32],
    ecdhe_priv:           u8[48]     = [0; 48],
    ecdhe_pub:            u8[96]     = [0; 96],
    master_secret:        u8[48]     = [0; 48],
    client_write_key:     u8[16]     = [0; 16],
    server_write_key:     u8[16]     = [0; 16],
    client_write_iv:      u8[4]      = [0; 4],
    server_write_iv:      u8[4]      = [0; 4],
    handshake_transcript: u8[..8192] = [],
    msg_seq_tx:           u16        = 0,
    sctp_src_port:        u16        = 5000,
    sctp_dst_port:        u16        = 5000,
    sctp:                 SctpAssoc  = SctpAssoc {},
}

// Lazily grown per active NetherNet peer slot so idle servers allocate 0 bytes.
var g_dtls: DtlsSession[>..] = [];

fn dtls_ensure_slot(slot: i64) -> bool {
    if slot < 0 || slot >= NN_MAX_PEERS { return false; }
    while g_dtls.len <= slot {
        g_dtls.push(DtlsSession {});
    }
    return true;
}

fn dtls_reset_slot(slot: i64) {
    if slot >= 0 && slot < g_dtls.len {
        g_dtls[slot] = DtlsSession {};
    }
}

// --- Big-Endian Integer Helpers ---

fn dtls_write_u24be(out: u8[>..]&, v: i64) {
    out.push(((v >> 16) & 0xFF) as u8);
    out.push(((v >> 8) & 0xFF) as u8);
    out.push((v & 0xFF) as u8);
}

fn dtls_read_u24be(buf: const u8[:], off: i64) -> i64, bool {
    if off < 0 || off + 3 > buf.len { return 0, false; }
    let v = ((buf[off] as i64) << 16) | ((buf[off + 1] as i64) << 8) | buf[off + 2];
    return v, true;
}

fn dtls_write_u48be(out: u8[>..]&, v: u64) {
    out.push(((v >> 40) & 0xFF) as u8);
    out.push(((v >> 32) & 0xFF) as u8);
    out.push(((v >> 24) & 0xFF) as u8);
    out.push(((v >> 16) & 0xFF) as u8);
    out.push(((v >> 8) & 0xFF) as u8);
    out.push((v & 0xFF) as u8);
}

fn dtls_read_u48be(buf: const u8[:], off: i64) -> u64, bool {
    if off < 0 || off + 6 > buf.len { return 0, false; }
    let v: u64 = ((buf[off] as u64) << 40)
        | ((buf[off + 1] as u64) << 32)
        | ((buf[off + 2] as u64) << 24)
        | ((buf[off + 3] as u64) << 16)
        | ((buf[off + 4] as u64) << 8)
        | buf[off + 5];
    return v, true;
}

// --- Transcript & Record Layer Helpers ---

// RFC 6347 s4.2.6: DTLS 1.2 hashes each handshake message using its 12-byte unfragmented
// DTLS handshake header (fragment_offset = 0, fragment_length = length) followed by body.
fn dtls_append_transcript(sess: DtlsSession&, msg_type: u8, msg_seq: u16, body: const u8[:]) {
    if sess.handshake_transcript.len + 12 + body.len > DTLS_TRANSCRIPT_CAP { return; }
    var hdr: u8[>..] = [];
    hdr.push(msg_type);
    dtls_write_u24be(hdr, body.len);
    binary::write_u16be(hdr, msg_seq);
    dtls_write_u24be(hdr, 0);
    dtls_write_u24be(hdr, body.len);
    for b in hdr { sess.handshake_transcript.push(b); }
    for b in body { sess.handshake_transcript.push(b); }
}

fn dtls_append_plain_record(sess: DtlsSession&, ct: u8, payload: const u8[:], out: u8[>..]&) {
    out.push(ct);
    out.push(DTLS_VER_MAJOR);
    out.push(DTLS_VER_MINOR);
    binary::write_u16be(out, sess.epoch);
    dtls_write_u48be(out, sess.tx_seq);
    binary::write_u16be(out, payload.len as u16);
    out.append(payload);
    sess.tx_seq++;
}

fn dtls_append_handshake_msg(
    sess:                 DtlsSession&,
    msg_type:             u8,
    body:                 const u8[:],
    record_in_transcript: bool,
    out:                  u8[>..]&,
) {
    let mseq = sess.msg_seq_tx;
    sess.msg_seq_tx++;
    if record_in_transcript {
        dtls_append_transcript(sess, msg_type, mseq, body);
    }
    var hs: u8[>..] = [];
    hs.push(msg_type);
    dtls_write_u24be(hs, body.len);
    binary::write_u16be(hs, mseq);
    dtls_write_u24be(hs, 0);
    dtls_write_u24be(hs, body.len);
    hs.append(body);
    dtls_append_plain_record(sess, DTLS_CT_HANDSHAKE, hs, out);
}

// RFC 5288 + RFC 6347 s4.1.2.1 AES-128-GCM record encryption.
fn dtls_encrypt_record(sess: DtlsSession&, ct: u8, plain: const u8[:], out: u8[>..]&) -> bool {
    var explicit_nonce: u8[>..] = [];
    binary::write_u16be(explicit_nonce, sess.epoch);
    dtls_write_u48be(explicit_nonce, sess.tx_seq);

    var nonce: u8[>..] = [];
    for i in 4 { nonce.push(sess.server_write_iv[i]); }
    nonce.append(explicit_nonce);

    var aad: u8[>..] = [];
    binary::write_u16be(aad, sess.epoch);
    dtls_write_u48be(aad, sess.tx_seq);
    aad.push(ct);
    aad.push(DTLS_VER_MAJOR);
    aad.push(DTLS_VER_MINOR);
    binary::write_u16be(aad, plain.len as u16);

    var cipher_and_tag: u8[>..] = [];
    if !auth::aes128_gcm_encrypt(sess.server_write_key, nonce, aad, plain, cipher_and_tag) {
        return false;
    }

    let frag_len = explicit_nonce.len + cipher_and_tag.len;
    out.push(ct);
    out.push(DTLS_VER_MAJOR);
    out.push(DTLS_VER_MINOR);
    binary::write_u16be(out, sess.epoch);
    dtls_write_u48be(out, sess.tx_seq);
    binary::write_u16be(out, frag_len as u16);
    out.append(explicit_nonce);
    out.append(cipher_and_tag);
    sess.tx_seq++;
    return true;
}

// RFC 5288 + RFC 6347 s4.1.2.1 AES-128-GCM record decryption.
fn dtls_decrypt_record(
    sess:      DtlsSession&,
    ct:        u8,
    ver_maj:   u8,
    ver_min:   u8,
    rec_epoch: u16,
    rec_seq:   u64,
    frag:      const u8[:],
    plain_out: u8[>..]&,
) -> bool {
    if frag.len < 24 { return false; }
    let plain_len = frag.len - 24;

    var nonce: u8[>..] = [];
    for i in 4 { nonce.push(sess.client_write_iv[i]); }
    nonce.append(frag[0..8]);

    var aad: u8[>..] = [];
    binary::write_u16be(aad, rec_epoch);
    dtls_write_u48be(aad, rec_seq);
    aad.push(ct);
    aad.push(ver_maj);
    aad.push(ver_min);
    binary::write_u16be(aad, plain_len as u16);

    return auth::aes128_gcm_decrypt(sess.client_write_key, nonce, aad, frag[8..], plain_out);
}

// --- Key Derivation (RFC 5246 s6.3 + RFC 5289 + RFC 7627) ---

fn dtls_derive_keys(sess: DtlsSession&, pms: const u8[:]) -> bool {
    var ms: u8[>..] = [];
    if sess.use_ems {
        var shash: u8[>..] = [];
        auth::sha256_raw(sess.handshake_transcript, shash);
        if shash.len != 32 { return false; }
        auth::tls12_prf_sha256(pms, "extended master secret", shash, 48, ms);
    } else {
        var seed: u8[>..] = [];
        for i in 32 { seed.push(sess.client_random[i]); }
        for i in 32 { seed.push(sess.server_random[i]); }
        auth::tls12_prf_sha256(pms, "master secret", seed, 48, ms);
    }
    if ms.len != 48 { return false; }
    for i in 48 { sess.master_secret[i] = ms[i]; }

    var kseed: u8[>..] = [];
    for i in 32 { kseed.push(sess.server_random[i]); }
    for i in 32 { kseed.push(sess.client_random[i]); }
    var kb: u8[>..] = [];
    auth::tls12_prf_sha256(sess.master_secret, "key expansion", kseed, 40, kb);
    if kb.len != 40 { return false; }

    for i in 16 { sess.client_write_key[i] = kb[i]; }
    for i in 16 { sess.server_write_key[i] = kb[16 + i]; }
    for i in 4 { sess.client_write_iv[i] = kb[32 + i]; }
    for i in 4 { sess.server_write_iv[i] = kb[36 + i]; }
    return true;
}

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

    if !client_has_c02b {
        logging::warn("bedrock", "NetherNet DTLS ClientHello did not offer cipher 0xC02B (ECDHE-ECDSA-AES128-GCM-SHA256)");
    }
    if client_groups_seen && !client_has_p384 {
        logging::warn("bedrock", "NetherNet DTLS ClientHello supported_groups did not include secp384r1 (0x0018)");
    }

    // Verified ClientHello: start transcript fresh with this ClientHello (excluding HVR).
    sess.handshake_transcript.clear();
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

    // 4. ServerHelloDone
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
    return true;
}

fn dtls_handle_client_finished(
    sess:      DtlsSession&,
    msg_seq:   u16,
    body:      const u8[:],
    reply_out: u8[>..]&,
) -> bool {
    if sess.state != DTLS_STATE_CCS_RX || body.len != 12 {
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

    // 1. ChangeCipherSpec (epoch 0)
    let ccs: u8[1] = [0x01];
    dtls_append_plain_record(sess, DTLS_CT_CCS, ccs, reply_out);

    // 2. Advance to epoch 1, tx_seq 0, and send AES-128-GCM encrypted Finished
    sess.epoch = 1;
    sess.tx_seq = 0;

    let mseq = sess.msg_seq_tx;
    sess.msg_seq_tx++;
    var fin_hs: u8[>..] = [];
    fin_hs.push(DTLS_HS_FINISHED);
    dtls_write_u24be(fin_hs, 12);
    binary::write_u16be(fin_hs, mseq);
    dtls_write_u24be(fin_hs, 0);
    dtls_write_u24be(fin_hs, 12);
    fin_hs.append(server_vd);

    if !dtls_encrypt_record(sess, DTLS_CT_HANDSHAKE, fin_hs, reply_out) {
        return false;
    }

    sess.state = DTLS_STATE_ESTABLISHED;
    return true;
}

// --- Public DTLS 1.2 Datagram Processing & ApplicationData Encryption ---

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
                    var alog: u8[>..] = [];
                    format(alog, "NetherNet DTLS Alert (epoch 0): level=", frag[0] as i32, ", desc=", frag[1] as i32);
                    logging::warn("bedrock", alog);
                }
            } else if ct == DTLS_CT_CCS {
                if frag.len >= 1 && frag[0] == 0x01 && sess.state == DTLS_STATE_HELLO_SENT {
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
                        var flog: u8[>..] = [];
                        format(flog, "NetherNet DTLS fragmented handshake skipped: type=", msg_type as i32, ", off=", frag_off, ", flen=", frag_len, ", blen=", body_len);
                        logging::warn("bedrock", flog);
                        continue;
                    }
                    if msg_type == DTLS_HS_CLIENT_HELLO {
                        let _ = dtls_handle_client_hello(sess, msg_seq, hbody, reply_out);
                    } else if msg_type == DTLS_HS_CLIENT_KEY_EXCHANGE {
                        let _ = dtls_handle_client_key_exchange(sess, msg_seq, hbody);
                    } else if msg_type == DTLS_HS_CERTIFICATE || msg_type == 15 {
                        dtls_append_transcript(sess, msg_type, msg_seq, hbody);
                    }
                }
            }
        } else {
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
                    var alog: u8[>..] = [];
                    format(alog, "NetherNet DTLS Alert (epoch ", rec_epoch, "): level=", plain[0] as i32, ", desc=", plain[1] as i32);
                    logging::warn("bedrock", alog);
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

fn dtls_encrypt_app_data(sess: DtlsSession&, plain: const u8[:], out: u8[>..]&) -> bool {
    if sess.state != DTLS_STATE_ESTABLISHED { return false; }
    return dtls_encrypt_record(sess, DTLS_CT_APP_DATA, plain, out);
}

// Sends a Bedrock GamePacket batch reliably over an established NetherNet DTLS+SCTP peer.
fn dtls_send_nethernet_reliable(s: Server&, peer_idx: i64, payload: const u8[:]) {
    if s.udp_fd < 0 || peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let nn_slot = s.peers[peer_idx].nn_slot;
    if nn_slot < 0 || nn_slot >= g_dtls.len { return; }
    if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established {
        return;
    }

    let src_port = g_dtls[nn_slot].sctp_src_port;
    let dst_port = g_dtls[nn_slot].sctp_dst_port;
    if payload.len == 0 {
        var sctp_pkt: u8[>..] = [];
        if sctp_build_data_packet(g_dtls[nn_slot].sctp, src_port, dst_port, true, 0, payload, sctp_pkt) {
            var dtls_pkt: u8[>..] = [];
            if dtls_encrypt_app_data(g_dtls[nn_slot], sctp_pkt, dtls_pkt) {
                let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, dtls_pkt);
            }
        }
        return;
    }

    let total_segs = (payload.len + DTLS_SCTP_SEG_MAX - 1) / DTLS_SCTP_SEG_MAX;
    if total_segs > 256 { return; }
    var seg_idx: i64 = 0;
    var pos:     i64 = 0;
    while seg_idx < total_segs {
        let end = if pos + DTLS_SCTP_SEG_MAX < payload.len {
            pos + DTLS_SCTP_SEG_MAX
        } else {
            payload.len
        };
        let remaining = (total_segs - 1 - seg_idx) as u8;
        var sctp_pkt: u8[>..] = [];
        if sctp_build_data_packet(g_dtls[nn_slot].sctp, src_port, dst_port, true, remaining, payload[pos..end], sctp_pkt) {
            var dtls_pkt: u8[>..] = [];
            if dtls_encrypt_app_data(g_dtls[nn_slot], sctp_pkt, dtls_pkt) {
                let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, dtls_pkt);
            }
        }
        pos = end;
        seg_idx++;
    }
}
