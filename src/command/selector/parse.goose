// Vanilla Minecraft 26.3 target selector parser & player resolver
// Supports @p, @a, @r, @s, @e, and Java 26.3 @n (nearest single entity) with bracketed filter arguments:
//   name, gamemode, type, distance, x, y, z, dx, dy, dz, limit,
//   sort (nearest|furthest|arbitrary|random), level, tag, team, x_rotation, y_rotation.
//
// Invariants:
// - `apply_selector_kv` rejects empty keys, malformed quoted names, invalid gamemodes, or
//   unrecognized keys by returning `false` without panicking.
// - Supports up to 17 distinct `tag=` predicates per selector (1 primary + 16 `extra_tags`),
//   up to 17 distinct negated `type=!`/`name=!`/`team=!` predicates, up to 9 negated `gamemode=!`
//   predicates, rejects overflow or duplicate positive `type=`/`name=`/`gamemode=`/`team=` instead
//   of silently overwriting/dropping, and truncates tag/team/name values safely to 32 bytes.
namespace command;

import std;
import math;
import command.parser.parser;

import command.selector.meta;

fn push_unique_neg_str(list: u8[..32][..16]&, val: u8[..32]) -> bool {
    for existing in list {
        if eq_ci(existing, val) { return true; }
    }
    if list.len >= 16 { return false; }
    list.push(val);
    return true;
}

fn push_unique_neg_i32(list: i32[..8]&, val: i32) -> bool {
    for existing in list {
        if existing == val { return true; }
    }
    if list.len >= 8 { return false; }
    list.push(val);
    return true;
}

fn selp_strip_neg(val: const u8[:]) -> const u8[:], bool, bool {
    if val.len == 0 { return val, false, false; }
    if val[0] != '!' { return val, false, true; }
    let rest = trim_slice(val[1..]);
    if rest.len == 0 || rest[0] == '!' { return rest, true, false; }
    return rest, true, true;
}

fn selp_parse_finite_f64(val: const u8[:]) -> f64, bool {
    let v, ok = parse_f64(val);
    if !ok || !is_finite(v) { return 0.0, false; }
    return v, true;
}

fn apply_selector_kv(f: SelectorFilter&, key_raw: const u8[:], val_raw: const u8[:]) -> bool {
    let key_trimmed = trim_slice(key_raw);
    if key_trimmed.len == 0 || key_trimmed.len > 32 { return false; }
    let key = lower_copy32(key_trimmed);
    let val = trim_slice(val_raw);

    if key == "tag" {
        var is_neg = false;
        var is_empty = false;
        var tag_val: u8[..32] = "";
        if val.len == 0 {
            is_empty = true;
        } else if val == "!" {
            is_neg = true;
            is_empty = true;
        } else {
            let v, neg, ok_v = selp_strip_neg(val);
            if !ok_v { return false; }
            is_neg = neg;
            copy_u8_32(tag_val, v);
        }
        if !f.has_tag {
            f.has_tag = true;
            f.tag_neg = is_neg;
            f.tag_empty = is_empty;
            f.tag = tag_val;
            return true;
        }
        if f.tag_neg == is_neg && f.tag_empty == is_empty && (is_empty || eq_ci(f.tag, tag_val)) {
            return true;
        }
        for i in f.extra_tags.len {
            if f.extra_tag_negs[i] == is_neg && f.extra_tag_empties[i] == is_empty
                && (is_empty || eq_ci(f.extra_tags[i], tag_val)) {
                return true;
            }
        }
        if f.extra_tags.len >= 16 { return false; }
        f.extra_tag_negs.push(is_neg);
        f.extra_tag_empties.push(is_empty);
        f.extra_tags.push(tag_val);
        return true;
    }

    if key == "team" {
        var is_neg = false;
        var is_empty = false;
        var team_val: u8[..32] = "";
        if val.len == 0 {
            is_empty = true;
        } else if val == "!" {
            is_neg = true;
            is_empty = true;
        } else {
            let v, neg, ok_v = selp_strip_neg(val);
            if !ok_v { return false; }
            is_neg = neg;
            copy_u8_32(team_val, v);
        }
        if !f.has_team {
            f.has_team = true;
            f.team_neg = is_neg;
            f.team_empty = is_empty;
            f.team = team_val;
            return true;
        }
        if is_neg {
            if is_empty {
                f.extra_team_require_any = true;
                return true;
            }
            if f.team_neg && !f.team_empty && eq_ci(f.team, team_val) { return true; }
            return push_unique_neg_str(f.extra_neg_teams, team_val);
        }
        if !f.team_neg { return false; }
        if f.team_empty {
            f.extra_team_require_any = true;
        } else if !push_unique_neg_str(f.extra_neg_teams, f.team) {
            return false;
        }
        f.team_neg = false;
        f.team_empty = is_empty;
        f.team = team_val;
        return true;
    }

    if val.len == 0 { return false; }

    if key == "name" {
        let v, is_neg, ok_v = selp_strip_neg(val);
        if !ok_v { return false; }
        var norm_name: u8[..32] = "";
        if v[0] == '"' || v[0] == '\'' {
            let unq, ok_q = parse_quoted_string(v);
            if !ok_q || unq.len == 0 { return false; }
            norm_name = lower_copy32(unq);
        } else {
            norm_name = lower_copy32(v);
        }
        if !f.has_name {
            f.has_name = true;
            f.name_neg = is_neg;
            f.name = norm_name;
            return true;
        }
        if is_neg {
            if f.name_neg && eq_ci(f.name, norm_name) { return true; }
            return push_unique_neg_str(f.extra_neg_names, norm_name);
        }
        if !f.name_neg { return false; }
        if !push_unique_neg_str(f.extra_neg_names, f.name) { return false; }
        f.name_neg = false;
        f.name = norm_name;
        return true;
    }

    if key == "gamemode" || key == "m" {
        let v, is_neg, ok_v = selp_strip_neg(val);
        if !ok_v { return false; }
        let gm, ok = parse_gamemode(v);
        if !ok { return false; }
        if !f.has_gamemode {
            f.has_gamemode = true;
            f.gamemode_neg = is_neg;
            f.gamemode = gm;
            return true;
        }
        if is_neg {
            if f.gamemode_neg && f.gamemode == gm { return true; }
            return push_unique_neg_i32(f.extra_neg_gamemodes, gm);
        }
        if !f.gamemode_neg { return false; }
        if !push_unique_neg_i32(f.extra_neg_gamemodes, f.gamemode) { return false; }
        f.gamemode_neg = false;
        f.gamemode = gm;
        return true;
    }

    if key == "type" {
        let v, is_neg, ok_v = selp_strip_neg(val);
        if !ok_v { return false; }
        let lc = lower_copy96(v);
        if lc == "minecraft:" { return false; }
        let stripped = strip_minecraft_prefix(lc);
        if stripped.len == 0 { return false; }
        let norm_type = lower_copy32(stripped);
        if !f.has_type {
            f.has_type = true;
            f.type_neg = is_neg;
            f.entity_type = norm_type;
            return true;
        }
        if is_neg {
            if f.type_neg && eq_ci(f.entity_type, norm_type) { return true; }
            return push_unique_neg_str(f.extra_neg_types, norm_type);
        }
        if !f.type_neg { return false; }
        if !push_unique_neg_str(f.extra_neg_types, f.entity_type) { return false; }
        f.type_neg = false;
        f.entity_type = norm_type;
        return true;
    }

    if key == "distance" {
        if f.has_dist_min || f.has_dist_max { return false; }
        let hlo, lo, hhi, hi, ok = parse_f64_range(val);
        if !ok { return false; }
        f.has_dist_min = hlo;
        f.dist_min = lo;
        f.has_dist_max = hhi;
        f.dist_max = hi;
        return true;
    }

    if key == "x" {
        if f.has_x { return false; }
        let v, ok = selp_parse_finite_f64(val);
        if !ok { return false; }
        f.has_x = true;
        f.ox = v;
        return true;
    }
    if key == "y" {
        if f.has_y { return false; }
        let v, ok = selp_parse_finite_f64(val);
        if !ok { return false; }
        f.has_y = true;
        f.oy = v;
        return true;
    }
    if key == "z" {
        if f.has_z { return false; }
        let v, ok = selp_parse_finite_f64(val);
        if !ok { return false; }
        f.has_z = true;
        f.oz = v;
        return true;
    }
    if key == "dx" {
        if f.has_dx { return false; }
        let v, ok = selp_parse_finite_f64(val);
        if !ok { return false; }
        f.has_dx = true;
        f.dx = v;
        return true;
    }
    if key == "dy" {
        if f.has_dy { return false; }
        let v, ok = selp_parse_finite_f64(val);
        if !ok { return false; }
        f.has_dy = true;
        f.dy = v;
        return true;
    }
    if key == "dz" {
        if f.has_dz { return false; }
        let v, ok = selp_parse_finite_f64(val);
        if !ok { return false; }
        f.has_dz = true;
        f.dz = v;
        return true;
    }

    if key == "limit" || key == "c" {
        if f.has_limit { return false; }
        let n, ok = parse_strict_i64(val);
        if !ok || n < 1 || n > 2147483647 { return false; }
        f.has_limit = true;
        f.limit = if n > 64 { 64 } else { n as i32 };
        return true;
    }

    if key == "sort" {
        if f.sort_mode != SELECTOR_SORT_DEFAULT { return false; }
        let sm = lower_copy32(val);
        if sm == "nearest" { f.sort_mode = SELECTOR_SORT_NEAREST; return true; }
        if sm == "furthest" { f.sort_mode = SELECTOR_SORT_FURTHEST; return true; }
        if sm == "arbitrary" { f.sort_mode = SELECTOR_SORT_ARBITRARY; return true; }
        if sm == "random" { f.sort_mode = SELECTOR_SORT_RANDOM; return true; }
        return false;
    }

    if key == "level" {
        if f.has_level_min || f.has_level_max { return false; }
        let hlo, lo, hhi, hi, ok = parse_i32_range(val);
        if !ok || (hlo && lo < 0) || (hhi && hi < 0) { return false; }
        f.has_level_min = hlo;
        f.level_min = lo;
        f.has_level_max = hhi;
        f.level_max = hi;
        return true;
    }

    if key == "x_rotation" {
        if f.has_xrot_min || f.has_xrot_max { return false; }
        let hlo, lo, hhi, hi, ok = parse_signed_f64_range(val, false);
        if !ok { return false; }
        f.has_xrot_min = hlo;
        f.xrot_min = lo;
        f.has_xrot_max = hhi;
        f.xrot_max = hi;
        return true;
    }

    if key == "y_rotation" {
        if f.has_yrot_min || f.has_yrot_max { return false; }
        let hlo, lo, hhi, hi, ok = parse_signed_f64_range(val, true);
        if !ok { return false; }
        f.has_yrot_min = hlo;
        f.yrot_min = lo;
        f.has_yrot_max = hhi;
        f.yrot_max = hi;
        return true;
    }

    return false;
}

// Parse a vanilla target selector token (@p, @a, @r, @s, @e, @n with optional [k=v,...]).
fn parse_selector(token: const u8[:]) -> SelectorFilter, bool {
    var f = SelectorFilter {};
    if token.len < 2 || token[0] != '@' { return f, false; }
    let k = ascii_lower(token[1]);
    if k != 'p' && k != 'a' && k != 'r' && k != 's' && k != 'e' && k != 'n' {
        return f, false;
    }
    f.kind = k;
    if token.len == 2 { return f, true; }
    if token[2] != '[' || token[token.len - 1] != ']' {
        return f, false;
    }
    let inner = trim_slice(token[3..token.len - 1]);
    if inner.len == 0 { return f, true; }

    var pos: i64 = 0;
    while pos < inner.len {
        var end = pos;
        var in_q: u8 = 0;
        while end < inner.len {
            let ch = inner[end];
            if in_q != 0 {
                if ch == '\\' && end + 1 < inner.len {
                    end += 2;
                    continue;
                }
                if ch == in_q { in_q = 0; }
            } else {
                if ch == '"' || ch == '\'' {
                    in_q = ch;
                } else if ch == ',' {
                    break;
                }
            }
            end++;
        }
        if in_q != 0 { return f, false; }
        let part = trim_slice(inner[pos..end]);
        if part.len == 0 { return f, false; }
        var eq_idx: i64 = -1;
        for i in part.len {
            if part[i] == '=' {
                eq_idx = i;
                break;
            }
        }
        if eq_idx <= 0 { return f, false; }
        let val_part: const u8[:] = if eq_idx + 1 < part.len { part[eq_idx + 1..] } else { "" };
        if !apply_selector_kv(f, part[..eq_idx], val_part) {
            return f, false;
        }
        pos = end + 1;
    }
    return f, true;
}
