// Vanilla Java 26.3 player, chat, and entity parity commands:
// /teammsg (alias /tm), /tellraw, /rotate, /spreadplayers, /spectate,
// /trigger, /swing, /dialog, /posteffect, /waypoint.
namespace command;

import std;
import math;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser.parser;
import command.selector.selector;
import command.state.player_meta_store;
import command.state.parity_store;

// Extract the `"text"` string value from a JSON/SNBT text component, or strip surrounding quotes.
fn extract_tellraw_text(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    if raw.len >= 2 && (raw[0] == '"' || raw[0] == '\'') && raw[raw.len - 1] == raw[0] {
        var i: i64 = 1;
        while i + 1 < raw.len {
            if raw[i] == '\\' && i + 2 < raw.len {
                i++;
            }
            out.push(raw[i]);
            i++;
        }
        return;
    }
    // Look for "text" followed by ':' and a quoted string
    var i: i64 = 0;
    while i + 6 < raw.len {
        let match_quoted = raw[i] == '"' && raw[i + 1] == 't' && raw[i + 2] == 'e'
            && raw[i + 3] == 'x' && raw[i + 4] == 't' && raw[i + 5] == '"';
        if match_quoted {
            var j = i + 6;
            while j < raw.len && (raw[j] == ' ' || raw[j] == '\t' || raw[j] == ':') { j++; }
            if j < raw.len && (raw[j] == '"' || raw[j] == '\'') {
                let q = raw[j];
                j++;
                while j < raw.len && raw[j] != q {
                    if raw[j] == '\\' && j + 1 < raw.len { j++; }
                    out.push(raw[j]);
                    j++;
                }
                return;
            }
        }
        i++;
    }
    out.append(raw);
}

fn pp_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn find_safe_surface_y(w: world::World&, dim: i32, bx: i32, bz: i32, max_y: i32) -> i32 {
    let min_y: i32 = if dim == world::DIM_NETHER || dim == world::DIM_END { 0 } else { -63 };
    let cap_y: i32 = if dim == world::DIM_NETHER { 126 } else if dim == world::DIM_END { 255 } else { 319 };
    let hi = if max_y > cap_y { cap_y } else if max_y < min_y { min_y } else { max_y };
    var fallback: i32 = -1000;
    var y = hi;
    while y >= min_y {
        let b = world::get_block_dim(w, dim, bx, y, bz);
        let is_air = b == blocks::AIR || b == blocks::CAVE_AIR || b == blocks::VOID_AIR;
        if !is_air {
            if fallback == -1000 { fallback = y + 1; }
            let b1 = world::get_block_dim(w, dim, bx, y + 1, bz);
            let b2 = world::get_block_dim(w, dim, bx, y + 2, bz);
            let a1 = b1 == blocks::AIR || b1 == blocks::CAVE_AIR || b1 == blocks::VOID_AIR;
            let a2 = b2 == blocks::AIR || b2 == blocks::CAVE_AIR || b2 == blocks::VOID_AIR;
            if a1 && a2 {
                return y + 1;
            }
        }
        y--;
    }
    if fallback != -1000 { return fallback; }
    return if dim == world::DIM_END { 49 } else { 64 };
}

fn parity_parse_rot_arg(tok: const u8[:], base: f32) -> f32, bool {
    if tok.len == 0 { return 0.0, false; }
    if tok[0] == '~' {
        if tok.len == 1 { return base, true; }
        let d, ok = parse_f64(tok[1..]);
        if !ok || !pp_is_finite(d) { return 0.0, false; }
        let res_v = base + d;
        if !pp_is_finite(res_v) { return 0.0, false; }
        return res_v as f32, true;
    }
    let v, ok = parse_f64(tok);
    if !ok || !pp_is_finite(v) { return 0.0, false; }
    return v as f32, true;
}

fn parity_facing_angles(ox: f64, oy: f64, oz: f64, tx: f64, ty: f64, tz: f64) -> f32, f32 {
    if !pp_is_finite(ox) || !pp_is_finite(oy) || !pp_is_finite(oz)
        || !pp_is_finite(tx) || !pp_is_finite(ty) || !pp_is_finite(tz) {
        return 0.0, 0.0;
    }
    let dx = tx - ox;
    let dy = ty - oy;
    let dz = tz - oz;
    if dx == 0.0 && dy == 0.0 && dz == 0.0 {
        return 0.0, 0.0;
    }
    let horiz = sqrt(dx * dx + dz * dz);
    let pitch = -(atan2(dy, horiz) * RAD_TO_DEG_CMD);
    let yaw = (atan2(dz, dx) * RAD_TO_DEG_CMD) - 90.0;
    return wrap_degrees_180(yaw) as f32, pitch as f32;
}

fn dispatch_parity_player(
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
    // --- /teammsg <message> (alias: /tm) --------------------------------------------
    if cmd == "teammsg" {
        if !check_perm_level(sender, is_console, perms, "teammsg", permission::OP_LEVEL_NONE, true) {
            res = deny(res, "teammsg");
            return true;
        }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /teammsg <message>");
        }
        var sender_team: u8[..32] = "";
        for tm in g_pl9_store.team_members {
            if eq_ci(tm.member, sender) {
                copy_p32(sender_team, tm.team);
                break;
            }
        }
        if sender_team.len == 0 {
            return fail_cmd(res, "You must be on a team to message your team");
        }
        var recipients:   i32      = 0;
        var other_online: i32      = 0;
        var first_mate:   u8[..32] = "";
        for tm in g_pl9_store.team_members {
            if eq_ci(tm.team, sender_team) {
                recipients++;
                if !eq_ci(tm.member, sender) {
                    let mp = find_player_ci(pmgr, tm.member);
                    if mp >= 0 && pmgr.players[mp].online {
                        if other_online == 0 {
                            copy_p32(first_mate, pmgr.players[mp].username);
                        }
                        other_online++;
                    }
                }
            }
        }
        var body: u8[>..] = [];
        join_args(args, 1, body);
        var msg: u8[>..] = [];
        format(msg, "-> [", sender_team, "] <", sender, "> ", body);
        // Never use BroadcastChat for /teammsg so non-team players never receive team chat.
        if other_online > 0 {
            res.action = CommandActionKind.PrivateMessage;
            set_target(res, first_mate);
        } else {
            res.action = CommandActionKind.None;
        }
        res.arg_i32 = recipients;
        set_extra(res, msg);
        set_out(res, msg);
        return true;
    }

    // --- /tellraw <targets> <message> -----------------------------------------------
    if cmd == "tellraw" {
        if !check_perm_level(sender, is_console, perms, "tellraw", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "tellraw");
            return true;
        }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /tellraw <targets> <message>");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "No player was found");
        }
        var raw_json: u8[>..] = [];
        join_args(args, 2, raw_json);
        let _, ok_snbt = parse_snbt(raw_json);
        if !ok_snbt {
            return fail_cmd(res, "Invalid JSON text component in /tellraw");
        }
        var rendered: u8[>..] = [];
        extract_tellraw_text(raw_json, rendered);
        let first_idx = targets.indices[0];
        // Never fall back to BroadcastChat when targets > 1 to avoid leaking to untargeted players.
        res.action = CommandActionKind.PrivateMessage;
        set_target(res, pmgr.players[first_idx].username);
        res.arg_i32 = targets.indices.len as i32;
        set_extra(res, rendered);
        set_out(res, rendered);
        return true;
    }

    // --- /rotate <target> (<yaw> <pitch> | facing <x y z> | facing entity <e> [feet|eyes])
    if cmd == "rotate" {
        if !check_perm_level(sender, is_console, perms, "rotate", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "rotate");
            return true;
        }
        if nargs < 3 {
            return fail_cmd(res, "Usage: /rotate <target> (<yaw> <pitch> | facing <x> <y> <z> | facing entity <entity> [feet|eyes])");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "No entity was found");
        }
        if targets.indices.len > 1 {
            return fail_cmd(res, "Only one entity is allowed, but the provided selector allows more than one");
        }
        let pidx = targets.indices[0];
        let p .= pmgr.players[pidx];
        let mode = lower_copy32(args.tokens[2]);
        if mode == "facing" {
            if nargs >= 4 && lower_copy32(args.tokens[3]) == "entity" {
                if nargs < 5 {
                    return fail_cmd(res, "Usage: /rotate <target> facing entity <entity> [feet|eyes]");
                }
                let ftgts, ok_f = resolve_targets(pmgr, sender, args.tokens[4]);
                if !ok_f || ftgts.indices.len == 0 {
                    return fail_cmd(res, "No entity was found");
                }
                if ftgts.indices.len > 1 {
                    return fail_cmd(res, "Only one entity is allowed, but the provided selector allows more than one");
                }
                var anchor_eyes = false;
                if nargs >= 6 {
                    let anc = lower_copy32(args.tokens[5]);
                    if anc == "eyes" {
                        anchor_eyes = true;
                    } else if anc != "feet" {
                        return fail_cmd(res, "Expected 'feet' or 'eyes' anchor in /rotate");
                    }
                }
                let fidx = ftgts.indices[0];
                let ty = pmgr.players[fidx].y + (if anchor_eyes { 1.62 } else { 0.0 });
                let nyaw, npitch = parity_facing_angles(p.x, p.y + 1.62, p.z, pmgr.players[fidx].x, ty, pmgr.players[fidx].z);
                p.yaw = nyaw;
                p.pitch = npitch;
            } else {
                if nargs < 5 {
                    return fail_cmd(res, "Usage: /rotate <target> facing <x> <y> <z>");
                }
                let sx, sy, sz = sender_pos(pmgr, sender);
                let tx, okx = parse_coord_f64(args.tokens[3], sx);
                let ty, oky = parse_coord_f64(args.tokens[4], sy);
                let tz, okz = parse_coord_f64(args.tokens[5], sz);
                if !okx || !oky || !okz || !pp_is_finite(tx) || !pp_is_finite(ty) || !pp_is_finite(tz) {
                    return fail_cmd(res, "Invalid facing coordinates in /rotate");
                }
                let nyaw, npitch = parity_facing_angles(p.x, p.y + 1.62, p.z, tx, ty, tz);
                p.yaw = nyaw;
                p.pitch = npitch;
            }
        } else {
            let nyaw, ok_y = parity_parse_rot_arg(args.tokens[2], p.yaw);
            let npitch, ok_p = parity_parse_rot_arg(args.tokens[3], p.pitch);
            if !ok_y || !ok_p {
                return fail_cmd(res, "Invalid rotation angles in /rotate");
            }
            p.yaw = wrap_degrees_180(nyaw) as f32;
            p.pitch = if npitch < -90.0 { -90.0 } else if npitch > 90.0 { 90.0 } else { npitch };
        }
        res.arg_i32 = 1;
        var buf: u8[>..] = [];
        format(buf, "Rotated ", p.username);
        set_out(res, buf);
        return true;
    }

    // --- /spreadplayers <x> <z> <spreadDistance> <maxRange> [under <maxHeight>] <respectTeams> <targets>
    if cmd == "spreadplayers" {
        if !check_perm_level(sender, is_console, perms, "spreadplayers", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "spreadplayers");
            return true;
        }
        if nargs < 6 {
            return fail_cmd(res, "Usage: /spreadplayers <x> <z> <spreadDistance> <maxRange> [under <maxHeight>] <respectTeams> <targets>");
        }
        let sx, _, sz = sender_pos(pmgr, sender);
        let cx, ok_x = parse_coord_f64(args.tokens[1], sx);
        let cz, ok_z = parse_coord_f64(args.tokens[2], sz);
        let dist, ok_d = parse_f64(args.tokens[3]);
        let max_r, ok_r = parse_f64(args.tokens[4]);
        if !ok_x || !ok_z || !ok_d || !ok_r
            || !pp_is_finite(cx) || !pp_is_finite(cz) || !pp_is_finite(dist) || !pp_is_finite(max_r) {
            return fail_cmd(res, "Invalid numeric arguments in /spreadplayers");
        }
        if abs(cx) > MAX_COORD_F64 || abs(cz) > MAX_COORD_F64 || dist > MAX_COORD_F64 || max_r > MAX_COORD_F64 {
            return fail_cmd(res, "Coordinates or range out of bounds in /spreadplayers");
        }
        if dist < 0.0 {
            return fail_cmd(res, "Spread distance must be >= 0");
        }
        if max_r < dist + 1.0 {
            return fail_cmd(res, "Max range must be at least spreadDistance + 1");
        }
        var arg_i:      i64 = 5;
        var max_height: i32 = 319;
        if lower_copy32(args.tokens[arg_i]) == "under" {
            if nargs < 8 {
                return fail_cmd(res, "Usage: /spreadplayers <x> <z> <spreadDistance> <maxRange> under <maxHeight> <respectTeams> <targets>");
            }
            let mh64, ok_mh = parse_strict_i64(args.tokens[arg_i + 1]);
            if !ok_mh || mh64 < -64 || mh64 > 320 {
                return fail_cmd(res, "Invalid maxHeight in /spreadplayers");
            }
            max_height = mh64 as i32;
            arg_i += 2;
        }
        let rt_tok = lower_copy32(args.tokens[arg_i]);
        if rt_tok != "true" && rt_tok != "false" {
            return fail_cmd(res, "Expected true or false for respectTeams in /spreadplayers");
        }
        let respect_teams = rt_tok == "true";
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[arg_i + 1]);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "No entity was found");
        }
        let dim = sender_dim(pmgr, sender);

        // Assign each target to a placement group (shared by teammates when respectTeams=true).
        var tgt_grp:  i64[>..]      = [];
        var grp_team: u8[..32][>..] = [];
        for tidx in targets.indices {
            var assigned: i64      = -1;
            var tname:    u8[..32] = "";
            if respect_teams {
                let uname = pmgr.players[tidx].username;
                for tm in g_pl9_store.team_members {
                    if eq_ci(tm.member, uname) {
                        copy_p32(tname, tm.team);
                        break;
                    }
                }
                if tname.len > 0 {
                    for gi in grp_team.len {
                        if grp_team[gi].len > 0 && eq_ci(grp_team[gi], tname) {
                            assigned = gi;
                            break;
                        }
                    }
                }
            }
            if assigned < 0 {
                assigned = grp_team.len;
                grp_team.push(tname);
            }
            tgt_grp.push(assigned);
        }

        let num_groups = grp_team.len;
        let min_d2 = dist * dist;
        var grp_x:    f64[>..] = [];
        var grp_z:    f64[>..] = [];
        var seed_acc: u64      = (w.seed as u64) ^ parity_splitmix64((floor(cx) as i64) as u64) ^ parity_splitmix64((floor(cz) as i64) as u64);
        var need_relax = false;
        for g in num_groups {
            var best_x:      f64 = floor(cx) + 0.5;
            var best_z:      f64 = floor(cz) + 0.5;
            var best_min_d2: f64 = -1.0;
            var found_spot = false;
            var att: i32 = 0;
            while att < 64 {
                seed_acc = parity_splitmix64(seed_acc + (g as u64) + (att as u64) + 1);
                let ux = ((seed_acc & 65535) as f64) / 65535.0;
                seed_acc = parity_splitmix64(seed_acc);
                let uz = ((seed_acc & 65535) as f64) / 65535.0;
                let cand_x = floor(cx + (ux * 2.0 - 1.0) * max_r) + 0.5;
                let cand_z = floor(cz + (uz * 2.0 - 1.0) * max_r) + 0.5;
                var worst_d2: f64 = min_d2;
                var ok_dist = true;
                if dist > 0.0 {
                    for k in grp_x.len {
                        let ddx = cand_x - grp_x[k];
                        let ddz = cand_z - grp_z[k];
                        let d2 = ddx * ddx + ddz * ddz;
                        if k == 0 || d2 < worst_d2 { worst_d2 = d2; }
                        if d2 < min_d2 { ok_dist = false; }
                    }
                }
                if ok_dist {
                    best_x = cand_x;
                    best_z = cand_z;
                    found_spot = true;
                    break;
                }
                if worst_d2 > best_min_d2 {
                    best_min_d2 = worst_d2;
                    best_x = cand_x;
                    best_z = cand_z;
                }
                att++;
            }
            if !found_spot { need_relax = true; }
            grp_x.push(best_x);
            grp_z.push(best_z);
        }

        // Deterministic pairwise repulsion fallback if random placement left overlapping groups.
        let min_bx = cx - max_r;
        let max_bx = cx + max_r;
        let min_bz = cz - max_r;
        let max_bz = cz + max_r;
        if need_relax && dist > 0.0 && num_groups > 1 {
            var iter: i32 = 0;
            while iter < 64 {
                var moved_any = false;
                for a in num_groups {
                    var b = a + 1;
                    while b < num_groups {
                        let ddx = grp_x[b] - grp_x[a];
                        let ddz = grp_z[b] - grp_z[a];
                        let d2 = ddx * ddx + ddz * ddz;
                        if d2 < min_d2 {
                            moved_any = true;
                            var nx_dir: f64 = 1.0;
                            var nz_dir: f64 = 0.0;
                            var cur_d:  f64 = 0.0;
                            if d2 > 0.0001 {
                                cur_d = sqrt(d2);
                                nx_dir = ddx / cur_d;
                                nz_dir = ddz / cur_d;
                            }
                            let push_d = (dist - cur_d) * 0.5 + 0.25;
                            grp_x[a] -= nx_dir * push_d;
                            grp_z[a] -= nz_dir * push_d;
                            grp_x[b] += nx_dir * push_d;
                            grp_z[b] += nz_dir * push_d;
                            if grp_x[a] < min_bx { grp_x[a] = min_bx; }
                            if grp_x[a] > max_bx { grp_x[a] = max_bx; }
                            if grp_z[a] < min_bz { grp_z[a] = min_bz; }
                            if grp_z[a] > max_bz { grp_z[a] = max_bz; }
                            if grp_x[b] < min_bx { grp_x[b] = min_bx; }
                            if grp_x[b] > max_bx { grp_x[b] = max_bx; }
                            if grp_z[b] < min_bz { grp_z[b] = min_bz; }
                            if grp_z[b] > max_bz { grp_z[b] = max_bz; }
                        }
                        b++;
                    }
                }
                if !moved_any { break; }
                iter++;
            }
            for g in num_groups {
                grp_x[g] = floor(grp_x[g]) + 0.5;
                grp_z[g] = floor(grp_z[g]) + 0.5;
            }
        }

        if dist > 0.0 && num_groups > 1 {
            for a in num_groups {
                var b = a + 1;
                while b < num_groups {
                    let ddx = grp_x[b] - grp_x[a];
                    let ddz = grp_z[b] - grp_z[a];
                    if ddx * ddx + ddz * ddz < min_d2 {
                        return fail_cmd(res, "Could not spread players around center (not enough space for spreadDistance)");
                    }
                    b++;
                }
            }
        }

        var grp_y: f64[>..] = [];
        for g in num_groups {
            let sy_i = find_safe_surface_y(w, dim, floor(grp_x[g]) as i32, floor(grp_z[g]) as i32, max_height);
            let sy_f: f64 = sy_i;
            grp_y.push(sy_f);
        }

        var moved: i32 = 0;
        for ti in targets.indices.len {
            let tidx = targets.indices[ti];
            let g = tgt_grp[ti];
            let p .= pmgr.players[tidx];
            p.x = grp_x[g];
            p.y = grp_y[g];
            p.z = grp_z[g];
            p.dim = dim;
            p.fall_distance = 0.0;
            moved++;
        }
        res.action = CommandActionKind.Teleport;
        res.dim = dim;
        res.arg_i32 = moved;
        var buf: u8[>..] = [];
        format(buf, "Spread ", moved, " player(s) around ", cx, ", ", cz);
        set_out(res, buf);
        return true;
    }

    // --- /spectate [<target> [<player>]] --------------------------------------------
    if cmd == "spectate" {
        if !check_perm_level(sender, is_console, perms, "spectate", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "spectate");
            return true;
        }
        if nargs == 0 {
            var removed = false;
            var i: i64 = 0;
            while i < g_parity_store.spectates.len {
                if eq_ci(g_parity_store.spectates[i].player, sender) {
                    let last = g_parity_store.spectates.len - 1;
                    if i != last { g_parity_store.spectates[i] = g_parity_store.spectates[last]; }
                    let _ = g_parity_store.spectates.pop();
                    removed = true;
                } else {
                    i++;
                }
            }
            res.arg_i32 = if removed { 1 } else { 0 };
            set_out(res, "Stopped spectating");
            return true;
        }
        let tgts, ok_t = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_t || tgts.indices.len == 0 {
            return fail_cmd(res, "No entity was found");
        }
        if tgts.indices.len > 1 {
            return fail_cmd(res, "Only one entity is allowed, but the provided selector allows more than one");
        }
        let spec_tok: const u8[:] = if nargs >= 2 { args.tokens[2] } else { sender };
        let spec_tgts, ok_s = resolve_targets(pmgr, sender, spec_tok);
        if !ok_s || spec_tgts.indices.len == 0 {
            return fail_cmd(res, "No player was found");
        }
        if spec_tgts.indices.len > 1 {
            return fail_cmd(res, "Only one player is allowed");
        }
        let tidx = tgts.indices[0];
        let sidx = spec_tgts.indices[0];
        if tidx == sidx {
            return fail_cmd(res, "Can't spectate yourself");
        }
        if pmgr.players[sidx].gamemode != 3 {
            var err: u8[>..] = [];
            format(err, pmgr.players[sidx].username, " must be in spectator mode");
            return fail_cmd(res, err);
        }
        let tx = pmgr.players[tidx].x;
        let ty = pmgr.players[tidx].y;
        let tz = pmgr.players[tidx].z;
        let tdim = pmgr.players[tidx].dim;
        pmgr.players[sidx].x = tx;
        pmgr.players[sidx].y = ty;
        pmgr.players[sidx].z = tz;
        pmgr.players[sidx].dim = tdim;
        pmgr.players[sidx].yaw = pmgr.players[tidx].yaw;
        pmgr.players[sidx].pitch = pmgr.players[tidx].pitch;
        pmgr.players[sidx].fall_distance = 0.0;
        var updated = false;
        for &se in g_parity_store.spectates {
            if eq_ci(se.player, pmgr.players[sidx].username) {
                copy_p32(se.target, pmgr.players[tidx].username);
                updated = true;
                break;
            }
        }
        if !updated {
            var se = SpectateEntry {};
            copy_p32(se.player, pmgr.players[sidx].username);
            copy_p32(se.target, pmgr.players[tidx].username);
            g_parity_store.spectates.push(se);
        }
        res.action = CommandActionKind.Teleport;
        set_target(res, pmgr.players[sidx].username);
        res.fx = tx;
        res.fy = ty;
        res.fz = tz;
        res.dim = tdim;
        res.arg_i32 = 1;
        var buf: u8[>..] = [];
        format(buf, pmgr.players[sidx].username, " is now spectating ", pmgr.players[tidx].username);
        set_out(res, buf);
        return true;
    }

    // --- /trigger <objective> [add <value> | set <value>] ---------------------------
    if cmd == "trigger" {
        if !check_perm_level(sender, is_console, perms, "trigger", permission::OP_LEVEL_NONE, true) {
            res = deny(res, "trigger");
            return true;
        }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /trigger <objective> [add <value> | set <value>]");
        }
        let oname = args.tokens[1];
        let oi = pl9_find_objective(oname);
        if oi < 0 {
            return fail_cmd(res, "Unknown objective");
        }
        if !eq_ci(g_pl9_store.objectives[oi].criteria, "trigger") {
            return fail_cmd(res, "You can only trigger objectives that are 'trigger' type");
        }
        var trig_idx: i64 = -1;
        for i in g_parity_store.triggers.len {
            if eq_ci(g_parity_store.triggers[i].player, sender) && eq_ci(g_parity_store.triggers[i].objective, oname) {
                trig_idx = i;
                break;
            }
        }
        if trig_idx < 0 || !g_parity_store.triggers[trig_idx].enabled {
            return fail_cmd(res, "You cannot trigger this objective yet");
        }
        let si = pl9_find_score(sender, oname);
        let cur_v: i32 = if si >= 0 { g_pl9_store.scores[si].value } else { 0 };
        let cur64: i64 = cur_v;
        var new_v: i32 = if cur_v < 2147483647 { cur_v + 1 } else { 2147483647 };
        if nargs >= 2 {
            let op = lower_copy32(args.tokens[2]);
            if nargs < 3 {
                return fail_cmd(res, "Usage: /trigger <objective> [add <value> | set <value>]");
            }
            let amt64, ok_a = parse_strict_i64(args.tokens[3]);
            if !ok_a || amt64 < -2147483648 || amt64 > 2147483647 {
                return fail_cmd(res, "Invalid integer value for /trigger");
            }
            if op == "add" {
                let sum64 = cur64 + amt64;
                new_v = if sum64 < -2147483648 { -2147483648 } else if sum64 > 2147483647 { 2147483647 } else { sum64 as i32 };
            } else if op == "set" {
                new_v = amt64 as i32;
            } else {
                return fail_cmd(res, "Expected 'add' or 'set' in /trigger");
            }
        }
        if si >= 0 {
            g_pl9_store.scores[si].value = new_v;
        } else {
            var sv = ScoreValue {};
            copy_p32(sv.holder, sender);
            copy_p32(sv.objective, oname);
            sv.value = new_v;
            g_pl9_store.scores.push(sv);
        }
        bump_score_rev();
        g_parity_store.triggers[trig_idx].enabled = false;
        res.arg_i32 = new_v;
        var buf: u8[>..] = [];
        format(buf, "Triggered ", oname, " (value ", new_v, ")");
        set_out(res, buf);
        return true;
    }

    // --- /swing <targets> <mainhand|offhand> ----------------------------------------
    if cmd == "swing" {
        if !check_perm_level(sender, is_console, perms, "swing", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "swing");
            return true;
        }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /swing <targets> <mainhand|offhand>");
        }
        let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[1]);
        if !ok_sel || targets.indices.len == 0 {
            return fail_cmd(res, "No entity was found");
        }
        let hand = lower_copy32(args.tokens[2]);
        if hand != "mainhand" && hand != "offhand" {
            return fail_cmd(res, "Expected 'mainhand' or 'offhand' in /swing");
        }
        var dur:      i32      = 6;
        var anim_buf: u8[..32] = "";
        if nargs >= 3 {
            let d_val, ok_d = parse_strict_i64(args.tokens[3]);
            if ok_d {
                if d_val < 1 || d_val > 1000 {
                    return fail_cmd(res, "Invalid duration in /swing (1..1000)");
                }
                dur = d_val as i32;
                if nargs >= 4 { copy_p32(anim_buf, args.tokens[4]); }
            } else {
                copy_p32(anim_buf, args.tokens[3]);
                if nargs >= 4 {
                    let d2, ok_d2 = parse_strict_i64(args.tokens[4]);
                    if !ok_d2 || d2 < 1 || d2 > 1000 {
                        return fail_cmd(res, "Invalid duration in /swing (1..1000)");
                    }
                    dur = d2 as i32;
                }
            }
        }
        // Java 26.3: /swing triggers arm animation without resetting attack cooldown.
        for tidx in targets.indices {
            var ev = SwingCmdEvent { duration_ticks: dur };
            copy_p32(ev.target, pmgr.players[tidx].username);
            copy_p16(ev.hand, hand);
            if anim_buf.len > 0 { copy_p32(ev.animation, anim_buf); }
            g_parity_store.swing_events.push(ev);
        }
        res.arg_i32 = targets.indices.len as i32;
        var buf: u8[>..] = [];
        format(buf, "Swung ", hand, " for ", targets.indices.len, " entity(ies)");
        set_out(res, buf);
        return true;
    }

    // --- /dialog <show <targets> <dialog> | clear <targets>> ------------------------
    if cmd == "dialog" {
        if !check_perm_level(sender, is_console, perms, "dialog", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "dialog");
            return true;
        }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /dialog <show <targets> <dialog> | clear <targets>>");
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "clear" {
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
            if !ok_sel || targets.indices.len == 0 {
                return fail_cmd(res, "No player was found");
            }
            for tidx in targets.indices {
                var ev = DialogCmdEvent {};
                copy_p32(ev.target, pmgr.players[tidx].username);
                ev.clear = true;
                g_parity_store.dialog_events.push(ev);
            }
            res.arg_i32 = targets.indices.len as i32;
            var buf: u8[>..] = [];
            format(buf, "Cleared dialog for ", targets.indices.len, " player(s)");
            set_out(res, buf);
            return true;
        }
        if sub == "show" && nargs >= 3 {
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
            if !ok_sel || targets.indices.len == 0 {
                return fail_cmd(res, "No player was found");
            }
            let dlg = args.tokens[3];
            let _, ok_rl = parse_resource_location(dlg);
            let _, ok_snbt = parse_snbt(dlg);
            if !ok_rl && !ok_snbt {
                return fail_cmd(res, "Invalid dialog ID or SNBT in /dialog show");
            }
            for tidx in targets.indices {
                var ev = DialogCmdEvent {};
                copy_p32(ev.target, pmgr.players[tidx].username);
                copy_p96(ev.dialog, dlg);
                ev.clear = false;
                g_parity_store.dialog_events.push(ev);
            }
            res.arg_i32 = targets.indices.len as i32;
            var buf: u8[>..] = [];
            format(buf, "Showed dialog to ", targets.indices.len, " player(s)");
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /dialog <show <targets> <dialog> | clear <targets>>");
    }

    // --- /posteffect <set <targets> <effect> | clear <targets>> ---------------------
    if cmd == "posteffect" {
        if !check_perm_level(sender, is_console, perms, "posteffect", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "posteffect");
            return true;
        }
        if nargs < 2 {
            return fail_cmd(res, "Usage: /posteffect <set <targets> <effect> | clear <targets>>");
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "clear" {
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
            if !ok_sel || targets.indices.len == 0 {
                return fail_cmd(res, "No player was found");
            }
            for tidx in targets.indices {
                let uname = pmgr.players[tidx].username;
                var i: i64 = 0;
                while i < g_parity_store.post_effects.len {
                    if eq_ci(g_parity_store.post_effects[i].target, uname) {
                        let last = g_parity_store.post_effects.len - 1;
                        if i != last { g_parity_store.post_effects[i] = g_parity_store.post_effects[last]; }
                        let _ = g_parity_store.post_effects.pop();
                    } else {
                        i++;
                    }
                }
            }
            res.arg_i32 = targets.indices.len as i32;
            var buf: u8[>..] = [];
            format(buf, "Cleared post-effect for ", targets.indices.len, " player(s)");
            set_out(res, buf);
            return true;
        }
        if sub == "set" && nargs >= 3 {
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
            if !ok_sel || targets.indices.len == 0 {
                return fail_cmd(res, "No player was found");
            }
            let _, ok_rl = parse_resource_location(args.tokens[3]);
            if !ok_rl {
                return fail_cmd(res, "Invalid post-effect resource location");
            }
            for tidx in targets.indices {
                let uname = pmgr.players[tidx].username;
                var updated = false;
                for &pe in g_parity_store.post_effects {
                    if eq_ci(pe.target, uname) {
                        copy_p96(pe.effect, args.tokens[3]);
                        updated = true;
                        break;
                    }
                }
                if !updated {
                    var pe = PostEffectEntry {};
                    copy_p32(pe.target, uname);
                    copy_p96(pe.effect, args.tokens[3]);
                    g_parity_store.post_effects.push(pe);
                }
            }
            res.arg_i32 = targets.indices.len as i32;
            var buf: u8[>..] = [];
            format(buf, "Set post-effect ", args.tokens[3], " for ", targets.indices.len, " player(s)");
            set_out(res, buf);
            return true;
        }
        return fail_cmd(res, "Usage: /posteffect <set <targets> <effect> | clear <targets>>");
    }

    // --- /waypoint <list | modify <target> <color|style> ...> -----------------------
    if cmd == "waypoint" {
        if !check_perm_level(sender, is_console, perms, "waypoint", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "waypoint");
            return true;
        }
        if nargs < 1 {
            return fail_cmd(res, "Usage: /waypoint <list | modify <target> <color|style> ...>");
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "list" {
            let cnt = g_parity_store.waypoints.len as i32;
            res.arg_i32 = cnt;
            var buf: u8[>..] = [];
            if cnt == 0 {
                buf.append("No active waypoints");
            } else {
                format(buf, "Waypoints (", cnt, "): ");
                for i in g_parity_store.waypoints.len {
                    if i > 0 { buf.append(", "); }
                    buf.append(g_parity_store.waypoints[i].target);
                }
            }
            set_out(res, buf);
            return true;
        }
        if sub == "modify" && nargs >= 4 {
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
            if !ok_sel || targets.indices.len == 0 {
                return fail_cmd(res, "No entity was found");
            }
            let prop = lower_copy32(args.tokens[3]);
            let val_tok = args.tokens[4];
            if prop != "color" && prop != "style" {
                return fail_cmd(res, "Expected 'color' or 'style' in /waypoint modify");
            }
            let val_eff: const u8[:] = if nargs >= 5 && (lower_copy32(val_tok) == "hex" || lower_copy32(val_tok) == "set") {
                args.tokens[5]
            } else {
                val_tok
            };
            for tidx in targets.indices {
                let uname = pmgr.players[tidx].username;
                var wi: i64 = -1;
                for i in g_parity_store.waypoints.len {
                    if eq_ci(g_parity_store.waypoints[i].target, uname) {
                        wi = i;
                        break;
                    }
                }
                if wi < 0 {
                    var wp = WaypointEntry {};
                    copy_p32(wp.target, uname);
                    g_parity_store.waypoints.push(wp);
                    wi = g_parity_store.waypoints.len - 1;
                }
                if prop == "color" {
                    copy_p24(g_parity_store.waypoints[wi].color, val_eff);
                } else {
                    copy_p64(g_parity_store.waypoints[wi].style, val_eff);
                }
            }
            res.arg_i32 = targets.indices.len as i32;
            set_out(res, "Updated waypoint");
            return true;
        }
        return fail_cmd(res, "Usage: /waypoint <list | modify <target> <color|style> ...>");
    }

    return false;
}
