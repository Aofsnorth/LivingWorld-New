// World block & tick manipulation commands (/setblock, /fill, /tick).
namespace command;

import std;
import math;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser;

import command.cmd_world_border;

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
    var full: u8[>..] = [];
    var has_colon = false;
    for i in base_raw.len {
        if base_raw[i] == ':' {
            has_colon = true;
            break;
        }
    }
    if !has_colon {
        let pfx: const u8[:] = "minecraft:";
        for i in pfx.len { full.push(pfx[i]); }
    }
    for i in spec.len {
        let c = spec[i];
        full.push(if c >= 'A' && c <= 'Z' { c + 32 } else { c });
    }
    let direct = blocks::id_by_state_str(full);
    if direct >= 0 {
        return direct as u16, true;
    }

    // Partial or out-of-order properties: merge into the block's canonical state string.
    var canon: u8[>..] = [];
    blocks::append_canonical_state(base_bid, canon);
    var clb: i64 = -1;
    for i in canon.len {
        if canon[i] == '[' {
            clb = i;
            break;
        }
    }
    if clb < 0 || canon[canon.len - 1] != ']' {
        return blocks::AIR, false;
    }

    var props_lc: u8[>..] = [];
    for i in props_raw.len {
        let c = props_raw[i];
        if c == ' ' || c == '\t' { continue; }
        props_lc.push(if c >= 'A' && c <= 'Z' { c + 32 } else { c });
    }

    // Validate every requested key exists in canon and build merged canonical string.
    var req_keys_start: i64[>..]  = [];
    var req_keys_end:   i64[>..]  = [];
    var req_vals_start: i64[>..]  = [];
    var req_vals_end:   i64[>..]  = [];
    var req_matched:    bool[>..] = [];
    var p:              i64       = 0;
    while p < props_lc.len {
        var comma = p;
        while comma < props_lc.len && props_lc[comma] != ',' { comma++; }
        var eq = p;
        while eq < comma && props_lc[eq] != '=' { eq++; }
        if eq <= p || eq + 1 >= comma { return blocks::AIR, false; }
        req_keys_start.push(p);
        req_keys_end.push(eq);
        req_vals_start.push(eq + 1);
        req_vals_end.push(comma);
        req_matched.push(false);
        p = comma + 1;
    }

    var merged: u8[>..] = [];
    for i in clb + 1 { merged.push(canon[i]); }
    var cp: i64 = clb + 1;
    let cend = canon.len - 1;
    var first = true;
    while cp < cend {
        var ccomma = cp;
        while ccomma < cend && canon[ccomma] != ',' { ccomma++; }
        var ceq = cp;
        while ceq < ccomma && canon[ceq] != '=' { ceq++; }
        if !first { merged.push(','); }
        first = false;
        let ckey = canon[cp..ceq];
        var override_idx: i64 = -1;
        for r in req_keys_start.len {
            let rkey = props_lc[req_keys_start[r]..req_keys_end[r]];
            if rkey == ckey {
                override_idx = r;
                req_matched[r] = true;
            }
        }
        for i in ckey.len { merged.push(ckey[i]); }
        merged.push('=');
        if override_idx >= 0 {
            let rval = props_lc[req_vals_start[override_idx]..req_vals_end[override_idx]];
            for i in rval.len { merged.push(rval[i]); }
        } else {
            for i in ceq + 1..ccomma { merged.push(canon[i]); }
        }
        cp = ccomma + 1;
    }
    merged.push(']');

    for r in req_matched.len {
        if !req_matched[r] { return blocks::AIR, false; }
    }
    let sid = blocks::id_by_state_str(merged);
    if sid < 0 { return blocks::AIR, false; }
    return sid as u16, true;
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
        let old_bid = world::get_block(w, x, y, z);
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
            let _ = world::set_block_dim_raw(w, world::DIM_OVERWORLD, x, y, z, bid);
        } else {
            world::set_block(w, x, y, z, bid);
        }
        res.action = CommandActionKind.SetBlock;
        res.x1 = x;
        res.y1 = y;
        res.z1 = z;
        res.block_id = bid;
        var buf: u8[>..] = [];
        format(buf, "Set block at ", x, " ", y, " ", z);
        set_out(res, buf);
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
            var buf: u8[>..] = [];
            format(buf, "Too many blocks (> ", MAX_FILL_VOLUME, ")");
            set_out(res, buf);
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
                        if world::get_block(w, x, y, z) == blocks::AIR {
                            world::set_block(w, x, y, z, bid);
                            placed++;
                        }
                    } else if mode == "hollow" {
                        world::set_block(w, x, y, z, if is_shell { bid } else { blocks::AIR });
                        placed++;
                    } else if mode == "outline" {
                        if is_shell {
                            world::set_block(w, x, y, z, bid);
                            placed++;
                        }
                    } else if has_filter {
                        let cur = world::get_block(w, x, y, z);
                        let matched = if filter_exact { cur == filter_bid } else { blocks::default_state_id(cur) == filter_def };
                        if matched && cur != bid {
                            world::set_block(w, x, y, z, bid);
                            placed++;
                        }
                    } else {
                        world::set_block(w, x, y, z, bid);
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
        res.block_id = bid;
        res.arg_i32 = placed as i32;
        var buf: u8[>..] = [];
        format(buf, "Filled ", placed, " block(s)");
        set_out(res, buf);
        return true;
    }

    if cmd == "tick" {
        if !check_perm_level(sender, is_console, perms, "tick", permission::OP_LEVEL_ADMIN, false) {
            let _ = deny(res, "tick");
            return true;
        }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /tick <query|freeze|unfreeze|step|rate|sprint> [args]");
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "query" {
            var buf: u8[>..] = [];
            if w.tick_frozen {
                format(buf, "The game is frozen (target tick rate: ", w.tick_rate, " per second)");
            } else {
                format(buf, "The game is running normally (target tick rate: ", w.tick_rate, " per second)");
            }
            set_out(res, buf);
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
            return true;
        }
        if sub == "unfreeze" {
            w.tick_frozen = false;
            w.tick_step_remaining = 0;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = 0;
            set_out(res, "The game is running normally");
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
            var buf: u8[>..] = [];
            format(buf, "Stepping ", step_ticks, " tick(s)");
            set_out(res, buf);
            return true;
        }
        if sub == "rate" {
            if nargs < 2 {
                res.ok = false;
                set_out(res, "Usage: /tick rate <1.0..10000.0>");
                return true;
            }
            let rate_val, ok_r = parse_f64(args.tokens[2]);
            if !ok_r || rate_val < 1.0 || rate_val > 10000.0 {
                res.ok = false;
                set_out(res, "Tick rate must be between 1.0 and 10000.0");
                return true;
            }
            w.tick_rate = rate_val as f32;
            w.tick_state_dirty = true;
            res.action = CommandActionKind.TickChange;
            res.arg_i32 = w.tick_step_remaining;
            var buf: u8[>..] = [];
            format(buf, "Set target tick rate to ", w.tick_rate, " per second.");
            set_out(res, buf);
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
            var buf: u8[>..] = [];
            format(buf, "Sprinting for ", sprint_ticks, " tick(s)");
            set_out(res, buf);
            return true;
        }
        res.ok = false;
        set_out(res, "Usage: /tick <query|freeze|unfreeze|step|rate|sprint> [args]");
        return true;
    }

    return dispatch_world_border_data(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}
