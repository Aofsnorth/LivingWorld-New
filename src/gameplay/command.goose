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
}

struct CommandResult {
    ok:           bool              = true,
    request_stop: bool              = false,
    output:       u8[..160]         = "",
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
    let n = if text.len < 160 { text.len } else { 160 };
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

fn check_perm(
    sender:          const u8[:],
    is_console:      bool,
    perms:           permission::Engine&,
    cmd_name:        const u8[:],
    default_allowed: bool,
) -> bool {
    if is_console { return true; }
    var node: u8[>..] = [];
    format(node, "livingworld.command.", cmd_name);
    return permission::allowed(perms, sender, node, false, default_allowed);
}

fn deny(res: CommandResult&, cmd_name: const u8[:]) -> CommandResult {
    res.ok = false;
    var buf: u8[>..] = [];
    format(buf, "Permission denied: livingworld.command.", cmd_name);
    set_out(res, buf);
    return res;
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
        || name == "magma_cube" || name == "phantom";
}

fn strip_minecraft_prefix(s: const u8[:]) -> const u8[:] {
    if s.len > 10 && s[0..10] == "minecraft:" { return s[10..]; }
    return s;
}

fn dispatch(
    sender:     const u8[:],
    is_console: bool,
    raw_line:   const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
) -> CommandResult {
    var res = CommandResult {};
    var line = config::trim_ws(raw_line);
    if line.len == 0 { return res; }
    if line[0] == '/' { line = line[1..]; }

    var args = tokenize_args(line);
    if args.tokens.len == 0 { return res; }

    let cmd = canonical_command(args.tokens[0]);
    let nargs = args.tokens.len - 1;

    // --- /help ----------------------------------------------------------------------
    if cmd == "help" {
        if !check_perm(sender, is_console, perms, "help", true) { return deny(res, "help"); }
        if is_console || permission::is_op(perms, sender) {
            set_out(res, "Commands: /help /list /lwversion /msg /me /say /gamemode /tp /give /time /weather /summon /setblock /fill /xp /effect /op /deop /ops /kick /perm /stop");
        } else {
            set_out(res, "Commands: /help /list /lwversion /msg /me");
        }
        return res;
    }

    // --- /lwversion (alias: /ver) ---------------------------------------------------
    if cmd == "lwversion" {
        if !check_perm(sender, is_console, perms, "lwversion", true) { return deny(res, "lwversion"); }
        let cur = version::current();
        var buf: u8[>..] = [];
        format(
            buf,
            "LivingWorld ",
            cur.label,
            " (Java ",
            cur.java_protocol,
            " [",
            cur.java_builds,
            "], Bedrock ",
            cur.bedrock_protocol,
            " [",
            cur.bedrock_builds,
            "])",
        );
        set_out(res, buf);
        return res;
    }

    // --- /list ----------------------------------------------------------------------
    if cmd == "list" {
        if !check_perm(sender, is_console, perms, "list", true) { return deny(res, "list"); }
        let cnt = player::online_count(pmgr);
        var buf: u8[>..] = [];
        format(buf, cnt, " player(s) online: ");
        var first = true;
        for p in pmgr.players {
            if !p.online { continue; }
            if !first { buf.append(", "); }
            buf.append(p.username);
            first = false;
        }
        if first { buf.append("none"); }
        set_out(res, buf);
        return res;
    }

    // --- /stop ----------------------------------------------------------------------
    if cmd == "stop" {
        if !check_perm(sender, is_console, perms, "stop", false) { return deny(res, "stop"); }
        res.request_stop = true;
        res.action = CommandActionKind.StopServer;
        set_out(res, "Stopping LivingWorld server...");
        return res;
    }

    // --- /time ----------------------------------------------------------------------
    if cmd == "time" {
        if !check_perm(sender, is_console, perms, "time", false) { return deny(res, "time"); }
        if nargs == 0 {
            var buf: u8[>..] = [];
            format(buf, "Current daytime: ", w.daytime);
            set_out(res, buf);
            return res;
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "query" {
            var buf: u8[>..] = [];
            format(buf, "Current daytime: ", w.daytime);
            set_out(res, buf);
            return res;
        }
        if sub == "add" {
            if nargs < 2 {
                res.ok = false;
                set_out(res, "Usage: /time add <ticks>");
                return res;
            }
            let delta, ok = parse_strict_i64(args.tokens[2]);
            if !ok {
                res.ok = false;
                set_out(res, "Invalid tick amount");
                return res;
            }
            var next = (w.daytime + delta) % 24000;
            if next < 0 { next += 24000; }
            w.daytime = next;
            res.action = CommandActionKind.SetTime;
            res.arg_i64 = w.daytime;
            var buf: u8[>..] = [];
            format(buf, "Time is now ", w.daytime);
            set_out(res, buf);
            return res;
        }
        // Accept both "/time set <val>" and shorthand "/time <val>".
        var val_tok: u8[..96] = args.tokens[1];
        if sub == "set" {
            if nargs < 2 {
                res.ok = false;
                set_out(res, "Usage: /time set <day|noon|night|midnight|ticks>");
                return res;
            }
            val_tok = args.tokens[2];
        }
        let ticks, ok = parse_time_ticks(val_tok);
        if !ok {
            res.ok = false;
            set_out(res, "Usage: /time set <day|noon|night|midnight|ticks>");
            return res;
        }
        w.daytime = ticks;
        res.action = CommandActionKind.SetTime;
        res.arg_i64 = w.daytime;
        var buf: u8[>..] = [];
        format(buf, "Set time to ", w.daytime);
        set_out(res, buf);
        return res;
    }

    // --- /weather -------------------------------------------------------------------
    if cmd == "weather" {
        if !check_perm(sender, is_console, perms, "weather", false) { return deny(res, "weather"); }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /weather <clear|rain|thunder>");
            return res;
        }
        let mode = lower_copy32(args.tokens[1]);
        if mode == "clear" || mode == "sun" || mode == "sunny" {
            weather::set_phase(w.weather_state, weather::Phase.Clear, 12000);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 0;
            set_out(res, "Weather set to clear");
        } else if mode == "rain" || mode == "rainy" {
            weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 1;
            set_out(res, "Weather set to rain");
        } else if mode == "thunder" || mode == "storm" || mode == "thunderstorm" {
            weather::set_phase(w.weather_state, weather::Phase.Thunder, 4000);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 2;
            set_out(res, "Weather set to thunder");
        } else {
            res.ok = false;
            set_out(res, "Usage: /weather <clear|rain|thunder>");
        }
        return res;
    }

    // --- /gamemode (alias: /gm) -----------------------------------------------------
    if cmd == "gamemode" {
        if !check_perm(sender, is_console, perms, "gamemode", false) { return deny(res, "gamemode"); }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /gamemode <survival|creative|adventure|spectator> [player]");
            return res;
        }
        let gm, ok_gm = parse_gamemode(args.tokens[1]);
        if !ok_gm {
            res.ok = false;
            set_out(res, "Unknown gamemode (use survival/s/0, creative/c/1, adventure/a/2, spectator/sp/3)");
            return res;
        }
        let target: const u8[:] = if nargs >= 2 { args.tokens[2] } else { sender };
        let pidx = find_player_ci(pmgr, target);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        pmgr.players[pidx].gamemode = gm;
        res.action = CommandActionKind.SetGamemode;
        set_target(res, pmgr.players[pidx].username);
        res.arg_i32 = gm;
        var buf: u8[>..] = [];
        format(buf, "Set gamemode of ", pmgr.players[pidx].username, " to ", gm);
        set_out(res, buf);
        return res;
    }

    // --- /tp (alias: /teleport) -----------------------------------------------------
    if cmd == "tp" {
        if !check_perm(sender, is_console, perms, "tp", false) { return deny(res, "tp"); }
        if nargs == 1 {
            // /tp <targetPlayer> (teleport sender to target)
            let sidx = find_player_ci(pmgr, sender);
            let tidx = find_player_ci(pmgr, args.tokens[1]);
            if sidx < 0 || tidx < 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return res;
            }
            let tx = pmgr.players[tidx].x;
            let ty = pmgr.players[tidx].y;
            let tz = pmgr.players[tidx].z;
            pmgr.players[sidx].x = tx;
            pmgr.players[sidx].y = ty;
            pmgr.players[sidx].z = tz;
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[sidx].username);
            res.fx = tx;
            res.fy = ty;
            res.fz = tz;
            var buf: u8[>..] = [];
            format(buf, "Teleported ", pmgr.players[sidx].username, " to ", pmgr.players[tidx].username);
            set_out(res, buf);
            return res;
        }
        if nargs == 2 {
            // /tp <player1> <player2>
            let p1 = find_player_ci(pmgr, args.tokens[1]);
            let p2 = find_player_ci(pmgr, args.tokens[2]);
            if p1 < 0 || p2 < 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return res;
            }
            let tx = pmgr.players[p2].x;
            let ty = pmgr.players[p2].y;
            let tz = pmgr.players[p2].z;
            pmgr.players[p1].x = tx;
            pmgr.players[p1].y = ty;
            pmgr.players[p1].z = tz;
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[p1].username);
            res.fx = tx;
            res.fy = ty;
            res.fz = tz;
            var buf: u8[>..] = [];
            format(buf, "Teleported ", pmgr.players[p1].username, " to ", pmgr.players[p2].username);
            set_out(res, buf);
            return res;
        }
        if nargs == 3 {
            // /tp <x> <y> <z> (teleport sender, supports float and ~ relative coords)
            let sidx = find_player_ci(pmgr, sender);
            if sidx < 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return res;
            }
            let bx = pmgr.players[sidx].x;
            let by = pmgr.players[sidx].y;
            let bz = pmgr.players[sidx].z;
            let nx, ox = parse_coord_f64(args.tokens[1], bx);
            let ny, oy = parse_coord_f64(args.tokens[2], by);
            let nz, oz = parse_coord_f64(args.tokens[3], bz);
            if !ox || !oy || !oz {
                res.ok = false;
                set_out(res, "Coordinates must be numbers or ~");
                return res;
            }
            pmgr.players[sidx].x = nx;
            pmgr.players[sidx].y = ny;
            pmgr.players[sidx].z = nz;
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[sidx].username);
            res.fx = nx;
            res.fy = ny;
            res.fz = nz;
            var buf: u8[>..] = [];
            format(buf, "Teleported ", pmgr.players[sidx].username, " to ", nx, " ", ny, " ", nz);
            set_out(res, buf);
            return res;
        }
        if nargs >= 4 {
            // /tp <player> <x> <y> <z>
            let pidx = find_player_ci(pmgr, args.tokens[1]);
            if pidx < 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return res;
            }
            let bx = pmgr.players[pidx].x;
            let by = pmgr.players[pidx].y;
            let bz = pmgr.players[pidx].z;
            let nx, ox = parse_coord_f64(args.tokens[2], bx);
            let ny, oy = parse_coord_f64(args.tokens[3], by);
            let nz, oz = parse_coord_f64(args.tokens[4], bz);
            if !ox || !oy || !oz {
                res.ok = false;
                set_out(res, "Coordinates must be numbers or ~");
                return res;
            }
            pmgr.players[pidx].x = nx;
            pmgr.players[pidx].y = ny;
            pmgr.players[pidx].z = nz;
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[pidx].username);
            res.fx = nx;
            res.fy = ny;
            res.fz = nz;
            var buf: u8[>..] = [];
            format(buf, "Teleported ", pmgr.players[pidx].username, " to ", nx, " ", ny, " ", nz);
            set_out(res, buf);
            return res;
        }
        res.ok = false;
        set_out(res, "Usage: /tp <x> <y> <z> | /tp <player> [x y z | target]");
        return res;
    }

    // --- /give ----------------------------------------------------------------------
    if cmd == "give" {
        if !check_perm(sender, is_console, perms, "give", false) { return deny(res, "give"); }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /give <player> <item> [count] | /give <item> [count]");
            return res;
        }
        var pidx:     i64      = -1;
        var item_tok: u8[..96] = "";
        var cnt_tok:  u8[..96] = "";
        if nargs == 1 {
            pidx = find_player_ci(pmgr, sender);
            item_tok = args.tokens[1];
        } else {
            let p_try = find_player_ci(pmgr, args.tokens[1]);
            if p_try >= 0 {
                pidx = p_try;
                item_tok = args.tokens[2];
                if nargs >= 3 { cnt_tok = args.tokens[3]; }
            } else {
                let direct_item = item::id_by_name(lower_copy96(args.tokens[1]));
                if direct_item != item::ITEM_AIR {
                    pidx = find_player_ci(pmgr, sender);
                    item_tok = args.tokens[1];
                    cnt_tok = args.tokens[2];
                }
            }
        }
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        let iid = item::id_by_name(lower_copy96(item_tok));
        if iid == item::ITEM_AIR {
            res.ok = false;
            set_out(res, "Unknown item name");
            return res;
        }
        var cnt: i64 = 1;
        if cnt_tok.len > 0 {
            let parsed, ok_cnt = parse_strict_i64(cnt_tok);
            if !ok_cnt {
                res.ok = false;
                set_out(res, "Invalid item count");
                return res;
            }
            cnt = parsed;
        }
        if cnt < 1 { cnt = 1; }
        if cnt > 64 { cnt = 64; }
        let _ = player::give_item(pmgr.players[pidx], item::ItemStack { item_id: iid, count: cnt as u8 });
        res.action = CommandActionKind.GiveItem;
        set_target(res, pmgr.players[pidx].username);
        res.block_id = iid;
        res.arg_i32 = cnt as i32;
        var buf: u8[>..] = [];
        format(buf, "Gave ", cnt, "x ", item_tok, " to ", pmgr.players[pidx].username);
        set_out(res, buf);
        return res;
    }

    // --- /summon --------------------------------------------------------------------
    if cmd == "summon" {
        if !check_perm(sender, is_console, perms, "summon", false) { return deny(res, "summon"); }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /summon <pig|cow|chicken|sheep|creeper|zombie|skeleton> [x y z]");
            return res;
        }
        let raw_lc = lower_copy96(args.tokens[1]);
        let short_name = strip_minecraft_prefix(raw_lc);
        if !is_summonable_mob(short_name) {
            res.ok = false;
            set_out(res, "Unknown mob (try pig, cow, chicken, sheep, creeper, zombie, skeleton)");
            return res;
        }
        var sx, sy, sz = sender_pos(pmgr, sender);
        if nargs >= 4 {
            let nx, ox = parse_coord_f64(args.tokens[2], sx);
            let ny, oy = parse_coord_f64(args.tokens[3], sy);
            let nz, oz = parse_coord_f64(args.tokens[4], sz);
            if !ox || !oy || !oz {
                res.ok = false;
                set_out(res, "Coordinates must be numbers or ~");
                return res;
            }
            sx = nx;
            sy = ny;
            sz = nz;
        }
        res.action = CommandActionKind.SummonMob;
        res.fx = sx;
        res.fy = sy;
        res.fz = sz;
        var mob_id: u8[>..] = [];
        format(mob_id, "minecraft:", short_name);
        set_extra(res, mob_id);
        var buf: u8[>..] = [];
        format(buf, "Summoned ", short_name);
        set_out(res, buf);
        return res;
    }

    // --- /setblock ------------------------------------------------------------------
    if cmd == "setblock" {
        if !check_perm(sender, is_console, perms, "setblock", false) { return deny(res, "setblock"); }
        if nargs < 4 {
            res.ok = false;
            set_out(res, "Usage: /setblock <x> <y> <z> <block>");
            return res;
        }
        let bx, by, bz = sender_pos(pmgr, sender);
        let x, ox = parse_coord_int(args.tokens[1], bx);
        let y, oy = parse_coord_int(args.tokens[2], by);
        let z, oz = parse_coord_int(args.tokens[3], bz);
        if !ox || !oy || !oz {
            res.ok = false;
            set_out(res, "Coordinates must be numbers or ~");
            return res;
        }
        let bid, ok_b = resolve_block_name(args.tokens[4]);
        if !ok_b {
            res.ok = false;
            set_out(res, "Unknown block name");
            return res;
        }
        world::set_block(w, x, y, z, bid);
        res.action = CommandActionKind.SetBlock;
        res.x1 = x;
        res.y1 = y;
        res.z1 = z;
        res.block_id = bid;
        var buf: u8[>..] = [];
        format(buf, "Set block at ", x, " ", y, " ", z);
        set_out(res, buf);
        return res;
    }

    // --- /fill ----------------------------------------------------------------------
    if cmd == "fill" {
        if !check_perm(sender, is_console, perms, "fill", false) { return deny(res, "fill"); }
        if nargs < 7 {
            res.ok = false;
            set_out(res, "Usage: /fill <x1> <y1> <z1> <x2> <y2> <z2> <block>");
            return res;
        }
        let bx, by, bz = sender_pos(pmgr, sender);
        let ax, o1 = parse_coord_int(args.tokens[1], bx);
        let ay, o2 = parse_coord_int(args.tokens[2], by);
        let az, o3 = parse_coord_int(args.tokens[3], bz);
        let cx, o4 = parse_coord_int(args.tokens[4], bx);
        let cy, o5 = parse_coord_int(args.tokens[5], by);
        let cz, o6 = parse_coord_int(args.tokens[6], bz);
        if !o1 || !o2 || !o3 || !o4 || !o5 || !o6 {
            res.ok = false;
            set_out(res, "Coordinates must be numbers or ~");
            return res;
        }
        let bid, ok_b = resolve_block_name(args.tokens[7]);
        if !ok_b {
            res.ok = false;
            set_out(res, "Unknown block name");
            return res;
        }
        let x1 = if ax < cx { ax } else { cx };
        let x2 = if ax < cx { cx } else { ax };
        let y1 = if ay < cy { ay } else { cy };
        let y2 = if ay < cy { cy } else { ay };
        let z1 = if az < cz { az } else { cz };
        let z2 = if az < cz { cz } else { az };
        let dx64 = (x2 as i64) - x1 + 1;
        let dy64 = (y2 as i64) - y1 + 1;
        let dz64 = (z2 as i64) - z1 + 1;
        if dx64 > MAX_FILL_VOLUME || dy64 > MAX_FILL_VOLUME || dz64 > MAX_FILL_VOLUME || dx64 * dy64 > MAX_FILL_VOLUME || dx64 * dy64 * dz64 > MAX_FILL_VOLUME {
            res.ok = false;
            var buf: u8[>..] = [];
            format(buf, "Too many blocks (> ", MAX_FILL_VOLUME, ")");
            set_out(res, buf);
            return res;
        }
        let vol64 = dx64 * dy64 * dz64;
        var x = x1;
        while x <= x2 {
            var y = y1;
            while y <= y2 {
                var z = z1;
                while z <= z2 {
                    world::set_block(w, x, y, z, bid);
                    z++;
                }
                y++;
            }
            x++;
        }
        res.action = CommandActionKind.FillRegion;
        res.x1 = x1;
        res.y1 = y1;
        res.z1 = z1;
        res.x2 = x2;
        res.y2 = y2;
        res.z2 = z2;
        res.block_id = bid;
        res.arg_i32 = vol64 as i32;
        var buf: u8[>..] = [];
        format(buf, "Filled ", vol64, " block(s)");
        set_out(res, buf);
        return res;
    }

    // --- /op & /deop ----------------------------------------------------------------
    if cmd == "op" || cmd == "deop" {
        if !check_perm(sender, is_console, perms, cmd, false) { return deny(res, cmd); }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /op <player> | /deop <player>");
            return res;
        }
        let target = args.tokens[1];
        let granting = cmd == "op";
        permission::set_op(perms, target, granting);
        res.action = CommandActionKind.OpChange;
        set_target(res, target);
        res.arg_i32 = if granting { 1 } else { 0 };
        var buf: u8[>..] = [];
        format(buf, if granting { "Opped " } else { "De-opped " }, target);
        set_out(res, buf);
        return res;
    }

    // --- /ops -----------------------------------------------------------------------
    if cmd == "ops" {
        if !check_perm(sender, is_console, perms, "op", false) { return deny(res, "op"); }
        var buf: u8[>..] = [];
        buf.append("Operators: ");
        var count: i32 = 0;
        for u in perms.users {
            if u.is_op {
                if count > 0 { buf.append(", "); }
                buf.append(u.username);
                count++;
            }
        }
        if count == 0 { buf.append("none"); }
        set_out(res, buf);
        return res;
    }

    // --- /kick ----------------------------------------------------------------------
    if cmd == "kick" {
        if !check_perm(sender, is_console, perms, "kick", false) { return deny(res, "kick"); }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /kick <player> [reason]");
            return res;
        }
        let pidx = find_player_ci(pmgr, args.tokens[1]);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        var reason: u8[>..] = [];
        if nargs >= 2 {
            join_args(args, 2, reason);
        } else {
            reason.append("Kicked by an operator");
        }
        res.action = CommandActionKind.KickPlayer;
        set_target(res, pmgr.players[pidx].username);
        set_extra(res, reason);
        var buf: u8[>..] = [];
        format(buf, "Kicked ", pmgr.players[pidx].username, ": ", reason);
        set_out(res, buf);
        return res;
    }

    // --- /msg (aliases: /tell, /w) --------------------------------------------------
    if cmd == "msg" {
        if !check_perm(sender, is_console, perms, "msg", true) { return deny(res, "msg"); }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /msg <player> <text>");
            return res;
        }
        let pidx = find_player_ci(pmgr, args.tokens[1]);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        var body: u8[>..] = [];
        join_args(args, 2, body);
        res.action = CommandActionKind.PrivateMessage;
        set_target(res, pmgr.players[pidx].username);
        var to_target: u8[>..] = [];
        format(to_target, "[", sender, " -> you] ", body);
        set_extra(res, to_target);
        var to_sender: u8[>..] = [];
        format(to_sender, "[you -> ", pmgr.players[pidx].username, "] ", body);
        set_out(res, to_sender);
        return res;
    }

    // --- /me ------------------------------------------------------------------------
    if cmd == "me" {
        if !check_perm(sender, is_console, perms, "me", true) { return deny(res, "me"); }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /me <action>");
            return res;
        }
        var body: u8[>..] = [];
        join_args(args, 1, body);
        var msg: u8[>..] = [];
        format(msg, "* ", sender, " ", body);
        res.action = CommandActionKind.BroadcastChat;
        set_extra(res, msg);
        set_out(res, msg);
        return res;
    }

    // --- /xp (alias: /experience) ---------------------------------------------------
    if cmd == "xp" {
        if !check_perm(sender, is_console, perms, "xp", false) { return deny(res, "xp"); }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set|query> <player> [amount[L]] [points|levels]");
            return res;
        }
        let sub = lower_copy32(args.tokens[1]);
        let pidx = find_player_ci(pmgr, args.tokens[2]);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        if sub == "query" {
            let cur = pmgr.players[pidx].xp_state;
            let orbs = experience::split_into_orbs(cur.total_xp);
            let pct = (cur.progress * 100.0) as i32;
            var buf: u8[>..] = [];
            format(
                buf,
                pmgr.players[pidx].username,
                " is at Level ",
                cur.level,
                " (",
                cur.total_xp,
                " total XP, ",
                pct,
                "% to next, ",
                orbs.len,
                " orbs)",
            );
            set_out(res, buf);
            return res;
        }
        if sub != "add" && sub != "set" {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set|query> <player> [amount[L]] [points|levels]");
            return res;
        }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set> <player> <amount[L]> [points|levels]");
            return res;
        }
        var raw_amt: const u8[:] = args.tokens[3];
        var is_levels = false;
        if raw_amt.len > 1 && (raw_amt[raw_amt.len - 1] == 'L' || raw_amt[raw_amt.len - 1] == 'l') {
            is_levels = true;
            raw_amt = raw_amt[..raw_amt.len - 1];
        }
        if nargs >= 4 {
            let unit = lower_copy32(args.tokens[4]);
            if unit.len > 0 && unit[0] == 'l' { is_levels = true; }
        }
        let val64, ok_val = parse_strict_i64(raw_amt);
        if !ok_val {
            res.ok = false;
            set_out(res, "Invalid XP amount");
            return res;
        }
        let val = val64 as i32;
        var next = pmgr.players[pidx].xp_state;
        if sub == "add" {
            if is_levels {
                next = experience::add_levels(next, val);
            } else {
                next = experience::add_points(next, val);
            }
        } else {
            let clamped = if val < 0 { 0 } else { val };
            if is_levels {
                next = experience::state_from_total_xp(experience::total_xp_for_level(clamped));
            } else {
                next = experience::state_from_total_xp(clamped);
            }
        }
        pmgr.players[pidx].xp_state = next;
        res.action = CommandActionKind.XpChange;
        set_target(res, pmgr.players[pidx].username);
        res.arg_i32 = next.level;
        res.arg_i64 = next.total_xp;
        var buf: u8[>..] = [];
        format(buf, pmgr.players[pidx].username, " XP: ", next.total_xp, " (level ", next.level, ")");
        set_out(res, buf);
        return res;
    }

    // --- /perm (aliases: /perms, /permission) ---------------------------------------
    if cmd == "perm" {
        if !check_perm(sender, is_console, perms, "perm", false) { return deny(res, "perm"); }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /perm <check|group|set|grant|revoke> <player> <node|group> [true|false]");
            return res;
        }
        let sub = lower_copy32(args.tokens[1]);
        let target = args.tokens[2];
        let val = args.tokens[3];

        if sub == "check" {
            let ok_allow = permission::allowed(perms, target, val, false, false);
            let pref = permission::prefix_for(perms, target);
            var buf: u8[>..] = [];
            format(buf, "RBAC check ", target, " (prefix=", pref, ") ", val, ": allowed=", if ok_allow { "true" } else { "false" });
            set_out(res, buf);
            return res;
        }
        if sub == "group" {
            permission::add_user_group(perms, target, val);
            let pref = permission::prefix_for(perms, target);
            var buf: u8[>..] = [];
            format(buf, "Assigned ", target, " to group ", val, " (prefix=", pref, ")");
            set_out(res, buf);
            return res;
        }
        if sub == "grant" {
            permission::set_user_permission(perms, target, val, true);
            set_out(res, "Permission granted");
            return res;
        }
        if sub == "revoke" {
            permission::set_user_permission(perms, target, val, false);
            set_out(res, "Permission revoked");
            return res;
        }
        if sub == "set" {
            var allow = true;
            if nargs >= 4 {
                let btok = lower_copy32(args.tokens[4]);
                if btok == "true" || btok == "1" {
                    allow = true;
                } else if btok == "false" || btok == "0" {
                    allow = false;
                } else {
                    res.ok = false;
                    set_out(res, "Expected true or false");
                    return res;
                }
            }
            permission::set_user_permission(perms, target, val, allow);
            var buf: u8[>..] = [];
            format(buf, "Set permission ", val, "=", if allow { "true" } else { "false" }, " for ", target);
            set_out(res, buf);
            return res;
        }
        res.ok = false;
        set_out(res, "Usage: /perm <check|group|set|grant|revoke> <player> <node|group> [true|false]");
        return res;
    }

    // --- /effect --------------------------------------------------------------------
    if cmd == "effect" {
        if !check_perm(sender, is_console, perms, "effect", false) { return deny(res, "effect"); }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /effect <player> <speed|slowness|regen|resistance|poison|clear> [seconds] [amplifier]");
            return res;
        }
        let pidx = find_player_ci(pmgr, args.tokens[1]);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        let eff_tok = lower_copy32(args.tokens[2]);
        if eff_tok == "clear" {
            player::clear_effects(pmgr.players[pidx]);
            res.action = CommandActionKind.EffectChange;
            set_target(res, pmgr.players[pidx].username);
            res.arg_i32 = 0;
            var buf: u8[>..] = [];
            format(buf, "Cleared effects on ", pmgr.players[pidx].username);
            set_out(res, buf);
            return res;
        }
        let eid = player::effect_id_by_name(eff_tok);
        if eid == player::EFFECT_NONE {
            res.ok = false;
            set_out(res, "Usage: /effect <player> <speed|slowness|regen|resistance|poison|clear> [seconds] [amplifier]");
            return res;
        }
        var secs: i64 = 30;
        if nargs >= 3 {
            let s, ok = parse_strict_i64(args.tokens[3]);
            if ok { secs = s; }
        }
        if secs < 1 { secs = 1; }
        if secs > 3600 { secs = 3600; }
        var amp: i64 = 0;
        if nargs >= 4 {
            let a, ok = parse_strict_i64(args.tokens[4]);
            if ok { amp = a; }
        }
        if amp < 0 { amp = 0; }
        if amp > 4 { amp = 4; }
        let _ = player::apply_effect(pmgr.players[pidx], eid, amp as u8, (secs * 20) as i32);
        res.action = CommandActionKind.EffectChange;
        set_target(res, pmgr.players[pidx].username);
        res.arg_i32 = eid;
        var buf: u8[>..] = [];
        format(buf, "Applied ", eff_tok, " to ", pmgr.players[pidx].username, " for ", secs, "s");
        set_out(res, buf);
        return res;
    }

    // --- /say -----------------------------------------------------------------------
    if cmd == "say" {
        if !check_perm(sender, is_console, perms, "say", true) { return deny(res, "say"); }
        var body: u8[>..] = [];
        join_args(args, 1, body);
        var msg: u8[>..] = [];
        format(msg, "[", sender, "] ", body);
        res.action = CommandActionKind.BroadcastChat;
        set_extra(res, msg);
        set_out(res, msg);
        return res;
    }

    res.ok = false;
    var err_buf: u8[>..] = [];
    format(err_buf, "Unknown command: /", args.tokens[0], ". Try /help");
    set_out(res, err_buf);
    return res;
}
