// Admin, moderation, and chat commands (/help, /lwversion, /list, /stop, /op, /deop, /ops, /kick, /msg, /me, /perm, /say).
namespace command;

import std;
import core.version;
import core.config;
import core.access;
import gameplay.blocks;
import gameplay.item;
import gameplay.permission;
import gameplay.experience;
import world.world;
import world.weather;
import entity.player;
import command.parser;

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
    // --- /help ----------------------------------------------------------------------
    if cmd == "help" {
        if !check_perm(sender, is_console, perms, "help", true) { res = deny(res, "help"); return true; }
        if is_console || permission::is_op(perms, sender) {
            set_out(res, "Commands: /help /list /lwversion /msg /me /say /gamemode /tp /give /time /weather /summon /setblock /fill /xp /effect /op /deop /ops /whitelist /kick /perm /stop");
        } else {
            set_out(res, "Commands: /help /list /lwversion /msg /me");
        }
        return true;
    }

    // --- /lwversion (alias: /ver) ---------------------------------------------------
    if cmd == "lwversion" {
        if !check_perm(sender, is_console, perms, "lwversion", true) { res = deny(res, "lwversion"); return true; }
        let cur = version::current();
        var buf: u8[>..] = [];
        format(
            buf,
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
        set_out(res, buf);
        return true;
    }

    // --- /list ----------------------------------------------------------------------
    if cmd == "list" {
        if !check_perm(sender, is_console, perms, "list", true) { res = deny(res, "list"); return true; }
        let cnt = player::online_count(pmgr);
        var buf: u8[>..] = [];
        format(buf, cnt, " player(s) online: ");
        var first = true;
        for p in pmgr.players {
            if !p.online { continue; }
            if !first { buf.append(", "); }
            buf.append(p.username);
            first = false;
        }
        if first { buf.append("none"); }
        set_out(res, buf);
        return true;
    }

    // --- /stop ----------------------------------------------------------------------
    if cmd == "stop" {
        if !check_perm(sender, is_console, perms, "stop", false) { res = deny(res, "stop"); return true; }
        res.request_stop = true;
        res.action = CommandActionKind.StopServer;
        set_out(res, "Stopping LivingWorld server...");
        return true;
    }

    // --- /op & /deop ----------------------------------------------------------------
    if cmd == "op" || cmd == "deop" {
        if !check_perm(sender, is_console, perms, cmd, false) { res = deny(res, cmd); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /op <player> | /deop <player>");
            return true;
        }
        let target = args.tokens[1];
        let granting = cmd == "op";
        permission::set_op(perms, target, granting);
        if granting {
            let _ = access::add_op(access::g_ops, target);
        } else {
            let _ = access::remove_op(access::g_ops, target);
        }
        res.action = CommandActionKind.OpChange;
        set_target(res, target);
        res.arg_i32 = if granting { 1 } else { 0 };
        var buf: u8[>..] = [];
        format(buf, if granting { "Opped " } else { "De-opped " }, target);
        set_out(res, buf);
        return true;
    }

    // --- /ops -----------------------------------------------------------------------
    if cmd == "ops" {
        if !check_perm(sender, is_console, perms, "op", false) { res = deny(res, "op"); return true; }
        var buf: u8[>..] = [];
        buf.append("Operators: ");
        var count: i32 = 0;
        for u in perms.users {
            if u.is_op {
                if count > 0 { buf.append(", "); }
                buf.append(u.username);
                count++;
            }
        }
        if count == 0 { buf.append("none"); }
        set_out(res, buf);
        return true;
    }

    // --- /kick ----------------------------------------------------------------------
    if cmd == "kick" {
        if !check_perm(sender, is_console, perms, "kick", false) { res = deny(res, "kick"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /kick <player> [reason]");
            return true;
        }
        let pidx = find_player_ci(pmgr, args.tokens[1]);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        var reason: u8[>..] = [];
        if nargs >= 2 {
            join_args(args, 2, reason);
        } else {
            reason.append("Kicked by an operator");
        }
        res.action = CommandActionKind.KickPlayer;
        set_target(res, pmgr.players[pidx].username);
        set_extra(res, reason);
        var buf: u8[>..] = [];
        format(buf, "Kicked ", pmgr.players[pidx].username, ": ", reason);
        set_out(res, buf);
        return true;
    }

    // --- /msg (aliases: /tell, /w) --------------------------------------------------
    if cmd == "msg" {
        if !check_perm(sender, is_console, perms, "msg", true) { res = deny(res, "msg"); return true; }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /msg <player> <text>");
            return true;
        }
        let pidx = find_player_ci(pmgr, args.tokens[1]);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        var body: u8[>..] = [];
        join_args(args, 2, body);
        res.action = CommandActionKind.PrivateMessage;
        set_target(res, pmgr.players[pidx].username);
        var to_target: u8[>..] = [];
        format(to_target, "[", sender, " -> you] ", body);
        set_extra(res, to_target);
        var to_sender: u8[>..] = [];
        format(to_sender, "[you -> ", pmgr.players[pidx].username, "] ", body);
        set_out(res, to_sender);
        return true;
    }

    // --- /me ------------------------------------------------------------------------
    if cmd == "me" {
        if !check_perm(sender, is_console, perms, "me", true) { res = deny(res, "me"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /me <action>");
            return true;
        }
        var body: u8[>..] = [];
        join_args(args, 1, body);
        var msg: u8[>..] = [];
        format(msg, "* ", sender, " ", body);
        res.action = CommandActionKind.BroadcastChat;
        set_extra(res, msg);
        set_out(res, msg);
        return true;
    }

    // --- /perm (aliases: /perms, /permission) ---------------------------------------
    if cmd == "perm" {
        if !check_perm(sender, is_console, perms, "perm", false) { res = deny(res, "perm"); return true; }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /perm <check|group|set|grant|revoke> <player> <node|group> [true|false]");
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        let target = args.tokens[2];
        let val = args.tokens[3];

        if sub == "check" {
            let ok_allow = permission::allowed(perms, target, val, false, false);
            let pref = permission::prefix_for(perms, target);
            var buf: u8[>..] = [];
            format(buf, "RBAC check ", target, " (prefix=", pref, ") ", val, ": allowed=", if ok_allow { "true" } else { "false" });
            set_out(res, buf);
            return true;
        }
        if sub == "group" {
            permission::add_user_group(perms, target, val);
            let pref = permission::prefix_for(perms, target);
            var buf: u8[>..] = [];
            format(buf, "Assigned ", target, " to group ", val, " (prefix=", pref, ")");
            set_out(res, buf);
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
            var buf: u8[>..] = [];
            format(buf, "Set permission ", val, "=", if allow { "true" } else { "false" }, " for ", target);
            set_out(res, buf);
            return true;
        }
        res.ok = false;
        set_out(res, "Usage: /perm <check|group|set|grant|revoke> <player> <node|group> [true|false]");
        return true;
    }

    // --- /whitelist <on|off|add|remove|list> ----------------------------------------
    if cmd == "whitelist" {
        if !check_perm(sender, is_console, perms, "whitelist", false) { res = deny(res, "whitelist"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /whitelist <on|off|add|remove|list> [player]");
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "on" {
            access::set_whitelist_enabled(access::g_whitelist, true);
            set_out(res, "Whitelist enabled");
            return true;
        }
        if sub == "off" {
            access::set_whitelist_enabled(access::g_whitelist, false);
            set_out(res, "Whitelist disabled");
            return true;
        }
        if sub == "list" {
            var sorted: u8[..32][>..] = [];
            access::list_sorted(access::g_whitelist, sorted);
            var buf: u8[>..] = [];
            format(buf, "Whitelist (", if access::g_whitelist.enabled { "ON" } else { "OFF" }, "): ");
            for i in sorted.len {
                if i > 0 { buf.append(", "); }
                buf.append(sorted[i]);
            }
            if sorted.len == 0 { buf.append("none"); }
            set_out(res, buf);
            return true;
        }
        if sub == "add" && nargs >= 2 {
            let added = access::add_entry(access::g_whitelist, args.tokens[2]);
            var buf: u8[>..] = [];
            format(buf, if added { "Added " } else { "Already whitelisted: " }, args.tokens[2]);
            set_out(res, buf);
            return true;
        }
        if sub == "remove" && nargs >= 2 {
            let removed = access::remove_entry(access::g_whitelist, args.tokens[2]);
            var buf: u8[>..] = [];
            format(buf, if removed { "Removed " } else { "Not whitelisted: " }, args.tokens[2]);
            set_out(res, buf);
            return true;
        }
        res.ok = false;
        set_out(res, "Usage: /whitelist <on|off|add|remove|list> [player]");
        return true;
    }

    // --- /say -----------------------------------------------------------------------
    if cmd == "say" {
        if !check_perm(sender, is_console, perms, "say", true) { res = deny(res, "say"); return true; }
        var body: u8[>..] = [];
        join_args(args, 1, body);
        var msg: u8[>..] = [];
        format(msg, "[", sender, "] ", body);
        res.action = CommandActionKind.BroadcastChat;
        set_extra(res, msg);
        set_out(res, msg);
        return true;
    }

    return false;
}
