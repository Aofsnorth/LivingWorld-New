// Built-in server command dispatcher router (delegates to cmd_admin, cmd_world, cmd_player,
// cmd_damage, and Java 26.3 /execute engine with lightweight scoreboard support).
//
// Invariants:
// - `/execute` requires `OP_LEVEL_GAMEMASTER` (2) or console authority before evaluating any
//   subcommand (`as`, `at`, `positioned`, `if`/`unless`, `store`, `run`).
// - Forked execution contexts are strictly bounded to 64 (`ExecuteContext[..64]`) per step to
//   prevent combinatorial explosion from nested `@e`/`@a` selectors.
// - Chained `run execute ...` flattens iteratively in the loop without stack recursion.
namespace command;

import std;
import math;
import gameplay.permission;
import world.world;
import entity.player;
import entity.mob;
import command.parser.parser;
import command.selector.selector;
import command.handlers.admin;
import command.handlers.world;
import command.handlers.player;
import command.handlers.player_meta;
import command.handlers.damage;

// =============================================================================
// Lightweight Command-Layer Scoreboard Store (for /execute if score & store)
// =============================================================================

import command.engine.dispatch_exec_cond;

// Iteratively unwrap one or more `/return` prefixes without recursion.
// Returns (is_return, has_inner, inner_args).
fn unwrap_return_cmd(
    cmd:        const u8[:],
    args:       ArgList&,
    sender:     const u8[:],
    is_console: bool,
    perms:      permission::Engine&,
    res:        CommandResult&,
) -> bool, bool, ArgList {
    var cur_args = ArgList {};
    if cmd != "return" { return false, false, cur_args; }
    cur_args = args;
    loop {
        if !check_perm_level(sender, is_console, perms, "return", permission::OP_LEVEL_GAMEMASTER, false) {
            res = deny(res, "return");
            return true, false, cur_args;
        }
        let cur_nargs = cur_args.tokens.len - 1;
        if cur_nargs < 1 {
            let _ = fail_cmd(res, "Usage: /return (<value> | fail | run <command>)");
            return true, false, cur_args;
        }
        let sub = lower_copy32(cur_args.tokens[1]);
        if sub == "fail" {
            if cur_nargs != 1 {
                let _ = fail_cmd(res, "Usage: /return fail");
                return true, false, cur_args;
            }
            res.ok = false;
            res.arg_i32 = 0;
            set_out(res, "Returned failure");
            return true, false, cur_args;
        }
        if sub == "run" {
            if cur_nargs < 2 {
                let _ = fail_cmd(res, "Usage: /return run <command>");
                return true, false, cur_args;
            }
            var next_args = ArgList {};
            var i: i64 = 2;
            while i < cur_args.tokens.len {
                if next_args.tokens.len < 32 { next_args.tokens.push(cur_args.tokens[i]); }
                i++;
            }
            cur_args = next_args;
            if canonical_command(cur_args.tokens[0]) == "return" {
                continue;
            }
            return true, true, cur_args;
        }
        if cur_nargs != 1 {
            let _ = fail_cmd(res, "Usage: /return (<value> | fail | run <command>)");
            return true, false, cur_args;
        }
        let val64, ok_v = parse_strict_i64(cur_args.tokens[1]);
        if !ok_v || val64 < -2147483648 || val64 > 2147483647 {
            let _ = fail_cmd(res, "Invalid integer return value");
            return true, false, cur_args;
        }
        res.ok = true;
        res.arg_i32 = val64 as i32;
        var buf: u8[>..] = [];
        format(buf, "Returned ", res.arg_i32);
        set_out(res, buf);
        return true, false, cur_args;
    }
}

// Narrow an i64 command result to the i32 stored by /execute store result with an
// explicit range invariant (Java (int)-cast wrap), then a checked conversion.
fn wrap_i64_to_i32(v: i64) -> i32 {
    let low = v & 4294967295;
    if low >= 2147483648 {
        return (low - 4294967296) as i32;
    }
    return low as i32;
}

fn dispatch_execute_impl(
    cmd:        const u8[:],
    args:       ArgList&,
    nargs:      i64,
    sender:     const u8[:],
    is_console: bool,
    w:          world::World&,
    pmgr:       player::Manager&,
    has_mobs:   bool,
    mobs:       mob::Store&,
    perms:      permission::Engine&,
    res:        CommandResult&,
) -> bool {
    if cmd != "execute" { return false; }
    if !check_perm_level(sender, is_console, perms, "execute", permission::OP_LEVEL_GAMEMASTER, false) {
        res = deny(res, "execute");
        return true;
    }
    if nargs < 1 {
        return fail_cmd(res, "Usage: /execute <as|at|positioned|rotated|facing|align|anchored|in|if|unless|store|run> ...");
    }

    var ctxs: ExecuteContext[..64] = [];
    var init_ctx = ExecuteContext {};
    copy_u8_32(init_ctx.sender, sender);
    init_ctx.is_console = is_console;
    let sx, sy, sz = sender_pos(pmgr, sender);
    let syaw, spitch = sender_rot(pmgr, sender);
    init_ctx.x = sx;
    init_ctx.y = sy;
    init_ctx.z = sz;
    init_ctx.yaw = syaw;
    init_ctx.pitch = spitch;
    init_ctx.dim = sender_dim(pmgr, sender);
    ctxs.push(init_ctx);

    var idx: i64 = 1;
    var has_run = false;
    var last_was_cond = false;
    var last_cond_count: i32 = 0;

    while idx < args.tokens.len {
        let sub = lower_copy32(args.tokens[idx]);

        if sub == "run" {
            idx++;
            if idx >= args.tokens.len {
                return fail_cmd(res, "Expected command after 'run'");
            }
            var look = idx;
            while look + 2 < args.tokens.len
                && canonical_command(args.tokens[look]) == "return"
                && lower_copy32(args.tokens[look + 1]) == "run" {
                look += 2;
            }
            if canonical_command(args.tokens[look]) == "execute" {
                if look > idx && ctxs.len > 0 {
                    if !check_perm_level(sender, is_console, perms, "return", permission::OP_LEVEL_GAMEMASTER, false) {
                        res = deny(res, "return");
                        return true;
                    }
                }
                idx = look + 1;
                if idx >= args.tokens.len {
                    return fail_cmd(res, "Usage: /execute <as|at|positioned|rotated|facing|align|anchored|in|if|unless|store|run> ...");
                }
                last_was_cond = false;
                last_cond_count = 0;
                continue;
            }
            has_run = true;
            break;
        }

        if sub == "as" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected target after 'as'"); }
            let tok = args.tokens[idx + 1];
            var next: ExecuteContext[..64] = [];
            for c in ctxs {
                let tgts, ok = resolve_targets_at_dim(pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                if !ok { return fail_cmd(res, "Invalid entity selector in /execute as"); }
                var added: i64 = 0;
                for ti in tgts.indices {
                    if next.len >= 64 { break; }
                    var nc = c;
                    copy_u8_32(nc.sender, pmgr.players[ti].username);
                    nc.is_console = false;
                    next.push(nc);
                    added++;
                }
                if has_mobs {
                    let m_tgts, ok_m = resolve_mob_targets_at_dim(mobs, pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                    if !ok_m { return fail_cmd(res, "Invalid entity selector in /execute as"); }
                    for mi in m_tgts.indices {
                        if next.len >= 64 { break; }
                        var nc = c;
                        var mbuf: u8[>..] = [];
                        format(mbuf, "mob#", mobs.mobs[mi].entity_id);
                        copy_u8_32(nc.sender, mbuf);
                        nc.is_console = false;
                        next.push(nc);
                        added++;
                    }
                }
                if added == 0 {
                    apply_execute_store(c, 0);
                }
            }
            ctxs = next;
            last_was_cond = false;
            last_cond_count = 0;
            idx += 2;
            continue;
        }

        if sub == "at" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected target after 'at'"); }
            let tok = args.tokens[idx + 1];
            var next: ExecuteContext[..64] = [];
            for c in ctxs {
                let tgts, ok = resolve_targets_at_dim(pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                if !ok { return fail_cmd(res, "Invalid entity selector in /execute at"); }
                var added: i64 = 0;
                for ti in tgts.indices {
                    if next.len >= 64 { break; }
                    var nc = c;
                    nc.x = pmgr.players[ti].x;
                    nc.y = pmgr.players[ti].y;
                    nc.z = pmgr.players[ti].z;
                    nc.yaw = pmgr.players[ti].yaw;
                    nc.pitch = pmgr.players[ti].pitch;
                    nc.dim = pmgr.players[ti].dim;
                    next.push(nc);
                    added++;
                }
                if has_mobs {
                    let m_tgts, ok_m = resolve_mob_targets_at_dim(mobs, pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                    if !ok_m { return fail_cmd(res, "Invalid entity selector in /execute at"); }
                    for mi in m_tgts.indices {
                        if next.len >= 64 { break; }
                        var nc = c;
                        nc.x = mobs.mobs[mi].x;
                        nc.y = mobs.mobs[mi].y;
                        nc.z = mobs.mobs[mi].z;
                        nc.yaw = mobs.mobs[mi].yaw;
                        nc.pitch = mobs.mobs[mi].head_pitch;
                        nc.dim = mobs.mobs[mi].dim;
                        next.push(nc);
                        added++;
                    }
                }
                if added == 0 {
                    apply_execute_store(c, 0);
                }
            }
            ctxs = next;
            last_was_cond = false;
            last_cond_count = 0;
            idx += 2;
            continue;
        }

        if sub == "positioned" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected coordinates, 'as', or 'over' after 'positioned'"); }
            let psub = lower_copy32(args.tokens[idx + 1]);
            if psub == "as" {
                if idx + 2 >= args.tokens.len { return fail_cmd(res, "Expected target after 'positioned as'"); }
                let tok = args.tokens[idx + 2];
                var next: ExecuteContext[..64] = [];
                for c in ctxs {
                    let tgts, ok = resolve_targets_at_dim(pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                    if !ok { return fail_cmd(res, "Invalid entity selector in /execute positioned as"); }
                    var added: i64 = 0;
                    for ti in tgts.indices {
                        if next.len >= 64 { break; }
                        var nc = c;
                        nc.x = pmgr.players[ti].x;
                        nc.y = pmgr.players[ti].y;
                        nc.z = pmgr.players[ti].z;
                        next.push(nc);
                        added++;
                    }
                    if has_mobs {
                        let m_tgts, ok_m = resolve_mob_targets_at_dim(mobs, pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                        if !ok_m { return fail_cmd(res, "Invalid entity selector in /execute positioned as"); }
                        for mi in m_tgts.indices {
                            if next.len >= 64 { break; }
                            var nc = c;
                            nc.x = mobs.mobs[mi].x;
                            nc.y = mobs.mobs[mi].y;
                            nc.z = mobs.mobs[mi].z;
                            next.push(nc);
                            added++;
                        }
                    }
                    if added == 0 {
                        apply_execute_store(c, 0);
                    }
                }
                ctxs = next;
                last_was_cond = false;
                last_cond_count = 0;
                idx += 3;
                continue;
            }
            if psub == "over" {
                if idx + 2 >= args.tokens.len { return fail_cmd(res, "Expected heightmap after 'positioned over'"); }
                let hm_tok = args.tokens[idx + 2];
                for &c in ctxs {
                    if !is_finite(c.x) || !is_finite(c.z) || abs(c.x) > MAX_COORD_F64 || abs(c.z) > MAX_COORD_F64 {
                        return fail_cmd(res, "Coordinates out of bounds in /execute positioned over");
                    }
                    let hy, ok_hm = eval_heightmap_y(w, c.dim, floor(c.x) as i32, floor(c.z) as i32, hm_tok);
                    if !ok_hm { return fail_cmd(res, "Invalid heightmap in /execute positioned over"); }
                    c.y = hy;
                }
                last_was_cond = false;
                last_cond_count = 0;
                idx += 3;
                continue;
            }
            if idx + 3 >= args.tokens.len { return fail_cmd(res, "Expected <x> <y> <z> after 'positioned'"); }
            for &c in ctxs {
                let by = c.y + (if c.anchor_eyes && args.tokens[idx + 1].len > 0 && args.tokens[idx + 1][0] == '^' { 1.62 } else { 0.0 });
                let nx, ny, nz, ok = parse_vec3_coords(
                    args.tokens[idx + 1],
                    args.tokens[idx + 2],
                    args.tokens[idx + 3],
                    c.x,
                    by,
                    c.z,
                    c.yaw,
                    c.pitch,
                    false,
                );
                if !ok { return fail_cmd(res, "Invalid coordinates in /execute positioned"); }
                c.x = nx;
                c.y = ny;
                c.z = nz;
            }
            last_was_cond = false;
            last_cond_count = 0;
            idx += 4;
            continue;
        }

        if sub == "rotated" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected <yaw> <pitch> or 'as' after 'rotated'"); }
            if lower_copy32(args.tokens[idx + 1]) == "as" {
                if idx + 2 >= args.tokens.len { return fail_cmd(res, "Expected target after 'rotated as'"); }
                let tok = args.tokens[idx + 2];
                var next: ExecuteContext[..64] = [];
                for c in ctxs {
                    let tgts, ok = resolve_targets_at_dim(pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                    if !ok { return fail_cmd(res, "Invalid entity selector in /execute rotated as"); }
                    var added: i64 = 0;
                    for ti in tgts.indices {
                        if next.len >= 64 { break; }
                        var nc = c;
                        nc.yaw = pmgr.players[ti].yaw;
                        nc.pitch = pmgr.players[ti].pitch;
                        next.push(nc);
                        added++;
                    }
                    if has_mobs {
                        let m_tgts, ok_m = resolve_mob_targets_at_dim(mobs, pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                        if !ok_m { return fail_cmd(res, "Invalid entity selector in /execute rotated as"); }
                        for mi in m_tgts.indices {
                            if next.len >= 64 { break; }
                            var nc = c;
                            nc.yaw = mobs.mobs[mi].yaw;
                            nc.pitch = mobs.mobs[mi].head_pitch;
                            next.push(nc);
                            added++;
                        }
                    }
                    if added == 0 {
                        apply_execute_store(c, 0);
                    }
                }
                ctxs = next;
                last_was_cond = false;
                last_cond_count = 0;
                idx += 3;
                continue;
            }
            if idx + 2 >= args.tokens.len { return fail_cmd(res, "Expected <yaw> <pitch> after 'rotated'"); }
            for &c in ctxs {
                let nyaw, oky = parse_rot_coord(args.tokens[idx + 1], c.yaw);
                let npitch, okp = parse_rot_coord(args.tokens[idx + 2], c.pitch);
                if !oky || !okp { return fail_cmd(res, "Invalid rotation in /execute rotated"); }
                c.yaw = nyaw;
                c.pitch = npitch;
            }
            last_was_cond = false;
            last_cond_count = 0;
            idx += 3;
            continue;
        }

        if sub == "facing" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected coordinates or 'entity' after 'facing'"); }
            if lower_copy32(args.tokens[idx + 1]) == "entity" {
                if idx + 3 >= args.tokens.len { return fail_cmd(res, "Usage: facing entity <targets> <feet|eyes>"); }
                let tok = args.tokens[idx + 2];
                let anc = lower_copy32(args.tokens[idx + 3]);
                if anc != "feet" && anc != "eyes" { return fail_cmd(res, "Expected 'feet' or 'eyes' in /execute facing entity"); }
                let tgt_eye: f64 = if anc == "eyes" { 1.62 } else { 0.0 };
                var next: ExecuteContext[..64] = [];
                for c in ctxs {
                    let tgts, ok = resolve_targets_at_dim(pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                    if !ok { return fail_cmd(res, "Invalid entity selector in /execute facing entity"); }
                    var added: i64 = 0;
                    let oy = c.y + (if c.anchor_eyes { 1.62 } else { 0.0 });
                    for ti in tgts.indices {
                        if next.len >= 64 { break; }
                        var nc = c;
                        let fy, fp = compute_facing_rot(c.x, oy, c.z, pmgr.players[ti].x, pmgr.players[ti].y + tgt_eye, pmgr.players[ti].z);
                        nc.yaw = fy;
                        nc.pitch = fp;
                        next.push(nc);
                        added++;
                    }
                    if has_mobs {
                        let m_tgts, ok_m = resolve_mob_targets_at_dim(mobs, pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                        if !ok_m { return fail_cmd(res, "Invalid entity selector in /execute facing entity"); }
                        for mi in m_tgts.indices {
                            if next.len >= 64 { break; }
                            var nc = c;
                            let fy, fp = compute_facing_rot(c.x, oy, c.z, mobs.mobs[mi].x, mobs.mobs[mi].y + tgt_eye, mobs.mobs[mi].z);
                            nc.yaw = fy;
                            nc.pitch = fp;
                            next.push(nc);
                            added++;
                        }
                    }
                    if added == 0 {
                        apply_execute_store(c, 0);
                    }
                }
                ctxs = next;
                last_was_cond = false;
                last_cond_count = 0;
                idx += 4;
                continue;
            }
            if idx + 3 >= args.tokens.len { return fail_cmd(res, "Expected <x> <y> <z> after 'facing'"); }
            for &c in ctxs {
                let oy = c.y + (if c.anchor_eyes { 1.62 } else { 0.0 });
                let parse_by = c.y + (if c.anchor_eyes && args.tokens[idx + 1].len > 0 && args.tokens[idx + 1][0] == '^' { 1.62 } else { 0.0 });
                let tx, ty, tz, ok = parse_vec3_coords(
                    args.tokens[idx + 1],
                    args.tokens[idx + 2],
                    args.tokens[idx + 3],
                    c.x,
                    parse_by,
                    c.z,
                    c.yaw,
                    c.pitch,
                    false,
                );
                if !ok { return fail_cmd(res, "Invalid coordinates in /execute facing"); }
                let fy, fp = compute_facing_rot(c.x, oy, c.z, tx, ty, tz);
                c.yaw = fy;
                c.pitch = fp;
            }
            last_was_cond = false;
            last_cond_count = 0;
            idx += 4;
            continue;
        }

        if sub == "align" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected axes (e.g. xyz) after 'align'"); }
            let axes = lower_copy32(args.tokens[idx + 1]);
            if axes.len == 0 || axes.len > 3 { return fail_cmd(res, "Invalid axes in /execute align"); }
            var ax = false;
            var ay = false;
            var az = false;
            for i in axes.len {
                let ch = axes[i];
                if ch == 'x' && !ax { ax = true; }
                else if ch == 'y' && !ay { ay = true; }
                else if ch == 'z' && !az { az = true; }
                else { return fail_cmd(res, "Invalid axes in /execute align"); }
            }
            for &c in ctxs {
                if ax { c.x = floor(c.x); }
                if ay { c.y = floor(c.y); }
                if az { c.z = floor(c.z); }
            }
            last_was_cond = false;
            last_cond_count = 0;
            idx += 2;
            continue;
        }

        if sub == "anchored" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected 'feet' or 'eyes' after 'anchored'"); }
            let anc = lower_copy32(args.tokens[idx + 1]);
            if anc != "feet" && anc != "eyes" { return fail_cmd(res, "Expected 'feet' or 'eyes' after 'anchored'"); }
            for &c in ctxs { c.anchor_eyes = anc == "eyes"; }
            last_was_cond = false;
            last_cond_count = 0;
            idx += 2;
            continue;
        }

        if sub == "in" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected dimension after 'in'"); }
            let dim_id, ok_dim = parse_dimension_id(args.tokens[idx + 1]);
            if !ok_dim { return fail_cmd(res, "Unknown dimension in /execute in"); }
            for &c in ctxs { c.dim = dim_id; }
            last_was_cond = false;
            last_cond_count = 0;
            idx += 2;
            continue;
        }

        if sub == "store" {
            if idx + 4 >= args.tokens.len { return fail_cmd(res, "Usage: store <result|success> (score <target> <objective> | bossbar <id> <value|max>)"); }
            let smode = lower_copy32(args.tokens[idx + 1]);
            let stype = lower_copy32(args.tokens[idx + 2]);
            if smode != "result" && smode != "success" {
                return fail_cmd(res, "Usage: store <result|success> (score <target> <objective> | bossbar <id> <value|max>)");
            }
            let mode_val = if smode == "result" { EXEC_STORE_RESULT } else { EXEC_STORE_SUCCESS };
            if stype == "score" {
                let tgt_tok = args.tokens[idx + 3];
                let obj_tok = args.tokens[idx + 4];
                for &c in ctxs {
                    let holder, ok_h = resolve_score_holder(pmgr, c, tgt_tok);
                    if !ok_h { return fail_cmd(res, "Invalid store score target"); }
                    c.store_mode = mode_val;
                    c.store_is_bossbar = false;
                    c.store_boss_max = false;
                    c.store_tgt = holder;
                    copy_u8_32(c.store_obj, obj_tok);
                }
                last_was_cond = false;
                last_cond_count = 0;
                idx += 5;
                continue;
            }
            if stype == "bossbar" {
                let id_tok = args.tokens[idx + 3];
                let field_tok = lower_copy32(args.tokens[idx + 4]);
                if field_tok != "value" && field_tok != "max" {
                    return fail_cmd(res, "Usage: store <result|success> bossbar <id> <value|max>");
                }
                let is_max = field_tok == "max";
                for &c in ctxs {
                    c.store_mode = mode_val;
                    c.store_is_bossbar = true;
                    c.store_boss_max = is_max;
                    copy_u8_64(c.store_boss_id, id_tok);
                }
                last_was_cond = false;
                last_cond_count = 0;
                idx += 5;
                continue;
            }
            return fail_cmd(res, "Usage: store <result|success> (score <target> <objective> | bossbar <id> <value|max>)");
        }

        if sub == "if" || sub == "unless" {
            if !eval_execute_if_unless(args, idx, ctxs, w, pmgr, has_mobs, mobs, sub == "unless", last_cond_count, res) { return true; }
            last_was_cond = true;
            continue;
        }

        return fail_cmd(res, "Unknown /execute subcommand");
    }

    if !has_run {
        // Only terminal if/unless conditions are executable without 'run' in Vanilla Java 26.3 Brigadier.
        if !last_was_cond {
            return fail_cmd(res, "Incomplete /execute command (expected 'run' or terminal condition)");
        }
        // Terminal condition check (e.g. /execute if block ... without run)
        if ctxs.len == 0 {
            res.ok = false;
            res.arg_i32 = 0;
            set_out(res, "Test failed");
            return true;
        }
        let passed_count: i32 = if last_cond_count > 0 { last_cond_count } else { ctxs.len as i32 };
        for c in ctxs {
            if c.store_mode == EXEC_STORE_RESULT {
                apply_execute_store(c, passed_count);
            } else if c.store_mode == EXEC_STORE_SUCCESS {
                apply_execute_store(c, 1);
            }
        }
        res.ok = true;
        res.action = CommandActionKind.ExecuteRun;
        res.dim = ctxs[ctxs.len - 1].dim;
        res.arg_i32 = passed_count;
        var buf: u8[>..] = [];
        format(buf, "Test passed, count: ", passed_count);
        set_out(res, buf);
        return true;
    }

    if ctxs.len == 0 {
        res.ok = false;
        res.arg_i32 = 0;
        set_out(res, "Test failed");
        return true;
    }

    let prev_override = g_exec_override;
    defer { g_exec_override = prev_override; }

    var any_ok = false;
    var last_res = CommandResult {};
    var last_ok_res = CommandResult {};
    for c in ctxs {
        let sub_args, ok_sub = build_run_args(args, idx, c);
        if !ok_sub || sub_args.tokens.len == 0 {
            apply_execute_store(c, 0);
            return fail_cmd(res, "Invalid arguments in /execute ... run");
        }
        g_exec_override.active = true;
        g_exec_override.x = c.x;
        g_exec_override.y = c.y;
        g_exec_override.z = c.z;
        g_exec_override.yaw = c.yaw;
        g_exec_override.pitch = c.pitch;
        g_exec_override.dim = c.dim;
        g_exec_override.anchor_eyes = c.anchor_eyes;
        g_exec_override.has_perm_sender = true;
        if prev_override.active && prev_override.has_perm_sender {
            g_exec_override.perm_sender = prev_override.perm_sender;
            g_exec_override.perm_is_console = prev_override.perm_is_console;
        } else {
            copy_u8_32(g_exec_override.perm_sender, sender);
            g_exec_override.perm_is_console = is_console;
        }

        var sub_res = CommandResult {};
        let sub_cmd = canonical_command(sub_args.tokens[0]);
        let sub_nargs = sub_args.tokens.len - 1;
        var handled = false;
        if sub_cmd == "return" {
            let _, has_inner, inner_args = unwrap_return_cmd(sub_cmd, sub_args, c.sender, c.is_console, perms, sub_res);
            handled = true;
            if has_inner {
                let inner_cmd = canonical_command(inner_args.tokens[0]);
                let inner_nargs = inner_args.tokens.len - 1;
                if has_mobs && inner_cmd == "damage" {
                    let _ = dispatch_damage_with_mobs(inner_cmd, inner_args, inner_nargs, c.sender, c.is_console, w, pmgr, mobs, perms, sub_res);
                } else if !dispatch_inner(inner_cmd, inner_args, inner_nargs, c.sender, c.is_console, w, pmgr, perms, sub_res) {
                    let _ = fail_cmd(sub_res, "Unknown command in /return run");
                }
            }
        } else if has_mobs && sub_cmd == "damage" {
            handled = dispatch_damage_with_mobs(sub_cmd, sub_args, sub_nargs, c.sender, c.is_console, w, pmgr, mobs, perms, sub_res);
        } else {
            handled = dispatch_inner(sub_cmd, sub_args, sub_nargs, c.sender, c.is_console, w, pmgr, perms, sub_res);
        }
        if !handled {
            sub_res.ok = false;
            var err_buf: u8[>..] = [];
            format(err_buf, "Unknown command: /", sub_args.tokens[0], ". Try /help");
            set_out(sub_res, err_buf);
        }
        if c.store_mode == EXEC_STORE_RESULT {
            var rval: i32 = 0;
            if sub_res.ok {
                rval = if sub_res.arg_i32 != 0 {
                    sub_res.arg_i32
                } else if sub_res.arg_i64 != 0 {
                    wrap_i64_to_i32(sub_res.arg_i64)
                } else {
                    0
                };
            }
            apply_execute_store(c, rval);
        } else if c.store_mode == EXEC_STORE_SUCCESS {
            apply_execute_store(c, if sub_res.ok { 1 } else { 0 });
        }
        if sub_res.ok {
            any_ok = true;
            last_ok_res = sub_res;
        }
        last_res = sub_res;
    }

    res = if any_ok { last_ok_res } else { last_res };
    res.ok = any_ok;
    return true;
}

fn dispatch_return_impl(
    cmd:        const u8[:],
    args:       ArgList&,
    nargs:      i64,
    sender:     const u8[:],
    is_console: bool,
    w:          world::World&,
    pmgr:       player::Manager&,
    has_mobs:   bool,
    mobs:       mob::Store&,
    perms:      permission::Engine&,
    res:        CommandResult&,
) -> bool {
    let _ = nargs;
    let is_ret, has_inner, inner_args = unwrap_return_cmd(cmd, args, sender, is_console, perms, res);
    if !is_ret { return false; }
    if !has_inner { return true; }
    let sub_cmd = canonical_command(inner_args.tokens[0]);
    let sub_nargs = inner_args.tokens.len - 1;
    if dispatch_execute_impl(sub_cmd, inner_args, sub_nargs, sender, is_console, w, pmgr, has_mobs, mobs, perms, res) {
        return true;
    }
    if has_mobs && sub_cmd == "damage" {
        return dispatch_damage_with_mobs(sub_cmd, inner_args, sub_nargs, sender, is_console, w, pmgr, mobs, perms, res);
    }
    if dispatch_inner(sub_cmd, inner_args, sub_nargs, sender, is_console, w, pmgr, perms, res) {
        return true;
    }
    return fail_cmd(res, "Unknown command in /return run");
}
