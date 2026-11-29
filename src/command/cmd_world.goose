// World manipulation commands (/time, /weather, /summon, /setblock, /fill, /gamerule, /seed, /difficulty).
namespace command;

import std;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import world.weather;
import entity.player;
import command.parser;
import command.gamerule;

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
        if !check_perm_level(sender, is_console, perms, "time", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "time"); return true; }
        if nargs == 0 {
            var buf: u8[>..] = [];
            format(buf, "Current daytime: ", w.daytime);
            res.arg_i64 = w.daytime;
            set_out(res, buf);
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "query" {
            var qmode: u8[..32] = "daytime";
            if nargs >= 2 { qmode = lower_copy32(args.tokens[2]); }
            var buf: u8[>..] = [];
            if qmode == "gametime" {
                res.arg_i64 = w.age;
                format(buf, "Current gametime: ", w.age);
            } else if qmode == "day" {
                let day_num = w.age / 24000;
                res.arg_i64 = day_num;
                format(buf, "Current day: ", day_num);
            } else {
                res.arg_i64 = w.daytime;
                format(buf, "Current daytime: ", w.daytime);
            }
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
        if !check_perm_level(sender, is_console, perms, "weather", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "weather"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /weather <clear|rain|thunder> [seconds]");
            return true;
        }
        var custom_ticks: i32 = -1;
        if nargs >= 2 {
            let secs, ok_s = parse_strict_i64(args.tokens[2]);
            if !ok_s || secs < 1 || secs > 86400 {
                res.ok = false;
                set_out(res, "Weather duration must be between 1 and 86400 seconds");
                return true;
            }
            custom_ticks = (secs * 20) as i32;
        }
        let mode = lower_copy32(args.tokens[1]);
        if mode == "clear" || mode == "sun" || mode == "sunny" {
            let dur = if custom_ticks > 0 { custom_ticks } else { 12000 };
            weather::set_phase(w.weather_state, weather::Phase.Clear, dur);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 0;
            set_out(res, "Weather set to clear");
        } else if mode == "rain" || mode == "rainy" {
            let dur = if custom_ticks > 0 { custom_ticks } else { 6000 };
            weather::set_phase(w.weather_state, weather::Phase.Rain, dur);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 1;
            set_out(res, "Weather set to rain");
        } else if mode == "thunder" || mode == "storm" || mode == "thunderstorm" {
            let dur = if custom_ticks > 0 { custom_ticks } else { 4000 };
            weather::set_phase(w.weather_state, weather::Phase.Thunder, dur);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 2;
            set_out(res, "Weather set to thunder");
        } else {
            res.ok = false;
            set_out(res, "Usage: /weather <clear|rain|thunder> [seconds]");
        }
        return true;
    }

    // --- /gamerule [rule] [value] ---------------------------------------------------
    if cmd == "gamerule" {
        if !check_perm_level(sender, is_console, perms, "gamerule", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "gamerule"); return true; }
        if nargs == 0 {
            var buf: u8[>..] = [];
            buf.append("Gamerules: ");
            for i in GAMERULE_COUNT {
                if i > 0 { buf.append(", "); }
                buf.append(gamerule_name_at(i));
            }
            set_out(res, buf);
            return true;
        }
        let ridx = find_gamerule_index(args.tokens[1]);
        if ridx < 0 {
            res.ok = false;
            set_out(res, "Unknown gamerule");
            return true;
        }
        let canon_name = gamerule_name_at(ridx);
        if nargs == 1 {
            var val_s: u8[>..] = [];
            format_gamerule_value(g_gamerules, ridx, val_s);
            res.arg_i32 = if gamerule_is_int(ridx) {
                gamerule_get_int(g_gamerules, ridx)
            } else if gamerule_get_bool(g_gamerules, ridx) {
                1
            } else {
                0
            };
            var buf: u8[>..] = [];
            format(buf, "Gamerule ", canon_name, " is currently set to: ", val_s);
            set_out(res, buf);
            return true;
        }
        if gamerule_is_int(ridx) {
            let n, ok_n = parse_strict_i64(args.tokens[2]);
            if !ok_n || n < 0 || n > 1000000 {
                res.ok = false;
                set_out(res, "Gamerule expects a non-negative integer value");
                return true;
            }
            let _ = gamerule_set_int(g_gamerules, ridx, n as i32);
            res.arg_i32 = n as i32;
        } else {
            let b, ok_b = parse_bool_strict(args.tokens[2]);
            if !ok_b {
                res.ok = false;
                set_out(res, "Gamerule expects true or false");
                return true;
            }
            let _ = gamerule_set_bool(g_gamerules, ridx, b);
            sync_gamerule_to_world(g_gamerules, w, ridx);
            res.arg_i32 = if b { 1 } else { 0 };
        }
        res.action = CommandActionKind.GameRuleChange;
        set_extra(res, canon_name);
        var val_s: u8[>..] = [];
        format_gamerule_value(g_gamerules, ridx, val_s);
        var buf: u8[>..] = [];
        format(buf, "Gamerule ", canon_name, " is now set to: ", val_s);
        set_out(res, buf);
        return true;
    }

    // --- /seed ----------------------------------------------------------------------
    if cmd == "seed" {
        if !check_perm_level(sender, is_console, perms, "seed", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "seed"); return true; }
        res.arg_i64 = w.seed;
        var buf: u8[>..] = [];
        format(buf, "Seed: [", w.seed, "]");
        set_out(res, buf);
        return true;
    }

    // --- /difficulty [peaceful|easy|normal|hard] ------------------------------------
    if cmd == "difficulty" {
        if !check_perm_level(sender, is_console, perms, "difficulty", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "difficulty"); return true; }
        if nargs == 0 {
            res.arg_i32 = w.difficulty;
            var buf: u8[>..] = [];
            format(buf, "The difficulty is ", difficulty_name(w.difficulty));
            set_out(res, buf);
            return true;
        }
        let d, ok_d = parse_difficulty(args.tokens[1]);
        if !ok_d {
            res.ok = false;
            set_out(res, "Usage: /difficulty [peaceful|easy|normal|hard]");
            return true;
        }
        w.difficulty = d;
        res.action = CommandActionKind.DifficultyChange;
        res.arg_i32 = d;
        var buf: u8[>..] = [];
        format(buf, "The difficulty has been set to ", difficulty_name(d));
        set_out(res, buf);
        return true;
    }

    // --- /summon --------------------------------------------------------------------
    if cmd == "summon" {
        if !check_perm_level(sender, is_console, perms, "summon", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "summon"); return true; }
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
            let nx, ox = parse_coord_f64_centered(args.tokens[2], sx);
            let ny, oy = parse_coord_f64(args.tokens[3], sy);
            let nz, oz = parse_coord_f64_centered(args.tokens[4], sz);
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
        set_target(res, short_name);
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
