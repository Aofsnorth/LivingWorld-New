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

const SNBT_ESC_BACKSPACE:   u8  = 8;
const SNBT_ESC_FORMFEED:    u8  = 12;
const SNBT_FLOAT_BUF_CAP:   i64 = 64;
const SNBT_I8_MIN:          i64 = -128;
const SNBT_I8_MAX:          i64 = 127;
const SNBT_I16_MIN:         i64 = -32768;
const SNBT_I16_MAX:         i64 = 32767;
const SNBT_I32_MIN:         i64 = -2147483648;
const SNBT_I32_MAX:         i64 = 2147483647;
const SNBT_I64_MAX_U64:     u64 = 9223372036854775807;
const SNBT_I64_MIN_MAG_U64: u64 = 9223372036854775808;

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

fn parse_f64_exact(s: const u8[:]) -> f64, bool {
    if s.len == 0 || s.len > SNBT_FLOAT_BUF_CAP { return 0.0, false; }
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
    if (last == 'b' || last == 'B') && head.len > 0 {
        let v, ok = parse_i64_exact(head);
        if ok {
            if v < SNBT_I8_MIN || v > SNBT_I8_MAX {
                err_out.append("SNBT byte literal out of range (-128..127)");
                return -1, false;
            }
            return new_byte(doc, v as i8), true;
        }
    }
    if (last == 's' || last == 'S') && head.len > 0 {
        let v, ok = parse_i64_exact(head);
        if ok {
            if v < SNBT_I16_MIN || v > SNBT_I16_MAX {
                err_out.append("SNBT short literal out of range (-32768..32767)");
                return -1, false;
            }
            return new_short(doc, v as i16), true;
        }
    }
    if (last == 'i' || last == 'I') && head.len > 0 {
        let v, ok = parse_i64_exact(head);
        if ok {
            if v < SNBT_I32_MIN || v > SNBT_I32_MAX {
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
            if iv < SNBT_I32_MIN || iv > SNBT_I32_MAX {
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
