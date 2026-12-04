// Vanilla Java 26.3 scripting, datapack, profiling, and server-ops parity commands:
// /function, /schedule, /datapack, /debug, /jfr, /transfer, /fetchprofile,
// /test, /publish, /unpublish.
namespace command;

import std;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser.parser;
import command.selector.selector;
import command.state.parity_store;

fn parse_schedule_ticks(raw: const u8[:]) -> i64, bool {
    if raw.len == 0 { return 0, false; }
    let last = ascii_lower(raw[raw.len - 1]);
    var mult: f64 = 1.0;
    var body = raw;
    if last == 't' {
        body = raw[..raw.len - 1];
    } else if last == 's' {
        mult = 20.0;
        body = raw[..raw.len - 1];
    } else if last == 'd' {
        mult = 24000.0;
        body = raw[..raw.len - 1];
    }
    let v, ok = parse_f64(body);
    if !ok || v <= 0.0 { return 0, false; }
    let ticks = round(v * mult) as i64;
    if ticks <= 0 { return 0, false; }
    return ticks, true;
}

fn ops_gamemode_label(gm: u8) -> const u8[:] {
    if gm == 1 { return "creative"; }
    if gm == 2 { return "adventure"; }
    if gm == 3 { return "spectator"; }
    return "survival";
}

fn dispatch_parity_ops(
    cmd:        const u8[:],
    args:       ArgList&,
    nargs:      i64,
    sender:     const u8[:],
    is_console: bool,
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    res:        CommandResult&,
) -> bool {
    // --- /function <id> [with ...] --------------------------------------------------
    if cmd == "function" {
        if !check_perm_level(sender, is_console, perms, "function", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "function");
            return true;
        }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /function <name> [with ...]");
        }
        let fn_tok = args.tokens[1];
        let check_rl: const u8[:] = if fn_tok.len > 0 && fn_tok[0] == '#' { fn_tok[1..] } else { fn_tok };
        let _, ok_rl = parse_resource_location(check_rl);
        if !ok_rl {
            return fail_cmd(res, "Invalid function identifier");
        }
        var matched: i32 = 0;
        for f in g_parity_store.functions {
            if eq_ci(f.id, fn_tok) { matched++; }
        }
        if matched == 0 {
            var err: u8[>..] = [];
            format(err, "Unknown function ", fn_tok);
            return fail_cmd(res, err);
        }
        res.arg_i32 = matched;
        var buf: u8[>..] = [];
        format(buf, "Executed ", matched, " command(s) from function '", fn_tok, "'");
        set_out(res, buf);
        return true;
    }

    // --- /schedule <function <id> <time> [append|replace] | clear <id>> -------------
    if cmd == "schedule" {
        if !check_perm_level(sender, is_console, perms, "schedule", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "schedule");
            return true;
        }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /schedule <function <id> <time> [append|replace] | clear <id>>");
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "clear" {
            let sid = args.tokens[2];
            var removed: i32 = 0;
            var i:       i64 = 0;
            while i < g_parity_store.schedules.len {
                if eq_ci(g_parity_store.schedules[i].id, sid) {
                    let last = g_parity_store.schedules.len - 1;
                    if i != last { g_parity_store.schedules[i] = g_parity_store.schedules[last]; }
                    let _ = g_parity_store.schedules.pop();
                    removed++;
                } else {
                    i++;
                }
            }
            if removed == 0 {
                return fail_cmd(res, "No scheduled function with that ID");
            }
            res.arg_i32 = removed;
            var buf: u8[>..] = [];
            format(buf, "Removed ", removed, " scheduled event(s) for ", sid);
            set_out(res, buf);
            return true;
        }
        if sub == "function" && nargs >= 3 {
            let fid = args.tokens[2];
            let _, ok_rl = parse_resource_location(fid);
            if !ok_rl { return fail_cmd(res, "Invalid function ID in /schedule"); }
            let ticks, ok_t = parse_schedule_ticks(args.tokens[3]);
            if !ok_t { return fail_cmd(res, "Invalid time duration in /schedule"); }
            var replace_mode = true;
            if nargs >= 4 {
                let m = lower_copy32(args.tokens[4]);
                if m == "append" { replace_mode = false; }
                else if m != "replace" { return fail_cmd(res, "Expected 'append' or 'replace' in /schedule"); }
            }
            let target_tick = w.age + ticks;
            if replace_mode {
                var i: i64 = 0;
                while i < g_parity_store.schedules.len {
                    if eq_ci(g_parity_store.schedules[i].id, fid) {
                        let last = g_parity_store.schedules.len - 1;
                        if i != last { g_parity_store.schedules[i] = g_parity_store.schedules[last]; }
                        let _ = g_parity_store.schedules.pop();
                    } else {
                        i++;
                    }
                }
            }
            var rec = ScheduleEntry {};
            copy_p64(rec.id, fid);
            rec.exec_tick = target_tick;
            g_parity_store.schedules.push(rec);
            res.arg_i32 = ticks as i32;
            var buf: u8[>..] = [];
            format(buf, "Scheduled function ", fid, " in ", ticks, " tick(s)");
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /schedule <function <id> <time> [append|replace] | clear <id>>");
    }

    // --- /datapack <list [available|enabled] | enable <name> | disable <name>> ------
    if cmd == "datapack" {
        if !check_perm_level(sender, is_console, perms, "datapack", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "datapack");
            return true;
        }
        ensure_default_datapacks();
        if nargs < 1 {
            return fail_cmd(res, "Usage: /datapack <list [available|enabled] | enable <name> | disable <name>>");
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "list" {
            let filter = if nargs >= 2 { lower_copy32(args.tokens[2]) } else { lower_copy32("all") };
            var cnt: i32     = 0;
            var buf: u8[>..] = [];
            buf.append("Data packs: ");
            for dp in g_parity_store.datapacks {
                let show = filter == "all" || (filter == "enabled" && dp.enabled) || (filter == "available" && !dp.enabled);
                if show {
                    if cnt > 0 { buf.append(", "); }
                    buf.append(dp.name);
                    cnt++;
                }
            }
            if cnt == 0 { buf.append("none"); }
            res.arg_i32 = cnt;
            set_out(res, buf);
            return true;
        }
        if (sub == "enable" || sub == "disable") && nargs >= 2 {
            let pname = args.tokens[2];
            for &dp in g_parity_store.datapacks {
                if eq_ci(dp.name, pname) {
                    let want = sub == "enable";
                    if dp.enabled == want {
                        return fail_cmd(res, if want { "Data pack is already enabled" } else { "Data pack is already disabled" });
                    }
                    dp.enabled = want;
                    res.arg_i32 = 1;
                    var buf: u8[>..] = [];
                    format(buf, if want { "Enabled data pack " } else { "Disabled data pack " }, dp.name);
                    set_out(res, buf);
                    return true;
                }
            }
            return fail_cmd(res, "Unknown data pack");
        }
        return fail_cmd(res, "Usage: /datapack <list [available|enabled] | enable <name> | disable <name>>");
    }

    // --- /debug <start|stop|function <name>> ----------------------------------------
    if cmd == "debug" {
        if !check_perm_level(sender, is_console, perms, "debug", permission::OP_LEVEL_ADMIN, false) {
            res = deny(res, "debug");
            return true;
        }
        if nargs < 1 { return fail_cmd(res, "Usage: /debug <start|stop|function <name>>"); }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "start" {
            if g_debug_profiling { return fail_cmd(res, "Debug profiling is already running"); }
            g_debug_profiling = true;
            g_debug_start_tick = w.age;
            res.arg_i32 = 1;
            set_out(res, "Started debug profiling");
            return true;
        }
        if sub == "stop" {
            if !g_debug_profiling { return fail_cmd(res, "Debug profiling is not running"); }
            g_debug_profiling = false;
            let ticks = w.age - g_debug_start_tick;
            res.arg_i32 = ticks as i32;
            var buf: u8[>..] = [];
            format(buf, "Stopped debug profiling after ", ticks, " tick(s)");
            set_out(res, buf);
            return true;
        }
        if sub == "function" && nargs >= 2 {
            let _, ok_rl = parse_resource_location(args.tokens[2]);
            if !ok_rl { return fail_cmd(res, "Invalid function ID in /debug function"); }
            return fail_cmd(res, "Unknown function");
        }
        return fail_cmd(res, "Usage: /debug <start|stop|function <name>>");
    }

    // --- /jfr <start|stop> ----------------------------------------------------------
    if cmd == "jfr" {
        if !check_perm_level(sender, is_console, perms, "jfr", permission::OP_LEVEL_OWNER, false) {
            res = deny(res, "jfr");
            return true;
        }
        if nargs < 1 { return fail_cmd(res, "Usage: /jfr <start|stop>"); }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "start" {
            if g_jfr_running { return fail_cmd(res, "JFR profiling is already running"); }
            g_jfr_running = true;
            res.arg_i32 = 1;
            set_out(res, "Started JFR profiling");
            return true;
        }
        if sub == "stop" {
            if !g_jfr_running { return fail_cmd(res, "JFR profiling is not running"); }
            g_jfr_running = false;
            res.arg_i32 = 0;
            set_out(res, "Stopped JFR profiling");
            return true;
        }
        return fail_cmd(res, "Usage: /jfr <start|stop>");
    }

    // --- /transfer <hostname> [<port>] [<players>] ----------------------------------
    if cmd == "transfer" {
        if !check_perm_level(sender, is_console, perms, "transfer", permission::OP_LEVEL_ADMIN, false) {
            res = deny(res, "transfer");
            return true;
        }
        if nargs < 1 { return fail_cmd(res, "Usage: /transfer <hostname> [port] [players]"); }
        let host = args.tokens[1];
        var port: i32 = 25565;
        if nargs >= 2 {
            let p64, ok_p = parse_strict_i64(args.tokens[2]);
            if !ok_p || p64 < 1 || p64 > 65535 {
                return fail_cmd(res, "Port must be between 1 and 65535");
            }
            port = p64 as i32;
        }
        let tgt_tok: const u8[:] = if nargs >= 3 { args.tokens[3] } else { sender };
        let targets, ok_sel = resolve_targets(pmgr, sender, tgt_tok);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "No player was found");
        }
        for tidx in targets.indices {
            var ev = TransferCmdEvent {};
            copy_p32(ev.target, pmgr.players[tidx].username);
            copy_p64(ev.host, host);
            ev.port = port;
            g_parity_store.transfer_events.push(ev);
        }
        res.arg_i32 = targets.indices.len as i32;
        var buf: u8[>..] = [];
        format(buf, "Transferring ", targets.indices.len, " player(s) to ", host, ":", port);
        set_out(res, buf);
        return true;
    }

    // --- /fetchprofile <name <username> | id <uuid>> --------------------------------
    if cmd == "fetchprofile" {
        if !check_perm_level(sender, is_console, perms, "fetchprofile", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "fetchprofile");
            return true;
        }
        if nargs < 2 { return fail_cmd(res, "Usage: /fetchprofile <name <username> | id <uuid>>"); }
        let sub = lower_copy32(args.tokens[1]);
        if sub != "name" && sub != "id" {
            return fail_cmd(res, "Usage: /fetchprofile <name <username> | id <uuid>>");
        }
        let query = args.tokens[2];
        res.arg_i32 = 1;
        var buf: u8[>..] = [];
        let pidx = if sub == "name" { find_player_ci(pmgr, query) } else { -1 };
        if pidx >= 0 {
            format(buf, "Profile ", pmgr.players[pidx].username, " (online, eid=", pmgr.players[pidx].entity_id, ")");
        } else {
            format(buf, "Profile lookup (", sub, "=", query, ")");
        }
        set_out(res, buf);
        return true;
    }

    // --- /test <verify|run|runall|runclosest|clearall|pos|locate|resetclosest|stop> -
    if cmd == "test" {
        if !check_perm_level(sender, is_console, perms, "test", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "test");
            return true;
        }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /test <verify|run|runall|runclosest|clearall|pos|locate|resetclosest|stop>");
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "verify" || sub == "run" || sub == "runall" || sub == "runclosest"
            || sub == "clearall" || sub == "pos" || sub == "locate"
            || sub == "resetclosest" || sub == "stop" {
            res.arg_i32 = 0;
            var buf: u8[>..] = [];
            format(buf, "GameTest ", sub, " completed (0 tests registered)");
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Unknown /test subcommand");
    }

    // --- /publish [allowCommands] [gamemode] [port] & /unpublish --------------------
    if cmd == "publish" {
        if !check_perm_level(sender, is_console, perms, "publish", permission::OP_LEVEL_OWNER, false) {
            res = deny(res, "publish");
            return true;
        }
        var allow_cmds = false;
        var gm:   u8  = g_default_gamemode;
        var port: i32 = 25565;
        if nargs >= 1 {
            let b = lower_copy32(args.tokens[1]);
            if b == "true" { allow_cmds = true; }
            else if b == "false" { allow_cmds = false; }
            else { return fail_cmd(res, "Expected true or false for allowCommands in /publish"); }
        }
        if nargs >= 2 {
            let g, ok_g = parse_gamemode(args.tokens[2]);
            if !ok_g { return fail_cmd(res, "Unknown gamemode in /publish"); }
            gm = g as u8;
        }
        if nargs >= 3 {
            let p64, ok_p = parse_strict_i64(args.tokens[3]);
            if !ok_p || p64 < 0 || p64 > 65535 { return fail_cmd(res, "Invalid port in /publish"); }
            port = p64 as i32;
        }
        g_lan_published = true;
        g_lan_allow_cmds = allow_cmds;
        g_lan_gamemode = gm;
        g_lan_port = port;
        res.arg_i32 = port;
        var buf: u8[>..] = [];
        format(buf, "Local game hosted on port ", port);
        set_out(res, buf);
        return true;
    }

    if cmd == "unpublish" {
        if !check_perm_level(sender, is_console, perms, "unpublish", permission::OP_LEVEL_OWNER, false) {
            res = deny(res, "unpublish");
            return true;
        }
        if !g_lan_published {
            return fail_cmd(res, "Game is not currently published");
        }
        g_lan_published = false;
        g_lan_port = 0;
        res.arg_i32 = 0;
        set_out(res, "Stopped hosting local game");
        return true;
    }

    return false;
}
