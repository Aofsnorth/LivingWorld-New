// World manipulation commands (/time, /weather, /summon, /setblock, /fill).
namespace command;

import std;
import core.version;
import core.config;
import gameplay.blocks;
import gameplay.item;
import gameplay.permission;
import gameplay.experience;
import world.world;
import world.weather;
import entity.player;
import gameplay.command.parser;

fn dispatch_world(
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
    // --- /time ----------------------------------------------------------------------
    if cmd == "time" {
        if !check_perm(sender, is_console, perms, "time", false) { res = deny(res, "time"); return true; }
        if nargs == 0 {
            var buf: u8[>..] = [];
            format(buf, "Current daytime: ", w.daytime);
            set_out(res, buf);
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "query" {
            var buf: u8[>..] = [];
            format(buf, "Current daytime: ", w.daytime);
            set_out(res, buf);
            return true;
        }
        if sub == "add" {
            if nargs < 2 {
                res.ok = false;
                set_out(res, "Usage: /time add <ticks>");
                return true;
            }
            let delta, ok = parse_strict_i64(args.tokens[2]);
            if !ok {
                res.ok = false;
                set_out(res, "Invalid tick amount");
                return true;
            }
            var next = (w.daytime + delta) % 24000;
            if next < 0 { next += 24000; }
            w.daytime = next;
            res.action = CommandActionKind.SetTime;
            res.arg_i64 = w.daytime;
            var buf: u8[>..] = [];
            format(buf, "Time is now ", w.daytime);
            set_out(res, buf);
            return true;
        }
        // Accept both "/time set <val>" and shorthand "/time <val>".
        var val_tok: u8[..96] = args.tokens[1];
        if sub == "set" {
            if nargs < 2 {
                res.ok = false;
                set_out(res, "Usage: /time set <day|noon|night|midnight|ticks>");
                return true;
            }
            val_tok = args.tokens[2];
        }
        let ticks, ok = parse_time_ticks(val_tok);
        if !ok {
            res.ok = false;
            set_out(res, "Usage: /time set <day|noon|night|midnight|ticks>");
            return true;
        }
        w.daytime = ticks;
        res.action = CommandActionKind.SetTime;
        res.arg_i64 = w.daytime;
        var buf: u8[>..] = [];
        format(buf, "Set time to ", w.daytime);
        set_out(res, buf);
        return true;
    }

    // --- /weather -------------------------------------------------------------------
    if cmd == "weather" {
        if !check_perm(sender, is_console, perms, "weather", false) { res = deny(res, "weather"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /weather <clear|rain|thunder>");
            return true;
        }
        let mode = lower_copy32(args.tokens[1]);
        if mode == "clear" || mode == "sun" || mode == "sunny" {
            weather::set_phase(w.weather_state, weather::Phase.Clear, 12000);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 0;
            set_out(res, "Weather set to clear");
        } else if mode == "rain" || mode == "rainy" {
            weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 1;
            set_out(res, "Weather set to rain");
        } else if mode == "thunder" || mode == "storm" || mode == "thunderstorm" {
            weather::set_phase(w.weather_state, weather::Phase.Thunder, 4000);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 2;
            set_out(res, "Weather set to thunder");
        } else {
            res.ok = false;
            set_out(res, "Usage: /weather <clear|rain|thunder>");
        }
        return true;
    }

    // --- /summon --------------------------------------------------------------------
    if cmd == "summon" {
        if !check_perm(sender, is_console, perms, "summon", false) { res = deny(res, "summon"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /summon <pig|cow|chicken|sheep|creeper|zombie|skeleton> [x y z]");
            return true;
        }
        let raw_lc = lower_copy96(args.tokens[1]);
        let short_name = strip_minecraft_prefix(raw_lc);
        if !is_summonable_mob(short_name) {
            res.ok = false;
            set_out(res, "Unknown mob (try pig, cow, chicken, sheep, creeper, zombie, skeleton)");
            return true;
        }
        var sx, sy, sz = sender_pos(pmgr, sender);
        if nargs >= 4 {
            let nx, ox = parse_coord_f64(args.tokens[2], sx);
            let ny, oy = parse_coord_f64(args.tokens[3], sy);
            let nz, oz = parse_coord_f64(args.tokens[4], sz);
            if !ox || !oy || !oz {
                res.ok = false;
                set_out(res, "Coordinates must be numbers or ~");
                return true;
            }
            sx = nx;
            sy = ny;
            sz = nz;
        }
        res.action = CommandActionKind.SummonMob;
        res.fx = sx;
        res.fy = sy;
        res.fz = sz;
        var mob_id: u8[>..] = [];
        format(mob_id, "minecraft:", short_name);
        set_extra(res, mob_id);
        var buf: u8[>..] = [];
        format(buf, "Summoned ", short_name);
        set_out(res, buf);
        return true;
    }

    // --- /setblock ------------------------------------------------------------------
    if cmd == "setblock" {
        if !check_perm(sender, is_console, perms, "setblock", false) { res = deny(res, "setblock"); return true; }
        if nargs < 4 {
            res.ok = false;
            set_out(res, "Usage: /setblock <x> <y> <z> <block>");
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
        if !check_perm(sender, is_console, perms, "fill", false) { res = deny(res, "fill"); return true; }
        if nargs < 7 {
            res.ok = false;
            set_out(res, "Usage: /fill <x1> <y1> <z1> <x2> <y2> <z2> <block>");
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
        let vol64 = dx64 * dy64 * dz64;
        var x = x1;
        while x <= x2 {
            var y = y1;
            while y <= y2 {
                var z = z1;
                while z <= z2 {
                    world::set_block(w, x, y, z, bid);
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
        res.arg_i32 = vol64 as i32;
        var buf: u8[>..] = [];
        format(buf, "Filled ", vol64, " block(s)");
        set_out(res, buf);
        return true;
    }

    return false;
}
