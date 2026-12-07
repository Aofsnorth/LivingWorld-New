// Built-in server command dispatcher router (delegates to cmd_admin, cmd_world, cmd_player,
// cmd_damage, and Java 26.3 /execute engine with lightweight scoreboard support).
namespace command;

import std;
import math;
import core.config;
import gameplay.blocks;
import gameplay.item;
import gameplay.permission;
import plugin.types;
import plugin.coexistence;
import world.chunk;
import world.world;
import entity.player;
import entity.mob;
import command.parser.parser;
import command.selector.selector;
import command.state.registry;
import command.handlers.admin;
import command.handlers.world;
import command.handlers.world_border;
import command.handlers.player;
import command.handlers.player_inv;
import command.handlers.player_meta;
import command.handlers.damage;
import command.handlers.parity_player;
import command.handlers.parity_world;
import command.handlers.parity_ops;
import command.ext_commands;

// =============================================================================
// Command-Layer Scoreboard Helpers (backed directly by g_pl9_store.scores SSoT)
// =============================================================================

fn reset_scores() {
    g_pl9_store.scores.clear();
    bump_score_rev();
}

fn set_score(holder: const u8[:], objective: const u8[:], value: i32) {
    if holder.len == 0 || objective.len == 0 { return; }
    var norm_h: u8[..32] = "";
    var norm_o: u8[..32] = "";
    copy_u8_32(norm_h, holder);
    copy_u8_32(norm_o, objective);
    var updated = false;
    for &ps in g_pl9_store.scores {
        if eq_ci(ps.holder, norm_h) && eq_ci(ps.objective, norm_o) {
            ps.value = value;
            updated = true;
            break;
        }
    }
    if !updated {
        var prec = ScoreValue {};
        prec.holder = norm_h;
        prec.objective = norm_o;
        prec.value = value;
        g_pl9_store.scores.push(prec);
    }
    bump_score_rev();
}

fn get_score(holder: const u8[:], objective: const u8[:]) -> i32, bool {
    if holder.len == 0 || objective.len == 0 { return 0, false; }
    var norm_h: u8[..32] = "";
    var norm_o: u8[..32] = "";
    copy_u8_32(norm_h, holder);
    copy_u8_32(norm_o, objective);
    for ps in g_pl9_store.scores {
        if eq_ci(ps.holder, norm_h) && eq_ci(ps.objective, norm_o) {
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

const EXEC_STORE_NONE:        u8  = 0;
const EXEC_STORE_RESULT:      u8  = 1;
const EXEC_STORE_SUCCESS:     u8  = 2;
const MAX_EXEC_BLOCKS_BUDGET: i64 = MAX_FILL_VOLUME;

struct ExecuteContext {
    sender:           u8[..32] = "",
    is_console:       bool     = false,
    x:                f64      = 0.0,
    y:                f64      = 64.0,
    z:                f64      = 0.0,
    yaw:              f32      = 0.0,
    pitch:            f32      = 0.0,
    dim:              i32      = world::DIM_OVERWORLD,
    anchor_eyes:      bool     = false,
    store_mode:       u8       = EXEC_STORE_NONE,
    store_is_bossbar: bool     = false,
    store_boss_max:   bool     = false,
    store_boss_id:    u8[..64] = "",
    store_tgt:        u8[..32] = "",
    store_obj:        u8[..32] = "",
    blocks_scanned:   i64      = 0,
}

fn apply_execute_store(ctx: ExecuteContext&, val: i32) {
    if ctx.store_mode == EXEC_STORE_NONE { return; }
    if ctx.store_is_bossbar {
        let bidx = pl9_find_bossbar(ctx.store_boss_id);
        if bidx >= 0 {
            if ctx.store_boss_max {
                let m = if val < 1 { 1 } else { val };
                g_pl9_store.bossbars[bidx].max_val = m;
            } else {
                let v = if val < 0 { 0 } else { val };
                g_pl9_store.bossbars[bidx].value = v;
            }
            g_pl9_store.boss_rev++;
        }
        return;
    }
    set_score(ctx.store_tgt, ctx.store_obj, val);
}

fn is_execute_subcommand_kw(tok: const u8[:]) -> bool {
    let lc = lower_copy32(tok);
    return lc == "run"
        || lc == "as"
        || lc == "at"
        || lc == "positioned"
        || lc == "rotated"
        || lc == "facing"
        || lc == "align"
        || lc == "anchored"
        || lc == "in"
        || lc == "if"
        || lc == "unless"
        || lc == "store"
        || lc == "on"
        || lc == "summon";
}

fn eval_heightmap_y(w: world::World&, dim: i32, bx: i32, bz: i32, hm: const u8[:]) -> i32, bool {
    let h = lower_copy32(hm);
    let is_ws = h == "world_surface";
    let is_mb = h == "motion_blocking";
    let is_mbnl = h == "motion_blocking_no_leaves";
    let is_of = h == "ocean_floor";
    if !is_ws && !is_mb && !is_mbnl && !is_of { return 0, false; }
    let top_y: i32 = if dim == world::DIM_OVERWORLD { 319 } else if dim == world::DIM_NETHER { 127 } else { 255 };
    let min_y: i32 = if dim == world::DIM_OVERWORLD { -64 } else { 0 };
    var y = top_y;
    while y >= min_y {
        let b = world::get_block_dim(w, dim, bx, y, bz);
        let hit = if is_ws {
            !blocks::is_air(b)
        } else if is_mb {
            blocks::is_solid(b) || blocks::is_fluid(b)
        } else if is_mbnl {
            (blocks::is_solid(b) || blocks::is_fluid(b)) && !blocks::is_leaves(b)
        } else {
            blocks::is_solid(b) && !blocks::is_fluid(b)
        };
        if hit { return y + 1, true; }
        y--;
    }
    return min_y, true;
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
        if !ok || !is_finite(d) { return 0.0, false; }
        let res = base + d;
        if !is_finite(res) { return 0.0, false; }
        return res as f32, true;
    }
    let v, ok = parse_f64(tok);
    if !ok || !is_finite(v) { return 0.0, false; }
    return v as f32, true;
}

fn compute_facing_rot(ox: f64, oy: f64, oz: f64, tx: f64, ty: f64, tz: f64) -> f32, f32 {
    if !is_finite(ox) || !is_finite(oy) || !is_finite(oz)
        || !is_finite(tx) || !is_finite(ty) || !is_finite(tz) {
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

fn resolve_score_holder(pmgr: player::Manager&, ctx: ExecuteContext&, tok: const u8[:]) -> u8[..32], bool {
    var out: u8[..32] = "";
    if tok.len == 0 { return out, false; }
    if tok[0] == '@' {
        let tgts, ok = resolve_targets_at_dim(pmgr, ctx.sender, tok, ctx.x, ctx.y, ctx.z, ctx.dim);
        if !ok || tgts.indices.len != 1 { return out, false; }
        copy_u8_32(out, pmgr.players[tgts.indices[0]].username);
        return out, true;
    }
    copy_u8_32(out, tok);
    return out, true;
}

fn eval_blocks_match_budgeted(
    w:          world::World&,
    dim:        i32,
    x1:         i32,
    y1:         i32,
    z1:         i32,
    x2:         i32,
    y2:         i32,
    z2:         i32,
    dx:         i32,
    dy:         i32,
    dz:         i32,
    masked:     bool,
    budget_rem: i64,
) -> bool, i64, bool {
    if budget_rem <= 0 { return false, 0, false; }
    let min_x: i64 = if x1 < x2 { x1 } else { x2 };
    let max_x: i64 = if x1 > x2 { x1 } else { x2 };
    let min_y: i64 = if y1 < y2 { y1 } else { y2 };
    let max_y: i64 = if y1 > y2 { y1 } else { y2 };
    let min_z: i64 = if z1 < z2 { z1 } else { z2 };
    let max_z: i64 = if z1 > z2 { z1 } else { z2 };
    let span_x = max_x - min_x + 1;
    let span_y = max_y - min_y + 1;
    let span_z = max_z - min_z + 1;
    if span_x <= 0 || span_y <= 0 || span_z <= 0 { return false, 0, false; }
    let limit = if budget_rem < MAX_FILL_VOLUME { budget_rem } else { MAX_FILL_VOLUME };
    if span_x > limit || span_y > limit || span_z > limit {
        return false, 0, false;
    }
    let area_xy = span_x * span_y;
    if area_xy > limit || area_xy * span_z > limit {
        return false, 0, false;
    }
    let vol = area_xy * span_z;
    let dx64: i64 = dx;
    let dy64: i64 = dy;
    let dz64: i64 = dz;
    if dx64 + span_x - 1 > 2147483647 || dy64 + span_y - 1 > 2147483647 || dz64 + span_z - 1 > 2147483647 {
        return false, 0, false;
    }

    for ox in span_x {
        let sx = (min_x + ox) as i32;
        let tx = (dx64 + ox) as i32;
        for oy in span_y {
            let sy = (min_y + oy) as i32;
            let ty = (dy64 + oy) as i32;
            for oz in span_z {
                let sz = (min_z + oz) as i32;
                let tz = (dz64 + oz) as i32;
                let sb = world::get_block_dim(w, dim, sx, sy, sz);
                if !(masked && sb == blocks::AIR) {
                    let db = world::get_block_dim(w, dim, tx, ty, tz);
                    if sb != db { return false, vol, true; }
                }
            }
        }
    }
    return true, vol, true;
}

fn eval_blocks_match_checked(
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
) -> bool, bool {
    let matched, _, ok = eval_blocks_match_budgeted(w, dim, x1, y1, z1, x2, y2, z2, dx, dy, dz, masked, MAX_FILL_VOLUME);
    return matched, ok;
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
    let matched, ok = eval_blocks_match_checked(w, dim, x1, y1, z1, x2, y2, z2, dx, dy, dz, masked);
    return ok && matched;
}

var g_cmd_coexistence = plugin::CoexistenceArbiter {};

fn sync_command_coexistence(arb: plugin::CoexistenceArbiter&) {
    g_cmd_coexistence = arb;
}

fn clear_command_coexistence() {
    g_cmd_coexistence = plugin::CoexistenceArbiter {};
}

fn dispatch_coexistence_route(
    cmd:        const u8[:],
    args:       ArgList&,
    sender:     const u8[:],
    is_console: bool,
    perms:      permission::Engine&,
    res:        CommandResult&,
) -> bool {
    if g_cmd_coexistence.route_count == 0 { return false; }
    var owner_idx: u16 = 0;
    var provider:  u8  = plugin::PROVIDER_NATIVE;
    var matched = false;
    var matched_cmd: u8[..96] = "";
    if args.tokens.len > 0 && args.tokens[0].len > 0 {
        if plugin::resolve_cmd_route(g_cmd_coexistence, args.tokens[0], owner_idx, provider) {
            matched = true;
            let n = if args.tokens[0].len < 96 { args.tokens[0].len } else { 96 };
            for i in n { matched_cmd.push(args.tokens[0][i]); }
        }
    }
    if !matched && cmd.len > 0 {
        if plugin::resolve_cmd_route(g_cmd_coexistence, cmd, owner_idx, provider) {
            matched = true;
            let n = if cmd.len < 96 { cmd.len } else { 96 };
            for i in n { matched_cmd.push(cmd[i]); }
        }
    }
    if !matched { return false; }

    // Enforce permission checks before routing execution: built-in shadowed commands
    // inherit their registry OP level/perm node; unspecified plugin routes default-deny
    // non-OP callers unless explicitly granted via RBAC.
    var start: i64 = 0;
    while start < matched_cmd.len && matched_cmd[start] == '/' {
        start++;
    }
    var colon_idx: i64      = -1;
    var full_cmd:  u8[..96] = "";
    for i in start..matched_cmd.len {
        let c = matched_cmd[i];
        let lc: u8 = if c >= 'A' && c <= 'Z' { c + 32 } else { c };
        if lc == ':' && colon_idx < 0 {
            colon_idx = i;
        }
        full_cmd.push(lc);
    }
    var base_cmd: u8[..96] = "";
    let base_start = if colon_idx >= 0 { colon_idx + 1 } else { start };
    for i in base_start..matched_cmd.len {
        let c = matched_cmd[i];
        let lc: u8 = if c >= 'A' && c <= 'Z' { c + 32 } else { c };
        base_cmd.push(lc);
    }

    var sp = CommandSpec {};
    var has_spec = false;
    if base_cmd.len > 0 {
        let s0, ok0 = find_spec(base_cmd);
        if ok0 {
            sp = s0;
            has_spec = true;
        }
    }
    if !has_spec && cmd.len > 0 {
        let s1, ok1 = find_spec(cmd);
        if ok1 {
            sp = s1;
            has_spec = true;
        }
    }
    if has_spec {
        if !check_perm_level(sender, is_console, perms, sp.perm_node, sp.op_level, sp.default_allowed) {
            res = deny(res, sp.perm_node);
            return true;
        }
    } else {
        let allowed_base = base_cmd.len > 0
            && check_perm_level(sender, is_console, perms, base_cmd, permission::OP_LEVEL_GAMEMASTER, false);
        let allowed_full = !allowed_base
            && colon_idx >= 0
            && full_cmd.len > 0
            && check_perm_level(sender, is_console, perms, full_cmd, permission::OP_LEVEL_GAMEMASTER, false);
        if !allowed_base && !allowed_full {
            if full_cmd.len > 0 {
                res = deny(res, full_cmd);
            } else {
                res = deny(res, cmd);
            }
            return true;
        }
    }

    res.ok = true;
    res.arg_i32 = owner_idx;
    res.arg_i64 = provider;
    res.extra_text.clear();
    let en = if matched_cmd.len < 160 { matched_cmd.len } else { 160 };
    for i in en { res.extra_text.push(matched_cmd[i]); }
    var out_buf: u8[>..] = [];
    format(out_buf, "[ext:", plugin::provider_name(provider), "#", owner_idx, "] routed /", matched_cmd);
    set_out(res, out_buf);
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
    if dispatch_coexistence_route(cmd, args, sender, is_console, perms, res) { return true; }
    if dispatch_admin(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_world(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_player(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_damage(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_parity_player(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_parity_world(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_parity_ops(cmd, args, nargs, sender, is_console, w, pmgr, perms, res) { return true; }
    if dispatch_extensions(cmd, args, nargs, sender, is_console, perms, res) { return true; }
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
    var cmd_idx = run_idx;
    while cmd_idx + 2 < args.tokens.len
        && canonical_command(args.tokens[cmd_idx]) == "return"
        && lower_copy32(args.tokens[cmd_idx + 1]) == "run" {
        cmd_idx += 2;
    }
    let sub_cmd = canonical_command(args.tokens[cmd_idx]);
    let rewrite_local_vec3 = sub_cmd == "setblock"
        || sub_cmd == "fill"
        || sub_cmd == "clone"
        || sub_cmd == "fillbiome"
        || sub_cmd == "place"
        || sub_cmd == "spawnpoint"
        || sub_cmd == "setworldspawn"
        || sub_cmd == "tp"
        || sub_cmd == "summon"
        || sub_cmd == "particle"
        || sub_cmd == "playsound"
        || sub_cmd == "rotate"
        || sub_cmd == "damage"
        || sub_cmd == "data"
        || sub_cmd == "loot";
    let int_coords = sub_cmd == "setblock" || sub_cmd == "fill" || sub_cmd == "clone"
        || sub_cmd == "fillbiome" || sub_cmd == "place"
        || sub_cmd == "spawnpoint" || sub_cmd == "setworldspawn";
    let base_y = ctx.y + (if ctx.anchor_eyes { 1.62 } else { 0.0 });

    var i = run_idx;
    while i < args.tokens.len {
        let tok = args.tokens[i];
        if rewrite_local_vec3 && i > cmd_idx && tok.len > 0 && tok[0] == '^' {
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

fn slot_matches_item(st: item::ItemStack, match_any: bool, want_air: bool, want_id: u16) -> bool {
    if match_any { return st.item_id != item::ITEM_AIR && st.count > 0; }
    if want_air { return st.item_id == item::ITEM_AIR || st.count == 0; }
    return st.item_id == want_id && st.count > 0;
}

fn eval_player_slots_cond(p: player::Player&, slot_tok: const u8[:], item_tok: const u8[:]) -> bool, bool {
    let match_any = item_tok == "*";
    var want_air = false;
    var want_id: u16 = item::ITEM_AIR;
    if !match_any {
        let item_lc = lower_copy96(strip_item_components(item_tok));
        let stripped = strip_minecraft_prefix(item_lc);
        if stripped == "air" {
            want_air = true;
        } else {
            want_id = item::id_by_name(item_lc);
            if want_id == item::ITEM_AIR { return false, false; }
        }
    }
    let sp = lower_copy32(slot_tok);
    if sp == "hotbar.*" {
        for i in 9 { if slot_matches_item(p.inventory[i], match_any, want_air, want_id) { return true, true; } }
        return false, true;
    }
    if sp == "inventory.*" {
        for i in 27 { if slot_matches_item(p.inventory[9 + i], match_any, want_air, want_id) { return true, true; } }
        return false, true;
    }
    if sp == "armor.*" {
        if slot_matches_item(p.inventory[player::SLOT_BOOTS], match_any, want_air, want_id) { return true, true; }
        if slot_matches_item(p.inventory[player::SLOT_LEGGINGS], match_any, want_air, want_id) { return true, true; }
        if slot_matches_item(p.inventory[player::SLOT_CHESTPLATE], match_any, want_air, want_id) { return true, true; }
        if slot_matches_item(p.inventory[player::SLOT_HELMET], match_any, want_air, want_id) { return true, true; }
        return false, true;
    }
    if sp == "weapon.*" {
        let sel: i64 = p.selected_slot;
        if sel >= 0 && sel < 9 && sel < p.inventory.len
            && slot_matches_item(p.inventory[sel], match_any, want_air, want_id) {
            return true, true;
        }
        if player::SLOT_OFFHAND >= 0 && player::SLOT_OFFHAND < p.inventory.len
            && slot_matches_item(p.inventory[player::SLOT_OFFHAND], match_any, want_air, want_id) {
            return true, true;
        }
        return false, true;
    }
    if sp == "container.*" || sp == "*" {
        for i in player::INVENTORY_SIZE { if slot_matches_item(p.inventory[i], match_any, want_air, want_id) { return true, true; } }
        return false, true;
    }
    let sidx, ok_s = resolve_item_slot_name(slot_tok);
    if !ok_s { return false, false; }
    let real_idx: i64 = if sidx < 0 { p.selected_slot } else { sidx };
    if sidx < 0 && (real_idx < 0 || real_idx >= 9 || real_idx >= p.inventory.len) {
        return false, true;
    }
    if real_idx < 0 || real_idx >= p.inventory.len { return false, true; }
    return slot_matches_item(p.inventory[real_idx], match_any, want_air, want_id), true;
}

fn exec_is_known_block_tag(tag_path: const u8[:]) -> bool {
    return tag_path == "logs"
        || tag_path == "logs_that_burn"
        || tag_path == "overworld_natural_logs"
        || tag_path == "oak_logs"
        || tag_path == "spruce_logs"
        || tag_path == "birch_logs"
        || tag_path == "jungle_logs"
        || tag_path == "acacia_logs"
        || tag_path == "dark_oak_logs"
        || tag_path == "mangrove_logs"
        || tag_path == "cherry_logs"
        || tag_path == "pale_oak_logs"
        || tag_path == "poplar_logs"
        || tag_path == "crimson_stems"
        || tag_path == "warped_stems"
        || tag_path == "bamboo_blocks"
        || tag_path == "planks"
        || tag_path == "leaves"
        || tag_path == "saplings"
        || tag_path == "wool"
        || tag_path == "wool_carpets"
        || tag_path == "terracotta"
        || tag_path == "stained_glass"
        || tag_path == "stained_glass_panes"
        || tag_path == "concrete"
        || tag_path == "concrete_powder"
        || tag_path == "beds"
        || tag_path == "banners"
        || tag_path == "candles"
        || tag_path == "shulker_boxes"
        || tag_path == "slabs"
        || tag_path == "wooden_slabs"
        || tag_path == "stairs"
        || tag_path == "wooden_stairs"
        || tag_path == "fences"
        || tag_path == "wooden_fences"
        || tag_path == "fence_gates"
        || tag_path == "doors"
        || tag_path == "wooden_doors"
        || tag_path == "trapdoors"
        || tag_path == "wooden_trapdoors"
        || tag_path == "buttons"
        || tag_path == "wooden_buttons"
        || tag_path == "stone_buttons"
        || tag_path == "pressure_plates"
        || tag_path == "wooden_pressure_plates"
        || tag_path == "stone_pressure_plates"
        || tag_path == "walls"
        || tag_path == "signs"
        || tag_path == "standing_signs"
        || tag_path == "wall_signs"
        || tag_path == "hanging_signs"
        || tag_path == "rails"
        || tag_path == "crops"
        || tag_path == "flowers"
        || tag_path == "small_flowers"
        || tag_path == "tall_flowers"
        || tag_path == "dirt"
        || tag_path == "sand"
        || tag_path == "base_stone_overworld"
        || tag_path == "base_stone_nether"
        || tag_path == "stone_bricks"
        || tag_path == "ice"
        || tag_path == "snow"
        || tag_path == "fire"
        || tag_path == "campfires"
        || tag_path == "air"
        || tag_path == "climbable"
        || tag_path == "replaceable"
        || tag_path == "ores"
        || tag_path == "coal_ores"
        || tag_path == "iron_ores"
        || tag_path == "copper_ores"
        || tag_path == "gold_ores"
        || tag_path == "redstone_ores"
        || tag_path == "emerald_ores"
        || tag_path == "lapis_ores"
        || tag_path == "diamond_ores"
        || tag_path == "anvil"
        || tag_path == "mineable/pickaxe"
        || tag_path == "mineable/axe"
        || tag_path == "mineable/shovel"
        || tag_path == "mineable/hoe"
        || tag_path == "needs_stone_tool"
        || tag_path == "needs_iron_tool"
        || tag_path == "needs_diamond_tool";
}

fn exec_is_wood_prefix(path: const u8[:]) -> bool {
    return blocks::str_starts_with(path, "oak_")
        || blocks::str_starts_with(path, "spruce_")
        || blocks::str_starts_with(path, "birch_")
        || blocks::str_starts_with(path, "jungle_")
        || blocks::str_starts_with(path, "acacia_")
        || blocks::str_starts_with(path, "dark_oak_")
        || blocks::str_starts_with(path, "mangrove_")
        || blocks::str_starts_with(path, "cherry_")
        || blocks::str_starts_with(path, "pale_oak_")
        || blocks::str_starts_with(path, "poplar_")
        || blocks::str_starts_with(path, "bamboo_")
        || blocks::str_starts_with(path, "crimson_")
        || blocks::str_starts_with(path, "warped_");
}

fn exec_is_log_family(path: const u8[:], wood: const u8[:]) -> bool {
    var buf1: u8[>..] = [];
    format(buf1, wood, "_log");
    if path == buf1 { return true; }
    buf1.clear();
    format(buf1, "stripped_", wood, "_log");
    if path == buf1 { return true; }
    buf1.clear();
    format(buf1, wood, "_wood");
    if path == buf1 { return true; }
    buf1.clear();
    format(buf1, "stripped_", wood, "_wood");
    return path == buf1;
}

fn exec_is_small_flower(path: const u8[:]) -> bool {
    return path == "dandelion" || path == "poppy" || path == "blue_orchid" || path == "allium"
        || path == "azure_bluet" || path == "red_tulip" || path == "orange_tulip" || path == "white_tulip"
        || path == "pink_tulip" || path == "oxeye_daisy" || path == "cornflower" || path == "lily_of_the_valley"
        || path == "wither_rose" || path == "torchflower" || path == "closed_eyeblossom" || path == "open_eyeblossom";
}

fn exec_is_tall_flower(path: const u8[:]) -> bool {
    return path == "sunflower" || path == "lilac" || path == "peony" || path == "rose_bush" || path == "pitcher_plant";
}

fn exec_block_matches_tag(actual: u16, tag_path: const u8[:]) -> bool {
    if tag_path == "air" { return blocks::is_air(actual); }
    if tag_path == "leaves" { return blocks::is_leaves(actual); }
    if tag_path == "climbable" { return blocks::is_climbable(actual); }
    if tag_path == "replaceable" { return blocks::is_replaceable(actual); }
    if tag_path == "mineable/pickaxe" {
        return match blocks::preferred_tool(actual) { Pickaxe => true, _ => false };
    }
    if tag_path == "mineable/axe" {
        return match blocks::preferred_tool(actual) { Axe => true, _ => false };
    }
    if tag_path == "mineable/shovel" {
        return match blocks::preferred_tool(actual) { Shovel => true, _ => false };
    }
    if tag_path == "needs_stone_tool" { return blocks::min_tool_tier(actual) == 2; }
    if tag_path == "needs_iron_tool" { return blocks::min_tool_tier(actual) == 3; }
    if tag_path == "needs_diamond_tool" { return blocks::min_tool_tier(actual) == 4; }

    var bname: u8[>..] = [];
    blocks::append_name(actual, bname);
    let path = strip_minecraft_prefix(bname);

    if tag_path == "mineable/hoe" {
        return blocks::is_leaves(actual)
            || path == "sculk"
            || path == "sculk_catalyst"
            || path == "sculk_sensor"
            || path == "calibrated_sculk_sensor"
            || path == "sculk_shrieker"
            || path == "sculk_vein"
            || path == "sponge"
            || path == "wet_sponge"
            || path == "hay_block"
            || path == "moss_block"
            || path == "pale_moss_block"
            || path == "shroomlight"
            || path == "nether_wart_block"
            || path == "warped_wart_block"
            || path == "target"
            || path == "dried_kelp_block";
    }

    if tag_path == "logs" {
        return blocks::str_ends_with(path, "_log")
            || blocks::str_ends_with(path, "_wood")
            || blocks::str_ends_with(path, "_stem")
            || blocks::str_ends_with(path, "_hyphae");
    }
    if tag_path == "logs_that_burn" {
        return (blocks::str_ends_with(path, "_log") || blocks::str_ends_with(path, "_wood"))
            && !blocks::str_starts_with(path, "crimson_")
            && !blocks::str_starts_with(path, "warped_")
            && !blocks::str_starts_with(path, "stripped_crimson_")
            && !blocks::str_starts_with(path, "stripped_warped_");
    }
    if tag_path == "overworld_natural_logs" {
        return blocks::str_ends_with(path, "_log") && !blocks::str_starts_with(path, "stripped_");
    }
    if tag_path == "oak_logs" { return exec_is_log_family(path, "oak"); }
    if tag_path == "spruce_logs" { return exec_is_log_family(path, "spruce"); }
    if tag_path == "birch_logs" { return exec_is_log_family(path, "birch"); }
    if tag_path == "jungle_logs" { return exec_is_log_family(path, "jungle"); }
    if tag_path == "acacia_logs" { return exec_is_log_family(path, "acacia"); }
    if tag_path == "dark_oak_logs" { return exec_is_log_family(path, "dark_oak"); }
    if tag_path == "mangrove_logs" { return exec_is_log_family(path, "mangrove"); }
    if tag_path == "cherry_logs" { return exec_is_log_family(path, "cherry"); }
    if tag_path == "pale_oak_logs" { return exec_is_log_family(path, "pale_oak"); }
    if tag_path == "poplar_logs" { return exec_is_log_family(path, "poplar"); }
    if tag_path == "crimson_stems" {
        return path == "crimson_stem" || path == "stripped_crimson_stem"
            || path == "crimson_hyphae" || path == "stripped_crimson_hyphae";
    }
    if tag_path == "warped_stems" {
        return path == "warped_stem" || path == "stripped_warped_stem"
            || path == "warped_hyphae" || path == "stripped_warped_hyphae";
    }
    if tag_path == "bamboo_blocks" { return path == "bamboo_block" || path == "stripped_bamboo_block"; }
    if tag_path == "planks" { return blocks::str_ends_with(path, "_planks"); }
    if tag_path == "saplings" {
        return blocks::str_ends_with(path, "_sapling")
            || path == "mangrove_propagule"
            || path == "azalea"
            || path == "flowering_azalea";
    }
    if tag_path == "wool" { return blocks::str_ends_with(path, "_wool"); }
    if tag_path == "wool_carpets" { return blocks::str_ends_with(path, "_carpet"); }
    if tag_path == "terracotta" {
        return path == "terracotta"
            || (blocks::str_ends_with(path, "_terracotta") && !blocks::str_ends_with(path, "_glazed_terracotta"));
    }
    if tag_path == "stained_glass" { return blocks::str_ends_with(path, "_stained_glass"); }
    if tag_path == "stained_glass_panes" { return blocks::str_ends_with(path, "_stained_glass_pane"); }
    if tag_path == "concrete" { return blocks::str_ends_with(path, "_concrete"); }
    if tag_path == "concrete_powder" { return blocks::str_ends_with(path, "_concrete_powder"); }
    if tag_path == "beds" { return blocks::str_ends_with(path, "_bed"); }
    if tag_path == "banners" { return blocks::str_ends_with(path, "_banner"); }
    if tag_path == "candles" { return path == "candle" || blocks::str_ends_with(path, "_candle"); }
    if tag_path == "shulker_boxes" { return path == "shulker_box" || blocks::str_ends_with(path, "_shulker_box"); }
    if tag_path == "slabs" { return blocks::str_ends_with(path, "_slab"); }
    if tag_path == "wooden_slabs" { return blocks::str_ends_with(path, "_slab") && exec_is_wood_prefix(path); }
    if tag_path == "stairs" { return blocks::str_ends_with(path, "_stairs"); }
    if tag_path == "wooden_stairs" { return blocks::str_ends_with(path, "_stairs") && exec_is_wood_prefix(path); }
    if tag_path == "fences" { return blocks::str_ends_with(path, "_fence"); }
    if tag_path == "wooden_fences" { return blocks::str_ends_with(path, "_fence") && exec_is_wood_prefix(path); }
    if tag_path == "fence_gates" { return blocks::str_ends_with(path, "_fence_gate"); }
    if tag_path == "doors" { return blocks::str_ends_with(path, "_door"); }
    if tag_path == "wooden_doors" { return blocks::str_ends_with(path, "_door") && exec_is_wood_prefix(path); }
    if tag_path == "trapdoors" { return blocks::str_ends_with(path, "_trapdoor"); }
    if tag_path == "wooden_trapdoors" { return blocks::str_ends_with(path, "_trapdoor") && exec_is_wood_prefix(path); }
    if tag_path == "buttons" { return blocks::str_ends_with(path, "_button"); }
    if tag_path == "wooden_buttons" { return blocks::str_ends_with(path, "_button") && exec_is_wood_prefix(path); }
    if tag_path == "stone_buttons" { return path == "stone_button" || path == "polished_blackstone_button"; }
    if tag_path == "pressure_plates" { return blocks::str_ends_with(path, "_pressure_plate"); }
    if tag_path == "wooden_pressure_plates" { return blocks::str_ends_with(path, "_pressure_plate") && exec_is_wood_prefix(path); }
    if tag_path == "stone_pressure_plates" { return path == "stone_pressure_plate" || path == "polished_blackstone_pressure_plate"; }
    if tag_path == "walls" { return blocks::str_ends_with(path, "_wall"); }
    if tag_path == "signs" { return blocks::str_ends_with(path, "_sign"); }
    if tag_path == "standing_signs" { return blocks::str_ends_with(path, "_sign") && !blocks::str_ends_with(path, "_wall_sign") && !blocks::str_ends_with(path, "_hanging_sign"); }
    if tag_path == "wall_signs" { return blocks::str_ends_with(path, "_wall_sign") && !blocks::str_ends_with(path, "_wall_hanging_sign"); }
    if tag_path == "hanging_signs" { return blocks::str_ends_with(path, "_hanging_sign"); }
    if tag_path == "rails" { return path == "rail" || path == "powered_rail" || path == "detector_rail" || path == "activator_rail"; }
    if tag_path == "crops" {
        return path == "wheat" || path == "carrots" || path == "potatoes" || path == "beetroots"
            || path == "melon_stem" || path == "pumpkin_stem" || path == "torchflower_crop" || path == "pitcher_crop";
    }
    if tag_path == "small_flowers" { return exec_is_small_flower(path); }
    if tag_path == "tall_flowers" { return exec_is_tall_flower(path); }
    if tag_path == "flowers" {
        return exec_is_small_flower(path) || exec_is_tall_flower(path)
            || path == "flowering_azalea_leaves" || path == "flowering_azalea" || path == "cherry_leaves"
            || path == "pink_petals" || path == "wildflowers" || path == "chorus_flower" || path == "spore_blossom" || path == "cactus_flower";
    }
    if tag_path == "dirt" {
        return path == "dirt" || path == "grass_block" || path == "podzol" || path == "coarse_dirt"
            || path == "mycelium" || path == "rooted_dirt" || path == "moss_block" || path == "pale_moss_block"
            || path == "mud" || path == "muddy_mangrove_roots";
    }
    if tag_path == "sand" { return path == "sand" || path == "red_sand" || path == "suspicious_sand"; }
    if tag_path == "base_stone_overworld" {
        return path == "stone" || path == "granite" || path == "diorite" || path == "andesite" || path == "tuff" || path == "deepslate";
    }
    if tag_path == "base_stone_nether" { return path == "netherrack" || path == "basalt" || path == "blackstone"; }
    if tag_path == "stone_bricks" {
        return path == "stone_bricks" || path == "mossy_stone_bricks" || path == "cracked_stone_bricks" || path == "chiseled_stone_bricks";
    }
    if tag_path == "ice" { return path == "ice" || path == "packed_ice" || path == "blue_ice" || path == "frosted_ice"; }
    if tag_path == "snow" { return path == "snow" || path == "snow_block" || path == "powder_snow"; }
    if tag_path == "fire" { return path == "fire" || path == "soul_fire"; }
    if tag_path == "campfires" { return path == "campfire" || path == "soul_campfire"; }
    if tag_path == "ores" { return blocks::str_ends_with(path, "_ore") || path == "ancient_debris"; }
    if tag_path == "coal_ores" { return path == "coal_ore" || path == "deepslate_coal_ore"; }
    if tag_path == "iron_ores" { return path == "iron_ore" || path == "deepslate_iron_ore"; }
    if tag_path == "copper_ores" { return path == "copper_ore" || path == "deepslate_copper_ore"; }
    if tag_path == "gold_ores" { return path == "gold_ore" || path == "deepslate_gold_ore" || path == "nether_gold_ore"; }
    if tag_path == "redstone_ores" { return path == "redstone_ore" || path == "deepslate_redstone_ore"; }
    if tag_path == "emerald_ores" { return path == "emerald_ore" || path == "deepslate_emerald_ore"; }
    if tag_path == "lapis_ores" { return path == "lapis_ore" || path == "deepslate_lapis_ore"; }
    if tag_path == "diamond_ores" { return path == "diamond_ore" || path == "deepslate_diamond_ore"; }
    if tag_path == "anvil" { return path == "anvil" || path == "chipped_anvil" || path == "damaged_anvil"; }
    return false;
}

fn exec_find_block_pred_sections(tok: const u8[:]) -> i64, i64, i64 {
    var pos: i64 = if tok.len > 0 && tok[0] == '#' { 1 } else { 0 };
    while pos < tok.len && tok[pos] != '[' && tok[pos] != '{' { pos++; }
    var props_start: i64 = -1;
    var props_end:   i64 = -1;
    if pos < tok.len && tok[pos] == '[' {
        props_start = pos + 1;
        pos++;
        while pos < tok.len && tok[pos] != ']' { pos++; }
        if pos < tok.len && tok[pos] == ']' {
            props_end = pos;
            pos++;
        }
    }
    var nbt_start: i64 = -1;
    if pos < tok.len && tok[pos] == '{' {
        nbt_start = pos;
    }
    return props_start, props_end, nbt_start;
}

fn exec_block_state_matches_props(actual: u16, props_raw: const u8[:]) -> bool {
    var req_lc: u8[>..] = [];
    for i in props_raw.len {
        let c = props_raw[i];
        if c == ' ' || c == '\t' { continue; }
        req_lc.push(if c >= 'A' && c <= 'Z' { c + 32 } else { c });
    }
    if req_lc.len == 0 { return true; }

    var actual_st: u8[>..] = [];
    blocks::append_canonical_state(actual, actual_st);
    var clb: i64 = -1;
    for i in actual_st.len {
        if actual_st[i] == '[' {
            clb = i;
            break;
        }
    }
    if clb < 0 || actual_st[actual_st.len - 1] != ']' { return false; }
    let actual_props = actual_st[clb + 1..actual_st.len - 1];

    var p: i64 = 0;
    while p < req_lc.len {
        var comma = p;
        while comma < req_lc.len && req_lc[comma] != ',' { comma++; }
        var eq = p;
        while eq < comma && req_lc[eq] != '=' { eq++; }
        if eq <= p || eq + 1 >= comma { return false; }
        let rkey = req_lc[p..eq];
        let rval = req_lc[eq + 1..comma];

        var found = false;
        var cp: i64 = 0;
        while cp < actual_props.len {
            var ccomma = cp;
            while ccomma < actual_props.len && actual_props[ccomma] != ',' { ccomma++; }
            var ceq = cp;
            while ceq < ccomma && actual_props[ceq] != '=' { ceq++; }
            if ceq > cp && ceq + 1 < ccomma {
                if actual_props[cp..ceq] == rkey && actual_props[ceq + 1..ccomma] == rval {
                    found = true;
                    break;
                }
            }
            cp = ccomma + 1;
        }
        if !found { return false; }
        p = comma + 1;
    }
    return true;
}

fn exec_trim_slice(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t') { a++; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t') { b--; }
    return s[a..b];
}

fn exec_snbt_val_matches(actual_raw: const u8[:], actual_is_num: bool, actual_num: f64, req_raw: const u8[:]) -> bool {
    let at = exec_trim_slice(actual_raw);
    let rt = exec_trim_slice(req_raw);
    if at == rt { return true; }
    let rn, r_is_num = data_parse_snbt_number(rt);
    if actual_is_num && r_is_num {
        return abs(actual_num - rn) < 0.000000001;
    }
    if at.len >= 2 && rt.len >= 2
        && (at[0] == '"' || at[0] == '\'') && at[at.len - 1] == at[0]
        && (rt[0] == '"' || rt[0] == '\'') && rt[rt.len - 1] == rt[0] {
        return at[1..at.len - 1] == rt[1..rt.len - 1];
    }
    return false;
}

fn exec_block_nbt_matches(
    w:         world::World&,
    dim:       i32,
    bx:        i32,
    by:        i32,
    bz:        i32,
    req_pairs: DataKvPair[>..]&,
) -> bool {
    var val_buf: u8[>..] = [];
    for i in req_pairs.len {
        let _, found, is_num, nv = data_read_block_field(w, dim, bx, by, bz, req_pairs[i].key, val_buf);
        if !found { return false; }
        if !exec_snbt_val_matches(val_buf, is_num, nv, req_pairs[i].val) { return false; }
    }
    return true;
}

fn eval_execute_if_unless(
    args:           ArgList&,
    idx:            i64&,
    ctxs:           ExecuteContext[..64]&,
    w:              world::World&,
    pmgr:           player::Manager&,
    has_mobs:       bool,
    mobs:           mob::Store&,
    negate:         bool,
    terminal_count: i32&,
    res:            CommandResult&,
) -> bool {
    terminal_count = 0;
    if idx + 1 >= args.tokens.len { let _ = fail_cmd(res, "Expected condition after if/unless"); return false; }
    let cond = lower_copy32(args.tokens[idx + 1]);

    if cond == "block" {
        if idx + 5 >= args.tokens.len { let _ = fail_cmd(res, "Usage: if|unless block <x> <y> <z> <block>"); return false; }
        let pred_tok = args.tokens[idx + 5];
        let bp, ok_bp = parse_block_predicate(pred_tok);
        if !ok_bp { let _ = fail_cmd(res, "Invalid block predicate in /execute if block"); return false; }
        if bp.is_tag {
            if bp.id.ns != "minecraft" || !exec_is_known_block_tag(bp.id.path) {
                let _ = fail_cmd(res, "Unknown block tag in /execute if block");
                return false;
            }
        }
        let props_start, props_end, nbt_start = exec_find_block_pred_sections(pred_tok);
        var req_nbt_pairs: DataKvPair[>..] = [];
        if bp.has_nbt {
            if nbt_start < 0 || !data_parse_compound_pairs(pred_tok[nbt_start..], req_nbt_pairs) {
                let _ = fail_cmd(res, "Invalid NBT predicate in /execute if block");
                return false;
            }
        }
        var next: ExecuteContext[..64] = [];
        for c in ctxs {
            let bx, by, bz, ok_pos = parse_block_pos_ctx(args.tokens[idx + 2], args.tokens[idx + 3], args.tokens[idx + 4], c);
            if !ok_pos { let _ = fail_cmd(res, "Invalid coordinates in /execute if block"); return false; }
            let actual = world::get_block_dim(w, c.dim, bx, by, bz);
            var matched = if bp.is_tag {
                exec_block_matches_tag(actual, bp.id.path)
            } else {
                blocks::default_state_id(actual) == blocks::default_state_id(bp.block_id)
            };
            if matched && bp.has_props && props_start >= 0 && props_end > props_start {
                matched = exec_block_state_matches_props(actual, pred_tok[props_start..props_end]);
            }
            if matched && bp.has_nbt {
                matched = exec_block_nbt_matches(w, c.dim, bx, by, bz, req_nbt_pairs);
            }
            let pass = if negate { !matched } else { matched };
            if pass {
                next.push(c);
            } else {
                apply_execute_store(c, 0);
            }
        }
        ctxs = next;
        idx += 6;
        return true;
    }

    if cond == "blocks" {
        if idx + 11 >= args.tokens.len { let _ = fail_cmd(res, "Usage: if|unless blocks <x1> <y1> <z1> <x2> <y2> <z2> <dx> <dy> <dz> <all|masked>"); return false; }
        let mode = lower_copy32(args.tokens[idx + 11]);
        if mode != "all" && mode != "masked" { let _ = fail_cmd(res, "Expected 'all' or 'masked' in /execute if blocks"); return false; }
        let is_masked = mode == "masked";
        var cmd_scanned: i64 = 0;
        for c in ctxs {
            if c.blocks_scanned > cmd_scanned { cmd_scanned = c.blocks_scanned; }
        }
        var next: ExecuteContext[..64] = [];
        for c in ctxs {
            let x1, y1, z1, ok1 = parse_block_pos_ctx(args.tokens[idx + 2], args.tokens[idx + 3], args.tokens[idx + 4], c);
            let x2, y2, z2, ok2 = parse_block_pos_ctx(args.tokens[idx + 5], args.tokens[idx + 6], args.tokens[idx + 7], c);
            let dx, dy, dz, ok3 = parse_block_pos_ctx(args.tokens[idx + 8], args.tokens[idx + 9], args.tokens[idx + 10], c);
            if !ok1 || !ok2 || !ok3 {
                let _ = fail_cmd(res, "Invalid coordinates in /execute if blocks"); return false;
            }
            let budget_rem = MAX_EXEC_BLOCKS_BUDGET - cmd_scanned;
            let matched, vol, ok_vol = eval_blocks_match_budgeted(w, c.dim, x1, y1, z1, x2, y2, z2, dx, dy, dz, is_masked, budget_rem);
            if !ok_vol {
                apply_execute_store(c, 0);
                let _ = fail_cmd(res, "Too many blocks in the specified area");
                return false;
            }
            cmd_scanned += vol;
            let pass = if negate { !matched } else { matched };
            if pass {
                next.push(c);
            } else {
                apply_execute_store(c, 0);
            }
        }
        for &nc in next {
            nc.blocks_scanned = cmd_scanned;
        }
        ctxs = next;
        idx += 12;
        return true;
    }

    if cond == "entity" {
        if idx + 2 >= args.tokens.len { let _ = fail_cmd(res, "Usage: if|unless entity <targets>"); return false; }
        let tok = args.tokens[idx + 2];
        var next:          ExecuteContext[..64] = [];
        var total_matched: i32                  = 0;
        for c in ctxs {
            let tgts, ok = resolve_targets_at_dim(pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
            if !ok { let _ = fail_cmd(res, "Invalid entity selector in /execute if entity"); return false; }
            var cnt: i32 = tgts.indices.len as i32;
            if has_mobs {
                let m_tgts, ok_m = resolve_mob_targets_at_dim(mobs, pmgr, c.sender, tok, c.x, c.y, c.z, c.dim);
                if !ok_m { let _ = fail_cmd(res, "Invalid entity selector in /execute if entity"); return false; }
                cnt += m_tgts.indices.len as i32;
            }
            let found_any = cnt > 0;
            let pass = if negate { !found_any } else { found_any };
            if pass {
                next.push(c);
                total_matched += if negate { 1 } else { cnt };
            } else {
                apply_execute_store(c, 0);
            }
        }
        ctxs = next;
        if !negate { terminal_count = total_matched; }
        idx += 3;
        return true;
    }

    if cond == "dimension" {
        if idx + 2 >= args.tokens.len { let _ = fail_cmd(res, "Usage: if|unless dimension <dimension>"); return false; }
        let target_dim, ok_dim = parse_dimension_id(args.tokens[idx + 2]);
        if !ok_dim { let _ = fail_cmd(res, "Unknown dimension in /execute if dimension"); return false; }
        var next: ExecuteContext[..64] = [];
        for c in ctxs {
            let matched = c.dim == target_dim;
            let pass = if negate { !matched } else { matched };
            if pass {
                next.push(c);
            } else {
                apply_execute_store(c, 0);
            }
        }
        ctxs = next;
        idx += 3;
        return true;
    }

    if cond == "loaded" {
        if idx + 4 >= args.tokens.len { let _ = fail_cmd(res, "Usage: if|unless loaded <x> <y> <z>"); return false; }
        var next: ExecuteContext[..64] = [];
        for c in ctxs {
            let bx, _, bz, ok_pos = parse_block_pos_ctx(args.tokens[idx + 2], args.tokens[idx + 3], args.tokens[idx + 4], c);
            if !ok_pos { let _ = fail_cmd(res, "Invalid coordinates in /execute if loaded"); return false; }
            let matched = world::is_chunk_loaded_dim(w, c.dim, world::floor_div16(bx), world::floor_div16(bz));
            let pass = if negate { !matched } else { matched };
            if pass {
                next.push(c);
            } else {
                apply_execute_store(c, 0);
            }
        }
        ctxs = next;
        idx += 5;
        return true;
    }

    if cond == "biome" {
        if idx + 5 >= args.tokens.len { let _ = fail_cmd(res, "Usage: if|unless biome <x> <y> <z> <biome>"); return false; }
        var biome_canon: u8[>..] = [];
        let target_bid, ok_b = resolve_world_biome_id(args.tokens[idx + 5], biome_canon);
        if !ok_b { let _ = fail_cmd(res, "Unknown biome in /execute if biome"); return false; }
        var next: ExecuteContext[..64] = [];
        for c in ctxs {
            let bx, by, bz, ok_pos = parse_block_pos_ctx(args.tokens[idx + 2], args.tokens[idx + 3], args.tokens[idx + 4], c);
            if !ok_pos { let _ = fail_cmd(res, "Invalid coordinates in /execute if biome"); return false; }
            let cx = world::floor_div16(bx);
            let cz = world::floor_div16(bz);
            let cidx = world::find_chunk_dim(w, c.dim, cx, cz);
            var matched = false;
            if cidx >= 0 {
                let lx = bx - cx * 16;
                let lz = bz - cz * 16;
                matched = chunk::get_biome_3d(w.chunks[cidx], lx, by, lz) == target_bid;
            }
            let pass = if negate { !matched } else { matched };
            if pass {
                next.push(c);
            } else {
                apply_execute_store(c, 0);
            }
        }
        ctxs = next;
        idx += 6;
        return true;
    }

    if cond == "score" {
        if idx + 5 >= args.tokens.len { let _ = fail_cmd(res, "Usage: if|unless score <target> <obj> (<|<=|=|>=|> <src> <srcObj> | matches <range>)"); return false; }
        let t_tok = args.tokens[idx + 2];
        let t_obj = args.tokens[idx + 3];
        let op = lower_copy32(args.tokens[idx + 4]);
        if op == "matches" {
            let hlo, lo, hhi, hi, ok_r = parse_i32_range(args.tokens[idx + 5]);
            if !ok_r { let _ = fail_cmd(res, "Invalid integer range in /execute if score ... matches"); return false; }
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
                } else {
                    apply_execute_store(c, 0);
                }
            }
            ctxs = next;
            idx += 6;
            return true;
        }
        if idx + 6 >= args.tokens.len { let _ = fail_cmd(res, "Expected <source> <sourceObj> in /execute if score"); return false; }
        let s_tok = args.tokens[idx + 5];
        let s_obj = args.tokens[idx + 6];
        if op != "<" && op != "<=" && op != "=" && op != ">=" && op != ">" {
            let _ = fail_cmd(res, "Invalid score comparison operator"); return false;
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
            } else {
                apply_execute_store(c, 0);
            }
        }
        ctxs = next;
        idx += 7;
        return true;
    }

    if cond == "items" {
        if idx + 5 >= args.tokens.len {
            let _ = fail_cmd(res, "Usage: if|unless items entity <targets> <slots> <item_predicate>");
            return false;
        }
        if lower_copy32(args.tokens[idx + 2]) != "entity" {
            let _ = fail_cmd(res, "Expected 'entity' in /execute if|unless items");
            return false;
        }
        let tgt_tok = args.tokens[idx + 3];
        let slot_tok = args.tokens[idx + 4];
        let item_tok = args.tokens[idx + 5];
        var next: ExecuteContext[..64] = [];
        for c in ctxs {
            let tgts, ok_t = resolve_targets_at_dim(pmgr, c.sender, tgt_tok, c.x, c.y, c.z, c.dim);
            if !ok_t { let _ = fail_cmd(res, "Invalid entity selector in /execute if|unless items"); return false; }
            var matched = false;
            for ti in tgts.indices {
                let hit, valid = eval_player_slots_cond(pmgr.players[ti], slot_tok, item_tok);
                if !valid { let _ = fail_cmd(res, "Invalid slot or item predicate in /execute if|unless items"); return false; }
                if hit { matched = true; break; }
            }
            let pass = if negate { !matched } else { matched };
            if pass {
                next.push(c);
            } else {
                apply_execute_store(c, 0);
            }
        }
        ctxs = next;
        idx += 6;
        return true;
    }

    if cond == "slots" {
        if idx + 4 >= args.tokens.len {
            let _ = fail_cmd(res, "Usage: if|unless slots entity <targets> <slots> [<item_predicate>]");
            return false;
        }
        if lower_copy32(args.tokens[idx + 2]) != "entity" {
            let _ = fail_cmd(res, "Expected 'entity' in /execute if|unless slots");
            return false;
        }
        let tgt_tok = args.tokens[idx + 3];
        let slot_tok = args.tokens[idx + 4];
        let has_item_pred = idx + 5 < args.tokens.len && !is_execute_subcommand_kw(args.tokens[idx + 5]);
        let item_tok: const u8[:] = if has_item_pred { args.tokens[idx + 5] } else { "*" };
        var next: ExecuteContext[..64] = [];
        for c in ctxs {
            let tgts, ok_t = resolve_targets_at_dim(pmgr, c.sender, tgt_tok, c.x, c.y, c.z, c.dim);
            if !ok_t { let _ = fail_cmd(res, "Invalid entity selector in /execute if|unless slots"); return false; }
            var matched = false;
            for ti in tgts.indices {
                let hit, valid = eval_player_slots_cond(pmgr.players[ti], slot_tok, item_tok);
                if !valid { let _ = fail_cmd(res, "Invalid slot or item predicate in /execute if|unless slots"); return false; }
                if hit { matched = true; break; }
            }
            let pass = if negate { !matched } else { matched };
            if pass {
                next.push(c);
            } else {
                apply_execute_store(c, 0);
            }
        }
        ctxs = next;
        idx += if has_item_pred { 6 } else { 5 };
        return true;
    }

    let _ = fail_cmd(res, "Unknown condition in /execute if|unless");
    return false;
}
