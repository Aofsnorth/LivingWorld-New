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
import command.state.gamerule;
import command.state.parity_store;
import command.handlers.admin;
import command.handlers.world;
import command.handlers.player;
import command.handlers.damage;
import command.handlers.parity_player;
import command.handlers.parity_world;

const MAX_FUNCTION_CMDS:  i32 = 65536;
const MAX_FUNCTION_DEPTH: i32 = 32;
const MAX_MACRO_BINDINGS: i64 = 64;
const MAX_SCHEDULE_QUEUE: i64 = 1024;
const MAX_TRANSFER_QUEUE: i64 = 256;

var g_fn_exec_depth: i32 = 0;
var g_fn_chain_used: i32 = 0;

struct MacroBinding {
    key: u8[..64]  = "",
    val: u8[..128] = "",
}

fn ops_is_ws(c: u8) -> bool {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

fn ops_trim_slice(s: const u8[:]) -> const u8[:] {
    var start: i64 = 0;
    while start < s.len && ops_is_ws(s[start]) { start++; }
    var end: i64 = s.len;
    while end > start && ops_is_ws(s[end - 1]) { end--; }
    return s[start..end];
}

fn ops_is_valid_nbt_path(path: const u8[:]) -> bool {
    if path.len == 0 || path.len > 128 { return false; }
    for i in path.len {
        let c = path[i];
        if c <= 32 || c == 127 { return false; }
    }
    return true;
}

fn ops_validate_block_coords(
    tx:     const u8[:],
    ty:     const u8[:],
    tz:     const u8[:],
    sender: const u8[:],
    pmgr:   player::Manager&,
) -> bool {
    if tx.len == 0 || ty.len == 0 || tz.len == 0 { return false; }
    let sx, sy, sz = sender_pos(pmgr, sender);
    let c0 = tx[0] == '^';
    let c1 = ty[0] == '^';
    let c2 = tz[0] == '^';
    if c0 || c1 || c2 {
        if !(c0 && c1 && c2) { return false; }
        let yaw, pitch = sender_rot(pmgr, sender);
        let _, _, _, ok = parse_local_vec3(tx, ty, tz, sx, sy, sz, yaw, pitch);
        return ok;
    }
    let _, okx = parse_coord_int(tx, sx);
    let _, oky = parse_coord_int(ty, sy);
    let _, okz = parse_coord_int(tz, sz);
    return okx && oky && okz;
}

fn ops_parse_macro_compound(raw: const u8[:], out: MacroBinding[..MAX_MACRO_BINDINGS]&) -> bool {
    out.clear();
    var pos: i64 = 0;
    while pos < raw.len && ops_is_ws(raw[pos]) { pos++; }
    if pos >= raw.len || raw[pos] != '{' { return false; }
    pos++;
    while pos < raw.len && ops_is_ws(raw[pos]) { pos++; }
    if pos < raw.len && raw[pos] == '}' { return true; }

    while pos < raw.len {
        while pos < raw.len && ops_is_ws(raw[pos]) { pos++; }
        if pos >= raw.len { return false; }
        if raw[pos] == '}' { return true; }
        if out.len >= MAX_MACRO_BINDINGS { return false; }

        var bind = MacroBinding {};
        if raw[pos] == '"' || raw[pos] == '\'' {
            let q = raw[pos];
            pos++;
            while pos < raw.len && raw[pos] != q {
                if raw[pos] == '\\' {
                    pos++;
                    if pos >= raw.len { return false; }
                }
                if bind.key.len < 64 { bind.key.push(raw[pos]); }
                pos++;
            }
            if pos >= raw.len || raw[pos] != q { return false; }
            pos++;
        } else {
            let ks = pos;
            while pos < raw.len && is_brigadier_unquoted_char(raw[pos]) { pos++; }
            if pos <= ks { return false; }
            copy_p64(bind.key, raw[ks..pos]);
        }

        while pos < raw.len && ops_is_ws(raw[pos]) { pos++; }
        if pos >= raw.len || raw[pos] != ':' { return false; }
        pos++;
        while pos < raw.len && ops_is_ws(raw[pos]) { pos++; }
        if pos >= raw.len { return false; }

        if raw[pos] == '"' || raw[pos] == '\'' {
            let q = raw[pos];
            pos++;
            while pos < raw.len && raw[pos] != q {
                if raw[pos] == '\\' {
                    pos++;
                    if pos >= raw.len { return false; }
                }
                if bind.val.len < 128 { bind.val.push(raw[pos]); }
                pos++;
            }
            if pos >= raw.len || raw[pos] != q { return false; }
            pos++;
        } else if raw[pos] == '{' || raw[pos] == '[' {
            let vs = pos;
            var depth: i32 = 0;
            var qch:   u8  = 0;
            var esc = false;
            while pos < raw.len {
                let c = raw[pos];
                if esc {
                    esc = false;
                } else if qch != 0 {
                    if c == '\\' { esc = true; }
                    else if c == qch { qch = 0; }
                } else if c == '"' || c == '\'' {
                    qch = c;
                } else if c == '{' || c == '[' {
                    depth++;
                } else if c == '}' || c == ']' {
                    depth--;
                    if depth == 0 {
                        pos++;
                        break;
                    }
                }
                pos++;
            }
            if depth != 0 { return false; }
            copy_p128(bind.val, raw[vs..pos]);
        } else {
            let vs = pos;
            while pos < raw.len && raw[pos] != ',' && raw[pos] != '}' { pos++; }
            let trimmed = ops_trim_slice(raw[vs..pos]);
            if trimmed.len == 0 { return false; }
            copy_p128(bind.val, trimmed);
        }

        out.push(bind);
        while pos < raw.len && ops_is_ws(raw[pos]) { pos++; }
        if pos < raw.len && raw[pos] == ',' {
            pos++;
            continue;
        }
        if pos < raw.len && raw[pos] == '}' { return true; }
        return false;
    }
    return false;
}

fn ops_expand_macro_line(
    line:       const u8[:],
    macros:     MacroBinding[..MAX_MACRO_BINDINGS]&,
    has_macros: bool,
    out:        u8[>..]&,
) -> bool {
    out.clear();
    if line.len == 0 { return true; }
    if line[0] != '$' {
        out.append(line);
        return true;
    }
    if !has_macros { return false; }
    var i: i64 = 1;
    while i < line.len {
        if i + 1 < line.len && line[i] == '$' && line[i + 1] == '(' {
            var j = i + 2;
            while j < line.len && line[j] != ')' { j++; }
            if j >= line.len || j == i + 2 { return false; }
            let mkey = line[i + 2..j];
            var found = false;
            for m in macros {
                if m.key == mkey {
                    out.append(m.val);
                    found = true;
                    break;
                }
            }
            if !found { return false; }
            i = j + 1;
        } else {
            out.push(line[i]);
            i++;
        }
    }
    return true;
}

fn ops_function_matches_id(stored_id: const u8[:], fn_tok: const u8[:]) -> bool {
    if eq_ci(stored_id, fn_tok) { return true; }
    let is_tag = fn_tok.len > 0 && fn_tok[0] == '#';
    let body: const u8[:] = if is_tag { fn_tok[1..] } else { fn_tok };
    var has_colon = false;
    for i in body.len {
        if body[i] == ':' {
            has_colon = true;
            break;
        }
    }
    if !has_colon {
        var alt: u8[>..] = [];
        if is_tag { alt.push('#'); }
        alt.append("minecraft:");
        alt.append(body);
        return eq_ci(stored_id, alt);
    }
    let stripped = strip_minecraft_prefix(body);
    if stripped.len != body.len {
        var short_id: u8[>..] = [];
        if is_tag { short_id.push('#'); }
        short_id.append(stripped);
        return eq_ci(stored_id, short_id);
    }
    return false;
}

fn ops_function_exists(fn_tok: const u8[:]) -> bool {
    for f in g_parity_store.functions {
        if ops_function_matches_id(f.id, fn_tok) { return true; }
    }
    return false;
}

fn ops_is_bare_function_ref(line: const u8[:]) -> bool {
    if line.len == 0 { return false; }
    for i in line.len {
        if ops_is_ws(line[i]) { return false; }
    }
    let rl_part: const u8[:] = if line[0] == '#' { line[1..] } else { line };
    let _, ok_rl = parse_resource_location(rl_part);
    return ok_rl && ops_function_exists(line);
}

fn ops_dispatch_line(
    line:       const u8[:],
    sender:     const u8[:],
    is_console: bool,
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    sub_res:    CommandResult&,
) -> bool {
    var clean = ops_trim_slice(line);
    if clean.len == 0 { return false; }
    if clean[0] == '/' { clean = clean[1..]; }
    var sub_args = tokenize_args(clean);
    if sub_args.tokens.len == 0 { return false; }
    let sub_cmd = canonical_command(sub_args.tokens[0]);
    let sub_nargs = sub_args.tokens.len - 1;
    if dispatch_admin(sub_cmd, sub_args, sub_nargs, sender, is_console, w, pmgr, perms, sub_res) { return true; }
    if dispatch_world(sub_cmd, sub_args, sub_nargs, sender, is_console, w, pmgr, perms, sub_res) { return true; }
    if dispatch_player(sub_cmd, sub_args, sub_nargs, sender, is_console, w, pmgr, perms, sub_res) { return true; }
    if dispatch_damage(sub_cmd, sub_args, sub_nargs, sender, is_console, w, pmgr, perms, sub_res) { return true; }
    if dispatch_parity_player(sub_cmd, sub_args, sub_nargs, sender, is_console, w, pmgr, perms, sub_res) { return true; }
    if dispatch_parity_world(sub_cmd, sub_args, sub_nargs, sender, is_console, w, pmgr, perms, sub_res) { return true; }
    if dispatch_parity_ops_non_fn(sub_cmd, sub_args, sub_nargs, sender, is_console, w, pmgr, perms, sub_res) { return true; }
    return false;
}

struct FnExecFrame {
    fn_tok:     u8[..128]                          = "",
    next_idx:   i64                                = 0,
    is_tag:     bool                               = false,
    has_macros: bool                               = false,
    macros:     MacroBinding[..MAX_MACRO_BINDINGS] = [],
}

// Execute a registered function or #tag iteratively with depth & maxCommandChainLength guards.
// Returns (executed_count, found, macro_ok).
fn exec_function_by_id(
    fn_tok:     const u8[:],
    macros:     MacroBinding[..MAX_MACRO_BINDINGS]&,
    has_macros: bool,
    sender:     const u8[:],
    is_console: bool,
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
) -> i32, bool, bool {
    let total_fns = g_parity_store.functions.len;
    if !ops_function_exists(fn_tok) { return 0, false, true; }

    var chain_limit: i32 = g_gamerules.max_command_chain_length;
    if chain_limit < 0 { chain_limit = 0; }
    if chain_limit > MAX_FUNCTION_CMDS { chain_limit = MAX_FUNCTION_CMDS; }

    g_fn_chain_used = 0;
    var executed: i32              = 0;
    var stack:    FnExecFrame[>..] = [];
    var root_fr = FnExecFrame {
        next_idx:   0,
        is_tag:     fn_tok.len > 0 && fn_tok[0] == '#',
        has_macros: has_macros,
    };
    copy_p128(root_fr.fn_tok, fn_tok);
    for mi in macros.len { root_fr.macros.push(macros[mi]); }
    stack.push(root_fr);

    var expanded: u8[>..] = [];
    while stack.len > 0 {
        if g_fn_chain_used >= chain_limit { break; }
        let top_i = stack.len - 1;
        var found_next = false;
        var raw_line: u8[..128] = "";
        while stack[top_i].next_idx < total_fns {
            let fi = stack[top_i].next_idx;
            stack[top_i].next_idx += 1;
            if ops_function_matches_id(g_parity_store.functions[fi].id, stack[top_i].fn_tok) {
                raw_line = g_parity_store.functions[fi].command_line;
                found_next = true;
                break;
            }
        }
        if !found_next {
            let _ = stack.pop();
            continue;
        }
        let trimmed = ops_trim_slice(raw_line);
        if trimmed.len == 0 || trimmed[0] == '#' { continue; }

        if !ops_expand_macro_line(trimmed, stack[top_i].macros, stack[top_i].has_macros, expanded) {
            return executed, true, false;
        }
        let run_slice = ops_trim_slice(expanded);
        if run_slice.len == 0 || run_slice[0] == '#' { continue; }

        if stack[top_i].is_tag && ops_is_bare_function_ref(run_slice) {
            if stack.len < MAX_FUNCTION_DEPTH {
                var sub_fr = FnExecFrame {
                    next_idx:   0,
                    is_tag:     run_slice[0] == '#',
                    has_macros: false,
                };
                copy_p128(sub_fr.fn_tok, run_slice);
                stack.push(sub_fr);
            }
            continue;
        }

        // Check for nested `/function <id>` call to push onto iterative workstack.
        var clean = run_slice;
        if clean[0] == '/' { clean = clean[1..]; }
        var sub_args = tokenize_args(clean);
        if sub_args.tokens.len >= 2 && canonical_command(sub_args.tokens[0]) == "function" {
            let sub_tok = sub_args.tokens[1];
            if ops_function_exists(sub_tok) && stack.len < MAX_FUNCTION_DEPTH {
                var sub_fr = FnExecFrame {
                    next_idx:   0,
                    is_tag:     sub_tok.len > 0 && sub_tok[0] == '#',
                    has_macros: false,
                };
                copy_p128(sub_fr.fn_tok, sub_tok);
                if sub_args.tokens.len >= 3 {
                    let kw = lower_copy32(sub_args.tokens[2]);
                    if kw != "with" {
                        var m_arg: u8[>..] = [];
                        join_args(sub_args, 2, m_arg);
                        if ops_parse_macro_compound(m_arg, sub_fr.macros) {
                            sub_fr.has_macros = true;
                        }
                    }
                }
                stack.push(sub_fr);
            }
            continue;
        }

        g_fn_chain_used += 1;
        executed += 1;
        var sub_res = CommandResult {};
        let _ = ops_dispatch_line(run_slice, sender, is_console, w, pmgr, perms, sub_res);
    }

    return executed, true, true;
}

// Tick-loop consumer for /schedule: fires and removes all due entries (exec_tick <= w.age).
fn tick_scheduled_functions(
    w:     world::World&,
    pmgr:  player::Manager&,
    perms: permission::Engine&,
) -> i32 {
    if g_parity_store.schedules.len == 0 { return 0; }
    var due: ScheduleEntry[>..] = [];
    var i:   i64                = 0;
    while i < g_parity_store.schedules.len {
        if g_parity_store.schedules[i].exec_tick <= w.age {
            due.push(g_parity_store.schedules[i]);
            let last = g_parity_store.schedules.len - 1;
            if i != last { g_parity_store.schedules[i] = g_parity_store.schedules[last]; }
            let _ = g_parity_store.schedules.pop();
        } else {
            i++;
        }
    }
    var total_exec:   i32                                = 0;
    var empty_macros: MacroBinding[..MAX_MACRO_BINDINGS] = [];
    for entry in due {
        let cnt, _, _ = exec_function_by_id(
            entry.id, empty_macros, false, "CONSOLE", true, w, pmgr, perms,
        );
        total_exec += cnt;
    }
    return total_exec;
}

// Protocol-layer drain consumer for /transfer: moves queued TransferCmdEvent items into `out`.
fn drain_transfer_events(out: TransferCmdEvent[>..]&) -> i32 {
    let n = g_parity_store.transfer_events.len;
    for ev in g_parity_store.transfer_events {
        out.push(ev);
    }
    g_parity_store.transfer_events.clear();
    return n as i32;
}

fn ops_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn ops_is_valid_host(host: const u8[:]) -> bool {
    if host.len == 0 || host.len > 64 { return false; }
    for i in host.len {
        let c = host[i];
        if c <= 32 || c == 127 { return false; }
    }
    return true;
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
    if !ok || !ops_is_finite(v) || v <= 0.0 { return 0, false; }
    let scaled = v * mult;
    if !ops_is_finite(scaled) || scaled > 2147483647.0 { return 0, false; }
    let ticks = round(scaled) as i64;
    if ticks <= 0 || ticks > 2147483647 { return 0, false; }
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
        if fn_tok.len == 0 {
            return fail_cmd(res, "Invalid function identifier");
        }
        let is_tag = fn_tok[0] == '#';
        let check_rl: const u8[:] = if is_tag { fn_tok[1..] } else { fn_tok };
        let _, ok_rl = parse_resource_location(check_rl);
        if !ok_rl {
            return fail_cmd(res, "Invalid function identifier");
        }
        var macros: MacroBinding[..MAX_MACRO_BINDINGS] = [];
        var has_macros = false;
        if nargs >= 2 {
            let kw = lower_copy32(args.tokens[2]);
            if kw == "with" {
                if nargs < 4 {
                    return fail_cmd(res, "Usage: /function <name> [with <block|entity|storage> <source> [path]]");
                }
                let src_kind = lower_copy32(args.tokens[3]);
                if src_kind == "block" {
                    if nargs < 6 {
                        return fail_cmd(res, "Usage: /function <name> with block <x> <y> <z> [path]");
                    }
                    if !ops_validate_block_coords(args.tokens[4], args.tokens[5], args.tokens[6], sender, pmgr) {
                        return fail_cmd(res, "Invalid block coordinates after 'with block' in /function");
                    }
                    if nargs >= 7 && !ops_is_valid_nbt_path(args.tokens[7]) {
                        return fail_cmd(res, "Invalid NBT path after 'with block' in /function");
                    }
                } else if src_kind == "entity" {
                    let src_targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[4]);
                    if !ok_sel || src_targets.indices.len == 0 {
                        return fail_cmd(res, "No entity was found for 'with entity' in /function");
                    }
                    if nargs >= 5 && !ops_is_valid_nbt_path(args.tokens[5]) {
                        return fail_cmd(res, "Invalid NBT path after 'with entity' in /function");
                    }
                } else if src_kind == "storage" {
                    let _, ok_srl = parse_resource_location(args.tokens[4]);
                    if !ok_srl {
                        return fail_cmd(res, "Invalid storage ID after 'with storage' in /function");
                    }
                    if nargs >= 5 && !ops_is_valid_nbt_path(args.tokens[5]) {
                        return fail_cmd(res, "Invalid NBT path after 'with storage' in /function");
                    }
                } else {
                    return fail_cmd(res, "Expected 'block', 'entity', or 'storage' after 'with' in /function");
                }
            } else {
                var macro_arg: u8[>..] = [];
                join_args(args, 2, macro_arg);
                let _, ok_snbt = parse_snbt(macro_arg);
                if !ok_snbt || macro_arg.len == 0 || macro_arg[0] != '{'
                    || !ops_parse_macro_compound(macro_arg, macros) {
                    return fail_cmd(res, "Invalid macro arguments in /function");
                }
                has_macros = true;
            }
        }
        let executed, found_fn, macro_ok = exec_function_by_id(
            fn_tok, macros, has_macros, sender, is_console, w, pmgr, perms,
        );
        if !found_fn {
            var err: u8[>..] = [];
            format(err, "Unknown function ", fn_tok);
            return fail_cmd(res, err);
        }
        if !macro_ok {
            return fail_cmd(res, "Failed to instantiate macro in /function");
        }
        res.arg_i32 = executed;
        var buf: u8[>..] = [];
        format(buf, "Executed ", executed, " command(s) from function '", fn_tok, "'");
        set_out(res, buf);
        return true;
    }

    return dispatch_parity_ops_non_fn(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}

fn dispatch_parity_ops_non_fn(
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
            if sid.len == 0 || sid.len > 64 {
                return fail_cmd(res, "Invalid function ID in /schedule clear");
            }
            var removed: i32 = 0;
            var i:       i64 = 0;
            while i < g_parity_store.schedules.len {
                if ops_function_matches_id(g_parity_store.schedules[i].id, sid) {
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
            if fid.len == 0 || fid.len > 64 {
                return fail_cmd(res, "Invalid function ID in /schedule");
            }
            let fid_is_tag = fid[0] == '#';
            let fid_rl: const u8[:] = if fid_is_tag { fid[1..] } else { fid };
            let _, ok_rl = parse_resource_location(fid_rl);
            if !ok_rl { return fail_cmd(res, "Invalid function ID in /schedule"); }
            let ticks, ok_t = parse_schedule_ticks(args.tokens[3]);
            if !ok_t { return fail_cmd(res, "Invalid time duration in /schedule"); }
            var replace_mode = true;
            if nargs >= 4 {
                let m = lower_copy32(args.tokens[4]);
                if m == "append" { replace_mode = false; }
                else if m != "replace" { return fail_cmd(res, "Expected 'append' or 'replace' in /schedule"); }
            }
            if w.age > 9223372036854775807 - ticks {
                return fail_cmd(res, "Scheduled tick overflows world age");
            }
            let target_tick = w.age + ticks;
            var fid_key: u8[..64] = "";
            copy_p64(fid_key, fid);
            if replace_mode {
                var i: i64 = 0;
                while i < g_parity_store.schedules.len {
                    if ops_function_matches_id(g_parity_store.schedules[i].id, fid) {
                        let last = g_parity_store.schedules.len - 1;
                        if i != last { g_parity_store.schedules[i] = g_parity_store.schedules[last]; }
                        let _ = g_parity_store.schedules.pop();
                    } else {
                        i++;
                    }
                }
            }
            if g_parity_store.schedules.len >= MAX_SCHEDULE_QUEUE {
                return fail_cmd(res, "Schedule queue is full");
            }
            var rec = ScheduleEntry {};
            rec.id = fid_key;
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
            if filter != "all" && filter != "enabled" && filter != "available" {
                return fail_cmd(res, "Usage: /datapack list [available|enabled]");
            }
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
            var ticks = w.age - g_debug_start_tick;
            if ticks < 0 { ticks = 0; }
            res.arg_i32 = if ticks > 2147483647 { 2147483647 } else { ticks as i32 };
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
        if !ops_is_valid_host(host) {
            return fail_cmd(res, "Invalid hostname in /transfer");
        }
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
        if g_parity_store.transfer_events.len + targets.indices.len > MAX_TRANSFER_QUEUE {
            return fail_cmd(res, "Transfer queue is full");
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
        if query.len == 0 {
            return fail_cmd(res, "Invalid empty query in /fetchprofile");
        }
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

    // --- /publish [allowCommands] [port] & /unpublish (Bedrock form also advertises [gamemode] [port]) ---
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
            let p64, ok_p = parse_strict_i64(args.tokens[2]);
            if ok_p {
                if p64 < 0 || p64 > 65535 { return fail_cmd(res, "Invalid port in /publish"); }
                port = p64 as i32;
            } else {
                let g, ok_g = parse_gamemode(args.tokens[2]);
                if !ok_g {
                    return fail_cmd(res, if nargs >= 3 { "Unknown gamemode in /publish" } else { "Invalid port in /publish" });
                }
                gm = g as u8;
            }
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
