// Vanilla Minecraft 26.3 target selector parser & player resolver
// Supports @p, @a, @r, @s, @e, and Java 26.3 @n (nearest single entity) with bracketed filter arguments:
//   name, gamemode, type, distance, x, y, z, dx, dy, dz, limit,
//   sort (nearest|furthest|arbitrary|random), level, tag, team, x_rotation, y_rotation.
namespace command;

import std;
import math;
import entity.player;
import command.parser;

const SELECTOR_SORT_DEFAULT:   u8 = 0;
const SELECTOR_SORT_NEAREST:   u8 = 1;
const SELECTOR_SORT_FURTHEST:  u8 = 2;
const SELECTOR_SORT_ARBITRARY: u8 = 3;
const SELECTOR_SORT_RANDOM:    u8 = 4;

struct TargetList {
    indices: i64[..64] = [],
}

// =============================================================================
// Lightweight Command-Layer Entity Tag & Team Store (zero-heap-alloc)
// =============================================================================

struct EntityTagEntry {
    entity: u8[..32] = "",
    tag:    u8[..32] = "",
}

struct EntityTeamEntry {
    entity: u8[..32] = "",
    team:   u8[..32] = "",
}

root struct SelectorMetaStore {
    tags:  EntityTagEntry[>..]  = [],
    teams: EntityTeamEntry[>..] = [],
}

var g_selector_meta = SelectorMetaStore {};

fn reset_selector_meta() {
    g_selector_meta.tags.clear();
    g_selector_meta.teams.clear();
}

fn add_entity_tag(entity: const u8[:], tag: const u8[:]) {
    if entity.len == 0 || tag.len == 0 { return; }
    for e in g_selector_meta.tags {
        if eq_ci(e.entity, entity) && eq_ci(e.tag, tag) { return; }
    }
    var rec = EntityTagEntry {};
    copy_u8_32(rec.entity, entity);
    copy_u8_32(rec.tag, tag);
    g_selector_meta.tags.push(rec);
}

fn remove_entity_tag(entity: const u8[:], tag: const u8[:]) {
    for &e in g_selector_meta.tags {
        if eq_ci(e.entity, entity) && eq_ci(e.tag, tag) {
            e.entity.clear();
            e.tag.clear();
        }
    }
}

fn has_entity_tag(entity: const u8[:], tag: const u8[:]) -> bool {
    for e in g_selector_meta.tags {
        if e.entity.len > 0 && eq_ci(e.entity, entity) && eq_ci(e.tag, tag) {
            return true;
        }
    }
    return false;
}

fn entity_tag_count(entity: const u8[:]) -> i32 {
    var cnt: i32 = 0;
    for e in g_selector_meta.tags {
        if e.entity.len > 0 && eq_ci(e.entity, entity) {
            cnt++;
        }
    }
    return cnt;
}

fn set_entity_team(entity: const u8[:], team: const u8[:]) {
    if entity.len == 0 { return; }
    for &e in g_selector_meta.teams {
        if eq_ci(e.entity, entity) {
            copy_u8_32(e.team, team);
            return;
        }
    }
    var rec = EntityTeamEntry {};
    copy_u8_32(rec.entity, entity);
    copy_u8_32(rec.team, team);
    g_selector_meta.teams.push(rec);
}

fn get_entity_team(entity: const u8[:]) -> u8[..32] {
    var out: u8[..32] = "";
    for e in g_selector_meta.teams {
        if e.entity.len > 0 && eq_ci(e.entity, entity) {
            out = e.team;
            return out;
        }
    }
    return out;
}

// =============================================================================
// Selector Filter & Range Parsers
// =============================================================================

struct SelectorFilter {
    kind:              u8          = 0, // 'p', 'a', 'r', 's', 'e', 'n'
    has_name:          bool        = false,
    name_neg:          bool        = false,
    name:              u8[..32]    = "",
    has_gamemode:      bool        = false,
    gamemode_neg:      bool        = false,
    gamemode:          i32         = 0,
    has_type:          bool        = false,
    type_neg:          bool        = false,
    entity_type:       u8[..32]    = "",
    has_dist_min:      bool        = false,
    dist_min:          f64         = 0.0,
    has_dist_max:      bool        = false,
    dist_max:          f64         = 0.0,
    has_x:             bool        = false,
    ox:                f64         = 0.0,
    has_y:             bool        = false,
    oy:                f64         = 0.0,
    has_z:             bool        = false,
    oz:                f64         = 0.0,
    has_dx:            bool        = false,
    dx:                f64         = 0.0,
    has_dy:            bool        = false,
    dy:                f64         = 0.0,
    has_dz:            bool        = false,
    dz:                f64         = 0.0,
    has_limit:         bool        = false,
    limit:             i32         = 0,
    sort_mode:         u8          = SELECTOR_SORT_DEFAULT,
    has_level_min:     bool        = false,
    level_min:         i32         = 0,
    has_level_max:     bool        = false,
    level_max:         i32         = 0,
    has_tag:           bool        = false,
    tag_neg:           bool        = false,
    tag_empty:         bool        = false,
    tag:               u8[..32]    = "",
    extra_tag_count:   i32         = 0,
    extra_tag_negs:    bool[4]     = [false, false, false, false],
    extra_tag_empties: bool[4]     = [false, false, false, false],
    extra_tags:        u8[..32][4] = ["", "", "", ""],
    has_team:          bool        = false,
    team_neg:          bool        = false,
    team_empty:        bool        = false,
    team:              u8[..32]    = "",
    has_xrot_min:      bool        = false,
    xrot_min:          f64         = 0.0,
    has_xrot_max:      bool        = false,
    xrot_max:          f64         = 0.0,
    has_yrot_min:      bool        = false,
    yrot_min:          f64         = 0.0,
    has_yrot_max:      bool        = false,
    yrot_max:          f64         = 0.0,
}

fn find_dotdot(s: const u8[:]) -> i64 {
    if s.len < 2 { return -1; }
    for i in s.len - 1 {
        if s[i] == '.' && s[i + 1] == '.' { return i; }
    }
    return -1;
}

fn parse_f64_range(val: const u8[:]) -> bool, f64, bool, f64, bool {
    let dd = find_dotdot(val);
    if dd < 0 {
        let exact, ok = parse_f64(val);
        if !ok || exact < 0.0 { return false, 0.0, false, 0.0, false; }
        return true, exact, true, exact, true;
    }
    var has_lo = false;
    var lo: f64 = 0.0;
    var has_hi = false;
    var hi: f64 = 0.0;
    if dd > 0 {
        let parsed, ok = parse_f64(val[..dd]);
        if !ok || parsed < 0.0 { return false, 0.0, false, 0.0, false; }
        has_lo = true;
        lo = parsed;
    }
    if dd + 2 < val.len {
        let parsed, ok = parse_f64(val[dd + 2..]);
        if !ok || parsed < 0.0 { return false, 0.0, false, 0.0, false; }
        has_hi = true;
        hi = parsed;
    }
    if !has_lo && !has_hi { return false, 0.0, false, 0.0, false; }
    if has_lo && has_hi && lo > hi { return false, 0.0, false, 0.0, false; }
    return has_lo, lo, has_hi, hi, true;
}

// Signed f64 range parser for x_rotation / y_rotation (allows negative bounds and yaw wrap-around).
fn parse_signed_f64_range(val: const u8[:], allow_wrap: bool) -> bool, f64, bool, f64, bool {
    let dd = find_dotdot(val);
    if dd < 0 {
        let exact, ok = parse_f64(val);
        if !ok { return false, 0.0, false, 0.0, false; }
        return true, exact, true, exact, true;
    }
    var has_lo = false;
    var lo: f64 = 0.0;
    var has_hi = false;
    var hi: f64 = 0.0;
    if dd > 0 {
        let parsed, ok = parse_f64(val[..dd]);
        if !ok { return false, 0.0, false, 0.0, false; }
        has_lo = true;
        lo = parsed;
    }
    if dd + 2 < val.len {
        let parsed, ok = parse_f64(val[dd + 2..]);
        if !ok { return false, 0.0, false, 0.0, false; }
        has_hi = true;
        hi = parsed;
    }
    if !has_lo && !has_hi { return false, 0.0, false, 0.0, false; }
    if !allow_wrap && has_lo && has_hi && lo > hi { return false, 0.0, false, 0.0, false; }
    return has_lo, lo, has_hi, hi, true;
}

fn parse_i32_range(val: const u8[:]) -> bool, i32, bool, i32, bool {
    let dd = find_dotdot(val);
    if dd < 0 {
        let exact, ok = parse_strict_i64(val);
        if !ok { return false, 0, false, 0, false; }
        return true, exact as i32, true, exact as i32, true;
    }
    var has_lo = false;
    var lo: i32 = 0;
    var has_hi = false;
    var hi: i32 = 0;
    if dd > 0 {
        let parsed, ok = parse_strict_i64(val[..dd]);
        if !ok { return false, 0, false, 0, false; }
        has_lo = true;
        lo = parsed as i32;
    }
    if dd + 2 < val.len {
        let parsed, ok = parse_strict_i64(val[dd + 2..]);
        if !ok { return false, 0, false, 0, false; }
        has_hi = true;
        hi = parsed as i32;
    }
    if !has_lo && !has_hi { return false, 0, false, 0, false; }
    if has_lo && has_hi && lo > hi { return false, 0, false, 0, false; }
    return has_lo, lo, has_hi, hi, true;
}

fn trim_slice(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    while a < s.len && (s[a] == ' ' || s[a] == '\t') { a++; }
    var b = s.len;
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t') { b--; }
    return s[a..b];
}

fn wrap_degrees_180(deg: f64) -> f64 {
    var d = deg;
    while d >= 180.0 { d -= 360.0; }
    while d < -180.0 { d += 360.0; }
    return d;
}

fn pos_in_selector_box(px: f64, py: f64, pz: f64, ox: f64, oy: f64, oz: f64, f: SelectorFilter&) -> bool {
    if !f.has_dx && !f.has_dy && !f.has_dz { return true; }
    let dx = if f.has_dx { f.dx } else { 0.0 };
    let dy = if f.has_dy { f.dy } else { 0.0 };
    let dz = if f.has_dz { f.dz } else { 0.0 };
    let min_x = if dx < 0.0 { ox + dx } else { ox };
    let max_x = (if dx < 0.0 { ox } else { ox + dx }) + 1.0;
    let min_y = if dy < 0.0 { oy + dy } else { oy };
    let max_y = (if dy < 0.0 { oy } else { oy + dy }) + 1.0;
    let min_z = if dz < 0.0 { oz + dz } else { oz };
    let max_z = (if dz < 0.0 { oz } else { oz + dz }) + 1.0;
    return px >= min_x && px <= max_x && py >= min_y && py <= max_y && pz >= min_z && pz <= max_z;
}

fn rot_matches_filter(yaw: f32, pitch: f32, f: SelectorFilter&) -> bool {
    if f.has_xrot_min || f.has_xrot_max {
        let p = wrap_degrees_180(pitch);
        let lo = if f.has_xrot_min { wrap_degrees_180(f.xrot_min) } else { -180.0 };
        let hi = if f.has_xrot_max { wrap_degrees_180(f.xrot_max) } else { 180.0 };
        if f.has_xrot_min && p < lo { return false; }
        if f.has_xrot_max && p > hi { return false; }
    }
    if f.has_yrot_min || f.has_yrot_max {
        let y = wrap_degrees_180(yaw);
        if f.has_yrot_min && f.has_yrot_max {
            let lo = wrap_degrees_180(f.yrot_min);
            let hi = wrap_degrees_180(f.yrot_max);
            if lo <= hi {
                if y < lo || y > hi { return false; }
            } else {
                // Wrap-around across +/-180 degrees (e.g. 135..-135)
                if y < lo && y > hi { return false; }
            }
        } else if f.has_yrot_min {
            if y < wrap_degrees_180(f.yrot_min) { return false; }
        } else if f.has_yrot_max {
            if y > wrap_degrees_180(f.yrot_max) { return false; }
        }
    }
    return true;
}

fn apply_selector_kv(f: SelectorFilter&, key_raw: const u8[:], val_raw: const u8[:]) -> bool {
    let key = lower_copy32(trim_slice(key_raw));
    let val = trim_slice(val_raw);
    if key.len == 0 { return false; }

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
            var v = val;
            if v[0] == '!' {
                is_neg = true;
                v = v[1..];
            }
            if v.len == 0 { return false; }
            copy_u8_32(tag_val, v);
        }
        if !f.has_tag {
            f.has_tag = true;
            f.tag_neg = is_neg;
            f.tag_empty = is_empty;
            f.tag = tag_val;
        } else if f.extra_tag_count < 4 {
            let slot = f.extra_tag_count;
            f.extra_tag_negs[slot] = is_neg;
            f.extra_tag_empties[slot] = is_empty;
            f.extra_tags[slot] = tag_val;
            f.extra_tag_count++;
        }
        return true;
    }

    if key == "team" {
        f.has_team = true;
        if val.len == 0 {
            f.team_neg = false;
            f.team_empty = true;
            f.team.clear();
            return true;
        }
        if val == "!" {
            f.team_neg = true;
            f.team_empty = true;
            f.team.clear();
            return true;
        }
        var v = val;
        if v[0] == '!' {
            f.team_neg = true;
            v = v[1..];
        } else {
            f.team_neg = false;
        }
        if v.len == 0 { return false; }
        f.team_empty = false;
        copy_u8_32(f.team, v);
        return true;
    }

    if val.len == 0 { return false; }

    if key == "name" {
        var v = val;
        if v[0] == '!' {
            f.name_neg = true;
            v = v[1..];
        } else {
            f.name_neg = false;
        }
        if v.len == 0 { return false; }
        if v[0] == '"' || v[0] == '\'' {
            let unq, ok_q = parse_quoted_string(v);
            if !ok_q || unq.len == 0 { return false; }
            f.has_name = true;
            f.name = lower_copy32(unq);
            return true;
        }
        f.has_name = true;
        f.name = lower_copy32(v);
        return true;
    }

    if key == "gamemode" || key == "m" {
        var v = val;
        if v[0] == '!' {
            f.gamemode_neg = true;
            v = v[1..];
        } else {
            f.gamemode_neg = false;
        }
        let gm, ok = parse_gamemode(v);
        if !ok { return false; }
        f.has_gamemode = true;
        f.gamemode = gm;
        return true;
    }

    if key == "type" {
        var v = val;
        if v[0] == '!' {
            f.type_neg = true;
            v = v[1..];
        } else {
            f.type_neg = false;
        }
        if v.len == 0 { return false; }
        let lc = lower_copy32(v);
        let stripped = strip_minecraft_prefix(lc);
        f.has_type = true;
        f.entity_type = lower_copy32(stripped);
        return true;
    }

    if key == "distance" {
        let hlo, lo, hhi, hi, ok = parse_f64_range(val);
        if !ok { return false; }
        f.has_dist_min = hlo;
        f.dist_min = lo;
        f.has_dist_max = hhi;
        f.dist_max = hi;
        return true;
    }

    if key == "x" {
        let v, ok = parse_f64(val);
        if !ok { return false; }
        f.has_x = true;
        f.ox = v;
        return true;
    }
    if key == "y" {
        let v, ok = parse_f64(val);
        if !ok { return false; }
        f.has_y = true;
        f.oy = v;
        return true;
    }
    if key == "z" {
        let v, ok = parse_f64(val);
        if !ok { return false; }
        f.has_z = true;
        f.oz = v;
        return true;
    }
    if key == "dx" {
        let v, ok = parse_f64(val);
        if !ok { return false; }
        f.has_dx = true;
        f.dx = v;
        return true;
    }
    if key == "dy" {
        let v, ok = parse_f64(val);
        if !ok { return false; }
        f.has_dy = true;
        f.dy = v;
        return true;
    }
    if key == "dz" {
        let v, ok = parse_f64(val);
        if !ok { return false; }
        f.has_dz = true;
        f.dz = v;
        return true;
    }

    if key == "limit" || key == "c" {
        let n, ok = parse_strict_i64(val);
        if !ok || n < 1 { return false; }
        f.has_limit = true;
        f.limit = if n > 64 { 64 } else { n as i32 };
        return true;
    }

    if key == "sort" {
        let sm = lower_copy32(val);
        if sm == "nearest" { f.sort_mode = SELECTOR_SORT_NEAREST; return true; }
        if sm == "furthest" { f.sort_mode = SELECTOR_SORT_FURTHEST; return true; }
        if sm == "arbitrary" { f.sort_mode = SELECTOR_SORT_ARBITRARY; return true; }
        if sm == "random" { f.sort_mode = SELECTOR_SORT_RANDOM; return true; }
        return false;
    }

    if key == "level" {
        let hlo, lo, hhi, hi, ok = parse_i32_range(val);
        if !ok || (hlo && lo < 0) || (hhi && hi < 0) { return false; }
        f.has_level_min = hlo;
        f.level_min = lo;
        f.has_level_max = hhi;
        f.level_max = hi;
        return true;
    }

    if key == "x_rotation" {
        let hlo, lo, hhi, hi, ok = parse_signed_f64_range(val, false);
        if !ok { return false; }
        f.has_xrot_min = hlo;
        f.xrot_min = lo;
        f.has_xrot_max = hhi;
        f.xrot_max = hi;
        return true;
    }

    if key == "y_rotation" {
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
        let part = trim_slice(inner[pos..end]);
        if part.len > 0 {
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
        }
        pos = end + 1;
    }
    return f, true;
}

fn single_tag_matches(entity: const u8[:], is_neg: bool, is_empty: bool, tag: const u8[:]) -> bool {
    if is_empty {
        let has_any = entity_tag_count(entity) > 0;
        if is_neg { return has_any; }
        return !has_any;
    }
    let matched = has_entity_tag(entity, tag);
    if is_neg { return !matched; }
    return matched;
}

fn entity_matches_tags_and_team(entity: const u8[:], f: SelectorFilter&) -> bool {
    if f.has_tag {
        if !single_tag_matches(entity, f.tag_neg, f.tag_empty, f.tag) { return false; }
        for i in f.extra_tag_count {
            if !single_tag_matches(entity, f.extra_tag_negs[i], f.extra_tag_empties[i], f.extra_tags[i]) {
                return false;
            }
        }
    }
    if f.has_team {
        let cur_team = get_entity_team(entity);
        if f.team_empty {
            let on_team = cur_team.len > 0;
            if f.team_neg {
                if !on_team { return false; }
            } else {
                if on_team { return false; }
            }
        } else {
            let matched = cur_team.len > 0 && eq_ci(cur_team, f.team);
            if f.team_neg {
                if matched { return false; }
            } else {
                if !matched { return false; }
            }
        }
    }
    return true;
}

fn player_matches_filter(p: player::Player&, f: SelectorFilter&, ox: f64, oy: f64, oz: f64) -> bool {
    if !p.online { return false; }
    if f.has_type {
        let is_player = f.entity_type == "player";
        if f.type_neg {
            if is_player { return false; }
        } else {
            if !is_player { return false; }
        }
    }
    if f.has_name {
        let matched = eq_ci(p.username, f.name);
        if f.name_neg {
            if matched { return false; }
        } else {
            if !matched { return false; }
        }
    }
    if f.has_gamemode {
        let matched = p.gamemode == f.gamemode;
        if f.gamemode_neg {
            if matched { return false; }
        } else {
            if !matched { return false; }
        }
    }
    if !entity_matches_tags_and_team(p.username, f) { return false; }
    if f.has_level_min && p.xp_state.level < f.level_min { return false; }
    if f.has_level_max && p.xp_state.level > f.level_max { return false; }
    if !pos_in_selector_box(p.x, p.y, p.z, ox, oy, oz, f) { return false; }
    if !rot_matches_filter(p.yaw, p.pitch, f) { return false; }
    if f.has_dist_min || f.has_dist_max {
        let dx = p.x - ox;
        let dy = p.y - oy;
        let dz = p.z - oz;
        let d = sqrt(dx * dx + dy * dy + dz * dz);
        if f.has_dist_min && d < f.dist_min { return false; }
        if f.has_dist_max && d > f.dist_max { return false; }
    }
    return true;
}

fn deterministic_pick_index(sender: const u8[:], count: i64) -> i64 {
    if count <= 1 { return 0; }
    var h: u64 = 1469598103934665603;
    for i in sender.len {
        h = (h ^ sender[i]) * 1099511628211;
    }
    return (h % (count as u64)) as i64;
}

// Resolve a selector (@p, @a, @r, @s, @e, @n with optional args) or username using explicit origin.
fn resolve_targets_at(
    pmgr:   player::Manager&,
    sender: const u8[:],
    token:  const u8[:],
    base_x: f64,
    base_y: f64,
    base_z: f64,
) -> TargetList, bool {
    var out = TargetList {};
    if token.len == 0 { return out, false; }

    if token[0] != '@' {
        let idx = find_player_ci(pmgr, token);
        if idx >= 0 { out.indices.push(idx); }
        return out, true;
    }

    let f, ok = parse_selector(token);
    if !ok { return out, false; }

    var ox = base_x;
    var oy = base_y;
    var oz = base_z;
    if f.has_x { ox = f.ox; }
    if f.has_y { oy = f.oy; }
    if f.has_z { oz = f.oz; }

    if f.kind == 's' {
        let sidx = find_player_ci(pmgr, sender);
        if sidx >= 0 && player_matches_filter(pmgr.players[sidx], f, ox, oy, oz) {
            out.indices.push(sidx);
        }
        return out, true;
    }

    // Collect all matching online players + their squared distance to origin.
    var cand_idx:   i64[..64] = [];
    var cand_dist2: f64[..64] = [];
    for i in pmgr.players.len {
        if !player_matches_filter(pmgr.players[i], f, ox, oy, oz) { continue; }
        if cand_idx.len >= 64 { break; }
        let dx = pmgr.players[i].x - ox;
        let dy = pmgr.players[i].y - oy;
        let dz = pmgr.players[i].z - oz;
        cand_idx.push(i);
        cand_dist2.push(dx * dx + dy * dy + dz * dz);
    }

    if cand_idx.len == 0 { return out, true; }

    // Determine effective sort mode & limit.
    var sort_m = f.sort_mode;
    if sort_m == SELECTOR_SORT_DEFAULT {
        if f.kind == 'p' || f.kind == 'n' {
            sort_m = SELECTOR_SORT_NEAREST;
        } else if f.kind == 'r' {
            sort_m = SELECTOR_SORT_RANDOM;
        } else {
            sort_m = SELECTOR_SORT_ARBITRARY;
        }
    }

    if sort_m == SELECTOR_SORT_NEAREST || sort_m == SELECTOR_SORT_FURTHEST {
        var i: i64 = 1;
        while i < cand_idx.len {
            let ki = cand_idx[i];
            let kd = cand_dist2[i];
            var j = i - 1;
            while j >= 0 {
                let swap = if sort_m == SELECTOR_SORT_NEAREST {
                    cand_dist2[j] > kd
                } else {
                    cand_dist2[j] < kd
                };
                if !swap { break; }
                cand_idx[j + 1] = cand_idx[j];
                cand_dist2[j + 1] = cand_dist2[j];
                j--;
            }
            cand_idx[j + 1] = ki;
            cand_dist2[j + 1] = kd;
            i++;
        }
    } else if sort_m == SELECTOR_SORT_RANDOM && cand_idx.len > 1 {
        let pick = deterministic_pick_index(sender, cand_idx.len);
        if pick != 0 {
            let tmp = cand_idx[0];
            cand_idx[0] = cand_idx[pick];
            cand_idx[pick] = tmp;
        }
    }

    var max_out = cand_idx.len;
    if f.has_limit {
        if f.limit < max_out { max_out = f.limit; }
    } else if f.kind == 'p' || f.kind == 'r' || f.kind == 'n' {
        if max_out > 1 { max_out = 1; }
    }

    for i in max_out {
        out.indices.push(cand_idx[i]);
    }
    return out, true;
}

// Resolve a selector (@p, @a, @r, @s, @e, @n with optional args) or username into 0..N player indices.
// Returns (TargetList, selector_valid). selector_valid is false only on malformed @selector syntax.
fn resolve_targets(pmgr: player::Manager&, sender: const u8[:], token: const u8[:]) -> TargetList, bool {
    let sx, sy, sz = sender_pos(pmgr, sender);
    return resolve_targets_at(pmgr, sender, token, sx, sy, sz);
}
