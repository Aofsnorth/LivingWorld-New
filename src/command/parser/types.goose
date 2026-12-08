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

const MAX_FILL_VOLUME:   i32 = 32768;
const MAX_COORD_INT:     i64 = 30000000;
const MAX_COORD_F64:     f64 = 30000000.0;
const MAX_I64_DIV10:     i64 = 922337203685477580;
const MAX_ARG_TOKEN_LEN: i64 = 160;
const MAX_ARG_TOKENS:    i64 = 32;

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

const MAX_I18N_PARAMS: i64 = 4;

struct CommandResult {
    ok:              bool                        = true,
    request_stop:    bool                        = false,
    output:          u8[..512]                   = "",
    i18n_key:        u8[..64]                    = "",
    i18n_params:     u8[..64][..MAX_I18N_PARAMS] = [],
    i18n_int_params: i32[..MAX_I18N_PARAMS]      = [],
    extra_i18n_key:  u8[..64]                    = "",
    action:          CommandActionKind           = CommandActionKind.None,
    target_name:     u8[..32]                    = "",
    extra_text:      u8[..160]                   = "",
    arg_i32:         i32                         = 0,
    arg_i64:         i64                         = 0,
    block_id:        u16                         = 0,
    x1:              i32                         = 0,
    y1:              i32                         = 0,
    z1:              i32                         = 0,
    x2:              i32                         = 0,
    y2:              i32                         = 0,
    z2:              i32                         = 0,
    fx:              f64                         = 0.0,
    fy:              f64                         = 0.0,
    fz:              f64                         = 0.0,
    dim:             i32                         = 0,
}

struct ArgList {
    tokens: u8[..160][..32] = [],
}

fn set_out(res: CommandResult&, text: const u8[:]) {
    res.output.clear();
    let n = if text.len < 512 { text.len } else { 512 };
    for i in n { res.output.push(text[i]); }
}

fn copy_i18n64(src: const u8[:]) -> u8[..64] {
    var out: u8[..64] = "";
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { out.push(src[i]); }
    return out;
}

fn set_i18n0(res: CommandResult&, key: const u8[:]) {
    res.i18n_key = copy_i18n64(key);
    res.i18n_params.clear();
    res.i18n_int_params.clear();
}

fn set_i18n1(res: CommandResult&, key: const u8[:], p0: const u8[:]) {
    set_i18n0(res, key);
    res.i18n_params.push(copy_i18n64(p0));
}

fn set_i18n2(res: CommandResult&, key: const u8[:], p0: const u8[:], p1: const u8[:]) {
    set_i18n0(res, key);
    res.i18n_params.push(copy_i18n64(p0));
    res.i18n_params.push(copy_i18n64(p1));
}

fn set_i18n_ints(res: CommandResult&, key: const u8[:], params: const i32[:]) {
    set_i18n0(res, key);
    let count = if params.len < MAX_I18N_PARAMS { params.len } else { MAX_I18N_PARAMS };
    var arg_text: u8[>..] = [];
    for value in params[..count] {
        res.i18n_int_params.push(value);
        arg_text.clear();
        format(arg_text, value);
        res.i18n_params.push(copy_i18n64(arg_text));
    }
}

fn set_extra_i18n(res: CommandResult&, key: const u8[:]) {
    res.extra_i18n_key = copy_i18n64(key);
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
    var cur:           u8[..160] = "";
    var quote_ch:      u8        = 0;
    var bracket_depth: i32       = 0;
    var brace_depth:   i32       = 0;
    var escaped = false;
    var has_token = false;

    for i in line.len {
        let c = line[i];
        if escaped {
            if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
            escaped = false;
            has_token = true;
            continue;
        }
        if quote_ch != 0 {
            if c == '\\' {
                escaped = true;
                if bracket_depth > 0 || brace_depth > 0 {
                    if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
                }
            } else if c == quote_ch {
                if bracket_depth > 0 || brace_depth > 0 {
                    if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
                }
                quote_ch = 0;
            } else {
                if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
            }
            continue;
        }
        if c == '"' || c == '\'' {
            quote_ch = c;
            has_token = true;
            if bracket_depth > 0 || brace_depth > 0 {
                if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
            }
        } else if c == '[' {
            bracket_depth++;
            has_token = true;
            if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
        } else if c == ']' {
            if bracket_depth > 0 { bracket_depth--; }
            has_token = true;
            if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
        } else if c == '{' {
            brace_depth++;
            has_token = true;
            if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
        } else if c == '}' {
            if brace_depth > 0 { brace_depth--; }
            has_token = true;
            if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
        } else if (c == ' ' || c == '\t') && bracket_depth == 0 && brace_depth == 0 {
            if cur.len > 0 || has_token {
                if out.tokens.len < MAX_ARG_TOKENS { out.tokens.push(cur); }
                cur.clear();
                has_token = false;
            }
        } else {
            has_token = true;
            if cur.len < MAX_ARG_TOKEN_LEN { cur.push(c); }
        }
    }
    if (cur.len > 0 || has_token) && out.tokens.len < MAX_ARG_TOKENS {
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
    if lc == "tm" { return lower_copy32("teammsg"); }
    if lc == "perms" || lc == "permission" { return lower_copy32("perm"); }
    if lc == "ext" { return lower_copy32("extensions"); }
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
    set_i18n1(res, "commands.generic.error.permissions", cmd_name);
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

fn sender_dim(pmgr: player::Manager&, sender: const u8[:]) -> i32 {
    if g_exec_override.active {
        return g_exec_override.dim;
    }
    let idx = find_player_ci(pmgr, sender);
    if idx >= 0 {
        return pmgr.players[idx].dim;
    }
    return world::DIM_OVERWORLD;
}

// Strict signed integer parser with overflow guard (rejects out-of-range inputs cleanly).
