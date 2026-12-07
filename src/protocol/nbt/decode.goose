// Format-aware binary NBT decoder (Java Disk BE, Java Network, Bedrock Disk LE, Bedrock Network).
//
// Invariants:
// - Bounds-checks every string (`<= MAX_STRING_LEN`), array length, remaining byte count, and
//   nesting depth (`<= MAX_NESTING_DEPTH`), returning `false` on malformed or truncated inputs.
// - Dispatches endianness and integer coding strictly by `fmt`: Java Disk/Network (big-endian;
//   Java Network uses nameless root compound), Bedrock Disk (LE), Bedrock Network (VarUInt32/ZigZag).
namespace nbt;

import std;
import binary;
import protocol.codec;
import protocol.nbt.dom;

const NBT_MIN_VARINT_ELEM:     i64 = 1;
const NBT_MIN_INT_ELEM_BE:     i64 = 4;
const NBT_MIN_LONG_ELEM_BE:    i64 = 8;
const MAX_DECODED_BYTES:       i64 = 2097152; // 2 MiB (matches Vanilla NbtAccounter default quota)
const NBT_NODE_OVERHEAD_BYTES: i64 = 48;      // Per-node baseline accounting overhead

fn account_nbt_bytes(used_bytes: i64&, max_bytes: i64, add: i64, err_out: u8[>..]&) -> bool {
    if add < 0 || add > max_bytes - used_bytes {
        format(err_out, "NBT decoded byte budget exceeded (> ", max_bytes, ")");
        return false;
    }
    used_bytes += add;
    return true;
}

fn read_fmt_str(data: const u8[:], pos: i64&, fmt: u8) -> const u8[:], bool {
    var slen: i64 = 0;
    if fmt == FORMAT_BEDROCK_NETWORK {
        let raw, n, ok = codec::read_i32(data, pos);
        if !ok { return data[..0], false; }
        let u = raw as! u32;
        if u > (MAX_STRING_LEN as u32) { return data[..0], false; }
        slen = u;
        pos += n;
    } else if fmt == FORMAT_BEDROCK_DISK {
        let u, ok = binary::read_u16le(data, pos);
        if !ok { return data[..0], false; }
        slen = u;
        pos += 2;
    } else {
        let u, ok = binary::read_u16be(data, pos);
        if !ok { return data[..0], false; }
        slen = u;
        pos += 2;
    }
    if pos < 0 || pos > data.len || slen < 0 || slen > MAX_STRING_LEN || slen > data.len - pos { return data[..0], false; }
    let slice = data[pos..pos + slen];
    pos += slen;
    return slice, true;
}

fn read_fmt_i16(data: const u8[:], pos: i64&, fmt: u8) -> i16, bool {
    if fmt == FORMAT_BEDROCK_DISK || fmt == FORMAT_BEDROCK_NETWORK {
        let v, ok = binary::read_i16le(data, pos);
        if !ok { return 0, false; }
        pos += 2;
        return v, true;
    }
    let v, ok = binary::read_i16be(data, pos);
    if !ok { return 0, false; }
    pos += 2;
    return v, true;
}

fn read_fmt_i32(data: const u8[:], pos: i64&, fmt: u8) -> i32, bool {
    if fmt == FORMAT_BEDROCK_NETWORK {
        let v, n, ok = codec::read_zigzag32(data, pos);
        if !ok { return 0, false; }
        pos += n;
        return v, true;
    }
    if fmt == FORMAT_BEDROCK_DISK {
        let v, ok = binary::read_i32le(data, pos);
        if !ok { return 0, false; }
        pos += 4;
        return v, true;
    }
    let v, ok = binary::read_i32be(data, pos);
    if !ok { return 0, false; }
    pos += 4;
    return v, true;
}

fn read_fmt_i64(data: const u8[:], pos: i64&, fmt: u8) -> i64, bool {
    if fmt == FORMAT_BEDROCK_NETWORK {
        let v, n, ok = codec::read_zigzag64(data, pos);
        if !ok { return 0, false; }
        pos += n;
        return v, true;
    }
    if fmt == FORMAT_BEDROCK_DISK {
        let v, ok = binary::read_i64le(data, pos);
        if !ok { return 0, false; }
        pos += 8;
        return v, true;
    }
    let v, ok = binary::read_i64be(data, pos);
    if !ok { return 0, false; }
    pos += 8;
    return v, true;
}

fn read_fmt_f32(data: const u8[:], pos: i64&, fmt: u8) -> f32, bool {
    if fmt == FORMAT_BEDROCK_DISK || fmt == FORMAT_BEDROCK_NETWORK {
        let v, ok = binary::read_f32le(data, pos);
        if !ok { return 0.0, false; }
        pos += 4;
        return v, true;
    }
    let v, ok = binary::read_f32be(data, pos);
    if !ok { return 0.0, false; }
    pos += 4;
    return v, true;
}

fn read_fmt_f64(data: const u8[:], pos: i64&, fmt: u8) -> f64, bool {
    if fmt == FORMAT_BEDROCK_DISK || fmt == FORMAT_BEDROCK_NETWORK {
        let v, ok = binary::read_f64le(data, pos);
        if !ok { return 0.0, false; }
        pos += 8;
        return v, true;
    }
    let v, ok = binary::read_f64be(data, pos);
    if !ok { return 0.0, false; }
    pos += 8;
    return v, true;
}

recursive fn decode_payload_budgeted(
    data:       const u8[:],
    pos:        i64&,
    tag:        u8,
    fmt:        u8,
    depth:      i32,
    used_bytes: i64&,
    max_bytes:  i64,
    doc:        NbtDoc&,
    err_out:    u8[>..]&,
) -> i64, bool {
    if pos < 0 || pos > data.len {
        err_out.append("invalid NBT read offset");
        return -1, false;
    }
    if depth > MAX_NESTING_DEPTH {
        format(err_out, "NBT nesting depth limit exceeded (> ", MAX_NESTING_DEPTH, ")");
        return -1, false;
    }
    if doc.nodes.len >= MAX_NODES {
        err_out.append("NBT node limit exceeded");
        return -1, false;
    }
    if !account_nbt_bytes(used_bytes, max_bytes, NBT_NODE_OVERHEAD_BYTES, err_out) {
        return -1, false;
    }
    if tag == TAG_BYTE {
        if pos >= data.len { err_out.append("truncated TAG_Byte"); return -1, false; }
        let v = data[pos] as! i8;
        pos++;
        return new_byte(doc, v), true;
    }
    if tag == TAG_SHORT {
        let v, ok = read_fmt_i16(data, pos, fmt);
        if !ok { err_out.append("truncated TAG_Short"); return -1, false; }
        return new_short(doc, v), true;
    }
    if tag == TAG_INT {
        let v, ok = read_fmt_i32(data, pos, fmt);
        if !ok { err_out.append("truncated TAG_Int"); return -1, false; }
        return new_int(doc, v), true;
    }
    if tag == TAG_LONG {
        let v, ok = read_fmt_i64(data, pos, fmt);
        if !ok { err_out.append("truncated TAG_Long"); return -1, false; }
        return new_long(doc, v), true;
    }
    if tag == TAG_FLOAT {
        let v, ok = read_fmt_f32(data, pos, fmt);
        if !ok { err_out.append("truncated TAG_Float"); return -1, false; }
        return new_float(doc, v), true;
    }
    if tag == TAG_DOUBLE {
        let v, ok = read_fmt_f64(data, pos, fmt);
        if !ok { err_out.append("truncated TAG_Double"); return -1, false; }
        return new_double(doc, v), true;
    }
    if tag == TAG_BYTE_ARRAY {
        let alen, ok = read_fmt_i32(data, pos, fmt);
        if !ok || alen < 0 || alen > MAX_ARRAY_LEN || alen > data.len - pos {
            err_out.append("invalid or truncated TAG_Byte_Array length");
            return -1, false;
        }
        let alen64: i64 = alen;
        if !account_nbt_bytes(used_bytes, max_bytes, alen64, err_out) {
            return -1, false;
        }
        let off = doc.bytes.len;
        for i in alen {
            doc.bytes.push(data[pos + i] as! i8);
        }
        pos += alen;
        return alloc_node(doc, NbtNode { tag: TAG_BYTE_ARRAY, data_off: off, data_len: alen }), true;
    }
    if tag == TAG_STRING {
        let s, ok = read_fmt_str(data, pos, fmt);
        if !ok { err_out.append("truncated TAG_String"); return -1, false; }
        if !account_nbt_bytes(used_bytes, max_bytes, s.len, err_out) {
            return -1, false;
        }
        return new_string(doc, s), true;
    }
    if tag == TAG_LIST {
        if pos >= data.len { err_out.append("truncated TAG_List elem_tag"); return -1, false; }
        let etag = data[pos];
        pos++;
        let llen, ok = read_fmt_i32(data, pos, fmt);
        if !ok || llen < 0 || llen > MAX_ARRAY_LEN {
            err_out.append("invalid or truncated TAG_List length");
            return -1, false;
        }
        if etag > TAG_LONG_ARRAY {
            err_out.append("unknown TAG_List element tag");
            return -1, false;
        }
        if llen > 0 && etag == TAG_END {
            err_out.append("illegal TAG_List with TAG_End elements and positive length");
            return -1, false;
        }
        if llen > data.len - pos {
            err_out.append("TAG_List length exceeds remaining bytes");
            return -1, false;
        }
        let llen64: i64 = llen;
        if llen64 > (max_bytes - used_bytes) / NBT_NODE_OVERHEAD_BYTES {
            format(err_out, "NBT decoded byte budget exceeded (> ", max_bytes, ")");
            return -1, false;
        }
        let lidx = new_list(doc, etag);
        for _ in llen {
            let child_depth = if etag == TAG_COMPOUND || etag == TAG_LIST { depth + 1 } else { depth };
            let cidx, cok = decode_payload_budgeted(data, pos, etag, fmt, child_depth, used_bytes, max_bytes, doc, err_out);
            if !cok { return -1, false; }
            attach_child_raw(doc, lidx, cidx);
        }
        return lidx, true;
    }
    if tag == TAG_COMPOUND {
        let comp = new_compound(doc);
        while true {
            if pos >= data.len {
                err_out.append("unterminated TAG_Compound (missing TAG_End)");
                return -1, false;
            }
            let ctag = data[pos];
            pos++;
            if ctag == TAG_END { break; }
            if ctag > TAG_LONG_ARRAY {
                format(err_out, "unknown NBT tag type ", ctag);
                return -1, false;
            }
            let cname, nok = read_fmt_str(data, pos, fmt);
            if !nok {
                err_out.append("truncated NBT tag name");
                return -1, false;
            }
            if !account_nbt_bytes(used_bytes, max_bytes, cname.len, err_out) {
                return -1, false;
            }
            let noff, nlen = store_str(doc, cname);
            let child_depth = if ctag == TAG_COMPOUND || ctag == TAG_LIST { depth + 1 } else { depth };
            let cidx, cok = decode_payload_budgeted(data, pos, ctag, fmt, child_depth, used_bytes, max_bytes, doc, err_out);
            if !cok { return -1, false; }
            compound_put_named_slice(doc, comp, noff, nlen, cidx);
        }
        return comp, true;
    }
    if tag == TAG_INT_ARRAY {
        let alen, ok = read_fmt_i32(data, pos, fmt);
        let min_elem = if fmt == FORMAT_BEDROCK_NETWORK { NBT_MIN_VARINT_ELEM } else { NBT_MIN_INT_ELEM_BE };
        if !ok || alen < 0 || alen > MAX_ARRAY_LEN || alen > (data.len - pos) / min_elem {
            err_out.append("invalid or truncated TAG_Int_Array length");
            return -1, false;
        }
        let alen64: i64 = alen;
        if !account_nbt_bytes(used_bytes, max_bytes, alen64 * 4, err_out) {
            return -1, false;
        }
        let off = doc.ints.len;
        for _ in alen {
            let v, vok = read_fmt_i32(data, pos, fmt);
            if !vok { err_out.append("truncated TAG_Int_Array element"); return -1, false; }
            doc.ints.push(v);
        }
        return alloc_node(doc, NbtNode { tag: TAG_INT_ARRAY, data_off: off, data_len: alen }), true;
    }
    if tag == TAG_LONG_ARRAY {
        let alen, ok = read_fmt_i32(data, pos, fmt);
        let min_elem = if fmt == FORMAT_BEDROCK_NETWORK { NBT_MIN_VARINT_ELEM } else { NBT_MIN_LONG_ELEM_BE };
        if !ok || alen < 0 || alen > MAX_ARRAY_LEN || alen > (data.len - pos) / min_elem {
            err_out.append("invalid or truncated TAG_Long_Array length");
            return -1, false;
        }
        let alen64: i64 = alen;
        if !account_nbt_bytes(used_bytes, max_bytes, alen64 * 8, err_out) {
            return -1, false;
        }
        let off = doc.longs.len;
        for _ in alen {
            let v, vok = read_fmt_i64(data, pos, fmt);
            if !vok { err_out.append("truncated TAG_Long_Array element"); return -1, false; }
            doc.longs.push(v);
        }
        return alloc_node(doc, NbtNode { tag: TAG_LONG_ARRAY, data_off: off, data_len: alen }), true;
    }
    format(err_out, "unsupported NBT tag ", tag);
    return -1, false;
}

fn decode_payload(
    data:    const u8[:],
    pos:     i64&,
    tag:     u8,
    fmt:     u8,
    depth:   i32,
    doc:     NbtDoc&,
    err_out: u8[>..]&,
) -> i64, bool {
    var used_bytes: i64 = 0;
    return decode_payload_budgeted(data, pos, tag, fmt, depth, used_bytes, MAX_DECODED_BYTES, doc, err_out);
}

fn decode_doc(data: const u8[:], fmt: u8, doc: NbtDoc&, err_out: u8[>..]&) -> i64, i64, bool {
    clear_doc(doc);
    err_out.clear();
    if data.len == 0 {
        err_out.append("empty NBT buffer");
        return -1, 0, false;
    }
    var pos:        i64 = 0;
    var used_bytes: i64 = 0;
    let rtag = data[pos];
    pos++;
    if rtag == TAG_END || rtag > TAG_LONG_ARRAY {
        format(err_out, "invalid root NBT tag ", rtag);
        return -1, 0, false;
    }
    if fmt != FORMAT_JAVA_NETWORK {
        let rname, ok = read_fmt_str(data, pos, fmt);
        if !ok {
            err_out.append("truncated root NBT name");
            return -1, 0, false;
        }
        if !account_nbt_bytes(used_bytes, MAX_DECODED_BYTES, rname.len, err_out) {
            return -1, 0, false;
        }
        let off, len = store_str(doc, rname);
        doc.root_name_off = off;
        doc.root_name_len = len;
    }
    let root_idx, ok = decode_payload_budgeted(data, pos, rtag, fmt, 1, used_bytes, MAX_DECODED_BYTES, doc, err_out);
    if !ok { return -1, 0, false; }
    doc.root_idx = root_idx;
    return root_idx, pos, true;
}
