// Pure-Goose DTLS 1.2 Record Layer, AES-128-GCM Crypto, Key Derivation, and Reliable Transport
// Cipher suite: TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256 (0xC02B) on secp384r1 (P-384).
//
// Invariants:
// - `g_dtls` grows lazily up to `NN_MAX_PEERS` via `dtls_ensure_slot`; idle servers allocate 0 sessions.
// - Handshake state advances `INIT (0) -> HELLO_SENT (1) -> CCS_RX (2) -> ESTABLISHED (3)` with
//   bounded buffers (`DTLS_TRANSCRIPT_CAP = 12288`, `DTLS_FLIGHT4_CAP = 4096`, `DTLS_REASM_CAP = 4096`).
namespace bedrock_proto;

import std;
import os;
import binary;
import core.net;
import core.auth;
import protocol.bedrock.types;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.sctp_chunks;
import protocol.bedrock.nethernet.sctp_sack;
import protocol.bedrock.nethernet.sctp;

const DTLS_VER_MAJOR:   u8 = 0xFE;
const DTLS_VER_MINOR:   u8 = 0xFD;
const DTLS_VER10_MINOR: u8 = 0xFF;

const DTLS_RECORD_HDR_LEN:          i64 = 13;
const DTLS_HS_HDR_LEN:              i64 = 12;
const DTLS_COOKIE_LEN:              i64 = 16;
const DTLS_VERIFY_DATA_LEN:         i64 = 12;
const DTLS_CCS_VALUE:               u8  = 0x01;
const DTLS_ALERT_CLOSE_NOTIFY:      u8  = 0;
const DTLS_ALERT_HANDSHAKE_FAILURE: u8  = 40;
const DTLS_ALERT_BAD_CERTIFICATE:   u8  = 42;
const DTLS_ALERT_DECRYPT_ERROR:     u8  = 51;
const DTLS_ALERT_LEVEL_FATAL:       u8  = 2;
const DTLS_MAX_SEQ:                 u64 = 0xFFFFFFFFFFFF;

const TLS_CS_ECDHE_ECDSA_AES128_GCM_SHA256: u16 = 0xC02B;
const TLS_CS_EMPTY_RENEG_INFO_SCSV:         u16 = 0x00FF;
const TLS_EXT_SUPPORTED_GROUPS:             u16 = 0x000A;
const TLS_EXT_EC_POINT_FORMATS:             u16 = 0x000B;
const TLS_EXT_SIGNATURE_ALGORITHMS:         u16 = 0x000D;
const TLS_EXT_EXTENDED_MASTER_SECRET:       u16 = 0x0017;
const TLS_EXT_RENEGOTIATION_INFO:           u16 = 0xFF01;
const TLS_GROUP_SECP384R1:                  u16 = 0x0018;
const TLS_SIGALG_ECDSA_SECP384R1_SHA384:    u16 = 0x0503;
const TLS_EC_CURVE_NAMED:                   u8  = 3;
const TLS_EC_POINT_UNCOMPRESSED:            u8  = 0x04;
const TLS_CERT_TYPE_ECDSA_SIGN:             u8  = 64;
const RAK_GAME_BATCH_PREFIX:                u8  = 0xFE;

const DTLS_CT_CCS:       u8 = 20;
const DTLS_CT_ALERT:     u8 = 21;
const DTLS_CT_HANDSHAKE: u8 = 22;
const DTLS_CT_APP_DATA:  u8 = 23;

const DTLS_HS_CLIENT_HELLO:        u8 = 1;
const DTLS_HS_SERVER_HELLO:        u8 = 2;
const DTLS_HS_HELLO_VERIFY_REQ:    u8 = 3;
const DTLS_HS_CERTIFICATE:         u8 = 11;
const DTLS_HS_SERVER_KEY_EXCHANGE: u8 = 12;
const DTLS_HS_CERTIFICATE_REQUEST: u8 = 13;
const DTLS_HS_SERVER_HELLO_DONE:   u8 = 14;
const DTLS_HS_CERTIFICATE_VERIFY:  u8 = 15;
const DTLS_HS_CLIENT_KEY_EXCHANGE: u8 = 16;
const DTLS_HS_FINISHED:            u8 = 20;

const DTLS_STATE_INIT:        u8 = 0;
const DTLS_STATE_HELLO_SENT:  u8 = 1;
const DTLS_STATE_CCS_RX:      u8 = 2;
const DTLS_STATE_ESTABLISHED: u8 = 3;

const DTLS_TRANSCRIPT_CAP:      i64 = 12288;
const DTLS_FLIGHT4_CAP:         i64 = 4096;
const DTLS_REASM_CAP:           i64 = 4096;
const DTLS_SCTP_SEG_MAX:        i64 = 1100;
const DTLS_SCTP_TXQ_SLOTS:      i64 = 512;
const DTLS_SCTP_RETX_BUDGET_NS: i64 = 4000000; // 4ms cap so SCTP retx never stalls the 50ms tick loop

struct DtlsSctpTxEntry {
    remaining: u8       = 0,
    len:       u16      = 0,
    data:      u8[1100] = [0; 1100],
}

struct DtlsSctpTxQueue {
    head:    i64                  = 0,
    count:   i64                  = 0,
    entries: DtlsSctpTxEntry[512] = [DtlsSctpTxEntry {}; 512],
}

struct DtlsSession {
    epoch:                u16         = 0,
    tx_seq:               u64         = 0,
    epoch0_tx_seq:        u64         = 0,
    rx_seq:               u64         = 0,
    state:                u8          = 0, // 0=init, 1=hello_sent, 2=ccs_rx, 3=established
    use_ems:              bool        = false,
    keys_derived:         bool        = false,
    cookie_set:           bool        = false,
    cookie:               u8[16]      = [0; 16],
    client_random:        u8[32]      = [0; 32],
    server_random:        u8[32]      = [0; 32],
    ecdhe_priv:           u8[48]      = [0; 48],
    ecdhe_pub:            u8[96]      = [0; 96],
    master_secret:        u8[48]      = [0; 48],
    client_write_key:     u8[16]      = [0; 16],
    server_write_key:     u8[16]      = [0; 16],
    client_write_iv:      u8[4]       = [0; 4],
    server_write_iv:      u8[4]       = [0; 4],
    handshake_transcript: u8[..12288] = [],
    flight4_hs:           u8[..4096]  = [],
    server_fin_flight:    u8[..128]   = [],
    server_fin_vd_set:    bool        = false,
    server_fin_vd:        u8[12]      = [0; 12],
    server_fin_msg_seq:   u16         = 0,
    rx_msg_seq_mask:      u64         = 0,
    reasm_active:         bool        = false,
    reasm_type:           u8          = 0,
    reasm_seq:            u16         = 0,
    reasm_total:          i64         = 0,
    reasm_got:            i64         = 0,
    reasm_buf:            u8[..4096]  = [],
    msg_seq_tx:           u16         = 0,
    sctp_src_port:        u16         = 5000,
    sctp_dst_port:        u16         = 5000,
    close_requested:      bool        = false,
    transcript_overflow:  bool        = false,
    client_fin_vd_set:    bool        = false,
    client_fin_vd:        u8[12]      = [0; 12],
    rx_replay_init:       bool        = false,
    rx_replay_top:        u64         = 0,
    rx_replay_mask:       u64         = 0,
    peer_addr_tag:        u8[..72]    = [],
    peer_fp_set:          bool        = false,
    peer_fp:              u8[32]      = [0; 32],
    client_cert_received: bool        = false,
    client_cert_verified: bool        = false,
    client_pub_p384_set:  bool        = false,
    client_pub_p384:      u8[96]      = [0; 96],
    sctp:                 SctpAssoc   = SctpAssoc {},
}

// Lazily grown per active NetherNet peer slot so idle servers allocate 0 bytes.
var g_dtls:      DtlsSession[>..]     = [];
var g_sctp_retx: SctpRetxRing[>..]    = [];
var g_sctp_txq:  DtlsSctpTxQueue[>..] = [];

// Static zero templates in module storage to avoid ~439.7 KiB of stack-temporary
// struct literals inside `dtls_ensure_slot` (VP-PF03).
var g_dtls_zero:      DtlsSession     = DtlsSession {};
var g_sctp_retx_zero: SctpRetxRing    = SctpRetxRing {};
var g_sctp_txq_zero:  DtlsSctpTxQueue = DtlsSctpTxQueue {};

// Non-aliasing module-level scratch buffers for transient DTLS record, KDF, and SCTP TX work.
var g_dtls_hs_hdr:        u8[>..] = [];
var g_dtls_hs_msg:        u8[>..] = [];
var g_dtls_enc_exp_nonce: u8[>..] = [];
var g_dtls_enc_nonce:     u8[>..] = [];
var g_dtls_enc_aad:       u8[>..] = [];
var g_dtls_enc_cipher:    u8[>..] = [];
var g_dtls_dec_nonce:     u8[>..] = [];
var g_dtls_dec_aad:       u8[>..] = [];
var g_dtls_kdf_seed:      u8[>..] = [];
var g_dtls_kdf_out:       u8[>..] = [];
var g_dtls_sctp_pkt:      u8[>..] = [];
var g_dtls_tx_pkt:        u8[>..] = [];
var g_dtls_txq_seg:       u8[>..] = [];
var g_dtls_retx_pkt:      u8[>..] = [];
var g_dtls_retx_tx_pkt:   u8[>..] = [];
var g_dtls_addr_tag_tmp:  u8[>..] = [];

fn dtls_set_peer_addr_tag(sess: DtlsSession&, host: const u8[:], port: i32) {
    sess.peer_addr_tag.clear();
    if host.len == 0 || port <= 0 { return; }
    g_dtls_addr_tag_tmp.clear();
    format(g_dtls_addr_tag_tmp, host, ":", port);
    let n = if g_dtls_addr_tag_tmp.len < 72 { g_dtls_addr_tag_tmp.len } else { 72 };
    for i in n { sess.peer_addr_tag.push(g_dtls_addr_tag_tmp[i]); }
    g_dtls_addr_tag_tmp.clear();
}

fn dtls_set_expected_peer_fingerprint(sess: DtlsSession&, fp32: const u8[:]) -> bool {
    if fp32.len == 0 {
        sess.peer_fp_set = false;
        for i in 32 { sess.peer_fp[i] = 0; }
        return true;
    }
    if fp32.len != 32 { return false; }
    for i in 32 { sess.peer_fp[i] = fp32[i]; }
    sess.peer_fp_set = true;
    return true;
}

fn dtls_sync_slot_peer_addr_tag(slot: i64) {
    if slot < 0 || slot >= g_dtls.len || slot >= NN_MAX_PEERS { return; }
    if g_nn.peers[slot].active && g_nn.peers[slot].host.len > 0 && g_nn.peers[slot].port > 0 {
        dtls_set_peer_addr_tag(g_dtls[slot], g_nn.peers[slot].host, g_nn.peers[slot].port);
    }
}

fn dtls_ensure_slot(slot: i64) -> bool {
    if slot < 0 || slot >= NN_MAX_PEERS { return false; }
    while g_dtls.len <= slot {
        g_dtls.push(g_dtls_zero);
    }
    while g_sctp_retx.len <= slot {
        g_sctp_retx.push(g_sctp_retx_zero);
    }
    while g_sctp_txq.len <= slot {
        g_sctp_txq.push(g_sctp_txq_zero);
    }
    dtls_sync_slot_peer_addr_tag(slot);
    return true;
}

// Resets a `DtlsSession` (and its embedded `SctpAssoc`) in place to avoid ~277.3 KiB
// of stack-temporary struct-literal construction inside `dtls_reset_slot` (VP-PF03).
fn dtls_reset_session_in_place(sess: DtlsSession&) {
    sess.epoch = 0;
    sess.tx_seq = 0;
    sess.epoch0_tx_seq = 0;
    sess.rx_seq = 0;
    sess.state = DTLS_STATE_INIT;
    sess.use_ems = false;
    sess.keys_derived = false;
    sess.cookie_set = false;
    for i in 16 { sess.cookie[i] = 0; }
    for i in 32 { sess.client_random[i] = 0; }
    for i in 32 { sess.server_random[i] = 0; }
    for i in 48 { sess.ecdhe_priv[i] = 0; }
    for i in 96 { sess.ecdhe_pub[i] = 0; }
    for i in 48 { sess.master_secret[i] = 0; }
    for i in 16 { sess.client_write_key[i] = 0; }
    for i in 16 { sess.server_write_key[i] = 0; }
    for i in 4 { sess.client_write_iv[i] = 0; }
    for i in 4 { sess.server_write_iv[i] = 0; }
    sess.handshake_transcript.clear();
    sess.flight4_hs.clear();
    sess.server_fin_flight.clear();
    sess.server_fin_vd_set = false;
    for i in 12 { sess.server_fin_vd[i] = 0; }
    sess.server_fin_msg_seq = 0;
    sess.rx_msg_seq_mask = 0;
    sess.reasm_active = false;
    sess.reasm_type = 0;
    sess.reasm_seq = 0;
    sess.reasm_total = 0;
    sess.reasm_got = 0;
    sess.reasm_buf.clear();
    sess.msg_seq_tx = 0;
    sess.sctp_src_port = 5000;
    sess.sctp_dst_port = 5000;
    sess.close_requested = false;
    sess.transcript_overflow = false;
    sess.client_fin_vd_set = false;
    for i in 12 { sess.client_fin_vd[i] = 0; }
    sess.rx_replay_init = false;
    sess.rx_replay_top = 0;
    sess.rx_replay_mask = 0;
    sess.peer_addr_tag.clear();
    sess.peer_fp_set = false;
    for i in 32 { sess.peer_fp[i] = 0; }
    sess.client_cert_received = false;
    sess.client_cert_verified = false;
    sess.client_pub_p384_set = false;
    for i in 96 { sess.client_pub_p384[i] = 0; }

    sess.sctp.established = false;
    sess.sctp.local_tag = 0;
    sess.sctp.remote_tag = 0;
    for i in 8 { sess.sctp.state_cookie[i] = 0; }
    sess.sctp.state_cookie_set = false;
    sess.sctp.local_tsn = 0;
    sess.sctp.remote_tsn = 0;
    sess.sctp.has_remote_tsn = false;
    sess.sctp.cum_tsn_acked = 0;
    sess.sctp.has_cum_acked = false;
    sess.sctp.rto_ns = SCTP_RTO_INIT_NS;
    sess.sctp.unacked_count = 0;
    sess.sctp.retx_sent = 0;
    sess.sctp.fast_retx_cnt = 0;
    sess.sctp.rto_retx_cnt = 0;
    sess.sctp.reliable_stream = 0;
    sess.sctp.unreliable_stream = 1;
    sess.sctp.reliable_ssn = 0;
    sess.sctp.unreliable_ssn = 0;
    sess.sctp.reliable_open = false;
    sess.sctp.unreliable_open = false;
    sess.sctp.frag_active = false;
    sess.sctp.sctp_in_msg = false;
    sess.sctp.sctp_seg_rem = 0;
    sess.sctp.frag_buf.clear();
    sctp_init_cc(sess.sctp, SCTP_A_RWND);
    sctp_sack_reset(sess.sctp.sack_tracker);
}

fn dtls_reset_slot(slot: i64) {
    if slot >= 0 && slot < g_dtls.len {
        dtls_reset_session_in_place(g_dtls[slot]);
        dtls_sync_slot_peer_addr_tag(slot);
    }
    if slot >= 0 && slot < g_sctp_retx.len {
        if slot < g_dtls.len {
            sctp_retx_reset(g_sctp_retx[slot], g_dtls[slot].sctp);
        } else {
            for i in SCTP_RETX_SLOTS {
                g_sctp_retx[slot].entries[i].valid = false;
                g_sctp_retx[slot].entries[i].acked = false;
                g_sctp_retx[slot].entries[i].fast_retx = false;
                g_sctp_retx[slot].entries[i].miss_cnt = 0;
                g_sctp_retx[slot].entries[i].retries = 0;
                g_sctp_retx[slot].entries[i].len = 0;
                g_sctp_retx[slot].entries[i].sent_ns = 0;
            }
        }
    }
    if slot >= 0 && slot < g_sctp_txq.len {
        g_sctp_txq[slot].head = 0;
        g_sctp_txq[slot].count = 0;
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

// Constant-time byte-slice equality for verify_data and cookie checks.
fn dtls_ct_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    var diff: u8 = 0;
    for i in a.len {
        diff = diff | (a[i] ^ b[i]);
    }
    return diff == 0;
}

// --- Transcript & Record Layer Helpers ---

// RFC 6347 s4.2.6: DTLS 1.2 hashes each handshake message using its 12-byte unfragmented
// DTLS handshake header (fragment_offset = 0, fragment_length = length) followed by body.
fn dtls_append_transcript(sess: DtlsSession&, msg_type: u8, msg_seq: u16, body: const u8[:]) {
    if sess.transcript_overflow { return; }
    if sess.handshake_transcript.len + 12 + body.len > DTLS_TRANSCRIPT_CAP {
        sess.transcript_overflow = true;
        return;
    }
    g_dtls_hs_hdr.clear();
    g_dtls_hs_hdr.push(msg_type);
    dtls_write_u24be(g_dtls_hs_hdr, body.len);
    binary::write_u16be(g_dtls_hs_hdr, msg_seq);
    dtls_write_u24be(g_dtls_hs_hdr, 0);
    dtls_write_u24be(g_dtls_hs_hdr, body.len);
    for b in g_dtls_hs_hdr { sess.handshake_transcript.push(b); }
    for b in body { sess.handshake_transcript.push(b); }
}

fn dtls_append_plain_record(sess: DtlsSession&, ct: u8, payload: const u8[:], out: u8[>..]&) {
    if payload.len > 16384 { return; }
    if sess.tx_seq >= DTLS_MAX_SEQ {
        sess.close_requested = true;
        return;
    }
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
    if body.len > 16384 - DTLS_HS_HDR_LEN {
        sess.close_requested = true;
        return;
    }
    let mseq = sess.msg_seq_tx;
    sess.msg_seq_tx++;
    if record_in_transcript {
        dtls_append_transcript(sess, msg_type, mseq, body);
    }
    g_dtls_hs_msg.clear();
    g_dtls_hs_msg.push(msg_type);
    dtls_write_u24be(g_dtls_hs_msg, body.len);
    binary::write_u16be(g_dtls_hs_msg, mseq);
    dtls_write_u24be(g_dtls_hs_msg, 0);
    dtls_write_u24be(g_dtls_hs_msg, body.len);
    g_dtls_hs_msg.append(body);
    if record_in_transcript && sess.flight4_hs.len + g_dtls_hs_msg.len <= DTLS_FLIGHT4_CAP {
        for b in g_dtls_hs_msg { sess.flight4_hs.push(b); }
    }
    dtls_append_plain_record(sess, DTLS_CT_HANDSHAKE, g_dtls_hs_msg, out);
}

// RFC 5288 + RFC 6347 s4.1.2.1 AES-128-GCM record encryption.
fn dtls_encrypt_record(sess: DtlsSession&, ct: u8, plain: const u8[:], out: u8[>..]&) -> bool {
    if !sess.keys_derived || plain.len > 16384 { return false; }
    if sess.tx_seq >= DTLS_MAX_SEQ {
        sess.close_requested = true;
        return false;
    }
    g_dtls_enc_exp_nonce.clear();
    binary::write_u16be(g_dtls_enc_exp_nonce, sess.epoch);
    dtls_write_u48be(g_dtls_enc_exp_nonce, sess.tx_seq);

    g_dtls_enc_nonce.clear();
    for i in 4 { g_dtls_enc_nonce.push(sess.server_write_iv[i]); }
    g_dtls_enc_nonce.append(g_dtls_enc_exp_nonce);

    g_dtls_enc_aad.clear();
    binary::write_u16be(g_dtls_enc_aad, sess.epoch);
    dtls_write_u48be(g_dtls_enc_aad, sess.tx_seq);
    g_dtls_enc_aad.push(ct);
    g_dtls_enc_aad.push(DTLS_VER_MAJOR);
    g_dtls_enc_aad.push(DTLS_VER_MINOR);
    binary::write_u16be(g_dtls_enc_aad, plain.len as u16);

    g_dtls_enc_cipher.clear();
    if !auth::aes128_gcm_encrypt(
        sess.server_write_key,
        g_dtls_enc_nonce,
        g_dtls_enc_aad,
        plain,
        g_dtls_enc_cipher,
    ) || g_dtls_enc_cipher.len != plain.len + 16 {
        return false;
    }

    let frag_len = g_dtls_enc_exp_nonce.len + g_dtls_enc_cipher.len;
    out.push(ct);
    out.push(DTLS_VER_MAJOR);
    out.push(DTLS_VER_MINOR);
    binary::write_u16be(out, sess.epoch);
    dtls_write_u48be(out, sess.tx_seq);
    binary::write_u16be(out, frag_len as u16);
    out.append(g_dtls_enc_exp_nonce);
    out.append(g_dtls_enc_cipher);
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
    if !sess.keys_derived || frag.len < 24 { return false; }
    let plain_len = frag.len - 24;
    if plain_len > 16384 { return false; }

    g_dtls_dec_nonce.clear();
    for i in 4 { g_dtls_dec_nonce.push(sess.client_write_iv[i]); }
    g_dtls_dec_nonce.append(frag[0..8]);

    g_dtls_dec_aad.clear();
    binary::write_u16be(g_dtls_dec_aad, rec_epoch);
    dtls_write_u48be(g_dtls_dec_aad, rec_seq);
    g_dtls_dec_aad.push(ct);
    g_dtls_dec_aad.push(ver_maj);
    g_dtls_dec_aad.push(ver_min);
    binary::write_u16be(g_dtls_dec_aad, plain_len as u16);

    return auth::aes128_gcm_decrypt(sess.client_write_key, g_dtls_dec_nonce, g_dtls_dec_aad, frag[8..], plain_out);
}

// --- Key Derivation (RFC 5246 s6.3 + RFC 5289 + RFC 7627) ---

fn dtls_derive_keys(sess: DtlsSession&, pms: const u8[:]) -> bool {
    if sess.transcript_overflow || pms.len == 0 { return false; }
    g_dtls_kdf_out.clear();
    if sess.use_ems {
        g_dtls_kdf_seed.clear();
        auth::sha256_raw(sess.handshake_transcript, g_dtls_kdf_seed);
        if g_dtls_kdf_seed.len != 32 { return false; }
        auth::tls12_prf_sha256(pms, "extended master secret", g_dtls_kdf_seed, 48, g_dtls_kdf_out);
    } else {
        g_dtls_kdf_seed.clear();
        for i in 32 { g_dtls_kdf_seed.push(sess.client_random[i]); }
        for i in 32 { g_dtls_kdf_seed.push(sess.server_random[i]); }
        auth::tls12_prf_sha256(pms, "master secret", g_dtls_kdf_seed, 48, g_dtls_kdf_out);
    }
    if g_dtls_kdf_out.len != 48 {
        for i in g_dtls_kdf_out.len { g_dtls_kdf_out[i] = 0; }
        g_dtls_kdf_out.clear();
        return false;
    }
    for i in 48 { sess.master_secret[i] = g_dtls_kdf_out[i]; }

    g_dtls_kdf_seed.clear();
    for i in 32 { g_dtls_kdf_seed.push(sess.server_random[i]); }
    for i in 32 { g_dtls_kdf_seed.push(sess.client_random[i]); }
    for i in g_dtls_kdf_out.len { g_dtls_kdf_out[i] = 0; }
    g_dtls_kdf_out.clear();
    auth::tls12_prf_sha256(sess.master_secret, "key expansion", g_dtls_kdf_seed, 40, g_dtls_kdf_out);
    if g_dtls_kdf_out.len != 40 {
        for i in g_dtls_kdf_out.len { g_dtls_kdf_out[i] = 0; }
        g_dtls_kdf_out.clear();
        return false;
    }

    for i in 16 { sess.client_write_key[i] = g_dtls_kdf_out[i]; }
    for i in 16 { sess.server_write_key[i] = g_dtls_kdf_out[16 + i]; }
    for i in 4 { sess.client_write_iv[i] = g_dtls_kdf_out[32 + i]; }
    for i in 4 { sess.server_write_iv[i] = g_dtls_kdf_out[36 + i]; }
    for i in g_dtls_kdf_out.len { g_dtls_kdf_out[i] = 0; }
    for i in g_dtls_kdf_seed.len { g_dtls_kdf_seed[i] = 0; }
    g_dtls_kdf_out.clear();
    g_dtls_kdf_seed.clear();
    return true;
}

// --- ApplicationData Encryption & Reliable Transport ---

fn dtls_encrypt_app_data(sess: DtlsSession&, plain: const u8[:], out: u8[>..]&) -> bool {
    if sess.state != DTLS_STATE_ESTABLISHED { return false; }
    return dtls_encrypt_record(sess, DTLS_CT_APP_DATA, plain, out);
}

fn dtls_sctp_estimated_pkt_len(seg_len: i64) -> i64 {
    let chunk_len = SCTP_DATA_HDR_LEN + 1 + seg_len;
    let padded_chunk = ((chunk_len + 3) / 4) * 4;
    return SCTP_HEADER_LEN + padded_chunk;
}

fn dtls_sctp_retx_has_slot(nn_slot: i64) -> bool {
    if nn_slot < 0 || nn_slot >= g_dtls.len || nn_slot >= g_sctp_retx.len { return false; }
    if g_dtls[nn_slot].sctp.unacked_count >= SCTP_RETX_SLOTS { return false; }
    let next_slot = (g_dtls[nn_slot].sctp.local_tsn & SCTP_RETX_MASK) as i64;
    return !g_sctp_retx[nn_slot].entries[next_slot].valid;
}

fn dtls_sctp_can_transmit(nn_slot: i64, seg_len: i64) -> bool {
    if nn_slot < 0 || nn_slot >= g_dtls.len || nn_slot >= g_sctp_retx.len { return false; }
    if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established || g_dtls[nn_slot].close_requested {
        return false;
    }
    if g_dtls[nn_slot].tx_seq >= DTLS_MAX_SEQ {
        g_dtls[nn_slot].close_requested = true;
        return false;
    }
    if !dtls_sctp_retx_has_slot(nn_slot) { return false; }
    return sctp_can_send_data(g_dtls[nn_slot].sctp, dtls_sctp_estimated_pkt_len(seg_len));
}

fn dtls_sctp_txq_push(nn_slot: i64, remaining: u8, seg: const u8[:]) -> bool {
    if nn_slot < 0 || nn_slot >= g_sctp_txq.len { return false; }
    if seg.len < 0 || seg.len > DTLS_SCTP_SEG_MAX { return false; }
    if g_sctp_txq[nn_slot].count >= DTLS_SCTP_TXQ_SLOTS { return false; }
    let tail = (g_sctp_txq[nn_slot].head + g_sctp_txq[nn_slot].count) % DTLS_SCTP_TXQ_SLOTS;
    g_sctp_txq[nn_slot].entries[tail].remaining = remaining;
    g_sctp_txq[nn_slot].entries[tail].len = seg.len as u16;
    for i in seg.len {
        g_sctp_txq[nn_slot].entries[tail].data[i] = seg[i];
    }
    g_sctp_txq[nn_slot].count++;
    return true;
}

fn dtls_send_sctp_segment(
    s:         Server&,
    nn_slot:   i64,
    host:      const u8[:],
    rport:     i32,
    remaining: u8,
    seg:       const u8[:],
    now_ns:    i64,
) -> bool {
    if !dtls_sctp_can_transmit(nn_slot, seg.len) { return false; }
    let src_port = g_dtls[nn_slot].sctp_src_port;
    let dst_port = g_dtls[nn_slot].sctp_dst_port;
    g_dtls_sctp_pkt.clear();
    let seg_tsn = g_dtls[nn_slot].sctp.local_tsn;
    if !sctp_build_data_packet(
        g_dtls[nn_slot].sctp,
        src_port,
        dst_port,
        true,
        remaining,
        seg,
        g_dtls_sctp_pkt,
    ) {
        return false;
    }
    if !sctp_retx_record(g_sctp_retx[nn_slot], g_dtls[nn_slot].sctp, seg_tsn, g_dtls_sctp_pkt, now_ns) {
        return false;
    }
    g_dtls_tx_pkt.clear();
    if dtls_encrypt_app_data(g_dtls[nn_slot], g_dtls_sctp_pkt, g_dtls_tx_pkt) {
        let _ = net::udp_sendto(s.udp_fd, host, rport, g_dtls_tx_pkt);
        return true;
    }
    return false;
}

fn dtls_drain_sctp_txq(
    s:         Server&,
    nn_slot:   i64,
    host:      const u8[:],
    rport:     i32,
    now_ns:    i64,
    budget_t0: i64,
) -> i32 {
    if s.udp_fd < 0 || nn_slot < 0 || nn_slot >= g_dtls.len || nn_slot >= g_sctp_retx.len || nn_slot >= g_sctp_txq.len {
        return 0;
    }
    var sent: i32 = 0;
    while g_sctp_txq[nn_slot].count > 0 {
        let idx = g_sctp_txq[nn_slot].head;
        let seg_len = g_sctp_txq[nn_slot].entries[idx].len as i64;
        if seg_len < 0 || seg_len > DTLS_SCTP_SEG_MAX {
            g_dtls[nn_slot].close_requested = true;
            break;
        }
        if !dtls_sctp_can_transmit(nn_slot, seg_len) {
            break;
        }
        let rem = g_sctp_txq[nn_slot].entries[idx].remaining;
        g_dtls_txq_seg.clear();
        for i in seg_len {
            g_dtls_txq_seg.push(g_sctp_txq[nn_slot].entries[idx].data[i]);
        }
        if !dtls_send_sctp_segment(s, nn_slot, host, rport, rem, g_dtls_txq_seg, now_ns) {
            break;
        }
        g_sctp_txq[nn_slot].head = (idx + 1) % DTLS_SCTP_TXQ_SLOTS;
        g_sctp_txq[nn_slot].count--;
        sent++;
        if budget_t0 > 0 && (clock_ns() - budget_t0) >= DTLS_SCTP_RETX_BUDGET_NS {
            break;
        }
    }
    return sent;
}

// Sends a Bedrock GamePacket batch reliably over an established NetherNet DTLS+SCTP peer.
// Obeys SCTP cwnd, peer_rwnd, and retx-ring occupancy via `sctp_can_send_data`; excess segments
// queue in strict FIFO order and drain on SACK/tick once window and ring capacity open.
fn dtls_send_nethernet_reliable(s: Server&, peer_idx: i64, payload: const u8[:]) {
    if s.udp_fd < 0 || peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let nn_slot = s.peers[peer_idx].nn_slot;
    if nn_slot < 0 || nn_slot >= g_dtls.len || nn_slot >= g_sctp_retx.len || nn_slot >= g_sctp_txq.len { return; }
    if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established || g_dtls[nn_slot].close_requested {
        return;
    }

    // NetherNet drops the RakNet 0xFE GamePacket batch prefix; strip it when callers pass 0xFE-wrapped batches.
    let wire = if payload.len > 1 && payload[0] == RAK_GAME_BATCH_PREFIX { payload[1..] } else { payload };
    let total_segs: i64 = if wire.len == 0 {
        1
    } else {
        (wire.len + DTLS_SCTP_SEG_MAX - 1) / DTLS_SCTP_SEG_MAX
    };
    if total_segs > 256 { return; }
    if g_dtls[nn_slot].tx_seq >= DTLS_MAX_SEQ || DTLS_MAX_SEQ - g_dtls[nn_slot].tx_seq < (total_segs as! u64) {
        g_dtls[nn_slot].close_requested = true;
        return;
    }

    let now_ns = time_ns();
    if g_sctp_txq[nn_slot].count > 0 {
        let _ = dtls_drain_sctp_txq(s, nn_slot, s.peers[peer_idx].host, s.peers[peer_idx].port, now_ns, 0);
    }

    // Reject atomically if a queued backlog cannot fit the entire message without breaking segment framing.
    if g_sctp_txq[nn_slot].count > 0 && g_sctp_txq[nn_slot].count + total_segs > DTLS_SCTP_TXQ_SLOTS {
        return;
    }

    var queuing = g_sctp_txq[nn_slot].count > 0;
    var seg_idx: i64 = 0;
    var pos:     i64 = 0;
    while seg_idx < total_segs {
        let end = if wire.len == 0 {
            0
        } else if pos + DTLS_SCTP_SEG_MAX < wire.len {
            pos + DTLS_SCTP_SEG_MAX
        } else {
            wire.len
        };
        let remaining = (total_segs - 1 - seg_idx) as u8;
        let seg = if wire.len == 0 { wire } else { wire[pos..end] };
        if !queuing {
            if !dtls_send_sctp_segment(s, nn_slot, s.peers[peer_idx].host, s.peers[peer_idx].port, remaining, seg, now_ns) {
                if g_dtls[nn_slot].close_requested { return; }
                queuing = true;
                if !dtls_sctp_txq_push(nn_slot, remaining, seg) { return; }
            }
        } else {
            if !dtls_sctp_txq_push(nn_slot, remaining, seg) { return; }
        }
        pos = end;
        seg_idx++;
    }
}

// Returns queued outbound SCTP DATA segments awaiting cwnd/peer_rwnd/ring capacity for a live NetherNet slot.
fn dtls_sctp_queued(nn_slot: i64) -> i64 {
    if nn_slot < 0 || nn_slot >= g_dtls.len || nn_slot >= g_sctp_txq.len { return 0; }
    if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established || g_dtls[nn_slot].close_requested {
        return 0;
    }
    return g_sctp_txq[nn_slot].count;
}

// Returns un-ACKed SCTP DATA segments currently in flight for a live NetherNet slot.
fn dtls_sctp_unacked(nn_slot: i64) -> i32 {
    if nn_slot < 0 || nn_slot >= g_dtls.len { return 0; }
    if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established || g_dtls[nn_slot].close_requested {
        return 0;
    }
    return g_dtls[nn_slot].sctp.unacked_count;
}

// Returns SCTP congestion-control flight_size (bytes awaiting SACK) for a live NetherNet slot,
// or 0 once DTLS close_requested or SCTP teardown has already occurred.
fn dtls_sctp_flight_size(nn_slot: i64) -> i64 {
    if nn_slot < 0 || nn_slot >= g_dtls.len { return 0; }
    if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established || g_dtls[nn_slot].close_requested {
        return 0;
    }
    return g_dtls[nn_slot].sctp.cc.flight_size;
}

fn dtls_flush_sctp_fast_retx(s: Server&, nn_slot: i64, host: const u8[:], rport: i32, now_ns: i64) {
    if s.udp_fd < 0 || nn_slot < 0 || nn_slot >= g_dtls.len || nn_slot >= g_sctp_retx.len { return; }
    if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established || g_dtls[nn_slot].close_requested { return; }
    let has_queued = nn_slot < g_sctp_txq.len && g_sctp_txq[nn_slot].count > 0;
    if g_dtls[nn_slot].sctp.unacked_count <= 0 && !has_queued { return; }
    let budget_t0 = clock_ns();
    g_dtls_retx_pkt.clear();
    var sent: i32 = 0;
    if g_dtls[nn_slot].sctp.unacked_count > 0 {
        while sent < 16 && sctp_pop_fast_retx(g_sctp_retx[nn_slot], g_dtls[nn_slot].sctp, now_ns, g_dtls_retx_pkt) {
            g_dtls_retx_tx_pkt.clear();
            if dtls_encrypt_app_data(g_dtls[nn_slot], g_dtls_retx_pkt, g_dtls_retx_tx_pkt) {
                let _ = net::udp_sendto(s.udp_fd, host, rport, g_dtls_retx_tx_pkt);
            } else {
                return;
            }
            sent++;
            if (clock_ns() - budget_t0) >= DTLS_SCTP_RETX_BUDGET_NS { return; }
        }
    }
    if !g_dtls[nn_slot].close_requested && nn_slot < g_sctp_txq.len && g_sctp_txq[nn_slot].count > 0 {
        let _ = dtls_drain_sctp_txq(s, nn_slot, host, rport, now_ns, budget_t0);
    }
}

fn dtls_tick_sctp_retx(s: Server&) {
    if s.udp_fd < 0 { return; }
    let budget_t0 = clock_ns();
    let now_ns = time_ns();
    g_dtls_retx_pkt.clear();
    for pi in s.peers.len {
        if (clock_ns() - budget_t0) >= DTLS_SCTP_RETX_BUDGET_NS { return; }
        if !s.peers[pi].active || !s.peers[pi].is_nethernet || s.peers[pi].port <= 0 { continue; }
        let nn_slot = s.peers[pi].nn_slot;
        if nn_slot < 0 || nn_slot >= g_dtls.len || nn_slot >= g_sctp_retx.len { continue; }
        if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established || g_dtls[nn_slot].close_requested { continue; }
        let has_queued = nn_slot < g_sctp_txq.len && g_sctp_txq[nn_slot].count > 0;
        if g_dtls[nn_slot].sctp.unacked_count <= 0 && !has_queued { continue; }
        var sent: i32 = 0;
        if g_dtls[nn_slot].sctp.unacked_count > 0 {
            while sent < 16 && sctp_pop_fast_retx(g_sctp_retx[nn_slot], g_dtls[nn_slot].sctp, now_ns, g_dtls_retx_pkt) {
                g_dtls_retx_tx_pkt.clear();
                if dtls_encrypt_app_data(g_dtls[nn_slot], g_dtls_retx_pkt, g_dtls_retx_tx_pkt) {
                    let _ = net::udp_sendto(s.udp_fd, s.peers[pi].host, s.peers[pi].port, g_dtls_retx_tx_pkt);
                } else {
                    break;
                }
                sent++;
                if (clock_ns() - budget_t0) >= DTLS_SCTP_RETX_BUDGET_NS { return; }
            }
            if g_dtls[nn_slot].close_requested { continue; }
            while sent < 32 && sctp_pop_rto_retx(g_sctp_retx[nn_slot], g_dtls[nn_slot].sctp, now_ns, g_dtls_retx_pkt) {
                g_dtls_retx_tx_pkt.clear();
                if dtls_encrypt_app_data(g_dtls[nn_slot], g_dtls_retx_pkt, g_dtls_retx_tx_pkt) {
                    let _ = net::udp_sendto(s.udp_fd, s.peers[pi].host, s.peers[pi].port, g_dtls_retx_tx_pkt);
                } else {
                    break;
                }
                sent++;
                if (clock_ns() - budget_t0) >= DTLS_SCTP_RETX_BUDGET_NS { return; }
            }
        }
        if !g_dtls[nn_slot].close_requested && nn_slot < g_sctp_txq.len && g_sctp_txq[nn_slot].count > 0 {
            let _ = dtls_drain_sctp_txq(s, nn_slot, s.peers[pi].host, s.peers[pi].port, now_ns, budget_t0);
        }
    }
}
