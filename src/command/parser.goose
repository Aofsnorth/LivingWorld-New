// Built-in server command parser, quoted tokenizer, relative coordinates,
// command aliases, RBAC guard, and structured action dispatcher.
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

const MAX_FILL_VOLUME: i32 = 32768;
const MAX_COORD_INT:   i64 = 30000000;
const MAX_COORD_F64:   f64 = 30000000.0;
const MAX_I64_DIV10:   i64 = 922337203685477580;

enum CommandActionKind {
    None,
    BroadcastChat,
    PrivateMessage,
    SetTime,
    SetWeather,
    SetGamemode,
    Teleport,
    KickPlayer,
    SummonMob,
    SetBlock,
    FillRegion,
    OpChange,
    GiveItem,
    EffectChange,
    XpChange,
    StopServer,
    GameRuleChange,
    DifficultyChange,
    KillTarget,
    BanPlayer,
    AdvancementChange,
    RecipeChange,
    TickChange,
    DamageTarget,
    ExecuteRun,
}

struct ExecOverride {
    active:          bool     = false,
    x:               f64      = 0.0,
    y:               f64      = 64.0,
    z:               f64      = 0.0,
    yaw:             f32      = 0.0,
    pitch:           f32      = 0.0,
    dim:             i32      = world::DIM_OVERWORLD,
    anchor_eyes:     bool     = false,
    has_perm_sender: bool     = false,
    perm_sender:     u8[..32] = "",
    perm_is_console: bool     = false,
}

var g_exec_override = ExecOverride {};

struct CommandResult {
    ok:           bool              = true,
    request_stop: bool              = false,
    output:       u8[..512]         = "",
    action:       CommandActionKind = CommandActionKind.None,
    target_name:  u8[..32]          = "",
    extra_text:   u8[..160]         = "",
    arg_i32:      i32               = 0,
    arg_i64:      i64               = 0,
    block_id:     u16               = 0,
    x1:           i32               = 0,
    y1:           i32               = 0,
    z1:           i32               = 0,
    x2:           i32               = 0,
    y2:           i32               = 0,
    z2:           i32               = 0,
    fx:           f64               = 0.0,
    fy:           f64               = 0.0,
    fz:           f64               = 0.0,
}

struct ArgList {
    tokens: u8[..96][..32] = [],
}

fn set_out(res: CommandResult&, text: const u8[:]) {
    res.output.clear();
    let n = if text.len < 512 { text.len } else { 512 };
    for i in n { res.output.push(text[i]); }
}

fn set_extra(res: CommandResult&, text: const u8[:]) {
    res.extra_text.clear();
    let n = if text.len < 160 { text.len } else { 160 };
    for i in n { res.extra_text.push(text[i]); }
}

fn set_target(res: CommandResult&, name: const u8[:]) {
    res.target_name.clear();
    let n = if name.len < 32 { name.len } else { 32 };
    for i in n { res.target_name.push(name[i]); }
}

fn ascii_lower(c: u8) -> u8 {
    return if c >= 'A' && c <= 'Z' { c + 32 } else { c };
}

fn lower_copy32(src: const u8[:]) -> u8[..32] {
    var out: u8[..32] = "";
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { out.push(ascii_lower(src[i])); }
    return out;
}

fn lower_copy96(src: const u8[:]) -> u8[..96] {
    var out: u8[..96] = "";
    let n = if src.len < 96 { src.len } else { 96 };
    for i in n { out.push(ascii_lower(src[i])); }
    return out;
}

fn eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if ascii_lower(a[i]) != ascii_lower(b[i]) { return false; }
    }
    return true;
}

// Split raw command text on whitespace while honoring "double quotes", 'single quotes'
// with backslash escapes, and keeping [...] / {...} Brigadier arguments intact as single tokens.
fn tokenize_args(line: const u8[:]) -> ArgList {
    var out = ArgList {};
    var cur:           u8[..96] = "";
    var quote_ch:      u8       = 0;
    var bracket_depth: i32      = 0;
    var brace_depth:   i32      = 0;
    var escaped = false;
    var has_token = false;

    for i in line.len {
        let c = line[i];
        if escaped {
            if cur.len < 96 { cur.push(c); }
            escaped = false;
            has_token = true;
            continue;
        }
        if quote_ch != 0 {
            if c == '\\' {
                escaped = true;
                if bracket_depth > 0 || brace_depth > 0 {
                    if cur.len < 96 { cur.push(c); }
                }
            } else if c == quote_ch {
                if bracket_depth > 0 || brace_depth > 0 {
                    if cur.len < 96 { cur.push(c); }
                }
                quote_ch = 0;
            } else {
                if cur.len < 96 { cur.push(c); }
            }
            continue;
        }
        if c == '"' || c == '\'' {
            quote_ch = c;
            has_token = true;
            if bracket_depth > 0 || brace_depth > 0 {
                if cur.len < 96 { cur.push(c); }
            }
        } else if c == '[' {
            bracket_depth++;
            has_token = true;
            if cur.len < 96 { cur.push(c); }
        } else if c == ']' {
            if bracket_depth > 0 { bracket_depth--; }
            has_token = true;
            if cur.len < 96 { cur.push(c); }
        } else if c == '{' {
            brace_depth++;
            has_token = true;
            if cur.len < 96 { cur.push(c); }
        } else if c == '}' {
            if brace_depth > 0 { brace_depth--; }
            has_token = true;
            if cur.len < 96 { cur.push(c); }
        } else if (c == ' ' || c == '\t') && bracket_depth == 0 && brace_depth == 0 {
            if cur.len > 0 || has_token {
                if out.tokens.len < 32 { out.tokens.push(cur); }
                cur.clear();
                has_token = false;
            }
        } else {
            has_token = true;
            if cur.len < 96 { cur.push(c); }
        }
    }
    if (cur.len > 0 || has_token) && out.tokens.len < 32 {
        out.tokens.push(cur);
    }
    return out;
}

fn join_args(args: ArgList&, start_idx: i64, out: u8[>..]&) {
    out.clear();
    var i = start_idx;
    while i < args.tokens.len {
        if i > start_idx { out.push(' '); }
        out.append(args.tokens[i]);
        i++;
    }
}

// Canonicalize command name and resolve Go + vanilla aliases.
fn canonical_command(raw: const u8[:]) -> u8[..32] {
    let lc = lower_copy32(raw);
    if lc == "gm" { return lower_copy32("gamemode"); }
    if lc == "teleport" { return lower_copy32("tp"); }
    if lc == "ver" { return lower_copy32("lwversion"); }
    if lc == "tell" || lc == "w" { return lower_copy32("msg"); }
    if lc == "experience" { return lower_copy32("xp"); }
    if lc == "perms" || lc == "permission" { return lower_copy32("perm"); }
    return lc;
}

fn check_perm_level(
    sender:          const u8[:],
    is_console:      bool,
    perms:           permission::Engine&,
    cmd_name:        const u8[:],
    required_level:  u8,
    default_allowed: bool,
) -> bool {
    let eff_console = if g_exec_override.active && g_exec_override.has_perm_sender {
        g_exec_override.perm_is_console
    } else {
        is_console
    };
    if eff_console { return true; }
    let eff_sender: const u8[:] = if g_exec_override.active && g_exec_override.has_perm_sender {
        g_exec_override.perm_sender
    } else {
        sender
    };
    var node: u8[>..] = [];
    format(node, "livingworld.command.", cmd_name);
    return permission::allowed_with_level(perms, eff_sender, node, required_level, false, default_allowed);
}

fn check_perm(
    sender:          const u8[:],
    is_console:      bool,
    perms:           permission::Engine&,
    cmd_name:        const u8[:],
    default_allowed: bool,
) -> bool {
    let req_lvl = if default_allowed { permission::OP_LEVEL_NONE } else { permission::OP_LEVEL_OWNER };
    return check_perm_level(sender, is_console, perms, cmd_name, req_lvl, default_allowed);
}

fn deny(res: CommandResult&, cmd_name: const u8[:]) -> CommandResult {
    res.ok = false;
    var buf: u8[>..] = [];
    format(buf, "Permission denied: livingworld.command.", cmd_name);
    set_out(res, buf);
    return res;
}

fn fail_cmd(res: CommandResult&, msg: const u8[:]) -> bool {
    res.ok = false;
    set_out(res, msg);
    return true;
}

fn find_player_ci(pmgr: player::Manager&, name: const u8[:]) -> i64 {
    let exact = player::find_by_name(pmgr, name);
    if exact >= 0 { return exact; }
    for i in pmgr.players.len {
        if pmgr.players[i].online && eq_ci(pmgr.players[i].username, name) {
            return i;
        }
    }
    return -1;
}

// Resolve a player target token supporting standard Minecraft selectors (@s, @p, @r)
// and case-insensitive username matching.
fn resolve_target_player(pmgr: player::Manager&, sender: const u8[:], token: const u8[:]) -> i64 {
    if token == "@s" || token == "@S" {
        return find_player_ci(pmgr, sender);
    }
    if token == "@p" || token == "@P" {
        let sx, sy, sz = sender_pos(pmgr, sender);
        var best_idx:   i64 = -1;
        var best_dist2: f64 = 1.0e30;
        for i in pmgr.players.len {
            if !pmgr.players[i].online { continue; }
            let dx = pmgr.players[i].x - sx;
            let dy = pmgr.players[i].y - sy;
            let dz = pmgr.players[i].z - sz;
            let d2 = dx * dx + dy * dy + dz * dz;
            if d2 < best_dist2 {
                best_dist2 = d2;
                best_idx = i;
            }
        }
        return best_idx;
    }
    if token == "@r" || token == "@R" {
        for i in pmgr.players.len {
            if pmgr.players[i].online { return i; }
        }
        return -1;
    }
    return find_player_ci(pmgr, token);
}

fn sender_pos(pmgr: player::Manager&, sender: const u8[:]) -> f64, f64, f64 {
    if g_exec_override.active {
        return g_exec_override.x, g_exec_override.y, g_exec_override.z;
    }
    let idx = find_player_ci(pmgr, sender);
    if idx >= 0 {
        return pmgr.players[idx].x, pmgr.players[idx].y, pmgr.players[idx].z;
    }
    return 0.0, 64.0, 0.0;
}

fn sender_rot(pmgr: player::Manager&, sender: const u8[:]) -> f32, f32 {
    if g_exec_override.active {
        return g_exec_override.yaw, g_exec_override.pitch;
    }
    let idx = find_player_ci(pmgr, sender);
    if idx >= 0 {
        return pmgr.players[idx].yaw, pmgr.players[idx].pitch;
    }
    return 0.0, 0.0;
}

// Strict signed integer parser with overflow guard (rejects out-of-range inputs cleanly).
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
    while pos < s.len && (s[pos] == ' ' || s[pos] == '\t' || s[pos] == '\r' || s[pos] == '\n') {
        pos++;
    }
}

fn parse_snbt_quoted(s: const u8[:], pos: i64&) -> bool {
    if pos >= s.len || (s[pos] != '"' && s[pos] != '\'') { return false; }
    let q = s[pos];
    pos++;
    while pos < s.len {
        let c = s[pos];
        if c == '\\' {
            pos += 2;
            if pos > s.len { return false; }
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
    let start = pos;
    while pos < s.len && is_brigadier_unquoted_char(s[pos]) {
        pos++;
    }
    return start, pos;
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
    } else if suffix == 's' {
        let v, ok = parse_strict_i64(body);
        if ok && v >= -32768 && v <= 32767 { return SnbtKind.Short; }
    } else if suffix == 'l' {
        let _, ok = parse_strict_i64(body);
        if ok { return SnbtKind.Long; }
    } else if suffix == 'f' {
        let _, ok = parse_f64(body);
        if ok { return SnbtKind.Float; }
    } else if suffix == 'd' {
        let _, ok = parse_f64(body);
        if ok { return SnbtKind.Double; }
    } else {
        let v, ok_i = parse_strict_i64(tok);
        if ok_i && v >= -2147483648 && v <= 2147483647 { return SnbtKind.Int; }
        let _, ok_f = parse_f64(tok);
        if ok_f { return SnbtKind.Double; }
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
    if depth > 32 { return SnbtKind.Invalid, false; }
    skip_snbt_ws(s, pos);
    if pos >= s.len { return SnbtKind.Invalid, false; }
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
    return classify_snbt_scalar(s[ts..te]), true;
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
        var pcount: i32 = 0;
        var closed = false;
        while pos < tok.len {
            if tok[pos] == ']' {
                closed = true;
                pos++;
                break;
            }
            var eq_pos: i64 = -1;
            var seg_end = pos;
            while seg_end < tok.len && tok[seg_end] != ',' && tok[seg_end] != ']' {
                if tok[seg_end] == '=' && eq_pos < 0 { eq_pos = seg_end; }
                seg_end++;
            }
            if eq_pos <= pos || eq_pos >= seg_end - 1 { return out, false; }
            pcount++;
            if seg_end < tok.len && tok[seg_end] == ',' {
                pos = seg_end + 1;
            } else {
                pos = seg_end;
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
        if iid == item::ITEM_AIR && rl.path != "air" { return out, false; }
        out.item_id = iid;
    }
    if pos < tok.len && tok[pos] == '[' {
        var bdepth: i32 = 0;
        var cdepth: i32 = 0;
        var qch:    u8  = 0;
        var esc = false;
        var i = pos;
        while i < tok.len {
            let ch = tok[i];
            if esc {
                esc = false;
            } else if qch != 0 {
                if ch == '\\' { esc = true; }
                else if ch == qch { qch = 0; }
            } else if ch == '"' || ch == '\'' {
                qch = ch;
            } else if ch == '[' {
                bdepth++;
            } else if ch == ']' {
                bdepth--;
                if bdepth < 0 { return out, false; }
                if bdepth == 0 && cdepth == 0 {
                    i++;
                    break;
                }
            } else if ch == '{' {
                cdepth++;
            } else if ch == '}' {
                cdepth--;
                if cdepth < 0 { return out, false; }
            }
            i++;
        }
        if bdepth != 0 || cdepth != 0 || qch != 0 || i != tok.len { return out, false; }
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
