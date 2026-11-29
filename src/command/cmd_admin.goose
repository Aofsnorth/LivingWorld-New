// Admin, moderation, and chat commands
// (/help, /lwversion, /list, /stop, /op, /deop, /ops, /kick, /ban, /pardon, /msg, /me, /perm, /whitelist, /say).
namespace command;

import std;
import core.version;
import core.access;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser;
import command.selector;
import command.registry;

struct BanEntry {
    username: u8[..32]  = "",
    reason:   u8[..128] = "",
}

root struct BanList {
    entries: BanEntry[>..] = [],
}

var g_bans = BanList {};

fn reset_bans() {
    g_bans.entries.clear();
}

fn find_ban_index(bans: BanList&, username: const u8[:]) -> i64 {
    for i in bans.entries.len {
        if eq_ci(bans.entries[i].username, username) { return i; }
    }
    return -1;
}

fn is_banned(username: const u8[:]) -> bool {
    return find_ban_index(g_bans, username) >= 0;
}

fn ban_player(bans: BanList&, username: const u8[:], reason: const u8[:]) -> bool {
    if username.len == 0 { return false; }
    let idx = find_ban_index(bans, username);
    var rec = BanEntry {};
    rec.username = lower_copy32(username);
    let rn = if reason.len < 128 { reason.len } else { 128 };
    for i in rn { rec.reason.push(reason[i]); }
    if idx >= 0 {
        bans.entries[idx] = rec;
        return false;
    }
    bans.entries.push(rec);
    return true;
}

fn pardon_player(bans: BanList&, username: const u8[:]) -> bool {
    let idx = find_ban_index(bans, username);
    if idx < 0 { return false; }
    let last = bans.entries.len - 1;
    if idx != last {
        bans.entries[idx] = bans.entries[last];
    }
    let _ = bans.entries.pop();
    return true;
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
        var buf: u8[>..] = [];
        if nargs >= 1 {
            if !format_help_detail(args.tokens[1], buf) {
                return fail_cmd(res, "Unknown command. Try /help");
            }
            set_out(res, buf);
            return true;
        }
        format_help_list(sender, is_console, perms, buf);
        set_out(res, buf);
        return true;
    }

    // --- /lwversion (alias: /ver) ---------------------------------------------------
    if cmd == "lwversion" {
        if !check_perm_level(sender, is_console, perms, "lwversion", permission::OP_LEVEL_NONE, true) { res = deny(res, "lwversion"); return true; }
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
        if !check_perm_level(sender, is_console, perms, "list", permission::OP_LEVEL_NONE, true) { res = deny(res, "list"); return true; }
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
        let granting = cmd == "op";
        if granting {
            var level: u8 = permission::OP_LEVEL_OWNER;
            if nargs >= 2 {
                let parsed, ok_lvl = parse_strict_i64(args.tokens[2]);
                if !ok_lvl || parsed < 1 || parsed > 4 {
                    res.ok = false;
                    set_out(res, "Op level must be between 1 and 4");
                    return true;
                }
                level = parsed as u8;
            }
            permission::set_op_level(perms, target_name, level);
            let _ = access::add_op(access::g_ops, target_name);
            res.action = CommandActionKind.OpChange;
            set_target(res, target_name);
            set_extra(res, "You are now a server operator");
            res.arg_i32 = level;
            var buf: u8[>..] = [];
            format(buf, "Opped ", target_name, " (level ", level, ")");
            set_out(res, buf);
            return true;
        }
        permission::set_op(perms, target_name, false);
        let _ = access::remove_op(access::g_ops, target_name);
        res.action = CommandActionKind.OpChange;
        set_target(res, target_name);
        set_extra(res, "You are no longer a server operator");
        res.arg_i32 = 0;
        var buf: u8[>..] = [];
        format(buf, "De-opped ", target_name);
        set_out(res, buf);
        return true;
    }

    // --- /ops -----------------------------------------------------------------------
    if cmd == "ops" {
        if !check_perm_level(sender, is_console, perms, "op", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "op"); return true; }
        var buf: u8[>..] = [];
        buf.append("Operators: ");
        var count: i32 = 0;
        for u in perms.users {
            if u.is_op || u.op_level > 0 {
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
        var reason: u8[>..] = [];
        if nargs >= 2 {
            join_args(args, 2, reason);
        } else {
            reason.append("Kicked by an operator");
        }
        let first_idx = targets.indices[0];
        res.action = CommandActionKind.KickPlayer;
        set_target(res, pmgr.players[first_idx].username);
        set_extra(res, reason);
        res.arg_i32 = targets.indices.len as i32;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            format(buf, "Kicked ", pmgr.players[first_idx].username, ": ", reason);
        } else {
            format(buf, "Kicked ", targets.indices.len, " player(s): ", reason);
        }
        set_out(res, buf);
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
        } else if args.tokens[1][0] != '@' {
            let raw = args.tokens[1];
            for i in raw.len { if i < 32 { target_name.push(raw[i]); } }
        } else {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        var reason: u8[>..] = [];
        if nargs >= 2 {
            join_args(args, 2, reason);
        } else {
            reason.append("Banned by an operator");
        }
        let _ = ban_player(g_bans, target_name, reason);
        res.action = CommandActionKind.BanPlayer;
        set_target(res, target_name);
        set_extra(res, reason);
        var buf: u8[>..] = [];
        format(buf, "Banned ", target_name, ": ", reason);
        set_out(res, buf);
        return true;
    }

    // --- /pardon --------------------------------------------------------------------
    if cmd == "pardon" {
        if !check_perm_level(sender, is_console, perms, "ban", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "ban"); return true; }
        if nargs < 1 {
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
        var buf: u8[>..] = [];
        format(buf, "Unbanned ", args.tokens[1]);
        set_out(res, buf);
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
        var body: u8[>..] = [];
        join_args(args, 2, body);
        res.action = CommandActionKind.PrivateMessage;
        set_target(res, pmgr.players[pidx].username);
        res.arg_i32 = targets.indices.len as i32;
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
        if !check_perm_level(sender, is_console, perms, "me", permission::OP_LEVEL_NONE, true) { res = deny(res, "me"); return true; }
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
        if !check_perm_level(sender, is_console, perms, "perm", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "perm"); return true; }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /perm <check|group|set|grant|revoke|unset|oplevel> <player> <node|group|level> [true|false]");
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
            var target_name: u8[..32] = "";
            let pidx = find_player_ci(pmgr, target);
            if pidx >= 0 {
                let uname = pmgr.players[pidx].username;
                for i in uname.len { if i < 32 { target_name.push(uname[i]); } }
            } else {
                for i in target.len { if i < 32 { target_name.push(target[i]); } }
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
            var buf: u8[>..] = [];
            format(buf, "Set op level of ", target_name, " to ", lvl64);
            set_out(res, buf);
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
        set_out(res, "Usage: /perm <check|group|set|grant|revoke|unset|oplevel> <player> <node|group|level> [true|false]");
        return true;
    }

    // --- /whitelist <on|off|add|remove|list> ----------------------------------------
    if cmd == "whitelist" {
        if !check_perm_level(sender, is_console, perms, "whitelist", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "whitelist"); return true; }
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
        if !check_perm_level(sender, is_console, perms, "say", permission::OP_LEVEL_NONE, true) { res = deny(res, "say"); return true; }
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
