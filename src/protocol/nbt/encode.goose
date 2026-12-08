// Low-level big-endian NBT writers and format-aware binary NBT encoder.
//
// Invariants:
// - `begin_network_compound` emits the Java 26.3 (Protocol 777) nameless root compound byte
//   (`TAG_COMPOUND` without name length); callers must pair every `begin_*compound` with `end_compound`.
// - `read_string_payload` validates `at >= 0` and `at + 2 + slen <= data.len` before returning a slice.
namespace nbt;

import std;
import binary;
import protocol.codec;
import protocol.nbt.dom;

// --- Low-level big-endian writers (preserved for existing Java packet callers) ---

fn write_tag_header(out: u8[>..]&, tag_type: u8, name: const u8[:]) {
    let max_len: i64 = MAX_STRING_LEN;
    let n = if name.len > max_len { max_len } else { name.len };
    out.push(tag_type);
    binary::write_u16be(out, n as u16);
    out.append(name[..n]);
}

fn begin_network_compound(out: u8[>..]&) {
    // 1.20.2+/26.3 network NBT omits root compound name
    out.push(TAG_COMPOUND);
}

fn begin_compound(out: u8[>..]&, name: const u8[:]) {
    write_tag_header(out, TAG_COMPOUND, name);
}

fn end_compound(out: u8[>..]&) {
    out.push(TAG_END);
}

fn write_byte(out: u8[>..]&, name: const u8[:], v: i8) {
    write_tag_header(out, TAG_BYTE, name);
    out.push(v as! u8);
}

fn write_short(out: u8[>..]&, name: const u8[:], v: i16) {
    write_tag_header(out, TAG_SHORT, name);
    binary::write_i16be(out, v);
}

fn write_int(out: u8[>..]&, name: const u8[:], v: i32) {
    write_tag_header(out, TAG_INT, name);
    binary::write_i32be(out, v);
}

fn write_long(out: u8[>..]&, name: const u8[:], v: i64) {
    write_tag_header(out, TAG_LONG, name);
    binary::write_i64be(out, v);
}

fn write_float(out: u8[>..]&, name: const u8[:], v: f32) {
    write_tag_header(out, TAG_FLOAT, name);
    binary::write_f32be(out, v);
}

fn write_double(out: u8[>..]&, name: const u8[:], v: f64) {
    write_tag_header(out, TAG_DOUBLE, name);
    binary::write_f64be(out, v);
}

fn write_string(out: u8[>..]&, name: const u8[:], v: const u8[:]) {
    let max_len: i64 = MAX_STRING_LEN;
    let n = if v.len > max_len { max_len } else { v.len };
    write_tag_header(out, TAG_STRING, name);
    binary::write_u16be(out, n as u16);
    out.append(v[..n]);
}

// Network NBT translate text component: {"translate": key, "with": [{"text": arg_text}]}.
fn write_translate_component(out: u8[>..]&, key: const u8[:], arg_text: const u8[:]) {
    begin_network_compound(out);
    write_string(out, "translate", key);
    write_tag_header(out, TAG_LIST, "with");
    out.push(TAG_COMPOUND);
    binary::write_i32be(out, 1);
    write_string(out, "text", arg_text);
    end_compound(out);
    end_compound(out);
}

// Network NBT translate text component with 0..N string arguments (Java 26.3 CommandSourceStack).
fn write_translate_component_params(out: u8[>..]&, key: const u8[:], params: const u8[..64][:]) {
    begin_network_compound(out);
    write_string(out, "translate", key);
    if params.len > 0 {
        write_tag_header(out, TAG_LIST, "with");
        out.push(TAG_COMPOUND);
        binary::write_i32be(out, params.len as i32);
        for i in params.len {
            write_string(out, "text", params[i]);
            end_compound(out);
        }
    }
    end_compound(out);
}

fn write_translate_component_ints(out: u8[>..]&, key: const u8[:], params: const i32[:]) {
    begin_network_compound(out);
    begin_list(out, "with", TAG_INT, params.len as i32);
    for value in params { binary::write_i32be(out, value); }
    write_string(out, "translate", key);
    end_compound(out);
}

fn write_byte_array(out: u8[>..]&, name: const u8[:], vals: const i8[:]) {
    write_tag_header(out, TAG_BYTE_ARRAY, name);
    binary::write_i32be(out, vals.len as i32);
    for v in vals { out.push(v as! u8); }
}

fn write_int_array(out: u8[>..]&, name: const u8[:], vals: const i32[:]) {
    write_tag_header(out, TAG_INT_ARRAY, name);
    binary::write_i32be(out, vals.len as i32);
    for v in vals { binary::write_i32be(out, v); }
}

fn write_long_array(out: u8[>..]&, name: const u8[:], vals: const i64[:]) {
    write_tag_header(out, TAG_LONG_ARRAY, name);
    binary::write_i32be(out, vals.len as i32);
    for v in vals { binary::write_i64be(out, v); }
}

fn begin_list(out: u8[>..]&, name: const u8[:], elem_tag: u8, count: i32) {
    write_tag_header(out, TAG_LIST, name);
    out.push(elem_tag);
    binary::write_i32be(out, count);
}

fn read_string_payload(data: const u8[:], at: i64) -> const u8[:], i64, bool {
    if at < 0 || at > data.len - 2 { return data[..0], 0, false; }
    let slen, ok = binary::read_u16be(data, at);
    if !ok || slen > data.len - at - 2 { return data[..0], 0, false; }
    return data[at + 2..at + 2 + slen], 2 + slen, true;
}

// --- Format-aware Binary NBT Encoder ---

fn write_fmt_str(out: u8[>..]&, s: const u8[:], fmt: u8) {
    let max_len: i64 = MAX_STRING_LEN;
    let n = if s.len > max_len { max_len } else { s.len };
    if fmt == FORMAT_BEDROCK_NETWORK {
        codec::write_u32(out, n as u32);
    } else if fmt == FORMAT_BEDROCK_DISK {
        binary::write_u16le(out, n as u16);
    } else {
        binary::write_u16be(out, n as u16);
    }
    out.append(s[..n]);
}

fn write_fmt_i16(out: u8[>..]&, v: i16, fmt: u8) {
    if fmt == FORMAT_BEDROCK_DISK || fmt == FORMAT_BEDROCK_NETWORK {
        binary::write_i16le(out, v);
    } else {
        binary::write_i16be(out, v);
    }
}

fn write_fmt_i32(out: u8[>..]&, v: i32, fmt: u8) {
    if fmt == FORMAT_BEDROCK_NETWORK {
        codec::write_zigzag32(out, v);
    } else if fmt == FORMAT_BEDROCK_DISK {
        binary::write_i32le(out, v);
    } else {
        binary::write_i32be(out, v);
    }
}

fn write_fmt_i64(out: u8[>..]&, v: i64, fmt: u8) {
    if fmt == FORMAT_BEDROCK_NETWORK {
        codec::write_zigzag64(out, v);
    } else if fmt == FORMAT_BEDROCK_DISK {
        binary::write_i64le(out, v);
    } else {
        binary::write_i64be(out, v);
    }
}

fn write_fmt_f32(out: u8[>..]&, v: f32, fmt: u8) {
    if fmt == FORMAT_BEDROCK_DISK || fmt == FORMAT_BEDROCK_NETWORK {
        binary::write_f32le(out, v);
    } else {
        binary::write_f32be(out, v);
    }
}

fn write_fmt_f64(out: u8[>..]&, v: f64, fmt: u8) {
    if fmt == FORMAT_BEDROCK_DISK || fmt == FORMAT_BEDROCK_NETWORK {
        binary::write_f64le(out, v);
    } else {
        binary::write_f64be(out, v);
    }
}

recursive fn encode_payload(doc: NbtDoc&, idx: i64, fmt: u8, depth: i32, out: u8[>..]&) -> bool {
    if depth > MAX_NESTING_DEPTH || idx < 0 || idx >= doc.nodes.len { return false; }
    let n = doc.nodes[idx];
    if n.tag == TAG_BYTE { out.push((n.i_val as i8) as! u8); return true; }
    if n.tag == TAG_SHORT { write_fmt_i16(out, n.i_val as i16, fmt); return true; }
    if n.tag == TAG_INT { write_fmt_i32(out, n.i_val as i32, fmt); return true; }
    if n.tag == TAG_LONG { write_fmt_i64(out, n.i_val, fmt); return true; }
    if n.tag == TAG_FLOAT { write_fmt_f32(out, n.f32_val, fmt); return true; }
    if n.tag == TAG_DOUBLE { write_fmt_f64(out, n.f64_val, fmt); return true; }
    if n.tag == TAG_BYTE_ARRAY {
        if n.data_len < 0 || n.data_len > MAX_ARRAY_LEN || n.data_off < 0 || n.data_off > doc.bytes.len || n.data_len > doc.bytes.len - n.data_off {
            return false;
        }
        write_fmt_i32(out, n.data_len as i32, fmt);
        for i in n.data_len { out.push(doc.bytes[n.data_off + i] as! u8); }
        return true;
    }
    if n.tag == TAG_STRING {
        if n.data_len < 0 || n.data_len > MAX_STRING_LEN || n.data_off < 0 || n.data_off > doc.strings.len || n.data_len > doc.strings.len - n.data_off {
            return false;
        }
        write_fmt_str(out, doc.strings[n.data_off..n.data_off + n.data_len], fmt);
        return true;
    }
    if n.tag == TAG_LIST {
        if n.child_count < 0 || n.child_count > MAX_ARRAY_LEN { return false; }
        let etag = if n.child_count == 0 { TAG_END } else { n.elem_tag };
        if n.child_count > 0 && (etag == TAG_END || etag > TAG_LONG_ARRAY) { return false; }
        out.push(etag);
        write_fmt_i32(out, n.child_count as i32, fmt);
        var cur = n.first_child;
        var emitted: i64 = 0;
        while cur >= 0 {
            if cur >= doc.nodes.len || emitted >= n.child_count { return false; }
            if doc.nodes[cur].tag != etag { return false; }
            let next_depth = if etag == TAG_COMPOUND || etag == TAG_LIST { depth + 1 } else { depth };
            if !encode_payload(doc, cur, fmt, next_depth, out) { return false; }
            cur = doc.nodes[cur].next_sibling;
            emitted++;
        }
        return emitted == n.child_count;
    }
    if n.tag == TAG_COMPOUND {
        var cur = n.first_child;
        while cur >= 0 {
            if cur >= doc.nodes.len { return false; }
            let cn = doc.nodes[cur];
            if cn.tag == TAG_END || cn.tag > TAG_LONG_ARRAY { return false; }
            if cn.name_len < 0 || cn.name_len > MAX_STRING_LEN || cn.name_off < 0 || cn.name_off > doc.strings.len || cn.name_len > doc.strings.len - cn.name_off {
                return false;
            }
            out.push(cn.tag);
            write_fmt_str(out, doc.strings[cn.name_off..cn.name_off + cn.name_len], fmt);
            let next_depth = if cn.tag == TAG_COMPOUND || cn.tag == TAG_LIST { depth + 1 } else { depth };
            if !encode_payload(doc, cur, fmt, next_depth, out) { return false; }
            cur = cn.next_sibling;
        }
        out.push(TAG_END);
        return true;
    }
    if n.tag == TAG_INT_ARRAY {
        if n.data_len < 0 || n.data_len > MAX_ARRAY_LEN || n.data_off < 0 || n.data_off > doc.ints.len || n.data_len > doc.ints.len - n.data_off {
            return false;
        }
        write_fmt_i32(out, n.data_len as i32, fmt);
        for i in n.data_len { write_fmt_i32(out, doc.ints[n.data_off + i], fmt); }
        return true;
    }
    if n.tag == TAG_LONG_ARRAY {
        if n.data_len < 0 || n.data_len > MAX_ARRAY_LEN || n.data_off < 0 || n.data_off > doc.longs.len || n.data_len > doc.longs.len - n.data_off {
            return false;
        }
        write_fmt_i32(out, n.data_len as i32, fmt);
        for i in n.data_len { write_fmt_i64(out, doc.longs[n.data_off + i], fmt); }
        return true;
    }
    return false;
}

fn encode_doc(doc: NbtDoc&, root_idx: i64, root_name: const u8[:], fmt: u8, out: u8[>..]&) -> bool {
    if root_idx < 0 || root_idx >= doc.nodes.len { return false; }
    let rtag = doc.nodes[root_idx].tag;
    if rtag == TAG_END || rtag > TAG_LONG_ARRAY { return false; }
    if fmt != FORMAT_JAVA_NETWORK && root_name.len > MAX_STRING_LEN { return false; }
    out.push(rtag);
    if fmt != FORMAT_JAVA_NETWORK {
        write_fmt_str(out, root_name, fmt);
    }
    return encode_payload(doc, root_idx, fmt, 1, out);
}
