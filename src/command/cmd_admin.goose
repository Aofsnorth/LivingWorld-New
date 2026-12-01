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

struct IpBanEntry {
    ip:     u8[..64]  = "",
    reason: u8[..128] = "",
}

root struct IpBanList {
    entries: IpBanEntry[>..] = [],
}

var g_ip_bans = IpBanList {};
var g_autosave_enabled:    bool = true;
var g_admin_save_requests: i32  = 0;
var g_reload_count:        i32  = 0;
var g_perf_running:        bool = false;

fn reset_ip_bans() {
    g_ip_bans.entries.clear();
}

fn reset_admin_state() {
    g_autosave_enabled = true;
    g_admin_save_requests = 0;
    g_reload_count = 0;
    g_perf_running = false;
}

fn find_ip_ban_index(bans: IpBanList&, ip: const u8[:]) -> i64 {
    for i in bans.entries.len {
        if eq_ci(bans.entries[i].ip, ip) { return i; }
    }
    return -1;
}

fn is_ip_banned(ip: const u8[:]) -> bool {
    return find_ip_ban_index(g_ip_bans, ip) >= 0;
}

fn ban_ip(bans: IpBanList&, ip: const u8[:], reason: const u8[:]) -> bool {
    if ip.len == 0 { return false; }
    let idx = find_ip_ban_index(bans, ip);
    var rec = IpBanEntry {};
    let n = if ip.len < 64 { ip.len } else { 64 };
    for i in n { rec.ip.push(ip[i]); }
    let rn = if reason.len < 128 { reason.len } else { 128 };
    for i in rn { rec.reason.push(reason[i]); }
    if idx >= 0 {
        bans.entries[idx] = rec;
        return false;
    }
    bans.entries.push(rec);
    return true;
}

fn pardon_ip(bans: IpBanList&, ip: const u8[:]) -> bool {
    let idx = find_ip_ban_index(bans, ip);
    if idx < 0 { return false; }
    let last = bans.entries.len - 1;
    if idx != last {
        bans.entries[idx] = bans.entries[last];
    }
    let _ = bans.entries.pop();
    return true;
}

fn is_valid_ipv4(ip: const u8[:]) -> bool {
    if ip.len < 7 || ip.len > 15 { return false; }
    var octets: i32 = 0;
    var digits: i32 = 0;
    var val:    i32 = 0;
    for i in ip.len {
        let c = ip[i];
        if c == '.' {
            if digits == 0 || val > 255 { return false; }
            octets++;
            digits = 0;
            val = 0;
        } else if c >= '0' && c <= '9' {
            if digits >= 3 { return false; }
            val = val * 10 + (c - '0');
            digits++;
        } else {
            return false;
        }
    }
    return octets == 3 && digits > 0 && val <= 255;
}

fn is_valid_ipv4_or_v6(ip: const u8[:]) -> bool {
    if ip.len < 2 || ip.len > 64 { return false; }
    if is_valid_ipv4(ip) { return true; }
    var colons:      i32 = 0;
    var double_col:  i32 = 0;
    var group_chars: i32 = 0;
    var prev_colon = false;
    for i in ip.len {
        let c = ip[i];
        if c == ':' {
            colons++;
            if prev_colon {
                double_col++;
                if double_col > 1 || (i >= 2 && ip[i - 2] == ':') { return false; }
            }
            group_chars = 0;
            prev_colon = true;
        } else if (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F') {
            group_chars++;
            if group_chars > 4 { return false; }
            prev_colon = false;
        } else {
            return false;
        }
    }
    return colons >= 2 && colons <= 7;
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

    // --- /list [uuids] --------------------------------------------------------------
    if cmd == "list" {
        if !check_perm_level(sender, is_console, perms, "list", permission::OP_LEVEL_NONE, true) { res = deny(res, "list"); return true; }
        let show_uuids = nargs >= 1 && lower_copy32(args.tokens[1]) == "uuids";
        let cnt = player::online_count(pmgr);
        res.arg_i32 = cnt;
        var buf: u8[>..] = [];
        format(buf, cnt, " player(s) online: ");
        var first = true;
        for p in pmgr.players {
            if !p.online { continue; }
            if !first { buf.append(", "); }
            buf.append(p.username);
            if show_uuids {
                format(buf, " (eid=", p.entity_id, ")");
            }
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
            set_out(res, "Usage: /perm <check|group|set|grant|revoke|unset|oplevel|bypass> <player> <node|group|level|bool> [true|false]");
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
        if sub == "bypass" {
            let btok = lower_copy32(val);
            if btok != "true" && btok != "false" {
                return fail_cmd(res, "Expected true or false for /perm bypass");
            }
            let allow_bypass = btok == "true";
            permission::set_bypasses_player_limit(perms, target, allow_bypass);
            var buf: u8[>..] = [];
            format(buf, "Set bypasses_player_limit=", if allow_bypass { "true" } else { "false" }, " for ", target);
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
        set_out(res, "Usage: /perm <check|group|set|grant|revoke|unset|oplevel|bypass> <player> <node|group|level|bool> [true|false]");
        return true;
    }

    // --- /whitelist <on|off|add|remove|list|reload> ---------------------------------
    if cmd == "whitelist" {
        if !check_perm_level(sender, is_console, perms, "whitelist", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "whitelist"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /whitelist <on|off|add|remove|list|reload> [player]");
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
        if sub == "reload" {
            if access::g_whitelist.path.len > 0 {
                let _ = access::load_whitelist_file(access::g_whitelist, access::g_whitelist.path);
            }
            set_out(res, "Reloaded the whitelist");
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
        set_out(res, "Usage: /whitelist <on|off|add|remove|list|reload> [player]");
        return true;
    }

    // --- /ban-ip <ip> [reason] ------------------------------------------------------
    if cmd == "ban-ip" {
        if !check_perm_level(sender, is_console, perms, "ban-ip", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "ban-ip"); return true; }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /ban-ip <ip> [reason]");
        }
        let ip_tok = args.tokens[1];
        if !is_valid_ipv4_or_v6(ip_tok) {
            return fail_cmd(res, "Invalid IP address");
        }
        var reason: u8[>..] = [];
        if nargs >= 2 {
            join_args(args, 2, reason);
        } else {
            reason.append("Banned by an operator");
        }
        let added = ban_ip(g_ip_bans, ip_tok, reason);
        if !added {
            return fail_cmd(res, "That IP address is already banned");
        }
        res.action = CommandActionKind.BanPlayer;
        set_target(res, ip_tok);
        set_extra(res, reason);
        var buf: u8[>..] = [];
        format(buf, "Banned IP ", ip_tok, ": ", reason);
        set_out(res, buf);
        return true;
    }

    // --- /pardon-ip <ip> ------------------------------------------------------------
    if cmd == "pardon-ip" {
        if !check_perm_level(sender, is_console, perms, "pardon-ip", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "pardon-ip"); return true; }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /pardon-ip <ip>");
        }
        if !is_valid_ipv4_or_v6(args.tokens[1]) {
            return fail_cmd(res, "Invalid IP address");
        }
        let removed = pardon_ip(g_ip_bans, args.tokens[1]);
        if !removed {
            return fail_cmd(res, "That IP address is not banned");
        }
        set_target(res, args.tokens[1]);
        var buf: u8[>..] = [];
        format(buf, "Unbanned IP ", args.tokens[1]);
        set_out(res, buf);
        return true;
    }

    // --- /banlist [players|ips] -----------------------------------------------------
    if cmd == "banlist" {
        if !check_perm_level(sender, is_console, perms, "banlist", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "banlist"); return true; }
        var mode: u8[..32] = "all";
        if nargs >= 1 {
            mode = lower_copy32(args.tokens[1]);
            if mode != "players" && mode != "ips" {
                return fail_cmd(res, "Usage: /banlist [players|ips]");
            }
        }
        var buf: u8[>..] = [];
        if mode == "ips" {
            let cnt = g_ip_bans.entries.len as i32;
            res.arg_i32 = cnt;
            format(buf, "There are ", cnt, " IP ban(s)");
            for i in g_ip_bans.entries.len {
                if i == 0 { buf.append(": "); } else { buf.append(", "); }
                buf.append(g_ip_bans.entries[i].ip);
            }
        } else if mode == "players" {
            let cnt = g_bans.entries.len as i32;
            res.arg_i32 = cnt;
            format(buf, "There are ", cnt, " player ban(s)");
            for i in g_bans.entries.len {
                if i == 0 { buf.append(": "); } else { buf.append(", "); }
                buf.append(g_bans.entries[i].username);
            }
        } else {
            let cnt = (g_bans.entries.len + g_ip_bans.entries.len) as i32;
            res.arg_i32 = cnt;
            format(buf, "There are ", cnt, " ban(s)");
            var idx_out: i64 = 0;
            for i in g_bans.entries.len {
                if idx_out == 0 { buf.append(": "); } else { buf.append(", "); }
                buf.append(g_bans.entries[i].username);
                idx_out++;
            }
            for i in g_ip_bans.entries.len {
                if idx_out == 0 { buf.append(": "); } else { buf.append(", "); }
                buf.append(g_ip_bans.entries[i].ip);
                idx_out++;
            }
        }
        set_out(res, buf);
        return true;
    }

    // --- /save-all [flush], /save-on, /save-off -------------------------------------
    if cmd == "save-all" {
        if !check_perm_level(sender, is_console, perms, "save-all", permission::OP_LEVEL_OWNER, false) { res = deny(res, "save-all"); return true; }
        let is_flush = nargs >= 1 && lower_copy32(args.tokens[1]) == "flush";
        if nargs >= 1 && !is_flush {
            return fail_cmd(res, "Usage: /save-all [flush]");
        }
        let _ = w.seed;
        g_admin_save_requests++;
        res.arg_i32 = if is_flush { 2 } else { 1 };
        set_out(res, "Saved the game");
        return true;
    }

    if cmd == "save-on" {
        if !check_perm_level(sender, is_console, perms, "save-on", permission::OP_LEVEL_OWNER, false) { res = deny(res, "save-on"); return true; }
        if g_autosave_enabled {
            return fail_cmd(res, "Saving is already turned on");
        }
        g_autosave_enabled = true;
        res.arg_i32 = 1;
        set_out(res, "Automatic saving is now enabled");
        return true;
    }

    if cmd == "save-off" {
        if !check_perm_level(sender, is_console, perms, "save-off", permission::OP_LEVEL_OWNER, false) { res = deny(res, "save-off"); return true; }
        if !g_autosave_enabled {
            return fail_cmd(res, "Saving is already turned off");
        }
        g_autosave_enabled = false;
        res.arg_i32 = 0;
        set_out(res, "Automatic saving is now disabled");
        return true;
    }

    // --- /reload --------------------------------------------------------------------
    if cmd == "reload" {
        if !check_perm_level(sender, is_console, perms, "reload", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "reload"); return true; }
        g_reload_count++;
        res.arg_i32 = g_reload_count;
        set_out(res, "Reloading!");
        return true;
    }

    // --- /perf <start|stop> ---------------------------------------------------------
    if cmd == "perf" {
        if !check_perm_level(sender, is_console, perms, "perf", permission::OP_LEVEL_OWNER, false) { res = deny(res, "perf"); return true; }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /perf <start|stop>");
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "start" {
            if g_perf_running {
                return fail_cmd(res, "Profiling is already running");
            }
            g_perf_running = true;
            res.arg_i32 = 1;
            set_out(res, "Started 10 second metrics recording");
            return true;
        }
        if sub == "stop" {
            if !g_perf_running {
                return fail_cmd(res, "Profiling is not running");
            }
            g_perf_running = false;
            res.arg_i32 = 0;
            set_out(res, "Stopped metrics recording");
            return true;
        }
        return fail_cmd(res, "Usage: /perf <start|stop>");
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
