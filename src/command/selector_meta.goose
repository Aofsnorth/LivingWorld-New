// Vanilla Minecraft 26.3 target selector parser & player resolver
// Supports @p, @a, @r, @s, @e, and Java 26.3 @n (nearest single entity) with bracketed filter arguments:
//   name, gamemode, type, distance, x, y, z, dx, dy, dz, limit,
//   sort (nearest|furthest|arbitrary|random), level, tag, team, x_rotation, y_rotation.
//
// Invariants:
// - `TargetList.indices` is capped at 64 entries (`i64[..64]`).
// - `SelectorMetaStore` stores entity tags and team memberships case-insensitively with 32-byte
//   inline strings; `add_entity_tag` is idempotent and `remove_entity_tag` tombstones in place.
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
