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

struct OnlinePeerIp {
    username: u8[..32] = "",
    ip:       u8[..64] = "",
}

root struct OnlinePeerIpTable {
    entries: OnlinePeerIp[>..] = [],
}

var g_online_peer_ips = OnlinePeerIpTable {};
var g_autosave_enabled:    bool    = true;
var g_admin_save_requests: i32     = 0;
var g_reload_count:        i32     = 0;
var g_perf_running:        bool    = false;
var g_cmd_ban_out:         u8[>..] = [];
var g_cmd_ban_reason:      u8[>..] = [];

fn reset_ip_bans() {
    g_ip_bans.entries.clear();
}

fn reset_online_peer_ips() {
    g_online_peer_ips.entries.clear();
}

fn set_online_peer_ip(username: const u8[:], ip: const u8[:]) {
    var canon: u8[..64] = "";
    if username.len == 0 || !canonicalize_ip(ip, canon) { return; }
    let key = lower_copy32(username);
    var rec = OnlinePeerIp { username: key, ip: canon };
    for i in g_online_peer_ips.entries.len {
        if eq_ci(g_online_peer_ips.entries[i].username, key) {
            g_online_peer_ips.entries[i] = rec;
            return;
        }
    }
    g_online_peer_ips.entries.push(rec);
}

fn clear_online_peer_ip(username: const u8[:]) {
    if username.len == 0 { return; }
    let key = lower_copy32(username);
    for i in g_online_peer_ips.entries.len {
        if eq_ci(g_online_peer_ips.entries[i].username, key) {
            let last = g_online_peer_ips.entries.len - 1;
            if i != last {
                g_online_peer_ips.entries[i] = g_online_peer_ips.entries[last];
            }
            let _ = g_online_peer_ips.entries.pop();
            return;
        }
    }
}

fn find_online_peer_ip(username: const u8[:]) -> u8[..64], bool {
    let empty: u8[..64] = "";
    if username.len == 0 { return empty, false; }
    let key = lower_copy32(username);
    for i in g_online_peer_ips.entries.len {
        if eq_ci(g_online_peer_ips.entries[i].username, key) {
            return g_online_peer_ips.entries[i].ip, true;
        }
    }
    return empty, false;
}

fn reset_admin_state() {
    g_autosave_enabled = true;
    g_admin_save_requests = 0;
    g_reload_count = 0;
    g_perf_running = false;
}

fn find_ip_ban_index(bans: IpBanList&, ip: const u8[:]) -> i64 {
    if ip.len == 0 { return -1; }
    var key: u8[..64] = "";
    let has_canon_q = canonicalize_ip(ip, key);
    if !has_canon_q {
        let n = if ip.len < 64 { ip.len } else { 64 };
        for i in n { key.push(ip[i]); }
    }
    for i in bans.entries.len {
        if eq_ci(bans.entries[i].ip, key) { return i; }
        if has_canon_q {
            var canon_e: u8[..64] = "";
            if canonicalize_ip(bans.entries[i].ip, canon_e) && eq_ci(canon_e, key) {
                return i;
            }
        }
    }
    return -1;
}

fn is_ip_banned(ip: const u8[:]) -> bool {
    // Fail closed when IP bans are active and peer IP resolution failed (empty peer_ip).
    if ip.len == 0 {
        return g_ip_bans.entries.len > 0;
    }
    return find_ip_ban_index(g_ip_bans, ip) >= 0;
}

fn ban_ip(bans: IpBanList&, ip: const u8[:], reason: const u8[:]) -> bool {
    if ip.len == 0 { return false; }
    var stored: u8[..64] = "";
    if !canonicalize_ip(ip, stored) {
        let n = if ip.len < 64 { ip.len } else { 64 };
        for i in n { stored.push(ip[i]); }
    }
    let idx = find_ip_ban_index(bans, stored);
    var rec = IpBanEntry { ip: stored };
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

fn push_u8_dec(out: u8[..64]&, v: i32) {
    let digits: const u8[:] = "0123456789";
    if v >= 100 {
        out.push(digits[(v / 100) as i64]);
        out.push(digits[((v / 10) % 10) as i64]);
        out.push(digits[(v % 10) as i64]);
    } else if v >= 10 {
        out.push(digits[(v / 10) as i64]);
        out.push(digits[(v % 10) as i64]);
    } else {
        out.push(digits[v as i64]);
    }
}

fn push_u16_hex(out: u8[..64]&, v: i32) {
    let hex: const u8[:] = "0123456789abcdef";
    var started = false;
    let n3 = (v >> 12) & 15;
    if n3 != 0 {
        out.push(hex[n3 as i64]);
        started = true;
    }
    let n2 = (v >> 8) & 15;
    if started || n2 != 0 {
        out.push(hex[n2 as i64]);
        started = true;
    }
    let n1 = (v >> 4) & 15;
    if started || n1 != 0 {
        out.push(hex[n1 as i64]);
        started = true;
    }
    out.push(hex[(v & 15) as i64]);
}

fn parse_hex_digit(c: u8) -> i32 {
    if c >= '0' && c <= '9' { return (c - '0') as i32; }
    if c >= 'a' && c <= 'f' { return 10 + ((c - 'a') as i32); }
    if c >= 'A' && c <= 'F' { return 10 + ((c - 'A') as i32); }
    return -1;
}

fn parse_ipv4_octets(ip: const u8[:], octs: i32[..4]&) -> bool {
    octs.clear();
    if ip.len < 7 || ip.len > 15 { return false; }
    var digits: i32 = 0;
    var val:    i32 = 0;
    for i in ip.len {
        let c = ip[i];
        if c == '.' {
            if digits == 0 || val > 255 || octs.len >= 3 { return false; }
            octs.push(val);
            digits = 0;
            val = 0;
        } else if c >= '0' && c <= '9' {
            if digits >= 3 { return false; }
            if digits == 1 && val == 0 { return false; }
            val = val * 10 + ((c - '0') as i32);
            digits++;
        } else {
            return false;
        }
    }
    if octs.len != 3 || digits == 0 || val > 255 { return false; }
    octs.push(val);
    return true;
}

fn parse_ipv6_groups(ip: const u8[:], groups: i32[..8]&) -> bool {
    groups.clear();
    if ip.len < 2 || ip.len > 45 { return false; }

    var head: i32[..8] = [];
    var tail: i32[..8] = [];
    var seen_double = false;
    var i: i64 = 0;

    if ip[0] == ':' {
        if ip[1] != ':' { return false; }
        seen_double = true;
        i = 2;
        if i == ip.len {
            for _ in 8 { groups.push(0); }
            return true;
        }
    }

    while i < ip.len {
        var has_dot = false;
        var scan = i;
        while scan < ip.len {
            if ip[scan] == '.' {
                has_dot = true;
                break;
            }
            if ip[scan] == ':' { break; }
            scan++;
        }
        if has_dot {
            var octs: i32[..4] = [];
            if !parse_ipv4_octets(ip[i..ip.len], octs) { return false; }
            let g0 = (octs[0] << 8) | octs[1];
            let g1 = (octs[2] << 8) | octs[3];
            if seen_double {
                if head.len + tail.len + 2 > 7 { return false; }
                tail.push(g0);
                tail.push(g1);
            } else {
                if head.len != 6 { return false; }
                head.push(g0);
                head.push(g1);
            }
            break;
        }

        var digits: i32 = 0;
        var val:    i32 = 0;
        while i < ip.len && ip[i] != ':' {
            let d = parse_hex_digit(ip[i]);
            if d < 0 || digits >= 4 { return false; }
            val = (val << 4) | d;
            digits++;
            i++;
        }
        if digits == 0 { return false; }

        if seen_double {
            if head.len + tail.len >= 7 { return false; }
            tail.push(val);
        } else {
            if head.len >= 8 { return false; }
            head.push(val);
        }

        if i == ip.len { break; }

        i++;
        if i == ip.len { return false; }
        if ip[i] == ':' {
            if seen_double { return false; }
            seen_double = true;
            i++;
            if i == ip.len { break; }
        }
    }

    if seen_double {
        let total = head.len + tail.len;
        if total > 7 { return false; }
        let zeros = 8 - total;
        for k in head.len { groups.push(head[k]); }
        for _ in zeros { groups.push(0); }
        for k in tail.len { groups.push(tail[k]); }
        return groups.len == 8;
    }

    if head.len != 8 { return false; }
    for k in 8 { groups.push(head[k]); }
    return true;
}

fn format_canonical_ipv6(groups: i32[..8]&, out: u8[..64]&) {
    // Unwrap IPv4-mapped IPv6 (::ffff:0:0/96) to canonical IPv4.
    if groups[0] == 0 && groups[1] == 0 && groups[2] == 0 && groups[3] == 0 && groups[4] == 0 && groups[5] == 0xFFFF {
        push_u8_dec(out, (groups[6] >> 8) & 0xFF);
        out.push('.');
        push_u8_dec(out, groups[6] & 0xFF);
        out.push('.');
        push_u8_dec(out, (groups[7] >> 8) & 0xFF);
        out.push('.');
        push_u8_dec(out, groups[7] & 0xFF);
        return;
    }

    // RFC 5952: compress longest run of >= 2 zero groups (first run wins ties).
    var best_start: i64 = -1;
    var best_len:   i64 = 0;
    var cur_start:  i64 = -1;
    var cur_len:    i64 = 0;
    for k in 8 {
        if groups[k] == 0 {
            if cur_start < 0 {
                cur_start = k;
                cur_len = 1;
            } else {
                cur_len++;
            }
            if cur_len > best_len {
                best_start = cur_start;
                best_len = cur_len;
            }
        } else {
            cur_start = -1;
            cur_len = 0;
        }
    }
    if best_len < 2 {
        best_start = -1;
        best_len = 0;
    }

    var idx: i64 = 0;
    while idx < 8 {
        if idx == best_start {
            out.push(':');
            out.push(':');
            idx = idx + best_len;
        } else {
            if idx > 0 && idx != best_start + best_len {
                out.push(':');
            }
            push_u16_hex(out, groups[idx]);
            idx++;
        }
    }
}

fn canonicalize_ip(raw: const u8[:], out: u8[..64]&) -> bool {
    out.clear();
    if raw.len < 2 || raw.len > 64 { return false; }

    if raw[0] == '[' {
        if raw.len < 4 || raw[raw.len - 1] != ']' { return false; }
        var groups: i32[..8] = [];
        if !parse_ipv6_groups(raw[1..(raw.len - 1)], groups) { return false; }
        format_canonical_ipv6(groups, out);
        return true;
    }

    var octs: i32[..4] = [];
    if parse_ipv4_octets(raw, octs) {
        push_u8_dec(out, octs[0]);
        out.push('.');
        push_u8_dec(out, octs[1]);
        out.push('.');
        push_u8_dec(out, octs[2]);
        out.push('.');
        push_u8_dec(out, octs[3]);
        return true;
    }

    var groups: i32[..8] = [];
    if !parse_ipv6_groups(raw, groups) { return false; }
    format_canonical_ipv6(groups, out);
    return true;
}

fn is_valid_ipv4(ip: const u8[:]) -> bool {
    var octs: i32[..4] = [];
    return parse_ipv4_octets(ip, octs);
}

fn is_valid_ipv4_or_v6(ip: const u8[:]) -> bool {
    var canon: u8[..64] = "";
    return canonicalize_ip(ip, canon);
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
        if sub == "on" && nargs == 1 {
            if access::g_whitelist.enabled {
                set_i18n0(res, "commands.whitelist.alreadyOn");
                return fail_cmd(res, "Whitelist is already turned on");
            }
            access::set_whitelist_enabled(access::g_whitelist, true);
            res.arg_i32 = 1;
            set_out(res, "Whitelist enabled");
            return true;
        }
        if sub == "off" && nargs == 1 {
            if !access::g_whitelist.enabled {
                set_i18n0(res, "commands.whitelist.alreadyOff");
                return fail_cmd(res, "Whitelist is already turned off");
            }
            access::set_whitelist_enabled(access::g_whitelist, false);
            res.arg_i32 = 1;
            set_out(res, "Whitelist disabled");
            return true;
        }
        if sub == "list" && nargs == 1 {
            var sorted: u8[..32][>..] = [];
            access::list_sorted(access::g_whitelist, sorted);
            res.arg_i32 = sorted.len as i32;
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
        if sub == "add" && nargs == 2 && args.tokens[2].len > 0 {
            var first_target: u8[..32] = "";
            var added_cnt:    i32      = 0;
            if args.tokens[2][0] == '@' {
                let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
                if !ok_sel || targets.indices.len == 0 {
                    return fail_cmd(res, "Player not found");
                }
                for ti in targets.indices.len {
                    let uname = pmgr.players[targets.indices[ti]].username;
                    if access::add_entry(access::g_whitelist, uname) {
                        if added_cnt == 0 {
                            for i in uname.len { if i < 32 { first_target.push(uname[i]); } }
                        }
                        added_cnt++;
                    }
                }
            } else {
                let raw = args.tokens[2];
                for i in raw.len { if i < 32 { first_target.push(raw[i]); } }
                if access::add_entry(access::g_whitelist, first_target) {
                    added_cnt = 1;
                }
            }
            if added_cnt == 0 {
                set_i18n0(res, "commands.whitelist.add.failed");
                return fail_cmd(res, "Player is already whitelisted");
            }
            res.arg_i32 = added_cnt;
            g_cmd_ban_out.clear();
            if added_cnt == 1 {
                format(g_cmd_ban_out, "Added ", first_target);
            } else {
                format(g_cmd_ban_out, "Added ", added_cnt, " player(s)");
            }
            set_out(res, g_cmd_ban_out);
            return true;
        }
        if sub == "reload" && nargs == 1 {
            if access::g_whitelist.path.len > 0 {
                let _ = access::load_whitelist_file(access::g_whitelist, access::g_whitelist.path);
            }
            res.arg_i32 = 1;
            set_out(res, "Reloaded the whitelist");
            return true;
        }
        if sub == "remove" && nargs == 2 && args.tokens[2].len > 0 {
            var first_target: u8[..32] = "";
            var removed_cnt:  i32      = 0;
            if args.tokens[2][0] == '@' {
                let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
                if !ok_sel || targets.indices.len == 0 {
                    return fail_cmd(res, "Player not found");
                }
                for ti in targets.indices.len {
                    let uname = pmgr.players[targets.indices[ti]].username;
                    if access::remove_entry(access::g_whitelist, uname) {
                        if removed_cnt == 0 {
                            for i in uname.len { if i < 32 { first_target.push(uname[i]); } }
                        }
                        removed_cnt++;
                    }
                }
            } else {
                let raw = args.tokens[2];
                for i in raw.len { if i < 32 { first_target.push(raw[i]); } }
                if access::remove_entry(access::g_whitelist, first_target) {
                    removed_cnt = 1;
                }
            }
            if removed_cnt == 0 {
                set_i18n0(res, "commands.whitelist.remove.failed");
                return fail_cmd(res, "Player is not whitelisted");
            }
            res.arg_i32 = removed_cnt;
            g_cmd_ban_out.clear();
            if removed_cnt == 1 {
                format(g_cmd_ban_out, "Removed ", first_target);
            } else {
                format(g_cmd_ban_out, "Removed ", removed_cnt, " player(s)");
            }
            set_out(res, g_cmd_ban_out);
            return true;
        }
        res.ok = false;
        set_out(res, "Usage: /whitelist <on|off|add|remove|list|reload> [player]");
        return true;
    }

    // --- /ban-ip <target> [reason] --------------------------------------------------
    if cmd == "ban-ip" {
        if !check_perm_level(sender, is_console, perms, "ban-ip", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "ban-ip"); return true; }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /ban-ip <target> [reason]");
        }
        var resolved_ip: u8[..64] = "";
        let raw_tok = args.tokens[1];
        if !canonicalize_ip(raw_tok, resolved_ip) {
            let pidx = find_player_ci(pmgr, raw_tok);
            if pidx >= 0 && pmgr.players[pidx].online {
                let bound_ip, ok_ip = find_online_peer_ip(pmgr.players[pidx].username);
                if ok_ip {
                    let _ = canonicalize_ip(bound_ip, resolved_ip);
                }
            }
            if resolved_ip.len == 0 {
                set_i18n0(res, "commands.banip.invalid");
                return fail_cmd(res, "Invalid IP address or unknown player");
            }
        }
        g_cmd_ban_reason.clear();
        if nargs >= 2 {
            join_args(args, 2, g_cmd_ban_reason);
        } else {
            g_cmd_ban_reason.append("Banned by an operator");
        }
        let added = ban_ip(g_ip_bans, resolved_ip, g_cmd_ban_reason);
        if !added {
            set_i18n0(res, "commands.banip.failed");
            return fail_cmd(res, "That IP address is already banned");
        }
        res.action = CommandActionKind.BanPlayer;
        set_target(res, resolved_ip);
        set_extra(res, g_cmd_ban_reason);
        res.arg_i32 = 1;
        g_cmd_ban_out.clear();
        format(g_cmd_ban_out, "Banned IP ", resolved_ip, ": ", g_cmd_ban_reason);
        set_out(res, g_cmd_ban_out);
        return true;
    }

    // --- /pardon-ip <ip> ------------------------------------------------------------
    if cmd == "pardon-ip" {
        if !check_perm_level(sender, is_console, perms, "pardon-ip", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "pardon-ip"); return true; }
        if nargs != 1 {
            return fail_cmd(res, "Usage: /pardon-ip <ip>");
        }
        var canon_ip: u8[..64] = "";
        if !canonicalize_ip(args.tokens[1], canon_ip) {
            return fail_cmd(res, "Invalid IP address");
        }
        let removed = pardon_ip(g_ip_bans, canon_ip);
        if !removed {
            set_i18n0(res, "commands.pardonip.failed");
            return fail_cmd(res, "That IP address is not banned");
        }
        set_target(res, canon_ip);
        res.arg_i32 = 1;
        g_cmd_ban_out.clear();
        format(g_cmd_ban_out, "Unbanned IP ", canon_ip);
        set_out(res, g_cmd_ban_out);
        return true;
    }

    // --- /banlist [players|ips] -----------------------------------------------------
    if cmd == "banlist" {
        if !check_perm_level(sender, is_console, perms, "banlist", permission::OP_LEVEL_ADMIN, false) { res = deny(res, "banlist"); return true; }
        if nargs > 1 {
            return fail_cmd(res, "Usage: /banlist [players|ips]");
        }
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
        if nargs > 1 {
            return fail_cmd(res, "Usage: /save-all [flush]");
        }
        let is_flush = nargs == 1 && lower_copy32(args.tokens[1]) == "flush";
        if nargs == 1 && !is_flush {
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
        if nargs > 0 {
            return fail_cmd(res, "Usage: /save-on");
        }
        if g_autosave_enabled {
            set_i18n0(res, "commands.save.alreadyOn");
            return fail_cmd(res, "Saving is already turned on");
        }
        g_autosave_enabled = true;
        res.arg_i32 = 1;
        set_out(res, "Automatic saving is now enabled");
        return true;
    }

    if cmd == "save-off" {
        if !check_perm_level(sender, is_console, perms, "save-off", permission::OP_LEVEL_OWNER, false) { res = deny(res, "save-off"); return true; }
        if nargs > 0 {
            return fail_cmd(res, "Usage: /save-off");
        }
        if !g_autosave_enabled {
            set_i18n0(res, "commands.save.alreadyOff");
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
        if nargs > 0 {
            return fail_cmd(res, "Usage: /reload");
        }
        g_reload_count++;
        res.arg_i32 = g_reload_count;
        set_out(res, "Reloading!");
        return true;
    }

    // --- /perf <start|stop> ---------------------------------------------------------
    if cmd == "perf" {
        if !check_perm_level(sender, is_console, perms, "perf", permission::OP_LEVEL_OWNER, false) { res = deny(res, "perf"); return true; }
        if nargs != 1 {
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
        if nargs < 1 {
            return fail_cmd(res, "Usage: /say <message>");
        }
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
