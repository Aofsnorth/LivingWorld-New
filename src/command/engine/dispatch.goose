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
    return dispatch_execute_impl(cmd, args, nargs, sender, is_console, w, pmgr, false, empty_mobs, perms, res);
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
    if cmd != "return" { return false; }
    if !check_perm_level(sender, is_console, perms, "return", permission::OP_LEVEL_GAMEMASTER, false) {
        res = deny(res, "return");
        return true;
    }
    if nargs < 1 {
        return fail_cmd(res, "Usage: /return (<value> | fail | run <command>)");
    }
    let sub = lower_copy32(args.tokens[1]);
    if sub == "fail" {
        res.ok = false;
        res.arg_i32 = 0;
        set_out(res, "Returned failure");
        return true;
    }
    if sub == "run" {
        if nargs < 2 {
            return fail_cmd(res, "Usage: /return run <command>");
        }
        var sub_args = ArgList {};
        var i: i64 = 2;
        while i < args.tokens.len {
            if sub_args.tokens.len < 32 { sub_args.tokens.push(args.tokens[i]); }
            i++;
        }
        let sub_cmd = canonical_command(sub_args.tokens[0]);
        let sub_nargs = sub_args.tokens.len - 1;
        if dispatch_execute(sub_cmd, sub_args, sub_nargs, sender, is_console, w, pmgr, perms, res) {
            return true;
        }
        if dispatch_inner(sub_cmd, sub_args, sub_nargs, sender, is_console, w, pmgr, perms, res) {
            return true;
        }
        return fail_cmd(res, "Unknown command in /return run");
    }
    let val64, ok_v = parse_strict_i64(args.tokens[1]);
    if !ok_v || val64 < -2147483648 || val64 > 2147483647 {
        return fail_cmd(res, "Invalid integer return value");
    }
    res.ok = true;
    res.arg_i32 = val64 as i32;
    var buf: u8[>..] = [];
    format(buf, "Returned ", res.arg_i32);
    set_out(res, buf);
    return true;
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

    if dispatch_return(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return res; }
    if dispatch_execute(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return res; }
    if dispatch_inner(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return res; }

    res.ok = false;
    var err_buf: u8[>..] = [];
    format(err_buf, "Unknown command: /", args.tokens[0], ". Try /help");
    set_out(res, err_buf);
    return res;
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
    var res = CommandResult {};
    var line = config::trim_ws(raw_line);
    if line.len == 0 { return res; }
    if line[0] == '/' { line = line[1..]; }

    var args = tokenize_args(line);
    if args.tokens.len == 0 { return res; }

    let cmd = canonical_command(args.tokens[0]);
    let nargs = args.tokens.len - 1;

    if dispatch_execute_impl(cmd, args, nargs, sender, is_console, w, pmgr, true, mobs, perms, res) {
        return res;
    }
    if dispatch_damage_with_mobs(cmd, args, nargs, sender, is_console, w, pmgr, mobs, perms, res) {
        return res;
    }
    return dispatch(sender, is_console, raw_line, w, pmgr, perms);
}
