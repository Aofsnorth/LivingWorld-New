// Built-in server command dispatcher router (delegates to cmd_admin, cmd_world, cmd_player).
namespace command;

import std;
import core.config;
import gameplay.permission;
import world.world;
import entity.player;
import gameplay.command.parser;
import gameplay.command.cmd_admin;
import gameplay.command.cmd_world;
import gameplay.command.cmd_player;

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

    res.ok = false;
    var err_buf: u8[>..] = [];
    format(err_buf, "Unknown command: /", args.tokens[0], ". Try /help");
    set_out(res, err_buf);
    return res;
}
