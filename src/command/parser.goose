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
}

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

// Split raw command text on whitespace while honoring "double quotes" for multi-word arguments.
fn tokenize_args(line: const u8[:]) -> ArgList {
    var out = ArgList {};
    var cur: u8[..96] = "";
    var in_quote = false;

    for i in line.len {
        let c = line[i];
        if c == '"' {
            in_quote = !in_quote;
        } else if (c == ' ' || c == '\t') && !in_quote {
            if cur.len > 0 {
                if out.tokens.len < 32 { out.tokens.push(cur); }
                cur.clear();
            }
        } else {
            if cur.len < 96 { cur.push(c); }
        }
    }
    if cur.len > 0 && out.tokens.len < 32 {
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
    if is_console { return true; }
    var node: u8[>..] = [];
    format(node, "livingworld.command.", cmd_name);
    return permission::allowed_with_level(perms, sender, node, required_level, false, default_allowed);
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
    let idx = find_player_ci(pmgr, sender);
    if idx >= 0 {
        return pmgr.players[idx].x, pmgr.players[idx].y, pmgr.players[idx].z;
    }
    return 0.0, 64.0, 0.0;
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
