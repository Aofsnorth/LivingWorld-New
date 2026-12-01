// Player management commands (/gamemode, /tp, /give, /xp; delegates meta commands to cmd_player_meta).
namespace command;

import std;
import gameplay.item;
import gameplay.permission;
import gameplay.experience;
import world.world;
import entity.player;
import command.parser;
import command.selector;
import command.cmd_player_meta;

fn dispatch_player(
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
    // --- /gamemode (alias: /gm) -----------------------------------------------------
    if cmd == "gamemode" {
        if !check_perm_level(sender, is_console, perms, "gamemode", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "gamemode"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /gamemode <survival|creative|adventure|spectator> [targets]");
            return true;
        }
        let gm, ok_gm = parse_gamemode(args.tokens[1]);
        if !ok_gm {
            res.ok = false;
            set_out(res, "Unknown gamemode (use survival/s/0, creative/c/1, adventure/a/2, spectator/sp/3)");
            return true;
        }
        let target: const u8[:] = if nargs >= 2 { args.tokens[2] } else { sender };
        let targets, ok_sel = resolve_targets(pmgr, sender, target);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        for idx in targets.indices {
            let p .= pmgr.players[idx];
            if p.gamemode != gm {
                p.previous_gamemode = p.gamemode;
                p.gamemode = gm;
            }
        }
        let first_idx = targets.indices[0];
        res.action = CommandActionKind.SetGamemode;
        set_target(res, pmgr.players[first_idx].username);
        res.arg_i32 = gm;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            format(buf, "Set gamemode of ", pmgr.players[first_idx].username, " to ", gm);
        } else {
            format(buf, "Set gamemode of ", targets.indices.len, " player(s) to ", gm);
        }
        set_out(res, buf);
        return true;
    }

    // --- /tp (alias: /teleport) -----------------------------------------------------
    if cmd == "tp" {
        if !check_perm_level(sender, is_console, perms, "tp", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "tp"); return true; }
        if nargs == 1 {
            // /tp <targetPlayer> (teleport sender to target)
            let sidx = find_player_ci(pmgr, sender);
            let dst_targets, ok_dst = resolve_targets(pmgr, sender, args.tokens[1]);
            if sidx < 0 || !ok_dst || dst_targets.indices.len == 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return true;
            }
            let tidx = dst_targets.indices[0];
            let tx = pmgr.players[tidx].x;
            let ty = pmgr.players[tidx].y;
            let tz = pmgr.players[tidx].z;
            pmgr.players[sidx].x = tx;
            pmgr.players[sidx].y = ty;
            pmgr.players[sidx].z = tz;
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[sidx].username);
            res.fx = tx;
            res.fy = ty;
            res.fz = tz;
            var buf: u8[>..] = [];
            format(buf, "Teleported ", pmgr.players[sidx].username, " to ", pmgr.players[tidx].username);
            set_out(res, buf);
            return true;
        }
        if nargs == 2 {
            // /tp <targets> <destinationPlayer>
            let src_targets, ok_src = resolve_targets(pmgr, sender, args.tokens[1]);
            let dst_targets, ok_dst = resolve_targets(pmgr, sender, args.tokens[2]);
            if !ok_src || !ok_dst || src_targets.indices.len == 0 || dst_targets.indices.len == 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return true;
            }
            let p2 = dst_targets.indices[0];
            let tx = pmgr.players[p2].x;
            let ty = pmgr.players[p2].y;
            let tz = pmgr.players[p2].z;
            for p1 in src_targets.indices {
                pmgr.players[p1].x = tx;
                pmgr.players[p1].y = ty;
                pmgr.players[p1].z = tz;
            }
            let first_p = src_targets.indices[0];
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[first_p].username);
            res.fx = tx;
            res.fy = ty;
            res.fz = tz;
            res.arg_i32 = src_targets.indices.len as i32;
            var buf: u8[>..] = [];
            if src_targets.indices.len == 1 {
                format(buf, "Teleported ", pmgr.players[first_p].username, " to ", pmgr.players[p2].username);
            } else {
                format(buf, "Teleported ", src_targets.indices.len, " player(s) to ", pmgr.players[p2].username);
            }
            set_out(res, buf);
            return true;
        }
        if nargs == 3 {
            // /tp <x> <y> <z> (teleport sender, supports float and ~ relative coords)
            let sidx = find_player_ci(pmgr, sender);
            if sidx < 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return true;
            }
            let bx = pmgr.players[sidx].x;
            let by = pmgr.players[sidx].y;
            let bz = pmgr.players[sidx].z;
            let nx, ox = parse_coord_f64(args.tokens[1], bx);
            let ny, oy = parse_coord_f64(args.tokens[2], by);
            let nz, oz = parse_coord_f64(args.tokens[3], bz);
            if !ox || !oy || !oz {
                res.ok = false;
                set_out(res, "Coordinates must be numbers or ~");
                return true;
            }
            pmgr.players[sidx].x = nx;
            pmgr.players[sidx].y = ny;
            pmgr.players[sidx].z = nz;
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[sidx].username);
            res.fx = nx;
            res.fy = ny;
            res.fz = nz;
            var buf: u8[>..] = [];
            format(buf, "Teleported ", pmgr.players[sidx].username, " to ", nx, " ", ny, " ", nz);
            set_out(res, buf);
            return true;
        }
        if nargs >= 4 {
            // /tp <targets> <x> <y> <z>
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
            if !ok_sel || targets.indices.len == 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return true;
            }
            let first_p = targets.indices[0];
            var bx = pmgr.players[first_p].x;
            var by = pmgr.players[first_p].y;
            var bz = pmgr.players[first_p].z;
            if targets.indices.len > 1 {
                let sx, sy, sz = sender_pos(pmgr, sender);
                bx = sx;
                by = sy;
                bz = sz;
            }
            let nx, ox = parse_coord_f64(args.tokens[2], bx);
            let ny, oy = parse_coord_f64(args.tokens[3], by);
            let nz, oz = parse_coord_f64(args.tokens[4], bz);
            if !ox || !oy || !oz {
                res.ok = false;
                set_out(res, "Coordinates must be numbers or ~");
                return true;
            }
            for pidx in targets.indices {
                pmgr.players[pidx].x = nx;
                pmgr.players[pidx].y = ny;
                pmgr.players[pidx].z = nz;
            }
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[first_p].username);
            res.fx = nx;
            res.fy = ny;
            res.fz = nz;
            res.arg_i32 = targets.indices.len as i32;
            var buf: u8[>..] = [];
            if targets.indices.len == 1 {
                format(buf, "Teleported ", pmgr.players[first_p].username, " to ", nx, " ", ny, " ", nz);
            } else {
                format(buf, "Teleported ", targets.indices.len, " player(s) to ", nx, " ", ny, " ", nz);
            }
            set_out(res, buf);
            return true;
        }
        res.ok = false;
        set_out(res, "Usage: /tp <x> <y> <z> | /tp <targets> [x y z | target]");
        return true;
    }

    // --- /give ----------------------------------------------------------------------
    if cmd == "give" {
        if !check_perm_level(sender, is_console, perms, "give", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "give"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /give <targets> <item> [count] | /give <item> [count]");
            return true;
        }
        var targets = TargetList {};
        var item_tok: u8[..96] = "";
        var cnt_tok:  u8[..96] = "";
        if nargs == 1 {
            let sidx = find_player_ci(pmgr, sender);
            if sidx >= 0 { targets.indices.push(sidx); }
            item_tok = args.tokens[1];
        } else {
            let t_try, ok_try = resolve_targets(pmgr, sender, args.tokens[1]);
            if ok_try && t_try.indices.len > 0 {
                targets = t_try;
                item_tok = args.tokens[2];
                if nargs >= 3 { cnt_tok = args.tokens[3]; }
            } else {
                let direct_item = item::id_by_name(lower_copy96(args.tokens[1]));
                if direct_item != item::ITEM_AIR {
                    let sidx = find_player_ci(pmgr, sender);
                    if sidx >= 0 { targets.indices.push(sidx); }
                    item_tok = args.tokens[1];
                    cnt_tok = args.tokens[2];
                }
            }
        }
        if targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        let iid = item::id_by_name(lower_copy96(item_tok));
        if iid == item::ITEM_AIR {
            res.ok = false;
            set_out(res, "Unknown item name");
            return true;
        }
        var cnt: i64 = 1;
        if cnt_tok.len > 0 {
            let parsed, ok_cnt = parse_strict_i64(cnt_tok);
            if !ok_cnt {
                res.ok = false;
                set_out(res, "Invalid item count");
                return true;
            }
            cnt = parsed;
        }
        if cnt < 1 { cnt = 1; }
        if cnt > 64 { cnt = 64; }
        for pidx in targets.indices {
            let _ = player::give_item(pmgr.players[pidx], item::ItemStack { item_id: iid, count: cnt as u8 });
        }
        let first_p = targets.indices[0];
        res.action = CommandActionKind.GiveItem;
        set_target(res, pmgr.players[first_p].username);
        res.block_id = iid;
        res.arg_i32 = cnt as i32;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            format(buf, "Gave ", cnt, "x ", item_tok, " to ", pmgr.players[first_p].username);
        } else {
            format(buf, "Gave ", cnt, "x ", item_tok, " to ", targets.indices.len, " player(s)");
        }
        set_out(res, buf);
        return true;
    }

    // --- /xp (alias: /experience) ---------------------------------------------------
    if cmd == "xp" {
        if !check_perm_level(sender, is_console, perms, "xp", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "xp"); return true; }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set|query> <targets> [amount[L]] [points|levels]");
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
        if !ok_sel || targets.indices.len == 0 {
            res.ok = false;
            set_out(res, "Player not found");
            return true;
        }
        if sub == "query" {
            let pidx = targets.indices[0];
            let cur = pmgr.players[pidx].xp_state;
            let orbs = experience::split_into_orbs(cur.total_xp);
            let pct = (cur.progress * 100.0) as i32;
            res.arg_i32 = cur.level;
            res.arg_i64 = cur.total_xp;
            var buf: u8[>..] = [];
            format(
                buf,
                pmgr.players[pidx].username,
                " is at Level ",
                cur.level,
                " (",
                cur.total_xp,
                " total XP, ",
                pct,
                "% to next, ",
                orbs.len,
                " orbs)",
            );
            set_out(res, buf);
            return true;
        }
        if sub != "add" && sub != "set" {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set|query> <targets> [amount[L]] [points|levels]");
            return true;
        }
        if nargs < 3 {
            res.ok = false;
            set_out(res, "Usage: /xp <add|set> <targets> <amount[L]> [points|levels]");
            return true;
        }
        var raw_amt: const u8[:] = args.tokens[3];
        var is_levels = false;
        if raw_amt.len > 1 && (raw_amt[raw_amt.len - 1] == 'L' || raw_amt[raw_amt.len - 1] == 'l') {
            is_levels = true;
            raw_amt = raw_amt[..raw_amt.len - 1];
        }
        if nargs >= 4 {
            let unit = lower_copy32(args.tokens[4]);
            if unit.len > 0 && unit[0] == 'l' { is_levels = true; }
        }
        let val64, ok_val = parse_strict_i64(raw_amt);
        if !ok_val {
            res.ok = false;
            set_out(res, "Invalid XP amount");
            return true;
        }
        let val = val64 as i32;
        for pidx in targets.indices {
            var next = pmgr.players[pidx].xp_state;
            if sub == "add" {
                if is_levels {
                    next = experience::add_levels(next, val);
                } else {
                    next = experience::add_points(next, val);
                }
            } else {
                let clamped = if val < 0 { 0 } else { val };
                if is_levels {
                    next = experience::state_from_total_xp(experience::total_xp_for_level(clamped));
                } else {
                    next = experience::state_from_total_xp(clamped);
                }
            }
            pmgr.players[pidx].xp_state = next;
        }
        let first_p = targets.indices[0];
        let fxp = pmgr.players[first_p].xp_state;
        res.action = CommandActionKind.XpChange;
        set_target(res, pmgr.players[first_p].username);
        res.arg_i32 = fxp.level;
        res.arg_i64 = fxp.total_xp;
        var buf: u8[>..] = [];
        if targets.indices.len == 1 {
            format(buf, pmgr.players[first_p].username, " XP: ", fxp.total_xp, " (level ", fxp.level, ")");
        } else {
            format(buf, "Updated XP for ", targets.indices.len, " player(s)");
        }
        set_out(res, buf);
        return true;
    }

    return dispatch_player_meta(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}
