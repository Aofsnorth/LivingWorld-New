// Built-in server command parser and RBAC-guarded dispatcher.
namespace command;

import std;
import core.version;
import core.config;
import gameplay.permission;
import gameplay.experience;
import gameplay.item;
import world.world;
import world.weather;
import entity.player;

struct CommandResult {
    ok:           bool      = true,
    request_stop: bool      = false,
    output:       u8[..160] = "",
}

fn set_out(res: CommandResult&, text: const u8[:]) {
    res.output.clear();
    let n = if text.len < 160 { text.len } else { 160 };
    for i in n { res.output.push(text[i]); }
}

fn next_token(line: const u8[:], pos: i64&) -> const u8[:] {
    while pos < line.len && (line[pos] == ' ' || line[pos] == '\t') { pos++; }
    let start = pos;
    while pos < line.len && line[pos] != ' ' && line[pos] != '\t' { pos++; }
    return line[start..pos];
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

    var pos: i64 = 0;
    let cmd = next_token(line, pos);
    if cmd.len == 0 { return res; }

    if cmd == "help" {
        set_out(res, "Commands: /help /list /lwversion /time /weather /gamemode /give /effect /xp /op /deop /perm /tp /say /stop");
        return res;
    }

    if cmd == "lwversion" {
        let cur = version::current();
        var buf: u8[>..] = [];
        format(buf, "LivingWorld ", cur.label, " (Java ", cur.java_protocol, ", Bedrock ", cur.bedrock_protocol, ")");
        set_out(res, buf);
        return res;
    }

    if cmd == "list" {
        var buf: u8[>..] = [];
        format(buf, "Online players: ", player::online_count(pmgr));
        set_out(res, buf);
        return res;
    }

    if cmd == "stop" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.stop") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.stop");
            return res;
        }
        res.request_stop = true;
        set_out(res, "Stopping LivingWorld server...");
        return res;
    }

    if cmd == "time" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.time") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.time");
            return res;
        }
        let sub = next_token(line, pos);
        let arg = next_token(line, pos);
        if sub == "set" {
            if arg == "day" { w.daytime = 1000; }
            else if arg == "noon" { w.daytime = 6000; }
            else if arg == "night" { w.daytime = 13000; }
            else { w.daytime = config::parse_i64(arg, w.daytime) % 24000; }
            var buf: u8[>..] = [];
            format(buf, "Set time to ", w.daytime);
            set_out(res, buf);
            return res;
        }
        if sub == "add" {
            w.daytime = (w.daytime + config::parse_i64(arg, 0)) % 24000;
            var buf: u8[>..] = [];
            format(buf, "Time is now ", w.daytime);
            set_out(res, buf);
            return res;
        }
        var buf: u8[>..] = [];
        format(buf, "Current daytime: ", w.daytime);
        set_out(res, buf);
        return res;
    }

    if cmd == "weather" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.weather") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.weather");
            return res;
        }
        let mode = next_token(line, pos);
        if mode == "clear" {
            weather::set_phase(w.weather_state, weather::Phase.Clear, 12000);
            set_out(res, "Weather set to clear");
        } else if mode == "rain" {
            weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);
            set_out(res, "Weather set to rain");
        } else if mode == "thunder" {
            weather::set_phase(w.weather_state, weather::Phase.Thunder, 4000);
            set_out(res, "Weather set to thunder");
        } else {
            res.ok = false;
            set_out(res, "Usage: /weather <clear|rain|thunder>");
        }
        return res;
    }

    if cmd == "gamemode" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.gamemode") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.gamemode");
            return res;
        }
        let gm_tok = next_token(line, pos);
        let target_tok = next_token(line, pos);
        let target = if target_tok.len > 0 { target_tok } else { sender };
        let pidx = player::find_by_name(pmgr, target);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        var gm: i32 = 0;
        if gm_tok == "creative" || gm_tok == "1" { gm = 1; }
        else if gm_tok == "adventure" || gm_tok == "2" { gm = 2; }
        else if gm_tok == "spectator" || gm_tok == "3" { gm = 3; }
        pmgr.players[pidx].gamemode = gm;
        var buf: u8[>..] = [];
        format(buf, "Set gamemode of ", target, " to ", gm);
        set_out(res, buf);
        return res;
    }

    if cmd == "xp" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.xp") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.xp");
            return res;
        }
        let sub = next_token(line, pos);
        let target = next_token(line, pos);
        let amt_tok = next_token(line, pos);
        let pidx = player::find_by_name(pmgr, target);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        let amt = config::parse_i64(amt_tok, 0) as i32;
        if sub == "add" {
            pmgr.players[pidx].xp_state = experience::add_points(pmgr.players[pidx].xp_state, amt);
        } else if sub == "set" {
            pmgr.players[pidx].xp_state = experience::state_from_total_xp(amt);
        }
        var buf: u8[>..] = [];
        format(buf, target, " XP: ", pmgr.players[pidx].xp_state.total_xp, " (level ", pmgr.players[pidx].xp_state.level, ")");
        set_out(res, buf);
        return res;
    }

    if cmd == "op" || cmd == "deop" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.op") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.op");
            return res;
        }
        let target = next_token(line, pos);
        if target.len == 0 {
            res.ok = false;
            set_out(res, "Usage: /op <player> | /deop <player>");
            return res;
        }
        permission::set_op(perms, target, cmd == "op");
        var buf: u8[>..] = [];
        format(buf, if cmd == "op" { "Opped " } else { "De-opped " }, target);
        set_out(res, buf);
        return res;
    }

    if cmd == "perm" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.perm") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.perm");
            return res;
        }
        let sub = next_token(line, pos);
        let target = next_token(line, pos);
        let node = next_token(line, pos);
        if sub == "grant" {
            permission::set_user_permission(perms, target, node, true);
            set_out(res, "Permission granted");
        } else if sub == "revoke" {
            permission::set_user_permission(perms, target, node, false);
            set_out(res, "Permission revoked");
        } else if sub == "group" {
            permission::add_user_group(perms, target, node);
            set_out(res, "Group assigned");
        } else {
            res.ok = false;
            set_out(res, "Usage: /perm <grant|revoke|group> <player> <value>");
        }
        return res;
    }

    if cmd == "tp" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.tp") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.tp");
            return res;
        }
        let target = next_token(line, pos);
        let pidx = player::find_by_name(pmgr, target);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        let x = config::parse_i64(next_token(line, pos), 0) as f64;
        let y = config::parse_i64(next_token(line, pos), 64) as f64;
        let z = config::parse_i64(next_token(line, pos), 0) as f64;
        pmgr.players[pidx].x = x;
        pmgr.players[pidx].y = y;
        pmgr.players[pidx].z = z;
        set_out(res, "Teleported player");
        return res;
    }

    if cmd == "give" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.give") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.give");
            return res;
        }
        let target = next_token(line, pos);
        let item_tok = next_token(line, pos);
        let cnt_tok = next_token(line, pos);
        let pidx = player::find_by_name(pmgr, target);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        let iid = item::id_by_name(item_tok);
        if iid == item::ITEM_AIR {
            res.ok = false;
            set_out(res, "Unknown item name");
            return res;
        }
        var cnt = config::parse_i64(cnt_tok, 1);
        if cnt < 1 { cnt = 1; }
        if cnt > 64 { cnt = 64; }
        let _ = player::give_item(pmgr.players[pidx], item::ItemStack { item_id: iid, count: cnt as u8 });
        var buf: u8[>..] = [];
        format(buf, "Gave ", cnt, "x ", item_tok, " to ", target);
        set_out(res, buf);
        return res;
    }

    if cmd == "effect" {
        if !is_console && !permission::has_permission(perms, sender, "livingworld.command.effect") {
            res.ok = false;
            set_out(res, "Permission denied: livingworld.command.effect");
            return res;
        }
        let target = next_token(line, pos);
        let eff_tok = next_token(line, pos);
        let sec_tok = next_token(line, pos);
        let amp_tok = next_token(line, pos);
        let pidx = player::find_by_name(pmgr, target);
        if pidx < 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return res;
        }
        if eff_tok == "clear" {
            player::clear_effects(pmgr.players[pidx]);
            var buf: u8[>..] = [];
            format(buf, "Cleared effects on ", target);
            set_out(res, buf);
            return res;
        }
        let eid = player::effect_id_by_name(eff_tok);
        if eid == player::EFFECT_NONE {
            res.ok = false;
            set_out(res, "Usage: /effect <player> <speed|slowness|regen|resistance|poison|clear> [seconds] [amplifier]");
            return res;
        }
        var secs = config::parse_i64(sec_tok, 30);
        if secs < 1 { secs = 1; }
        if secs > 3600 { secs = 3600; }
        var amp = config::parse_i64(amp_tok, 0);
        if amp < 0 { amp = 0; }
        if amp > 4 { amp = 4; }
        let _ = player::apply_effect(pmgr.players[pidx], eid, amp as u8, (secs * 20) as i32);
        var buf: u8[>..] = [];
        format(buf, "Applied ", eff_tok, " to ", target, " for ", secs, "s");
        set_out(res, buf);
        return res;
    }

    if cmd == "say" {
        let msg = if pos < line.len { config::trim_ws(line[pos..]) } else { "" };
        var buf: u8[>..] = [];
        format(buf, "[", sender, "] ", msg);
        set_out(res, buf);
        return res;
    }

    res.ok = false;
    set_out(res, "Unknown command. Try /help");
    return res;
}
