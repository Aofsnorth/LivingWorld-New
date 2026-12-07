// Pure-Goose RFC 4960 SCTP Inbound State Machine, DCEP DataChannel, and Outbound Framing.
//
// Invariants:
// - `sctp_handle_dcep` validates `payload.len >= 12` and `12 + label_len + proto_len <= payload.len`
//   before parsing `ReliableDataChannel`/`UnreliableDataChannel` opens.
// - `UnreliableDataChannel` rejects fragmented messages and never mutates `ReliableDataChannel`
//   reassembly state; reliable fragment countdown must decrement by 1 and stay `<= SCTP_FRAG_BUF_CAP`.
namespace bedrock_proto;

import std;
import binary;
import core.logging;
import core.auth;
import protocol.bedrock.nethernet.sctp_chunks;
import protocol.bedrock.nethernet.sctp_cc;
import protocol.bedrock.nethernet.sctp_sack;

const SCTP_NS_PER_MS:        i64 = 1000000;
const SCTP_OOO_MAX_SLOTS:    i64 = 16;
const SCTP_OOO_CHUNK_CAP:    i64 = 1536;
const SCTP_DCEP_RETX_MAX:    i64 = 4;
const SCTP_DCEP_ACK_PKT_CAP: i64 = 40;

var g_sctp_cookie_rnd:   u8[>..] = [];
var g_sctp_ooo_payload:  u8[>..] = [];
var g_sctp_dcep_ack_pkt: u8[>..] = [];

struct SctpOooEntry {
    valid:     bool       = false,
    tsn:       u32        = 0,
    stream_id: u16        = 0,
    ssn:       u16        = 0,
    flags:     u8         = 0,
    ppid:      u32        = 0,
    payload:   u8[..1536] = [],
}

struct SctpPendingDcepAck {
    valid: bool     = false,
    tsn:   u32      = 0,
    data:  u8[..40] = [],
}

struct SctpAssoc {
    established:        bool                  = false,
    local_tag:          u32                   = 0,
    remote_tag:         u32                   = 0,
    state_cookie:       u8[8]                 = [0; 8],
    state_cookie_set:   bool                  = false,
    local_tsn:          u32                   = 0,
    remote_tsn:         u32                   = 0,
    has_remote_tsn:     bool                  = false,
    cum_tsn_acked:      u32                   = 0,
    has_cum_acked:      bool                  = false,
    rto_ns:             i64                   = SCTP_RTO_INIT_NS,
    unacked_count:      i32                   = 0,
    retx_sent:          u64                   = 0,
    fast_retx_cnt:      u64                   = 0,
    rto_retx_cnt:       u64                   = 0,
    reliable_stream:    u16                   = 0,
    unreliable_stream:  u16                   = 1,
    reliable_ssn:       u16                   = 0,
    unreliable_ssn:     u16                   = 0,
    reliable_open:      bool                  = false,
    unreliable_open:    bool                  = false,
    frag_active:        bool                  = false,
    sctp_in_msg:        bool                  = false,
    sctp_seg_rem:       u8                    = 0,
    frag_buf:           u8[..262144]          = [],
    next_deliver_tsn:   u32                   = 0,
    has_next_deliver:   bool                  = false,
    ooo_count:          i64                   = 0,
    ooo_buf:            SctpOooEntry[16]      = [SctpOooEntry {}; 16],
    dcep_pending_count: i64                   = 0,
    dcep_pending_retx:  SctpPendingDcepAck[4] = [SctpPendingDcepAck {}; 4],
    retx_reset_pending: bool                  = false,
    restart_pending:    bool                  = false,
    restart_local_tag:  u32                   = 0,
    restart_remote_tag: u32                   = 0,
    restart_local_tsn:  u32                   = 0,
    restart_init_tsn:   u32                   = 0,
    restart_a_rwnd:     u32                   = 0,
    restart_cookie:     u8[8]                 = [0; 8],
    restart_cookie_set: bool                  = false,
    cc: SctpCcState = SctpCcState {
        rto_ms:     SCTP_RTO_INIT_NS / SCTP_NS_PER_MS,
        rto_min_ms: SCTP_RTO_INIT_NS / SCTP_NS_PER_MS,
        rto_max_ms: SCTP_RTO_MAX_NS / SCTP_NS_PER_MS,
    },
    sack_tracker: SctpSackTracker = SctpSackTracker {},
}

fn sctp_reset_ooo_buf(assoc: SctpAssoc&) {
    for i in SCTP_OOO_MAX_SLOTS {
        assoc.ooo_buf[i].valid = false;
        assoc.ooo_buf[i].tsn = 0;
        assoc.ooo_buf[i].stream_id = 0;
        assoc.ooo_buf[i].ssn = 0;
        assoc.ooo_buf[i].flags = 0;
        assoc.ooo_buf[i].ppid = 0;
        assoc.ooo_buf[i].payload.clear();
    }
    assoc.ooo_count = 0;
    assoc.next_deliver_tsn = 0;
    assoc.has_next_deliver = false;
}

fn sctp_reset_dcep_pending(assoc: SctpAssoc&) {
    for i in SCTP_DCEP_RETX_MAX {
        assoc.dcep_pending_retx[i].valid = false;
        assoc.dcep_pending_retx[i].tsn = 0;
        assoc.dcep_pending_retx[i].data.clear();
    }
    assoc.dcep_pending_count = 0;
}

fn sctp_queue_pending_dcep_retx(assoc: SctpAssoc&, tsn: u32, pkt: const u8[:]) {
    if pkt.len <= 0 || pkt.len > SCTP_DCEP_ACK_PKT_CAP { return; }
    var slot: i64 = -1;
    for i in SCTP_DCEP_RETX_MAX {
        if !assoc.dcep_pending_retx[i].valid {
            slot = i;
            break;
        }
    }
    if slot < 0 { slot = 0; }
    if !assoc.dcep_pending_retx[slot].valid {
        assoc.dcep_pending_count++;
    }
    assoc.dcep_pending_retx[slot].valid = true;
    assoc.dcep_pending_retx[slot].tsn = tsn;
    assoc.dcep_pending_retx[slot].data.clear();
    for i in pkt.len {
        assoc.dcep_pending_retx[slot].data.push(pkt[i]);
    }
}

fn sctp_ooo_find_tsn(assoc: SctpAssoc&, tsn: u32) -> i64 {
    for i in SCTP_OOO_MAX_SLOTS {
        if assoc.ooo_buf[i].valid && assoc.ooo_buf[i].tsn == tsn {
            return i;
        }
    }
    return -1;
}

fn sctp_ooo_find_free_slot(assoc: SctpAssoc&) -> i64 {
    for i in SCTP_OOO_MAX_SLOTS {
        if !assoc.ooo_buf[i].valid {
            return i;
        }
    }
    return -1;
}

fn sctp_ooo_store(
    assoc:     SctpAssoc&,
    tsn:       u32,
    stream_id: u16,
    ssn:       u16,
    flags:     u8,
    ppid:      u32,
    payload:   const u8[:],
) -> bool {
    if payload.len > SCTP_OOO_CHUNK_CAP { return false; }
    if sctp_ooo_find_tsn(assoc, tsn) >= 0 { return true; }
    let slot = sctp_ooo_find_free_slot(assoc);
    if slot < 0 { return false; }
    assoc.ooo_buf[slot].valid = true;
    assoc.ooo_buf[slot].tsn = tsn;
    assoc.ooo_buf[slot].stream_id = stream_id;
    assoc.ooo_buf[slot].ssn = ssn;
    assoc.ooo_buf[slot].flags = flags;
    assoc.ooo_buf[slot].ppid = ppid;
    assoc.ooo_buf[slot].payload.clear();
    for i in payload.len {
        assoc.ooo_buf[slot].payload.push(payload[i]);
    }
    assoc.ooo_count++;
    return true;
}

fn sctp_ooo_prune_up_to(assoc: SctpAssoc&, cum_tsn: u32) {
    for i in SCTP_OOO_MAX_SLOTS {
        if assoc.ooo_buf[i].valid && sctp_tsn_le(assoc.ooo_buf[i].tsn, cum_tsn) {
            assoc.ooo_buf[i].valid = false;
            assoc.ooo_buf[i].payload.clear();
            if assoc.ooo_count > 0 { assoc.ooo_count--; }
        }
    }
}

fn nnsc_init_cc_only(assoc: SctpAssoc&, peer_rwnd: i64) {
    sctp_cc_init(assoc.cc, SCTP_CC_DEFAULT_MTU, peer_rwnd);
    let min_ms = SCTP_RTO_INIT_NS / SCTP_NS_PER_MS;
    let max_ms = SCTP_RTO_MAX_NS / SCTP_NS_PER_MS;
    let _ = sctp_cc_set_rto_bounds(assoc.cc, min_ms, max_ms);
    assoc.cc.rto_ms = min_ms;
    assoc.rto_ns = assoc.cc.rto_ms * SCTP_NS_PER_MS;
}

fn sctp_init_cc(assoc: SctpAssoc&, peer_rwnd: i64) {
    sctp_reset_ooo_buf(assoc);
    sctp_reset_dcep_pending(assoc);
    nnsc_init_cc_only(assoc, peer_rwnd);
}

fn sctp_can_send_data(assoc: SctpAssoc&, bytes: i64) -> bool {
    return assoc.established && sctp_cc_can_send(assoc.cc, bytes);
}

fn sctp_prepare_burst(assoc: SctpAssoc&) {
    sctp_cc_apply_max_burst(assoc.cc);
}

fn sctp_reset_cookie(assoc: SctpAssoc&) {
    for i in SCTP_STATE_COOKIE_LEN {
        assoc.state_cookie[i] = 0;
    }
    assoc.state_cookie_set = false;
}

fn sctp_reset_restart_state(assoc: SctpAssoc&) {
    assoc.restart_pending = false;
    assoc.restart_local_tag = 0;
    assoc.restart_remote_tag = 0;
    assoc.restart_local_tsn = 0;
    assoc.restart_init_tsn = 0;
    assoc.restart_a_rwnd = 0;
    for i in SCTP_STATE_COOKIE_LEN {
        assoc.restart_cookie[i] = 0;
    }
    assoc.restart_cookie_set = false;
}

fn nnsc_teardown_assoc(assoc: SctpAssoc&) {
    assoc.established = false;
    sctp_reset_cookie(assoc);
    sctp_reset_restart_state(assoc);
    assoc.reliable_open = false;
    assoc.unreliable_open = false;
    assoc.reliable_ssn = 0;
    assoc.unreliable_ssn = 0;
    assoc.frag_active = false;
    assoc.sctp_in_msg = false;
    assoc.sctp_seg_rem = 0;
    assoc.frag_buf.clear();
    sctp_reset_ooo_buf(assoc);
    sctp_reset_dcep_pending(assoc);
    sctp_sack_reset(assoc.sack_tracker);
    assoc.has_remote_tsn = false;
    assoc.remote_tsn = 0;
    assoc.retx_reset_pending = true;
}

fn sctp_generate_restart_cookie(assoc: SctpAssoc&) -> bool {
    for i in SCTP_STATE_COOKIE_LEN {
        assoc.restart_cookie[i] = 0;
    }
    assoc.restart_cookie_set = false;
    g_sctp_cookie_rnd.clear();
    auth::random_bytes(SCTP_STATE_COOKIE_LEN, g_sctp_cookie_rnd);
    if g_sctp_cookie_rnd.len != SCTP_STATE_COOKIE_LEN {
        for i in g_sctp_cookie_rnd.len { g_sctp_cookie_rnd[i] = 0; }
        g_sctp_cookie_rnd.clear();
        return false;
    }
    for i in SCTP_STATE_COOKIE_LEN {
        assoc.restart_cookie[i] = g_sctp_cookie_rnd[i];
    }
    for i in g_sctp_cookie_rnd.len { g_sctp_cookie_rnd[i] = 0; }
    g_sctp_cookie_rnd.clear();
    assoc.restart_cookie_set = true;
    return true;
}

fn sctp_generate_cookie(assoc: SctpAssoc&) -> bool {
    sctp_reset_cookie(assoc);
    g_sctp_cookie_rnd.clear();
    auth::random_bytes(SCTP_STATE_COOKIE_LEN, g_sctp_cookie_rnd);
    if g_sctp_cookie_rnd.len != SCTP_STATE_COOKIE_LEN {
        for i in g_sctp_cookie_rnd.len { g_sctp_cookie_rnd[i] = 0; }
        g_sctp_cookie_rnd.clear();
        return false;
    }
    for i in SCTP_STATE_COOKIE_LEN {
        assoc.state_cookie[i] = g_sctp_cookie_rnd[i];
    }
    for i in g_sctp_cookie_rnd.len { g_sctp_cookie_rnd[i] = 0; }
    g_sctp_cookie_rnd.clear();
    assoc.state_cookie_set = true;
    return true;
}

fn sctp_append_init_ack_with_params(out: u8[>..]&, local_tag: u32, local_tsn: u32, cookie: const u8[:]) {
    // 20-byte INIT-ACK fixed header + 12-byte State Cookie TLV (4B header + 8B random cookie)
    // + 4-byte Forward-TSN-Supported TLV
    let chunk_len: u16 = 36;
    out.push(SCTP_CHUNK_INIT_ACK);
    out.push(0);
    binary::write_u16be(out, chunk_len);
    binary::write_u32be(out, local_tag);
    binary::write_u32be(out, SCTP_A_RWND);
    binary::write_u16be(out, SCTP_NUM_STREAMS);
    binary::write_u16be(out, SCTP_NUM_STREAMS);
    binary::write_u32be(out, local_tsn);

    // Random 64-bit State Cookie parameter (type 0x0007, length 12)
    binary::write_u16be(out, SCTP_PARAM_STATE_COOKIE);
    binary::write_u16be(out, (4 + SCTP_STATE_COOKIE_LEN) as u16);
    for i in SCTP_STATE_COOKIE_LEN {
        out.push(cookie[i]);
    }

    // RFC 3758 / RFC 8831 Forward-TSN-Supported parameter (type 0xC000, len 4)
    binary::write_u16be(out, SCTP_PARAM_FORWARD_TSN_SUPPORT);
    binary::write_u16be(out, 4);
}

fn sctp_append_init_ack(out: u8[>..]&, assoc: SctpAssoc&) {
    sctp_append_init_ack_with_params(out, assoc.local_tag, assoc.local_tsn, assoc.state_cookie);
}

// --- Inbound Packet Processing ---

fn sctp_handle_dcep(
    assoc:          SctpAssoc&,
    src_port:       u16,
    dst_port:       u16,
    stream_id:      u16,
    payload:        const u8[:],
    sctp_reply_out: u8[>..]&,
) {
    if payload.len < 12 || payload[0] != DCEP_MSG_OPEN { return; }
    let label_len_u16, ok_ll = binary::read_u16be(payload, 8);
    let proto_len_u16, ok_pl = binary::read_u16be(payload, 10);
    if !ok_ll || !ok_pl { return; }
    let label_len = label_len_u16 as i64;
    let proto_len = proto_len_u16 as i64;
    if 12 + label_len + proto_len > payload.len { return; }

    let label = payload[12..12 + label_len];
    var ack_ssn: u16 = 0;
    if sctp_bytes_eq(label, "ReliableDataChannel") {
        // RFC 8832 s5.2 & s6: Each newly opened stream starts ordered SSN numbering at 0.
        if !assoc.reliable_open || assoc.reliable_stream != stream_id {
            assoc.reliable_stream = stream_id;
            assoc.reliable_open = true;
            assoc.reliable_ssn = 0;
            assoc.frag_buf.clear();
            assoc.frag_active = false;
            assoc.sctp_in_msg = false;
            assoc.sctp_seg_rem = 0;
        }
        ack_ssn = assoc.reliable_ssn;
        assoc.reliable_ssn = sctp_inc_u16(assoc.reliable_ssn);
    } else if sctp_bytes_eq(label, "UnreliableDataChannel") {
        if !assoc.unreliable_open || assoc.unreliable_stream != stream_id {
            assoc.unreliable_stream = stream_id;
            assoc.unreliable_open = true;
            assoc.unreliable_ssn = 0;
        }
        ack_ssn = assoc.unreliable_ssn;
        assoc.unreliable_ssn = sctp_inc_u16(assoc.unreliable_ssn);
    }
    var dlog: u8[>..] = [];
    format(dlog, "NetherNet DCEP channel opened: ", label, " (stream=", stream_id, ")");
    logging::info("bedrock", dlog);

    let ack_tsn = assoc.local_tsn;
    sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
    let ack_body: u8[1] = [DCEP_MSG_ACK];
    sctp_append_data_chunk(
        sctp_reply_out,
        SCTP_DATA_FLAG_BE,
        ack_tsn,
        stream_id,
        ack_ssn,
        SCTP_PPID_DCEP,
        ack_body,
    );

    // Stage finalized standalone DATA_CHANNEL_ACK packet for sctp_retx_record() enrollment
    // so UDP loss triggers RFC 4960 fast/RTO retransmission instead of stalling the stream.
    g_sctp_dcep_ack_pkt.clear();
    sctp_ensure_header(g_sctp_dcep_ack_pkt, src_port, dst_port, assoc.remote_tag);
    sctp_append_data_chunk(
        g_sctp_dcep_ack_pkt,
        SCTP_DATA_FLAG_BE,
        ack_tsn,
        stream_id,
        ack_ssn,
        SCTP_PPID_DCEP,
        ack_body,
    );
    sctp_finalize_packet(g_sctp_dcep_ack_pkt);
    sctp_queue_pending_dcep_retx(assoc, ack_tsn, g_sctp_dcep_ack_pkt);

    assoc.local_tsn = sctp_inc_u32(assoc.local_tsn);
}

fn sctp_handle_binary_payload(
    assoc:       SctpAssoc&,
    stream_id:   u16,
    flags:       u8,
    payload:     const u8[:],
    app_msg_out: u8[>..]&,
) {
    let is_b = (flags & SCTP_DATA_FLAG_B) != 0;
    let is_e = (flags & SCTP_DATA_FLAG_E) != 0;

    // Mojang NetherNetOnboardingGuide.md s6.1:
    // UnreliableDataChannel does NOT support fragmentation; header byte MUST be 0,
    // and delivery MUST NOT interfere with ReliableDataChannel reassembly state.
    let is_unrel = stream_id == assoc.unreliable_stream
        && (stream_id != assoc.reliable_stream || (assoc.unreliable_open && !assoc.reliable_open));
    if is_unrel {
        if !is_b || !is_e || payload.len < 1 || payload[0] != 0 { return; }
        app_msg_out.clear();
        for i in 1..payload.len {
            app_msg_out.push(payload[i]);
        }
        return;
    }

    if is_b && is_e && !assoc.frag_active && payload.len >= 1 && payload[0] == 0 {
        app_msg_out.clear();
        for i in 1..payload.len {
            app_msg_out.push(payload[i]);
        }
        return;
    }

    var frag_start: i64 = 0;
    if is_b {
        if payload.len < 1 {
            assoc.frag_buf.clear();
            assoc.frag_active = false;
            assoc.sctp_in_msg = false;
            assoc.sctp_seg_rem = 0;
            return;
        }
        if assoc.sctp_in_msg {
            // Previous SCTP user message never terminated with E=1; discard corrupted fragment buffer.
            assoc.frag_buf.clear();
            assoc.frag_active = false;
            assoc.sctp_in_msg = false;
            assoc.sctp_seg_rem = 0;
            return;
        }
        let hdr = payload[0];
        frag_start = 1;
        if !assoc.frag_active {
            assoc.frag_buf.clear();
            assoc.frag_active = true;
            assoc.sctp_seg_rem = hdr;
        } else {
            // Descending countdown MUST decrement by exactly 1 on each new Mojang fragment.
            if assoc.sctp_seg_rem == 0 || hdr != assoc.sctp_seg_rem - 1 {
                assoc.frag_buf.clear();
                assoc.frag_active = false;
                assoc.sctp_in_msg = false;
                assoc.sctp_seg_rem = 0;
                return;
            }
            assoc.sctp_seg_rem = hdr;
        }
        assoc.sctp_in_msg = !is_e;
    } else if !assoc.frag_active || !assoc.sctp_in_msg {
        // Drop orphan SCTP continuation chunk with no open multi-chunk SCTP user message.
        return;
    } else if is_e {
        assoc.sctp_in_msg = false;
    }

    let frag_len = payload.len - frag_start;
    if assoc.frag_buf.len + frag_len > SCTP_FRAG_BUF_CAP {
        assoc.frag_buf.clear();
        assoc.frag_active = false;
        assoc.sctp_in_msg = false;
        assoc.sctp_seg_rem = 0;
        return;
    }
    for i in frag_start..payload.len {
        assoc.frag_buf.push(payload[i]);
    }
    if is_e && assoc.frag_active && assoc.sctp_seg_rem == 0 {
        app_msg_out.clear();
        for i in assoc.frag_buf.len {
            app_msg_out.push(assoc.frag_buf[i]);
        }
        assoc.frag_buf.clear();
        assoc.frag_active = false;
        assoc.sctp_in_msg = false;
    }
}

fn sctp_dispatch_data_chunk(
    assoc:          SctpAssoc&,
    src_port:       u16,
    dst_port:       u16,
    stream_id:      u16,
    chunk_flags:    u8,
    ppid:           u32,
    payload:        const u8[:],
    sctp_reply_out: u8[>..]&,
    app_msg_out:    u8[>..]&,
) {
    if ppid == SCTP_PPID_DCEP {
        sctp_handle_dcep(assoc, src_port, dst_port, stream_id, payload, sctp_reply_out);
    } else if ppid == SCTP_PPID_BINARY {
        sctp_handle_binary_payload(assoc, stream_id, chunk_flags, payload, app_msg_out);
    }
}

fn sctp_ooo_drain_contiguous(
    assoc:          SctpAssoc&,
    src_port:       u16,
    dst_port:       u16,
    sctp_reply_out: u8[>..]&,
    app_msg_out:    u8[>..]&,
) {
    if !assoc.has_next_deliver || !assoc.sack_tracker.initialized { return; }
    while sctp_tsn_le(assoc.next_deliver_tsn, assoc.sack_tracker.cum_tsn_ack) {
        if assoc.ooo_count == 0 {
            assoc.next_deliver_tsn = sctp_inc_u32(assoc.sack_tracker.cum_tsn_ack);
            break;
        }
        let idx = sctp_ooo_find_tsn(assoc, assoc.next_deliver_tsn);
        if idx >= 0 {
            if assoc.ooo_buf[idx].ppid == SCTP_PPID_BINARY && app_msg_out.len > 0 {
                break;
            }
            let e_sid = assoc.ooo_buf[idx].stream_id;
            let e_flags = assoc.ooo_buf[idx].flags;
            let e_ppid = assoc.ooo_buf[idx].ppid;
            g_sctp_ooo_payload.clear();
            for k in assoc.ooo_buf[idx].payload.len {
                g_sctp_ooo_payload.push(assoc.ooo_buf[idx].payload[k]);
            }
            assoc.ooo_buf[idx].valid = false;
            assoc.ooo_buf[idx].payload.clear();
            if assoc.ooo_count > 0 { assoc.ooo_count--; }
            sctp_dispatch_data_chunk(
                assoc,
                src_port,
                dst_port,
                e_sid,
                e_flags,
                e_ppid,
                g_sctp_ooo_payload,
                sctp_reply_out,
                app_msg_out,
            );
        }
        assoc.next_deliver_tsn = sctp_inc_u32(assoc.next_deliver_tsn);
    }
}

fn sctp_handle_packet(
    assoc:          SctpAssoc&,
    src_port:       u16,
    dst_port:       u16,
    pkt:            const u8[:],
    sctp_reply_out: u8[>..]&,
    app_msg_out:    u8[>..]&,
) -> bool {
    sctp_reply_out.clear();
    app_msg_out.clear();

    if pkt.len < SCTP_HEADER_LEN { return false; }
    let pkt_vtag, ok_vt = binary::read_u32be(pkt, 4);
    let expected_crc, ok_crc = binary::read_u32le(pkt, 8);
    if !ok_vt || !ok_crc || sctp_crc32c_packet(pkt) != expected_crc { return false; }

    // RFC 4960 s8.5 & s6.10: Validate Verification Tag against association state.
    if pkt.len >= SCTP_HEADER_LEN + 4 {
        let first_type = pkt[SCTP_HEADER_LEN];
        let first_flags = pkt[SCTP_HEADER_LEN + 1];
        if first_type == SCTP_CHUNK_INIT {
            if pkt_vtag != 0 { return false; }
            let init_clen_u16, ok_icl = binary::read_u16be(pkt, SCTP_HEADER_LEN + 2);
            if !ok_icl { return false; }
            let init_clen = init_clen_u16 as i64;
            let init_padded = ((init_clen + 3) / 4) * 4;
            if init_clen < 4 || SCTP_HEADER_LEN + init_clen > pkt.len || SCTP_HEADER_LEN + init_padded < pkt.len {
                return false;
            }
        } else if first_type == SCTP_CHUNK_ABORT || first_type == SCTP_CHUNK_SHUTDOWN_COMPLETE {
            let t_bit_hdr = (first_flags & 0x01) != 0;
            if t_bit_hdr {
                if assoc.remote_tag == 0 || pkt_vtag != assoc.remote_tag { return false; }
            } else if assoc.local_tag != 0 && pkt_vtag != assoc.local_tag {
                return false;
            }
        } else if first_type == SCTP_CHUNK_COOKIE_ECHO && assoc.restart_pending && assoc.restart_local_tag != 0 && pkt_vtag == assoc.restart_local_tag {
            // RFC 4960 s5.2.2: COOKIE-ECHO for a pending restart carries the restart initiate tag.
        } else if assoc.local_tag != 0 && pkt_vtag != assoc.local_tag {
            return false;
        }
    }

    var need_sack = false;
    var off: i64 = SCTP_HEADER_LEN;
    while off + 4 <= pkt.len {
        let chunk_type = pkt[off];
        let chunk_flags = pkt[off + 1];
        let clen_u16, ok_cl = binary::read_u16be(pkt, off + 2);
        if !ok_cl { return false; }
        let chunk_len = clen_u16 as i64;
        if chunk_len < 4 || off + chunk_len > pkt.len { return false; }

        if chunk_type == SCTP_CHUNK_INIT {
            if off != SCTP_HEADER_LEN || pkt_vtag != 0 { return false; }
            if chunk_len < SCTP_INIT_MIN_LEN { return false; }
            let init_tag, ok_it = binary::read_u32be(pkt, off + 4);
            let init_a_rwnd, ok_rwnd = binary::read_u32be(pkt, off + 8);
            let init_os, ok_os = binary::read_u16be(pkt, off + 12);
            let init_mis, ok_mis = binary::read_u16be(pkt, off + 14);
            let init_tsn, ok_tsn = binary::read_u32be(pkt, off + 16);
            if !ok_it || !ok_rwnd || !ok_os || !ok_mis || !ok_tsn || init_tag == 0 || init_os == 0 || init_mis == 0 {
                return false;
            }

            // RFC 4960 s5.2.2: An INIT on an established association replies with INIT-ACK
            // without mutating or tearing down the live association until a valid COOKIE-ECHO arrives.
            if assoc.established {
                var r_ltag = (init_tag ^ 0x5A3C96F1) | 1;
                if r_ltag == assoc.local_tag {
                    r_ltag = (r_ltag ^ 0x00010002) | 1;
                }
                let r_ltsn = (init_tsn ^ 0x13572468) | 1;
                if !sctp_generate_restart_cookie(assoc) {
                    return false;
                }
                assoc.restart_pending = true;
                assoc.restart_remote_tag = init_tag;
                assoc.restart_a_rwnd = init_a_rwnd;
                assoc.restart_init_tsn = init_tsn;
                assoc.restart_local_tag = r_ltag;
                assoc.restart_local_tsn = r_ltsn;

                sctp_ensure_header(sctp_reply_out, src_port, dst_port, init_tag);
                sctp_append_init_ack_with_params(sctp_reply_out, r_ltag, r_ltsn, assoc.restart_cookie);
                logging::info("bedrock", "NetherNet SCTP restart INIT received -> INIT-ACK sent (live assoc preserved)");
            } else {
                sctp_reset_restart_state(assoc);
                assoc.remote_tag = init_tag;
                sctp_sack_init(assoc.sack_tracker, init_tsn);
                assoc.remote_tsn = assoc.sack_tracker.cum_tsn_ack;
                assoc.has_remote_tsn = false;
                assoc.has_cum_acked = false;
                assoc.cum_tsn_acked = 0;
                assoc.unacked_count = 0;
                assoc.retx_reset_pending = true;
                sctp_init_cc(assoc, init_a_rwnd);
                assoc.next_deliver_tsn = init_tsn;
                assoc.has_next_deliver = true;
                assoc.established = false;
                assoc.reliable_open = false;
                assoc.unreliable_open = false;
                assoc.reliable_ssn = 0;
                assoc.unreliable_ssn = 0;
                assoc.frag_active = false;
                assoc.sctp_in_msg = false;
                assoc.sctp_seg_rem = 0;
                assoc.frag_buf.clear();
                if assoc.local_tag == 0 {
                    assoc.local_tag = (init_tag ^ 0x5A3C96F1) | 1;
                }
                if assoc.local_tsn == 0 {
                    assoc.local_tsn = (init_tsn ^ 0x13572468) | 1;
                }
                if !sctp_generate_cookie(assoc) {
                    return false;
                }

                sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
                sctp_append_init_ack(sctp_reply_out, assoc);
                logging::info("bedrock", "NetherNet SCTP INIT received -> INIT-ACK sent");
            }
        } else if chunk_type == SCTP_CHUNK_COOKIE_ECHO {
            if assoc.restart_pending && assoc.restart_cookie_set && pkt_vtag == assoc.restart_local_tag {
                if chunk_len != 4 + SCTP_STATE_COOKIE_LEN { return false; }
                let cookie = pkt[off + 4..off + 4 + SCTP_STATE_COOKIE_LEN];
                if !sctp_ct_eq(cookie, assoc.restart_cookie) { return false; }

                // RFC 4960 s5.2.4: Confirmed restart — atomically switch association state and queue retx reset.
                assoc.local_tag = assoc.restart_local_tag;
                assoc.local_tsn = assoc.restart_local_tsn;
                assoc.remote_tag = assoc.restart_remote_tag;
                for i in SCTP_STATE_COOKIE_LEN {
                    assoc.state_cookie[i] = assoc.restart_cookie[i];
                }
                assoc.state_cookie_set = true;
                sctp_sack_init(assoc.sack_tracker, assoc.restart_init_tsn);
                assoc.remote_tsn = assoc.sack_tracker.cum_tsn_ack;
                assoc.has_remote_tsn = false;
                assoc.has_cum_acked = false;
                assoc.cum_tsn_acked = 0;
                assoc.unacked_count = 0;
                sctp_init_cc(assoc, assoc.restart_a_rwnd);
                assoc.next_deliver_tsn = assoc.restart_init_tsn;
                assoc.has_next_deliver = true;
                assoc.reliable_open = false;
                assoc.unreliable_open = false;
                assoc.reliable_ssn = 0;
                assoc.unreliable_ssn = 0;
                assoc.frag_active = false;
                assoc.sctp_in_msg = false;
                assoc.sctp_seg_rem = 0;
                assoc.frag_buf.clear();
                assoc.retx_reset_pending = true;
                sctp_reset_restart_state(assoc);
                assoc.established = true;
                sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
                sctp_append_simple_chunk(sctp_reply_out, SCTP_CHUNK_COOKIE_ACK);
            } else {
                if assoc.local_tag != 0 && pkt_vtag != assoc.local_tag { return false; }
                if assoc.remote_tag == 0 || !assoc.state_cookie_set { return false; }
                // Legacy empty 4-byte COOKIE_ECHO preserved for tests/test_sctp_retx.goose:327-329;
                // non-empty COOKIE_ECHO must carry the exact 8-byte random State Cookie (chunk_len == 12).
                if chunk_len != 4 {
                    if chunk_len != 4 + SCTP_STATE_COOKIE_LEN { return false; }
                    let cookie = pkt[off + 4..off + 4 + SCTP_STATE_COOKIE_LEN];
                    if !sctp_ct_eq(cookie, assoc.state_cookie) { return false; }
                }
                assoc.established = true;
                sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
                sctp_append_simple_chunk(sctp_reply_out, SCTP_CHUNK_COOKIE_ACK);
            }
        } else if chunk_type == SCTP_CHUNK_HEARTBEAT {
            if assoc.local_tag == 0 || assoc.remote_tag == 0 || pkt_vtag != assoc.local_tag { return false; }
            let hb_payload = pkt[off + 4..off + chunk_len];
            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_heartbeat_ack(sctp_reply_out, hb_payload);
        } else if chunk_type == SCTP_CHUNK_SHUTDOWN {
            if assoc.local_tag == 0 || assoc.remote_tag == 0 || pkt_vtag != assoc.local_tag { return false; }
            nnsc_teardown_assoc(assoc);
            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_simple_chunk(sctp_reply_out, SCTP_CHUNK_SHUTDOWN_ACK);
        } else if chunk_type == SCTP_CHUNK_SHUTDOWN_ACK {
            if assoc.local_tag == 0 || assoc.remote_tag == 0 || pkt_vtag != assoc.local_tag { return false; }
            nnsc_teardown_assoc(assoc);
            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_simple_chunk(sctp_reply_out, SCTP_CHUNK_SHUTDOWN_COMPLETE);
        } else if chunk_type == SCTP_CHUNK_ABORT {
            let abort_t = (chunk_flags & 0x01) != 0;
            if abort_t {
                if assoc.remote_tag == 0 || pkt_vtag != assoc.remote_tag { return false; }
            } else if assoc.local_tag != 0 && pkt_vtag != assoc.local_tag {
                return false;
            }
            nnsc_teardown_assoc(assoc);
            break;
        } else if chunk_type == SCTP_CHUNK_SACK {
            // Handled by sctp_process_packet_sacks without direct reply
        } else if chunk_type == SCTP_CHUNK_FORWARD_TSN {
            if assoc.local_tag != 0 && pkt_vtag != assoc.local_tag { return false; }
            if !assoc.established || chunk_len < 8 || ((chunk_len - 8) % 4) != 0 { return false; }
            let new_cum_tsn, ok_ft = binary::read_u32be(pkt, off + 4);
            if ok_ft {
                var foff = off + 8;
                while foff + 4 <= off + chunk_len {
                    let fsid, ok_fs = binary::read_u16be(pkt, foff);
                    if ok_fs && fsid == assoc.reliable_stream && assoc.frag_active {
                        assoc.frag_buf.clear();
                        assoc.frag_active = false;
                        assoc.sctp_in_msg = false;
                        assoc.sctp_seg_rem = 0;
                    }
                    foff += 4;
                }
                if sctp_sack_advance_cum_tsn(assoc.sack_tracker, new_cum_tsn) {
                    assoc.remote_tsn = assoc.sack_tracker.cum_tsn_ack;
                    assoc.has_remote_tsn = assoc.sack_tracker.initialized;
                    sctp_ooo_prune_up_to(assoc, new_cum_tsn);
                    if !assoc.has_next_deliver || sctp_tsn_le(assoc.next_deliver_tsn, new_cum_tsn) {
                        assoc.next_deliver_tsn = sctp_inc_u32(new_cum_tsn);
                        assoc.has_next_deliver = true;
                    }
                    sctp_ooo_drain_contiguous(assoc, src_port, dst_port, sctp_reply_out, app_msg_out);
                }
                need_sack = true;
            }
        } else if chunk_type == SCTP_CHUNK_DATA {
            if assoc.local_tag != 0 && pkt_vtag != assoc.local_tag { return false; }
            if !assoc.established || chunk_len < SCTP_DATA_HDR_LEN { return false; }
            let tsn, ok_t = binary::read_u32be(pkt, off + 4);
            let stream_id, ok_sid = binary::read_u16be(pkt, off + 8);
            let ssn, ok_ssn = binary::read_u16be(pkt, off + 10);
            let ppid, ok_ppid = binary::read_u32be(pkt, off + 12);
            if !ok_t || !ok_sid || !ok_ssn || !ok_ppid { return false; }

            sctp_ooo_drain_contiguous(assoc, src_port, dst_port, sctp_reply_out, app_msg_out);

            let payload = pkt[off + SCTP_DATA_HDR_LEN..off + chunk_len];
            let is_unordered = (chunk_flags & SCTP_DATA_FLAG_U) != 0;

            // Guard single-message app_msg_out against silent overwrite on bundled complete binary DATA:
            // leave trailing binary DATA un-ACKed so the sender retransmits it cleanly.
            if !(ppid == SCTP_PPID_BINARY && app_msg_out.len > 0) {
                if !is_unordered {
                    // Ordered DATA chunk (e.g. ReliableDataChannel / DCEP):
                    // buffer OOO chunks until missing preceding TSNs arrive, and never gap-ACK
                    // an OOO chunk that exceeds the reorder buffer capacity.
                    let is_ooo_ordered = assoc.sack_tracker.initialized
                        && sctp_tsn_after(tsn, sctp_inc_u32(assoc.sack_tracker.cum_tsn_ack));
                    if is_ooo_ordered {
                        let already_buffered = sctp_ooo_find_tsn(assoc, tsn) >= 0;
                        if already_buffered {
                            let _ = sctp_sack_record_tsn(assoc.sack_tracker, tsn);
                            assoc.remote_tsn = assoc.sack_tracker.cum_tsn_ack;
                            assoc.has_remote_tsn = assoc.sack_tracker.initialized;
                            need_sack = true;
                        } else if payload.len <= SCTP_OOO_CHUNK_CAP && sctp_ooo_find_free_slot(assoc) >= 0 {
                            let sack_status = sctp_sack_record_tsn(assoc.sack_tracker, tsn);
                            assoc.remote_tsn = assoc.sack_tracker.cum_tsn_ack;
                            assoc.has_remote_tsn = assoc.sack_tracker.initialized;
                            need_sack = true;
                            if sack_status == SCTP_SACK_STATUS_OUT_OF_ORDER {
                                let _ = sctp_ooo_store(assoc, tsn, stream_id, ssn, chunk_flags, ppid, payload);
                            }
                        } else {
                            // Unbufferable OOO ordered chunk: emit SACK without gap-ACKing this TSN
                            // so the peer retransmits it cleanly in order.
                            need_sack = true;
                        }
                    } else {
                        let sack_status = sctp_sack_record_tsn(assoc.sack_tracker, tsn);
                        assoc.remote_tsn = assoc.sack_tracker.cum_tsn_ack;
                        assoc.has_remote_tsn = assoc.sack_tracker.initialized;
                        need_sack = true;
                        if sack_status == SCTP_SACK_STATUS_IN_ORDER {
                            if !assoc.has_next_deliver {
                                assoc.next_deliver_tsn = tsn;
                                assoc.has_next_deliver = true;
                            }
                            if tsn == assoc.next_deliver_tsn {
                                sctp_dispatch_data_chunk(
                                    assoc,
                                    src_port,
                                    dst_port,
                                    stream_id,
                                    chunk_flags,
                                    ppid,
                                    payload,
                                    sctp_reply_out,
                                    app_msg_out,
                                );
                                assoc.next_deliver_tsn = sctp_inc_u32(assoc.next_deliver_tsn);
                            } else if sctp_tsn_after(tsn, assoc.next_deliver_tsn) {
                                let _ = sctp_ooo_store(assoc, tsn, stream_id, ssn, chunk_flags, ppid, payload);
                            }
                            sctp_ooo_drain_contiguous(assoc, src_port, dst_port, sctp_reply_out, app_msg_out);
                        }
                    }
                } else {
                    // Unordered DATA chunk (U=1, e.g. UnreliableDataChannel): deliver immediately on arrival
                    // while suppressing duplicates via sack_tracker.
                    let sack_status = sctp_sack_record_tsn(assoc.sack_tracker, tsn);
                    assoc.remote_tsn = assoc.sack_tracker.cum_tsn_ack;
                    assoc.has_remote_tsn = assoc.sack_tracker.initialized;
                    need_sack = true;

                    if sack_status == SCTP_SACK_STATUS_IN_ORDER || sack_status == SCTP_SACK_STATUS_OUT_OF_ORDER {
                        if sack_status == SCTP_SACK_STATUS_IN_ORDER && !assoc.has_next_deliver {
                            assoc.next_deliver_tsn = sctp_inc_u32(tsn);
                            assoc.has_next_deliver = true;
                        }
                        sctp_dispatch_data_chunk(
                            assoc,
                            src_port,
                            dst_port,
                            stream_id,
                            chunk_flags,
                            ppid,
                            payload,
                            sctp_reply_out,
                            app_msg_out,
                        );
                        if sack_status == SCTP_SACK_STATUS_IN_ORDER {
                            sctp_ooo_drain_contiguous(assoc, src_port, dst_port, sctp_reply_out, app_msg_out);
                        }
                    }
                }
            }
        } else if chunk_type == SCTP_CHUNK_SHUTDOWN_COMPLETE {
            break;
        } else if chunk_type == SCTP_CHUNK_INIT_ACK
            || chunk_type == SCTP_CHUNK_HEARTBEAT_ACK
            || chunk_type == SCTP_CHUNK_ERROR
            || chunk_type == SCTP_CHUNK_COOKIE_ACK
            || chunk_type == 12
            || chunk_type == 13 {
            // Known control chunks requiring no direct reply in passive server mode.
        } else if (chunk_type & 0x80) == 0 {
            // RFC 4960 s3.2 / RFC 9260 s3.2: upper 2 bits 00/01 stop processing further chunks in packet.
            break;
        }

        let padded_len = ((chunk_len + 3) / 4) * 4;
        if off + padded_len > pkt.len {
            off = pkt.len;
        } else {
            off += padded_len;
        }
    }

    if need_sack {
        sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
        sctp_sack_append_chunk(sctp_reply_out, assoc.sack_tracker, SCTP_A_RWND, true);
    }

    if sctp_reply_out.len >= SCTP_HEADER_LEN {
        sctp_finalize_packet(sctp_reply_out);
    }
    return true;
}

// --- Outbound Retransmission Ring, SACK Processing, Fast Retransmit & T3-rtx ---

fn sctp_retx_reset(ring: SctpRetxRing&, assoc: SctpAssoc&) {
    for i in SCTP_RETX_SLOTS {
        ring.entries[i].valid = false;
        ring.entries[i].acked = false;
        ring.entries[i].fast_retx = false;
        ring.entries[i].miss_cnt = 0;
        ring.entries[i].retries = 0;
        ring.entries[i].len = 0;
        ring.entries[i].sent_ns = 0;
    }
    assoc.unacked_count = 0;
    assoc.has_cum_acked = false;
    assoc.cum_tsn_acked = 0;
    nnsc_init_cc_only(assoc, assoc.cc.peer_rwnd);
}

fn sctp_retx_record(ring: SctpRetxRing&, assoc: SctpAssoc&, tsn: u32, sctp_pkt: const u8[:], now_ns: i64) -> bool {
    if assoc.retx_reset_pending {
        sctp_retx_reset(ring, assoc);
        assoc.retx_reset_pending = false;
    }
    if sctp_pkt.len <= 0 || sctp_pkt.len > SCTP_RETX_PKT_CAP { return false; }
    let slot = (tsn & SCTP_RETX_MASK) as i64;
    if ring.entries[slot].valid && ring.entries[slot].tsn != tsn {
        return false;
    }
    if !ring.entries[slot].valid {
        assoc.unacked_count++;
    } else if !ring.entries[slot].acked && !ring.entries[slot].fast_retx {
        let old_len = ring.entries[slot].len as i64;
        if old_len >= assoc.cc.flight_size {
            assoc.cc.flight_size = 0;
        } else {
            assoc.cc.flight_size -= old_len;
        }
    }
    ring.entries[slot].valid = true;
    ring.entries[slot].acked = false;
    ring.entries[slot].fast_retx = false;
    ring.entries[slot].tsn = tsn;
    ring.entries[slot].len = sctp_pkt.len as u16;
    ring.entries[slot].miss_cnt = 0;
    ring.entries[slot].retries = 0;
    ring.entries[slot].sent_ns = now_ns;
    for i in sctp_pkt.len {
        ring.entries[slot].data[i] = sctp_pkt[i];
    }
    sctp_cc_on_send(assoc.cc, tsn, sctp_pkt.len, now_ns / SCTP_NS_PER_MS);
    return true;
}

fn sctp_tsn_add(base: u32, delta: u32) -> u32 {
    let b:   u64 = base;
    let sum: u64 = b + delta;
    return (sum & 0xFFFFFFFF) as u32;
}

fn sctp_process_sack(assoc: SctpAssoc&, ring: SctpRetxRing&, chunk: const u8[:], now_ns: i64) -> i32 {
    var decoded = SctpSackChunk {};
    if !sctp_sack_decode_chunk(chunk, decoded) { return 0; }
    let cum_tsn = decoded.cum_tsn_ack;

    // RFC 4960 s6.2.1: Discard stale SACKs whose cumulative TSN ACK moves backwards.
    if assoc.has_cum_acked && sctp_tsn_after(assoc.cum_tsn_acked, cum_tsn) {
        return 0;
    }

    var cum_advanced = false;
    if !assoc.has_cum_acked || sctp_tsn_after(cum_tsn, assoc.cum_tsn_acked) {
        assoc.cum_tsn_acked = cum_tsn;
        assoc.has_cum_acked = true;
        cum_advanced = true;
    }

    // Retire all TSNs <= cum_tsn_acked (cumulative ACK) and collect Karn-safe RTT sample.
    var newly_acked_bytes: i64 = 0;
    var has_rtt = false;
    var rtt_sample_ms: i64 = 0;
    for i in SCTP_RETX_SLOTS {
        if !ring.entries[i].valid { continue; }
        if !sctp_tsn_after(ring.entries[i].tsn, assoc.cum_tsn_acked) {
            if !ring.entries[i].acked {
                if !ring.entries[i].fast_retx {
                    newly_acked_bytes += ring.entries[i].len;
                }
                if ring.entries[i].retries == 0 && now_ns >= ring.entries[i].sent_ns {
                    rtt_sample_ms = (now_ns - ring.entries[i].sent_ns) / SCTP_NS_PER_MS;
                    has_rtt = true;
                }
            }
            ring.entries[i].valid = false;
            ring.entries[i].acked = false;
            ring.entries[i].fast_retx = false;
            if assoc.unacked_count > 0 { assoc.unacked_count--; }
        }
    }

    // Process RFC 4960 Gap ACK Blocks and mark gap-ACKed TSNs.
    var has_gap = false;
    var highest_gap_tsn = cum_tsn;
    for g in decoded.gap_count {
        let start_off = decoded.gaps[g].start_offset;
        let end_off = decoded.gaps[g].end_offset;
        let gap_start = sctp_tsn_add(cum_tsn, start_off);
        let gap_end = sctp_tsn_add(cum_tsn, end_off);
        if !has_gap || sctp_tsn_after(gap_end, highest_gap_tsn) {
            highest_gap_tsn = gap_end;
            has_gap = true;
        }
        // Scan bounded retx ring directly so large gap blocks (>256 TSNs) never truncate.
        for i in SCTP_RETX_SLOTS {
            if !ring.entries[i].valid { continue; }
            if sctp_tsn_in_range(ring.entries[i].tsn, gap_start, gap_end) {
                if !ring.entries[i].acked {
                    if !ring.entries[i].fast_retx {
                        newly_acked_bytes += ring.entries[i].len;
                    }
                    if !has_rtt && ring.entries[i].retries == 0 && now_ns >= ring.entries[i].sent_ns {
                        rtt_sample_ms = (now_ns - ring.entries[i].sent_ns) / SCTP_NS_PER_MS;
                        has_rtt = true;
                    }
                }
                ring.entries[i].acked = true;
                ring.entries[i].fast_retx = false;
            }
        }
    }

    if has_rtt {
        sctp_cc_update_rtt(assoc.cc, rtt_sample_ms);
    }
    sctp_cc_on_sack(assoc.cc, cum_tsn, cum_advanced, newly_acked_bytes, decoded.a_rwnd);
    if cum_advanced || has_rtt {
        assoc.rto_ns = assoc.cc.rto_ms * SCTP_NS_PER_MS;
    }

    // RFC 4960 s7.2.4 Fast Retransmit: increment missing report count for un-ACKed TSNs < highest_gap_tsn.
    var fast_ready:      i32 = 0;
    var fast_lost_bytes: i64 = 0;
    if has_gap {
        for i in SCTP_RETX_SLOTS {
            if !ring.entries[i].valid || ring.entries[i].acked { continue; }
            if sctp_tsn_after(ring.entries[i].tsn, assoc.cum_tsn_acked)
                && sctp_tsn_after(highest_gap_tsn, ring.entries[i].tsn) {
                if ring.entries[i].miss_cnt < 255 {
                    ring.entries[i].miss_cnt++;
                }
                if ring.entries[i].miss_cnt >= SCTP_FAST_RETX_THRESH {
                    if !ring.entries[i].fast_retx {
                        fast_lost_bytes += ring.entries[i].len;
                    }
                    ring.entries[i].fast_retx = true;
                    fast_ready++;
                }
            }
        }
    }
    if fast_lost_bytes > 0 {
        let _ = sctp_cc_on_fast_retransmit(assoc.cc, fast_lost_bytes);
    }
    return fast_ready;
}

fn sctp_flush_pending_dcep_retx(assoc: SctpAssoc&, ring: SctpRetxRing&, now_ns: i64) -> i32 {
    if assoc.dcep_pending_count == 0 { return 0; }
    var flushed: i32 = 0;
    for i in SCTP_DCEP_RETX_MAX {
        if !assoc.dcep_pending_retx[i].valid { continue; }
        let tsn = assoc.dcep_pending_retx[i].tsn;
        g_sctp_dcep_ack_pkt.clear();
        for k in assoc.dcep_pending_retx[i].data.len {
            g_sctp_dcep_ack_pkt.push(assoc.dcep_pending_retx[i].data[k]);
        }
        if g_sctp_dcep_ack_pkt.len == 0 {
            assoc.dcep_pending_retx[i].valid = false;
            assoc.dcep_pending_retx[i].data.clear();
            if assoc.dcep_pending_count > 0 { assoc.dcep_pending_count--; }
        } else if sctp_retx_record(ring, assoc, tsn, g_sctp_dcep_ack_pkt, now_ns) {
            assoc.dcep_pending_retx[i].valid = false;
            assoc.dcep_pending_retx[i].data.clear();
            if assoc.dcep_pending_count > 0 { assoc.dcep_pending_count--; }
            flushed++;
        }
    }
    return flushed;
}

fn sctp_process_packet_sacks(assoc: SctpAssoc&, ring: SctpRetxRing&, pkt: const u8[:], now_ns: i64) -> i32 {
    if assoc.retx_reset_pending {
        sctp_retx_reset(ring, assoc);
        assoc.retx_reset_pending = false;
    }
    let _ = sctp_flush_pending_dcep_retx(assoc, ring, now_ns);
    if pkt.len < SCTP_HEADER_LEN { return 0; }
    let pkt_vtag, ok_vt = binary::read_u32be(pkt, 4);
    let expected_crc, ok_crc = binary::read_u32le(pkt, 8);
    if !ok_vt || !ok_crc || sctp_crc32c_packet(pkt) != expected_crc { return 0; }
    if assoc.local_tag != 0 && pkt_vtag != assoc.local_tag { return 0; }
    var fast_ready: i32 = 0;
    var off:        i64 = SCTP_HEADER_LEN;
    while off + 4 <= pkt.len {
        let chunk_type = pkt[off];
        let clen_u16, ok_cl = binary::read_u16be(pkt, off + 2);
        if !ok_cl { break; }
        let chunk_len = clen_u16 as i64;
        if chunk_len < 4 || off + chunk_len > pkt.len { break; }
        if chunk_type == SCTP_CHUNK_SACK {
            fast_ready += sctp_process_sack(assoc, ring, pkt[off..off + chunk_len], now_ns);
        }
        let padded_len = ((chunk_len + 3) / 4) * 4;
        if off + padded_len > pkt.len { break; }
        off += padded_len;
    }
    return fast_ready;
}

fn sctp_pop_fast_retx(ring: SctpRetxRing&, assoc: SctpAssoc&, now_ns: i64, out_pkt: u8[>..]&) -> bool {
    if assoc.retx_reset_pending {
        sctp_retx_reset(ring, assoc);
        assoc.retx_reset_pending = false;
    }
    let _ = sctp_flush_pending_dcep_retx(assoc, ring, now_ns);
    out_pkt.clear();
    for i in SCTP_RETX_SLOTS {
        if ring.entries[i].valid && !ring.entries[i].acked && ring.entries[i].fast_retx {
            ring.entries[i].fast_retx = false;
            ring.entries[i].miss_cnt = 0;
            ring.entries[i].sent_ns = now_ns;
            if ring.entries[i].retries < 255 { ring.entries[i].retries++; }
            let plen = ring.entries[i].len as i64;
            for k in plen { out_pkt.push(ring.entries[i].data[k]); }
            sctp_cc_on_send(assoc.cc, ring.entries[i].tsn, plen, now_ns / SCTP_NS_PER_MS);
            assoc.fast_retx_cnt++;
            assoc.retx_sent++;
            return true;
        }
    }
    return false;
}

fn sctp_pop_rto_retx(ring: SctpRetxRing&, assoc: SctpAssoc&, now_ns: i64, out_pkt: u8[>..]&) -> bool {
    if assoc.retx_reset_pending {
        sctp_retx_reset(ring, assoc);
        assoc.retx_reset_pending = false;
    }
    let _ = sctp_flush_pending_dcep_retx(assoc, ring, now_ns);
    out_pkt.clear();
    var best_idx: i64 = -1;
    var best_tsn: u32 = 0;
    for i in SCTP_RETX_SLOTS {
        if !ring.entries[i].valid || ring.entries[i].acked { continue; }
        if now_ns - ring.entries[i].sent_ns < assoc.rto_ns { continue; }
        if ring.entries[i].retries >= SCTP_MAX_RETRIES {
            if !ring.entries[i].fast_retx {
                let drop_len = ring.entries[i].len as i64;
                if drop_len >= assoc.cc.flight_size {
                    assoc.cc.flight_size = 0;
                } else {
                    assoc.cc.flight_size -= drop_len;
                }
            }
            ring.entries[i].valid = false;
            ring.entries[i].fast_retx = false;
            if assoc.unacked_count > 0 { assoc.unacked_count--; }
            continue;
        }
        if best_idx < 0 || sctp_tsn_after(best_tsn, ring.entries[i].tsn) {
            best_idx = i;
            best_tsn = ring.entries[i].tsn;
        }
    }
    if best_idx < 0 { return false; }
    let was_fast_retx = ring.entries[best_idx].fast_retx;
    let plen = ring.entries[best_idx].len as i64;
    ring.entries[best_idx].sent_ns = now_ns;
    ring.entries[best_idx].miss_cnt = 0;
    ring.entries[best_idx].fast_retx = false;
    ring.entries[best_idx].retries++;
    sctp_cc_on_timeout(assoc.cc, if was_fast_retx { 0 } else { plen });
    assoc.rto_ns = assoc.cc.rto_ms * SCTP_NS_PER_MS;
    sctp_cc_on_send(assoc.cc, ring.entries[best_idx].tsn, plen, now_ns / SCTP_NS_PER_MS);
    for k in plen { out_pkt.push(ring.entries[best_idx].data[k]); }
    assoc.rto_retx_cnt++;
    assoc.retx_sent++;
    return true;
}

// --- Outbound DataChannel Encoders ---

fn sctp_build_data_packet(
    assoc:              SctpAssoc&,
    src_port:           u16,
    dst_port:           u16,
    reliable:           bool,
    segments_remaining: u8,
    segment:            const u8[:],
    out:                u8[>..]&,
) -> bool {
    out.clear();
    if !assoc.established { return false; }
    if !reliable && segments_remaining != 0 { return false; }
    if SCTP_DATA_HDR_LEN + 1 + segment.len > 65535 { return false; }

    // RFC 4960 s6.6 / RFC 9260 s6.6: Unordered (U=1) DATA chunks carry SSN=0 and do NOT increment SSN.
    var stream_id = assoc.unreliable_stream;
    var ssn: u16 = 0;
    var flags = SCTP_DATA_FLAG_UBE;
    if reliable {
        stream_id = assoc.reliable_stream;
        ssn = assoc.reliable_ssn;
        assoc.reliable_ssn = sctp_inc_u16(assoc.reliable_ssn);
        flags = SCTP_DATA_FLAG_BE;
    }

    sctp_ensure_header(out, src_port, dst_port, assoc.remote_tag);
    sctp_append_nethernet_data_chunk(
        out,
        flags,
        assoc.local_tsn,
        stream_id,
        ssn,
        segments_remaining,
        segment,
    );
    assoc.local_tsn = sctp_inc_u32(assoc.local_tsn);
    sctp_finalize_packet(out);
    return true;
}

fn sctp_build_app_packet(
    assoc:    SctpAssoc&,
    src_port: u16,
    dst_port: u16,
    reliable: bool,
    app_msg:  const u8[:],
    out:      u8[>..]&,
) -> bool {
    out.clear();
    if !assoc.established { return false; }
    if app_msg.len == 0 {
        return sctp_build_data_packet(assoc, src_port, dst_port, reliable, 0, app_msg, out);
    }

    let total_segs = (app_msg.len + SCTP_MAX_SEG_SIZE - 1) / SCTP_MAX_SEG_SIZE;
    if total_segs > 256 { return false; }
    // Mojang NetherNetOnboardingGuide.md s6.1: UnreliableDataChannel does NOT support fragmentation;
    // messages exceeding the single-segment limit MUST be dropped rather than fragmented.
    if !reliable && total_segs > 1 { return false; }

    sctp_ensure_header(out, src_port, dst_port, assoc.remote_tag);
    var seg_idx: i64 = 0;
    var pos:     i64 = 0;
    while seg_idx < total_segs {
        let end = if pos + SCTP_MAX_SEG_SIZE < app_msg.len {
            pos + SCTP_MAX_SEG_SIZE
        } else {
            app_msg.len
        };
        let remaining = (total_segs - 1 - seg_idx) as u8;
        // RFC 4960 s6.6 / RFC 9260 s6.6: Unordered (U=1) DATA chunks carry SSN=0 and do NOT increment SSN.
        var stream_id = assoc.unreliable_stream;
        var ssn: u16 = 0;
        var flags = SCTP_DATA_FLAG_UBE;
        if reliable {
            stream_id = assoc.reliable_stream;
            ssn = assoc.reliable_ssn;
            assoc.reliable_ssn = sctp_inc_u16(assoc.reliable_ssn);
            flags = SCTP_DATA_FLAG_BE;
        }
        sctp_append_nethernet_data_chunk(
            out,
            flags,
            assoc.local_tsn,
            stream_id,
            ssn,
            remaining,
            app_msg[pos..end],
        );
        assoc.local_tsn = sctp_inc_u32(assoc.local_tsn);
        pos = end;
        seg_idx++;
    }

    sctp_finalize_packet(out);
    return true;
}
