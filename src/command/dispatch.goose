// Built-in server command dispatcher router (delegates to cmd_admin, cmd_world, cmd_player,
// cmd_damage, and Java 26.3 /execute engine with lightweight scoreboard support).
namespace command;

import std;
import math;
import core.config;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import entity.player;
import entity.mob;
import command.parser;
import command.selector;
import command.cmd_admin;
import command.cmd_world;
import command.cmd_player;
import command.cmd_player_meta;
import command.cmd_damage;

// =============================================================================
// Lightweight Command-Layer Scoreboard Store (for /execute if score & store)
// =============================================================================

struct ScoreEntry {
    holder:    u8[..32] = "",
    objective: u8[..32] = "",
    value:     i32      = 0,
}

root struct ScoreStore {
    entries: ScoreEntry[>..] = [],
}

var g_scores = ScoreStore {};

fn reset_scores() {
    g_scores.entries.clear();
}

fn set_score(holder: const u8[:], objective: const u8[:], value: i32) {
    if holder.len == 0 || objective.len == 0 { return; }
    // Sync into PL9 /scoreboard store (update or insert) so /scoreboard & /execute always agree.
    var synced_pl9 = false;
    for &ps in g_pl9_store.scores {
        if eq_ci(ps.holder, holder) && eq_ci(ps.objective, objective) {
            ps.value = value;
            synced_pl9 = true;
            break;
        }
    }
    if !synced_pl9 {
        var prec = ScoreValue {};
        copy_u8_32(prec.holder, holder);
        copy_u8_32(prec.objective, objective);
        prec.value = value;
        g_pl9_store.scores.push(prec);
    }
    for &e in g_scores.entries {
        if eq_ci(e.holder, holder) && eq_ci(e.objective, objective) {
            e.value = value;
            return;
        }
    }
    var rec = ScoreEntry {};
    copy_u8_32(rec.holder, holder);
    copy_u8_32(rec.objective, objective);
    rec.value = value;
    g_scores.entries.push(rec);
}

fn get_score(holder: const u8[:], objective: const u8[:]) -> i32, bool {
    for e in g_scores.entries {
        if eq_ci(e.holder, holder) && eq_ci(e.objective, objective) {
            return e.value, true;
        }
    }
    for ps in g_pl9_store.scores {
        if eq_ci(ps.holder, holder) && eq_ci(ps.objective, objective) {
            return ps.value, true;
        }
    }
    return 0, false;
}

fn has_score(holder: const u8[:], objective: const u8[:]) -> bool {
    let _, ok = get_score(holder, objective);
    return ok;
}

// =============================================================================
// Java 26.3 /execute Subcommand Engine (iterative, zero-recursion, zero-alloc)
// =============================================================================

const EXEC_STORE_NONE:    u8 = 0;
const EXEC_STORE_RESULT:  u8 = 1;
const EXEC_STORE_SUCCESS: u8 = 2;

struct ExecuteContext {
    sender:      u8[..32] = "",
    is_console:  bool     = false,
    x:           f64      = 0.0,
    y:           f64      = 64.0,
    z:           f64      = 0.0,
    yaw:         f32      = 0.0,
    pitch:       f32      = 0.0,
    dim:         i32      = world::DIM_OVERWORLD,
    anchor_eyes: bool     = false,
    store_mode:  u8       = EXEC_STORE_NONE,
    store_tgt:   u8[..32] = "",
    store_obj:   u8[..32] = "",
}

fn parse_dimension_id(raw: const u8[:]) -> i32, bool {
    let lc = lower_copy96(raw);
    let stripped = strip_minecraft_prefix(lc);
    if stripped == "overworld" { return world::DIM_OVERWORLD, true; }
    if stripped == "the_nether" || stripped == "nether" { return world::DIM_NETHER, true; }
    if stripped == "the_end" || stripped == "end" { return world::DIM_END, true; }
    return world::DIM_OVERWORLD, false;
}

fn parse_rot_coord(tok: const u8[:], base: f32) -> f32, bool {
    if tok.len == 0 { return 0.0, false; }
    if tok[0] == '~' {
        if tok.len == 1 { return base, true; }
        let d, ok = parse_f64(tok[1..]);
        if !ok { return 0.0, false; }
        return (base + d) as f32, true;
    }
    let v, ok = parse_f64(tok);
    if !ok { return 0.0, false; }
    return v as f32, true;
}

fn compute_facing_rot(ox: f64, oy: f64, oz: f64, tx: f64, ty: f64, tz: f64) -> f32, f32 {
    let dx = tx - ox;
    let dy = ty - oy;
    let dz = tz - oz;
    let horiz = sqrt(dx * dx + dz * dz);
    let pitch = -(atan2(dy, horiz) * RAD_TO_DEG_CMD);
    let yaw = (atan2(dz, dx) * RAD_TO_DEG_CMD) - 90.0;
    return wrap_degrees_180(yaw) as f32, pitch as f32;
}

fn resolve_score_holder(pmgr: player::Manager&, ctx: ExecuteContext&, tok: const u8[:]) -> u8[..32], bool {
    var out: u8[..32] = "";
    if tok.len == 0 { return out, false; }
    if tok[0] == '@' {
        let tgts, ok = resolve_targets_at(pmgr, ctx.sender, tok, ctx.x, ctx.y, ctx.z);
        if !ok || tgts.indices.len != 1 { return out, false; }
        copy_u8_32(out, pmgr.players[tgts.indices[0]].username);
        return out, true;
    }
    copy_u8_32(out, tok);
    return out, true;
}

fn eval_blocks_match(
    w:      world::World&,
    dim:    i32,
    x1:     i32,
    y1:     i32,
    z1:     i32,
    x2:     i32,
    y2:     i32,
    z2:     i32,
    dx:     i32,
    dy:     i32,
    dz:     i32,
    masked: bool,
) -> bool {
    let min_x = if x1 < x2 { x1 } else { x2 };
    let max_x = if x1 > x2 { x1 } else { x2 };
    let min_y = if y1 < y2 { y1 } else { y2 };
    let max_y = if y1 > y2 { y1 } else { y2 };
    let min_z = if z1 < z2 { z1 } else { z2 };
    let max_z = if z1 > z2 { z1 } else { z2 };
    let vol: i64 = ((max_x - min_x + 1) as i64) * (max_y - min_y + 1) * (max_z - min_z + 1);
    if vol <= 0 || vol > MAX_FILL_VOLUME { return false; }

    var sx = min_x;
    while sx <= max_x {
        var sy = min_y;
        while sy <= max_y {
            var sz = min_z;
            while sz <= max_z {
                let sb = world::get_block_dim(w, dim, sx, sy, sz);
                if !(masked && sb == blocks::AIR) {
                    let db = world::get_block_dim(w, dim, dx + (sx - min_x), dy + (sy - min_y), dz + (sz - min_z));
                    if sb != db { return false; }
                }
                sz++;
            }
            sy++;
        }
        sx++;
    }
    return true;
}

fn dispatch_inner(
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
    if dispatch_admin(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_world(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_player(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_damage(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    return false;
}

fn parse_block_pos_ctx(
    tx:  const u8[:],
    ty:  const u8[:],
    tz:  const u8[:],
    ctx: ExecuteContext&,
) -> i32, i32, i32, bool {
    if tx.len == 0 || ty.len == 0 || tz.len == 0 { return 0, 0, 0, false; }
    let c0 = tx[0] == '^';
    let c1 = ty[0] == '^';
    let c2 = tz[0] == '^';
    if c0 || c1 || c2 {
        if !(c0 && c1 && c2) { return 0, 0, 0, false; }
        let by = ctx.y + (if ctx.anchor_eyes { 1.62 } else { 0.0 });
        let lx, ly, lz, ok = parse_local_vec3(tx, ty, tz, ctx.x, by, ctx.z, ctx.yaw, ctx.pitch);
        if !ok { return 0, 0, 0, false; }
        return floor(lx) as i32, floor(ly) as i32, floor(lz) as i32, true;
    }
    let bx, okx = parse_coord_int(tx, ctx.x);
    let by, oky = parse_coord_int(ty, ctx.y);
    let bz, okz = parse_coord_int(tz, ctx.z);
    if !okx || !oky || !okz { return 0, 0, 0, false; }
    return bx, by, bz, true;
}

// Build a sub-command ArgList from args[run_idx..], resolving any local (^ ^ ^) triplets
// against the active ExecuteContext so sub-commands like setblock/fill/clone/tp/summon work seamlessly.
fn build_run_args(args: ArgList&, run_idx: i64, ctx: ExecuteContext&) -> ArgList, bool {
    var out = ArgList {};
    if run_idx >= args.tokens.len { return out, false; }
    let sub_cmd = canonical_command(args.tokens[run_idx]);
    let int_coords = sub_cmd == "setblock" || sub_cmd == "fill" || sub_cmd == "clone"
        || sub_cmd == "spawnpoint" || sub_cmd == "setworldspawn";
    let base_y = ctx.y + (if ctx.anchor_eyes { 1.62 } else { 0.0 });

    var i = run_idx;
    while i < args.tokens.len {
        let tok = args.tokens[i];
        if tok.len > 0 && tok[0] == '^' {
            if i + 2 >= args.tokens.len { return out, false; }
            let lx, ly, lz, ok = parse_local_vec3(
                args.tokens[i],
                args.tokens[i + 1],
                args.tokens[i + 2],
                ctx.x,
                base_y,
                ctx.z,
                ctx.yaw,
                ctx.pitch,
            );
            if !ok { return out, false; }
            var bx: u8[..96] = "";
            var by: u8[..96] = "";
            var bz: u8[..96] = "";
            if int_coords {
                format(bx, floor(lx) as i64);
                format(by, floor(ly) as i64);
                format(bz, floor(lz) as i64);
            } else {
                format(bx, lx);
                format(by, ly);
                format(bz, lz);
            }
            if out.tokens.len < 32 { out.tokens.push(bx); }
            if out.tokens.len < 32 { out.tokens.push(by); }
            if out.tokens.len < 32 { out.tokens.push(bz); }
            i += 3;
            continue;
        }
        if out.tokens.len < 32 { out.tokens.push(tok); }
        i++;
    }
    return out, true;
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
    init_ctx.dim = if g_exec_override.active { g_exec_override.dim } else { world::DIM_OVERWORLD };
    ctxs.push(init_ctx);

    var idx: i64 = 1;
    var has_run = false;

    while idx < args.tokens.len {
        let sub = lower_copy32(args.tokens[idx]);

        if sub == "run" {
            idx++;
            if idx >= args.tokens.len {
                return fail_cmd(res, "Expected command after 'run'");
            }
            if canonical_command(args.tokens[idx]) == "execute" {
                idx++;
                if idx >= args.tokens.len {
                    return fail_cmd(res, "Usage: /execute <as|at|positioned|rotated|facing|align|anchored|in|if|unless|store|run> ...");
                }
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
                let tgts, ok = resolve_targets_at(pmgr, c.sender, tok, c.x, c.y, c.z);
                if !ok { return fail_cmd(res, "Invalid entity selector in /execute as"); }
                if tgts.indices.len == 0 && c.store_mode != EXEC_STORE_NONE {
                    set_score(c.store_tgt, c.store_obj, 0);
                }
                for ti in tgts.indices {
                    if next.len >= 64 { break; }
                    var nc = c;
                    copy_u8_32(nc.sender, pmgr.players[ti].username);
                    nc.is_console = false;
                    next.push(nc);
                }
            }
            ctxs = next;
            idx += 2;
            continue;
        }

        if sub == "at" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected target after 'at'"); }
            let tok = args.tokens[idx + 1];
            var next: ExecuteContext[..64] = [];
            for c in ctxs {
                let tgts, ok = resolve_targets_at(pmgr, c.sender, tok, c.x, c.y, c.z);
                if !ok { return fail_cmd(res, "Invalid entity selector in /execute at"); }
                if tgts.indices.len == 0 && c.store_mode != EXEC_STORE_NONE {
                    set_score(c.store_tgt, c.store_obj, 0);
                }
                for ti in tgts.indices {
                    if next.len >= 64 { break; }
                    var nc = c;
                    nc.x = pmgr.players[ti].x;
                    nc.y = pmgr.players[ti].y;
                    nc.z = pmgr.players[ti].z;
                    nc.yaw = pmgr.players[ti].yaw;
                    nc.pitch = pmgr.players[ti].pitch;
                    next.push(nc);
                }
            }
            ctxs = next;
            idx += 2;
            continue;
        }

        if sub == "positioned" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected coordinates or 'as' after 'positioned'"); }
            if lower_copy32(args.tokens[idx + 1]) == "as" {
                if idx + 2 >= args.tokens.len { return fail_cmd(res, "Expected target after 'positioned as'"); }
                let tok = args.tokens[idx + 2];
                var next: ExecuteContext[..64] = [];
                for c in ctxs {
                    let tgts, ok = resolve_targets_at(pmgr, c.sender, tok, c.x, c.y, c.z);
                    if !ok { return fail_cmd(res, "Invalid entity selector in /execute positioned as"); }
                    if tgts.indices.len == 0 && c.store_mode != EXEC_STORE_NONE {
                        set_score(c.store_tgt, c.store_obj, 0);
                    }
                    for ti in tgts.indices {
                        if next.len >= 64 { break; }
                        var nc = c;
                        nc.x = pmgr.players[ti].x;
                        nc.y = pmgr.players[ti].y;
                        nc.z = pmgr.players[ti].z;
                        next.push(nc);
                    }
                }
                ctxs = next;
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
                    let tgts, ok = resolve_targets_at(pmgr, c.sender, tok, c.x, c.y, c.z);
                    if !ok { return fail_cmd(res, "Invalid entity selector in /execute rotated as"); }
                    if tgts.indices.len == 0 && c.store_mode != EXEC_STORE_NONE {
                        set_score(c.store_tgt, c.store_obj, 0);
                    }
                    for ti in tgts.indices {
                        if next.len >= 64 { break; }
                        var nc = c;
                        nc.yaw = pmgr.players[ti].yaw;
                        nc.pitch = pmgr.players[ti].pitch;
                        next.push(nc);
                    }
                }
                ctxs = next;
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
                    let tgts, ok = resolve_targets_at(pmgr, c.sender, tok, c.x, c.y, c.z);
                    if !ok { return fail_cmd(res, "Invalid entity selector in /execute facing entity"); }
                    if tgts.indices.len == 0 && c.store_mode != EXEC_STORE_NONE {
                        set_score(c.store_tgt, c.store_obj, 0);
                    }
                    let oy = c.y + (if c.anchor_eyes { 1.62 } else { 0.0 });
                    for ti in tgts.indices {
                        if next.len >= 64 { break; }
                        var nc = c;
                        let fy, fp = compute_facing_rot(c.x, oy, c.z, pmgr.players[ti].x, pmgr.players[ti].y + tgt_eye, pmgr.players[ti].z);
                        nc.yaw = fy;
                        nc.pitch = fp;
                        next.push(nc);
                    }
                }
                ctxs = next;
                idx += 4;
                continue;
            }
            if idx + 3 >= args.tokens.len { return fail_cmd(res, "Expected <x> <y> <z> after 'facing'"); }
            for &c in ctxs {
                let oy = c.y + (if c.anchor_eyes { 1.62 } else { 0.0 });
                let tx, ty, tz, ok = parse_vec3_coords(
                    args.tokens[idx + 1],
                    args.tokens[idx + 2],
                    args.tokens[idx + 3],
                    c.x,
                    oy,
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
            idx += 2;
            continue;
        }

        if sub == "anchored" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected 'feet' or 'eyes' after 'anchored'"); }
            let anc = lower_copy32(args.tokens[idx + 1]);
            if anc != "feet" && anc != "eyes" { return fail_cmd(res, "Expected 'feet' or 'eyes' after 'anchored'"); }
            for &c in ctxs { c.anchor_eyes = anc == "eyes"; }
            idx += 2;
            continue;
        }

        if sub == "in" {
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected dimension after 'in'"); }
            let dim_id, ok_dim = parse_dimension_id(args.tokens[idx + 1]);
            if !ok_dim { return fail_cmd(res, "Unknown dimension in /execute in"); }
            for &c in ctxs { c.dim = dim_id; }
            idx += 2;
            continue;
        }

        if sub == "store" {
            if idx + 4 >= args.tokens.len { return fail_cmd(res, "Usage: store <result|success> score <target> <objective>"); }
            let smode = lower_copy32(args.tokens[idx + 1]);
            let stype = lower_copy32(args.tokens[idx + 2]);
            if (smode != "result" && smode != "success") || stype != "score" {
                return fail_cmd(res, "Usage: store <result|success> score <target> <objective>");
            }
            let mode_val = if smode == "result" { EXEC_STORE_RESULT } else { EXEC_STORE_SUCCESS };
            let tgt_tok = args.tokens[idx + 3];
            let obj_tok = args.tokens[idx + 4];
            for &c in ctxs {
                let holder, ok_h = resolve_score_holder(pmgr, c, tgt_tok);
                if !ok_h { return fail_cmd(res, "Invalid store score target"); }
                c.store_mode = mode_val;
                c.store_tgt = holder;
                copy_u8_32(c.store_obj, obj_tok);
            }
            idx += 5;
            continue;
        }

        if sub == "if" || sub == "unless" {
            let negate = sub == "unless";
            if idx + 1 >= args.tokens.len { return fail_cmd(res, "Expected condition after if/unless"); }
            let cond = lower_copy32(args.tokens[idx + 1]);

            if cond == "block" {
                if idx + 5 >= args.tokens.len { return fail_cmd(res, "Usage: if|unless block <x> <y> <z> <block>"); }
                let bp, ok_bp = parse_block_predicate(args.tokens[idx + 5]);
                if !ok_bp { return fail_cmd(res, "Invalid block predicate in /execute if block"); }
                var next: ExecuteContext[..64] = [];
                for c in ctxs {
                    let bx, by, bz, ok_pos = parse_block_pos_ctx(args.tokens[idx + 2], args.tokens[idx + 3], args.tokens[idx + 4], c);
                    if !ok_pos { return fail_cmd(res, "Invalid coordinates in /execute if block"); }
                    let actual = world::get_block_dim(w, c.dim, bx, by, bz);
                    let matched = !bp.is_tag && actual == bp.block_id;
                    let pass = if negate { !matched } else { matched };
                    if pass {
                        next.push(c);
                    } else if c.store_mode != EXEC_STORE_NONE {
                        set_score(c.store_tgt, c.store_obj, 0);
                    }
                }
                ctxs = next;
                idx += 6;
                continue;
            }

            if cond == "blocks" {
                if idx + 11 >= args.tokens.len { return fail_cmd(res, "Usage: if|unless blocks <x1> <y1> <z1> <x2> <y2> <z2> <dx> <dy> <dz> <all|masked>"); }
                let mode = lower_copy32(args.tokens[idx + 11]);
                if mode != "all" && mode != "masked" { return fail_cmd(res, "Expected 'all' or 'masked' in /execute if blocks"); }
                let is_masked = mode == "masked";
                var next: ExecuteContext[..64] = [];
                for c in ctxs {
                    let x1, y1, z1, ok1 = parse_block_pos_ctx(args.tokens[idx + 2], args.tokens[idx + 3], args.tokens[idx + 4], c);
                    let x2, y2, z2, ok2 = parse_block_pos_ctx(args.tokens[idx + 5], args.tokens[idx + 6], args.tokens[idx + 7], c);
                    let dx, dy, dz, ok3 = parse_block_pos_ctx(args.tokens[idx + 8], args.tokens[idx + 9], args.tokens[idx + 10], c);
                    if !ok1 || !ok2 || !ok3 {
                        return fail_cmd(res, "Invalid coordinates in /execute if blocks");
                    }
                    let matched = eval_blocks_match(w, c.dim, x1, y1, z1, x2, y2, z2, dx, dy, dz, is_masked);
                    let pass = if negate { !matched } else { matched };
                    if pass {
                        next.push(c);
                    } else if c.store_mode != EXEC_STORE_NONE {
                        set_score(c.store_tgt, c.store_obj, 0);
                    }
                }
                ctxs = next;
                idx += 12;
                continue;
            }

            if cond == "entity" {
                if idx + 2 >= args.tokens.len { return fail_cmd(res, "Usage: if|unless entity <targets>"); }
                let tok = args.tokens[idx + 2];
                var next: ExecuteContext[..64] = [];
                for c in ctxs {
                    let tgts, ok = resolve_targets_at(pmgr, c.sender, tok, c.x, c.y, c.z);
                    if !ok { return fail_cmd(res, "Invalid entity selector in /execute if entity"); }
                    var found_any = tgts.indices.len > 0;
                    if !found_any && has_mobs {
                        let m_tgts, ok_m = resolve_mob_targets_at(mobs, pmgr, c.sender, tok, c.x, c.y, c.z);
                        if !ok_m { return fail_cmd(res, "Invalid entity selector in /execute if entity"); }
                        if m_tgts.indices.len > 0 { found_any = true; }
                    }
                    let pass = if negate { !found_any } else { found_any };
                    if pass {
                        next.push(c);
                    } else if c.store_mode != EXEC_STORE_NONE {
                        set_score(c.store_tgt, c.store_obj, 0);
                    }
                }
                ctxs = next;
                idx += 3;
                continue;
            }

            if cond == "dimension" {
                if idx + 2 >= args.tokens.len { return fail_cmd(res, "Usage: if|unless dimension <dimension>"); }
                let target_dim, ok_dim = parse_dimension_id(args.tokens[idx + 2]);
                if !ok_dim { return fail_cmd(res, "Unknown dimension in /execute if dimension"); }
                var next: ExecuteContext[..64] = [];
                for c in ctxs {
                    let matched = c.dim == target_dim;
                    let pass = if negate { !matched } else { matched };
                    if pass {
                        next.push(c);
                    } else if c.store_mode != EXEC_STORE_NONE {
                        set_score(c.store_tgt, c.store_obj, 0);
                    }
                }
                ctxs = next;
                idx += 3;
                continue;
            }

            if cond == "score" {
                if idx + 5 >= args.tokens.len { return fail_cmd(res, "Usage: if|unless score <target> <obj> (<|<=|=|>=|> <src> <srcObj> | matches <range>)"); }
                let t_tok = args.tokens[idx + 2];
                let t_obj = args.tokens[idx + 3];
                let op = lower_copy32(args.tokens[idx + 4]);
                if op == "matches" {
                    let hlo, lo, hhi, hi, ok_r = parse_i32_range(args.tokens[idx + 5]);
                    if !ok_r { return fail_cmd(res, "Invalid integer range in /execute if score ... matches"); }
                    var next: ExecuteContext[..64] = [];
                    for c in ctxs {
                        let holder, ok_h = resolve_score_holder(pmgr, c, t_tok);
                        var val: i32 = 0;
                        var ok_v = false;
                        if ok_h {
                            val, ok_v = get_score(holder, t_obj);
                        }
                        var matched = ok_v;
                        if matched && hlo && val < lo { matched = false; }
                        if matched && hhi && val > hi { matched = false; }
                        let pass = if negate { !matched } else { matched };
                        if pass {
                            next.push(c);
                        } else if c.store_mode != EXEC_STORE_NONE {
                            set_score(c.store_tgt, c.store_obj, 0);
                        }
                    }
                    ctxs = next;
                    idx += 6;
                    continue;
                }
                if idx + 6 >= args.tokens.len { return fail_cmd(res, "Expected <source> <sourceObj> in /execute if score"); }
                let s_tok = args.tokens[idx + 5];
                let s_obj = args.tokens[idx + 6];
                if op != "<" && op != "<=" && op != "=" && op != ">=" && op != ">" {
                    return fail_cmd(res, "Invalid score comparison operator");
                }
                var next: ExecuteContext[..64] = [];
                for c in ctxs {
                    let h1, ok_h1 = resolve_score_holder(pmgr, c, t_tok);
                    let h2, ok_h2 = resolve_score_holder(pmgr, c, s_tok);
                    var v1: i32 = 0;
                    var ok_v1 = false;
                    if ok_h1 { v1, ok_v1 = get_score(h1, t_obj); }
                    var v2: i32 = 0;
                    var ok_v2 = false;
                    if ok_h2 { v2, ok_v2 = get_score(h2, s_obj); }
                    var matched = false;
                    if ok_v1 && ok_v2 {
                        if op == "<" { matched = v1 < v2; }
                        else if op == "<=" { matched = v1 <= v2; }
                        else if op == "=" { matched = v1 == v2; }
                        else if op == ">=" { matched = v1 >= v2; }
                        else if op == ">" { matched = v1 > v2; }
                    }
                    let pass = if negate { !matched } else { matched };
                    if pass {
                        next.push(c);
                    } else if c.store_mode != EXEC_STORE_NONE {
                        set_score(c.store_tgt, c.store_obj, 0);
                    }
                }
                ctxs = next;
                idx += 7;
                continue;
            }

            return fail_cmd(res, "Unknown condition in /execute if|unless");
        }

        return fail_cmd(res, "Unknown /execute subcommand");
    }

    if !has_run {
        // Terminal condition check (e.g. /execute if block ... without run)
        if ctxs.len == 0 {
            res.ok = false;
            res.arg_i32 = 0;
            set_out(res, "Test failed");
            return true;
        }
        let passed_count = ctxs.len as i32;
        for c in ctxs {
            if c.store_mode == EXEC_STORE_RESULT {
                set_score(c.store_tgt, c.store_obj, passed_count);
            } else if c.store_mode == EXEC_STORE_SUCCESS {
                set_score(c.store_tgt, c.store_obj, 1);
            }
        }
        res.ok = true;
        res.action = CommandActionKind.ExecuteRun;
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
    for c in ctxs {
        let sub_args, ok_sub = build_run_args(args, idx, c);
        if !ok_sub || sub_args.tokens.len == 0 {
            if c.store_mode != EXEC_STORE_NONE {
                set_score(c.store_tgt, c.store_obj, 0);
            }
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
        if has_mobs && sub_cmd == "damage" {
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
                    sub_res.arg_i64 as! i32
                } else {
                    0
                };
            }
            set_score(c.store_tgt, c.store_obj, rval);
        } else if c.store_mode == EXEC_STORE_SUCCESS {
            set_score(c.store_tgt, c.store_obj, if sub_res.ok { 1 } else { 0 });
        }
        if sub_res.ok { any_ok = true; }
        last_res = sub_res;
    }

    res = last_res;
    if !any_ok { res.ok = false; }
    return true;
}

fn dispatch_execute(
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
    var empty_mobs = mob::Store {};
    return dispatch_execute_impl(cmd, args, nargs, sender, is_console, w, pmgr, false, empty_mobs, perms, res);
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

    var args = tokenize_args(line);
    if args.tokens.len == 0 { return res; }

    let cmd = canonical_command(args.tokens[0]);
    let nargs = args.tokens.len - 1;

    if dispatch_execute(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return res; }
    if dispatch_inner(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return res; }

    res.ok = false;
    var err_buf: u8[>..] = [];
    format(err_buf, "Unknown command: /", args.tokens[0], ". Try /help");
    set_out(res, err_buf);
    return res;
}

// Extended dispatcher that also resolves entity selectors against living mobs in mob::Store.
fn dispatch_with_mobs(
    sender:     const u8[:],
    is_console: bool,
    raw_line:   const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    mobs:       mob::Store&,
    perms:      permission::Engine&,
) -> CommandResult {
    var res = CommandResult {};
    var line = config::trim_ws(raw_line);
    if line.len == 0 { return res; }
    if line[0] == '/' { line = line[1..]; }

    var args = tokenize_args(line);
    if args.tokens.len == 0 { return res; }

    let cmd = canonical_command(args.tokens[0]);
    let nargs = args.tokens.len - 1;

    if dispatch_execute_impl(cmd, args, nargs, sender, is_console, w, pmgr, true, mobs, perms, res) {
        return res;
    }
    if dispatch_damage_with_mobs(cmd, args, nargs, sender, is_console, w, pmgr, mobs, perms, res) {
        return res;
    }
    return dispatch(sender, is_console, raw_line, w, pmgr, perms);
}
