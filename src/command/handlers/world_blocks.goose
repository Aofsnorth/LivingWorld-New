// World block & tick manipulation commands (/setblock, /fill, /tick).
namespace command;

import std;
import math;
import gameplay.blocks;
import gameplay.permission;
import world.chunk;
import world.world;
import entity.player;
import command.parser.parser;

import command.handlers.world_border;

// Reusable non-aliasing scratch buffers (cleared before reuse).
var g_wb_state_buf:      u8[>..]   = [];
var g_wb_state_canon:    u8[>..]   = [];
var g_wb_state_props_lc: u8[>..]   = [];
var g_wb_req_keys_start: i64[>..]  = [];
var g_wb_req_keys_end:   i64[>..]  = [];
var g_wb_req_vals_start: i64[>..]  = [];
var g_wb_req_vals_end:   i64[>..]  = [];
var g_wb_req_matched:    bool[>..] = [];
var g_wb_resloc_lower:   u8[>..]   = [];
var g_wb_leaf_state:     u8[>..]   = [];
var g_wb_place_canon_id: u8[>..]   = [];
var g_wb_out_buf:        u8[>..]   = [];

// Resolve a Vanilla block argument supporting optional `[k=v,...]` state properties
// (full, partial, or out-of-order) and optional `{...}` block-entity NBT suffix.
fn resolve_block_state(raw: const u8[:]) -> u16, bool {
    var end = raw.len;
    for i in raw.len {
        if raw[i] == '{' {
            end = i;
            break;
        }
    }
    let spec = raw[..end];
    if spec.len == 0 { return blocks::AIR, false; }

    var lb: i64 = -1;
    for i in spec.len {
        if spec[i] == '[' {
            lb = i;
            break;
        }
    }
    if lb < 0 {
        return resolve_block_name(spec);
    }
    if spec[spec.len - 1] != ']' || lb == 0 {
        return blocks::AIR, false;
    }

    let base_raw = spec[..lb];
    let props_raw = spec[lb + 1..spec.len - 1];
    let base_bid, ok_base = resolve_block_name(base_raw);
    if !ok_base { return blocks::AIR, false; }
    if props_raw.len == 0 { return base_bid, true; }

    // Lowercase and normalize with minecraft: prefix for direct canonical lookup.
    g_wb_state_buf.clear();
    var has_colon = false;
    for i in base_raw.len {
        if base_raw[i] == ':' {
            has_colon = true;
            break;
        }
    }
    if !has_colon {
        let pfx: const u8[:] = "minecraft:";
        for i in pfx.len { g_wb_state_buf.push(pfx[i]); }
    }
    for i in spec.len {
        let c = spec[i];
        g_wb_state_buf.push(if c >= 'A' && c <= 'Z' { c + 32 } else { c });
    }
    let direct = blocks::id_by_state_str(g_wb_state_buf);
    if direct >= 0 {
        return direct as u16, true;
    }

    // Partial or out-of-order properties: merge into the block's canonical state string.
    g_wb_state_canon.clear();
    blocks::append_canonical_state(base_bid, g_wb_state_canon);
    var clb: i64 = -1;
    for i in g_wb_state_canon.len {
        if g_wb_state_canon[i] == '[' {
            clb = i;
            break;
        }
    }
    if clb < 0 || g_wb_state_canon[g_wb_state_canon.len - 1] != ']' {
        return blocks::AIR, false;
    }

    g_wb_state_props_lc.clear();
    for i in props_raw.len {
        let c = props_raw[i];
        if c == ' ' || c == '\t' { continue; }
        g_wb_state_props_lc.push(if c >= 'A' && c <= 'Z' { c + 32 } else { c });
    }

    // Validate every requested key exists in canon and build merged canonical string.
    g_wb_req_keys_start.clear();
    g_wb_req_keys_end.clear();
    g_wb_req_vals_start.clear();
    g_wb_req_vals_end.clear();
    g_wb_req_matched.clear();
    var p: i64 = 0;
    while p < g_wb_state_props_lc.len {
        var comma = p;
        while comma < g_wb_state_props_lc.len && g_wb_state_props_lc[comma] != ',' { comma++; }
        var eq = p;
        while eq < comma && g_wb_state_props_lc[eq] != '=' { eq++; }
        if eq <= p || eq + 1 >= comma { return blocks::AIR, false; }
        g_wb_req_keys_start.push(p);
        g_wb_req_keys_end.push(eq);
        g_wb_req_vals_start.push(eq + 1);
        g_wb_req_vals_end.push(comma);
        g_wb_req_matched.push(false);
        p = comma + 1;
    }

    g_wb_state_buf.clear();
    for i in clb + 1 { g_wb_state_buf.push(g_wb_state_canon[i]); }
    var cp: i64 = clb + 1;
    let cend = g_wb_state_canon.len - 1;
    var first = true;
    while cp < cend {
        var ccomma = cp;
        while ccomma < cend && g_wb_state_canon[ccomma] != ',' { ccomma++; }
        var ceq = cp;
        while ceq < ccomma && g_wb_state_canon[ceq] != '=' { ceq++; }
        if !first { g_wb_state_buf.push(','); }
        first = false;
        let ckey = g_wb_state_canon[cp..ceq];
        var override_idx: i64 = -1;
        for r in g_wb_req_keys_start.len {
            let rkey = g_wb_state_props_lc[g_wb_req_keys_start[r]..g_wb_req_keys_end[r]];
            if rkey == ckey {
                override_idx = r;
                g_wb_req_matched[r] = true;
            }
        }
        for i in ckey.len { g_wb_state_buf.push(ckey[i]); }
        g_wb_state_buf.push('=');
        if override_idx >= 0 {
            let rval = g_wb_state_props_lc[g_wb_req_vals_start[override_idx]..g_wb_req_vals_end[override_idx]];
            for i in rval.len { g_wb_state_buf.push(rval[i]); }
        } else {
            for i in ceq + 1..ccomma { g_wb_state_buf.push(g_wb_state_canon[i]); }
        }
        cp = ccomma + 1;
    }
    g_wb_state_buf.push(']');

    for r in g_wb_req_matched.len {
        if !g_wb_req_matched[r] { return blocks::AIR, false; }
    }
    let sid = blocks::id_by_state_str(g_wb_state_buf);
    if sid < 0 { return blocks::AIR, false; }
    return sid as u16, true;
}

fn place_is_resloc_char(ch: u8) -> bool {
    return (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '.' || ch == '/' || ch == '-';
}

fn place_normalize_resloc(raw: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if raw.len == 0 || raw.len > 118 { return false; }
    g_wb_resloc_lower.clear();
    var colon_idx: i64 = -1;
    for i in raw.len {
        var c = raw[i];
        if c >= 'A' && c <= 'Z' { c += 32; }
        if c == ':' {
            if colon_idx >= 0 { return false; }
            colon_idx = g_wb_resloc_lower.len;
        }
        g_wb_resloc_lower.push(c);
    }
    var path_start: i64 = 0;
    if colon_idx >= 0 {
        if colon_idx == 0 || colon_idx + 1 >= g_wb_resloc_lower.len { return false; }
        for i in colon_idx {
            let c = g_wb_resloc_lower[i];
            if !((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.') {
                return false;
            }
        }
        path_start = colon_idx + 1;
    }
    var prev_dot = false;
    for i in path_start..g_wb_resloc_lower.len {
        let c = g_wb_resloc_lower[i];
        if !place_is_resloc_char(c) { return false; }
        if c == '.' && prev_dot { return false; }
        prev_dot = c == '.';
    }
    if colon_idx < 0 {
        out.append("minecraft:");
    }
    out.append(g_wb_resloc_lower);
    return out.len <= 128;
}

fn place_oak_leaf_state(dist: i32) -> u16 {
    let clamped = if dist < 1 { 1 } else if dist > 7 { 7 } else { dist };
    g_wb_leaf_state.clear();
    format(g_wb_leaf_state, "minecraft:oak_leaves[distance=", clamped, ",persistent=false,waterlogged=false]");
    let sid = blocks::id_by_state_str(g_wb_leaf_state);
    if sid >= 0 { return sid as u16; }
    return blocks::OAK_LEAVES;
}

fn cmdblk_in_dim_y(dim: i32, y: i32) -> bool {
    return y >= chunk::dim_min_y(dim) && y <= chunk::dim_max_y(dim);
}

// Places a standard Vanilla 26.3 oak tree feature (dirt base, 6-tall oak_log trunk,
// and distance-accurate oak_leaves BlobFoliagePlacer canopy) at (x, y, z) in `dim`.
fn place_oak_feature_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> i32 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    var placed: i32 = 0;
    if y - 1 >= min_y && y - 1 <= max_y {
        world::set_block_dim(w, dim, x, y - 1, z, blocks::DIRT);
        placed++;
    }
    for dy in 6 {
        let ty = y + (dy as i32);
        if ty < min_y || ty > max_y { continue; }
        let cur = world::get_block_dim(w, dim, x, ty, z);
        if blocks::is_air_like(cur) || blocks::is_replaceable(cur) || blocks::is_leaves(cur) {
            world::set_block_dim(w, dim, x, ty, z, blocks::OAK_LOG);
            placed++;
        }
    }
    var ly: i32 = 3;
    while ly <= 6 {
        let cy = y + ly;
        if cy < min_y || cy > max_y {
            ly++;
            continue;
        }
        let rad: i32 = if ly <= 4 { 2 } else { 1 };
        var dz: i32 = -rad;
        while dz <= rad {
            var dx: i32 = -rad;
            while dx <= rad {
                if dx == 0 && dz == 0 && ly <= 5 {
                    dx++;
                    continue;
                }
                let adx = if dx < 0 { -dx } else { dx };
                let adz = if dz < 0 { -dz } else { dz };
                if ly == 6 && adx + adz > 1 {
                    dx++;
                    continue;
                }
                if ly == 4 && adx == 2 && adz == 2 {
                    dx++;
                    continue;
                }
                let cur = world::get_block_dim(w, dim, x + dx, cy, z + dz);
                if blocks::is_air_like(cur) || blocks::is_replaceable(cur) {
                    let dist = if ly == 6 { 1 + adx + adz } else { adx + adz };
                    world::set_block_dim(w, dim, x + dx, cy, z + dz, place_oak_leaf_state(dist));
                    placed++;
                }
                dx++;
            }
            dz++;
        }
        ly++;
    }
    return placed;
}

fn place_oak_feature(w: world::World&, x: i32, y: i32, z: i32) -> i32 {
    return place_oak_feature_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn token_has_block_state(raw: const u8[:]) -> bool {
    for i in raw.len {
        if raw[i] == '{' { return false; }
        if raw[i] == '[' { return true; }
    }
    return false;
}

fn dispatch_world_blocks(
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
    // --- /setblock ------------------------------------------------------------------
    if cmd == "setblock" {
        if !check_perm_level(sender, is_console, perms, "setblock", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "setblock"); return true; }
        if nargs < 4 {
            res.ok = false;
            set_out(res, "Usage: /setblock <x> <y> <z> <block> [replace|keep|destroy|strict]");
            return true;
        }
        let bx, by, bz = sender_pos(pmgr, sender);
        let x, ox = parse_coord_int(args.tokens[1], bx);
        let y, oy = parse_coord_int(args.tokens[2], by);
        let z, oz = parse_coord_int(args.tokens[3], bz);
        if !ox || !oy || !oz {
            res.ok = false;
            set_out(res, "Coordinates must be numbers or ~");
            return true;
        }
        let bid, ok_b = resolve_block_state(args.tokens[4]);
        if !ok_b {
            res.ok = false;
            set_out(res, "Unknown block name");
            return true;
        }
        var mode: u8[..32] = "replace";
        if nargs >= 5 {
            mode = lower_copy32(args.tokens[5]);
            if mode != "replace" && mode != "keep" && mode != "destroy" && mode != "strict" {
                res.ok = false;
                set_out(res, "Usage: /setblock <x> <y> <z> <block> [replace|keep|destroy|strict]");
                return true;
            }
        }
        let sdim = sender_dim(pmgr, sender);
        if !cmdblk_in_dim_y(sdim, y) {
            res.ok = false;
            set_out(res, "That position is out of this world!");
            return true;
        }
        let old_bid = world::get_block_dim(w, sdim, x, y, z);
        if mode == "keep" && old_bid != blocks::AIR {
            res.ok = false;
            set_out(res, "Block already occupied (keep mode)");
            return true;
        }
        if (mode == "replace" || mode == "strict") && old_bid == bid {
            res.ok = false;
            set_out(res, "Could not set the block");
            return true;
        }
        if mode == "strict" {
            let _ = world::set_block_dim_raw(w, sdim, x, y, z, bid);
        } else {
            world::set_block_dim(w, sdim, x, y, z, bid);
        }
        res.action = CommandActionKind.SetBlock;
        res.x1 = x;
        res.y1 = y;
        res.z1 = z;
        res.dim = sdim;
        res.block_id = world::get_block_dim(w, sdim, x, y, z);
        res.arg_i32 = if mode == "strict" { 1 } else { 0 };
        g_wb_out_buf.clear();
        format(g_wb_out_buf, "Set block at ", x, " ", y, " ", z);
        set_out(res, g_wb_out_buf);
        var px_s: u8[>..] = [];
        var py_s: u8[>..] = [];
        var pz_s: u8[>..] = [];
        format(px_s, x);
        format(py_s, y);
        format(pz_s, z);
        set_i18n3(res, "commands.setblock.success", px_s, py_s, pz_s);
        return true;
    }

    // --- /fill ----------------------------------------------------------------------
    if cmd == "fill" {
        if !check_perm_level(sender, is_console, perms, "fill", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "fill"); return true; }
        if nargs < 7 {
            res.ok = false;
            set_out(res, "Usage: /fill <x1> <y1> <z1> <x2> <y2> <z2> <block> [replace [filter]|keep|destroy|hollow|outline]");
            return true;
        }
        let bx, by, bz = sender_pos(pmgr, sender);
        let ax, o1 = parse_coord_int(args.tokens[1], bx);
        let ay, o2 = parse_coord_int(args.tokens[2], by);
        let az, o3 = parse_coord_int(args.tokens[3], bz);
        let cx, o4 = parse_coord_int(args.tokens[4], bx);
        let cy, o5 = parse_coord_int(args.tokens[5], by);
        let cz, o6 = parse_coord_int(args.tokens[6], bz);
        if !o1 || !o2 || !o3 || !o4 || !o5 || !o6 {
            res.ok = false;
            set_out(res, "Coordinates must be numbers or ~");
            return true;
        }
        let bid, ok_b = resolve_block_state(args.tokens[7]);
        if !ok_b {
            res.ok = false;
            set_out(res, "Unknown block name");
            return true;
        }
        var mode: u8[..32] = "replace";
        var has_filter = false;
        var filter_exact = false;
        var filter_bid: u16 = blocks::AIR;
        if nargs >= 8 {
            mode = lower_copy32(args.tokens[8]);
            if mode != "replace" && mode != "keep" && mode != "destroy" && mode != "hollow" && mode != "outline" {
                res.ok = false;
                set_out(res, "Usage: /fill <x1> <y1> <z1> <x2> <y2> <z2> <block> [replace [filter]|keep|destroy|hollow|outline]");
                return true;
            }
            if mode == "replace" && nargs >= 9 {
                let fbid, ok_f = resolve_block_state(args.tokens[9]);
                if !ok_f {
                    res.ok = false;
                    set_out(res, "Unknown filter block name");
                    return true;
                }
                has_filter = true;
                filter_exact = token_has_block_state(args.tokens[9]);
                filter_bid = fbid;
            }
        }
        let x1 = if ax < cx { ax } else { cx };
        let x2 = if ax < cx { cx } else { ax };
        let y1 = if ay < cy { ay } else { cy };
        let y2 = if ay < cy { cy } else { ay };
        let z1 = if az < cz { az } else { cz };
        let z2 = if az < cz { cz } else { az };
        let dx64 = (x2 as i64) - x1 + 1;
        let dy64 = (y2 as i64) - y1 + 1;
        let dz64 = (z2 as i64) - z1 + 1;
        if dx64 > MAX_FILL_VOLUME || dy64 > MAX_FILL_VOLUME || dz64 > MAX_FILL_VOLUME || dx64 * dy64 > MAX_FILL_VOLUME || dx64 * dy64 * dz64 > MAX_FILL_VOLUME {
            res.ok = false;
            g_wb_out_buf.clear();
            format(g_wb_out_buf, "Too many blocks (> ", MAX_FILL_VOLUME, ")");
            set_out(res, g_wb_out_buf);
            return true;
        }
        let fdim = sender_dim(pmgr, sender);
        if y1 < chunk::dim_min_y(fdim) || y2 > chunk::dim_max_y(fdim) {
            res.ok = false;
            set_out(res, "That position is out of this world!");
            return true;
        }
        let filter_def = if has_filter { blocks::default_state_id(filter_bid) } else { blocks::AIR };
        var placed: i64 = 0;
        var x = x1;
        while x <= x2 {
            var y = y1;
            while y <= y2 {
                var z = z1;
                while z <= z2 {
                    let is_shell = x == x1 || x == x2 || y == y1 || y == y2 || z == z1 || z == z2;
                    if mode == "keep" {
                        if world::get_block_dim(w, fdim, x, y, z) == blocks::AIR {
                            world::set_block_dim(w, fdim, x, y, z, bid);
                            placed++;
                        }
                    } else if mode == "hollow" {
                        world::set_block_dim(w, fdim, x, y, z, if is_shell { bid } else { blocks::AIR });
                        placed++;
                    } else if mode == "outline" {
                        if is_shell {
                            world::set_block_dim(w, fdim, x, y, z, bid);
                            placed++;
                        }
                    } else if has_filter {
                        let cur = world::get_block_dim(w, fdim, x, y, z);
                        let matched = if filter_exact { cur == filter_bid } else { blocks::default_state_id(cur) == filter_def };
                        if matched && cur != bid {
                            world::set_block_dim(w, fdim, x, y, z, bid);
                            placed++;
                        }
                    } else {
                        world::set_block_dim(w, fdim, x, y, z, bid);
                        placed++;
                    }
                    z++;
                }
                y++;
            }
            x++;
        }
        res.action = CommandActionKind.FillRegion;
        res.x1 = x1;
        res.y1 = y1;
        res.z1 = z1;
        res.x2 = x2;
        res.y2 = y2;
        res.z2 = z2;
        res.dim = fdim;
        res.block_id = bid;
        res.arg_i32 = placed as i32;
        g_wb_out_buf.clear();
        format(g_wb_out_buf, "Filled ", placed, " block(s)");
        set_out(res, g_wb_out_buf);
        var cnt_s: u8[>..] = [];
        format(cnt_s, placed);
        set_i18n1(res, "commands.fill.success", cnt_s);
        return true;
    }

    if cmd == "tick" {
        if !check_perm_level(sender, is_console, perms, "tick", permission::OP_LEVEL_ADMIN, false) {
            res = deny(res, "tick");
            return true;
        }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /tick <query|freeze|unfreeze|step|rate|sprint> [args]");
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "query" {
            g_wb_out_buf.clear();
            if w.tick_frozen {
                format(g_wb_out_buf, "The game is frozen (target tick rate: ", w.tick_rate, " per second)");
            } else {
                format(g_wb_out_buf, "The game is running normally (target tick rate: ", w.tick_rate, " per second)");
            }
            set_out(res, g_wb_out_buf);
            return true;
        }
        if sub == "freeze" {
            w.tick_frozen = true;
            w.tick_step_remaining = 0;
            w.tick_sprint_remaining = 0;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = 0;
            set_out(res, "The game is frozen");
            set_i18n0(res, "commands.tick.status.frozen");
            return true;
        }
        if sub == "unfreeze" {
            w.tick_frozen = false;
            w.tick_step_remaining = 0;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = 0;
            set_out(res, "The game is running normally");
            set_i18n0(res, "commands.tick.status.running");
            return true;
        }
        if sub == "step" {
            if nargs >= 2 {
                let arg2 = lower_copy32(args.tokens[2]);
                if arg2 == "stop" {
                    if w.tick_step_remaining > 0 {
                        w.tick_step_remaining = 0;
                        w.tick_state_dirty = true;
                        res.action = CommandActionKind.TickChange;
                        res.arg_i32 = 0;
                        set_out(res, "Stopped stepping");
                    } else {
                        res.ok = false;
                        set_out(res, "The game is not stepping");
                    }
                    return true;
                }
            }
            if !w.tick_frozen {
                res.ok = false;
                set_out(res, "The game must be frozen to step");
                return true;
            }
            var step_ticks: i32 = 1;
            if nargs >= 2 {
                let parsed, ok_t = parse_tick_duration(args.tokens[2]);
                if !ok_t || parsed <= 0 {
                    res.ok = false;
                    set_out(res, "Invalid tick duration; expected positive integer or <n>[t|s|d]");
                    return true;
                }
                step_ticks = parsed;
            }
            w.tick_step_remaining = step_ticks;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = step_ticks;
            g_wb_out_buf.clear();
            format(g_wb_out_buf, "Stepping ", step_ticks, " tick(s)");
            set_out(res, g_wb_out_buf);
            var st_s: u8[>..] = [];
            format(st_s, step_ticks);
            set_i18n1(res, "commands.tick.step.success", st_s);
            return true;
        }
        if sub == "rate" {
            if nargs < 2 {
                res.ok = false;
                set_out(res, "Usage: /tick rate <1.0..10000.0>");
                return true;
            }
            let rate_val, ok_r = parse_f64(args.tokens[2]);
            if !ok_r || !(rate_val >= 1.0 && rate_val <= 10000.0) {
                res.ok = false;
                set_out(res, "Tick rate must be between 1.0 and 10000.0");
                return true;
            }
            w.tick_rate = rate_val as f32;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = w.tick_step_remaining;
            g_wb_out_buf.clear();
            format(g_wb_out_buf, "Set target tick rate to ", w.tick_rate, " per second.");
            set_out(res, g_wb_out_buf);
            return true;
        }
        if sub == "sprint" {
            if nargs < 2 {
                res.ok = false;
                set_out(res, "Usage: /tick sprint <time|stop>");
                return true;
            }
            let arg2 = lower_copy32(args.tokens[2]);
            if arg2 == "stop" {
                if w.tick_sprint_remaining > 0 {
                    w.tick_sprint_remaining = 0;
                    w.tick_state_dirty = true;
                    res.action = CommandActionKind.TickChange;
                    res.arg_i32 = w.tick_step_remaining;
                    set_out(res, "Stopped sprinting");
                } else {
                    res.ok = false;
                    set_out(res, "The game is not sprinting");
                }
                return true;
            }
            let sprint_ticks, ok_s = parse_tick_duration(args.tokens[2]);
            if !ok_s || sprint_ticks <= 0 {
                res.ok = false;
                set_out(res, "Invalid sprint duration; expected positive integer or <n>[t|s|d]");
                return true;
            }
            w.tick_frozen = false;
            w.tick_step_remaining = 0;
            w.tick_sprint_remaining = sprint_ticks;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = 0;
            g_wb_out_buf.clear();
            format(g_wb_out_buf, "Sprinting for ", sprint_ticks, " tick(s)");
            set_out(res, g_wb_out_buf);
            return true;
        }
        res.ok = false;
        set_out(res, "Usage: /tick <query|freeze|unfreeze|step|rate|sprint> [args]");
        return true;
    }

    // --- /place <feature|structure|jigsaw|template> <id> [x y z] --------------------
    if cmd == "place" {
        if !check_perm_level(sender, is_console, perms, "place", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "place"); return true; }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /place <feature|structure|jigsaw|template> <id> [x y z]");
            return true;
        }
        let kind = lower_copy32(args.tokens[1]);
        if kind != "feature" && kind != "structure" && kind != "jigsaw" && kind != "template" {
            res.ok = false;
            set_out(res, "Usage: /place <feature|structure|jigsaw|template> <id> [x y z]");
            return true;
        }
        g_wb_place_canon_id.clear();
        if !place_normalize_resloc(args.tokens[2], g_wb_place_canon_id) {
            res.ok = false;
            set_out(res, "Invalid resource location for /place");
            return true;
        }
        let bx, by, bz = sender_pos(pmgr, sender);
        var px: i32 = floor(bx) as i32;
        var py: i32 = floor(by) as i32;
        var pz: i32 = floor(bz) as i32;
        if nargs >= 5 {
            let nx, ox = parse_coord_int(args.tokens[3], bx);
            let ny, oy = parse_coord_int(args.tokens[4], by);
            let nz, oz = parse_coord_int(args.tokens[5], bz);
            if !ox || !oy || !oz {
                res.ok = false;
                set_out(res, "Coordinates must be numbers or ~");
                return true;
            }
            px = nx;
            py = ny;
            pz = nz;
        }
        let pdim = sender_dim(pmgr, sender);
        if !cmdblk_in_dim_y(pdim, py) {
            res.ok = false;
            set_out(res, "That position is out of this world!");
            return true;
        }
        var placed: i32 = 0;
        if kind == "feature" && (g_wb_place_canon_id == "minecraft:oak" || g_wb_place_canon_id == "minecraft:fancy_oak") {
            let min_y = chunk::dim_min_y(pdim);
            let max_y = chunk::dim_max_y(pdim);
            placed = place_oak_feature_dim(w, pdim, px, py, pz);
            res.action = CommandActionKind.FillRegion;
            res.x1 = px - 2;
            res.y1 = if py - 1 < min_y { min_y } else { py - 1 };
            res.z1 = pz - 2;
            res.x2 = px + 2;
            res.y2 = if py + 6 > max_y { max_y } else { py + 6 };
            res.z2 = pz + 2;
            res.dim = pdim;
        }
        res.arg_i32 = placed;
        set_extra(res, g_wb_place_canon_id);
        g_wb_out_buf.clear();
        format(g_wb_out_buf, "Placed ", g_wb_place_canon_id, " at ", px, ", ", py, ", ", pz);
        set_out(res, g_wb_out_buf);
        return true;
    }

    return dispatch_world_border_data(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}
