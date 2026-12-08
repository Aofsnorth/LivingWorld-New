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
var g_cmd_admin_out:     u8[>..]        = [];
var g_cmd_admin_arg:     u8[>..]        = [];
var g_cmd_admin_targets: u8[..32][..64] = [];

fn push_admin_target(name: const u8[:]) {
    if g_cmd_admin_targets.len >= 64 || name.len == 0 { return; }
    var entry: u8[..32] = "";
    let n = if name.len < 32 { name.len } else { 32 };
    for i in n { entry.push(name[i]); }
    g_cmd_admin_targets.push(entry);
}

fn has_wildcard_char(node: const u8[:]) -> bool {
    for i in node.len {
        if node[i] == '*' { return true; }
    }
    return false;
}

fn is_owner_perm_node(node: const u8[:]) -> bool {
    var start: i64 = 0;
    var end:   i64 = node.len;
    while start < end && (node[start] == ' ' || node[start] == '\t' || node[start] == '\r' || node[start] == '\n') {
        start++;
    }
    while end > start && (node[end - 1] == ' ' || node[end - 1] == '\t' || node[end - 1] == '\r' || node[end - 1] == '\n') {
        end--;
    }
    if end - start > 64 { return false; }
    var norm: u8[..64] = "";
    for i in start..end {
        norm.push(ascii_lower(node[i]));
    }
    return norm == "livingworld.command.stop"
        || norm == "livingworld.command.save-all"
        || norm == "livingworld.command.save-on"
        || norm == "livingworld.command.save-off"
        || norm == "livingworld.command.perf"
        || norm == "livingworld.command.jfr"
        || norm == "livingworld.command.publish"
        || norm == "livingworld.command.unpublish"
        || norm == "livingworld.command.perm"
        || norm == "livingworld.command.perms"
        || norm == "livingworld.command.permission";
}

// Inspect the full BFS inheritance closure of group `gidx` for owner-only privileges.
// Returns 0=safe for admin, 1=high weight (>=100), 2=wildcard allow, 3=owner-node allow.
fn group_requires_owner(perms: permission::Engine&, gidx: i64) -> i32 {
    if gidx < 0 || gidx >= perms.groups.len { return 1; }
    var queue:   i64[..128] = [];
    var visited: i64[..128] = [];
    queue.push(gidx);
    visited.push(gidx);
    var head: i64 = 0;
    while head < queue.len {
        let cur = queue[head];
        head++;
        let grp .= perms.groups[cur];
        if grp.weight >= 100 { return 1; }
        for r in grp.permissions {
            if r.allow {
                if has_wildcard_char(r.node) { return 2; }
                if is_owner_perm_node(r.node) { return 3; }
            }
        }
        for pname in grp.parents {
            let pidx = permission::find_group_index(perms, pname);
            if pidx < 0 || pidx >= perms.groups.len { continue; }
            var seen = false;
            for v in visited {
                if v == pidx { seen = true; break; }
            }
            if !seen {
                if queue.len >= 128 || visited.len >= 128 { return 1; }
                visited.push(pidx);
                queue.push(pidx);
            }
        }
    }
    return 0;
}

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
        var show_uuids = false;
        if nargs == 1 {
            if lower_copy32(args.tokens[1]) != "uuids" {
                return fail_cmd(res, "Usage: /list [uuids]");
            }
            show_uuids = true;
        } else if nargs > 1 {
            return fail_cmd(res, "Usage: /list [uuids]");
        }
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
        if nargs > 0 {
            return fail_cmd(res, "Usage: /stop");
        }
        res.request_stop = true;
        res.action = CommandActionKind.StopServer;
        set_out(res, "Stopping LivingWorld server...");
        return true;
    }

    // --- /op & /deop ----------------------------------------------------------------
    if cmd == "op" || cmd == "deop" {
        if !check_perm_level(sender, is_console, perms, cmd, permission::OP_LEVEL_ADMIN, false) { res = deny(res, cmd); return true; }
        let granting = cmd == "op";
        if nargs < 1 || (granting && nargs > 2) || (!granting && nargs > 1) {
            res.ok = false;
            set_out(res, "Usage: /op <player> [1..4] | /deop <player>");
            return true;
        }
        let caller_level = effective_caller_op_level(sender, is_console, perms);
        var level: u8 = 0;
        if granting {
            if caller_level < 1 {
                return fail_cmd(res, "Cannot grant op level higher than your own");
            }
            level = if caller_level > permission::OP_LEVEL_OWNER { permission::OP_LEVEL_OWNER } else { caller_level };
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
        }
        g_cmd_admin_targets.clear();
        if args.tokens[1].len > 0 && args.tokens[1][0] == '@' {
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
            if !ok_sel || targets.indices.len == 0 {
                return fail_cmd(res, "Player not found");
            }
            for ti in targets.indices.len {
                push_admin_target(pmgr.players[targets.indices[ti]].username);
            }
        } else {
            let pidx = find_player_ci(pmgr, args.tokens[1]);
            if pidx >= 0 {
                push_admin_target(pmgr.players[pidx].username);
            } else {
                push_admin_target(args.tokens[1]);
            }
        }
        if g_cmd_admin_targets.len == 0 {
            return fail_cmd(res, "Invalid player name");
        }
        var first_target: u8[..32] = "";
        var changed:      i32      = 0;
        var rank_denied:  i32      = 0;
        for ti in g_cmd_admin_targets.len {
            let tname = g_cmd_admin_targets[ti];
            let target_cur_level = permission::op_level_of(perms, tname);
            if target_cur_level > caller_level {
                rank_denied++;
                continue;
            }
            if granting {
                if target_cur_level == level { continue; }
                permission::set_op_level(perms, tname, level);
                let _ = access::add_op(access::g_ops, tname);
            } else {
                if target_cur_level == permission::OP_LEVEL_NONE { continue; }
                permission::set_op(perms, tname, false);
                let _ = access::remove_op(access::g_ops, tname);
            }
            if changed == 0 {
                for i in tname.len { if i < 32 { first_target.push(tname[i]); } }
            }
            changed++;
        }
        if changed == 0 {
            if rank_denied > 0 {
                return fail_cmd(res, "Cannot modify op status of a higher-ranked operator");
            }
            if granting {
                set_i18n0(res, "commands.op.failed");
                return fail_cmd(res, "Nothing changed. The player already is an operator");
            }
            set_i18n0(res, "commands.deop.failed");
            return fail_cmd(res, "Nothing changed. The player is not an operator");
        }
        res.action = CommandActionKind.OpChange;
        set_target(res, first_target);
        g_cmd_admin_out.clear();
        if granting {
            set_extra(res, "You are now a server operator");
            set_extra_i18n(res, "commands.op.message");
            res.arg_i32 = level;
            if changed == 1 {
                format(g_cmd_admin_out, "Opped ", first_target, " (level ", level, ")");
                set_i18n1(res, "commands.op.success", first_target);
            } else {
                format(g_cmd_admin_out, "Opped ", changed, " player(s) (level ", level, ")");
            }
            set_out(res, g_cmd_admin_out);
            return true;
        }
        set_extra(res, "You are no longer a server operator");
        set_extra_i18n(res, "commands.deop.message");
        res.arg_i32 = 0;
        if changed == 1 {
            format(g_cmd_admin_out, "De-opped ", first_target);
            set_i18n1(res, "commands.deop.success", first_target);
        } else {
            format(g_cmd_admin_out, "De-opped ", changed, " player(s)");
        }
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /ops -----------------------------------------------------------------------
    if cmd == "ops" {
        if !check_perm_level(sender, is_console, perms, "ops", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "ops"); return true; }
        if nargs > 0 {
            return fail_cmd(res, "Usage: /ops");
        }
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
        res.arg_i32 = count;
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
        let caller_level = effective_caller_op_level(sender, is_console, perms);
        var rank_denied: i32 = 0;
        g_cmd_admin_targets.clear();
        for ti in targets.indices.len {
            let uname = pmgr.players[targets.indices[ti]].username;
            if permission::op_level_of(perms, uname) > caller_level {
                rank_denied++;
                continue;
            }
            push_admin_target(uname);
        }
        if g_cmd_admin_targets.len == 0 {
            if rank_denied > 0 {
                return fail_cmd(res, "Cannot kick a higher-ranked operator");
            }
            return fail_cmd(res, "Player not found");
        }
        res.action = CommandActionKind.KickPlayer;
        set_target(res, g_cmd_admin_targets[0]);
        set_extra(res, g_cmd_admin_arg);
        res.arg_i32 = g_cmd_admin_targets.len as i32;
        g_cmd_admin_out.clear();
        if g_cmd_admin_targets.len == 1 {
            format(g_cmd_admin_out, "Kicked ", g_cmd_admin_targets[0], ": ", g_cmd_admin_arg);
        } else {
            format(g_cmd_admin_out, "Kicked ", g_cmd_admin_targets.len, " player(s): ", g_cmd_admin_arg);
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
        g_cmd_admin_arg.clear();
        if nargs >= 2 {
            join_args(args, 2, g_cmd_admin_arg);
        } else {
            g_cmd_admin_arg.append("Banned by an operator");
        }
        let caller_level = effective_caller_op_level(sender, is_console, perms);
        var first_target: u8[..32] = "";
        var added_cnt:    i32      = 0;
        var rank_denied:  i32      = 0;
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if ok_sel && targets.indices.len > 0 {
            for ti in targets.indices.len {
                let uname = pmgr.players[targets.indices[ti]].username;
                if permission::op_level_of(perms, uname) > caller_level {
                    rank_denied++;
                    continue;
                }
                if ban_player(g_bans, uname, g_cmd_admin_arg) {
                    if added_cnt == 0 {
                        for i in uname.len { if i < 32 { first_target.push(uname[i]); } }
                    }
                    added_cnt++;
                }
            }
        } else if args.tokens[1].len > 0 && args.tokens[1][0] != '@' {
            let raw = args.tokens[1];
            for i in raw.len { if i < 32 { first_target.push(raw[i]); } }
            if permission::op_level_of(perms, first_target) > caller_level {
                rank_denied++;
            } else if ban_player(g_bans, first_target, g_cmd_admin_arg) {
                added_cnt = 1;
            }
        } else {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        if added_cnt == 0 {
            if rank_denied > 0 {
                return fail_cmd(res, "Cannot ban a higher-ranked operator");
            }
            set_i18n0(res, "commands.ban.failed");
            return fail_cmd(res, "Nothing changed. The player is already banned");
        }
        res.action = CommandActionKind.BanPlayer;
        set_target(res, first_target);
        set_extra(res, g_cmd_admin_arg);
        res.arg_i32 = added_cnt;
        g_cmd_admin_out.clear();
        if added_cnt == 1 {
            format(g_cmd_admin_out, "Banned ", first_target, ": ", g_cmd_admin_arg);
        } else {
            format(g_cmd_admin_out, "Banned ", added_cnt, " player(s): ", g_cmd_admin_arg);
        }
        set_out(res, g_cmd_admin_out);
        return true;
    }

    // --- /pardon --------------------------------------------------------------------
    if cmd == "pardon" {
        if !check_perm_level(sender, is_console, perms, "pardon", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "pardon"); return true; }
        if nargs != 1 || args.tokens[1].len == 0 {
            res.ok = false;
            set_out(res, "Usage: /pardon <player>");
            return true;
        }
        var first_target: u8[..32] = "";
        var removed_cnt:  i32      = 0;
        if args.tokens[1][0] == '@' {
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
            if !ok_sel || targets.indices.len == 0 {
                return fail_cmd(res, "Player not found");
            }
            for ti in targets.indices.len {
                let uname = pmgr.players[targets.indices[ti]].username;
                if pardon_player(g_bans, uname) {
                    if removed_cnt == 0 {
                        for i in uname.len { if i < 32 { first_target.push(uname[i]); } }
                    }
                    removed_cnt++;
                }
            }
        } else {
            let raw = args.tokens[1];
            for i in raw.len { if i < 32 { first_target.push(raw[i]); } }
            if pardon_player(g_bans, first_target) {
                removed_cnt = 1;
            }
        }
        if removed_cnt == 0 {
            set_i18n0(res, "commands.pardon.failed");
            return fail_cmd(res, "Player is not banned");
        }
        set_target(res, first_target);
        res.arg_i32 = removed_cnt;
        g_cmd_admin_out.clear();
        if removed_cnt == 1 {
            format(g_cmd_admin_out, "Unbanned ", first_target);
        } else {
            format(g_cmd_admin_out, "Unbanned ", removed_cnt, " player(s)");
        }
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
        g_cmd_admin_targets.clear();
        for ti in targets.indices.len {
            push_admin_target(pmgr.players[targets.indices[ti]].username);
        }
        if g_cmd_admin_targets.len == 0 {
            return fail_cmd(res, "Player not found");
        }
        g_cmd_admin_arg.clear();
        join_args(args, 2, g_cmd_admin_arg);
        res.action = CommandActionKind.PrivateMessage;
        set_target(res, g_cmd_admin_targets[0]);
        res.arg_i32 = g_cmd_admin_targets.len as i32;
        g_cmd_admin_out.clear();
        format(g_cmd_admin_out, "[", sender, " -> you] ", g_cmd_admin_arg);
        set_extra(res, g_cmd_admin_out);
        g_cmd_admin_out.clear();
        g_cmd_admin_out.append("[you -> ");
        for ti in g_cmd_admin_targets.len {
            if ti > 0 { g_cmd_admin_out.append(", "); }
            g_cmd_admin_out.append(g_cmd_admin_targets[ti]);
        }
        format(g_cmd_admin_out, "] ", g_cmd_admin_arg);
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
        if target.len == 0 {
            return fail_cmd(res, "Invalid player name");
        }
        if val.len == 0 {
            return fail_cmd(res, "Invalid permission value");
        }

        if sub == "check" {
            let ok_allow = permission::allowed(perms, target, val, false, false);
            let pref = permission::prefix_for(perms, target);
            format(g_cmd_admin_out, "RBAC check ", target, " (prefix=", pref, ") ", val, ": allowed=", if ok_allow { "true" } else { "false" });
            set_out(res, g_cmd_admin_out);
            return true;
        }
        let caller_level = effective_caller_op_level(sender, is_console, perms);
        let is_owner = caller_level >= permission::OP_LEVEL_OWNER;
        if sub != "check" && sub != "oplevel" && !is_owner && permission::op_level_of(perms, target) > caller_level {
            return fail_cmd(res, "Cannot modify permissions of a higher-ranked operator");
        }
        if sub == "group" {
            let gidx = permission::find_group_index(perms, val);
            if gidx < 0 {
                return fail_cmd(res, "Unknown permission group");
            }
            if !is_owner {
                let req_owner = group_requires_owner(perms, gidx);
                if req_owner == 1 {
                    return fail_cmd(res, "Only level-4 operators or console may assign high-privilege groups");
                }
                if req_owner == 2 {
                    return fail_cmd(res, "Only level-4 operators or console may assign wildcard groups");
                }
                if req_owner == 3 {
                    return fail_cmd(res, "Only level-4 operators or console may assign owner-level groups");
                }
            }
            permission::add_user_group(perms, target, val);
            let pref = permission::prefix_for(perms, target);
            format(g_cmd_admin_out, "Assigned ", target, " to group ", val, " (prefix=", pref, ")");
            set_out(res, g_cmd_admin_out);
            return true;
        }
        if sub == "grant" || sub == "revoke" || sub == "unset" || sub == "set" {
            if !is_owner {
                if has_wildcard_char(val) {
                    return fail_cmd(res, "Only level-4 operators or console may modify wildcard permissions");
                }
                if is_owner_perm_node(val) {
                    return fail_cmd(res, "Only level-4 operators or console may modify owner-level permissions");
                }
            }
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
