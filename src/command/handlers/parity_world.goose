// Vanilla Java 26.3 world, server, scripting, and diagnostic parity commands:
// /forceload, /random, /defaultgamemode, /setidletimeout, /version, /stopwatch,
// /compute. (Server/scripting parity commands live in cmd_parity_ops.goose.)
namespace command;

import std;
import math;
import core.version;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser.parser;
import command.selector.selector;
import command.state.parity_store;

fn floor_div16(v: i32) -> i32 {
    let v64: i64 = v;
    if v64 >= 0 { return (v64 / 16) as i32; }
    return (-((-v64 + 15) / 16)) as i32;
}

fn pw_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn pw_clamp_i32(v: f64) -> i32 {
    if !pw_is_finite(v) { return 0; }
    if v <= -2147483648.0 { return -2147483648; }
    if v >= 2147483647.0 { return 2147483647; }
    return v as i32;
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
    if !ok || !pw_is_finite(v) { return 0.0, false; }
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
        let dim = sender_dim(pmgr, sender);
        res.dim = dim;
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
            let min_cx64: i64 = min_cx;
            let max_cx64: i64 = max_cx;
            let min_cz64: i64 = min_cz;
            let max_cz64: i64 = max_cz;
            let span_x = max_cx64 - min_cx64 + 1;
            let span_z = max_cz64 - min_cz64 + 1;
            if span_x > 256 || span_z > 256 || span_x * span_z > 256 {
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
            if seq.len == 0 {
                return fail_cmd(res, "Invalid random sequence ID");
            }
            if seq == "*" {
                let cnt = g_parity_store.random_seqs.len as i32;
                g_parity_store.random_seqs.clear();
                g_random_counter = 0;
                res.arg_i32 = cnt;
                set_out(res, "Reset all random sequences");
                return true;
            }
            var seq_key: u8[..64] = "";
            copy_p64(seq_key, seq);
            let init_state = parity_splitmix64(seed_v ^ parity_hash_str64(seq_key));
            var updated = false;
            for &rs in g_parity_store.random_seqs {
                if eq_ci(rs.id, seq_key) {
                    rs.state = init_state;
                    updated = true;
                    break;
                }
            }
            if !updated {
                var rs = RandomSeqState {};
                rs.id = seq_key;
                rs.state = init_state;
                g_parity_store.random_seqs.push(rs);
            }
            res.arg_i32 = 1;
            var buf: u8[>..] = [];
            format(buf, "Reset random sequence ", seq_key);
            set_out(res, buf);
            return true;
        }
        if sub == "value" || sub == "roll" {
            let hlo, lo, hhi, hi, ok_r = parse_i32_range(args.tokens[2]);
            if !ok_r || !hlo || !hhi || lo > hi {
                return fail_cmd(res, "Invalid bounded range in /random");
            }
            let lo64: i64 = lo;
            let hi64: i64 = hi;
            let span: u64 = (hi64 - lo64 + 1) as u64;
            var rnd: u64 = 0;
            if nargs >= 3 {
                let seq = args.tokens[3];
                if seq.len == 0 {
                    return fail_cmd(res, "Invalid random sequence ID");
                }
                var seq_key: u8[..64] = "";
                copy_p64(seq_key, seq);
                var found: i64 = -1;
                for i in g_parity_store.random_seqs.len {
                    if eq_ci(g_parity_store.random_seqs[i].id, seq_key) {
                        found = i;
                        break;
                    }
                }
                if found < 0 {
                    var rs = RandomSeqState {};
                    rs.id = seq_key;
                    rs.state = parity_splitmix64((w.seed as u64) ^ parity_hash_str64(seq_key));
                    g_parity_store.random_seqs.push(rs);
                    found = g_parity_store.random_seqs.len - 1;
                }
                g_parity_store.random_seqs[found].state = parity_splitmix64(g_parity_store.random_seqs[found].state);
                rnd = g_parity_store.random_seqs[found].state;
            } else {
                g_random_counter++;
                rnd = parity_splitmix64((w.seed as u64) ^ g_random_counter);
            }
            let off64: i64 = (rnd % span) as i64;
            let val:   i32 = (lo64 + off64) as i32;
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
        format(
            buf,
            "name = ",
            cur.label,
            ", id = ",
            cur.java_builds,
            ", protocol = ",
            cur.java_protocol,
            ", bedrock = ",
            cur.bedrock_builds,
            " (",
            cur.bedrock_protocol,
            "), data_version = 5023, pack_version = 121.0, resource_pack = 97.1",
        );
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
        if sw_id.len == 0 {
            return fail_cmd(res, "Invalid stopwatch ID");
        }
        var sw_key: u8[..64] = "";
        copy_p64(sw_key, sw_id);
        var si: i64 = -1;
        for i in g_parity_store.stopwatches.len {
            if eq_ci(g_parity_store.stopwatches[i].id, sw_key) {
                si = i;
                break;
            }
        }
        if sub == "create" {
            if si >= 0 { return fail_cmd(res, "Stopwatch already exists"); }
            var rec = StopwatchEntry {};
            rec.id = sw_key;
            rec.start_tick = w.age;
            g_parity_store.stopwatches.push(rec);
            res.arg_i32 = 1;
            var buf: u8[>..] = [];
            format(buf, "Created stopwatch ", sw_key);
            set_out(res, buf);
            return true;
        }
        if sub == "query" {
            if si < 0 { return fail_cmd(res, "Unknown stopwatch"); }
            var scale: f64 = 1.0;
            if nargs >= 3 {
                let sc, ok_sc = parse_f64(args.tokens[3]);
                if !ok_sc || !pw_is_finite(sc) { return fail_cmd(res, "Invalid scale in /stopwatch query"); }
                scale = sc;
            }
            var elapsed_ticks = w.age - g_parity_store.stopwatches[si].start_tick;
            if elapsed_ticks < 0 { elapsed_ticks = 0; }
            let elapsed_sec = (elapsed_ticks as f64) / 20.0;
            let scaled = elapsed_sec * scale;
            if !pw_is_finite(scaled) {
                return fail_cmd(res, "Scaled stopwatch value out of range");
            }
            res.fx = elapsed_sec;
            res.arg_i32 = pw_clamp_i32(scaled);
            var buf: u8[>..] = [];
            format(buf, "Stopwatch ", sw_key, " has ", elapsed_sec, "s elapsed");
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
        if !ok_e || !pw_is_finite(val) {
            return fail_cmd(res, "Invalid expression in /compute");
        }
        res.fx = val;
        res.arg_i32 = pw_clamp_i32(val);
        var buf: u8[>..] = [];
        format(buf, val);
        set_out(res, buf);
        return true;
    }

    return false;
}
