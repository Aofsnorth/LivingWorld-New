// Admin, moderation, and chat commands
// (/help, /lwversion, /list, /stop, /op, /deop, /ops, /kick, /ban, /pardon, /msg, /me, /perm, /whitelist, /say).
namespace command;

import std;
import core.version;
import core.access;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser.parser;
import command.selector.selector;
import command.state.registry;

import command.handlers.admin_bans;

// Module-level non-aliasing reusable scratch buffers for admin command formatting.
var g_cmd_admin_out: u8[>..] = [];
var g_cmd_admin_arg: u8[>..] = [];

fn effective_caller_op_level(sender: const u8[:], is_console: bool, perms: permission::Engine&) -> u8 {
    let eff_console = if g_exec_override.active && g_exec_override.has_perm_sender {
        g_exec_override.perm_is_console
    } else {
        is_console
    };
    if eff_console { return permission::OP_LEVEL_OWNER; }
    let eff_sender: const u8[:] = if g_exec_override.active && g_exec_override.has_perm_sender {
        g_exec_override.perm_sender
    } else {
        sender
    };
    return permission::op_level_of(perms, eff_sender);
}

fn dispatch_admin(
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
    // --- /help [command] ------------------------------------------------------------
    if cmd == "help" {
        if !check_perm_level(sender, is_console, perms, "help", permission::OP_LEVEL_NONE, true) { res = deny(res, "help"); return true; }
        g_cmd_admin_out.clear();
        if nargs >= 1 {
            if !format_help_detail(args.tokens[1], g_cmd_admin_out) {
                return fail_cmd(res, "Unknown command. Try /help");
            }
            set_out(res, g_cmd_admin_out);
            return true;
        }
        format_help_list(sender, is_console, perms, g_cmd_admin_out);
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /lwversion (alias: /ver) ---------------------------------------------------
    if cmd == "lwversion" {
        if !check_perm_level(sender, is_console, perms, "lwversion", permission::OP_LEVEL_NONE, true) { res = deny(res, "lwversion"); return true; }
        g_cmd_admin_out.clear();
        let cur = version::current();
        format(
            g_cmd_admin_out,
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
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /list [uuids] --------------------------------------------------------------
    if cmd == "list" {
        if !check_perm_level(sender, is_console, perms, "list", permission::OP_LEVEL_NONE, true) { res = deny(res, "list"); return true; }
        let show_uuids = nargs >= 1 && lower_copy32(args.tokens[1]) == "uuids";
        let cnt = player::online_count(pmgr);
        res.arg_i32 = cnt;
        g_cmd_admin_out.clear();
        format(g_cmd_admin_out, cnt, " player(s) online: ");
        var first = true;
        for p in pmgr.players {
            if !p.online { continue; }
            if !first { g_cmd_admin_out.append(", "); }
            g_cmd_admin_out.append(p.username);
            if show_uuids {
                format(g_cmd_admin_out, " (eid=", p.entity_id, ")");
            }
            first = false;
        }
        if first { g_cmd_admin_out.append("none"); }
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /stop ----------------------------------------------------------------------
    if cmd == "stop" {
        if !check_perm_level(sender, is_console, perms, "stop", permission::OP_LEVEL_OWNER, false) { res = deny(res, "stop"); return true; }
        res.request_stop = true;
        res.action = CommandActionKind.StopServer;
        set_out(res, "Stopping LivingWorld server...");
        return true;
    }

    // --- /op & /deop ----------------------------------------------------------------
    if cmd == "op" || cmd == "deop" {
        if !check_perm_level(sender, is_console, perms, cmd, permission::OP_LEVEL_ADMIN, false) { res = deny(res, cmd); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /op <player> [1..4] | /deop <player>");
            return true;
        }
        var target_name: u8[..32] = "";
        let pidx = find_player_ci(pmgr, args.tokens[1]);
        if pidx >= 0 {
            let uname = pmgr.players[pidx].username;
            for i in uname.len { if i < 32 { target_name.push(uname[i]); } }
        } else {
            let raw = args.tokens[1];
            for i in raw.len { if i < 32 { target_name.push(raw[i]); } }
        }
        if target_name.len == 0 {
            return fail_cmd(res, "Invalid player name");
        }
        let caller_level = effective_caller_op_level(sender, is_console, perms);
        let target_cur_level = permission::op_level_of(perms, target_name);
        if target_cur_level > caller_level {
            return fail_cmd(res, "Cannot modify op status of a higher-ranked operator");
        }
        let granting = cmd == "op";
        if granting {
            if caller_level < 1 {
                return fail_cmd(res, "Cannot grant op level higher than your own");
            }
            var level: u8 = if caller_level > permission::OP_LEVEL_OWNER { permission::OP_LEVEL_OWNER } else { caller_level };
            if nargs >= 2 {
                let parsed, ok_lvl = parse_strict_i64(args.tokens[2]);
                if !ok_lvl || parsed < 1 || parsed > 4 {
                    res.ok = false;
                    set_out(res, "Op level must be between 1 and 4");
                    return true;
                }
                if (parsed as u8) > caller_level {
                    return fail_cmd(res, "Cannot grant op level higher than your own");
                }
                level = parsed as u8;
            }
            if level > caller_level { level = caller_level; }
            permission::set_op_level(perms, target_name, level);
            let _ = access::add_op(access::g_ops, target_name);
            res.action = CommandActionKind.OpChange;
            set_target(res, target_name);
            set_extra(res, "You are now a server operator");
            set_extra_i18n(res, "commands.op.message");
            res.arg_i32 = level;
            g_cmd_admin_out.clear();
            format(g_cmd_admin_out, "Opped ", target_name, " (level ", level, ")");
            set_out(res, g_cmd_admin_out);
            set_i18n1(res, "commands.op.success", target_name);
            return true;
        }
        permission::set_op(perms, target_name, false);
        let _ = access::remove_op(access::g_ops, target_name);
        res.action = CommandActionKind.OpChange;
        set_target(res, target_name);
        set_extra(res, "You are no longer a server operator");
        set_extra_i18n(res, "commands.deop.message");
        res.arg_i32 = 0;
        g_cmd_admin_out.clear();
        format(g_cmd_admin_out, "De-opped ", target_name);
        set_out(res, g_cmd_admin_out);
        set_i18n1(res, "commands.deop.success", target_name);
        return true;
    }

    // --- /ops -----------------------------------------------------------------------
    if cmd == "ops" {
        if !check_perm_level(sender, is_console, perms, "op", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "op"); return true; }
        g_cmd_admin_out.clear();
        g_cmd_admin_out.append("Operators: ");
        var count: i32 = 0;
        for u in perms.users {
            if u.is_op || u.op_level > 0 {
                if count > 0 { g_cmd_admin_out.append(", "); }
                g_cmd_admin_out.append(u.username);
                count++;
            }
        }
        if count == 0 { g_cmd_admin_out.append("none"); }
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /kick ----------------------------------------------------------------------
    if cmd == "kick" {
        if !check_perm_level(sender, is_console, perms, "kick", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "kick"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /kick <targets> [reason]");
            return true;
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        g_cmd_admin_arg.clear();
        if nargs >= 2 {
            join_args(args, 2, g_cmd_admin_arg);
        } else {
            g_cmd_admin_arg.append("Kicked by an operator");
        }
        let first_idx = targets.indices[0];
        res.action = CommandActionKind.KickPlayer;
        set_target(res, pmgr.players[first_idx].username);
        set_extra(res, g_cmd_admin_arg);
        res.arg_i32 = targets.indices.len as i32;
        g_cmd_admin_out.clear();
        if targets.indices.len == 1 {
            format(g_cmd_admin_out, "Kicked ", pmgr.players[first_idx].username, ": ", g_cmd_admin_arg);
        } else {
            format(g_cmd_admin_out, "Kicked ", targets.indices.len, " player(s): ", g_cmd_admin_arg);
        }
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /ban -----------------------------------------------------------------------
    if cmd == "ban" {
        if !check_perm_level(sender, is_console, perms, "ban", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "ban"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /ban <player> [reason]");
            return true;
        }
        var target_name: u8[..32] = "";
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if ok_sel && targets.indices.len > 0 {
            let pidx = targets.indices[0];
            let uname = pmgr.players[pidx].username;
            for i in uname.len { if i < 32 { target_name.push(uname[i]); } }
        } else if args.tokens[1].len > 0 && args.tokens[1][0] != '@' {
            let raw = args.tokens[1];
            for i in raw.len { if i < 32 { target_name.push(raw[i]); } }
        } else {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        g_cmd_admin_arg.clear();
        if nargs >= 2 {
            join_args(args, 2, g_cmd_admin_arg);
        } else {
            g_cmd_admin_arg.append("Banned by an operator");
        }
        let _ = ban_player(g_bans, target_name, g_cmd_admin_arg);
        res.action = CommandActionKind.BanPlayer;
        set_target(res, target_name);
        set_extra(res, g_cmd_admin_arg);
        g_cmd_admin_out.clear();
        format(g_cmd_admin_out, "Banned ", target_name, ": ", g_cmd_admin_arg);
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /pardon --------------------------------------------------------------------
    if cmd == "pardon" {
        if !check_perm_level(sender, is_console, perms, "ban", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "ban"); return true; }
        if nargs < 1 || args.tokens[1].len == 0 {
            res.ok = false;
            set_out(res, "Usage: /pardon <player>");
            return true;
        }
        let removed = pardon_player(g_bans, args.tokens[1]);
        if !removed {
            res.ok = false;
            set_out(res, "Player is not banned");
            return true;
        }
        set_target(res, args.tokens[1]);
        g_cmd_admin_out.clear();
        format(g_cmd_admin_out, "Unbanned ", args.tokens[1]);
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /msg (aliases: /tell, /w) --------------------------------------------------
    if cmd == "msg" {
        if !check_perm_level(sender, is_console, perms, "msg", permission::OP_LEVEL_NONE, true) { res = deny(res, "msg"); return true; }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /msg <player> <text>");
            return true;
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        let pidx = targets.indices[0];
        g_cmd_admin_arg.clear();
        join_args(args, 2, g_cmd_admin_arg);
        res.action = CommandActionKind.PrivateMessage;
        set_target(res, pmgr.players[pidx].username);
        res.arg_i32 = targets.indices.len as i32;
        g_cmd_admin_out.clear();
        format(g_cmd_admin_out, "[", sender, " -> you] ", g_cmd_admin_arg);
        set_extra(res, g_cmd_admin_out);
        g_cmd_admin_out.clear();
        format(g_cmd_admin_out, "[you -> ", pmgr.players[pidx].username, "] ", g_cmd_admin_arg);
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /me ------------------------------------------------------------------------
    if cmd == "me" {
        if !check_perm_level(sender, is_console, perms, "me", permission::OP_LEVEL_NONE, true) { res = deny(res, "me"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /me <action>");
            return true;
        }
        g_cmd_admin_arg.clear();
        join_args(args, 1, g_cmd_admin_arg);
        g_cmd_admin_out.clear();
        format(g_cmd_admin_out, "* ", sender, " ", g_cmd_admin_arg);
        res.action = CommandActionKind.BroadcastChat;
        set_extra(res, g_cmd_admin_out);
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /perm (aliases: /perms, /permission) ---------------------------------------
    if cmd == "perm" {
        if !check_perm_level(sender, is_console, perms, "perm", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "perm"); return true; }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /perm <check|group|set|grant|revoke|unset|oplevel|bypass> <player> <node|group|level|bool> [true|false]");
            return true;
        }
        g_cmd_admin_out.clear();
        let sub = lower_copy32(args.tokens[1]);
        let target = args.tokens[2];
        let val = args.tokens[3];

        if sub == "check" {
            let ok_allow = permission::allowed(perms, target, val, false, false);
            let pref = permission::prefix_for(perms, target);
            format(g_cmd_admin_out, "RBAC check ", target, " (prefix=", pref, ") ", val, ": allowed=", if ok_allow { "true" } else { "false" });
            set_out(res, g_cmd_admin_out);
            return true;
        }
        if sub == "group" {
            permission::add_user_group(perms, target, val);
            let pref = permission::prefix_for(perms, target);
            format(g_cmd_admin_out, "Assigned ", target, " to group ", val, " (prefix=", pref, ")");
            set_out(res, g_cmd_admin_out);
            return true;
        }
        if sub == "grant" {
            permission::set_user_permission(perms, target, val, true);
            set_out(res, "Permission granted");
            return true;
        }
        if sub == "revoke" {
            permission::set_user_permission(perms, target, val, false);
            set_out(res, "Permission revoked");
            return true;
        }
        if sub == "unset" {
            let removed = permission::unset_user_permission(perms, target, val);
            set_out(res, if removed { "Permission unset" } else { "Permission node not set" });
            return true;
        }
        if sub == "oplevel" {
            let lvl64, ok_l = parse_strict_i64(val);
            if !ok_l || lvl64 < 0 || lvl64 > 4 {
                res.ok = false;
                set_out(res, "Op level must be between 0 and 4");
                return true;
            }
            let caller_level = effective_caller_op_level(sender, is_console, perms);
            if (lvl64 as u8) > caller_level {
                return fail_cmd(res, "Cannot set op level higher than your own");
            }
            var target_name: u8[..32] = "";
            let pidx = find_player_ci(pmgr, target);
            if pidx >= 0 {
                let uname = pmgr.players[pidx].username;
                for i in uname.len { if i < 32 { target_name.push(uname[i]); } }
            } else {
                for i in target.len { if i < 32 { target_name.push(target[i]); } }
            }
            if target_name.len == 0 {
                return fail_cmd(res, "Invalid player name");
            }
            if permission::op_level_of(perms, target_name) > caller_level {
                return fail_cmd(res, "Cannot modify op level of a higher-ranked operator");
            }
            permission::set_op_level(perms, target_name, lvl64 as u8);
            if lvl64 > 0 {
                let _ = access::add_op(access::g_ops, target_name);
            } else {
                let _ = access::remove_op(access::g_ops, target_name);
            }
            res.action = CommandActionKind.OpChange;
            set_target(res, target_name);
            res.arg_i32 = lvl64 as i32;
            set_extra(res, if lvl64 > 0 { "You are now a server operator" } else { "You are no longer a server operator" });
            set_extra_i18n(res, if lvl64 > 0 { "commands.op.message" } else { "commands.deop.message" });
            format(g_cmd_admin_out, "Set op level of ", target_name, " to ", lvl64);
            set_out(res, g_cmd_admin_out);
            return true;
        }
        if sub == "bypass" {
            let btok = lower_copy32(val);
            if btok != "true" && btok != "false" {
                return fail_cmd(res, "Expected true or false for /perm bypass");
            }
            let allow_bypass = btok == "true";
            permission::set_bypasses_player_limit(perms, target, allow_bypass);
            format(g_cmd_admin_out, "Set bypasses_player_limit=", if allow_bypass { "true" } else { "false" }, " for ", target);
            set_out(res, g_cmd_admin_out);
            return true;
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
                    return true;
                }
            }
            permission::set_user_permission(perms, target, val, allow);
            format(g_cmd_admin_out, "Set permission ", val, "=", if allow { "true" } else { "false" }, " for ", target);
            set_out(res, g_cmd_admin_out);
            return true;
        }
        res.ok = false;
        set_out(res, "Usage: /perm <check|group|set|grant|revoke|unset|oplevel|bypass> <player> <node|group|level|bool> [true|false]");
        return true;
    }

    return dispatch_admin_server(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}
