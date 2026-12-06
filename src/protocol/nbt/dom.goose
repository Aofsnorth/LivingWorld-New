// Flat-arena NBT DOM (zero-GC, recursion-safe) and shared NBT format constants.
//
// Invariants:
// - All nodes and payloads live in flat growable arenas (`nodes`, `strings`, `bytes`, `ints`,
//   `longs`) indexed by `i64`; `-1` denotes null/absent links (`root_idx`, `first_child`, `next_sibling`).
// - Decoding bounds are enforced globally by `MAX_NESTING_DEPTH` (512), `MAX_STRING_LEN` (65535),
//   `MAX_ARRAY_LEN` (4194304), and `MAX_NODES` (1048576).
namespace nbt;

import std;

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
    if idx < 0 || idx >= doc.nodes.len { return doc.strings[..0]; }
    let n = doc.nodes[idx];
    if n.name_off < 0 || n.name_len < 0 || n.name_off > doc.strings.len || n.name_len > doc.strings.len - n.name_off {
        return doc.strings[..0];
    }
    return doc.strings[n.name_off..n.name_off + n.name_len];
}

fn node_string(doc: NbtDoc&, idx: i64) -> const u8[:] {
    if idx < 0 || idx >= doc.nodes.len { return doc.strings[..0]; }
    let n = doc.nodes[idx];
    if n.data_off < 0 || n.data_len < 0 || n.data_off > doc.strings.len || n.data_len > doc.strings.len - n.data_off {
        return doc.strings[..0];
    }
    return doc.strings[n.data_off..n.data_off + n.data_len];
}

fn node_byte_array(doc: NbtDoc&, idx: i64) -> const i8[:] {
    if idx < 0 || idx >= doc.nodes.len { return doc.bytes[..0]; }
    let n = doc.nodes[idx];
    if n.data_off < 0 || n.data_len < 0 || n.data_off > doc.bytes.len || n.data_len > doc.bytes.len - n.data_off {
        return doc.bytes[..0];
    }
    return doc.bytes[n.data_off..n.data_off + n.data_len];
}

fn node_int_array(doc: NbtDoc&, idx: i64) -> const i32[:] {
    if idx < 0 || idx >= doc.nodes.len { return doc.ints[..0]; }
    let n = doc.nodes[idx];
    if n.data_off < 0 || n.data_len < 0 || n.data_off > doc.ints.len || n.data_len > doc.ints.len - n.data_off {
        return doc.ints[..0];
    }
    return doc.ints[n.data_off..n.data_off + n.data_len];
}

fn node_long_array(doc: NbtDoc&, idx: i64) -> const i64[:] {
    if idx < 0 || idx >= doc.nodes.len { return doc.longs[..0]; }
    let n = doc.nodes[idx];
    if n.data_off < 0 || n.data_len < 0 || n.data_off > doc.longs.len || n.data_len > doc.longs.len - n.data_off {
        return doc.longs[..0];
    }
    return doc.longs[n.data_off..n.data_off + n.data_len];
}

fn attach_child_raw(doc: NbtDoc&, parent_idx: i64, child_idx: i64) {
    if parent_idx < 0 || parent_idx >= doc.nodes.len || child_idx < 0 || child_idx >= doc.nodes.len || parent_idx == child_idx {
        return;
    }
    doc.nodes[child_idx].next_sibling = -1;
    if doc.nodes[parent_idx].first_child < 0 {
        doc.nodes[parent_idx].first_child = child_idx;
        doc.nodes[parent_idx].last_child = child_idx;
    } else {
        let prev = doc.nodes[parent_idx].last_child;
        if prev < 0 || prev >= doc.nodes.len { return; }
        doc.nodes[prev].next_sibling = child_idx;
        doc.nodes[parent_idx].last_child = child_idx;
    }
    doc.nodes[parent_idx].child_count++;
}

fn compound_put_named_slice(doc: NbtDoc&, comp_idx: i64, name_off: i64, name_len: i64, child_idx: i64) {
    if comp_idx < 0 || comp_idx >= doc.nodes.len || child_idx < 0 || child_idx >= doc.nodes.len || comp_idx == child_idx {
        return;
    }
    if doc.nodes[comp_idx].tag != TAG_COMPOUND { return; }
    if name_off < 0 || name_len < 0 || name_off > doc.strings.len || name_len > doc.strings.len - name_off {
        return;
    }
    doc.nodes[child_idx].name_off = name_off;
    doc.nodes[child_idx].name_len = name_len;
    var prev: i64 = -1;
    var cur = doc.nodes[comp_idx].first_child;
    while cur >= 0 && cur < doc.nodes.len {
        let cn = doc.nodes[cur];
        if cn.name_len == name_len && cn.name_off >= 0 && cn.name_off <= doc.strings.len && cn.name_len <= doc.strings.len - cn.name_off {
            if doc.strings[cn.name_off..cn.name_off + cn.name_len] == doc.strings[name_off..name_off + name_len] {
                if cur == child_idx { return; }
                let nxt = cn.next_sibling;
                doc.nodes[child_idx].next_sibling = nxt;
                if prev < 0 {
                    doc.nodes[comp_idx].first_child = child_idx;
                } else {
                    doc.nodes[prev].next_sibling = child_idx;
                }
                if nxt < 0 {
                    doc.nodes[comp_idx].last_child = child_idx;
                }
                doc.nodes[cur].next_sibling = -1;
                return;
            }
        }
        prev = cur;
        cur = cn.next_sibling;
    }
    attach_child_raw(doc, comp_idx, child_idx);
}

fn compound_put(doc: NbtDoc&, comp_idx: i64, key: const u8[:], child_idx: i64) {
    if comp_idx < 0 || comp_idx >= doc.nodes.len || child_idx < 0 || child_idx >= doc.nodes.len || comp_idx == child_idx {
        return;
    }
    if doc.nodes[comp_idx].tag != TAG_COMPOUND { return; }
    let off, len = store_str(doc, key);
    compound_put_named_slice(doc, comp_idx, off, len, child_idx);
}

// Java 26.3 heterogeneous list wrapper predicate: compound with single empty key "".
fn is_hetero_wrapper(doc: NbtDoc&, idx: i64) -> bool {
    if idx < 0 || idx >= doc.nodes.len { return false; }
    if doc.nodes[idx].tag != TAG_COMPOUND || doc.nodes[idx].child_count != 1 { return false; }
    let c = doc.nodes[idx].first_child;
    return c >= 0 && c < doc.nodes.len && doc.nodes[c].name_len == 0;
}

fn wrap_hetero_elem(doc: NbtDoc&, elem_idx: i64) -> i64 {
    if elem_idx < 0 || elem_idx >= doc.nodes.len { return -1; }
    if doc.nodes[elem_idx].tag == TAG_COMPOUND && !is_hetero_wrapper(doc, elem_idx) {
        return elem_idx;
    }
    let w = new_compound(doc);
    compound_put_named_slice(doc, w, 0, 0, elem_idx);
    return w;
}

fn convert_list_to_hetero(doc: NbtDoc&, list_idx: i64) {
    if list_idx < 0 || list_idx >= doc.nodes.len { return; }
    var cur = doc.nodes[list_idx].first_child;
    doc.nodes[list_idx].first_child = -1;
    doc.nodes[list_idx].last_child = -1;
    doc.nodes[list_idx].child_count = 0;
    doc.nodes[list_idx].elem_tag = TAG_COMPOUND;
    while cur >= 0 && cur < doc.nodes.len {
        let nxt = doc.nodes[cur].next_sibling;
        doc.nodes[cur].next_sibling = -1;
        attach_child_raw(doc, list_idx, wrap_hetero_elem(doc, cur));
        cur = nxt;
    }
}

fn list_push(doc: NbtDoc&, list_idx: i64, child_idx: i64) {
    if list_idx < 0 || list_idx >= doc.nodes.len || child_idx < 0 || child_idx >= doc.nodes.len || list_idx == child_idx {
        return;
    }
    if doc.nodes[list_idx].tag != TAG_LIST { return; }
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
            while cur >= 0 && cur < doc.nodes.len {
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
    if comp_idx < 0 || comp_idx >= doc.nodes.len || doc.nodes[comp_idx].tag != TAG_COMPOUND { return -1; }
    var cur = doc.nodes[comp_idx].first_child;
    while cur >= 0 && cur < doc.nodes.len {
        if node_name(doc, cur) == key { return cur; }
        cur = doc.nodes[cur].next_sibling;
    }
    return -1;
}

fn list_elem_at(doc: NbtDoc&, list_idx: i64, index: i64) -> i64 {
    if list_idx < 0 || list_idx >= doc.nodes.len || index < 0 || doc.nodes[list_idx].tag != TAG_LIST { return -1; }
    var cur = doc.nodes[list_idx].first_child;
    var i: i64 = 0;
    while cur >= 0 && cur < doc.nodes.len {
        if i == index { return cur; }
        cur = doc.nodes[cur].next_sibling;
        i++;
    }
    return -1;
}

recursive fn nodes_equal_rec(a: NbtDoc&, idx_a: i64, b: NbtDoc&, idx_b: i64, depth: i32) -> bool {
    if depth > MAX_NESTING_DEPTH { return false; }
    if idx_a < 0 || idx_b < 0 { return idx_a == idx_b; }
    if idx_a >= a.nodes.len || idx_b >= b.nodes.len { return false; }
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
        if na.data_off < 0 || na.data_len < 0 || na.data_off > a.bytes.len || na.data_len > a.bytes.len - na.data_off { return false; }
        if nb.data_off < 0 || nb.data_off > b.bytes.len || nb.data_len > b.bytes.len - nb.data_off { return false; }
        for i in na.data_len {
            if a.bytes[na.data_off + i] != b.bytes[nb.data_off + i] { return false; }
        }
        return true;
    }
    if na.tag == TAG_INT_ARRAY {
        if na.data_len != nb.data_len { return false; }
        if na.data_off < 0 || na.data_len < 0 || na.data_off > a.ints.len || na.data_len > a.ints.len - na.data_off { return false; }
        if nb.data_off < 0 || nb.data_off > b.ints.len || nb.data_len > b.ints.len - nb.data_off { return false; }
        for i in na.data_len {
            if a.ints[na.data_off + i] != b.ints[nb.data_off + i] { return false; }
        }
        return true;
    }
    if na.tag == TAG_LONG_ARRAY {
        if na.data_len != nb.data_len { return false; }
        if na.data_off < 0 || na.data_len < 0 || na.data_off > a.longs.len || na.data_len > a.longs.len - na.data_off { return false; }
        if nb.data_off < 0 || nb.data_off > b.longs.len || nb.data_len > b.longs.len - nb.data_off { return false; }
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
            if ca >= a.nodes.len || cb >= b.nodes.len { return false; }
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
            if ca >= a.nodes.len { return false; }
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

recursive fn clone_subtree_into(src: NbtDoc&, sidx: i64, dst: NbtDoc&, depth: i32) -> i64 {
    if depth > MAX_NESTING_DEPTH || sidx < 0 || sidx >= src.nodes.len { return -1; }
    if dst.nodes.len >= MAX_NODES { return -1; }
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
            if cur >= src.nodes.len { return -1; }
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
            if cur >= src.nodes.len { return -1; }
            let cc = clone_subtree_into(src, cur, dst, depth + 1);
            if cc < 0 { return -1; }
            compound_put(dst, dc, node_name(src, cur), cc);
            cur = src.nodes[cur].next_sibling;
        }
        return dc;
    }
    return -1;
}
