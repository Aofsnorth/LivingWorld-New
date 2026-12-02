// Built-in server command parser, quoted tokenizer, relative coordinates,
// command aliases, RBAC guard, and structured action dispatcher.
//
// Invariants:
// - `parse_strict_i64` and `parse_f64` reject overflow, empty inputs, and trailing garbage;
//   never panic on malformed numeric tokens.
// - `parse_coord_f64` and `parse_coord_f64_centered` enforce `[-MAX_COORD_F64, MAX_COORD_F64]`
//   world bounds and apply Java 26.3 +0.5 block-center adjustment only to absolute integer X/Z.
namespace command;

import std;
import math;
import core.version;
import core.config;
import gameplay.permission;
import gameplay.experience;
import gameplay.item;
import gameplay.blocks;
import world.world;
import world.weather;
import entity.player;

import command.parser_types;

fn parse_strict_i64(tok: const u8[:]) -> i64, bool {
    if tok.len == 0 { return 0, false; }
    var i: i64 = 0;
    var neg = false;
    if tok[0] == '-' {
        neg = true;
        i = 1;
    } else if tok[0] == '+' {
        i = 1;
    }
    if i >= tok.len { return 0, false; }
    var acc: i64 = 0;
    while i < tok.len {
        let c = tok[i];
        if c < '0' || c > '9' { return 0, false; }
        let d: i64 = c - '0';
        if acc > MAX_I64_DIV10 || (acc == MAX_I64_DIV10 && d > 7) { return 0, false; }
        acc = acc * 10 + d;
        i++;
    }
    return if neg { -acc } else { acc }, true;
}

// Strict floating-point parser supporting optional sign and fractional decimal part.
fn parse_f64(tok: const u8[:]) -> f64, bool {
    if tok.len == 0 { return 0.0, false; }
    var i: i64 = 0;
    var neg = false;
    if tok[0] == '-' {
        neg = true;
        i = 1;
    } else if tok[0] == '+' {
        i = 1;
    }
    if i >= tok.len { return 0.0, false; }
    var int_part:  f64 = 0.0;
    var frac_part: f64 = 0.0;
    var frac_div:  f64 = 1.0;
    var seen_dot = false;
    var digits: i32 = 0;
    while i < tok.len {
        let c = tok[i];
        if c == '.' && !seen_dot {
            seen_dot = true;
        } else if c >= '0' && c <= '9' {
            let d = (c - '0') as f64;
            if !seen_dot {
                if int_part > 1000000000000.0 { return 0.0, false; }
                int_part = int_part * 10.0 + d;
            } else {
                frac_div *= 10.0;
                frac_part += d / frac_div;
            }
            digits++;
        } else {
            return 0.0, false;
        }
        i++;
    }
    if digits == 0 { return 0.0, false; }
    let val = int_part + frac_part;
    return if neg { -val } else { val }, true;
}

// Parse absolute ("64.5") or relative ("~", "~-2.5") floating coordinate within world bounds.
fn parse_coord_f64(tok: const u8[:], base: f64) -> f64, bool {
    if tok.len == 0 { return 0.0, false; }
    var v: f64 = 0.0;
    if tok[0] == '~' {
        if tok.len == 1 {
            v = base;
        } else {
            let d, ok = parse_f64(tok[1..]);
            if !ok { return 0.0, false; }
            v = base + d;
        }
    } else {
        let parsed, ok = parse_f64(tok);
        if !ok { return 0.0, false; }
        v = parsed;
    }
    if v < -MAX_COORD_F64 || v > MAX_COORD_F64 { return 0.0, false; }
    return v, true;
}

// Parse X/Z coordinate with Vanilla 26.3 block-center adjustment (+0.5 for absolute integers without decimal point).
fn parse_coord_f64_centered(tok: const u8[:], base: f64) -> f64, bool {
    let v, ok = parse_coord_f64(tok, base);
    if !ok { return 0.0, false; }
    if tok[0] != '~' {
        var has_dot = false;
        for i in tok.len {
            if tok[i] == '.' {
                has_dot = true;
                break;
            }
        }
        if !has_dot {
            let centered = v + 0.5;
            if centered < -MAX_COORD_F64 || centered > MAX_COORD_F64 { return 0.0, false; }
            return centered, true;
        }
    }
    return v, true;
}

// Parse absolute ("64") or relative ("~", "~3") block integer coordinate within world bounds.
fn parse_coord_int(tok: const u8[:], base: f64) -> i32, bool {
    if tok.len == 0 { return 0, false; }
    if tok[0] == '~' {
        var v = base;
        if tok.len > 1 {
            let d, ok = parse_f64(tok[1..]);
            if !ok { return 0, false; }
            v = base + d;
        }
        if v < -MAX_COORD_F64 || v > MAX_COORD_F64 { return 0, false; }
        return floor(v) as i32, true;
    }
    let n, ok = parse_strict_i64(tok);
    if !ok || n < -MAX_COORD_INT || n > MAX_COORD_INT { return 0, false; }
    return n as i32, true;
}

fn parse_gamemode(tok: const u8[:]) -> i32, bool {
    let lc = lower_copy32(tok);
    if lc == "survival" || lc == "s" || lc == "0" { return 0, true; }
    if lc == "creative" || lc == "c" || lc == "1" { return 1, true; }
    if lc == "adventure" || lc == "a" || lc == "2" { return 2, true; }
    if lc == "spectator" || lc == "sp" || lc == "3" { return 3, true; }
    return 0, false;
}

fn parse_time_ticks(tok: const u8[:]) -> i64, bool {
    let lc = lower_copy32(tok);
    if lc == "day" { return 1000, true; }
    if lc == "noon" { return 6000, true; }
    if lc == "night" { return 13000, true; }
    if lc == "midnight" { return 18000, true; }
    let n, ok = parse_strict_i64(tok);
    if !ok || n < 0 { return 0, false; }
    return n % 24000, true;
}

fn resolve_block_name(raw: const u8[:]) -> u16, bool {
    let lc = lower_copy96(raw);
    if lc == "air" || lc == "minecraft:air" { return blocks::AIR, true; }
    let bid = blocks::id_by_name(lc);
    if bid == blocks::AIR { return blocks::AIR, false; }
    return bid, true;
}

fn is_summonable_mob(name: const u8[:]) -> bool {
    return name == "pig" || name == "cow" || name == "chicken" || name == "sheep"
        || name == "creeper" || name == "zombie" || name == "skeleton" || name == "spider"
        || name == "enderman" || name == "villager" || name == "wolf" || name == "horse"
        || name == "slime" || name == "blaze" || name == "ghast" || name == "iron_golem"
        || name == "witch" || name == "drowned" || name == "husk" || name == "stray"
        || name == "wither_skeleton" || name == "piglin" || name == "bee" || name == "fox"
        || name == "zombie_villager" || name == "bogged" || name == "cave_spider"
        || name == "magma_cube" || name == "phantom" || name == "zombified_piglin";
}

fn parse_difficulty(tok: const u8[:]) -> i32, bool {
    let lc = lower_copy32(tok);
    if lc == "peaceful" || lc == "p" || lc == "0" { return 0, true; }
    if lc == "easy" || lc == "e" || lc == "1" { return 1, true; }
    if lc == "normal" || lc == "n" || lc == "2" { return 2, true; }
    if lc == "hard" || lc == "h" || lc == "3" { return 3, true; }
    return 2, false;
}

fn difficulty_name(diff: i32) -> const u8[:] {
    return match diff {
        0 => "peaceful",
        1 => "easy",
        2 => "normal",
        3 => "hard",
        _ => "normal",
    };
}

fn strip_minecraft_prefix(s: const u8[:]) -> const u8[:] {
    if s.len > 10 && s[0..10] == "minecraft:" { return s[10..]; }
    return s;
}

// =============================================================================
// Java 26.3 (Protocol 777) Brigadier Typed Argument Parsers
// =============================================================================

const DEG_TO_RAD_CMD: f64 = 0.017453292519943295;
const RAD_TO_DEG_CMD: f64 = 57.29577951308232;

// Strict Brigadier BoolArgumentType: only lowercase "true" or "false".
fn parse_bool(tok: const u8[:]) -> bool, bool {
    if tok == "true" { return true, true; }
    if tok == "false" { return false, true; }
    return false, false;
}

// Brigadier IntegerArgumentType with inclusive [min_val, max_val] bounds.
fn parse_i32_bounded(tok: const u8[:], min_val: i32, max_val: i32) -> i32, bool {
    let n, ok = parse_strict_i64(tok);
    if !ok || n < min_val || n > max_val { return 0, false; }
    return n as i32, true;
}

fn parse_i64_bounded(tok: const u8[:], min_val: i64, max_val: i64) -> i64, bool {
    let n, ok = parse_strict_i64(tok);
    if !ok || n < min_val || n > max_val { return 0, false; }
    return n, true;
}

// Brigadier FloatArgumentType / DoubleArgumentType with inclusive [min_val, max_val] bounds.
fn parse_f32_bounded(tok: const u8[:], min_val: f32, max_val: f32) -> f32, bool {
    let v, ok = parse_f64(tok);
    if !ok || v < min_val || v > max_val { return 0.0, false; }
    return v as f32, true;
}

fn parse_f64_bounded(tok: const u8[:], min_val: f64, max_val: f64) -> f64, bool {
    let v, ok = parse_f64(tok);
    if !ok || v < min_val || v > max_val { return 0.0, false; }
    return v, true;
}

// Vanilla Java 26.3 ResourceLocation ([namespace:]path).
struct ResourceLocation {
    ns:   u8[..32] = "",
    path: u8[..64] = "",
}

fn is_valid_rl_ns_char(c: u8) -> bool {
    return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.';
}

fn is_valid_rl_path_char(c: u8) -> bool {
    return is_valid_rl_ns_char(c) || c == '/';
}

fn copy_u8_32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn copy_u8_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn copy_u8_96(dst: u8[..96]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 96 { src.len } else { 96 };
    for i in n { dst.push(src[i]); }
}

fn parse_resource_location(tok: const u8[:]) -> ResourceLocation, bool {
    var out = ResourceLocation {};
    if tok.len == 0 { return out, false; }
    var colon_idx: i64 = -1;
    for i in tok.len {
        if tok[i] == ':' {
            if colon_idx >= 0 { return out, false; }
            colon_idx = i;
        }
    }
    let ns_slice:   const u8[:] = if colon_idx > 0 { tok[..colon_idx] } else { "minecraft" };
    let path_slice: const u8[:] = if colon_idx >= 0 { tok[colon_idx + 1..] } else { tok };
    if ns_slice.len == 0 || ns_slice.len > 32 || path_slice.len == 0 || path_slice.len > 64 {
        return out, false;
    }
    for i in ns_slice.len {
        if !is_valid_rl_ns_char(ns_slice[i]) { return out, false; }
    }
    for i in path_slice.len {
        if !is_valid_rl_path_char(path_slice[i]) { return out, false; }
    }
    copy_u8_32(out.ns, ns_slice);
    copy_u8_64(out.path, path_slice);
    return out, true;
}

// Parse local coordinate offset ("^" -> 0.0, "^-2.5" -> -2.5).
fn parse_caret_offset(tok: const u8[:]) -> f64, bool {
    if tok.len == 0 || tok[0] != '^' { return 0.0, false; }
    if tok.len == 1 { return 0.0, true; }
    return parse_f64(tok[1..]);
}

// Vanilla Java 26.3 LocalCoordinates.getPosition(^left ^up ^forwards).
fn parse_local_vec3(
    tx:        const u8[:],
    ty:        const u8[:],
    tz:        const u8[:],
    bx:        f64,
    by:        f64,
    bz:        f64,
    yaw_deg:   f32,
    pitch_deg: f32,
) -> f64, f64, f64, bool {
    let left_amt, ok_l = parse_caret_offset(tx);
    let up_amt, ok_u = parse_caret_offset(ty);
    let fwd_amt, ok_f = parse_caret_offset(tz);
    if !ok_l || !ok_u || !ok_f { return 0.0, 0.0, 0.0, false; }

    let yaw_r = (yaw_deg + 90.0) * DEG_TO_RAD_CMD;
    let pitch_r = (-pitch_deg) * DEG_TO_RAD_CMD;
    let pitch_up_r = (-pitch_deg + 90.0) * DEG_TO_RAD_CMD;

    let f = cos(yaw_r);
    let f1 = sin(yaw_r);
    let f2 = cos(pitch_r);
    let f3 = sin(pitch_r);
    let f4 = cos(pitch_up_r);
    let f5 = sin(pitch_up_r);

    // Forward & Up unit vectors
    let fx = f * f2;
    let fy = f3;
    let fz = f1 * f2;

    let ux = f * f4;
    let uy = f5;
    let uz = f1 * f4;

    // Left = up x forward = -(forward x up)
    let lx = uy * fz - uz * fy;
    let ly = uz * fx - ux * fz;
    let lz = ux * fy - uy * fx;

    let rx = bx + fx * fwd_amt + ux * up_amt + lx * left_amt;
    let ry = by + fy * fwd_amt + uy * up_amt + ly * left_amt;
    let rz = bz + fz * fwd_amt + uz * up_amt + lz * left_amt;
    if rx < -MAX_COORD_F64 || rx > MAX_COORD_F64 || ry < -MAX_COORD_F64 || ry > MAX_COORD_F64 || rz < -MAX_COORD_F64 || rz > MAX_COORD_F64 {
        return 0.0, 0.0, 0.0, false;
    }
    return rx, ry, rz, true;
}

// Unified Brigadier Vec3 coordinate parser: supports absolute, relative (~), and local (^).
// Rejects mixing local (^) with world (absolute or ~) coordinates per Java 26.3 spec.
fn parse_vec3_coords(
    tx:        const u8[:],
    ty:        const u8[:],
    tz:        const u8[:],
    bx:        f64,
    by:        f64,
    bz:        f64,
    yaw_deg:   f32,
    pitch_deg: f32,
    center_xz: bool,
) -> f64, f64, f64, bool {
    if tx.len == 0 || ty.len == 0 || tz.len == 0 { return 0.0, 0.0, 0.0, false; }
    let c0 = tx[0] == '^';
    let c1 = ty[0] == '^';
    let c2 = tz[0] == '^';
    if c0 || c1 || c2 {
        if !(c0 && c1 && c2) { return 0.0, 0.0, 0.0, false; }
        return parse_local_vec3(tx, ty, tz, bx, by, bz, yaw_deg, pitch_deg);
    }
    var rx: f64 = 0.0;
    var ox = false;
    var rz: f64 = 0.0;
    var oz = false;
    if center_xz {
        rx, ox = parse_coord_f64_centered(tx, bx);
        rz, oz = parse_coord_f64_centered(tz, bz);
    } else {
        rx, ox = parse_coord_f64(tx, bx);
        rz, oz = parse_coord_f64(tz, bz);
    }
    let ry, oy = parse_coord_f64(ty, by);
    if !ox || !oy || !oz { return 0.0, 0.0, 0.0, false; }
    return rx, ry, rz, true;
}

// Parse a Brigadier StringArgumentType (quoted "..." or '...' with escapes, or unquoted word).
