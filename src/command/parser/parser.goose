// Built-in server command parser, quoted tokenizer, relative coordinates,
// command aliases, RBAC guard, and structured action dispatcher.
//
// Invariants:
// - `parse_quoted_string` bounds output to 96 bytes (`u8[..96]`), rejects unterminated quotes,
//   invalid escape sequences, and trailing characters after a closing quote.
// - Embedded SNBT validator is zero-allocation and enforces a strict nesting depth cap (<= 32).
namespace command;

import std;
import math;
import gameplay.item;

import command.parser.types;
import command.parser.coords;

fn is_brigadier_unquoted_char(c: u8) -> bool {
    return (c >= '0' && c <= '9')
        || (c >= 'A' && c <= 'Z')
        || (c >= 'a' && c <= 'z')
        || c == '_' || c == '-' || c == '.' || c == '+';
}

fn parse_quoted_string(raw: const u8[:]) -> u8[..96], bool {
    var out: u8[..96] = "";
    if raw.len == 0 { return out, false; }
    if raw[0] == '"' || raw[0] == '\'' {
        let q = raw[0];
        var i: i64 = 1;
        var closed = false;
        while i < raw.len {
            let c = raw[i];
            if c == '\\' {
                i++;
                if i >= raw.len { return out, false; }
                let esc = raw[i];
                if esc != q && esc != '\\' { return out, false; }
                if out.len < 96 { out.push(esc); }
            } else if c == q {
                closed = true;
                i++;
                break;
            } else {
                if out.len < 96 { out.push(c); }
            }
            i++;
        }
        if !closed || i != raw.len { return out, false; }
        return out, true;
    }
    for i in raw.len {
        if !is_brigadier_unquoted_char(raw[i]) { return out, false; }
        if out.len < 96 { out.push(raw[i]); }
    }
    return out, true;
}

// =============================================================================
// SNBT / NBT Parser & Validator (zero-alloc, bounded nesting depth <= 32)
// =============================================================================

enum SnbtKind {
    Invalid,
    Compound,
    List,
    String,
    Byte,
    Short,
    Int,
    Long,
    Float,
    Double,
    Bool,
    ByteArray,
    IntArray,
    LongArray,
}

fn skip_snbt_ws(s: const u8[:], pos: i64&) {
    if pos < 0 { return; }
    while pos < s.len && (s[pos] == ' ' || s[pos] == '\t' || s[pos] == '\r' || s[pos] == '\n') {
        pos++;
    }
}

fn is_ascii_hex(c: u8) -> bool {
    return (c >= '0' && c <= '9')
        || (c >= 'a' && c <= 'f')
        || (c >= 'A' && c <= 'F');
}

fn parse_snbt_quoted(s: const u8[:], pos: i64&) -> bool {
    if pos < 0 || pos >= s.len || (s[pos] != '"' && s[pos] != '\'') { return false; }
    let q = s[pos];
    pos++;
    while pos < s.len {
        let c = s[pos];
        if c == '\\' {
            if pos + 1 >= s.len { return false; }
            let esc = s[pos + 1];
            if esc == '"' || esc == '\'' || esc == '\\'
                || esc == 'n' || esc == 'r' || esc == 't'
                || esc == 'b' || esc == 'f' || esc == 's' {
                pos += 2;
                continue;
            }
            var hex_len: i64 = 0;
            if esc == 'x' { hex_len = 2; }
            else if esc == 'u' { hex_len = 4; }
            else if esc == 'U' { hex_len = 8; }
            else { return false; }
            if pos + 2 + hex_len > s.len { return false; }
            for k in hex_len {
                if !is_ascii_hex(s[pos + 2 + k]) { return false; }
            }
            pos += 2 + hex_len;
            continue;
        }
        if c == q {
            pos++;
            return true;
        }
        pos++;
    }
    return false;
}

fn parse_snbt_unquoted_token(s: const u8[:], pos: i64&) -> i64, i64 {
    if pos < 0 { return 0, 0; }
    let start = pos;
    while pos < s.len && is_brigadier_unquoted_char(s[pos]) {
        pos++;
    }
    return start, pos;
}

fn is_ascii_int_shape(tok: const u8[:]) -> bool {
    if tok.len == 0 { return false; }
    var i: i64 = 0;
    if tok[0] == '-' || tok[0] == '+' { i = 1; }
    if i >= tok.len { return false; }
    while i < tok.len {
        if tok[i] < '0' || tok[i] > '9' { return false; }
        i++;
    }
    return true;
}

fn is_valid_snbt_i64(tok: const u8[:]) -> bool {
    if tok.len == 0 { return false; }
    var i: i64 = 0;
    var neg = false;
    if tok[0] == '-' {
        neg = true;
        i = 1;
    } else if tok[0] == '+' {
        i = 1;
    }
    if i >= tok.len { return false; }
    var acc: u64 = 0;
    let i64_max_u: u64 = 9223372036854775807;
    let limit:     u64 = if neg { i64_max_u + 1 } else { i64_max_u };
    while i < tok.len {
        let c = tok[i];
        if c < '0' || c > '9' { return false; }
        let d: u64 = c - '0';
        if acc > (limit - d) / 10 { return false; }
        acc = acc * 10 + d;
        i++;
    }
    return true;
}

fn has_ascii_dot(tok: const u8[:]) -> bool {
    for i in tok.len {
        if tok[i] == '.' { return true; }
    }
    return false;
}

fn classify_snbt_scalar(tok: const u8[:]) -> SnbtKind {
    if tok == "true" || tok == "false" { return SnbtKind.Bool; }
    if tok.len == 0 { return SnbtKind.Invalid; }
    let last = ascii_lower(tok[tok.len - 1]);
    var body = tok;
    var suffix: u8 = 0;
    if tok.len > 1 && (last == 'b' || last == 's' || last == 'l' || last == 'f' || last == 'd') {
        suffix = last;
        body = tok[..tok.len - 1];
    }
    if suffix == 'b' {
        let v, ok = parse_strict_i64(body);
        if ok && v >= -128 && v <= 127 { return SnbtKind.Byte; }
        if is_ascii_int_shape(body) { return SnbtKind.Invalid; }
    } else if suffix == 's' {
        let v, ok = parse_strict_i64(body);
        if ok && v >= -32768 && v <= 32767 { return SnbtKind.Short; }
        if is_ascii_int_shape(body) { return SnbtKind.Invalid; }
    } else if suffix == 'l' {
        if is_valid_snbt_i64(body) { return SnbtKind.Long; }
        if is_ascii_int_shape(body) { return SnbtKind.Invalid; }
    } else if suffix == 'f' {
        let _, ok = parse_f64(body);
        if ok { return SnbtKind.Float; }
    } else if suffix == 'd' {
        let _, ok = parse_f64(body);
        if ok { return SnbtKind.Double; }
    } else {
        let v, ok_i = parse_strict_i64(tok);
        if ok_i && v >= -2147483648 && v <= 2147483647 { return SnbtKind.Int; }
        if is_ascii_int_shape(tok) { return SnbtKind.Invalid; }
        if has_ascii_dot(tok) {
            let _, ok_f = parse_f64(tok);
            if ok_f { return SnbtKind.Double; }
        }
    }
    return SnbtKind.String;
}

fn snbt_array_element_valid(arr_kind: SnbtKind, elem_kind: SnbtKind) -> bool {
    return match arr_kind {
        ByteArray => match elem_kind {
            Byte => true,
            Bool => true,
            _ => false,
        },
        IntArray => match elem_kind {
            Int => true,
            _ => false,
        },
        LongArray => match elem_kind {
            Long => true,
            _ => false,
        },
        _ => true,
    };
}

recursive fn parse_snbt_value(s: const u8[:], pos: i64&, depth: i32) -> SnbtKind, bool {
    if depth < 0 || depth > 32 { return SnbtKind.Invalid, false; }
    skip_snbt_ws(s, pos);
    if pos < 0 || pos >= s.len { return SnbtKind.Invalid, false; }
    let c = s[pos];

    if c == '{' {
        pos++;
        skip_snbt_ws(s, pos);
        if pos < s.len && s[pos] == '}' {
            pos++;
            return SnbtKind.Compound, true;
        }
        loop {
            skip_snbt_ws(s, pos);
            if pos >= s.len { return SnbtKind.Invalid, false; }
            if s[pos] == '"' || s[pos] == '\'' {
                if !parse_snbt_quoted(s, pos) { return SnbtKind.Invalid, false; }
            } else {
                let ks, ke = parse_snbt_unquoted_token(s, pos);
                if ke <= ks { return SnbtKind.Invalid, false; }
            }
            skip_snbt_ws(s, pos);
            if pos >= s.len || s[pos] != ':' { return SnbtKind.Invalid, false; }
            pos++;
            let _, ok_v = parse_snbt_value(s, pos, depth + 1);
            if !ok_v { return SnbtKind.Invalid, false; }
            skip_snbt_ws(s, pos);
            if pos >= s.len { return SnbtKind.Invalid, false; }
            if s[pos] == ',' {
                pos++;
                skip_snbt_ws(s, pos);
                if pos < s.len && s[pos] == '}' {
                    pos++;
                    return SnbtKind.Compound, true;
                }
                continue;
            }
            if s[pos] == '}' {
                pos++;
                return SnbtKind.Compound, true;
            }
            return SnbtKind.Invalid, false;
        }
    }

    if c == '[' {
        pos++;
        skip_snbt_ws(s, pos);
        var kind = SnbtKind.List;
        if pos + 1 < s.len && s[pos + 1] == ';' {
            if s[pos] == 'B' {
                kind = SnbtKind.ByteArray;
                pos += 2;
            } else if s[pos] == 'I' {
                kind = SnbtKind.IntArray;
                pos += 2;
            } else if s[pos] == 'L' {
                kind = SnbtKind.LongArray;
                pos += 2;
            } else {
                return SnbtKind.Invalid, false;
            }
        }
        skip_snbt_ws(s, pos);
        if pos < s.len && s[pos] == ']' {
            pos++;
            return kind, true;
        }
        loop {
            let el_kind, ok_el = parse_snbt_value(s, pos, depth + 1);
            if !ok_el || !snbt_array_element_valid(kind, el_kind) { return SnbtKind.Invalid, false; }
            skip_snbt_ws(s, pos);
            if pos >= s.len { return SnbtKind.Invalid, false; }
            if s[pos] == ',' {
                pos++;
                skip_snbt_ws(s, pos);
                if pos < s.len && s[pos] == ']' {
                    pos++;
                    return kind, true;
                }
                continue;
            }
            if s[pos] == ']' {
                pos++;
                return kind, true;
            }
            return SnbtKind.Invalid, false;
        }
    }

    if c == '"' || c == '\'' {
        if !parse_snbt_quoted(s, pos) { return SnbtKind.Invalid, false; }
        return SnbtKind.String, true;
    }

    let ts, te = parse_snbt_unquoted_token(s, pos);
    if te <= ts { return SnbtKind.Invalid, false; }
    let kind = classify_snbt_scalar(s[ts..te]);
    let is_inv = match kind { Invalid => true, _ => false };
    if is_inv { return SnbtKind.Invalid, false; }
    return kind, true;
}

fn parse_snbt(raw: const u8[:]) -> SnbtKind, bool {
    var pos: i64 = 0;
    let kind, ok = parse_snbt_value(raw, pos, 0);
    if !ok { return SnbtKind.Invalid, false; }
    skip_snbt_ws(raw, pos);
    if pos != raw.len { return SnbtKind.Invalid, false; }
    return kind, true;
}

// =============================================================================
// Block & Item Predicate Parsers (Java 26.3 Brigadier)
// =============================================================================

struct BlockPredicate {
    is_tag:     bool             = false,
    id:         ResourceLocation = ResourceLocation {},
    block_id:   u16              = 0,
    has_props:  bool             = false,
    prop_count: i32              = 0,
    has_nbt:    bool             = false,
    nbt_raw:    u8[..96]         = "",
}

fn parse_block_predicate(tok: const u8[:]) -> BlockPredicate, bool {
    var out = BlockPredicate {};
    if tok.len == 0 { return out, false; }
    var pos: i64 = 0;
    if tok[0] == '#' {
        out.is_tag = true;
        pos = 1;
    }
    let id_start = pos;
    while pos < tok.len && tok[pos] != '[' && tok[pos] != '{' {
        pos++;
    }
    let rl, ok_rl = parse_resource_location(tok[id_start..pos]);
    if !ok_rl { return out, false; }
    out.id = rl;
    if !out.is_tag {
        let bid, ok_blk = resolve_block_name(tok[id_start..pos]);
        if !ok_blk { return out, false; }
        out.block_id = bid;
    }
    if pos < tok.len && tok[pos] == '[' {
        out.has_props = true;
        pos++;
        while pos < tok.len && (tok[pos] == ' ' || tok[pos] == '\t') { pos++; }
        var pcount: i32 = 0;
        var closed = false;
        if pos < tok.len && tok[pos] == ']' {
            closed = true;
            pos++;
        } else {
            loop {
                while pos < tok.len && (tok[pos] == ' ' || tok[pos] == '\t') { pos++; }
                let key_start = pos;
                while pos < tok.len && is_brigadier_unquoted_char(tok[pos]) {
                    pos++;
                }
                if pos <= key_start { return out, false; }
                while pos < tok.len && (tok[pos] == ' ' || tok[pos] == '\t') { pos++; }
                if pos >= tok.len || tok[pos] != '=' { return out, false; }
                pos++;
                while pos < tok.len && (tok[pos] == ' ' || tok[pos] == '\t') { pos++; }
                let val_start = pos;
                while pos < tok.len && is_brigadier_unquoted_char(tok[pos]) {
                    pos++;
                }
                if pos <= val_start { return out, false; }
                pcount++;
                while pos < tok.len && (tok[pos] == ' ' || tok[pos] == '\t') { pos++; }
                if pos >= tok.len { return out, false; }
                if tok[pos] == ',' {
                    pos++;
                    continue;
                }
                if tok[pos] == ']' {
                    closed = true;
                    pos++;
                    break;
                }
                return out, false;
            }
        }
        if !closed { return out, false; }
        out.prop_count = pcount;
    }
    if pos < tok.len && tok[pos] == '{' {
        let nbt_slice = tok[pos..];
        let sk, ok_nbt = parse_snbt(nbt_slice);
        let is_cmp = match sk { Compound => true, _ => false };
        if !ok_nbt || !is_cmp { return out, false; }
        out.has_nbt = true;
        copy_u8_96(out.nbt_raw, nbt_slice);
        pos = tok.len;
    }
    if pos != tok.len { return out, false; }
    return out, true;
}

struct ItemPredicate {
    is_tag:         bool             = false,
    id:             ResourceLocation = ResourceLocation {},
    item_id:        u16              = 0,
    has_components: bool             = false,
    components_raw: u8[..96]         = "",
}

fn parse_item_predicate(tok: const u8[:]) -> ItemPredicate, bool {
    var out = ItemPredicate {};
    if tok.len == 0 { return out, false; }
    var pos: i64 = 0;
    if tok[0] == '#' {
        out.is_tag = true;
        pos = 1;
    }
    let id_start = pos;
    while pos < tok.len && tok[pos] != '[' && tok[pos] != '{' {
        pos++;
    }
    let rl, ok_rl = parse_resource_location(tok[id_start..pos]);
    if !ok_rl { return out, false; }
    out.id = rl;
    if !out.is_tag {
        let iid = item::id_by_name(lower_copy96(tok[id_start..pos]));
        if iid == item::ITEM_AIR && (rl.ns != "minecraft" || rl.path != "air") { return out, false; }
        out.item_id = iid;
    }
    if pos < tok.len && tok[pos] == '[' {
        var stack: u8[..32] = "";
        var has_entry = false;
        var saw_comma = false;
        var i = pos;
        while i < tok.len {
            let ch = tok[i];
            if ch == '"' || ch == '\'' {
                if !parse_snbt_quoted(tok, i) { return out, false; }
                if stack.len == 1 { has_entry = true; }
                continue;
            }
            if ch == '[' || ch == '{' || ch == '(' {
                if stack.len == 1 { has_entry = true; }
                if stack.len >= 32 { return out, false; }
                stack.push(ch);
            } else if ch == ']' || ch == '}' || ch == ')' {
                let want: u8 = if ch == ']' { '[' } else if ch == '}' { '{' } else { '(' };
                if stack.len == 0 || stack[stack.len - 1] != want { return out, false; }
                if stack.len == 1 && saw_comma && !has_entry { return out, false; }
                let _ = stack.pop();
                if stack.len == 0 {
                    i++;
                    break;
                }
            } else if ch == ',' && stack.len == 1 {
                if !has_entry { return out, false; }
                has_entry = false;
                saw_comma = true;
            } else if stack.len == 1 && ch != ' ' && ch != '\t' && ch != '\r' && ch != '\n' {
                has_entry = true;
            }
            i++;
        }
        if stack.len != 0 || i != tok.len { return out, false; }
        out.has_components = true;
        copy_u8_96(out.components_raw, tok[pos..]);
        pos = tok.len;
    } else if pos < tok.len && tok[pos] == '{' {
        let sk, ok_nbt = parse_snbt(tok[pos..]);
        let is_cmp = match sk { Compound => true, _ => false };
        if !ok_nbt || !is_cmp { return out, false; }
        out.has_components = true;
        copy_u8_96(out.components_raw, tok[pos..]);
        pos = tok.len;
    }
    if pos != tok.len { return out, false; }
    return out, true;
}
