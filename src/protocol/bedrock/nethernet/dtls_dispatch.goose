// Pure-Goose DTLS 1.2 Finished Handler & Datagram Dispatch (RFC 6347 + RFC 5246).
namespace bedrock_proto;

import std;
import binary;
import core.auth;
import core.logging;
import protocol.bedrock.nethernet.types;
import protocol.bedrock.nethernet.dtls;
import protocol.bedrock.nethernet.dtls_handshake;

// RFC 6347 s4.1.2.6: 64-bit sliding anti-replay window for epoch-1 DTLS records.
fn dtls_replay_check(sess: DtlsSession&, seq: u64) -> bool {
    if seq > DTLS_MAX_SEQ { return false; }
    if !sess.rx_replay_init { return true; }
    if seq > sess.rx_replay_top { return true; }
    let diff = sess.rx_replay_top - seq;
    if diff >= 64 { return false; }
    let bit: u64 = (1 as u64) << diff;
    return (sess.rx_replay_mask & bit) == 0;
}

fn dtls_replay_commit(sess: DtlsSession&, seq: u64) {
    if !sess.rx_replay_init {
        sess.rx_replay_init = true;
        sess.rx_replay_top = seq;
        sess.rx_replay_mask = 1;
        return;
    }
    if seq > sess.rx_replay_top {
        let shift = seq - sess.rx_replay_top;
        if shift >= 64 {
            sess.rx_replay_mask = 1;
        } else {
            sess.rx_replay_mask = (sess.rx_replay_mask << shift) | 1;
        }
        sess.rx_replay_top = seq;
        return;
    }
    let diff = sess.rx_replay_top - seq;
    if diff < 64 {
        sess.rx_replay_mask |= (1 as u64) << diff;
    }
}

fn dtls_handle_client_finished(
    sess:      DtlsSession&,
    msg_seq:   u16,
    body:      const u8[:],
    reply_out: u8[>..]&,
) -> bool {
    // RFC 6347 s4.2.4: If our Server CCS+Finished flight was lost over UDP and the client
    // retransmits ClientFinished after we reached ESTABLISHED, re-emit with fresh monotonically
    // increasing record sequence numbers only when verify_data matches the established client Finished.
    if sess.state == DTLS_STATE_ESTABLISHED && body.len == DTLS_VERIFY_DATA_LEN {
        if sess.client_fin_vd_set {
            if !dtls_ct_eq(body, sess.client_fin_vd) {
                logging::warn("bedrock", "NetherNet DTLS retransmitted ClientFinished verify_data mismatch");
                return false;
            }
            if sess.server_fin_vd_set {
                if sess.epoch0_tx_seq >= DTLS_MAX_SEQ || sess.tx_seq >= DTLS_MAX_SEQ {
                    sess.close_requested = true;
                    return false;
                }
                // Re-emit CCS on epoch 0 with fresh epoch0_tx_seq and Finished on epoch 1 with fresh tx_seq.
                let saved_epoch = sess.epoch;
                let saved_tx = sess.tx_seq;
                var retx: u8[>..] = [];
                sess.epoch = 0;
                sess.tx_seq = sess.epoch0_tx_seq;
                let ccs: u8[1] = [DTLS_CCS_VALUE];
                dtls_append_plain_record(sess, DTLS_CT_CCS, ccs, retx);
                let next_e0_tx = sess.tx_seq;
                sess.epoch = saved_epoch;
                sess.tx_seq = saved_tx;
                var fin_hs: u8[>..] = [];
                fin_hs.push(DTLS_HS_FINISHED);
                dtls_write_u24be(fin_hs, DTLS_VERIFY_DATA_LEN);
                binary::write_u16be(fin_hs, sess.server_fin_msg_seq);
                dtls_write_u24be(fin_hs, 0);
                dtls_write_u24be(fin_hs, DTLS_VERIFY_DATA_LEN);
                for i in DTLS_VERIFY_DATA_LEN { fin_hs.push(sess.server_fin_vd[i]); }
                if !dtls_encrypt_record(sess, DTLS_CT_HANDSHAKE, fin_hs, retx) {
                    return false;
                }
                sess.epoch0_tx_seq = next_e0_tx;
                reply_out.append(retx);
                return true;
            }
            if sess.server_fin_flight.len > 0 {
                for b in sess.server_fin_flight {
                    reply_out.push(b);
                }
                return true;
            }
        } else if !sess.server_fin_vd_set && sess.server_fin_flight.len > 0 {
            for b in sess.server_fin_flight {
                reply_out.push(b);
            }
            return true;
        } else {
            logging::warn("bedrock", "NetherNet DTLS retransmitted ClientFinished verify_data mismatch");
            return false;
        }
    }
    if sess.state != DTLS_STATE_CCS_RX || !sess.keys_derived || sess.transcript_overflow || body.len != DTLS_VERIFY_DATA_LEN {
        logging::warn("bedrock", "NetherNet DTLS ClientFinished invalid state or length");
        return false;
    }
    if (sess.peer_fp_set && (!sess.client_cert_received || !sess.client_cert_verified))
        || (sess.client_cert_received && !sess.client_cert_verified) {
        logging::warn("bedrock", "NetherNet DTLS ClientFinished rejected: client certificate not verified");
        return false;
    }

    var chash: u8[>..] = [];
    auth::sha256_raw(sess.handshake_transcript, chash);
    if chash.len != 32 { return false; }

    var expected: u8[>..] = [];
    auth::tls12_prf_sha256(sess.master_secret, "client finished", chash, DTLS_VERIFY_DATA_LEN, expected);
    if expected.len != DTLS_VERIFY_DATA_LEN || !dtls_ct_eq(body, expected) {
        logging::warn("bedrock", "NetherNet DTLS ClientFinished verify_data mismatch");
        return false;
    }

    for i in DTLS_VERIFY_DATA_LEN { sess.client_fin_vd[i] = body[i]; }
    sess.client_fin_vd_set = true;

    dtls_append_transcript(sess, DTLS_HS_FINISHED, msg_seq, body);
    if sess.transcript_overflow {
        logging::warn("bedrock", "NetherNet DTLS handshake transcript overflow on Finished");
        return false;
    }

    var shash: u8[>..] = [];
    auth::sha256_raw(sess.handshake_transcript, shash);
    if shash.len != 32 { return false; }

    var server_vd: u8[>..] = [];
    auth::tls12_prf_sha256(sess.master_secret, "server finished", shash, DTLS_VERIFY_DATA_LEN, server_vd);
    if server_vd.len != DTLS_VERIFY_DATA_LEN { return false; }

    if sess.tx_seq >= DTLS_MAX_SEQ {
        sess.close_requested = true;
        return false;
    }
    let prev_epoch = sess.epoch;
    let prev_tx_seq = sess.tx_seq;
    let prev_msg_seq_tx = sess.msg_seq_tx;
    var flight: u8[>..] = [];
    // 1. ChangeCipherSpec (epoch 0)
    let ccs: u8[1] = [DTLS_CCS_VALUE];
    dtls_append_plain_record(sess, DTLS_CT_CCS, ccs, flight);
    sess.epoch0_tx_seq = sess.tx_seq;

    // 2. Advance to epoch 1, tx_seq 0, and send AES-128-GCM encrypted Finished
    sess.epoch = 1;
    sess.tx_seq = 0;

    let mseq = sess.msg_seq_tx;
    sess.msg_seq_tx++;
    sess.server_fin_msg_seq = mseq;
    for i in DTLS_VERIFY_DATA_LEN { sess.server_fin_vd[i] = server_vd[i]; }
    sess.server_fin_vd_set = true;

    var fin_hs: u8[>..] = [];
    fin_hs.push(DTLS_HS_FINISHED);
    dtls_write_u24be(fin_hs, DTLS_VERIFY_DATA_LEN);
    binary::write_u16be(fin_hs, mseq);
    dtls_write_u24be(fin_hs, 0);
    dtls_write_u24be(fin_hs, DTLS_VERIFY_DATA_LEN);
    fin_hs.append(server_vd);

    if !dtls_encrypt_record(sess, DTLS_CT_HANDSHAKE, fin_hs, flight) {
        sess.epoch = prev_epoch;
        sess.tx_seq = prev_tx_seq;
        sess.msg_seq_tx = prev_msg_seq_tx;
        sess.server_fin_vd_set = false;
        return false;
    }

    sess.server_fin_flight.clear();
    if flight.len <= 128 {
        for b in flight { sess.server_fin_flight.push(b); }
    }
    reply_out.append(flight);

    sess.state = DTLS_STATE_ESTABLISHED;
    dtls_f5_release_slot(sess);
    return true;
}

// RFC 6347 s4.2.3 + Flight 5 ordering: per-session bitmap fragment reassembly and strictly
// ascending message_seq delivery with at-most-once handshake message type guards.
const DTLS_F5_MAX_MSGS:     i64 = 4;
const DTLS_F5_REASM_SLOTS:  i64 = 2;
const DTLS_F5_BITMAP_BYTES: i64 = 512; // 512 * 8 = 4096 bytes == DTLS_REASM_CAP

struct DtlsF5Msg {
    valid:    bool       = false,
    msg_type: u8         = 0,
    msg_seq:  u16        = 0,
    body:     u8[..4096] = [],
}

struct DtlsFragReasm {
    active:         bool       = false,
    msg_type:       u8         = 0,
    msg_seq:        u16        = 0,
    total_len:      i64        = 0,
    received_bytes: i64        = 0,
    got_bitmap:     u8[512]    = [0; 512],
    buf:            u8[..4096] = [],
}

struct DtlsFlight5State {
    active:        bool             = false,
    client_random: u8[32]           = [0; 32],
    server_random: u8[32]           = [0; 32],
    next_seq:      u16              = 0,
    has_next_seq:  bool             = false,
    seen_cert:     bool             = false,
    seen_cke:      bool             = false,
    seen_cv:       bool             = false,
    pending_msgs:  DtlsF5Msg[4]     = [DtlsF5Msg {}; 4],
    reasm:         DtlsFragReasm[2] = [DtlsFragReasm {}; 2],
}

struct NnddChReasmSlot {
    active:        bool          = false,
    peer_addr_tag: u8[..72]      = [],
    reasm:         DtlsFragReasm = DtlsFragReasm {},
}

var g_dtls_f5:       DtlsFlight5State[>..] = [];
var g_nndd_f5_zero:  DtlsFlight5State      = DtlsFlight5State {};
var g_nndd_ch_reasm: NnddChReasmSlot[>..]  = [];
var g_nndd_ch_zero:  NnddChReasmSlot       = NnddChReasmSlot {};
var g_dtls_f5_drain: u8[>..]               = [];

fn dtls_frag_reasm_reset(r: DtlsFragReasm&) {
    r.active = false;
    r.msg_type = 0;
    r.msg_seq = 0;
    r.total_len = 0;
    r.received_bytes = 0;
    for i in DTLS_F5_BITMAP_BYTES { r.got_bitmap[i] = 0; }
    r.buf.clear();
}

fn nndd_ch_tag_matches(slot: NnddChReasmSlot&, sess: DtlsSession&) -> bool {
    if slot.peer_addr_tag.len != sess.peer_addr_tag.len { return false; }
    for i in slot.peer_addr_tag.len {
        if slot.peer_addr_tag[i] != sess.peer_addr_tag[i] { return false; }
    }
    return true;
}

fn nndd_ch_reasm_reset_slot(slot: NnddChReasmSlot&) {
    slot.active = false;
    slot.peer_addr_tag.clear();
    dtls_frag_reasm_reset(slot.reasm);
}

fn nndd_ch_reasm_release_slot(sess: DtlsSession&) {
    for i in g_nndd_ch_reasm.len {
        if g_nndd_ch_reasm[i].active && nndd_ch_tag_matches(g_nndd_ch_reasm[i], sess) {
            nndd_ch_reasm_reset_slot(g_nndd_ch_reasm[i]);
            return;
        }
    }
}

fn nndd_ch_reasm_ensure_slot(sess: DtlsSession&) -> i64 {
    for i in g_nndd_ch_reasm.len {
        if g_nndd_ch_reasm[i].active && nndd_ch_tag_matches(g_nndd_ch_reasm[i], sess) {
            return i;
        }
    }
    for i in g_nndd_ch_reasm.len {
        if !g_nndd_ch_reasm[i].active {
            nndd_ch_reasm_reset_slot(g_nndd_ch_reasm[i]);
            g_nndd_ch_reasm[i].active = true;
            for k in sess.peer_addr_tag.len {
                g_nndd_ch_reasm[i].peer_addr_tag.push(sess.peer_addr_tag[k]);
            }
            return i;
        }
    }
    if g_nndd_ch_reasm.len < NN_MAX_PEERS {
        g_nndd_ch_reasm.push(g_nndd_ch_zero);
        let idx = g_nndd_ch_reasm.len - 1;
        g_nndd_ch_reasm[idx].active = true;
        for k in sess.peer_addr_tag.len {
            g_nndd_ch_reasm[idx].peer_addr_tag.push(sess.peer_addr_tag[k]);
        }
        return idx;
    }
    nndd_ch_reasm_reset_slot(g_nndd_ch_reasm[0]);
    g_nndd_ch_reasm[0].active = true;
    for k in sess.peer_addr_tag.len {
        g_nndd_ch_reasm[0].peer_addr_tag.push(sess.peer_addr_tag[k]);
    }
    return 0;
}

fn dtls_frag_reasm_feed(
    r:        DtlsFragReasm&,
    msg_type: u8,
    msg_seq:  u16,
    body_len: i64,
    frag_off: i64,
    frag_len: i64,
    hbody:    const u8[:],
    full_out: u8[>..]&,
) -> bool {
    if body_len <= 0 || body_len > DTLS_REASM_CAP || frag_off < 0 || frag_len <= 0 || frag_len > hbody.len || frag_len > body_len || frag_off > body_len - frag_len {
        return false;
    }
    if !r.active || r.msg_type != msg_type || r.msg_seq != msg_seq || r.total_len != body_len {
        dtls_frag_reasm_reset(r);
        r.active = true;
        r.msg_type = msg_type;
        r.msg_seq = msg_seq;
        r.total_len = body_len;
        for _ in body_len { r.buf.push(0); }
    }
    for fi in frag_len {
        let pos = frag_off + fi;
        let bidx = pos >> 3;
        let bmask: u8 = (1 as u8) << ((pos & 7) as u8);
        if (r.got_bitmap[bidx] & bmask) != 0 && r.buf[pos] != hbody[fi] {
            return false;
        }
    }
    for fi in frag_len {
        let pos = frag_off + fi;
        r.buf[pos] = hbody[fi];
        let bidx = pos >> 3;
        let bmask: u8 = (1 as u8) << ((pos & 7) as u8);
        if (r.got_bitmap[bidx] & bmask) == 0 {
            r.got_bitmap[bidx] = r.got_bitmap[bidx] | bmask;
            r.received_bytes++;
        }
    }
    if r.received_bytes >= r.total_len {
        full_out.clear();
        for fi in r.total_len { full_out.push(r.buf[fi]); }
        dtls_frag_reasm_reset(r);
        return true;
    }
    return false;
}

fn dtls_f5_matches_session(st: DtlsFlight5State&, sess: DtlsSession&) -> bool {
    for i in 32 {
        if st.client_random[i] != sess.client_random[i] || st.server_random[i] != sess.server_random[i] {
            return false;
        }
    }
    return true;
}

fn dtls_f5_reset_slot(st: DtlsFlight5State&) {
    st.active = false;
    st.next_seq = 0;
    st.has_next_seq = false;
    st.seen_cert = false;
    st.seen_cke = false;
    st.seen_cv = false;
    for i in DTLS_F5_MAX_MSGS {
        st.pending_msgs[i].valid = false;
        st.pending_msgs[i].msg_type = 0;
        st.pending_msgs[i].msg_seq = 0;
        st.pending_msgs[i].body.clear();
    }
    for i in DTLS_F5_REASM_SLOTS {
        dtls_frag_reasm_reset(st.reasm[i]);
    }
}

fn dtls_f5_find_slot(sess: DtlsSession&) -> i64 {
    for i in g_dtls_f5.len {
        if g_dtls_f5[i].active && dtls_f5_matches_session(g_dtls_f5[i], sess) {
            return i;
        }
    }
    return -1;
}

fn dtls_f5_release_slot(sess: DtlsSession&) {
    let idx = dtls_f5_find_slot(sess);
    if idx >= 0 {
        dtls_f5_reset_slot(g_dtls_f5[idx]);
    }
}

fn dtls_f5_ensure_slot(sess: DtlsSession&) -> i64 {
    let existing = dtls_f5_find_slot(sess);
    if existing >= 0 { return existing; }
    for i in g_dtls_f5.len {
        if !g_dtls_f5[i].active {
            dtls_f5_reset_slot(g_dtls_f5[i]);
            g_dtls_f5[i].active = true;
            for k in 32 {
                g_dtls_f5[i].client_random[k] = sess.client_random[k];
                g_dtls_f5[i].server_random[k] = sess.server_random[k];
            }
            return i;
        }
    }
    if g_dtls_f5.len < NN_MAX_PEERS {
        g_dtls_f5.push(g_nndd_f5_zero);
        let idx = g_dtls_f5.len - 1;
        g_dtls_f5[idx].active = true;
        for k in 32 {
            g_dtls_f5[idx].client_random[k] = sess.client_random[k];
            g_dtls_f5[idx].server_random[k] = sess.server_random[k];
        }
        return idx;
    }
    // Reuse slot 0 if all slots are full.
    dtls_f5_reset_slot(g_dtls_f5[0]);
    g_dtls_f5[0].active = true;
    for k in 32 {
        g_dtls_f5[0].client_random[k] = sess.client_random[k];
        g_dtls_f5[0].server_random[k] = sess.server_random[k];
    }
    return 0;
}

fn dtls_f5_type_seen(st: DtlsFlight5State&, msg_type: u8) -> bool {
    if msg_type == DTLS_HS_CERTIFICATE { return st.seen_cert; }
    if msg_type == DTLS_HS_CLIENT_KEY_EXCHANGE { return st.seen_cke; }
    if msg_type == DTLS_HS_CERTIFICATE_VERIFY { return st.seen_cv; }
    return true;
}

fn dtls_f5_mark_type_seen(st: DtlsFlight5State&, msg_type: u8) {
    if msg_type == DTLS_HS_CERTIFICATE { st.seen_cert = true; }
    else if msg_type == DTLS_HS_CLIENT_KEY_EXCHANGE { st.seen_cke = true; }
    else if msg_type == DTLS_HS_CERTIFICATE_VERIFY { st.seen_cv = true; }
}

fn dtls_f5_deliver_one(
    sess:      DtlsSession&,
    slot:      i64,
    msg_type:  u8,
    msg_seq:   u16,
    hbody:     const u8[:],
    reply_out: u8[>..]&,
) -> bool {
    if msg_seq >= 64 || dtls_f5_type_seen(g_dtls_f5[slot], msg_type) {
        return false;
    }
    let bit: u64 = (1 as u64) << msg_seq;
    if (sess.rx_msg_seq_mask & bit) != 0 {
        return false;
    }
    var ok = false;
    if msg_type == DTLS_HS_CERTIFICATE {
        ok = dtls_handle_client_certificate(sess, msg_seq, hbody, reply_out);
    } else if msg_type == DTLS_HS_CLIENT_KEY_EXCHANGE {
        ok = dtls_handle_client_key_exchange(sess, msg_seq, hbody);
    } else if msg_type == DTLS_HS_CERTIFICATE_VERIFY {
        ok = dtls_handle_client_cert_verify(sess, msg_seq, hbody, reply_out);
    }
    if ok {
        sess.rx_msg_seq_mask |= bit;
        dtls_f5_mark_type_seen(g_dtls_f5[slot], msg_type);
        g_dtls_f5[slot].next_seq = msg_seq + 1;
        g_dtls_f5[slot].has_next_seq = true;
    }
    return ok;
}

fn dtls_f5_drain_buffered(sess: DtlsSession&, slot: i64, reply_out: u8[>..]&) {
    var progress = true;
    while progress && !sess.close_requested && sess.state == DTLS_STATE_HELLO_SENT {
        progress = false;
        for i in DTLS_F5_MAX_MSGS {
            if !g_dtls_f5[slot].pending_msgs[i].valid { continue; }
            let pseq = g_dtls_f5[slot].pending_msgs[i].msg_seq;
            if g_dtls_f5[slot].has_next_seq && pseq != g_dtls_f5[slot].next_seq {
                continue;
            }
            let ptype = g_dtls_f5[slot].pending_msgs[i].msg_type;
            g_dtls_f5_drain.clear();
            for k in g_dtls_f5[slot].pending_msgs[i].body.len {
                g_dtls_f5_drain.push(g_dtls_f5[slot].pending_msgs[i].body[k]);
            }
            g_dtls_f5[slot].pending_msgs[i].valid = false;
            g_dtls_f5[slot].pending_msgs[i].body.clear();
            if dtls_f5_deliver_one(sess, slot, ptype, pseq, g_dtls_f5_drain, reply_out) {
                progress = true;
            }
            break;
        }
    }
}

fn nndd_f5_is_pending(st: DtlsFlight5State&, msg_type: u8, msg_seq: u16) -> bool {
    for i in DTLS_F5_MAX_MSGS {
        if st.pending_msgs[i].valid
            && (st.pending_msgs[i].msg_seq == msg_seq || st.pending_msgs[i].msg_type == msg_type) {
            return true;
        }
    }
    return false;
}

fn dtls_dispatch_handshake_msg(
    sess:      DtlsSession&,
    msg_type:  u8,
    msg_seq:   u16,
    hbody:     const u8[:],
    reply_out: u8[>..]&,
) {
    if msg_type == DTLS_HS_CLIENT_HELLO {
        if msg_seq >= 63 { return; }
        let was_hello = sess.state == DTLS_STATE_HELLO_SENT;
        if dtls_handle_client_hello(sess, msg_seq, hbody, reply_out) && sess.state == DTLS_STATE_HELLO_SENT && !was_hello {
            nndd_ch_reasm_release_slot(sess);
            let slot = dtls_f5_ensure_slot(sess);
            if !g_dtls_f5[slot].has_next_seq {
                g_dtls_f5[slot].next_seq = msg_seq + 1;
                g_dtls_f5[slot].has_next_seq = true;
            }
        }
        return;
    }
    if sess.state != DTLS_STATE_HELLO_SENT || msg_seq >= 64 {
        return;
    }
    if msg_type != DTLS_HS_CLIENT_KEY_EXCHANGE && msg_type != DTLS_HS_CERTIFICATE && msg_type != DTLS_HS_CERTIFICATE_VERIFY {
        return;
    }
    // Deduplicate Flight 5 handshake messages by msg_seq and enforce at-most-once message types.
    let bit: u64 = (1 as u64) << msg_seq;
    if (sess.rx_msg_seq_mask & bit) != 0 {
        return;
    }
    let slot = dtls_f5_ensure_slot(sess);
    if dtls_f5_type_seen(g_dtls_f5[slot], msg_type) {
        return;
    }
    if g_dtls_f5[slot].has_next_seq && msg_seq < g_dtls_f5[slot].next_seq {
        return;
    }

    // Buffer out-of-order Flight 5 messages (e.g. ClientKeyExchange arriving ahead of Certificate)
    // so transcript hashing and EMS key derivation occur strictly in ascending msg_seq order.
    var must_buffer = g_dtls_f5[slot].has_next_seq && msg_seq > g_dtls_f5[slot].next_seq;
    if !must_buffer && !g_dtls_f5[slot].has_next_seq {
        if msg_type == DTLS_HS_CLIENT_KEY_EXCHANGE && sess.peer_fp_set && !sess.client_cert_received && msg_seq > 0 {
            g_dtls_f5[slot].next_seq = msg_seq - 1;
            g_dtls_f5[slot].has_next_seq = true;
            must_buffer = true;
        } else if msg_type == DTLS_HS_CERTIFICATE_VERIFY && !sess.keys_derived {
            must_buffer = true;
        }
    }

    if must_buffer {
        if hbody.len > DTLS_REASM_CAP { return; }
        var free_i: i64 = -1;
        for i in DTLS_F5_MAX_MSGS {
            if g_dtls_f5[slot].pending_msgs[i].valid {
                if g_dtls_f5[slot].pending_msgs[i].msg_seq == msg_seq
                    || g_dtls_f5[slot].pending_msgs[i].msg_type == msg_type {
                    return;
                }
            } else if free_i < 0 {
                free_i = i;
            }
        }
        if free_i >= 0 {
            g_dtls_f5[slot].pending_msgs[free_i].valid = true;
            g_dtls_f5[slot].pending_msgs[free_i].msg_type = msg_type;
            g_dtls_f5[slot].pending_msgs[free_i].msg_seq = msg_seq;
            g_dtls_f5[slot].pending_msgs[free_i].body.clear();
            for k in hbody.len {
                g_dtls_f5[slot].pending_msgs[free_i].body.push(hbody[k]);
            }
        }
        return;
    }

    if dtls_f5_deliver_one(sess, slot, msg_type, msg_seq, hbody, reply_out) {
        dtls_f5_drain_buffered(sess, slot, reply_out);
    }
    if sess.close_requested {
        dtls_f5_release_slot(sess);
    }
}

// --- Public DTLS 1.2 Datagram Processing ---

fn dtls_handle_datagram_from(
    sess:         DtlsSession&,
    host:         const u8[:],
    port:         i32,
    data:         const u8[:],
    reply_out:    u8[>..]&,
    app_data_out: u8[>..]&,
) -> bool {
    dtls_set_peer_addr_tag(sess, host, port);
    return dtls_handle_datagram(sess, data, reply_out, app_data_out);
}

fn dtls_handle_datagram(
    sess:         DtlsSession&,
    data:         const u8[:],
    reply_out:    u8[>..]&,
    app_data_out: u8[>..]&,
) -> bool {
    reply_out.clear();
    app_data_out.clear();
    if data.len < DTLS_RECORD_HDR_LEN { return false; }

    var rec_off: i64  = 0;
    var handled: bool = false;
    while rec_off + DTLS_RECORD_HDR_LEN <= data.len {
        let ct = data[rec_off];
        if ct != DTLS_CT_CCS && ct != DTLS_CT_ALERT && ct != DTLS_CT_HANDSHAKE && ct != DTLS_CT_APP_DATA {
            return handled;
        }
        let ver_maj = data[rec_off + 1];
        let ver_min = data[rec_off + 2];
        if ver_maj != DTLS_VER_MAJOR || (ver_min != DTLS_VER_MINOR && ver_min != DTLS_VER10_MINOR) {
            return handled;
        }
        let rec_epoch, ok_ep = binary::read_u16be(data, rec_off + 3);
        let rec_seq, ok_sq = dtls_read_u48be(data, rec_off + 5);
        let rec_len_u16, ok_rl = binary::read_u16be(data, rec_off + 11);
        if !ok_ep || !ok_sq || !ok_rl { return handled; }
        let rec_len = rec_len_u16 as i64;
        if rec_epoch == 0 && rec_len > 16384 { return handled; }
        if rec_len > 18432 { return handled; }
        if rec_off + DTLS_RECORD_HDR_LEN + rec_len > data.len { return handled; }

        let frag = data[rec_off + DTLS_RECORD_HDR_LEN..rec_off + DTLS_RECORD_HDR_LEN + rec_len];
        rec_off += DTLS_RECORD_HDR_LEN + rec_len;

        if rec_epoch == 0 {
            if rec_len == 0 || ct == DTLS_CT_APP_DATA {
                continue;
            }
            if ct == DTLS_CT_ALERT {
                handled = true;
                // Ignore spoofed plaintext epoch-0 alerts once client has switched to epoch 1.
                if sess.state >= DTLS_STATE_CCS_RX {
                    continue;
                }
                if frag.len == 2 {
                    let level = frag[0];
                    let desc = frag[1];
                    var alog: u8[>..] = [];
                    format(alog, "NetherNet DTLS Alert (epoch 0): level=", level as i32, ", desc=", desc as i32);
                    logging::warn("bedrock", alog);
                    if desc == DTLS_ALERT_CLOSE_NOTIFY || level == DTLS_ALERT_LEVEL_FATAL {
                        sess.close_requested = true;
                        nndd_ch_reasm_release_slot(sess);
                        dtls_f5_release_slot(sess);
                        break;
                    }
                }
            } else if ct == DTLS_CT_CCS {
                handled = true;
                if frag.len == 1 && frag[0] == DTLS_CCS_VALUE && sess.state == DTLS_STATE_HELLO_SENT && sess.keys_derived {
                    if (sess.peer_fp_set && (!sess.client_cert_received || !sess.client_cert_verified))
                        || (sess.client_cert_received && !sess.client_cert_verified) {
                        logging::warn("bedrock", "NetherNet DTLS CCS rejected: missing or unverified client Certificate/CertificateVerify");
                        dtls_send_fatal_alert(sess, DTLS_ALERT_HANDSHAKE_FAILURE, reply_out);
                        sess.close_requested = true;
                        dtls_f5_release_slot(sess);
                        break;
                    }
                    sess.state = DTLS_STATE_CCS_RX;
                    sess.rx_seq = 0;
                    sess.rx_replay_init = false;
                    sess.rx_replay_top = 0;
                    sess.rx_replay_mask = 0;
                    dtls_f5_release_slot(sess);
                }
            } else if ct == DTLS_CT_HANDSHAKE {
                if frag.len < DTLS_HS_HDR_LEN {
                    continue;
                }
                // Reject out-of-state plaintext epoch-0 handshake records once ChangeCipherSpec has been received.
                if sess.state >= DTLS_STATE_CCS_RX {
                    handled = true;
                    continue;
                }
                var hoff: i64 = 0;
                while hoff + DTLS_HS_HDR_LEN <= frag.len {
                    let msg_type = frag[hoff];
                    let body_len, ok_bl = dtls_read_u24be(frag, hoff + 1);
                    let msg_seq, ok_ms = binary::read_u16be(frag, hoff + 4);
                    let frag_off, ok_fo = dtls_read_u24be(frag, hoff + 6);
                    let frag_len, ok_fl = dtls_read_u24be(frag, hoff + 9);
                    if !ok_bl || !ok_ms || !ok_fo || !ok_fl { break; }
                    if hoff + DTLS_HS_HDR_LEN + frag_len > frag.len { break; }
                    let hbody = frag[hoff + DTLS_HS_HDR_LEN..hoff + DTLS_HS_HDR_LEN + frag_len];
                    hoff += DTLS_HS_HDR_LEN + frag_len;
                    handled = true;

                    if frag_off != 0 || frag_len != body_len {
                        // Bitmap-based out-of-order reassembly for fragmented DTLS handshake messages.
                        if sess.state >= DTLS_STATE_CCS_RX {
                            continue;
                        }
                        if body_len <= 0 || body_len > DTLS_REASM_CAP || frag_off < 0 || frag_len <= 0 || frag_len > body_len || frag_off > body_len - frag_len {
                            continue;
                        }
                        if msg_type == DTLS_HS_CLIENT_HELLO {
                            if msg_seq >= 63 { continue; }
                            let ch_slot = nndd_ch_reasm_ensure_slot(sess);
                            var full_ch: u8[>..] = [];
                            if dtls_frag_reasm_feed(g_nndd_ch_reasm[ch_slot].reasm, msg_type, msg_seq, body_len, frag_off, frag_len, hbody, full_ch) {
                                nndd_ch_reasm_reset_slot(g_nndd_ch_reasm[ch_slot]);
                                dtls_dispatch_handshake_msg(sess, msg_type, msg_seq, full_ch, reply_out);
                                if sess.close_requested { break; }
                            }
                            continue;
                        }
                        if sess.state != DTLS_STATE_HELLO_SENT || msg_seq >= 64 {
                            continue;
                        }
                        if msg_type != DTLS_HS_CERTIFICATE && msg_type != DTLS_HS_CLIENT_KEY_EXCHANGE && msg_type != DTLS_HS_CERTIFICATE_VERIFY {
                            continue;
                        }
                        let seen_bit: u64 = (1 as u64) << msg_seq;
                        if (sess.rx_msg_seq_mask & seen_bit) != 0 {
                            continue;
                        }
                        let slot = dtls_f5_ensure_slot(sess);
                        if dtls_f5_type_seen(g_dtls_f5[slot], msg_type) {
                            continue;
                        }
                        if g_dtls_f5[slot].has_next_seq && msg_seq < g_dtls_f5[slot].next_seq {
                            continue;
                        }
                        if nndd_f5_is_pending(g_dtls_f5[slot], msg_type, msg_seq) {
                            continue;
                        }
                        var rslot: i64 = -1;
                        for ri in DTLS_F5_REASM_SLOTS {
                            if g_dtls_f5[slot].reasm[ri].active
                                && g_dtls_f5[slot].reasm[ri].msg_type == msg_type
                                && g_dtls_f5[slot].reasm[ri].msg_seq == msg_seq
                                && g_dtls_f5[slot].reasm[ri].total_len == body_len {
                                rslot = ri;
                                break;
                            }
                        }
                        if rslot < 0 {
                            for ri in DTLS_F5_REASM_SLOTS {
                                if !g_dtls_f5[slot].reasm[ri].active {
                                    rslot = ri;
                                    break;
                                }
                            }
                        }
                        if rslot < 0 { rslot = 0; }
                        var full_hs: u8[>..] = [];
                        if dtls_frag_reasm_feed(g_dtls_f5[slot].reasm[rslot], msg_type, msg_seq, body_len, frag_off, frag_len, hbody, full_hs) {
                            dtls_dispatch_handshake_msg(sess, msg_type, msg_seq, full_hs, reply_out);
                            if sess.close_requested { break; }
                        }
                        continue;
                    }
                    if body_len == 0 {
                        continue;
                    }
                    dtls_dispatch_handshake_msg(sess, msg_type, msg_seq, hbody, reply_out);
                    if sess.close_requested { break; }
                }
                if sess.close_requested {
                    nndd_ch_reasm_release_slot(sess);
                    break;
                }
            }
        } else {
            if rec_epoch != 1 || ver_min != DTLS_VER_MINOR || !sess.keys_derived || sess.state < DTLS_STATE_CCS_RX {
                continue;
            }
            if ct != DTLS_CT_ALERT && ct != DTLS_CT_HANDSHAKE && ct != DTLS_CT_APP_DATA {
                continue;
            }
            if ct == DTLS_CT_APP_DATA && sess.state != DTLS_STATE_ESTABLISHED {
                continue;
            }
            if frag.len < 24 {
                continue;
            }
            handled = true;
            if !dtls_replay_check(sess, rec_seq) {
                continue;
            }
            var plain: u8[>..] = [];
            if !dtls_decrypt_record(sess, ct, ver_maj, ver_min, rec_epoch, rec_seq, frag, plain) {
                var dlog: u8[>..] = [];
                format(dlog, "NetherNet DTLS decrypt failed: ct=", ct as i32, ", epoch=", rec_epoch, ", seq=", rec_seq, ", len=", frag.len);
                logging::warn("bedrock", dlog);
                continue;
            }
            if plain.len > 16384 {
                continue;
            }
            if ct == DTLS_CT_APP_DATA && app_data_out.len > 0 {
                // Single-buffer dispatch API cannot return two SCTP packets without corrupting framing;
                // drop without marking replay so peer SCTP retransmission delivers it cleanly.
                logging::warn("bedrock", "NetherNet DTLS coalesced APP_DATA record deferred to retransmit");
                continue;
            }
            dtls_replay_commit(sess, rec_seq);
            if rec_seq >= sess.rx_seq {
                sess.rx_seq = rec_seq + 1;
            }
            if ct == DTLS_CT_ALERT {
                if plain.len == 2 {
                    let level = plain[0];
                    let desc = plain[1];
                    var alog: u8[>..] = [];
                    format(alog, "NetherNet DTLS Alert (epoch ", rec_epoch, "): level=", level as i32, ", desc=", desc as i32);
                    logging::warn("bedrock", alog);
                    if desc == DTLS_ALERT_CLOSE_NOTIFY || level == DTLS_ALERT_LEVEL_FATAL {
                        sess.close_requested = true;
                        dtls_f5_release_slot(sess);
                        break;
                    }
                }
            } else if ct == DTLS_CT_HANDSHAKE {
                if plain.len >= DTLS_HS_HDR_LEN {
                    let msg_type = plain[0];
                    let body_len, ok_bl = dtls_read_u24be(plain, 1);
                    let msg_seq, ok_ms = binary::read_u16be(plain, 4);
                    let frag_off, ok_fo = dtls_read_u24be(plain, 6);
                    let frag_len, ok_fl = dtls_read_u24be(plain, 9);
                    if ok_bl && ok_ms && ok_fo && ok_fl && frag_off == 0 && frag_len == body_len && DTLS_HS_HDR_LEN + frag_len == plain.len {
                        if msg_type == DTLS_HS_FINISHED {
                            let _ = dtls_handle_client_finished(sess, msg_seq, plain[DTLS_HS_HDR_LEN..DTLS_HS_HDR_LEN + frag_len], reply_out);
                            if sess.close_requested { break; }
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
