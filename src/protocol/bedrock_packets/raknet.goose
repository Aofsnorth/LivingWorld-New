// RakNet FrameSet encoders/parsers, ACK/NACK, and Flate game batch framing.
//
// Invariants:
// - `read_u24le` and `parse_frameset_frame` bounds-check `at` against `data.len` and return
//   `ok == false` on truncated headers, invalid reliability bit lengths, or out-of-range slices.
// - `write_raknet_ipv4_host` falls back cleanly to `127.0.0.1` on malformed IPv4 strings and
//   bitwise-inverts all 4 octets per RakNet v11 wire format.
namespace bedrock_packets;

import std;
import binary;
import core.net;
import protocol.codec;
import protocol.bedrock_packets.constants;

const RAK_MAX_FRAME_PAYLOAD_BYTES: i64 = 8191;    // max bytes where (len * 8) <= 65535 (u16 bit length)
const RAK_MAX_SPLIT_COUNT:         u32 = 4096;    // wire sanity cap (inbound reassembler enforces stricter MAX_SPLIT_PARTS)
const RAK_MAX_DECOMPRESS_BYTES:    i64 = 8388608; // 8 MiB strict decompression cap (matches Java MAXIMUM_UNCOMPRESSED_LENGTH)

fn write_u24le(out: u8[>..]&, v: u32) {
    out.push((v & 0xFF) as u8);
    out.push(((v >> 8) & 0xFF) as u8);
    out.push(((v >> 16) & 0xFF) as u8);
}

fn read_u24le(data: const u8[:], at: i64) -> u32, bool {
    if at < 0 || data.len - at < 3 { return 0, false; }
    let v = data[at] | ((data[at + 1] as u32) << 8) | ((data[at + 2] as u32) << 16);
    return v, true;
}

fn write_raknet_ipv4(out: u8[>..]&, port: u16) {
    out.push(4);
    out.push(128); // ~127
    out.push(255); // ~0
    out.push(255); // ~0
    out.push(254); // ~1
    binary::write_u16be(out, port);
}

fn write_raknet_ipv4_host(out: u8[>..]&, host: const u8[:], port: u16) {
    var octets: u8[4] = [127, 0, 0, 1];
    var oi:     i64   = 0;
    var cur:    i32   = 0;
    var has_digit = false;
    var ok = true;
    for i in host.len {
        let c = host[i];
        if c >= '0' && c <= '9' {
            cur = cur * 10 + (c - '0');
            if cur > 255 { ok = false; break; }
            has_digit = true;
        } else if c == '.' {
            if !has_digit || oi >= 3 { ok = false; break; }
            octets[oi] = cur as u8;
            oi++;
            cur = 0;
            has_digit = false;
        } else {
            ok = false;
            break;
        }
    }
    if ok && has_digit && oi == 3 {
        octets[3] = cur as u8;
    } else {
        octets = [127, 0, 0, 1];
    }
    out.push(4);
    out.push(octets[0] ^ 0xFF);
    out.push(octets[1] ^ 0xFF);
    out.push(octets[2] ^ 0xFF);
    out.push(octets[3] ^ 0xFF);
    binary::write_u16be(out, port);
}

// Encode a single RakNet ReliableOrdered FrameSet datagram.
fn encode_frameset_reliable_ordered(out: u8[>..]&, seq: u32, msg_idx: u32, order_idx: u32, payload: const u8[:]) {
    if payload.len < 0 || payload.len > RAK_MAX_FRAME_PAYLOAD_BYTES { return; }
    out.push(0x84);
    write_u24le(out, seq);
    out.push(REL_RELIABLE_ORDERED << 5);
    binary::write_u16be(out, (payload.len * 8) as u16);
    write_u24le(out, msg_idx);
    write_u24le(out, order_idx);
    out.push(0); // order channel 0
    out.append(payload);
}

// Encode one fragment of a split RakNet ReliableOrdered FrameSet datagram.
fn encode_frameset_reliable_ordered_split(
    out:         u8[>..]&,
    seq:         u32,
    msg_idx:     u32,
    order_idx:   u32,
    split_count: u32,
    split_id:    u16,
    split_index: u32,
    payload:     const u8[:],
) {
    if payload.len < 0 || payload.len > RAK_MAX_FRAME_PAYLOAD_BYTES { return; }
    out.push(0x84);
    write_u24le(out, seq);
    out.push((REL_RELIABLE_ORDERED << 5) | 0x10); // split flag set
    binary::write_u16be(out, (payload.len * 8) as u16);
    write_u24le(out, msg_idx);
    write_u24le(out, order_idx);
    out.push(0); // order channel 0
    binary::write_u32be(out, split_count);
    binary::write_u16be(out, split_id);
    binary::write_u32be(out, split_index);
    out.append(payload);
}

struct ParsedFrame {
    payload_start:          i64  = 0,
    payload_len:            i64  = 0,
    next_off:               i64  = 0,
    reliability:            u8   = 0,
    has_reliable_index:     bool = false,
    reliable_message_index: u32  = 0,
    has_sequenced_index:    bool = false,
    sequenced_index:        u32  = 0,
    has_ordering_index:     bool = false,
    ordering_index:         u32  = 0,
    order_channel:          u8   = 0,
    is_split:               bool = false,
    split_count:            u32  = 0,
    split_id:               u16  = 0,
    split_index:            u32  = 0,
    ok:                     bool = false,
}

// Parse one encapsulated frame starting at byte offset `at` inside a RakNet FrameSet datagram.
fn parse_frameset_frame(data: const u8[:], at: i64) -> ParsedFrame {
    var pf = ParsedFrame {};
    if at < 0 || data.len - at < 3 { return pf; }
    var off = at;
    let flags = data[off];
    off++;
    let rel = (flags >> 5) & 0x07;
    let is_split = (flags & 0x10) != 0;
    let bit_len, ok_bl = binary::read_u16be(data, off);
    if !ok_bl { return pf; }
    off += 2;
    let byte_len = ((bit_len as i64) + 7) / 8;
    pf.reliability = rel;

    // Reliable message index (3 bytes) for reliability 2, 3, 4, 6, 7
    if rel == 2 || rel == 3 || rel == 4 || rel == 6 || rel == 7 {
        let rmi, ok_rmi = read_u24le(data, off);
        if !ok_rmi { return pf; }
        pf.has_reliable_index = true;
        pf.reliable_message_index = rmi;
        off += 3;
    }
    // Sequenced index (3 bytes) for reliability 1, 4
    if rel == 1 || rel == 4 {
        let si, ok_si = read_u24le(data, off);
        if !ok_si { return pf; }
        pf.has_sequenced_index = true;
        pf.sequenced_index = si;
        off += 3;
    }
    // Ordering index (3 bytes) + channel (1 byte) for reliability 1, 3, 4, 7
    if rel == 1 || rel == 3 || rel == 4 || rel == 7 {
        let oi, ok_oi = read_u24le(data, off);
        if !ok_oi || data.len - off < 4 { return pf; }
        pf.has_ordering_index = true;
        pf.ordering_index = oi;
        pf.order_channel = data[off + 3];
        off += 4;
    }
    if is_split {
        if off > data.len || data.len - off < 10 { return pf; }
        let sc, ok_sc = binary::read_u32be(data, off);
        let sid, ok_sid = binary::read_u16be(data, off + 4);
        let si, ok_si = binary::read_u32be(data, off + 6);
        if !ok_sc || !ok_sid || !ok_si { return pf; }
        if sc == 0 || sc > RAK_MAX_SPLIT_COUNT || si >= sc { return pf; }
        pf.is_split = true;
        pf.split_count = sc;
        pf.split_id = sid;
        pf.split_index = si;
        off += 10;
    }
    if off > data.len || data.len - off < byte_len { return pf; }
    pf.payload_start = off;
    pf.payload_len = byte_len;
    pf.next_off = off + byte_len;
    pf.ok = true;
    return pf;
}

// Extract the first encapsulated payload from a RakNet FrameSet datagram (0x80..0x8F).
// Returns (payload_start, payload_len, ok).
fn extract_frameset_first_payload(data: const u8[:]) -> i64, i64, bool {
    if data.len < 7 { return 0, 0, false; }
    let pf = parse_frameset_frame(data, 4);
    if !pf.ok { return 0, 0, false; }
    return pf.payload_start, pf.payload_len, true;
}

// Encode RakNet ConnectionRequestAccepted (0x10)
fn encode_conn_request_accepted(out: u8[>..]&, client_port: u16, req_time: i64, server_time: i64) {
    out.push(RAK_CONN_REQUEST_ACCEPTED);
    write_raknet_ipv4(out, client_port);
    binary::write_u16be(out, 0); // system index
    for _ in 20 {
        write_raknet_ipv4(out, 0);
    }
    binary::write_i64be(out, req_time);
    binary::write_i64be(out, server_time);
}

fn encode_conn_request_accepted_host(out: u8[>..]&, host: const u8[:], client_port: u16, req_time: i64, server_time: i64) {
    out.push(RAK_CONN_REQUEST_ACCEPTED);
    write_raknet_ipv4_host(out, host, client_port);
    binary::write_u16be(out, 0); // system index
    for _ in 20 {
        write_raknet_ipv4(out, 0);
    }
    binary::write_i64be(out, req_time);
    binary::write_i64be(out, server_time);
}

// Encode RakNet ConnectedPong (0x03)
fn encode_connected_pong(out: u8[>..]&, ping_time: i64, pong_time: i64) {
    out.push(RAK_CONNECTED_PONG);
    binary::write_i64be(out, ping_time);
    binary::write_i64be(out, pong_time);
}

// Encode a RakNet ACK (0xC0) or NACK (0xA0) for a single sequence number.
fn encode_ack_single(out: u8[>..]&, is_nack: bool, seq: u32) {
    out.push(if is_nack { RAK_NACK } else { RAK_ACK });
    binary::write_u16be(out, 1);
    out.push(1);
    write_u24le(out, seq);
}

var g_bed_batch_framed: u8[>..] = [];
var g_bed_batch_zbuf:   u8[>..] = [];

// Wrap one Bedrock game packet inside a pre-NetworkSettings raw 0xFE batch (NO compression byte).
fn wrap_game_batch_raw(out: u8[>..]&, pk_id: i32, body: const u8[:]) {
    let id_u32 = pk_id as! u32;
    let id_len = codec::varint_len_u32(id_u32);
    out.push(RAK_GAME_BATCH);
    codec::write_u32(out, (id_len + body.len) as u32);
    codec::write_u32(out, id_u32);
    out.append(body);
}

// Wrap one Bedrock game packet inside a post-NetworkSettings 0xFE batch with compression=none (0xFF).
// Skips DEFLATE on already-compressed payloads (e.g. 131 KiB .mcpack ZIP chunks).
fn wrap_game_batch_uncompressed(out: u8[>..]&, pk_id: i32, body: const u8[:]) {
    let id_u32 = pk_id as! u32;
    let id_len = codec::varint_len_u32(id_u32);
    out.push(RAK_GAME_BATCH);
    out.push(0xFF); // compression = none
    codec::write_u32(out, (id_len + body.len) as u32);
    codec::write_u32(out, id_u32);
    out.append(body);
}

// Wrap a pre-framed multi-packet Bedrock game batch payload inside a post-NetworkSettings 0xFE batch.
fn wrap_game_batch_framed(out: u8[>..]&, framed: const u8[:]) {
    out.push(RAK_GAME_BATCH);
    if framed.len >= 256 {
        g_bed_batch_zbuf.clear();
        if net::flate_compress(framed, g_bed_batch_zbuf)
            && g_bed_batch_zbuf.len > 0
            && g_bed_batch_zbuf.len < framed.len {
            out.push(0x00); // Flate
            out.append(g_bed_batch_zbuf);
            return;
        }
    }
    out.push(0xFF); // compression = none
    out.append(framed);
}

// Wrap one Bedrock game packet inside a post-NetworkSettings 0xFE batch.
// Uses Flate (0x00) when >= 256 bytes, or none (0xFF) when smaller.
fn wrap_game_batch(out: u8[>..]&, pk_id: i32, body: const u8[:]) {
    let id_u32 = pk_id as! u32;
    let id_len = codec::varint_len_u32(id_u32);
    g_bed_batch_framed.clear();
    codec::write_u32(g_bed_batch_framed, (id_len + body.len) as u32);
    codec::write_u32(g_bed_batch_framed, id_u32);
    g_bed_batch_framed.append(body);
    wrap_game_batch_framed(out, g_bed_batch_framed);
}

// Decompress a 0xFE batch payload into `out_inner` (handling 0x00 Flate, 0xFF none, and raw pre-settings).
fn decompress_game_batch(batch: const u8[:], out_inner: u8[>..]&) -> bool {
    if batch.len < 2 || batch[0] != RAK_GAME_BATCH { return false; }
    let alg = batch[1];
    if alg == 0x00 {
        return net::flate_decompress_limit(batch[2..], RAK_MAX_DECOMPRESS_BYTES, out_inner);
    }
    if alg == 0xFF {
        out_inner.append(batch[2..]);
        return true;
    }
    // Pre-NetworkSettings raw batch (no algorithm byte)
    out_inner.append(batch[1..]);
    return true;
}

// Decompress a NetherNet DataChannel batch (no 0xFE RakNet header; compression byte appears only after NetworkSettings).
fn decompress_nethernet_batch(batch: const u8[:], compression_enabled: bool, out_inner: u8[>..]&) -> bool {
    if batch.len == 0 { return false; }
    let has_rak_prefix = batch[0] == RAK_GAME_BATCH;
    var off: i64 = 0;
    if has_rak_prefix {
        if batch.len < 2 { return false; }
        off = 1;
    }
    let rem = batch.len - off;
    if !compression_enabled {
        // Pre-NetworkSettings: reject Flate (0x00) / invalid zero-length prefix and cap raw payload size.
        if batch[off] == 0x00 || rem > RAK_MAX_DECOMPRESS_BYTES { return false; }
        if has_rak_prefix && batch[off] == 0xFF { return false; }
        out_inner.append(batch[off..]);
        return true;
    }
    if rem < 2 { return false; }
    let alg = batch[off];
    if alg == 0x00 {
        return net::flate_decompress_limit(batch[off + 1..], RAK_MAX_DECOMPRESS_BYTES, out_inner);
    }
    if alg == 0xFF {
        if rem - 1 > RAK_MAX_DECOMPRESS_BYTES { return false; }
        out_inner.append(batch[off + 1..]);
        return true;
    }
    return false;
}

// Unwrap one game packet from a decompressed batch starting at `at`.
// Returns (pk_id, body_offset, body_len, next_offset, ok).
fn unwrap_game_batch_at(batch: const u8[:], at: i64) -> i32, i64, i64, i64, bool {
    if at < 0 || at >= batch.len { return 0, 0, 0, at, false; }
    let pkt_len, n1, ok1 = codec::read_i32(batch, at);
    let rem = batch.len - at;
    let pkt_len_i64 = pkt_len as i64;
    if !ok1 || n1 <= 0 || n1 > rem || pkt_len <= 0 || pkt_len_i64 > rem - n1 { return 0, 0, 0, at, false; }
    let frame_start = at + n1;
    let raw_id, n2, ok2 = codec::read_i32(batch, frame_start);
    if !ok2 || n2 <= 0 || n2 > pkt_len_i64 { return 0, 0, 0, at, false; }
    let pk_id = raw_id & 0x3FF;
    return pk_id, frame_start + n2, pkt_len_i64 - n2, frame_start + pkt_len_i64, true;
}

// Unwrap first game packet from an uncompressed 0xFE batch.
fn unwrap_game_batch(batch: const u8[:]) -> i32, i64, i64, bool {
    if batch.len < 3 || batch[0] != RAK_GAME_BATCH { return 0, 0, 0, false; }
    var off: i64 = 1;
    if batch[off] == 0xFF || batch[off] == 0x00 {
        off++;
    }
    let pk_id, boff, blen, _, ok = unwrap_game_batch_at(batch, off);
    return pk_id, boff, blen, ok;
}
