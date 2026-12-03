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
import protocol.bedrock.nethernet.sctp;

const DTLS_VER_MAJOR:   u8 = 0xFE;
const DTLS_VER_MINOR:   u8 = 0xFD;
const DTLS_VER10_MINOR: u8 = 0xFF;

const DTLS_RECORD_HDR_LEN:     i64 = 13;
const DTLS_HS_HDR_LEN:         i64 = 12;
const DTLS_COOKIE_LEN:         i64 = 16;
const DTLS_VERIFY_DATA_LEN:    i64 = 12;
const DTLS_CCS_VALUE:          u8  = 0x01;
const DTLS_ALERT_CLOSE_NOTIFY: u8  = 0;
const DTLS_ALERT_LEVEL_FATAL:  u8  = 2;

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

const DTLS_TRANSCRIPT_CAP: i64 = 12288;
const DTLS_FLIGHT4_CAP:    i64 = 4096;
const DTLS_REASM_CAP:      i64 = 4096;
const DTLS_SCTP_SEG_MAX:   i64 = 1100;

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
    sctp:                 SctpAssoc   = SctpAssoc {},
}

// Lazily grown per active NetherNet peer slot so idle servers allocate 0 bytes.
var g_dtls:      DtlsSession[>..]  = [];
var g_sctp_retx: SctpRetxRing[>..] = [];

fn dtls_ensure_slot(slot: i64) -> bool {
    if slot < 0 || slot >= NN_MAX_PEERS { return false; }
    while g_dtls.len <= slot {
        g_dtls.push(DtlsSession {});
    }
    while g_sctp_retx.len <= slot {
        g_sctp_retx.push(SctpRetxRing {});
    }
    return true;
}

fn dtls_reset_slot(slot: i64) {
    if slot >= 0 && slot < g_dtls.len {
        g_dtls[slot] = DtlsSession {};
    }
    if slot >= 0 && slot < g_sctp_retx.len {
        var dummy = SctpAssoc {};
        sctp_retx_reset(g_sctp_retx[slot], dummy);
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
    if payload.len > 16384 { return; }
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
    if record_in_transcript && sess.flight4_hs.len + hs.len <= DTLS_FLIGHT4_CAP {
        for b in hs { sess.flight4_hs.push(b); }
    }
    dtls_append_plain_record(sess, DTLS_CT_HANDSHAKE, hs, out);
}

// RFC 5288 + RFC 6347 s4.1.2.1 AES-128-GCM record encryption.
fn dtls_encrypt_record(sess: DtlsSession&, ct: u8, plain: const u8[:], out: u8[>..]&) -> bool {
    if plain.len > 16384 { return false; }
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

// --- ApplicationData Encryption & Reliable Transport ---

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
    // NetherNet drops the RakNet 0xFE GamePacket batch prefix; strip it when callers pass 0xFE-wrapped batches.
    let wire = if payload.len > 1 && payload[0] == RAK_GAME_BATCH_PREFIX { payload[1..] } else { payload };
    let now_ns = time_ns();
    if wire.len == 0 {
        var sctp_pkt: u8[>..] = [];
        let seg_tsn = g_dtls[nn_slot].sctp.local_tsn;
        if sctp_build_data_packet(g_dtls[nn_slot].sctp, src_port, dst_port, true, 0, wire, sctp_pkt) {
            if nn_slot < g_sctp_retx.len {
                let _ = sctp_retx_record(g_sctp_retx[nn_slot], g_dtls[nn_slot].sctp, seg_tsn, sctp_pkt, now_ns);
            }
            var dtls_pkt: u8[>..] = [];
            if dtls_encrypt_app_data(g_dtls[nn_slot], sctp_pkt, dtls_pkt) {
                let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, dtls_pkt);
            }
        }
        return;
    }

    let total_segs = (wire.len + DTLS_SCTP_SEG_MAX - 1) / DTLS_SCTP_SEG_MAX;
    if total_segs > 256 { return; }
    var seg_idx: i64 = 0;
    var pos:     i64 = 0;
    while seg_idx < total_segs {
        let end = if pos + DTLS_SCTP_SEG_MAX < wire.len {
            pos + DTLS_SCTP_SEG_MAX
        } else {
            wire.len
        };
        let remaining = (total_segs - 1 - seg_idx) as u8;
        var sctp_pkt: u8[>..] = [];
        let seg_tsn = g_dtls[nn_slot].sctp.local_tsn;
        if sctp_build_data_packet(g_dtls[nn_slot].sctp, src_port, dst_port, true, remaining, wire[pos..end], sctp_pkt) {
            if nn_slot < g_sctp_retx.len {
                let _ = sctp_retx_record(g_sctp_retx[nn_slot], g_dtls[nn_slot].sctp, seg_tsn, sctp_pkt, now_ns);
            }
            var dtls_pkt: u8[>..] = [];
            if dtls_encrypt_app_data(g_dtls[nn_slot], sctp_pkt, dtls_pkt) {
                let _ = net::udp_sendto(s.udp_fd, s.peers[peer_idx].host, s.peers[peer_idx].port, dtls_pkt);
            }
        }
        pos = end;
        seg_idx++;
    }
}

fn dtls_flush_sctp_fast_retx(s: Server&, nn_slot: i64, host: const u8[:], rport: i32, now_ns: i64) {
    if s.udp_fd < 0 || nn_slot < 0 || nn_slot >= g_dtls.len || nn_slot >= g_sctp_retx.len { return; }
    if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established { return; }
    var retx_pkt: u8[>..] = [];
    var dtls_pkt: u8[>..] = [];
    var sent:     i32     = 0;
    while sent < 8 && sctp_pop_fast_retx(g_sctp_retx[nn_slot], g_dtls[nn_slot].sctp, now_ns, retx_pkt) {
        dtls_pkt.clear();
        if dtls_encrypt_app_data(g_dtls[nn_slot], retx_pkt, dtls_pkt) {
            let _ = net::udp_sendto(s.udp_fd, host, rport, dtls_pkt);
        }
        sent++;
    }
}

fn dtls_tick_sctp_retx(s: Server&) {
    if s.udp_fd < 0 { return; }
    let now_ns = time_ns();
    var retx_pkt: u8[>..] = [];
    var dtls_pkt: u8[>..] = [];
    for pi in s.peers.len {
        if !s.peers[pi].active || !s.peers[pi].is_nethernet || s.peers[pi].port <= 0 { continue; }
        let nn_slot = s.peers[pi].nn_slot;
        if nn_slot < 0 || nn_slot >= g_dtls.len || nn_slot >= g_sctp_retx.len { continue; }
        if g_dtls[nn_slot].state != DTLS_STATE_ESTABLISHED || !g_dtls[nn_slot].sctp.established { continue; }
        var sent: i32 = 0;
        while sent < 8 && sctp_pop_fast_retx(g_sctp_retx[nn_slot], g_dtls[nn_slot].sctp, now_ns, retx_pkt) {
            dtls_pkt.clear();
            if dtls_encrypt_app_data(g_dtls[nn_slot], retx_pkt, dtls_pkt) {
                let _ = net::udp_sendto(s.udp_fd, s.peers[pi].host, s.peers[pi].port, dtls_pkt);
            }
            sent++;
        }
        while sent < 16 && sctp_pop_rto_retx(g_sctp_retx[nn_slot], g_dtls[nn_slot].sctp, now_ns, retx_pkt) {
            dtls_pkt.clear();
            if dtls_encrypt_app_data(g_dtls[nn_slot], retx_pkt, dtls_pkt) {
                let _ = net::udp_sendto(s.udp_fd, s.peers[pi].host, s.peers[pi].port, dtls_pkt);
            }
            sent++;
        }
    }
}
