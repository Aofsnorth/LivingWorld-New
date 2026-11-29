// World block & tick manipulation commands (/setblock, /fill, /tick).
namespace command;

import std;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import entity.player;
import command.parser;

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
            set_out(res, "Usage: /setblock <x> <y> <z> <block> [replace|keep|destroy]");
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
        let bid, ok_b = resolve_block_name(args.tokens[4]);
        if !ok_b {
            res.ok = false;
            set_out(res, "Unknown block name");
            return true;
        }
        var mode: u8[..32] = "replace";
        if nargs >= 5 {
            mode = lower_copy32(args.tokens[5]);
            if mode != "replace" && mode != "keep" && mode != "destroy" {
                res.ok = false;
                set_out(res, "Usage: /setblock <x> <y> <z> <block> [replace|keep|destroy]");
                return true;
            }
        }
        if mode == "keep" && world::get_block(w, x, y, z) != blocks::AIR {
            res.ok = false;
            set_out(res, "Block already occupied (keep mode)");
            return true;
        }
        world::set_block(w, x, y, z, bid);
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
            set_out(res, "Usage: /fill <x1> <y1> <z1> <x2> <y2> <z2> <block> [replace|keep|destroy|hollow|outline]");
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
        let bid, ok_b = resolve_block_name(args.tokens[7]);
        if !ok_b {
            res.ok = false;
            set_out(res, "Unknown block name");
            return true;
        }
        var mode: u8[..32] = "replace";
        if nargs >= 8 {
            mode = lower_copy32(args.tokens[8]);
            if mode != "replace" && mode != "keep" && mode != "destroy" && mode != "hollow" && mode != "outline" {
                res.ok = false;
                set_out(res, "Usage: /fill <x1> <y1> <z1> <x2> <y2> <z2> <block> [replace|keep|destroy|hollow|outline]");
                return true;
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

    return false;
}

// Parse Vanilla 26.3 tick duration token: plain integer, <n>t (ticks), <n>s (seconds * 20), <n>d (days * 24000).
fn parse_tick_duration(tok: const u8[:]) -> i32, bool {
    if tok.len == 0 { return 0, false; }
    let last = ascii_lower(tok[tok.len - 1]);
    var mult: f64 = 1.0;
    var num_slice = tok;
    if last == 't' {
        mult = 1.0;
        num_slice = tok[..tok.len - 1];
    } else if last == 's' {
        mult = 20.0;
        num_slice = tok[..tok.len - 1];
    } else if last == 'd' {
        mult = 24000.0;
        num_slice = tok[..tok.len - 1];
    }
    if num_slice.len == 0 { return 0, false; }
    let v, ok = parse_f64(num_slice);
    if !ok || v <= 0.0 { return 0, false; }
    let total = v * mult;
    if total < 1.0 || total > 2147483647.0 { return 0, false; }
    return (total + 0.000001) as i32, true;
}
