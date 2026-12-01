// Binary NBT & SNBT codec for Java Edition 26.3 (Protocol 777, DataVersion 5023)
// and Bedrock Edition 26.66 (Protocol 2225, Disk LE & NetworkLittleEndian).
namespace nbt;

import std;
import binary;
import math;
import protocol.codec;
import world.persistence_upgrade;

const TAG_END:        u8 = 0;
const TAG_BYTE:       u8 = 1;
const TAG_SHORT:      u8 = 2;
const TAG_INT:        u8 = 3;
const TAG_LONG:       u8 = 4;
const TAG_FLOAT:      u8 = 5;
const TAG_DOUBLE:     u8 = 6;
const TAG_BYTE_ARRAY: u8 = 7;
const TAG_STRING:     u8 = 8;
const TAG_LIST:       u8 = 9;
const TAG_COMPOUND:   u8 = 10;
const TAG_INT_ARRAY:  u8 = 11;
const TAG_LONG_ARRAY: u8 = 12;

const FORMAT_JAVA_DISK:       u8 = 0; // Big-endian, named root compound
const FORMAT_JAVA_NETWORK:    u8 = 1; // Big-endian, Java 1.20.2+/26.3 nameless root compound
const FORMAT_BEDROCK_DISK:    u8 = 2; // Little-endian, named root compound
const FORMAT_BEDROCK_NETWORK: u8 = 3; // NetworkLittleEndian (VarUInt32 strings, ZigZag32/64)

const MAX_NESTING_DEPTH: i32 = 512;
const MAX_STRING_LEN:    i32 = 65535;
const MAX_ARRAY_LEN:     i32 = 4194304;
const MAX_NODES:         i64 = 1048576;

// --- Low-level big-endian writers (preserved for existing Java packet callers) ---

fn write_tag_header(out: u8[>..]&, tag_type: u8, name: const u8[:]) {
    out.push(tag_type);
    binary::write_u16be(out, name.len as u16);
    out.append(name);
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
    write_tag_header(out, TAG_STRING, name);
    binary::write_u16be(out, v.len as u16);
    out.append(v);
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
    let slen, ok = binary::read_u16be(data, at);
    if !ok || at + 2 + slen > data.len { return data[..0], 0, false; }
    return data[at + 2..at + 2 + slen], 2 + slen, true;
}

// --- Flat-arena NBT DOM (zero-GC, recursion-safe) ---

struct NbtNode {
    tag:          u8  = TAG_END,
    elem_tag:     u8  = TAG_END,
    name_off:     i64 = 0,
    name_len:     i64 = 0,
    i_val:        i64 = 0,
    f32_val:      f32 = 0.0,
    f64_val:      f64 = 0.0,
    data_off:     i64 = 0,
    data_len:     i64 = 0,
    first_child:  i64 = -1,
    last_child:   i64 = -1,
    next_sibling: i64 = -1,
    child_count:  i64 = 0,
}

root struct NbtDoc {
    nodes:         NbtNode[>..] = [],
    strings:       u8[>..]      = [],
    bytes:         i8[>..]      = [],
    ints:          i32[>..]     = [],
    longs:         i64[>..]     = [],
    root_idx:      i64          = -1,
    root_name_off: i64          = 0,
    root_name_len: i64          = 0,
}

fn clear_doc(doc: NbtDoc&) {
    doc.nodes.clear();
    doc.strings.clear();
    doc.bytes.clear();
    doc.ints.clear();
    doc.longs.clear();
    doc.root_idx = -1;
    doc.root_name_off = 0;
    doc.root_name_len = 0;
}

fn store_str(doc: NbtDoc&, s: const u8[:]) -> i64, i64 {
    let off = doc.strings.len;
    doc.strings.append(s);
    return off, s.len;
}

fn alloc_node(doc: NbtDoc&, n: NbtNode) -> i64 {
    let idx = doc.nodes.len;
    doc.nodes.push(n);
    return idx;
}

fn new_byte(doc: NbtDoc&, v: i8) -> i64 {
    return alloc_node(doc, NbtNode { tag: TAG_BYTE, i_val: v });
}

fn new_short(doc: NbtDoc&, v: i16) -> i64 {
    return alloc_node(doc, NbtNode { tag: TAG_SHORT, i_val: v });
}

fn new_int(doc: NbtDoc&, v: i32) -> i64 {
    return alloc_node(doc, NbtNode { tag: TAG_INT, i_val: v });
}

fn new_long(doc: NbtDoc&, v: i64) -> i64 {
    return alloc_node(doc, NbtNode { tag: TAG_LONG, i_val: v });
}

fn new_float(doc: NbtDoc&, v: f32) -> i64 {
    return alloc_node(doc, NbtNode { tag: TAG_FLOAT, f32_val: v });
}

fn new_double(doc: NbtDoc&, v: f64) -> i64 {
    return alloc_node(doc, NbtNode { tag: TAG_DOUBLE, f64_val: v });
}

fn new_byte_array(doc: NbtDoc&, vals: const i8[:]) -> i64 {
    let off = doc.bytes.len;
    for v in vals { doc.bytes.push(v); }
    return alloc_node(doc, NbtNode { tag: TAG_BYTE_ARRAY, data_off: off, data_len: vals.len });
}

fn new_string(doc: NbtDoc&, s: const u8[:]) -> i64 {
    let off, len = store_str(doc, s);
    return alloc_node(doc, NbtNode { tag: TAG_STRING, data_off: off, data_len: len });
}

fn new_list(doc: NbtDoc&, elem_tag: u8) -> i64 {
    return alloc_node(doc, NbtNode { tag: TAG_LIST, elem_tag: elem_tag });
}

fn new_compound(doc: NbtDoc&) -> i64 {
    return alloc_node(doc, NbtNode { tag: TAG_COMPOUND });
}

fn new_int_array(doc: NbtDoc&, vals: const i32[:]) -> i64 {
    let off = doc.ints.len;
    for v in vals { doc.ints.push(v); }
    return alloc_node(doc, NbtNode { tag: TAG_INT_ARRAY, data_off: off, data_len: vals.len });
}

fn new_long_array(doc: NbtDoc&, vals: const i64[:]) -> i64 {
    let off = doc.longs.len;
    for v in vals { doc.longs.push(v); }
    return alloc_node(doc, NbtNode { tag: TAG_LONG_ARRAY, data_off: off, data_len: vals.len });
}

fn node_name(doc: NbtDoc&, idx: i64) -> const u8[:] {
    let n = doc.nodes[idx];
    return doc.strings[n.name_off..n.name_off + n.name_len];
}

fn node_string(doc: NbtDoc&, idx: i64) -> const u8[:] {
    let n = doc.nodes[idx];
    return doc.strings[n.data_off..n.data_off + n.data_len];
}

fn node_byte_array(doc: NbtDoc&, idx: i64) -> const i8[:] {
    let n = doc.nodes[idx];
    return doc.bytes[n.data_off..n.data_off + n.data_len];
}

fn node_int_array(doc: NbtDoc&, idx: i64) -> const i32[:] {
    let n = doc.nodes[idx];
    return doc.ints[n.data_off..n.data_off + n.data_len];
}

fn node_long_array(doc: NbtDoc&, idx: i64) -> const i64[:] {
    let n = doc.nodes[idx];
    return doc.longs[n.data_off..n.data_off + n.data_len];
}

fn attach_child_raw(doc: NbtDoc&, parent_idx: i64, child_idx: i64) {
    doc.nodes[child_idx].next_sibling = -1;
    if doc.nodes[parent_idx].first_child < 0 {
        doc.nodes[parent_idx].first_child = child_idx;
        doc.nodes[parent_idx].last_child = child_idx;
    } else {
        let prev = doc.nodes[parent_idx].last_child;
        doc.nodes[prev].next_sibling = child_idx;
        doc.nodes[parent_idx].last_child = child_idx;
    }
    doc.nodes[parent_idx].child_count++;
}

fn compound_put_named_slice(doc: NbtDoc&, comp_idx: i64, name_off: i64, name_len: i64, child_idx: i64) {
    doc.nodes[child_idx].name_off = name_off;
    doc.nodes[child_idx].name_len = name_len;
    attach_child_raw(doc, comp_idx, child_idx);
}

fn compound_put(doc: NbtDoc&, comp_idx: i64, key: const u8[:], child_idx: i64) {
    let off, len = store_str(doc, key);
    compound_put_named_slice(doc, comp_idx, off, len, child_idx);
}

// Java 1.21.5+/26.3 heterogeneous list wrapper predicate: compound with single empty key "".
fn is_hetero_wrapper(doc: NbtDoc&, idx: i64) -> bool {
    if doc.nodes[idx].tag != TAG_COMPOUND || doc.nodes[idx].child_count != 1 { return false; }
    let c = doc.nodes[idx].first_child;
    return c >= 0 && doc.nodes[c].name_len == 0;
}

fn wrap_hetero_elem(doc: NbtDoc&, elem_idx: i64) -> i64 {
    if doc.nodes[elem_idx].tag == TAG_COMPOUND && !is_hetero_wrapper(doc, elem_idx) {
        return elem_idx;
    }
    let w = new_compound(doc);
    compound_put_named_slice(doc, w, 0, 0, elem_idx);
    return w;
}

fn convert_list_to_hetero(doc: NbtDoc&, list_idx: i64) {
    var cur = doc.nodes[list_idx].first_child;
    doc.nodes[list_idx].first_child = -1;
    doc.nodes[list_idx].last_child = -1;
    doc.nodes[list_idx].child_count = 0;
    doc.nodes[list_idx].elem_tag = TAG_COMPOUND;
    while cur >= 0 {
        let nxt = doc.nodes[cur].next_sibling;
        doc.nodes[cur].next_sibling = -1;
        attach_child_raw(doc, list_idx, wrap_hetero_elem(doc, cur));
        cur = nxt;
    }
}

fn list_push(doc: NbtDoc&, list_idx: i64, child_idx: i64) {
    let ctag = doc.nodes[child_idx].tag;
    let etag = doc.nodes[list_idx].elem_tag;
    if doc.nodes[list_idx].child_count == 0 {
        doc.nodes[list_idx].elem_tag = ctag;
        attach_child_raw(doc, list_idx, child_idx);
        return;
    }
    if etag == ctag {
        if etag == TAG_COMPOUND {
            var has_wrap = false;
            var cur = doc.nodes[list_idx].first_child;
            while cur >= 0 {
                if is_hetero_wrapper(doc, cur) { has_wrap = true; break; }
                cur = doc.nodes[cur].next_sibling;
            }
            if has_wrap && is_hetero_wrapper(doc, child_idx) {
                attach_child_raw(doc, list_idx, wrap_hetero_elem(doc, child_idx));
                return;
            }
        }
        attach_child_raw(doc, list_idx, child_idx);
        return;
    }
    if etag != TAG_COMPOUND { convert_list_to_hetero(doc, list_idx); }
    attach_child_raw(doc, list_idx, wrap_hetero_elem(doc, child_idx));
}

fn find_child(doc: NbtDoc&, comp_idx: i64, key: const u8[:]) -> i64 {
    if comp_idx < 0 || doc.nodes[comp_idx].tag != TAG_COMPOUND { return -1; }
    var cur = doc.nodes[comp_idx].first_child;
    while cur >= 0 {
        if node_name(doc, cur) == key { return cur; }
        cur = doc.nodes[cur].next_sibling;
    }
    return -1;
}

fn list_elem_at(doc: NbtDoc&, list_idx: i64, index: i64) -> i64 {
    if list_idx < 0 || index < 0 || doc.nodes[list_idx].tag != TAG_LIST { return -1; }
    var cur = doc.nodes[list_idx].first_child;
    var i: i64 = 0;
    while cur >= 0 {
        if i == index { return cur; }
        cur = doc.nodes[cur].next_sibling;
        i++;
    }
    return -1;
}

recursive fn nodes_equal_rec(a: NbtDoc&, idx_a: i64, b: NbtDoc&, idx_b: i64, depth: i32) -> bool {
    if depth > MAX_NESTING_DEPTH { return false; }
    if idx_a < 0 || idx_b < 0 { return idx_a == idx_b; }
    let na = a.nodes[idx_a];
    let nb = b.nodes[idx_b];
    if na.tag != nb.tag { return false; }
    if na.tag == TAG_BYTE || na.tag == TAG_SHORT || na.tag == TAG_INT || na.tag == TAG_LONG {
        return na.i_val == nb.i_val;
    }
    if na.tag == TAG_FLOAT { return na.f32_val == nb.f32_val; }
    if na.tag == TAG_DOUBLE { return na.f64_val == nb.f64_val; }
    if na.tag == TAG_STRING { return node_string(a, idx_a) == node_string(b, idx_b); }
    if na.tag == TAG_BYTE_ARRAY {
        if na.data_len != nb.data_len { return false; }
        for i in na.data_len {
            if a.bytes[na.data_off + i] != b.bytes[nb.data_off + i] { return false; }
        }
        return true;
    }
    if na.tag == TAG_INT_ARRAY {
        if na.data_len != nb.data_len { return false; }
        for i in na.data_len {
            if a.ints[na.data_off + i] != b.ints[nb.data_off + i] { return false; }
        }
        return true;
    }
    if na.tag == TAG_LONG_ARRAY {
        if na.data_len != nb.data_len { return false; }
        for i in na.data_len {
            if a.longs[na.data_off + i] != b.longs[nb.data_off + i] { return false; }
        }
        return true;
    }
    if na.tag == TAG_LIST {
        if na.child_count != nb.child_count { return false; }
        if na.child_count > 0 && na.elem_tag != nb.elem_tag { return false; }
        var ca = na.first_child;
        var cb = nb.first_child;
        while ca >= 0 && cb >= 0 {
            if !nodes_equal_rec(a, ca, b, cb, depth + 1) { return false; }
            ca = a.nodes[ca].next_sibling;
            cb = b.nodes[cb].next_sibling;
        }
        return ca < 0 && cb < 0;
    }
    if na.tag == TAG_COMPOUND {
        if na.child_count != nb.child_count { return false; }
        var ca = na.first_child;
        while ca >= 0 {
            let cb = find_child(b, idx_b, node_name(a, ca));
            if cb < 0 || !nodes_equal_rec(a, ca, b, cb, depth + 1) { return false; }
            ca = a.nodes[ca].next_sibling;
        }
        return true;
    }
    return true;
}

fn nodes_equal(a: NbtDoc&, idx_a: i64, b: NbtDoc&, idx_b: i64) -> bool {
    return nodes_equal_rec(a, idx_a, b, idx_b, 0);
}

// --- Format-aware Binary NBT Encoder & Decoder ---

fn write_fmt_str(out: u8[>..]&, s: const u8[:], fmt: u8) {
    if fmt == FORMAT_BEDROCK_NETWORK {
        codec::write_u32(out, s.len as u32);
    } else if fmt == FORMAT_BEDROCK_DISK {
        binary::write_u16le(out, s.len as u16);
    } else {
        binary::write_u16be(out, s.len as u16);
    }
    out.append(s);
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
        write_fmt_i32(out, n.data_len as i32, fmt);
        for i in n.data_len { out.push(doc.bytes[n.data_off + i] as! u8); }
        return true;
    }
    if n.tag == TAG_STRING {
        if n.data_len > MAX_STRING_LEN { return false; }
        write_fmt_str(out, doc.strings[n.data_off..n.data_off + n.data_len], fmt);
        return true;
    }
    if n.tag == TAG_LIST {
        let etag = if n.child_count == 0 { TAG_END } else { n.elem_tag };
        out.push(etag);
        write_fmt_i32(out, n.child_count as i32, fmt);
        var cur = n.first_child;
        while cur >= 0 {
            let next_depth = if etag == TAG_COMPOUND || etag == TAG_LIST { depth + 1 } else { depth };
            if !encode_payload(doc, cur, fmt, next_depth, out) { return false; }
            cur = doc.nodes[cur].next_sibling;
        }
        return true;
    }
    if n.tag == TAG_COMPOUND {
        var cur = n.first_child;
        while cur >= 0 {
            let cn = doc.nodes[cur];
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
        write_fmt_i32(out, n.data_len as i32, fmt);
        for i in n.data_len { write_fmt_i32(out, doc.ints[n.data_off + i], fmt); }
        return true;
    }
    if n.tag == TAG_LONG_ARRAY {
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
    out.push(rtag);
    if fmt != FORMAT_JAVA_NETWORK {
        write_fmt_str(out, root_name, fmt);
    }
    return encode_payload(doc, root_idx, fmt, 1, out);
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
    if slen < 0 || slen > MAX_STRING_LEN || pos + slen > data.len { return data[..0], false; }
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

recursive fn decode_payload(
    data:    const u8[:],
    pos:     i64&,
    tag:     u8,
    fmt:     u8,
    depth:   i32,
    doc:     NbtDoc&,
    err_out: u8[>..]&,
) -> i64, bool {
    if depth > MAX_NESTING_DEPTH {
        format(err_out, "NBT nesting depth limit exceeded (> ", MAX_NESTING_DEPTH, ")");
        return -1, false;
    }
    if doc.nodes.len >= MAX_NODES {
        err_out.append("NBT node limit exceeded");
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
        let lidx = new_list(doc, etag);
        for _ in llen {
            let child_depth = if etag == TAG_COMPOUND || etag == TAG_LIST { depth + 1 } else { depth };
            let cidx, cok = decode_payload(data, pos, etag, fmt, child_depth, doc, err_out);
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
            let noff, nlen = store_str(doc, cname);
            let child_depth = if ctag == TAG_COMPOUND || ctag == TAG_LIST { depth + 1 } else { depth };
            let cidx, cok = decode_payload(data, pos, ctag, fmt, child_depth, doc, err_out);
            if !cok { return -1, false; }
            compound_put_named_slice(doc, comp, noff, nlen, cidx);
        }
        return comp, true;
    }
    if tag == TAG_INT_ARRAY {
        let alen, ok = read_fmt_i32(data, pos, fmt);
        let min_elem: i64 = if fmt == FORMAT_BEDROCK_NETWORK { 1 } else { 4 };
        if !ok || alen < 0 || alen > MAX_ARRAY_LEN || alen > (data.len - pos) / min_elem {
            err_out.append("invalid or truncated TAG_Int_Array length");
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
        let min_elem: i64 = if fmt == FORMAT_BEDROCK_NETWORK { 1 } else { 8 };
        if !ok || alen < 0 || alen > MAX_ARRAY_LEN || alen > (data.len - pos) / min_elem {
            err_out.append("invalid or truncated TAG_Long_Array length");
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

fn decode_doc(data: const u8[:], fmt: u8, doc: NbtDoc&, err_out: u8[>..]&) -> i64, i64, bool {
    clear_doc(doc);
    err_out.clear();
    if data.len == 0 {
        err_out.append("empty NBT buffer");
        return -1, 0, false;
    }
    var pos: i64 = 0;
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
        let off, len = store_str(doc, rname);
        doc.root_name_off = off;
        doc.root_name_len = len;
    }
    let root_idx, ok = decode_payload(data, pos, rtag, fmt, 1, doc, err_out);
    if !ok { return -1, 0, false; }
    doc.root_idx = root_idx;
    return root_idx, pos, true;
}

// --- SNBT Serializer & Parser (Java 26.3: typed suffixes, arrays, escaping, heterogeneous lists) ---

fn is_unquoted_snbt_char(c: u8) -> bool {
    return (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c == '_' || c == '-' || c == '.' || c == '+';
}

fn is_simple_snbt_key(s: const u8[:]) -> bool {
    if s.len == 0 { return false; }
    for c in s {
        if !is_unquoted_snbt_char(c) { return false; }
    }
    return true;
}

fn write_snbt_quoted(out: u8[>..]&, s: const u8[:]) {
    out.push('"');
    for c in s {
        if c == '"' {
            out.append("\\\"");
        } else if c == '\\' {
            out.append("\\\\");
        } else if c == '\n' {
            out.append("\\n");
        } else if c == '\r' {
            out.append("\\r");
        } else if c == '\t' {
            out.append("\\t");
        } else {
            out.push(c);
        }
    }
    out.push('"');
}

fn write_snbt_key(out: u8[>..]&, key: const u8[:]) {
    if is_simple_snbt_key(key) {
        out.append(key);
    } else {
        write_snbt_quoted(out, key);
    }
}

fn list_has_hetero_wrappers(doc: NbtDoc&, list_idx: i64) -> bool {
    if doc.nodes[list_idx].elem_tag != TAG_COMPOUND { return false; }
    var cur = doc.nodes[list_idx].first_child;
    while cur >= 0 {
        if is_hetero_wrapper(doc, cur) { return true; }
        cur = doc.nodes[cur].next_sibling;
    }
    return false;
}

recursive fn to_snbt_rec(doc: NbtDoc&, idx: i64, depth: i32, out: u8[>..]&) -> bool {
    if depth > MAX_NESTING_DEPTH || idx < 0 || idx >= doc.nodes.len { return false; }
    let n = doc.nodes[idx];
    if n.tag == TAG_BYTE { format(out, n.i_val, "b"); return true; }
    if n.tag == TAG_SHORT { format(out, n.i_val, "s"); return true; }
    if n.tag == TAG_INT { format(out, n.i_val); return true; }
    if n.tag == TAG_LONG { format(out, n.i_val, "L"); return true; }
    if n.tag == TAG_FLOAT { format(out, n.f32_val, "f"); return true; }
    if n.tag == TAG_DOUBLE { format(out, n.f64_val, "d"); return true; }
    if n.tag == TAG_STRING {
        write_snbt_quoted(out, doc.strings[n.data_off..n.data_off + n.data_len]);
        return true;
    }
    if n.tag == TAG_BYTE_ARRAY {
        out.append("[B;");
        for i in n.data_len {
            if i > 0 { out.push(','); }
            format(out, doc.bytes[n.data_off + i], "b");
        }
        out.push(']');
        return true;
    }
    if n.tag == TAG_INT_ARRAY {
        out.append("[I;");
        for i in n.data_len {
            if i > 0 { out.push(','); }
            format(out, doc.ints[n.data_off + i]);
        }
        out.push(']');
        return true;
    }
    if n.tag == TAG_LONG_ARRAY {
        out.append("[L;");
        for i in n.data_len {
            if i > 0 { out.push(','); }
            format(out, doc.longs[n.data_off + i], "L");
        }
        out.push(']');
        return true;
    }
    if n.tag == TAG_LIST {
        let unwrap = list_has_hetero_wrappers(doc, idx);
        out.push('[');
        var cur = n.first_child;
        var first = true;
        while cur >= 0 {
            if !first { out.push(','); }
            first = false;
            let target = if unwrap && is_hetero_wrapper(doc, cur) { doc.nodes[cur].first_child } else { cur };
            if !to_snbt_rec(doc, target, depth + 1, out) { return false; }
            cur = doc.nodes[cur].next_sibling;
        }
        out.push(']');
        return true;
    }
    if n.tag == TAG_COMPOUND {
        out.push('{');
        var cur = n.first_child;
        var first = true;
        while cur >= 0 {
            if !first { out.push(','); }
            first = false;
            write_snbt_key(out, node_name(doc, cur));
            out.push(':');
            if !to_snbt_rec(doc, cur, depth + 1, out) { return false; }
            cur = doc.nodes[cur].next_sibling;
        }
        out.push('}');
        return true;
    }
    return false;
}

fn to_snbt(doc: NbtDoc&, idx: i64, out: u8[>..]&) -> bool {
    return to_snbt_rec(doc, idx, 1, out);
}

fn skip_snbt_ws(text: const u8[:], pos: i64&) {
    while pos < text.len && (text[pos] == ' ' || text[pos] == '\t' || text[pos] == '\r' || text[pos] == '\n') {
        pos++;
    }
}

fn parse_snbt_quoted_into_doc(
    text:    const u8[:],
    pos:     i64&,
    doc:     NbtDoc&,
    err_out: u8[>..]&,
) -> i64, i64, bool {
    if pos >= text.len || (text[pos] != '"' && text[pos] != '\'') {
        err_out.append("expected quoted string");
        return 0, 0, false;
    }
    let quote = text[pos];
    pos++;
    let start_off = doc.strings.len;
    while pos < text.len {
        let c = text[pos];
        pos++;
        if c == quote {
            return start_off, doc.strings.len - start_off, true;
        }
        if c == '\\' {
            if pos >= text.len {
                err_out.append("unterminated escape sequence in SNBT string");
                return 0, 0, false;
            }
            let esc = text[pos];
            pos++;
            if esc == '"' || esc == '\'' || esc == '\\' {
                doc.strings.push(esc);
            } else if esc == 'n' {
                doc.strings.push('\n');
            } else if esc == 'r' {
                doc.strings.push('\r');
            } else if esc == 't' {
                doc.strings.push('\t');
            } else if esc == 'b' {
                doc.strings.push(8);
            } else if esc == 'f' {
                doc.strings.push(12);
            } else {
                err_out.append("invalid escape sequence in SNBT string");
                return 0, 0, false;
            }
        } else {
            doc.strings.push(c);
        }
    }
    err_out.append("unterminated SNBT string literal");
    return 0, 0, false;
}

fn parse_i64_exact(s: const u8[:]) -> i64, bool {
    if s.len == 0 { return 0, false; }
    var i: i64 = 0;
    var neg = false;
    if s[0] == '-' {
        neg = true;
        i = 1;
    } else if s[0] == '+' {
        i = 1;
    }
    if i >= s.len { return 0, false; }
    var acc: u64 = 0;
    let limit: u64 = if neg { 9223372036854775808 } else { 9223372036854775807 };
    while i < s.len {
        let c = s[i];
        if c < '0' || c > '9' { return 0, false; }
        let d: u64 = c - '0';
        if acc > (limit - d) / 10 { return 0, false; }
        acc = acc * 10 + d;
        i++;
    }
    if neg {
        if acc == 9223372036854775808 {
            return -9223372036854775807 - 1, true;
        }
        return -(acc as i64), true;
    }
    return acc as i64, true;
}

fn parse_f64_exact(s: const u8[:]) -> f64, bool {
    if s.len == 0 || s.len > 64 { return 0.0, false; }
    var buf: u8[..64] = "";
    for c in s { buf.push(c); }
    let v, ok = parse_flt(buf);
    if !ok || !is_finite(v) { return 0.0, false; }
    return v, true;
}

fn has_float_syntax(s: const u8[:]) -> bool {
    for c in s {
        if c == '.' || c == 'e' || c == 'E' { return true; }
    }
    return false;
}

fn parse_snbt_unquoted_token(tok: const u8[:], doc: NbtDoc&, err_out: u8[>..]&) -> i64, bool {
    if tok == "true" { return new_byte(doc, 1), true; }
    if tok == "false" { return new_byte(doc, 0), true; }
    if tok.len == 0 {
        err_out.append("empty SNBT token");
        return -1, false;
    }
    let last = tok[tok.len - 1];
    let head = tok[..tok.len - 1];
    if (last == 'b' || last == 'B') && head.len > 0 {
        let v, ok = parse_i64_exact(head);
        if ok {
            if v < -128 || v > 127 {
                err_out.append("SNBT byte literal out of range (-128..127)");
                return -1, false;
            }
            return new_byte(doc, v as i8), true;
        }
    }
    if (last == 's' || last == 'S') && head.len > 0 {
        let v, ok = parse_i64_exact(head);
        if ok {
            if v < -32768 || v > 32767 {
                err_out.append("SNBT short literal out of range (-32768..32767)");
                return -1, false;
            }
            return new_short(doc, v as i16), true;
        }
    }
    if (last == 'i' || last == 'I') && head.len > 0 {
        let v, ok = parse_i64_exact(head);
        if ok {
            if v < -2147483648 || v > 2147483647 {
                err_out.append("SNBT int literal out of range");
                return -1, false;
            }
            return new_int(doc, v as i32), true;
        }
    }
    if (last == 'l' || last == 'L') && head.len > 0 {
        let v, ok = parse_i64_exact(head);
        if ok { return new_long(doc, v), true; }
    }
    if (last == 'f' || last == 'F') && head.len > 0 {
        let v, ok = parse_f64_exact(head);
        if ok { return new_float(doc, v as f32), true; }
    }
    if (last == 'd' || last == 'D') && head.len > 0 {
        let v, ok = parse_f64_exact(head);
        if ok { return new_double(doc, v), true; }
    }
    if has_float_syntax(tok) {
        let fv, fok = parse_f64_exact(tok);
        if fok { return new_double(doc, fv), true; }
    } else {
        let iv, iok = parse_i64_exact(tok);
        if iok {
            if iv < -2147483648 || iv > 2147483647 {
                err_out.append("SNBT unsuffixed integer out of i32 range");
                return -1, false;
            }
            return new_int(doc, iv as i32), true;
        }
    }
    return new_string(doc, tok), true;
}

recursive fn parse_snbt_value(
    text:    const u8[:],
    pos:     i64&,
    depth:   i32,
    doc:     NbtDoc&,
    err_out: u8[>..]&,
) -> i64, bool {
    if depth > MAX_NESTING_DEPTH {
        format(err_out, "SNBT nesting depth limit exceeded (> ", MAX_NESTING_DEPTH, ")");
        return -1, false;
    }
    skip_snbt_ws(text, pos);
    if pos >= text.len {
        err_out.append("unexpected end of SNBT input");
        return -1, false;
    }
    let c = text[pos];
    if c == '{' {
        pos++;
        let comp = new_compound(doc);
        skip_snbt_ws(text, pos);
        if pos < text.len && text[pos] == '}' {
            pos++;
            return comp, true;
        }
        while true {
            skip_snbt_ws(text, pos);
            if pos >= text.len {
                err_out.append("unterminated SNBT compound");
                return -1, false;
            }
            var koff: i64 = 0;
            var klen: i64 = 0;
            if text[pos] == '"' || text[pos] == '\'' {
                let o, l, ok = parse_snbt_quoted_into_doc(text, pos, doc, err_out);
                if !ok { return -1, false; }
                koff = o;
                klen = l;
            } else {
                let ks = pos;
                while pos < text.len && is_unquoted_snbt_char(text[pos]) { pos++; }
                if pos == ks {
                    err_out.append("expected key in SNBT compound");
                    return -1, false;
                }
                let o, l = store_str(doc, text[ks..pos]);
                koff = o;
                klen = l;
            }
            skip_snbt_ws(text, pos);
            if pos >= text.len || text[pos] != ':' {
                err_out.append("expected ':' after key in SNBT compound");
                return -1, false;
            }
            pos++;
            let vidx, vok = parse_snbt_value(text, pos, depth + 1, doc, err_out);
            if !vok { return -1, false; }
            compound_put_named_slice(doc, comp, koff, klen, vidx);
            skip_snbt_ws(text, pos);
            if pos >= text.len {
                err_out.append("unterminated SNBT compound");
                return -1, false;
            }
            if text[pos] == '}' {
                pos++;
                return comp, true;
            }
            if text[pos] != ',' {
                err_out.append("expected ',' or '}' in SNBT compound");
                return -1, false;
            }
            pos++;
            skip_snbt_ws(text, pos);
            if pos < text.len && text[pos] == '}' {
                pos++;
                return comp, true;
            }
        }
    }
    if c == '[' {
        pos++;
        skip_snbt_ws(text, pos);
        if pos + 1 < text.len && text[pos + 1] == ';' && (text[pos] == 'B' || text[pos] == 'I' || text[pos] == 'L') {
            let kind = text[pos];
            pos += 2;
            skip_snbt_ws(text, pos);
            let start_b = doc.bytes.len;
            let start_i = doc.ints.len;
            let start_l = doc.longs.len;
            if pos < text.len && text[pos] == ']' {
                pos++;
                if kind == 'B' { return alloc_node(doc, NbtNode { tag: TAG_BYTE_ARRAY, data_off: start_b, data_len: 0 }), true; }
                if kind == 'I' { return alloc_node(doc, NbtNode { tag: TAG_INT_ARRAY, data_off: start_i, data_len: 0 }), true; }
                return alloc_node(doc, NbtNode { tag: TAG_LONG_ARRAY, data_off: start_l, data_len: 0 }), true;
            }
            while true {
                skip_snbt_ws(text, pos);
                let ts = pos;
                while pos < text.len && is_unquoted_snbt_char(text[pos]) { pos++; }
                if pos == ts {
                    err_out.append("expected numeric element in SNBT typed array");
                    return -1, false;
                }
                let eidx, eok = parse_snbt_unquoted_token(text[ts..pos], doc, err_out);
                if !eok { return -1, false; }
                let en = doc.nodes[eidx];
                if kind == 'B' {
                    if en.tag != TAG_BYTE { err_out.append("expected byte element in [B;...]"); return -1, false; }
                    doc.bytes.push(en.i_val as i8);
                } else if kind == 'I' {
                    if en.tag != TAG_INT { err_out.append("expected int element in [I;...]"); return -1, false; }
                    doc.ints.push(en.i_val as i32);
                } else {
                    if en.tag != TAG_LONG && en.tag != TAG_INT { err_out.append("expected long element in [L;...]"); return -1, false; }
                    doc.longs.push(en.i_val);
                }
                skip_snbt_ws(text, pos);
                if pos >= text.len {
                    err_out.append("unterminated SNBT typed array");
                    return -1, false;
                }
                if text[pos] == ']' {
                    pos++;
                    break;
                }
                if text[pos] != ',' {
                    err_out.append("expected ',' or ']' in SNBT typed array");
                    return -1, false;
                }
                pos++;
            }
            if kind == 'B' {
                return alloc_node(doc, NbtNode { tag: TAG_BYTE_ARRAY, data_off: start_b, data_len: doc.bytes.len - start_b }), true;
            }
            if kind == 'I' {
                return alloc_node(doc, NbtNode { tag: TAG_INT_ARRAY, data_off: start_i, data_len: doc.ints.len - start_i }), true;
            }
            return alloc_node(doc, NbtNode { tag: TAG_LONG_ARRAY, data_off: start_l, data_len: doc.longs.len - start_l }), true;
        }
        let lidx = new_list(doc, TAG_END);
        if pos < text.len && text[pos] == ']' {
            pos++;
            return lidx, true;
        }
        while true {
            let eidx, eok = parse_snbt_value(text, pos, depth + 1, doc, err_out);
            if !eok { return -1, false; }
            list_push(doc, lidx, eidx);
            skip_snbt_ws(text, pos);
            if pos >= text.len {
                err_out.append("unterminated SNBT list");
                return -1, false;
            }
            if text[pos] == ']' {
                pos++;
                return lidx, true;
            }
            if text[pos] != ',' {
                err_out.append("expected ',' or ']' in SNBT list");
                return -1, false;
            }
            pos++;
            skip_snbt_ws(text, pos);
            if pos < text.len && text[pos] == ']' {
                pos++;
                return lidx, true;
            }
        }
    }
    if c == '"' || c == '\'' {
        let soff, slen, ok = parse_snbt_quoted_into_doc(text, pos, doc, err_out);
        if !ok { return -1, false; }
        return alloc_node(doc, NbtNode { tag: TAG_STRING, data_off: soff, data_len: slen }), true;
    }
    let ts = pos;
    while pos < text.len && is_unquoted_snbt_char(text[pos]) { pos++; }
    if pos == ts {
        err_out.append("unexpected character in SNBT input");
        return -1, false;
    }
    return parse_snbt_unquoted_token(text[ts..pos], doc, err_out);
}

fn parse_snbt(text: const u8[:], doc: NbtDoc&, err_out: u8[>..]&) -> i64, bool {
    clear_doc(doc);
    err_out.clear();
    var pos: i64 = 0;
    let ridx, ok = parse_snbt_value(text, pos, 1, doc, err_out);
    if !ok { return -1, false; }
    skip_snbt_ws(text, pos);
    if pos != text.len {
        err_out.append("trailing characters after SNBT root value");
        return -1, false;
    }
    doc.root_idx = ridx;
    return ridx, true;
}

// --- Canonical Java 26.3 (DataVersion 5023) Entity & BlockEntity NBT Schema Codecs ---

fn encode_entity_nbt(e: persistence_upgrade::EntityPersistData&, fmt: u8, out: u8[>..]&) -> bool {
    var doc = NbtDoc {};
    let root = new_compound(doc);

    compound_put(doc, root, "id", new_string(doc, e.id));
    compound_put(doc, root, "UUID", new_int_array(doc, e.uuid));

    let pos_list = new_list(doc, TAG_DOUBLE);
    for i in 3 { list_push(doc, pos_list, new_double(doc, e.pos[i])); }
    compound_put(doc, root, "Pos", pos_list);

    let mot_list = new_list(doc, TAG_DOUBLE);
    for i in 3 { list_push(doc, mot_list, new_double(doc, e.motion[i])); }
    compound_put(doc, root, "Motion", mot_list);

    let rot_list = new_list(doc, TAG_FLOAT);
    for i in 2 { list_push(doc, rot_list, new_float(doc, e.rotation[i])); }
    compound_put(doc, root, "Rotation", rot_list);

    compound_put(doc, root, "Health", new_float(doc, e.health));
    compound_put(doc, root, "Air", new_short(doc, e.air));
    compound_put(doc, root, "Fire", new_short(doc, e.fire));
    compound_put(doc, root, "OnGround", new_byte(doc, if e.on_ground { 1 } else { 0 }));
    compound_put(doc, root, "Invulnerable", new_byte(doc, if e.invulnerable { 1 } else { 0 }));
    compound_put(doc, root, "PortalCooldown", new_int(doc, e.portal_cooldown));
    let dv = if e.data_version > 0 { e.data_version } else { persistence_upgrade::DATA_VERSION_26_3 };
    compound_put(doc, root, "DataVersion", new_int(doc, dv));

    return encode_doc(doc, root, "", fmt, out);
}

fn decode_entity_nbt(
    data:    const u8[:],
    fmt:     u8,
    out_e:   persistence_upgrade::EntityPersistData&,
    err_out: u8[>..]&,
) -> bool {
    var doc = NbtDoc {};
    let root, _, ok = decode_doc(data, fmt, doc, err_out);
    if !ok { return false; }
    if doc.nodes[root].tag != TAG_COMPOUND {
        err_out.append("entity NBT root must be TAG_Compound");
        return false;
    }

    out_e = persistence_upgrade::EntityPersistData {};

    let id_idx = find_child(doc, root, "id");
    if id_idx < 0 || doc.nodes[id_idx].tag != TAG_STRING {
        err_out.append("entity NBT missing TAG_String 'id'");
        return false;
    }
    persistence_upgrade::copy_to_64(out_e.id, node_string(doc, id_idx));

    let uuid_idx = find_child(doc, root, "UUID");
    if uuid_idx >= 0 && doc.nodes[uuid_idx].tag == TAG_INT_ARRAY && doc.nodes[uuid_idx].data_len == 4 {
        let uarr = node_int_array(doc, uuid_idx);
        for i in 4 { out_e.uuid[i] = uarr[i]; }
    } else {
        let most_idx = find_child(doc, root, "UUIDMost");
        let least_idx = find_child(doc, root, "UUIDLeast");
        if most_idx >= 0 && least_idx >= 0
            && doc.nodes[most_idx].tag == TAG_LONG
            && doc.nodes[least_idx].tag == TAG_LONG
        {
            out_e.uuid = persistence_upgrade::upgrade_legacy_uuid_most_least(
                doc.nodes[most_idx].i_val,
                doc.nodes[least_idx].i_val,
            );
            out_e.upgraded_from_legacy_uuid = true;
        }
    }

    let pos_idx = find_child(doc, root, "Pos");
    if pos_idx >= 0 && doc.nodes[pos_idx].tag == TAG_LIST && doc.nodes[pos_idx].child_count == 3 {
        for i in 3 {
            let e = list_elem_at(doc, pos_idx, i);
            if e >= 0 && doc.nodes[e].tag == TAG_DOUBLE { out_e.pos[i] = doc.nodes[e].f64_val; }
        }
    }

    let mot_idx = find_child(doc, root, "Motion");
    if mot_idx >= 0 && doc.nodes[mot_idx].tag == TAG_LIST && doc.nodes[mot_idx].child_count == 3 {
        for i in 3 {
            let e = list_elem_at(doc, mot_idx, i);
            if e >= 0 && doc.nodes[e].tag == TAG_DOUBLE { out_e.motion[i] = doc.nodes[e].f64_val; }
        }
    }

    let rot_idx = find_child(doc, root, "Rotation");
    if rot_idx >= 0 && doc.nodes[rot_idx].tag == TAG_LIST && doc.nodes[rot_idx].child_count == 2 {
        for i in 2 {
            let e = list_elem_at(doc, rot_idx, i);
            if e >= 0 && doc.nodes[e].tag == TAG_FLOAT { out_e.rotation[i] = doc.nodes[e].f32_val; }
        }
    }

    let hp_idx = find_child(doc, root, "Health");
    if hp_idx >= 0 && doc.nodes[hp_idx].tag == TAG_FLOAT {
        out_e.health = doc.nodes[hp_idx].f32_val;
    }

    let air_idx = find_child(doc, root, "Air");
    if air_idx >= 0 && doc.nodes[air_idx].tag == TAG_SHORT {
        out_e.air = doc.nodes[air_idx].i_val as i16;
    }

    let fire_idx = find_child(doc, root, "Fire");
    if fire_idx >= 0 && doc.nodes[fire_idx].tag == TAG_SHORT {
        out_e.fire = doc.nodes[fire_idx].i_val as i16;
    }

    let og_idx = find_child(doc, root, "OnGround");
    if og_idx >= 0 && doc.nodes[og_idx].tag == TAG_BYTE {
        out_e.on_ground = doc.nodes[og_idx].i_val != 0;
    }

    let inv_idx = find_child(doc, root, "Invulnerable");
    if inv_idx >= 0 && doc.nodes[inv_idx].tag == TAG_BYTE {
        out_e.invulnerable = doc.nodes[inv_idx].i_val != 0;
    }

    let pc_idx = find_child(doc, root, "PortalCooldown");
    if pc_idx >= 0 && doc.nodes[pc_idx].tag == TAG_INT {
        out_e.portal_cooldown = doc.nodes[pc_idx].i_val as i32;
    }

    let dv_idx = find_child(doc, root, "DataVersion");
    if dv_idx >= 0 && doc.nodes[dv_idx].tag == TAG_INT {
        out_e.data_version = doc.nodes[dv_idx].i_val as i32;
    } else {
        out_e.data_version = persistence_upgrade::DATA_VERSION_26_3;
    }

    return persistence_upgrade::validate_entity_persist(out_e, err_out);
}

recursive fn clone_subtree_into(src: NbtDoc&, sidx: i64, dst: NbtDoc&, depth: i32) -> i64 {
    if depth > MAX_NESTING_DEPTH || sidx < 0 { return -1; }
    let sn = src.nodes[sidx];
    if sn.tag == TAG_BYTE { return new_byte(dst, sn.i_val as i8); }
    if sn.tag == TAG_SHORT { return new_short(dst, sn.i_val as i16); }
    if sn.tag == TAG_INT { return new_int(dst, sn.i_val as i32); }
    if sn.tag == TAG_LONG { return new_long(dst, sn.i_val); }
    if sn.tag == TAG_FLOAT { return new_float(dst, sn.f32_val); }
    if sn.tag == TAG_DOUBLE { return new_double(dst, sn.f64_val); }
    if sn.tag == TAG_STRING { return new_string(dst, node_string(src, sidx)); }
    if sn.tag == TAG_BYTE_ARRAY { return new_byte_array(dst, node_byte_array(src, sidx)); }
    if sn.tag == TAG_INT_ARRAY { return new_int_array(dst, node_int_array(src, sidx)); }
    if sn.tag == TAG_LONG_ARRAY { return new_long_array(dst, node_long_array(src, sidx)); }
    if sn.tag == TAG_LIST {
        let dl = new_list(dst, sn.elem_tag);
        var cur = sn.first_child;
        while cur >= 0 {
            let dc = clone_subtree_into(src, cur, dst, depth + 1);
            if dc < 0 { return -1; }
            attach_child_raw(dst, dl, dc);
            cur = src.nodes[cur].next_sibling;
        }
        return dl;
    }
    if sn.tag == TAG_COMPOUND {
        let dc = new_compound(dst);
        var cur = sn.first_child;
        while cur >= 0 {
            let cc = clone_subtree_into(src, cur, dst, depth + 1);
            if cc < 0 { return -1; }
            compound_put(dst, dc, node_name(src, cur), cc);
            cur = src.nodes[cur].next_sibling;
        }
        return dc;
    }
    return -1;
}

// Reusable scratch buffers for block-entity SNBT component encode/decode (ICR-NET-02).
var g_nbt_cerr:     u8[>..] = [];
var g_nbt_snbt_buf: u8[>..] = [];

fn encode_block_entity_nbt(be: persistence_upgrade::BlockEntityPersistData&, fmt: u8, out: u8[>..]&) -> bool {
    var doc = NbtDoc {};
    let root = new_compound(doc);

    compound_put(doc, root, "id", new_string(doc, be.id));
    compound_put(doc, root, "x", new_int(doc, be.x));
    compound_put(doc, root, "y", new_int(doc, be.y));
    compound_put(doc, root, "z", new_int(doc, be.z));
    compound_put(doc, root, "keepPacked", new_byte(doc, if be.keep_packed { 1 } else { 0 }));

    if be.has_components && be.components_snbt.len > 0 {
        var cdoc = NbtDoc {};
        g_nbt_cerr.clear();
        let croot, cok = parse_snbt(be.components_snbt, cdoc, g_nbt_cerr);
        if !cok || cdoc.nodes[croot].tag != TAG_COMPOUND { return false; }
        let cloned = clone_subtree_into(cdoc, croot, doc, 1);
        if cloned < 0 { return false; }
        compound_put(doc, root, "components", cloned);
    }

    let dv = if be.data_version > 0 { be.data_version } else { persistence_upgrade::DATA_VERSION_26_3 };
    compound_put(doc, root, "DataVersion", new_int(doc, dv));
    return encode_doc(doc, root, "", fmt, out);
}

fn decode_block_entity_nbt(
    data:    const u8[:],
    fmt:     u8,
    out_be:  persistence_upgrade::BlockEntityPersistData&,
    err_out: u8[>..]&,
) -> bool {
    var doc = NbtDoc {};
    let root, _, ok = decode_doc(data, fmt, doc, err_out);
    if !ok { return false; }
    if doc.nodes[root].tag != TAG_COMPOUND {
        err_out.append("block entity NBT root must be TAG_Compound");
        return false;
    }

    out_be = persistence_upgrade::BlockEntityPersistData {};

    let id_idx = find_child(doc, root, "id");
    let x_idx = find_child(doc, root, "x");
    let y_idx = find_child(doc, root, "y");
    let z_idx = find_child(doc, root, "z");
    if id_idx < 0 || doc.nodes[id_idx].tag != TAG_STRING
        || x_idx < 0 || doc.nodes[x_idx].tag != TAG_INT
        || y_idx < 0 || doc.nodes[y_idx].tag != TAG_INT
        || z_idx < 0 || doc.nodes[z_idx].tag != TAG_INT
    {
        err_out.append("block entity NBT missing required id/x/y/z fields");
        return false;
    }

    persistence_upgrade::copy_to_64(out_be.id, node_string(doc, id_idx));
    out_be.x = doc.nodes[x_idx].i_val as i32;
    out_be.y = doc.nodes[y_idx].i_val as i32;
    out_be.z = doc.nodes[z_idx].i_val as i32;

    let kp_idx = find_child(doc, root, "keepPacked");
    if kp_idx >= 0 && doc.nodes[kp_idx].tag == TAG_BYTE {
        out_be.keep_packed = doc.nodes[kp_idx].i_val != 0;
    }

    let comp_idx = find_child(doc, root, "components");
    if comp_idx >= 0 && doc.nodes[comp_idx].tag == TAG_COMPOUND {
        g_nbt_snbt_buf.clear();
        if !to_snbt(doc, comp_idx, g_nbt_snbt_buf) {
            err_out.append("failed to serialize block entity components to SNBT");
            return false;
        }
        out_be.has_components = true;
        persistence_upgrade::copy_to_512(out_be.components_snbt, g_nbt_snbt_buf);
    }

    let dv_idx = find_child(doc, root, "DataVersion");
    if dv_idx >= 0 && doc.nodes[dv_idx].tag == TAG_INT {
        out_be.data_version = doc.nodes[dv_idx].i_val as i32;
    } else {
        out_be.data_version = persistence_upgrade::DATA_VERSION_26_3;
    }

    return persistence_upgrade::validate_block_entity_persist(out_be, err_out);
}
