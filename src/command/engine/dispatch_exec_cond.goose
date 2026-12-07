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
import command.handlers.player;
import command.handlers.player_inv;
import command.handlers.player_meta;
import command.handlers.damage;
import command.handlers.parity_player;
import command.handlers.parity_world;
import command.handlers.parity_ops;
import command.ext_commands;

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
    var norm_h: u8[..32] = "";
    var norm_o: u8[..32] = "";
    copy_u8_32(norm_h, holder);
    copy_u8_32(norm_o, objective);
    // Sync into PL9 /scoreboard store (update or insert) so /scoreboard & /execute always agree.
    var synced_pl9 = false;
    for &ps in g_pl9_store.scores {
        if eq_ci(ps.holder, norm_h) && eq_ci(ps.objective, norm_o) {
            ps.value = value;
            synced_pl9 = true;
            break;
        }
    }
    if !synced_pl9 {
        var prec = ScoreValue {};
        prec.holder = norm_h;
        prec.objective = norm_o;
        prec.value = value;
        g_pl9_store.scores.push(prec);
    }
    bump_score_rev();
    for &e in g_scores.entries {
        if eq_ci(e.holder, norm_h) && eq_ci(e.objective, norm_o) {
            e.value = value;
            return;
        }
    }
    var rec = ScoreEntry {};
    rec.holder = norm_h;
    rec.objective = norm_o;
    rec.value = value;
    g_scores.entries.push(rec);
}

fn get_score(holder: const u8[:], objective: const u8[:]) -> i32, bool {
    if holder.len == 0 || objective.len == 0 { return 0, false; }
    var norm_h: u8[..32] = "";
    var norm_o: u8[..32] = "";
    copy_u8_32(norm_h, holder);
    copy_u8_32(norm_o, objective);
    for e in g_scores.entries {
        if eq_ci(e.holder, norm_h) && eq_ci(e.objective, norm_o) {
            return e.value, true;
        }
    }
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

const EXEC_STORE_NONE:    u8 = 0;
const EXEC_STORE_RESULT:  u8 = 1;
const EXEC_STORE_SUCCESS: u8 = 2;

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
        let tgts, ok = resolve_targets_at_dim(pmgr, ctx.sender, tok, ctx.x, ctx.y, ctx.z, ctx.dim);
        if !ok || tgts.indices.len != 1 { return out, false; }
        copy_u8_32(out, pmgr.players[tgts.indices[0]].username);
        return out, true;
    }
    copy_u8_32(out, tok);
    return out, true;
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
    let min_x: i64 = if x1 < x2 { x1 } else { x2 };
    let max_x: i64 = if x1 > x2 { x1 } else { x2 };
    let min_y: i64 = if y1 < y2 { y1 } else { y2 };
    let max_y: i64 = if y1 > y2 { y1 } else { y2 };
    let min_z: i64 = if z1 < z2 { z1 } else { z2 };
    let max_z: i64 = if z1 > z2 { z1 } else { z2 };
    let span_x = max_x - min_x + 1;
    let span_y = max_y - min_y + 1;
    let span_z = max_z - min_z + 1;
    if span_x <= 0 || span_y <= 0 || span_z <= 0 { return false, false; }
    if span_x > MAX_FILL_VOLUME || span_y > MAX_FILL_VOLUME || span_z > MAX_FILL_VOLUME {
        return false, false;
    }
    let area_xy = span_x * span_y;
    if area_xy > MAX_FILL_VOLUME || area_xy * span_z > MAX_FILL_VOLUME {
        return false, false;
    }
    let dx64: i64 = dx;
    let dy64: i64 = dy;
    let dz64: i64 = dz;
    if dx64 + span_x - 1 > 2147483647 || dy64 + span_y - 1 > 2147483647 || dz64 + span_z - 1 > 2147483647 {
        return false, false;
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
                    if sb != db { return false, true; }
                }
            }
        }
    }
    return true, true;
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
        let bp, ok_bp = parse_block_predicate(args.tokens[idx + 5]);
        if !ok_bp { let _ = fail_cmd(res, "Invalid block predicate in /execute if block"); return false; }
        var next: ExecuteContext[..64] = [];
        for c in ctxs {
            let bx, by, bz, ok_pos = parse_block_pos_ctx(args.tokens[idx + 2], args.tokens[idx + 3], args.tokens[idx + 4], c);
            if !ok_pos { let _ = fail_cmd(res, "Invalid coordinates in /execute if block"); return false; }
            let actual = world::get_block_dim(w, c.dim, bx, by, bz);
            let matched = !bp.is_tag && actual == bp.block_id;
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
        var next: ExecuteContext[..64] = [];
        for c in ctxs {
            let x1, y1, z1, ok1 = parse_block_pos_ctx(args.tokens[idx + 2], args.tokens[idx + 3], args.tokens[idx + 4], c);
            let x2, y2, z2, ok2 = parse_block_pos_ctx(args.tokens[idx + 5], args.tokens[idx + 6], args.tokens[idx + 7], c);
            let dx, dy, dz, ok3 = parse_block_pos_ctx(args.tokens[idx + 8], args.tokens[idx + 9], args.tokens[idx + 10], c);
            if !ok1 || !ok2 || !ok3 {
                let _ = fail_cmd(res, "Invalid coordinates in /execute if blocks"); return false;
            }
            let matched, ok_vol = eval_blocks_match_checked(w, c.dim, x1, y1, z1, x2, y2, z2, dx, dy, dz, is_masked);
            if !ok_vol {
                apply_execute_store(c, 0);
                let _ = fail_cmd(res, "Too many blocks in the specified area");
                return false;
            }
            let pass = if negate { !matched } else { matched };
            if pass {
                next.push(c);
            } else {
                apply_execute_store(c, 0);
            }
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
