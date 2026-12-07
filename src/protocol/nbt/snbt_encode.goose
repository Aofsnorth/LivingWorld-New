// SNBT Serializer (Java 26.3: typed suffixes, arrays, escaping, heterogeneous list unwrapping).
namespace nbt;

import std;
import protocol.nbt.dom;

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
    if list_idx < 0 || list_idx >= doc.nodes.len { return false; }
    if doc.nodes[list_idx].elem_tag != TAG_COMPOUND { return false; }
    var cur = doc.nodes[list_idx].first_child;
    while cur >= 0 && cur < doc.nodes.len {
        if is_hetero_wrapper(doc, cur) { return true; }
        cur = doc.nodes[cur].next_sibling;
    }
    return false;
}

recursive fn to_snbt_rec(doc: NbtDoc&, idx: i64, depth: i32, out: u8[>..]&) -> bool {
    if depth < 0 || depth > MAX_NESTING_DEPTH || idx < 0 || idx >= doc.nodes.len { return false; }
    let n = doc.nodes[idx];
    if n.tag == TAG_BYTE { format(out, n.i_val, "b"); return true; }
    if n.tag == TAG_SHORT { format(out, n.i_val, "s"); return true; }
    if n.tag == TAG_INT { format(out, n.i_val); return true; }
    if n.tag == TAG_LONG { format(out, n.i_val, "L"); return true; }
    if n.tag == TAG_FLOAT { format(out, n.f32_val, "f"); return true; }
    if n.tag == TAG_DOUBLE { format(out, n.f64_val, "d"); return true; }
    if n.tag == TAG_STRING {
        if n.data_off < 0 || n.data_len < 0 || n.data_off > doc.strings.len || n.data_len > doc.strings.len - n.data_off {
            return false;
        }
        write_snbt_quoted(out, doc.strings[n.data_off..n.data_off + n.data_len]);
        return true;
    }
    if n.tag == TAG_BYTE_ARRAY {
        if n.data_off < 0 || n.data_len < 0 || n.data_off > doc.bytes.len || n.data_len > doc.bytes.len - n.data_off {
            return false;
        }
        out.append("[B;");
        for i in n.data_len {
            if i > 0 { out.push(','); }
            format(out, doc.bytes[n.data_off + i], "b");
        }
        out.push(']');
        return true;
    }
    if n.tag == TAG_INT_ARRAY {
        if n.data_off < 0 || n.data_len < 0 || n.data_off > doc.ints.len || n.data_len > doc.ints.len - n.data_off {
            return false;
        }
        out.append("[I;");
        for i in n.data_len {
            if i > 0 { out.push(','); }
            format(out, doc.ints[n.data_off + i]);
        }
        out.push(']');
        return true;
    }
    if n.tag == TAG_LONG_ARRAY {
        if n.data_off < 0 || n.data_len < 0 || n.data_off > doc.longs.len || n.data_len > doc.longs.len - n.data_off {
            return false;
        }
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
            if cur >= doc.nodes.len { return false; }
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
            if cur >= doc.nodes.len { return false; }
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
