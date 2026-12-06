// World manipulation commands (/time, /weather, /gamerule, /seed, /difficulty, /summon,
// /fillbiome, /locate, /loot; delegates block & tick commands to cmd_world_blocks).
namespace command;

import std;
import gameplay.blocks;
import gameplay.permission;
import world.chunk;
import world.world;
import world.weather;
import entity.player;
import entity.mob;
import command.parser.parser;
import command.selector.selector;
import command.state.gamerule;
import command.handlers.world_blocks;

var g_cmd_world_lower: u8[>..] = [];
var g_cmd_world_check: u8[>..] = [];
var g_cmd_world_canon: u8[>..] = [];
var g_cmd_world_buf:   u8[>..] = [];
var g_cmd_world_p0:    u8[>..] = [];

fn world_is_resloc_char(ch: u8) -> bool {
    return (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_' || ch == '.' || ch == '/' || ch == '-';
}

// Normalizes a resource location (with optional leading `#` tag prefix) to `minecraft:<path>`.
fn normalize_world_resloc(raw: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if raw.len == 0 || raw.len > 118 { return false; }
    var start: i64 = 0;
    if raw[0] == '#' {
        start = 1;
        if start >= raw.len { return false; }
    }
    g_cmd_world_lower.clear();
    var colon_idx: i64 = -1;
    for i in start..raw.len {
        var c = raw[i];
        if c >= 'A' && c <= 'Z' { c += 32; }
        if c == ':' {
            if colon_idx >= 0 { return false; }
            colon_idx = g_cmd_world_lower.len;
        }
        g_cmd_world_lower.push(c);
    }
    var path_start: i64 = 0;
    if colon_idx >= 0 {
        if colon_idx == 0 || colon_idx + 1 >= g_cmd_world_lower.len { return false; }
        for i in colon_idx {
            let c = g_cmd_world_lower[i];
            if !((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.') {
                return false;
            }
        }
        path_start = colon_idx + 1;
    }
    var prev_dot = false;
    for i in path_start..g_cmd_world_lower.len {
        let c = g_cmd_world_lower[i];
        if !world_is_resloc_char(c) { return false; }
        if c == '.' && prev_dot { return false; }
        prev_dot = c == '.';
    }
    if colon_idx < 0 {
        out.append("minecraft:");
    }
    out.append(g_cmd_world_lower);
    return out.len <= 128;
}

fn resolve_world_biome_id(tok: const u8[:], out_name: u8[>..]&) -> u8, bool {
    if !normalize_world_resloc(tok, out_name) { return 0, false; }
    let bid = blocks::biome_id_by_name(out_name);
    g_cmd_world_check.clear();
    blocks::append_biome_name(bid, g_cmd_world_check);
    if g_cmd_world_check != out_name { return 0, false; }
    return bid, true;
}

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
            g_cmd_world_buf.clear();
            format(g_cmd_world_buf, "Current daytime: ", w.daytime);
            res.arg_i64 = w.daytime;
            set_out(res, g_cmd_world_buf);
            g_cmd_world_p0.clear();
            format(g_cmd_world_p0, w.daytime);
            set_i18n1(res, "commands.time.query.daytime", g_cmd_world_p0);
            return true;
        }
        let sub = lower_copy32(args.tokens[1]);
        if sub == "query" {
            var qmode: u8[..32] = "daytime";
            if nargs >= 2 { qmode = lower_copy32(args.tokens[2]); }
            g_cmd_world_buf.clear();
            g_cmd_world_p0.clear();
            if qmode == "gametime" {
                res.arg_i64 = w.age;
                format(g_cmd_world_buf, "Current gametime: ", w.age);
                format(g_cmd_world_p0, w.age);
                set_i18n1(res, "commands.time.query.gametime", g_cmd_world_p0);
            } else if qmode == "day" {
                let day_num = w.age / 24000;
                res.arg_i64 = day_num;
                format(g_cmd_world_buf, "Current day: ", day_num);
                format(g_cmd_world_p0, day_num);
                set_i18n1(res, "commands.time.query.day", g_cmd_world_p0);
            } else {
                res.arg_i64 = w.daytime;
                format(g_cmd_world_buf, "Current daytime: ", w.daytime);
                format(g_cmd_world_p0, w.daytime);
                set_i18n1(res, "commands.time.query.daytime", g_cmd_world_p0);
            }
            set_out(res, g_cmd_world_buf);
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
            let base_mod = w.daytime % 24000;
            let delta_mod = delta % 24000;
            var next = (base_mod + delta_mod) % 24000;
            if next < 0 { next += 24000; }
            w.daytime = next;
            res.action = CommandActionKind.SetTime;
            res.arg_i64 = w.daytime;
            g_cmd_world_buf.clear();
            format(g_cmd_world_buf, "Time is now ", w.daytime);
            set_out(res, g_cmd_world_buf);
            g_cmd_world_p0.clear();
            format(g_cmd_world_p0, delta);
            set_i18n1(res, "commands.time.added", g_cmd_world_p0);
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
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "Set time to ", w.daytime);
        set_out(res, g_cmd_world_buf);
        g_cmd_world_p0.clear();
        format(g_cmd_world_p0, w.daytime);
        set_i18n1(res, "commands.time.set", g_cmd_world_p0);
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
            set_i18n0(res, "commands.weather.clear");
        } else if mode == "rain" || mode == "rainy" {
            let dur = if custom_ticks > 0 { custom_ticks } else { 6000 };
            weather::set_phase(w.weather_state, weather::Phase.Rain, dur);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 1;
            set_out(res, "Weather set to rain");
            set_i18n0(res, "commands.weather.rain");
        } else if mode == "thunder" || mode == "storm" || mode == "thunderstorm" {
            let dur = if custom_ticks > 0 { custom_ticks } else { 4000 };
            weather::set_phase(w.weather_state, weather::Phase.Thunder, dur);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 2;
            set_out(res, "Weather set to thunder");
            set_i18n0(res, "commands.weather.thunder");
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
            g_cmd_world_buf.clear();
            g_cmd_world_buf.append("Gamerules: ");
            for i in GAMERULE_COUNT {
                if i > 0 { g_cmd_world_buf.append(", "); }
                g_cmd_world_buf.append(gamerule_name_at(i));
            }
            set_out(res, g_cmd_world_buf);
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
            g_cmd_world_p0.clear();
            format_gamerule_value(g_gamerules, ridx, g_cmd_world_p0);
            res.arg_i32 = if gamerule_is_int(ridx) {
                gamerule_get_int(g_gamerules, ridx)
            } else if gamerule_get_bool(g_gamerules, ridx) {
                1
            } else {
                0
            };
            g_cmd_world_buf.clear();
            format(g_cmd_world_buf, "Gamerule ", canon_name, " is currently set to: ", g_cmd_world_p0);
            set_out(res, g_cmd_world_buf);
            return true;
        }
        if gamerule_is_int(ridx) {
            let n, ok_n = parse_strict_i64(args.tokens[2]);
            let min_val: i64 = if ridx == GAMERULE_IDX_FIRE_SPREAD_RADIUS { -1 } else { 0 };
            if ok_n {
                if n < min_val || n > 1000000 || !gamerule_set_int(g_gamerules, ridx, n as i32) {
                    res.ok = false;
                    set_out(
                        res,
                        if min_val < 0 {
                            "Gamerule expects an integer value >= -1"
                        } else {
                            "Gamerule expects a non-negative integer value"
                        },
                    );
                    return true;
                }
                sync_gamerule_to_world(g_gamerules, w, ridx);
                res.arg_i32 = n as i32;
            } else if ridx == GAMERULE_IDX_FIRE_SPREAD_RADIUS && is_legacy_do_fire_tick_alias(args.tokens[1]) {
                let b, ok_b = parse_bool_strict(args.tokens[2]);
                if !ok_b {
                    res.ok = false;
                    set_out(res, "Gamerule expects an integer value >= -1");
                    return true;
                }
                let mapped: i32 = if b { FIRE_SPREAD_RADIUS_DEFAULT } else { 0 };
                let _ = gamerule_set_int(g_gamerules, ridx, mapped);
                sync_gamerule_to_world(g_gamerules, w, ridx);
                res.arg_i32 = mapped;
            } else {
                res.ok = false;
                set_out(
                    res,
                    if min_val < 0 {
                        "Gamerule expects an integer value >= -1"
                    } else {
                        "Gamerule expects a non-negative integer value"
                    },
                );
                return true;
            }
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
        g_cmd_world_p0.clear();
        format_gamerule_value(g_gamerules, ridx, g_cmd_world_p0);
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "Gamerule ", canon_name, " is now set to: ", g_cmd_world_p0);
        set_out(res, g_cmd_world_buf);
        set_i18n2(res, "commands.gamerule.success", canon_name, g_cmd_world_p0);
        return true;
    }

    // --- /seed ----------------------------------------------------------------------
    if cmd == "seed" {
        if !check_perm_level(sender, is_console, perms, "seed", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "seed"); return true; }
        res.arg_i64 = w.seed;
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "Seed: [", w.seed, "]");
        set_out(res, g_cmd_world_buf);
        g_cmd_world_p0.clear();
        format(g_cmd_world_p0, w.seed);
        set_i18n1(res, "commands.seed.success", g_cmd_world_p0);
        return true;
    }

    // --- /difficulty [peaceful|easy|normal|hard] ------------------------------------
    if cmd == "difficulty" {
        if !check_perm_level(sender, is_console, perms, "difficulty", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "difficulty"); return true; }
        if nargs == 0 {
            res.arg_i32 = w.difficulty;
            g_cmd_world_buf.clear();
            format(g_cmd_world_buf, "The difficulty is ", difficulty_name(w.difficulty));
            set_out(res, g_cmd_world_buf);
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
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "The difficulty has been set to ", difficulty_name(d));
        set_out(res, g_cmd_world_buf);
        set_i18n1(res, "commands.difficulty.success", difficulty_name(d));
        return true;
    }

    // --- /summon --------------------------------------------------------------------
    if cmd == "summon" {
        if !check_perm_level(sender, is_console, perms, "summon", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "summon"); return true; }
        if nargs < 1 {
            res.ok = false;
            set_out(res, "Usage: /summon <mob> [x y z]");
            return true;
        }
        let sum_tok = lower_copy32(args.tokens[1]);
        if sum_tok == "falling_block" || sum_tok == "minecraft:falling_block" {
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
            res.dim = sender_dim(pmgr, sender);
            res.block_id = blocks::SAND;
            res.arg_i32 = blocks::SAND;
            set_target(res, "falling_block");
            set_extra(res, "minecraft:falling_block");
            set_out(res, "Summoned minecraft:falling_block");
            set_i18n0(res, "commands.summon.success");
            return true;
        }
        let vid, ok_ent = mob::resolve_vanilla_entity_id(args.tokens[1]);
        if !ok_ent {
            res.ok = false;
            g_cmd_world_buf.clear();
            format(g_cmd_world_buf, "Unknown entity '", args.tokens[1], "'");
            set_out(res, g_cmd_world_buf);
            return true;
        }
        if !mob::is_vanilla_entity_summonable(vid) {
            res.ok = false;
            set_out(res, "Unable to summon entity");
            set_i18n0(res, "commands.summon.failed");
            return true;
        }
        let short_name = mob::vanilla_entity_short_name(vid);
        if w.difficulty <= 0 && mob::is_vanilla_entity_hostile(vid) {
            res.ok = false;
            g_cmd_world_buf.clear();
            format(g_cmd_world_buf, "Cannot summon hostile mob '", short_name, "' in Peaceful difficulty");
            set_out(res, g_cmd_world_buf);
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
        res.arg_i32 = vid;
        res.fx = sx;
        res.fy = sy;
        res.fz = sz;
        res.dim = sender_dim(pmgr, sender);
        set_target(res, short_name);
        g_cmd_world_p0.clear();
        format(g_cmd_world_p0, "minecraft:", short_name);
        set_extra(res, g_cmd_world_p0);
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "Summoned ", short_name);
        set_out(res, g_cmd_world_buf);
        set_i18n0(res, "commands.summon.success");
        return true;
    }

    // --- /fillbiome <x1> <y1> <z1> <x2> <y2> <z2> <biome> [replace <filter>] -------
    if cmd == "fillbiome" {
        if !check_perm_level(sender, is_console, perms, "fillbiome", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "fillbiome"); return true; }
        if nargs < 7 {
            res.ok = false;
            set_out(res, "Usage: /fillbiome <x1> <y1> <z1> <x2> <y2> <z2> <biome> [replace <filter>]");
            return true;
        }
        let sx, sy, sz = sender_pos(pmgr, sender);
        let x1, ox1 = parse_coord_int(args.tokens[1], sx);
        let y1, oy1 = parse_coord_int(args.tokens[2], sy);
        let z1, oz1 = parse_coord_int(args.tokens[3], sz);
        let x2, ox2 = parse_coord_int(args.tokens[4], sx);
        let y2, oy2 = parse_coord_int(args.tokens[5], sy);
        let z2, oz2 = parse_coord_int(args.tokens[6], sz);
        if !ox1 || !oy1 || !oz1 || !ox2 || !oy2 || !oz2 {
            res.ok = false;
            set_out(res, "Invalid coordinates for /fillbiome");
            return true;
        }
        g_cmd_world_canon.clear();
        let biome_id, ok_b = resolve_world_biome_id(args.tokens[7], g_cmd_world_canon);
        if !ok_b {
            res.ok = false;
            set_out(res, "Unknown biome");
            return true;
        }
        let dim = sender_dim(pmgr, sender);
        let dim_min_y = if dim == world::DIM_NETHER || dim == world::DIM_END { 0 } else { chunk::MIN_Y };
        let dim_max_y = if dim == world::DIM_NETHER { 127 } else if dim == world::DIM_END { 255 } else { chunk::MAX_Y };
        let min_x = min(x1, x2);
        let max_x = max(x1, x2);
        let min_y = max(min(y1, y2), dim_min_y);
        let max_y = min(max(y1, y2), dim_max_y);
        let min_z = min(z1, z2);
        let max_z = max(z1, z2);
        if min_y > max_y {
            res.ok = false;
            set_out(res, "Y range out of world bounds");
            return true;
        }
        let sx_len = (max_x as i64) - min_x + 1;
        let sy_len = (max_y as i64) - min_y + 1;
        let sz_len = (max_z as i64) - min_z + 1;
        if sx_len > 32768 || sy_len > 32768 || sz_len > 32768 || sx_len * sy_len > 32768 || sx_len * sy_len * sz_len > 32768 {
            res.ok = false;
            set_out(res, "Too many blocks in the specified area (max 32768)");
            return true;
        }
        var changed: i32 = 0;
        var bz = min_z;
        while bz <= max_z {
            let cz = world::floor_div16(bz);
            let lz = bz - cz * 16;
            var bx = min_x;
            while bx <= max_x {
                let cx = world::floor_div16(bx);
                let lx = bx - cx * 16;
                let cidx = world::ensure_chunk_dim(w, dim, cx, cz);
                var by = min_y;
                while by <= max_y {
                    chunk::set_biome_3d(w.chunks[cidx], lx, by, lz, biome_id);
                    changed++;
                    by += 4;
                }
                bx += 4;
            }
            bz += 4;
        }
        res.dim = dim;
        res.arg_i32 = changed;
        set_extra(res, g_cmd_world_canon);
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "Changed ", changed, " biome entries to ", g_cmd_world_canon);
        set_out(res, g_cmd_world_buf);
        return true;
    }

    // --- /locate <structure|biome|poi> <id> ----------------------------------------
    if cmd == "locate" {
        if !check_perm_level(sender, is_console, perms, "locate", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "locate"); return true; }
        if nargs < 2 {
            res.ok = false;
            set_out(res, "Usage: /locate <structure|biome|poi> <id>");
            return true;
        }
        let kind = lower_copy32(args.tokens[1]);
        if kind != "structure" && kind != "biome" && kind != "poi" {
            res.ok = false;
            set_out(res, "Usage: /locate <structure|biome|poi> <id>");
            return true;
        }
        g_cmd_world_canon.clear();
        if kind == "biome" {
            let target_bid, ok_b = resolve_world_biome_id(args.tokens[2], g_cmd_world_canon);
            if !ok_b {
                res.ok = false;
                set_out(res, "Unknown biome");
                return true;
            }
            let sx, _, sz = sender_pos(pmgr, sender);
            let scx = world::floor_div16(sx as i32);
            let scz = world::floor_div16(sz as i32);
            let loc_dim = sender_dim(pmgr, sender);
            var found = false;
            var best_dist_sq: i64 = 257;
            var fx:           i32 = sx as i32;
            var fz:           i32 = sz as i32;
            for i in w.chunks.len {
                let c .= w.chunks[i];
                if c.dim != loc_dim { continue; }
                let dx: i64 = (c.cx as i64) - scx;
                let dz: i64 = (c.cz as i64) - scz;
                if dx < -16 || dx > 16 || dz < -16 || dz > 16 { continue; }
                let dist_sq = dx * dx + dz * dz;
                if dist_sq > 256 || dist_sq >= best_dist_sq { continue; }
                if chunk::get_biome(c, 8, 8) == target_bid {
                    best_dist_sq = dist_sq;
                    fx = c.cx * 16 + 8;
                    fz = c.cz * 16 + 8;
                    found = true;
                    if dist_sq == 0 { break; }
                }
            }
            res.dim = loc_dim;
            set_extra(res, g_cmd_world_canon);
            g_cmd_world_buf.clear();
            if found {
                format(g_cmd_world_buf, "The nearest ", g_cmd_world_canon, " is at [", fx, ", ~, ", fz, "]");
            } else {
                res.ok = false;
                format(g_cmd_world_buf, "Could not find a biome of type \"", g_cmd_world_canon, "\" within reasonable distance");
            }
            set_out(res, g_cmd_world_buf);
            return true;
        }
        if !normalize_world_resloc(args.tokens[2], g_cmd_world_canon) {
            res.ok = false;
            set_out(res, "Invalid resource location");
            return true;
        }
        let sx, _, sz = sender_pos(pmgr, sender);
        res.dim = sender_dim(pmgr, sender);
        set_extra(res, g_cmd_world_canon);
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "The nearest ", g_cmd_world_canon, " is at [", sx as i32, ", ~, ", sz as i32, "] (0 blocks away)");
        set_out(res, g_cmd_world_buf);
        return true;
    }

    // --- /loot <give|spawn|insert|replace> ... loot <loot_table> -------------------
    if cmd == "loot" {
        if !check_perm_level(sender, is_console, perms, "loot", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "loot"); return true; }
        if nargs < 4 {
            res.ok = false;
            set_out(res, "Usage: /loot <give|spawn|insert|replace> ... loot <loot_table>");
            return true;
        }
        let target_mode = lower_copy32(args.tokens[1]);
        if target_mode != "give" && target_mode != "spawn" && target_mode != "insert" && target_mode != "replace" {
            res.ok = false;
            set_out(res, "Usage: /loot <give|spawn|insert|replace> ... loot <loot_table>");
            return true;
        }
        var table_idx: i64 = -1;
        var ti:        i64 = 2;
        while ti < nargs {
            let kw = lower_copy32(args.tokens[ti]);
            if kw == "loot" || kw == "fish" {
                table_idx = ti + 1;
                break;
            }
            ti++;
        }
        if table_idx < 0 || table_idx > nargs {
            res.ok = false;
            set_out(res, "Missing loot table source");
            return true;
        }
        g_cmd_world_canon.clear();
        if !normalize_world_resloc(args.tokens[table_idx], g_cmd_world_canon) {
            res.ok = false;
            set_out(res, "Invalid loot table ID");
            return true;
        }
        if target_mode == "give" {
            let targets, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
            if !ok_sel || targets.indices.len == 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return true;
            }
            let first_p = targets.indices[0];
            set_target(res, pmgr.players[first_p].username);
        }
        set_extra(res, g_cmd_world_canon);
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "Dropped 0 item(s) from ", g_cmd_world_canon);
        set_out(res, g_cmd_world_buf);
        return true;
    }

    return dispatch_world_blocks(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}
