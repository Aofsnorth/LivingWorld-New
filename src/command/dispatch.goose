// Built-in server command dispatcher router (delegates to cmd_admin, cmd_world, cmd_player, cmd_damage).
namespace command;

import std;
import core.config;
import gameplay.permission;
import world.world;
import entity.player;
import entity.mob;
import command.parser;
import command.cmd_admin;
import command.cmd_world;
import command.cmd_player;
import command.cmd_damage;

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

    if dispatch_admin(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return res; }
    if dispatch_world(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return res; }
    if dispatch_player(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return res; }
    if dispatch_damage(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return res; }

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

    if dispatch_damage_with_mobs(cmd, args, nargs, sender, is_console, w, pmgr, mobs, perms, res) {
        return res;
    }
    return dispatch(sender, is_console, raw_line, w, pmgr, perms);
}
