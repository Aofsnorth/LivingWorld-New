// Player management commands (/gamemode, /tp, /give, /xp; delegates meta commands to cmd_player_meta).
namespace command;

import std;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser.parser;
import command.selector.selector;
import command.handlers.player_meta;

import command.handlers.player_inv;

fn tp_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn clear_cross_dim_ride(pmgr: player::Manager&, pidx: i64, next_dim: i32) {
    if pmgr.players[pidx].dim == next_dim { return; }
    pmgr.players[pidx].riding_entity_id = -1;
    let eid = pmgr.players[pidx].entity_id;
    if eid >= 0 {
        for i in pmgr.players.len {
            if pmgr.players[i].riding_entity_id == eid {
                pmgr.players[i].riding_entity_id = -1;
            }
        }
    }
}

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
            if dst_targets.indices.len > 1 {
                res.ok = false;
                set_out(res, "Only one entity is allowed, but the provided selector allows more than one");
                return true;
            }
            let tidx = dst_targets.indices[0];
            let tx = pmgr.players[tidx].x;
            let ty = pmgr.players[tidx].y;
            let tz = pmgr.players[tidx].z;
            let tyaw = pmgr.players[tidx].yaw;
            let tpitch = pmgr.players[tidx].pitch;
            if !tp_is_finite(tx) || !tp_is_finite(ty) || !tp_is_finite(tz) || !tp_is_finite(tyaw) || !tp_is_finite(tpitch) {
                res.ok = false;
                set_out(res, "Destination coordinates are not finite");
                return true;
            }
            let tdim = pmgr.players[tidx].dim;
            clear_cross_dim_ride(pmgr, sidx, tdim);
            pmgr.players[sidx].x = tx;
            pmgr.players[sidx].y = ty;
            pmgr.players[sidx].z = tz;
            pmgr.players[sidx].dim = tdim;
            pmgr.players[sidx].yaw = tyaw;
            pmgr.players[sidx].pitch = tpitch;
            pmgr.players[sidx].fall_distance = 0.0;
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[sidx].username);
            res.fx = tx;
            res.fy = ty;
            res.fz = tz;
            res.dim = tdim;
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
            if dst_targets.indices.len > 1 {
                res.ok = false;
                set_out(res, "Only one entity is allowed, but the provided selector allows more than one");
                return true;
            }
            let p2 = dst_targets.indices[0];
            let tx = pmgr.players[p2].x;
            let ty = pmgr.players[p2].y;
            let tz = pmgr.players[p2].z;
            let tdim = pmgr.players[p2].dim;
            let tyaw = pmgr.players[p2].yaw;
            let tpitch = pmgr.players[p2].pitch;
            if !tp_is_finite(tx) || !tp_is_finite(ty) || !tp_is_finite(tz) || !tp_is_finite(tyaw) || !tp_is_finite(tpitch) {
                res.ok = false;
                set_out(res, "Destination coordinates are not finite");
                return true;
            }
            for p1 in src_targets.indices {
                clear_cross_dim_ride(pmgr, p1, tdim);
                pmgr.players[p1].x = tx;
                pmgr.players[p1].y = ty;
                pmgr.players[p1].z = tz;
                pmgr.players[p1].dim = tdim;
                pmgr.players[p1].yaw = tyaw;
                pmgr.players[p1].pitch = tpitch;
                pmgr.players[p1].fall_distance = 0.0;
            }
            let first_p = src_targets.indices[0];
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[first_p].username);
            res.fx = tx;
            res.fy = ty;
            res.fz = tz;
            res.dim = tdim;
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
            let bx, by, bz = sender_pos(pmgr, sender);
            let nx, ox = parse_coord_f64(args.tokens[1], bx);
            let ny, oy = parse_coord_f64(args.tokens[2], by);
            let nz, oz = parse_coord_f64(args.tokens[3], bz);
            if !ox || !oy || !oz || !tp_is_finite(nx) || !tp_is_finite(ny) || !tp_is_finite(nz) {
                res.ok = false;
                set_out(res, "Coordinates must be numbers or ~");
                return true;
            }
            let tdim = sender_dim(pmgr, sender);
            clear_cross_dim_ride(pmgr, sidx, tdim);
            pmgr.players[sidx].x = nx;
            pmgr.players[sidx].y = ny;
            pmgr.players[sidx].z = nz;
            pmgr.players[sidx].dim = tdim;
            pmgr.players[sidx].fall_distance = 0.0;
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[sidx].username);
            res.fx = nx;
            res.fy = ny;
            res.fz = nz;
            res.dim = tdim;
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
            if targets.indices.len > 1 || g_exec_override.active {
                let sx, sy, sz = sender_pos(pmgr, sender);
                bx = sx;
                by = sy;
                bz = sz;
            }
            let nx, ox = parse_coord_f64(args.tokens[2], bx);
            let ny, oy = parse_coord_f64(args.tokens[3], by);
            let nz, oz = parse_coord_f64(args.tokens[4], bz);
            if !ox || !oy || !oz || !tp_is_finite(nx) || !tp_is_finite(ny) || !tp_is_finite(nz) {
                res.ok = false;
                set_out(res, "Coordinates must be numbers or ~");
                return true;
            }
            var has_rot = false;
            var nyaw:   f64 = 0.0;
            var npitch: f64 = 0.0;
            if nargs >= 6 {
                let yv, oyaw = parse_coord_f64(args.tokens[5], pmgr.players[first_p].yaw);
                let pv, opitch = parse_coord_f64(args.tokens[6], pmgr.players[first_p].pitch);
                if !oyaw || !opitch || !tp_is_finite(yv) || !tp_is_finite(pv) || yv < -1000000000.0 || yv > 1000000000.0 {
                    res.ok = false;
                    set_out(res, "Rotation values must be numbers or ~");
                    return true;
                }
                nyaw = yv;
                npitch = if pv < -90.0 { -90.0 } else if pv > 90.0 { 90.0 } else { pv };
                has_rot = true;
            }
            let tdim = sender_dim(pmgr, sender);
            for pidx in targets.indices {
                clear_cross_dim_ride(pmgr, pidx, tdim);
                pmgr.players[pidx].x = nx;
                pmgr.players[pidx].y = ny;
                pmgr.players[pidx].z = nz;
                pmgr.players[pidx].dim = tdim;
                if has_rot {
                    pmgr.players[pidx].yaw = nyaw as f32;
                    pmgr.players[pidx].pitch = npitch as f32;
                }
                pmgr.players[pidx].fall_distance = 0.0;
            }
            res.action = CommandActionKind.Teleport;
            set_target(res, pmgr.players[first_p].username);
            res.fx = nx;
            res.fy = ny;
            res.fz = nz;
            res.dim = tdim;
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

    return dispatch_player_inv(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}
