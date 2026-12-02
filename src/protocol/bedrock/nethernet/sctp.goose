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
import protocol.bedrock.nethernet.sctp_chunks;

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
        assoc.reliable_stream = stream_id;
        assoc.reliable_open = true;
        ack_ssn = assoc.reliable_ssn;
        assoc.reliable_ssn = sctp_inc_u16(assoc.reliable_ssn);
    } else if sctp_bytes_eq(label, "UnreliableDataChannel") {
        assoc.unreliable_stream = stream_id;
        assoc.unreliable_open = true;
        ack_ssn = assoc.unreliable_ssn;
        assoc.unreliable_ssn = sctp_inc_u16(assoc.unreliable_ssn);
    }
    var dlog: u8[>..] = [];
    format(dlog, "NetherNet DCEP channel opened: ", label, " (stream=", stream_id, ")");
    logging::info("bedrock", dlog);

    sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
    let ack_body: u8[1] = [DCEP_MSG_ACK];
    sctp_append_data_chunk(
        sctp_reply_out,
        SCTP_DATA_FLAG_BE,
        assoc.local_tsn,
        stream_id,
        ack_ssn,
        SCTP_PPID_DCEP,
        ack_body,
    );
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
    if stream_id == assoc.unreliable_stream && stream_id != assoc.reliable_stream {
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

    var frag = payload;
    if is_b {
        if payload.len < 1 { return; }
        let hdr = payload[0];
        frag = payload[1..];
        if !assoc.frag_active {
            assoc.frag_buf.clear();
            assoc.frag_active = true;
            assoc.sctp_seg_rem = hdr;
        } else {
            // Descending countdown MUST decrement by exactly 1 on each new Mojang fragment.
            if assoc.sctp_seg_rem == 0 || hdr != assoc.sctp_seg_rem - 1 {
                assoc.frag_buf.clear();
                assoc.frag_active = false;
                assoc.sctp_seg_rem = 0;
                return;
            }
            assoc.sctp_seg_rem = hdr;
        }
    } else if !assoc.frag_active {
        // Drop orphan SCTP continuation chunk with no active reassembly.
        return;
    }

    if assoc.frag_buf.len + frag.len > SCTP_FRAG_BUF_CAP {
        assoc.frag_buf.clear();
        assoc.frag_active = false;
        assoc.sctp_seg_rem = 0;
        return;
    }
    for i in frag.len {
        assoc.frag_buf.push(frag[i]);
    }
    if is_e && assoc.frag_active && assoc.sctp_seg_rem == 0 {
        app_msg_out.clear();
        for i in assoc.frag_buf.len {
            app_msg_out.push(assoc.frag_buf[i]);
        }
        assoc.frag_buf.clear();
        assoc.frag_active = false;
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

    // RFC 4960 s8.5: Validate Verification Tag against association state.
    if pkt.len >= SCTP_HEADER_LEN + 4 {
        let first_type = pkt[SCTP_HEADER_LEN];
        if first_type == SCTP_CHUNK_INIT {
            if pkt_vtag != 0 { return false; }
        } else if first_type != SCTP_CHUNK_ABORT && assoc.local_tag != 0 && pkt_vtag != assoc.local_tag {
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
            if chunk_len < SCTP_INIT_MIN_LEN { return false; }
            let init_tag, ok_it = binary::read_u32be(pkt, off + 4);
            let init_tsn, ok_tsn = binary::read_u32be(pkt, off + 16);
            if !ok_it || !ok_tsn || init_tag == 0 { return false; }

            assoc.remote_tag = init_tag;
            assoc.remote_tsn = if init_tsn == 0 { 0xFFFFFFFF } else { init_tsn - 1 };
            assoc.has_remote_tsn = false;
            assoc.established = false;
            assoc.reliable_open = false;
            assoc.unreliable_open = false;
            assoc.reliable_ssn = 0;
            assoc.unreliable_ssn = 0;
            assoc.frag_active = false;
            assoc.sctp_seg_rem = 0;
            assoc.frag_buf.clear();
            if assoc.local_tag == 0 {
                assoc.local_tag = (init_tag ^ 0x5A3C96F1) | 1;
            }
            if assoc.local_tsn == 0 {
                assoc.local_tsn = (init_tsn ^ 0x13572468) | 1;
            }

            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_init_ack(sctp_reply_out, assoc);
            logging::info("bedrock", "NetherNet SCTP INIT received -> INIT-ACK sent");
        } else if chunk_type == SCTP_CHUNK_COOKIE_ECHO {
            if assoc.remote_tag == 0 { return false; }
            assoc.established = true;
            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_simple_chunk(sctp_reply_out, SCTP_CHUNK_COOKIE_ACK);
        } else if chunk_type == SCTP_CHUNK_HEARTBEAT {
            let hb_payload = pkt[off + 4..off + chunk_len];
            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_heartbeat_ack(sctp_reply_out, hb_payload);
        } else if chunk_type == SCTP_CHUNK_SHUTDOWN {
            assoc.established = false;
            assoc.reliable_open = false;
            assoc.unreliable_open = false;
            assoc.frag_active = false;
            assoc.sctp_seg_rem = 0;
            assoc.frag_buf.clear();
            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_simple_chunk(sctp_reply_out, SCTP_CHUNK_SHUTDOWN_ACK);
        } else if chunk_type == SCTP_CHUNK_SHUTDOWN_ACK {
            assoc.established = false;
            assoc.reliable_open = false;
            assoc.unreliable_open = false;
            assoc.frag_active = false;
            assoc.sctp_seg_rem = 0;
            assoc.frag_buf.clear();
            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_simple_chunk(sctp_reply_out, SCTP_CHUNK_SHUTDOWN_COMPLETE);
        } else if chunk_type == SCTP_CHUNK_ABORT {
            assoc.established = false;
            assoc.reliable_open = false;
            assoc.unreliable_open = false;
            assoc.frag_active = false;
            assoc.sctp_seg_rem = 0;
            assoc.frag_buf.clear();
        } else if chunk_type == SCTP_CHUNK_SACK {
            // Accepted without reply
        } else if chunk_type == SCTP_CHUNK_FORWARD_TSN {
            if chunk_len < 8 { return false; }
            let new_cum_tsn, ok_ft = binary::read_u32be(pkt, off + 4);
            if ok_ft {
                if !assoc.has_remote_tsn || sctp_tsn_after(new_cum_tsn, assoc.remote_tsn) {
                    assoc.remote_tsn = new_cum_tsn;
                    assoc.has_remote_tsn = true;
                }
                need_sack = true;
            }
        } else if chunk_type == SCTP_CHUNK_DATA {
            if !assoc.established || chunk_len < SCTP_DATA_HDR_LEN { return false; }
            let tsn, ok_t = binary::read_u32be(pkt, off + 4);
            let stream_id, ok_sid = binary::read_u16be(pkt, off + 8);
            let _, ok_ssn = binary::read_u16be(pkt, off + 10);
            let ppid, ok_ppid = binary::read_u32be(pkt, off + 12);
            if !ok_t || !ok_sid || !ok_ssn || !ok_ppid { return false; }

            let is_dup = assoc.has_remote_tsn && !sctp_tsn_after(tsn, assoc.remote_tsn);
            if !is_dup {
                assoc.remote_tsn = tsn;
                assoc.has_remote_tsn = true;
            }
            need_sack = true;

            if !is_dup {
                let payload = pkt[off + SCTP_DATA_HDR_LEN..off + chunk_len];
                if ppid == SCTP_PPID_DCEP {
                    sctp_handle_dcep(assoc, src_port, dst_port, stream_id, payload, sctp_reply_out);
                } else if ppid == SCTP_PPID_BINARY {
                    sctp_handle_binary_payload(assoc, stream_id, chunk_flags, payload, app_msg_out);
                }
            }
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
        sctp_append_sack(sctp_reply_out, assoc.remote_tsn);
    }

    if sctp_reply_out.len >= SCTP_HEADER_LEN {
        sctp_finalize_packet(sctp_reply_out);
    }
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
    if SCTP_DATA_HDR_LEN + 1 + segment.len > 65535 { return false; }

    var stream_id = assoc.unreliable_stream;
    var ssn = assoc.unreliable_ssn;
    var flags = SCTP_DATA_FLAG_UBE;
    if reliable {
        stream_id = assoc.reliable_stream;
        ssn = assoc.reliable_ssn;
        assoc.reliable_ssn = sctp_inc_u16(assoc.reliable_ssn);
        flags = SCTP_DATA_FLAG_BE;
    } else {
        assoc.unreliable_ssn = sctp_inc_u16(assoc.unreliable_ssn);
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
        var stream_id = assoc.unreliable_stream;
        var ssn = assoc.unreliable_ssn;
        var flags = SCTP_DATA_FLAG_UBE;
        if reliable {
            stream_id = assoc.reliable_stream;
            ssn = assoc.reliable_ssn;
            assoc.reliable_ssn = sctp_inc_u16(assoc.reliable_ssn);
            flags = SCTP_DATA_FLAG_BE;
        } else {
            assoc.unreliable_ssn = sctp_inc_u16(assoc.unreliable_ssn);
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
