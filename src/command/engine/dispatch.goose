// Built-in server command dispatcher router (delegates to cmd_admin, cmd_world, cmd_player,
// cmd_damage, and Java 26.3 /execute engine with lightweight scoreboard support).
namespace command;

import std;
import math;
import core.config;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import entity.player;
import entity.mob;
import command.parser.parser;
import command.selector.selector;
import command.handlers.admin;
import command.handlers.world;
import command.handlers.player;
import command.handlers.player_meta;
import command.handlers.damage;

// =============================================================================
// Lightweight Command-Layer Scoreboard Store (for /execute if score & store)
// =============================================================================

import command.engine.dispatch_exec_cond;
import command.engine.dispatch_execute;

const DISP_MAX_LINE_LEN: i64 = 32767;
const DISP_MAX_DEPTH:    i32 = 16;

var g_disp_depth: i32 = 0;

fn disp_clamp_nargs(args: ArgList&, nargs: i64) -> i64 {
    let max_nargs: i64 = if args.tokens.len > 0 { args.tokens.len - 1 } else { 0 };
    if nargs < 0 { return 0; }
    if nargs > max_nargs { return max_nargs; }
    return nargs;
}

fn disp_set_unknown(res: CommandResult&, raw_cmd: const u8[:]) {
    res.ok = false;
    var err_buf: u8[>..] = [];
    format(err_buf, "Unknown command: /", raw_cmd, ". Try /help");
    set_out(res, err_buf);
    set_i18n1(res, "commands.generic.unknown", raw_cmd);
}

fn disp_run(
    sender:     const u8[:],
    is_console: bool,
    raw_line:   const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    has_mobs:   bool,
    mobs:       mob::Store&,
    perms:      permission::Engine&,
) -> CommandResult {
    var res = CommandResult {};
    if g_disp_depth >= DISP_MAX_DEPTH {
        res.ok = false;
        set_out(res, "Command recursion depth limit exceeded");
        return res;
    }
    g_disp_depth++;
    defer { g_disp_depth--; }

    if raw_line.len > DISP_MAX_LINE_LEN {
        res.ok = false;
        set_out(res, "Command too long");
        return res;
    }

    var line = config::trim_ws(raw_line);
    if line.len == 0 { return res; }
    if line[0] == '/' {
        line = config::trim_ws(line[1..]);
        if line.len == 0 { return res; }
    }

    var args = tokenize_args(line);
    if args.tokens.len == 0 { return res; }

    let cmd = canonical_command(args.tokens[0]);
    let nargs = args.tokens.len - 1;

    if dispatch_return_impl(cmd, args, nargs, sender, is_console, w, pmgr, has_mobs, mobs, perms, res) {
        return res;
    }
    if dispatch_execute_impl(cmd, args, nargs, sender, is_console, w, pmgr, has_mobs, mobs, perms, res) {
        return res;
    }
    if has_mobs {
        if dispatch_coexistence_route(cmd, args, sender, is_console, perms, res) {
            return res;
        }
        if dispatch_damage_with_mobs(cmd, args, nargs, sender, is_console, w, pmgr, mobs, perms, res) {
            return res;
        }
    }
    if dispatch_inner(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) {
        return res;
    }

    disp_set_unknown(res, args.tokens[0]);
    return res;
}

fn dispatch_execute(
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
    var empty_mobs = mob::Store {};
    let eff_nargs = disp_clamp_nargs(args, nargs);
    return dispatch_execute_impl(cmd, args, eff_nargs, sender, is_console, w, pmgr, false, empty_mobs, perms, res);
}

fn dispatch_return(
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
    var empty_mobs = mob::Store {};
    let eff_nargs = disp_clamp_nargs(args, nargs);
    return dispatch_return_impl(cmd, args, eff_nargs, sender, is_console, w, pmgr, false, empty_mobs, perms, res);
}

fn dispatch(
    sender:     const u8[:],
    is_console: bool,
    raw_line:   const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
) -> CommandResult {
    var empty_mobs = mob::Store {};
    return disp_run(sender, is_console, raw_line, w, pmgr, false, empty_mobs, perms);
}

// Extended dispatcher that also resolves entity selectors against living mobs in mob::Store.
fn dispatch_with_mobs(
    sender:     const u8[:],
    is_console: bool,
    raw_line:   const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    mobs:       mob::Store&,
    perms:      permission::Engine&,
) -> CommandResult {
    return disp_run(sender, is_console, raw_line, w, pmgr, true, mobs, perms);
}
