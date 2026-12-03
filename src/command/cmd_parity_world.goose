// Vanilla Java 26.3 world, server, scripting, and diagnostic parity commands:
// /forceload, /random, /defaultgamemode, /setidletimeout, /version, /stopwatch,
// /compute, /function, /schedule, /datapack, /debug, /jfr, /transfer,
// /fetchprofile, /test, /publish, /unpublish.
namespace command;

import std;
import math;
import core.version;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser;
import command.selector;
import command.cmd_parity_store;

fn floor_div16(v: i32) -> i32 {
    if v >= 0 { return v / 16; }
    return -((-v + 15) / 16);
}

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

// =============================================================================
// /compute Arithmetic Expression Evaluator (recursive descent, depth <= 32)
// =============================================================================

fn skip_expr_ws(s: const u8[:], pos: i64&) {
    while pos < s.len && (s[pos] == ' ' || s[pos] == '\t') { pos++; }
}

recursive fn eval_expr_add(s: const u8[:], pos: i64&, depth: i32) -> f64, bool {
    if depth > 32 { return 0.0, false; }
    var lhs, ok = eval_expr_mul(s, pos, depth + 1);
    if !ok { return 0.0, false; }
    loop {
        skip_expr_ws(s, pos);
        if pos >= s.len { break; }
        let op = s[pos];
        if op != '+' && op != '-' { break; }
        pos++;
        let rhs, ok_r = eval_expr_mul(s, pos, depth + 1);
        if !ok_r { return 0.0, false; }
        if op == '+' { lhs += rhs; } else { lhs -= rhs; }
    }
    return lhs, true;
}

recursive fn eval_expr_mul(s: const u8[:], pos: i64&, depth: i32) -> f64, bool {
    if depth > 32 { return 0.0, false; }
    var lhs, ok = eval_expr_unary(s, pos, depth + 1);
    if !ok { return 0.0, false; }
    loop {
        skip_expr_ws(s, pos);
        if pos >= s.len { break; }
        let op = s[pos];
        if op != '*' && op != '/' && op != '%' { break; }
        pos++;
        let rhs, ok_r = eval_expr_unary(s, pos, depth + 1);
        if !ok_r { return 0.0, false; }
        if op == '*' {
            lhs *= rhs;
        } else if op == '/' {
            if rhs == 0.0 { return 0.0, false; }
            lhs /= rhs;
        } else {
            if rhs == 0.0 { return 0.0, false; }
            let q = floor(lhs / rhs);
            lhs = lhs - q * rhs;
        }
    }
    return lhs, true;
}

recursive fn eval_expr_unary(s: const u8[:], pos: i64&, depth: i32) -> f64, bool {
    if depth > 32 { return 0.0, false; }
    skip_expr_ws(s, pos);
    if pos >= s.len { return 0.0, false; }
    if s[pos] == '-' {
        pos++;
        let v, ok = eval_expr_unary(s, pos, depth + 1);
        return -v, ok;
    }
    if s[pos] == '+' {
        pos++;
        return eval_expr_unary(s, pos, depth + 1);
    }
    if s[pos] == '(' {
        pos++;
        let v, ok = eval_expr_add(s, pos, depth + 1);
        if !ok { return 0.0, false; }
        skip_expr_ws(s, pos);
        if pos >= s.len || s[pos] != ')' { return 0.0, false; }
        pos++;
        return v, true;
    }
    let start = pos;
    while pos < s.len && ((s[pos] >= '0' && s[pos] <= '9') || s[pos] == '.') {
        pos++;
    }
    if pos <= start { return 0.0, false; }
    return parse_f64(s[start..pos]);
}

fn eval_compute_expr(s: const u8[:]) -> f64, bool {
    var pos: i64 = 0;
    let v, ok = eval_expr_add(s, pos, 0);
    if !ok { return 0.0, false; }
    skip_expr_ws(s, pos);
    if pos != s.len { return 0.0, false; }
    return v, true;
}

fn gamemode_label(gm: u8) -> const u8[:] {
    if gm == 1 { return "creative"; }
    if gm == 2 { return "adventure"; }
    if gm == 3 { return "spectator"; }
    return "survival";
}

fn dispatch_parity_world(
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
    // --- /forceload <add|remove|query> ----------------------------------------------
    if cmd == "forceload" {
        if !check_perm_level(sender, is_console, perms, "forceload", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "forceload");
            return true;
        }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /forceload <add <from> [to] | remove (<from> [to] | all) | query [pos]>");
        }
        let dim = if g_exec_override.active { g_exec_override.dim } else { world::DIM_OVERWORLD };
        let sub = lower_copy32(args.tokens[1]);
        let sx, _, sz = sender_pos(pmgr, sender);

        if sub == "query" {
            if nargs >= 3 {
                let bx, okx = parse_coord_int(args.tokens[2], sx);
                let bz, okz = parse_coord_int(args.tokens[3], sz);
                if !okx || !okz { return fail_cmd(res, "Invalid coordinates in /forceload query"); }
                let cx = floor_div16(bx);
                let cz = floor_div16(bz);
                let loaded = parity_is_forceloaded(dim, cx, cz);
                res.arg_i32 = if loaded { 1 } else { 0 };
                var buf: u8[>..] = [];
                format(buf, "Chunk [", cx, ", ", cz, "] is ", if loaded { "force loaded" } else { "not force loaded" });
                set_out(res, buf);
                return true;
            }
            let cnt = parity_forceload_count(dim);
            res.arg_i32 = cnt;
            var buf: u8[>..] = [];
            format(buf, cnt, " force loaded chunk(s)");
            set_out(res, buf);
            return true;
        }
        if sub == "remove" && nargs >= 2 && lower_copy32(args.tokens[2]) == "all" {
            var removed: i32 = 0;
            var i:       i64 = 0;
            while i < g_parity_store.forceloads.len {
                if g_parity_store.forceloads[i].dim == dim {
                    let last = g_parity_store.forceloads.len - 1;
                    if i != last { g_parity_store.forceloads[i] = g_parity_store.forceloads[last]; }
                    let _ = g_parity_store.forceloads.pop();
                    removed++;
                } else {
                    i++;
                }
            }
            res.arg_i32 = removed;
            set_out(res, "Unmarked all force loaded chunks");
            return true;
        }
        if (sub == "add" || sub == "remove") && nargs >= 3 {
            let x1, ok1 = parse_coord_int(args.tokens[2], sx);
            let z1, ok2 = parse_coord_int(args.tokens[3], sz);
            if !ok1 || !ok2 { return fail_cmd(res, "Invalid coordinates in /forceload"); }
            var x2 = x1;
            var z2 = z1;
            if nargs >= 5 {
                let px2, ok3 = parse_coord_int(args.tokens[4], sx);
                let pz2, ok4 = parse_coord_int(args.tokens[5], sz);
                if !ok3 || !ok4 { return fail_cmd(res, "Invalid end coordinates in /forceload"); }
                x2 = px2;
                z2 = pz2;
            }
            let cx1 = floor_div16(x1);
            let cz1 = floor_div16(z1);
            let cx2 = floor_div16(x2);
            let cz2 = floor_div16(z2);
            let min_cx = if cx1 < cx2 { cx1 } else { cx2 };
            let max_cx = if cx1 > cx2 { cx1 } else { cx2 };
            let min_cz = if cz1 < cz2 { cz1 } else { cz2 };
            let max_cz = if cz1 > cz2 { cz1 } else { cz2 };
            let area: i64 = ((max_cx - min_cx + 1) as i64) * (max_cz - min_cz + 1);
            if area > 256 {
                return fail_cmd(res, "Too many chunks in /forceload (maximum 256)");
            }
            var changed: i32 = 0;
            var cx = min_cx;
            while cx <= max_cx {
                var cz = min_cz;
                while cz <= max_cz {
                    if sub == "add" {
                        if !parity_is_forceloaded(dim, cx, cz) {
                            g_parity_store.forceloads.push(ForceloadChunk { dim: dim, cx: cx, cz: cz });
                            changed++;
                        }
                    } else {
                        var i: i64 = 0;
                        while i < g_parity_store.forceloads.len {
                            let fc = g_parity_store.forceloads[i];
                            if fc.dim == dim && fc.cx == cx && fc.cz == cz {
                                let last = g_parity_store.forceloads.len - 1;
                                if i != last { g_parity_store.forceloads[i] = g_parity_store.forceloads[last]; }
                                let _ = g_parity_store.forceloads.pop();
                                changed++;
                                break;
                            }
                            i++;
                        }
                    }
                    cz++;
                }
                cx++;
            }
            res.arg_i32 = changed;
            var buf: u8[>..] = [];
            format(buf, if sub == "add" { "Marked " } else { "Unmarked " }, changed, " chunk(s) as force loaded");
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /forceload <add <from> [to] | remove (<from> [to] | all) | query [pos]>");
    }

    // --- /random <value|roll|reset> -------------------------------------------------
    if cmd == "random" {
        if !check_perm_level(sender, is_console, perms, "random", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "random");
            return true;
        }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /random <value|roll> <range> [sequence] | /random reset (<sequence>|*) [seed]");
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "reset" {
            let seq = args.tokens[2];
            var seed_v: u64 = w.seed as u64;
            if nargs >= 3 {
                let s64, ok_s = parse_strict_i64(args.tokens[3]);
                if !ok_s { return fail_cmd(res, "Invalid seed in /random reset"); }
                seed_v = s64 as u64;
            }
            if seq == "*" {
                let cnt = g_parity_store.random_seqs.len as i32;
                g_parity_store.random_seqs.clear();
                res.arg_i32 = cnt;
                set_out(res, "Reset all random sequences");
                return true;
            }
            let init_state = parity_splitmix64(seed_v ^ parity_hash_str64(seq));
            var updated = false;
            for &rs in g_parity_store.random_seqs {
                if eq_ci(rs.id, seq) {
                    rs.state = init_state;
                    updated = true;
                    break;
                }
            }
            if !updated {
                var rs = RandomSeqState {};
                copy_p64(rs.id, seq);
                rs.state = init_state;
                g_parity_store.random_seqs.push(rs);
            }
            res.arg_i32 = 1;
            var buf: u8[>..] = [];
            format(buf, "Reset random sequence ", seq);
            set_out(res, buf);
            return true;
        }
        if sub == "value" || sub == "roll" {
            let hlo, lo, hhi, hi, ok_r = parse_i32_range(args.tokens[2]);
            if !ok_r || !hlo || !hhi || lo > hi {
                return fail_cmd(res, "Invalid bounded range in /random");
            }
            let span: u64 = ((hi as i64) - lo + 1) as u64;
            var rnd: u64 = 0;
            if nargs >= 3 {
                let seq = args.tokens[3];
                var found: i64 = -1;
                for i in g_parity_store.random_seqs.len {
                    if eq_ci(g_parity_store.random_seqs[i].id, seq) {
                        found = i;
                        break;
                    }
                }
                if found < 0 {
                    var rs = RandomSeqState {};
                    copy_p64(rs.id, seq);
                    rs.state = parity_splitmix64((w.seed as u64) ^ parity_hash_str64(seq));
                    g_parity_store.random_seqs.push(rs);
                    found = g_parity_store.random_seqs.len - 1;
                }
                g_parity_store.random_seqs[found].state = parity_splitmix64(g_parity_store.random_seqs[found].state);
                rnd = g_parity_store.random_seqs[found].state;
            } else {
                g_random_counter++;
                rnd = parity_splitmix64((w.seed as u64) ^ g_random_counter);
            }
            let val: i32 = lo + ((rnd % span) as i32);
            res.arg_i32 = val;
            var buf: u8[>..] = [];
            if sub == "roll" {
                res.action = CommandActionKind.BroadcastChat;
                format(buf, sender, " rolled ", val, " (from ", lo, " to ", hi, ")");
                set_extra(res, buf);
            } else {
                format(buf, "Random value: ", val);
            }
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /random <value|roll> <range> [sequence] | /random reset (<sequence>|*) [seed]");
    }

    // --- /defaultgamemode <mode> ----------------------------------------------------
    if cmd == "defaultgamemode" {
        if !check_perm_level(sender, is_console, perms, "defaultgamemode", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "defaultgamemode");
            return true;
        }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /defaultgamemode <survival|creative|adventure|spectator>");
        }
        let gm, ok_gm = parse_gamemode(args.tokens[1]);
        if !ok_gm {
            return fail_cmd(res, "Unknown gamemode");
        }
        g_default_gamemode = gm as u8;
        res.arg_i32 = gm;
        var buf: u8[>..] = [];
        format(buf, "The default game mode is now ", gamemode_label(g_default_gamemode));
        set_out(res, buf);
        return true;
    }

    // --- /setidletimeout <minutes> --------------------------------------------------
    if cmd == "setidletimeout" {
        if !check_perm_level(sender, is_console, perms, "setidletimeout", permission::OP_LEVEL_ADMIN, false) {
            res = deny(res, "setidletimeout");
            return true;
        }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /setidletimeout <minutes>");
        }
        let mins, ok_m = parse_strict_i64(args.tokens[1]);
        if !ok_m || mins < 0 || mins > 2147483647 {
            return fail_cmd(res, "Idle timeout must be a non-negative integer");
        }
        g_idle_timeout_minutes = mins as i32;
        res.arg_i32 = g_idle_timeout_minutes;
        var buf: u8[>..] = [];
        format(buf, "The player idle timeout is now ", g_idle_timeout_minutes, " minutes");
        set_out(res, buf);
        return true;
    }

    // --- /version -------------------------------------------------------------------
    if cmd == "version" {
        if !check_perm_level(sender, is_console, perms, "version", permission::OP_LEVEL_NONE, true) {
            res = deny(res, "version");
            return true;
        }
        let cur = version::current();
        res.arg_i32 = cur.java_protocol;
        var buf: u8[>..] = [];
        format(buf, "id = ", cur.java_builds, ", protocol = ", cur.java_protocol, ", data_version = 5023, pack_version = 121.0");
        set_out(res, buf);
        return true;
    }

    // --- /stopwatch <create|query|restart|remove> <id> [scale] ----------------------
    if cmd == "stopwatch" {
        if !check_perm_level(sender, is_console, perms, "stopwatch", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "stopwatch");
            return true;
        }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /stopwatch <create|query|restart|remove> <id> [scale]");
        }
        let sub = lower_copy32(args.tokens[1]);
        let sw_id = args.tokens[2];
        var si: i64 = -1;
        for i in g_parity_store.stopwatches.len {
            if eq_ci(g_parity_store.stopwatches[i].id, sw_id) {
                si = i;
                break;
            }
        }
        if sub == "create" {
            if si >= 0 { return fail_cmd(res, "Stopwatch already exists"); }
            var rec = StopwatchEntry {};
            copy_p64(rec.id, sw_id);
            rec.start_tick = w.age;
            g_parity_store.stopwatches.push(rec);
            res.arg_i32 = 1;
            var buf: u8[>..] = [];
            format(buf, "Created stopwatch ", sw_id);
            set_out(res, buf);
            return true;
        }
        if sub == "query" {
            if si < 0 { return fail_cmd(res, "Unknown stopwatch"); }
            var scale: f64 = 1.0;
            if nargs >= 3 {
                let sc, ok_sc = parse_f64(args.tokens[3]);
                if !ok_sc { return fail_cmd(res, "Invalid scale in /stopwatch query"); }
                scale = sc;
            }
            let elapsed_ticks = w.age - g_parity_store.stopwatches[si].start_tick;
            let elapsed_sec = (elapsed_ticks as f64) / 20.0;
            res.fx = elapsed_sec;
            res.arg_i32 = (elapsed_sec * scale) as i32;
            var buf: u8[>..] = [];
            format(buf, "Stopwatch ", sw_id, " has ", elapsed_sec, "s elapsed");
            set_out(res, buf);
            return true;
        }
        if sub == "restart" {
            if si < 0 { return fail_cmd(res, "Unknown stopwatch"); }
            g_parity_store.stopwatches[si].start_tick = w.age;
            res.arg_i32 = 1;
            var buf: u8[>..] = [];
            format(buf, "Restarted stopwatch ", sw_id);
            set_out(res, buf);
            return true;
        }
        if sub == "remove" {
            if si < 0 { return fail_cmd(res, "Unknown stopwatch"); }
            let last = g_parity_store.stopwatches.len - 1;
            if si != last { g_parity_store.stopwatches[si] = g_parity_store.stopwatches[last]; }
            let _ = g_parity_store.stopwatches.pop();
            res.arg_i32 = 1;
            var buf: u8[>..] = [];
            format(buf, "Removed stopwatch ", sw_id);
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /stopwatch <create|query|restart|remove> <id> [scale]");
    }

    // --- /compute <expression> ------------------------------------------------------
    if cmd == "compute" {
        if !check_perm_level(sender, is_console, perms, "compute", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "compute");
            return true;
        }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /compute <expression>");
        }
        var expr: u8[>..] = [];
        join_args(args, 1, expr);
        let val, ok_e = eval_compute_expr(expr);
        if !ok_e {
            return fail_cmd(res, "Invalid expression in /compute");
        }
        res.fx = val;
        res.arg_i32 = val as i32;
        var buf: u8[>..] = [];
        format(buf, val);
        set_out(res, buf);
        return true;
    }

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
