// Pure-Goose RFC 4960 SCTP + RFC 8832 WebRTC DCEP DataChannel + Mojang NetherNet 1-byte framing.
namespace bedrock_proto;

import std;
import binary;
import core.logging;

const SCTP_HEADER_LEN:   i64 = 12;
const SCTP_DATA_HDR_LEN: i64 = 16;
const SCTP_INIT_MIN_LEN: i64 = 20;
const SCTP_SACK_LEN:     i64 = 16;
const SCTP_A_RWND:       u32 = 262144;
const SCTP_NUM_STREAMS:  u16 = 1024;
const SCTP_FRAG_BUF_CAP: i64 = 262144;
const SCTP_MAX_SEG_SIZE: i64 = 10000;
const SCTP_CRC32C_POLY:  u32 = 0x82F63B78;

// RFC 4960 Section 3.2 Chunk Types
const SCTP_CHUNK_DATA:              u8 = 0;
const SCTP_CHUNK_INIT:              u8 = 1;
const SCTP_CHUNK_INIT_ACK:          u8 = 2;
const SCTP_CHUNK_SACK:              u8 = 3;
const SCTP_CHUNK_HEARTBEAT:         u8 = 4;
const SCTP_CHUNK_HEARTBEAT_ACK:     u8 = 5;
const SCTP_CHUNK_ABORT:             u8 = 6;
const SCTP_CHUNK_SHUTDOWN:          u8 = 7;
const SCTP_CHUNK_SHUTDOWN_ACK:      u8 = 8;
const SCTP_CHUNK_ERROR:             u8 = 9;
const SCTP_CHUNK_COOKIE_ECHO:       u8 = 10;
const SCTP_CHUNK_COOKIE_ACK:        u8 = 11;
const SCTP_CHUNK_SHUTDOWN_COMPLETE: u8 = 14;
const SCTP_CHUNK_FORWARD_TSN:       u8 = 192;

// RFC 4960 Section 3.3.1 DATA Chunk Flags
const SCTP_DATA_FLAG_E:   u8 = 0x01;
const SCTP_DATA_FLAG_B:   u8 = 0x02;
const SCTP_DATA_FLAG_U:   u8 = 0x04;
const SCTP_DATA_FLAG_BE:  u8 = 0x03;
const SCTP_DATA_FLAG_UBE: u8 = 0x07;

// RFC 4960 Section 3.3.3.1 State Cookie Parameter & RFC 3758 Forward-TSN-Supported
const SCTP_PARAM_STATE_COOKIE:        u16 = 0x0007;
const SCTP_PARAM_FORWARD_TSN_SUPPORT: u16 = 0xC000;

// RFC 8831 / RFC 8832 WebRTC DataChannel PPIDs & DCEP Message Types
const SCTP_PPID_DCEP:         u32 = 50;
const SCTP_PPID_STRING:       u32 = 51;
const SCTP_PPID_BINARY:       u32 = 53;
const SCTP_PPID_STRING_EMPTY: u32 = 56;
const SCTP_PPID_BINARY_EMPTY: u32 = 57;

const DCEP_MSG_ACK:  u8 = 0x02;
const DCEP_MSG_OPEN: u8 = 0x03;

struct SctpAssoc {
    established:       bool         = false,
    local_tag:         u32          = 0,
    remote_tag:        u32          = 0,
    local_tsn:         u32          = 0,
    remote_tsn:        u32          = 0,
    has_remote_tsn:    bool         = false,
    reliable_stream:   u16          = 0,
    unreliable_stream: u16          = 1,
    reliable_ssn:      u16          = 0,
    unreliable_ssn:    u16          = 0,
    reliable_open:     bool         = false,
    sctp_seg_rem:      u8           = 0,
    frag_buf:          u8[..262144] = [],
}

// --- Pure-Goose Castagnoli CRC-32C (RFC 4960 Section 6.8 / Appendix B) ---

fn sctp_crc32c_step(crc: u32, b: u8) -> u32 {
    var c = crc ^ b;
    for _ in 8 {
        if (c & 1) != 0 {
            c = (c >> 1) ^ SCTP_CRC32C_POLY;
        } else {
            c = c >> 1;
        }
    }
    return c;
}

fn sctp_crc32c(data: const u8[:]) -> u32 {
    var crc: u32 = 0xFFFFFFFF;
    for i in data.len {
        crc = sctp_crc32c_step(crc, data[i]);
    }
    return ~crc;
}

fn sctp_crc32c_packet(pkt: const u8[:]) -> u32 {
    var crc: u32 = 0xFFFFFFFF;
    for i in pkt.len {
        let b: u8 = if i >= 8 && i < 12 { 0 } else { pkt[i] };
        crc = sctp_crc32c_step(crc, b);
    }
    return ~crc;
}

fn sctp_finalize_packet(out: u8[>..]&) {
    if out.len < SCTP_HEADER_LEN { return; }
    out[8] = 0;
    out[9] = 0;
    out[10] = 0;
    out[11] = 0;
    let crc = sctp_crc32c(out);
    out[8] = (crc & 0xFF) as u8;
    out[9] = ((crc >> 8) & 0xFF) as u8;
    out[10] = ((crc >> 16) & 0xFF) as u8;
    out[11] = ((crc >> 24) & 0xFF) as u8;
}

// --- Wrap-Safe Serial Arithmetic & Byte Helpers ---

fn sctp_inc_u32(v: u32) -> u32 {
    if v == 0xFFFFFFFF { return 0; }
    return v + 1;
}

fn sctp_inc_u16(v: u16) -> u16 {
    if v == 0xFFFF { return 0; }
    return v + 1;
}

fn sctp_tsn_after(a: u32, b: u32) -> bool {
    if a == b { return false; }
    if a > b { return (a - b) < 0x80000000; }
    return (b - a) > 0x80000000;
}

fn sctp_bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn sctp_ensure_header(out: u8[>..]&, src_port: u16, dst_port: u16, vtag: u32) {
    if out.len > 0 { return; }
    binary::write_u16be(out, src_port);
    binary::write_u16be(out, dst_port);
    binary::write_u32be(out, vtag);
    binary::write_u32le(out, 0);
}

fn sctp_pad_chunk(out: u8[>..]&, chunk_len: i64) {
    let rem = chunk_len % 4;
    if rem != 0 {
        for _ in (4 - rem) { out.push(0); }
    }
}

// --- Chunk Encoders ---

fn sctp_append_init_ack(out: u8[>..]&, assoc: SctpAssoc&) {
    // 20-byte INIT-ACK fixed header + 8-byte State Cookie TLV + 4-byte Forward-TSN-Supported TLV
    let chunk_len: u16 = 32;
    out.push(SCTP_CHUNK_INIT_ACK);
    out.push(0);
    binary::write_u16be(out, chunk_len);
    binary::write_u32be(out, assoc.local_tag);
    binary::write_u32be(out, SCTP_A_RWND);
    binary::write_u16be(out, SCTP_NUM_STREAMS);
    binary::write_u16be(out, SCTP_NUM_STREAMS);
    binary::write_u32be(out, assoc.local_tsn);

    // Minimal State Cookie parameter (type 0x0007)
    binary::write_u16be(out, SCTP_PARAM_STATE_COOKIE);
    binary::write_u16be(out, 8);
    binary::write_u32be(out, assoc.local_tag ^ assoc.remote_tag ^ 0x4C574E4E);

    // RFC 3758 / RFC 8831 Forward-TSN-Supported parameter (type 0xC000, len 4)
    binary::write_u16be(out, SCTP_PARAM_FORWARD_TSN_SUPPORT);
    binary::write_u16be(out, 4);
}

fn sctp_append_simple_chunk(out: u8[>..]&, chunk_type: u8) {
    out.push(chunk_type);
    out.push(0);
    binary::write_u16be(out, 4);
}

fn sctp_append_heartbeat_ack(out: u8[>..]&, payload: const u8[:]) {
    let chunk_len = 4 + payload.len;
    if chunk_len > 65535 { return; }
    out.push(SCTP_CHUNK_HEARTBEAT_ACK);
    out.push(0);
    binary::write_u16be(out, chunk_len as u16);
    out.append(payload);
    sctp_pad_chunk(out, chunk_len);
}

fn sctp_append_sack(out: u8[>..]&, cum_tsn_ack: u32) {
    out.push(SCTP_CHUNK_SACK);
    out.push(0);
    binary::write_u16be(out, SCTP_SACK_LEN as u16);
    binary::write_u32be(out, cum_tsn_ack);
    binary::write_u32be(out, SCTP_A_RWND);
    binary::write_u16be(out, 0);
    binary::write_u16be(out, 0);
}

fn sctp_append_data_chunk(
    out:       u8[>..]&,
    flags:     u8,
    tsn:       u32,
    stream_id: u16,
    ssn:       u16,
    ppid:      u32,
    payload:   const u8[:],
) {
    let chunk_len = SCTP_DATA_HDR_LEN + payload.len;
    if chunk_len > 65535 { return; }
    out.push(SCTP_CHUNK_DATA);
    out.push(flags);
    binary::write_u16be(out, chunk_len as u16);
    binary::write_u32be(out, tsn);
    binary::write_u16be(out, stream_id);
    binary::write_u16be(out, ssn);
    binary::write_u32be(out, ppid);
    out.append(payload);
    sctp_pad_chunk(out, chunk_len);
}

fn sctp_append_nethernet_data_chunk(
    out:                u8[>..]&,
    flags:              u8,
    tsn:                u32,
    stream_id:          u16,
    ssn:                u16,
    segments_remaining: u8,
    segment:            const u8[:],
) {
    let chunk_len = SCTP_DATA_HDR_LEN + 1 + segment.len;
    if chunk_len > 65535 { return; }
    out.push(SCTP_CHUNK_DATA);
    out.push(flags);
    binary::write_u16be(out, chunk_len as u16);
    binary::write_u32be(out, tsn);
    binary::write_u16be(out, stream_id);
    binary::write_u16be(out, ssn);
    binary::write_u32be(out, SCTP_PPID_BINARY);
    out.push(segments_remaining);
    out.append(segment);
    sctp_pad_chunk(out, chunk_len);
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
    if !ok_ll { return; }
    let label_len = label_len_u16 as i64;
    if 12 + label_len > payload.len { return; }

    let label = payload[12..12 + label_len];
    var ack_ssn: u16 = 0;
    if sctp_bytes_eq(label, "ReliableDataChannel") {
        assoc.reliable_stream = stream_id;
        assoc.reliable_open = true;
        ack_ssn = assoc.reliable_ssn;
        assoc.reliable_ssn = sctp_inc_u16(assoc.reliable_ssn);
    } else if sctp_bytes_eq(label, "UnreliableDataChannel") {
        assoc.unreliable_stream = stream_id;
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
    flags:       u8,
    payload:     const u8[:],
    app_msg_out: u8[>..]&,
) {
    let is_b = (flags & SCTP_DATA_FLAG_B) != 0;
    let is_e = (flags & SCTP_DATA_FLAG_E) != 0;
    var frag = payload;
    if is_b {
        if payload.len < 1 { return; }
        assoc.sctp_seg_rem = payload[0];
        frag = payload[1..];
    }
    if assoc.frag_buf.len + frag.len > SCTP_FRAG_BUF_CAP {
        assoc.frag_buf.clear();
        assoc.sctp_seg_rem = 0;
        return;
    }
    for i in frag.len {
        assoc.frag_buf.push(frag[i]);
    }
    if is_e && assoc.sctp_seg_rem == 0 {
        app_msg_out.clear();
        for i in assoc.frag_buf.len {
            app_msg_out.push(assoc.frag_buf[i]);
        }
        assoc.frag_buf.clear();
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
    let expected_crc, ok_crc = binary::read_u32le(pkt, 8);
    if !ok_crc || sctp_crc32c_packet(pkt) != expected_crc { return false; }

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
            assoc.reliable_ssn = 0;
            assoc.unreliable_ssn = 0;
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
            assoc.sctp_seg_rem = 0;
            assoc.frag_buf.clear();
            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_simple_chunk(sctp_reply_out, SCTP_CHUNK_SHUTDOWN_ACK);
        } else if chunk_type == SCTP_CHUNK_SHUTDOWN_ACK {
            assoc.established = false;
            assoc.reliable_open = false;
            assoc.sctp_seg_rem = 0;
            assoc.frag_buf.clear();
            sctp_ensure_header(sctp_reply_out, src_port, dst_port, assoc.remote_tag);
            sctp_append_simple_chunk(sctp_reply_out, SCTP_CHUNK_SHUTDOWN_COMPLETE);
        } else if chunk_type == SCTP_CHUNK_ABORT {
            assoc.established = false;
            assoc.reliable_open = false;
            assoc.sctp_seg_rem = 0;
            assoc.frag_buf.clear();
        } else if chunk_type == SCTP_CHUNK_SACK {
            // Accepted without reply
        } else if chunk_type == SCTP_CHUNK_FORWARD_TSN {
            if chunk_len >= 8 {
                let new_cum_tsn, ok_ft = binary::read_u32be(pkt, off + 4);
                if ok_ft {
                    if !assoc.has_remote_tsn || sctp_tsn_after(new_cum_tsn, assoc.remote_tsn) {
                        assoc.remote_tsn = new_cum_tsn;
                        assoc.has_remote_tsn = true;
                    }
                    need_sack = true;
                }
            }
        } else if chunk_type == SCTP_CHUNK_DATA {
            if chunk_len < SCTP_DATA_HDR_LEN { return false; }
            let tsn, ok_t = binary::read_u32be(pkt, off + 4);
            let stream_id, ok_sid = binary::read_u16be(pkt, off + 8);
            let _, ok_ssn = binary::read_u16be(pkt, off + 10);
            let ppid, ok_ppid = binary::read_u32be(pkt, off + 12);
            if !ok_t || !ok_sid || !ok_ssn || !ok_ppid { return false; }

            if !assoc.has_remote_tsn || sctp_tsn_after(tsn, assoc.remote_tsn) {
                assoc.remote_tsn = tsn;
                assoc.has_remote_tsn = true;
            }
            need_sack = true;

            let payload = pkt[off + SCTP_DATA_HDR_LEN..off + chunk_len];
            if ppid == SCTP_PPID_DCEP {
                sctp_handle_dcep(assoc, src_port, dst_port, stream_id, payload, sctp_reply_out);
            } else if ppid == SCTP_PPID_BINARY {
                sctp_handle_binary_payload(assoc, chunk_flags, payload, app_msg_out);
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
