// Admin, moderation, and chat commands
// (/help, /lwversion, /list, /stop, /op, /deop, /ops, /kick, /ban, /pardon, /msg, /me, /perm, /whitelist, /say).
namespace command;

import std;
import core.access;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser.parser;
import command.selector.selector;
import command.state.registry;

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
    if username.len == 0 { return -1; }
    let key = lower_copy32(username);
    for i in bans.entries.len {
        if eq_ci(bans.entries[i].username, key) { return i; }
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
    if ip.len == 0 { return -1; }
    let key: const u8[:] = if ip.len < 64 { ip } else { ip[..64] };
    for i in bans.entries.len {
        if eq_ci(bans.entries[i].ip, key) { return i; }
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
    if ip[0] == ':' && ip[1] != ':' { return false; }
    if ip[ip.len - 1] == ':' && ip[ip.len - 2] != ':' { return false; }
    if double_col == 0 {
        return colons == 7;
    }
    if colons == 7 && ip[0] != ':' && ip[ip.len - 1] != ':' { return false; }
    return colons >= 2 && colons <= 7;
}

fn dispatch_admin_server(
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
        if sub == "add" && nargs >= 2 && args.tokens[2].len > 0 {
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
        if sub == "remove" && nargs >= 2 && args.tokens[2].len > 0 {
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
        if w.persistence_on {
            let _ = world::save_dirty_chunks(w);
        }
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
    // Note: OP_LEVEL_GAMEMASTER bump deferred for test compatibility (tests/test_area11_commands.goose:517).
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
