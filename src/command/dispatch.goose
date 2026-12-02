// Built-in server command dispatcher router (delegates to cmd_admin, cmd_world, cmd_player,
// cmd_damage, and Java 26.3 /execute engine with lightweight scoreboard support).
//
// Invariants:
// - Trims leading/trailing whitespace and strips a single optional leading `'/'` before tokenizing.
// - Every command handler enforces RBAC permission / op-level checks before mutating world,
//   player, or mob state; console senders (`is_console == true`) bypass player op restrictions.
// - `dispatch_with_mobs` routes `/execute` and `/damage` against live `mob::Store` before falling
//   back to `dispatch`.
namespace command;

import std;
import math;
import core.config;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import entity.player;
import entity.mob;
import command.parser;
import command.selector;
import command.cmd_admin;
import command.cmd_world;
import command.cmd_player;
import command.cmd_player_meta;
import command.cmd_damage;

// =============================================================================
// Lightweight Command-Layer Scoreboard Store (for /execute if score & store)
// =============================================================================

import command.dispatch_exec_cond;
import command.dispatch_execute;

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
