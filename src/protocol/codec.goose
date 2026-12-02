// Minecraft VarInt, VarLong, ZigZag, UTF-8 String, and 64-bit Block Position codecs.
//
// Invariants:
// - `read_i32` caps VarInt decoding at 5 bytes and `read_i64` caps VarLong at 10 bytes; truncated,
//   out-of-bounds (`at < 0 || at >= data.len`), or overlong inputs return `(0, 0, false)`.
// - `read_string` validates `0 <= slen <= max_len` and `at + vn + slen <= data.len` before slicing,
//   so malformed packets never panic or allocate.
// - `pack_pos`/`unpack_pos` use signed 26-bit X, 26-bit Z, and 12-bit Y (Java 26.3 layout).
namespace codec;

import std;
import binary;

// Pure VarInt length helper — avoids allocating a `u8[>..]` data stack in `frame_java_packet`.
fn varint_len_u32(v: u32) -> i64 {
    if (v & 0xFFFFFF80) == 0 { return 1; }
    if (v & 0xFFFFC000) == 0 { return 2; }
    if (v & 0xFFE00000) == 0 { return 3; }
    if (v & 0xF0000000) == 0 { return 4; }
    return 5;
}

// Write unsigned 32-bit VarInt (up to 5 bytes) with <128 fast path and stack buffer.
fn write_u32(out: u8[>..]&, value: u32) {
    if value < 128 {
        out.push(value as u8);
        return;
    }
    var tmp: u8[5] = [0; 5];
    var n:   i64   = 0;
    var v = value;
    while n < 5 {
        if (v & 0xFFFFFF80) == 0 {
            tmp[n] = v as u8;
            n++;
            break;
        }
        tmp[n] = ((v & 0x7F) | 0x80) as u8;
        n++;
        v = v >> 7;
    }
    if n >= 0 && n <= 5 {
        out.append(tmp[..n]);
    }
}

fn write_i32(out: u8[>..]&, value: i32) {
    write_u32(out, value as! u32);
}

// Read signed 32-bit VarInt. Returns (value, bytes_consumed, ok).
fn read_i32(data: const u8[:], at: i64) -> i32, i64, bool {
    if at < 0 || at >= data.len { return 0, 0, false; }
    var num_read: i64 = 0;
    var result:   u32 = 0;
    var idx:      i64 = at;
    while num_read < 5 && idx < data.len {
        let b = data[idx];
        idx++;
        result = result | (((b & 0x7F) as u32) << ((num_read * 7) as u32));
        num_read++;
        if (b & 0x80) == 0 {
            return result as! i32, num_read, true;
        }
    }
    return 0, 0, false;
}

// ZigZag VarInt32 (used by Bedrock Edition protocol).
fn write_zigzag32(out: u8[>..]&, value: i32) {
    let u = ((value << 1) ^ (value >> 31)) as! u32;
    write_u32(out, u);
}

fn read_zigzag32(data: const u8[:], at: i64) -> i32, i64, bool {
    let raw, n, ok = read_i32(data, at);
    if !ok { return 0, 0, false; }
    let u = raw as! u32;
    let decoded = ((u >> 1) ^ (0 - (u & 1))) as! i32;
    return decoded, n, true;
}

// ZigZag VarInt64 (used by Bedrock ActorUniqueID and EntityMetadata flags).
fn write_zigzag64(out: u8[>..]&, value: i64) {
    let u = ((value << 1) ^ (value >> 63)) as! u64;
    write_i64(out, u as! i64);
}

fn read_zigzag64(data: const u8[:], at: i64) -> i64, i64, bool {
    let raw, n, ok = read_i64(data, at);
    if !ok { return 0, 0, false; }
    let u = raw as! u64;
    let decoded = ((u >> 1) ^ (0 - (u & 1))) as! i64;
    return decoded, n, true;
}

// Write signed 64-bit VarLong (up to 10 bytes).
fn write_i64(out: u8[>..]&, value: i64) {
    var v = value as! u64;
    while true {
        if (v & 0xFFFFFFFFFFFFFF80) == 0 {
            out.push(v as u8);
            return;
        }
        out.push(((v & 0x7F) | 0x80) as u8);
        v = v >> 7;
    }
}

fn read_i64(data: const u8[:], at: i64) -> i64, i64, bool {
    if at < 0 || at >= data.len { return 0, 0, false; }
    var num_read: i64 = 0;
    var result:   u64 = 0;
    var idx:      i64 = at;
    while num_read < 10 && idx < data.len {
        let b = data[idx];
        idx++;
        result = result | (((b & 0x7F) as u64) << ((num_read * 7) as u64));
        num_read++;
        if (b & 0x80) == 0 {
            return result as! i64, num_read, true;
        }
    }
    return 0, 0, false;
}

fn write_string(out: u8[>..]&, s: const u8[:]) {
    write_i32(out, s.len as i32);
    out.append(s);
}

fn read_string(data: const u8[:], at: i64, max_len: i32) -> const u8[:], i64, bool {
    let slen, vn, ok = read_i32(data, at);
    if !ok || slen < 0 || slen > max_len { return data[..0], 0, false; }
    let start = at + vn;
    let end = start + slen;
    if start < 0 || end < start || end > data.len { return data[..0], 0, false; }
    return data[start..end], vn + slen, true;
}

// Minecraft 1.14+ 64-bit packed block position: X (26 bits) | Z (26 bits) | Y (12 bits).
fn pack_pos(x: i32, y: i32, z: i32) -> u64 {
    let ux = (x as! u64) & 0x3FFFFFF;
    let uz = (z as! u64) & 0x3FFFFFF;
    let uy = (y as! u64) & 0xFFF;
    return (ux << 38) | (uz << 12) | uy;
}

fn unpack_pos(v: u64) -> i32, i32, i32 {
    let rx = ((v >> 38) as! i64);
    let rz = (((v >> 12) & 0x3FFFFFF) as! i64);
    let ry = (v & 0xFFF) as! i64;
    let x = if rx >= 0x2000000 { (rx - 0x4000000) as i32 } else { rx as i32 };
    let z = if rz >= 0x2000000 { (rz - 0x4000000) as i32 } else { rz as i32 };
    let y = if ry >= 0x800 { (ry - 0x1000) as i32 } else { ry as i32 };
    return x, y, z;
}

// Frame a Java Edition packet: [VarInt(len(id+body))] [VarInt(id)] [body]
// Zero-data-stack framing using `varint_len_u32` (eliminates temporary `id_buf`).
fn frame_java_packet(out: u8[>..]&, packet_id: i32, body: const u8[:]) {
    let id_len = varint_len_u32(packet_id as! u32);
    write_i32(out, (id_len + body.len) as i32);
    write_i32(out, packet_id);
    out.append(body);
}

// In-place framing for small (< 128 B) Java Edition packets: reserves 1 length byte,
// writes VarInt(packet_id), and returns the byte offset of the reserved length slot.
fn begin_java_packet_small(out: u8[>..]&, packet_id: i32) -> i64 {
    let mark = out.len;
    out.push(0);
    write_i32(out, packet_id);
    return mark;
}

// Finalize a packet started by `begin_java_packet_small`. O(1) with 0 copies when
// payload < 128 bytes; shifts payload right for larger packets to emit canonical VarInt.
fn end_java_packet_small(out: u8[>..]&, mark: i64) {
    if mark < 0 || mark >= out.len { return; }
    let plen = out.len - mark - 1;
    if plen < 128 {
        out[mark] = plen as u8;
        return;
    }
    let vlen = varint_len_u32(plen as u32);
    let extra = vlen - 1;
    let old_len = out.len;
    for _ in extra {
        out.push(0);
    }
    var i = old_len - 1;
    while i > mark {
        out[i + extra] = out[i];
        i--;
    }
    var tmp: u8[5] = [0; 5];
    var n:   i64   = 0;
    var v = plen as u32;
    while n < 5 {
        if (v & 0xFFFFFF80) == 0 {
            tmp[n] = v as u8;
            n++;
            break;
        }
        tmp[n] = ((v & 0x7F) | 0x80) as u8;
        n++;
        v = v >> 7;
    }
    var k: i64 = 0;
    while k < n && mark + k < out.len {
        out[mark + k] = tmp[k];
        k++;
    }
}
