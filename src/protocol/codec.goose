// Minecraft VarInt, VarLong, ZigZag, UTF-8 String, and 64-bit Block Position codecs.
//
// Invariants:
// - `read_i32` caps VarInt decoding at 5 bytes (rejecting overflow bits `0xF0` on byte 5) and
//   `read_i64` caps VarLong at 10 bytes (rejecting overflow bits `0xFE` on byte 10); truncated,
//   out-of-bounds (`at < 0 || at >= data.len`), or overlong inputs return `(0, 0, false)`.
// - `read_string` validates `max_len >= 0`, `0 <= slen <= max_len` (raw byte bound), overflow-safe
//   slice bounds (`slen <= data.len - start`), and strict RFC 3629 UTF-8 (`is_valid_utf8`).
// - `read_utf8_string` matches Vanilla `Utf8String.read(buf, max_chars)`: enforces
//   `0 <= slen <= max_chars * 3` bytes (in `i64`), strict RFC 3629 UTF-8, and `<= max_chars` UTF-16 code units.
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
        if num_read == 4 && (b & 0xF0) != 0 { return 0, 0, false; }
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
    let u = ((value as! u32) << 1) ^ ((value >> 31) as! u32);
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
    let u = ((value as! u64) << 1) ^ ((value >> 63) as! u64);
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
        if num_read == 9 && (b & 0xFE) != 0 { return 0, 0, false; }
        result = result | (((b & 0x7F) as u64) << ((num_read * 7) as u64));
        num_read++;
        if (b & 0x80) == 0 {
            return result as! i64, num_read, true;
        }
    }
    return 0, 0, false;
}

// Strict RFC 3629 UTF-8 validation (rejects overlong forms, UTF-16 surrogates U+D800..U+DFFF,
// > U+10FFFF, and truncated sequences) returning the decoded UTF-16 code-unit count.
fn utf8_code_units(s: const u8[:]) -> i64, bool {
    var i:     i64 = 0;
    var units: i64 = 0;
    while i < s.len {
        let b0 = s[i];
        if b0 < 0x80 {
            i++;
            units++;
        } else if b0 >= 0xC2 && b0 <= 0xDF {
            if i + 1 >= s.len || (s[i + 1] & 0xC0) != 0x80 { return 0, false; }
            i += 2;
            units++;
        } else if b0 == 0xE0 {
            if i + 2 >= s.len || s[i + 1] < 0xA0 || s[i + 1] > 0xBF || (s[i + 2] & 0xC0) != 0x80 { return 0, false; }
            i += 3;
            units++;
        } else if (b0 >= 0xE1 && b0 <= 0xEC) || (b0 >= 0xEE && b0 <= 0xEF) {
            if i + 2 >= s.len || (s[i + 1] & 0xC0) != 0x80 || (s[i + 2] & 0xC0) != 0x80 { return 0, false; }
            i += 3;
            units++;
        } else if b0 == 0xED {
            if i + 2 >= s.len || s[i + 1] < 0x80 || s[i + 1] > 0x9F || (s[i + 2] & 0xC0) != 0x80 { return 0, false; }
            i += 3;
            units++;
        } else if b0 == 0xF0 {
            if i + 3 >= s.len || s[i + 1] < 0x90 || s[i + 1] > 0xBF || (s[i + 2] & 0xC0) != 0x80 || (s[i + 3] & 0xC0) != 0x80 { return 0, false; }
            i += 4;
            units += 2;
        } else if b0 >= 0xF1 && b0 <= 0xF3 {
            if i + 3 >= s.len || (s[i + 1] & 0xC0) != 0x80 || (s[i + 2] & 0xC0) != 0x80 || (s[i + 3] & 0xC0) != 0x80 { return 0, false; }
            i += 4;
            units += 2;
        } else if b0 == 0xF4 {
            if i + 3 >= s.len || s[i + 1] < 0x80 || s[i + 1] > 0x8F || (s[i + 2] & 0xC0) != 0x80 || (s[i + 3] & 0xC0) != 0x80 { return 0, false; }
            i += 4;
            units += 2;
        } else {
            return 0, false;
        }
    }
    return units, true;
}

fn is_valid_utf8(s: const u8[:]) -> bool {
    let _, ok = utf8_code_units(s);
    return ok;
}

fn write_string(out: u8[>..]&, s: const u8[:]) {
    write_i32(out, s.len as i32);
    out.append(s);
}

// Byte-capped UTF-8 string reader (`0 <= slen <= max_len` bytes, strict RFC 3629 UTF-8).
fn read_string(data: const u8[:], at: i64, max_len: i32) -> const u8[:], i64, bool {
    if max_len < 0 { return data[..0], 0, false; }
    let slen, vn, ok = read_i32(data, at);
    if !ok || slen < 0 || slen > max_len { return data[..0], 0, false; }
    let start = at + vn;
    let slen64: i64 = slen;
    if start < 0 || start > data.len || slen64 > data.len - start { return data[..0], 0, false; }
    let end = start + slen64;
    if end < start || end > data.len { return data[..0], 0, false; }
    let slice = data[start..end];
    if !is_valid_utf8(slice) { return data[..0], 0, false; }
    return slice, vn + slen64, true;
}

// Vanilla Java `Utf8String.read(buf, max_chars)`: enforces `0 <= slen <= max_chars * 3`
// UTF-8 bytes (overflow-safe in `i64`), strict RFC 3629 UTF-8, and `<= max_chars` UTF-16 code units.
fn read_utf8_string(data: const u8[:], at: i64, max_chars: i32) -> const u8[:], i64, bool {
    if max_chars < 0 { return data[..0], 0, false; }
    let slen, vn, ok = read_i32(data, at);
    if !ok || slen < 0 { return data[..0], 0, false; }
    let max_chars64: i64 = max_chars;
    let slen64:      i64 = slen;
    if slen64 > max_chars64 * 3 { return data[..0], 0, false; }
    let start = at + vn;
    if start < 0 || start > data.len || slen64 > data.len - start { return data[..0], 0, false; }
    let end = start + slen64;
    if end < start || end > data.len { return data[..0], 0, false; }
    let slice = data[start..end];
    let units, valid = utf8_code_units(slice);
    if !valid || units > max_chars64 { return data[..0], 0, false; }
    return slice, vn + slen64, true;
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
