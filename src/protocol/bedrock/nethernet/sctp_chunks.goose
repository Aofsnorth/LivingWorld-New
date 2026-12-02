// Pure-Goose RFC 4960 SCTP Constants, SctpAssoc State, CRC-32C, and Chunk Encoders.
namespace bedrock_proto;

import std;
import binary;

const SCTP_HEADER_LEN:       i64 = 12;
const SCTP_DATA_HDR_LEN:     i64 = 16;
const SCTP_INIT_MIN_LEN:     i64 = 20;
const SCTP_SACK_LEN:         i64 = 16;
const SCTP_A_RWND:           u32 = 262144;
const SCTP_NUM_STREAMS:      u16 = 1024;
const SCTP_FRAG_BUF_CAP:     i64 = 262144;
const SCTP_MAX_SEG_SIZE:     i64 = 10000;
const SCTP_CRC32C_POLY:      u32 = 0x82F63B78;
const SCTP_RETX_SLOTS:       i64 = 128;
const SCTP_RETX_MASK:        u32 = 127;
const SCTP_RETX_PKT_CAP:     i64 = 1280;
const SCTP_FAST_RETX_THRESH: u8  = 3;
const SCTP_RTO_INIT_NS:      i64 = 250000000;
const SCTP_RTO_MAX_NS:       i64 = 3000000000;
const SCTP_MAX_RETRIES:      u8  = 12;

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

struct SctpRetxEntry {
    valid:     bool     = false,
    acked:     bool     = false,
    fast_retx: bool     = false,
    tsn:       u32      = 0,
    len:       u16      = 0,
    miss_cnt:  u8       = 0,
    retries:   u8       = 0,
    sent_ns:   i64      = 0,
    data:      u8[1280] = [0; 1280],
}

struct SctpRetxRing {
    entries: SctpRetxEntry[128] = [SctpRetxEntry {}; 128],
}

struct SctpAssoc {
    established:       bool         = false,
    local_tag:         u32          = 0,
    remote_tag:        u32          = 0,
    local_tsn:         u32          = 0,
    remote_tsn:        u32          = 0,
    has_remote_tsn:    bool         = false,
    cum_tsn_acked:     u32          = 0,
    has_cum_acked:     bool         = false,
    rto_ns:            i64          = SCTP_RTO_INIT_NS,
    unacked_count:     i32          = 0,
    retx_sent:         u64          = 0,
    fast_retx_cnt:     u64          = 0,
    rto_retx_cnt:      u64          = 0,
    reliable_stream:   u16          = 0,
    unreliable_stream: u16          = 1,
    reliable_ssn:      u16          = 0,
    unreliable_ssn:    u16          = 0,
    reliable_open:     bool         = false,
    unreliable_open:   bool         = false,
    frag_active:       bool         = false,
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
