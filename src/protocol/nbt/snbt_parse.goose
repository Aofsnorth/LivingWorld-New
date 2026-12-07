// SNBT Parser (Java 26.3: typed suffixes, arrays, escaping, heterogeneous lists).
//
// Invariants:
// - `parse_i64_exact` and `parse_f64_exact` enforce exact signed integer bounds and finite float
//   syntax (`<= SNBT_FLOAT_BUF_CAP` = 64 bytes), rejecting NaN/Inf and integer overflow cleanly.
// - Escaped strings write directly into `doc.strings` and fail cleanly with diagnostic text in
//   `err_out` on unterminated quotes or unknown escape sequences.
namespace nbt;

import std;
import math;
import protocol.nbt.dom;
import protocol.nbt.snbt_encode;

const SNBT_ESC_BACKSPACE:    u8  = 8;
const SNBT_ESC_FORMFEED:     u8  = 12;
const SNBT_FLOAT_BUF_CAP:    i64 = 64;
const SNBT_I8_MIN:           i64 = -128;
const SNBT_I8_MAX:           i64 = 127;
const SNBT_I16_MIN:          i64 = -32768;
const SNBT_I16_MAX:          i64 = 32767;
const SNBT_I32_MIN:          i64 = -2147483648;
const SNBT_I32_MAX:          i64 = 2147483647;
const SNBT_I64_MAX_U64:      u64 = 9223372036854775807;
const SNBT_I64_MIN_MAG_U64:  u64 = 9223372036854775808;
const SNBT_MAX_INPUT_BYTES:  i64 = 2097152;
const SNBT_MAX_NODES:        i64 = 65536;
const SNBT_MAX_ARRAY_ELEMS:  i64 = 65536;
const SNBT_MAX_STRING_BYTES: i64 = 2097152;

fn check_snbt_node_budget(doc: NbtDoc&, err_out: u8[>..]&) -> bool {
    if doc.nodes.len >= SNBT_MAX_NODES {
        format(err_out, "SNBT node budget exceeded (> ", SNBT_MAX_NODES, ")");
        return false;
    }
    return true;
}

fn check_snbt_elem_budget(doc: NbtDoc&, err_out: u8[>..]&) -> bool {
    if doc.bytes.len + doc.ints.len + doc.longs.len >= SNBT_MAX_ARRAY_ELEMS {
        format(err_out, "SNBT array element budget exceeded (> ", SNBT_MAX_ARRAY_ELEMS, ")");
        return false;
    }
    return true;
}

fn check_snbt_string_budget(doc: NbtDoc&, add_len: i64, err_out: u8[>..]&) -> bool {
    if add_len > MAX_STRING_LEN {
        format(err_out, "SNBT string length limit exceeded (> ", MAX_STRING_LEN, ")");
        return false;
    }
    if doc.strings.len + add_len > SNBT_MAX_STRING_BYTES {
        format(err_out, "SNBT string byte budget exceeded (> ", SNBT_MAX_STRING_BYTES, ")");
        return false;
    }
    return true;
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
        if doc.strings.len - start_off >= MAX_STRING_LEN {
            format(err_out, "SNBT string length limit exceeded (> ", MAX_STRING_LEN, ")");
            return 0, 0, false;
        }
        if doc.strings.len >= SNBT_MAX_STRING_BYTES {
            format(err_out, "SNBT string byte budget exceeded (> ", SNBT_MAX_STRING_BYTES, ")");
            return 0, 0, false;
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
                doc.strings.push(SNBT_ESC_BACKSPACE);
            } else if esc == 'f' {
                doc.strings.push(SNBT_ESC_FORMFEED);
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
    let limit: u64 = if neg { SNBT_I64_MIN_MAG_U64 } else { SNBT_I64_MAX_U64 };
    while i < s.len {
        let c = s[i];
        if c < '0' || c > '9' { return 0, false; }
        let d: u64 = c - '0';
        if acc > (limit - d) / 10 { return 0, false; }
        acc = acc * 10 + d;
        i++;
    }
    if neg {
        if acc == SNBT_I64_MIN_MAG_U64 {
            return -(SNBT_I64_MAX_U64 as i64) - 1, true;
        }
        return -(acc as i64), true;
    }
    return acc as i64, true;
}

fn snbtp_check_list_push_budget(
    doc:       NbtDoc&,
    list_idx:  i64,
    child_idx: i64,
    err_out:   u8[>..]&,
) -> bool {
    if list_idx < 0 || list_idx >= doc.nodes.len || child_idx < 0 || child_idx >= doc.nodes.len {
        return true;
    }
    let ln = doc.nodes[list_idx];
    if ln.child_count == 0 { return true; }
    let ctag = doc.nodes[child_idx].tag;
    let etag = ln.elem_tag;
    var extra: i64 = 0;
    if etag != ctag {
        if etag != TAG_COMPOUND { extra += ln.child_count; }
        if ctag != TAG_COMPOUND || is_hetero_wrapper(doc, child_idx) { extra += 1; }
    } else if etag == TAG_COMPOUND && is_hetero_wrapper(doc, child_idx) {
        extra += 1;
    }
    if extra > 0 && doc.nodes.len + extra > SNBT_MAX_NODES {
        format(err_out, "SNBT node budget exceeded (> ", SNBT_MAX_NODES, ")");
        return false;
    }
    return true;
}

fn snbtp_is_int_syntax(s: const u8[:]) -> bool {
    if s.len == 0 { return false; }
    var i: i64 = 0;
    if s[0] == '-' || s[0] == '+' { i = 1; }
    if i >= s.len { return false; }
    while i < s.len {
        if s[i] < '0' || s[i] > '9' { return false; }
        i++;
    }
    return true;
}

fn snbtp_is_float_syntax(s: const u8[:]) -> bool {
    if s.len == 0 { return false; }
    var i: i64 = 0;
    if s[0] == '-' || s[0] == '+' { i = 1; }
    if i >= s.len { return false; }
    var digits: i64 = 0;
    while i < s.len && s[i] >= '0' && s[i] <= '9' {
        digits++;
        i++;
    }
    if i < s.len && s[i] == '.' {
        i++;
        while i < s.len && s[i] >= '0' && s[i] <= '9' {
            digits++;
            i++;
        }
    }
    if digits == 0 { return false; }
    if i < s.len && (s[i] == 'e' || s[i] == 'E') {
        i++;
        if i < s.len && (s[i] == '-' || s[i] == '+') { i++; }
        var exp_digits: i64 = 0;
        while i < s.len && s[i] >= '0' && s[i] <= '9' {
            exp_digits++;
            i++;
        }
        if exp_digits == 0 { return false; }
    }
    return i == s.len;
}

fn parse_f64_exact(s: const u8[:]) -> f64, bool {
    if s.len == 0 || s.len > SNBT_FLOAT_BUF_CAP || !snbtp_is_float_syntax(s) { return 0.0, false; }
    var buf: u8[..SNBT_FLOAT_BUF_CAP] = "";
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
    if (last == 'b' || last == 'B') && head.len > 0 && snbtp_is_int_syntax(head) {
        let v, ok = parse_i64_exact(head);
        if !ok || v < SNBT_I8_MIN || v > SNBT_I8_MAX {
            err_out.append("SNBT byte literal out of range (-128..127)");
            return -1, false;
        }
        return new_byte(doc, v as i8), true;
    }
    if (last == 's' || last == 'S') && head.len > 0 && snbtp_is_int_syntax(head) {
        let v, ok = parse_i64_exact(head);
        if !ok || v < SNBT_I16_MIN || v > SNBT_I16_MAX {
            err_out.append("SNBT short literal out of range (-32768..32767)");
            return -1, false;
        }
        return new_short(doc, v as i16), true;
    }
    if (last == 'i' || last == 'I') && head.len > 0 && snbtp_is_int_syntax(head) {
        let v, ok = parse_i64_exact(head);
        if !ok || v < SNBT_I32_MIN || v > SNBT_I32_MAX {
            err_out.append("SNBT int literal out of range");
            return -1, false;
        }
        return new_int(doc, v as i32), true;
    }
    if (last == 'l' || last == 'L') && head.len > 0 && snbtp_is_int_syntax(head) {
        let v, ok = parse_i64_exact(head);
        if !ok {
            err_out.append("SNBT long literal out of i64 range");
            return -1, false;
        }
        return new_long(doc, v), true;
    }
    if (last == 'f' || last == 'F') && head.len > 0 && snbtp_is_float_syntax(head) {
        let v, ok = parse_f64_exact(head);
        if !ok {
            err_out.append("SNBT float literal out of f32 range");
            return -1, false;
        }
        let fv = v as f32;
        if !is_finite(fv) {
            err_out.append("SNBT float literal out of f32 range");
            return -1, false;
        }
        return new_float(doc, fv), true;
    }
    if (last == 'd' || last == 'D') && head.len > 0 && snbtp_is_float_syntax(head) {
        let v, ok = parse_f64_exact(head);
        if !ok {
            err_out.append("SNBT double literal out of f64 range");
            return -1, false;
        }
        return new_double(doc, v), true;
    }
    if has_float_syntax(tok) {
        if snbtp_is_float_syntax(tok) {
            let fv, fok = parse_f64_exact(tok);
            if !fok {
                err_out.append("SNBT double literal out of f64 range");
                return -1, false;
            }
            return new_double(doc, fv), true;
        }
    } else if snbtp_is_int_syntax(tok) {
        let iv, iok = parse_i64_exact(tok);
        if !iok || iv < SNBT_I32_MIN || iv > SNBT_I32_MAX {
            err_out.append("SNBT unsuffixed integer out of i32 range");
            return -1, false;
        }
        return new_int(doc, iv as i32), true;
    }
    if !check_snbt_string_budget(doc, tok.len, err_out) { return -1, false; }
    return new_string(doc, tok), true;
}

fn parse_snbt_typed_array_elem(
    tok:     const u8[:],
    kind:    u8,
    doc:     NbtDoc&,
    err_out: u8[>..]&,
) -> bool {
    if !check_snbt_elem_budget(doc, err_out) { return false; }
    if tok.len == 0 {
        err_out.append("expected numeric element in SNBT typed array");
        return false;
    }
    let last = tok[tok.len - 1];
    let head = tok[..tok.len - 1];
    if kind == 'B' {
        if tok == "true" {
            doc.bytes.push(1);
            return true;
        }
        if tok == "false" {
            doc.bytes.push(0);
            return true;
        }
        if (last == 'b' || last == 'B') && head.len > 0 {
            let v, ok = parse_i64_exact(head);
            if ok {
                if v < SNBT_I8_MIN || v > SNBT_I8_MAX {
                    err_out.append("SNBT byte literal out of range (-128..127)");
                    return false;
                }
                doc.bytes.push(v as i8);
                return true;
            }
        }
        err_out.append("expected byte element in [B;...]");
        return false;
    }
    if kind == 'I' {
        if (last == 'i' || last == 'I') && head.len > 0 {
            let v, ok = parse_i64_exact(head);
            if ok {
                if v < SNBT_I32_MIN || v > SNBT_I32_MAX {
                    err_out.append("SNBT int literal out of range");
                    return false;
                }
                doc.ints.push(v as i32);
                return true;
            }
        }
        if !has_float_syntax(tok) {
            let iv, iok = parse_i64_exact(tok);
            if iok {
                if iv < SNBT_I32_MIN || iv > SNBT_I32_MAX {
                    err_out.append("SNBT unsuffixed integer out of i32 range");
                    return false;
                }
                doc.ints.push(iv as i32);
                return true;
            }
        }
        err_out.append("expected int element in [I;...]");
        return false;
    }
    if (last == 'l' || last == 'L') && head.len > 0 {
        let v, ok = parse_i64_exact(head);
        if ok {
            doc.longs.push(v);
            return true;
        }
    }
    if (last == 'i' || last == 'I') && head.len > 0 {
        let v, ok = parse_i64_exact(head);
        if ok {
            if v < SNBT_I32_MIN || v > SNBT_I32_MAX {
                err_out.append("SNBT int literal out of range");
                return false;
            }
            doc.longs.push(v);
            return true;
        }
    }
    if !has_float_syntax(tok) {
        let iv, iok = parse_i64_exact(tok);
        if iok {
            if iv < SNBT_I32_MIN || iv > SNBT_I32_MAX {
                err_out.append("SNBT unsuffixed integer out of i32 range");
                return false;
            }
            doc.longs.push(iv);
            return true;
        }
    }
    err_out.append("expected long element in [L;...]");
    return false;
}

recursive fn parse_snbt_value(
    text:    const u8[:],
    pos:     i64&,
    depth:   i32,
    doc:     NbtDoc&,
    err_out: u8[>..]&,
) -> i64, bool {
    if depth < 0 || depth > MAX_NESTING_DEPTH {
        format(err_out, "SNBT nesting depth limit exceeded (> ", MAX_NESTING_DEPTH, ")");
        return -1, false;
    }
    if !check_snbt_node_budget(doc, err_out) {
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
                if !check_snbt_string_budget(doc, pos - ks, err_out) { return -1, false; }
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
                if !parse_snbt_typed_array_elem(text[ts..pos], kind, doc, err_out) {
                    return -1, false;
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
                skip_snbt_ws(text, pos);
                if pos < text.len && text[pos] == ']' {
                    pos++;
                    break;
                }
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
            if !snbtp_check_list_push_budget(doc, lidx, eidx, err_out) { return -1, false; }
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
    if text.len > SNBT_MAX_INPUT_BYTES {
        format(err_out, "SNBT input length exceeds limit (> ", SNBT_MAX_INPUT_BYTES, " bytes)");
        return -1, false;
    }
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
