// World manipulation commands (/time, /weather, /gamerule, /seed, /difficulty, /summon,
// /fillbiome, /locate, /loot; delegates block & tick commands to cmd_world_blocks).
namespace command;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import gameplay.enchant;
import gameplay.loot;
import gameplay.container;
import gameplay.permission;
import world.chunk;
import world.world;
import world.weather;
import entity.player;
import entity.mob;
import command.parser.parser;
import command.selector.selector;
import command.state.gamerule;
import command.handlers.player_inv;
import command.handlers.world_blocks;

var g_cmd_world_lower: u8[>..]              = [];
var g_cmd_world_check: u8[>..]              = [];
var g_cmd_world_canon: u8[>..]              = [];
var g_cmd_world_buf:   u8[>..]              = [];
var g_cmd_world_p0:    u8[>..]              = [];
var g_cmd_loot_drops:  item::ItemStack[>..] = [];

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

fn loot_has_prefix(s: const u8[:], pfx: const u8[:]) -> bool {
    if s.len < pfx.len { return false; }
    for i in pfx.len {
        if s[i] != pfx[i] { return false; }
    }
    return true;
}

fn is_loot_container_block(blk: u16) -> bool {
    if blocks::is_air_like(blk) { return false; }
    g_cmd_world_check.clear();
    blocks::append_name(blk, g_cmd_world_check);
    if g_cmd_world_check == "minecraft:chest"
        || g_cmd_world_check == "minecraft:trapped_chest"
        || g_cmd_world_check == "minecraft:barrel"
        || g_cmd_world_check == "minecraft:hopper"
        || g_cmd_world_check == "minecraft:dispenser"
        || g_cmd_world_check == "minecraft:dropper"
        || g_cmd_world_check == "minecraft:furnace"
        || g_cmd_world_check == "minecraft:blast_furnace"
        || g_cmd_world_check == "minecraft:smoker"
        || g_cmd_world_check == "minecraft:brewing_stand"
        || g_cmd_world_check == "minecraft:chiseled_bookshelf"
        || g_cmd_world_check == "minecraft:decorated_pot"
        || g_cmd_world_check == "minecraft:crafter" {
        return true;
    }
    return item::has_suffix(g_cmd_world_check, "shulker_box");
}

fn resolve_chest_loot_kind(path: const u8[:]) -> i32 {
    if path == "desert_pyramid" { return container::STRUCT_CHEST_DESERT_PYRAMID; }
    if path == "jungle_temple" || path == "jungle_temple_dispenser" { return container::STRUCT_CHEST_JUNGLE_TEMPLE; }
    if path == "simple_dungeon" || path == "dungeon" { return container::STRUCT_CHEST_DUNGEON; }
    if path == "abandoned_mineshaft" { return container::STRUCT_CHEST_MINESHAFT; }
    if path == "nether_bridge" { return container::STRUCT_CHEST_NETHER_FORTRESS; }
    if path == "end_city_treasure" { return container::STRUCT_CHEST_END_CITY; }
    if loot_has_prefix(path, "village/") { return container::STRUCT_CHEST_VILLAGE; }
    if loot_has_prefix(path, "stronghold_") { return container::STRUCT_CHEST_STRONGHOLD; }
    if loot_has_prefix(path, "bastion_") { return container::STRUCT_CHEST_BASTION; }
    if loot_has_prefix(path, "ancient_city") { return container::STRUCT_CHEST_ANCIENT_CITY; }
    if loot_has_prefix(path, "trial_chambers/") { return container::STRUCT_CHEST_TRIAL_CHAMBER; }
    if loot_has_prefix(path, "shipwreck_") || loot_has_prefix(path, "underwater_ruin_") || path == "buried_treasure" {
        return container::STRUCT_CHEST_SHIPWRECK;
    }
    return container::STRUCT_CHEST_DUNGEON;
}

fn eval_fishing_loot(r: rng&, luck: i32, out_drops: item::ItemStack[>..]&) {
    let clamped_luck = if luck < -10 { -10 } else if luck > 10 { 10 } else { luck };
    var treasure_bps: i32 = 500 + clamped_luck * 200;
    var junk_bps:     i32 = 1000 - clamped_luck * 200;
    if treasure_bps < 0 { treasure_bps = 0; }
    if junk_bps < 0 { junk_bps = 0; }
    let roll = r.rand_int(10000) as i32;
    var iid: u16 = item::ITEM_AIR;
    if roll < treasure_bps {
        let pick = r.rand_int(6) as i32;
        if pick == 0 { iid = item::id_by_name("minecraft:bow"); }
        else if pick == 1 { iid = item::id_by_name("minecraft:enchanted_book"); }
        else if pick == 2 { iid = item::id_by_name("minecraft:fishing_rod"); }
        else if pick == 3 { iid = item::id_by_name("minecraft:name_tag"); }
        else if pick == 4 { iid = item::id_by_name("minecraft:nautilus_shell"); }
        else { iid = item::id_by_name("minecraft:saddle"); }
    } else if roll < treasure_bps + junk_bps {
        let pick = r.rand_int(10) as i32;
        if pick == 0 { iid = item::id_by_name("minecraft:lily_pad"); }
        else if pick == 1 { iid = item::id_by_name("minecraft:bowl"); }
        else if pick == 2 { iid = item::id_by_name("minecraft:leather"); }
        else if pick == 3 { iid = item::id_by_name("minecraft:leather_boots"); }
        else if pick == 4 { iid = item::id_by_name("minecraft:rotten_flesh"); }
        else if pick == 5 { iid = item::id_by_name("minecraft:stick"); }
        else if pick == 6 { iid = item::id_by_name("minecraft:string"); }
        else if pick == 7 { iid = item::id_by_name("minecraft:bone"); }
        else if pick == 8 { iid = item::id_by_name("minecraft:ink_sac"); }
        else { iid = item::id_by_name("minecraft:tripwire_hook"); }
    } else {
        let froll = r.rand_int(100) as i32;
        if froll < 60 { iid = item::id_by_name("minecraft:cod"); }
        else if froll < 85 { iid = item::id_by_name("minecraft:salmon"); }
        else if froll < 98 { iid = item::id_by_name("minecraft:pufferfish"); }
        else { iid = item::id_by_name("minecraft:tropical_fish"); }
    }
    if iid != item::ITEM_AIR {
        out_drops.push(item::ItemStack { item_id: iid, count: 1 });
    }
}

fn eval_loot_table_id(canon_id: const u8[:], w: world::World&, luck: i32, out_drops: item::ItemStack[>..]&) -> bool {
    let path = strip_minecraft_prefix(canon_id);
    if loot_has_prefix(path, "chests/") {
        let kind = resolve_chest_loot_kind(path[7..]);
        var chest_rng: u64 = (w.seed as! u64)
            ^ ((w.age as! u64) * 0x9E3779B97F4A7C15)
            ^ ((w.rng_state.rand_int(1000000000) as u64) * 0xBF58476D1CE4E5B9);
        if chest_rng == 0 { chest_rng = 0xCAFEBABE12345678; }
        let num_stacks = container::loot_rng_range(chest_rng, 4, 9);
        for _ in num_stacks {
            let st = container::roll_structure_loot_item(kind, chest_rng);
            if !item::is_empty(st) {
                out_drops.push(st);
            }
        }
        return true;
    }
    if loot_has_prefix(path, "blocks/") {
        g_cmd_world_check.clear();
        g_cmd_world_check.append("minecraft:");
        g_cmd_world_check.append(path[7..]);
        let bid = blocks::id_by_name(g_cmd_world_check);
        if bid == blocks::AIR { return false; }
        let _ = loot::eval_block_loot_with_tool(bid, false, false, 0, w.rng_state, out_drops);
        return true;
    }
    if loot_has_prefix(path, "entities/") {
        let mname = path[9..];
        let kid = loot::mob_kind_from_name(mname);
        if kid < 0 { return false; }
        let _ = loot::eval_mob_loot_all(kid as u8, w.rng_state, out_drops);
        return true;
    }
    if loot_has_prefix(path, "gameplay/fishing") {
        eval_fishing_loot(w.rng_state, luck, out_drops);
        return true;
    }
    let bid_fb = blocks::id_by_name(canon_id);
    if bid_fb != blocks::AIR {
        let _ = loot::eval_block_loot_with_tool(bid_fb, false, false, 0, w.rng_state, out_drops);
        return true;
    }
    let kid_fb = loot::mob_kind_from_name(path);
    if kid_fb >= 0 {
        let _ = loot::eval_mob_loot_all(kid_fb as u8, w.rng_state, out_drops);
        return true;
    }
    return false;
}

fn extract_kill_entity_type(tok: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if tok.len == 0 { return false; }
    let lc = lower_copy96(tok);
    if lc[0] == '@' {
        var i: i64 = 0;
        while i + 5 <= lc.len {
            if lc[i] == 't' && lc[i + 1] == 'y' && lc[i + 2] == 'p' && lc[i + 3] == 'e' && lc[i + 4] == '=' {
                var pos = i + 5;
                if pos < lc.len && lc[pos] == '!' { return false; }
                let start = pos;
                while pos < lc.len && lc[pos] != ',' && lc[pos] != ']' { pos++; }
                if pos > start {
                    let raw_t = strip_minecraft_prefix(lc[start..pos]);
                    out.append(raw_t);
                    return out.len > 0;
                }
                return false;
            }
            i++;
        }
        return false;
    }
    let bare = strip_minecraft_prefix(lc);
    if bare.len == 0 { return false; }
    out.append(bare);
    return true;
}

fn resolve_loot_tool_context(
    tok:    const u8[:],
    sender: const u8[:],
    pmgr:   player::Manager&,
) -> u16, bool, i32, i32, bool {
    let lc = lower_copy96(tok);
    if lc == "mainhand" || lc == "offhand" {
        let sidx = find_player_ci(pmgr, sender);
        if sidx < 0 { return item::ITEM_AIR, false, 0, 0, true; }
        let slot: i64 = if lc == "offhand" { player::SLOT_OFFHAND } else { pmgr.players[sidx].selected_slot };
        let st = if lc == "offhand" {
            player::offhand_item(pmgr.players[sidx])
        } else {
            player::held_item(pmgr.players[sidx])
        };
        if st.item_id == item::ITEM_AIR || st.count == 0 {
            return item::ITEM_AIR, false, 0, 0, true;
        }
        var es = get_slot_enchants(pmgr.players[sidx].entity_id, slot, st.item_id);
        let silk = enchant::has_enchant(es, enchant::ENCH_SILK_TOUCH);
        let fort = enchant::get_level(es, enchant::ENCH_FORTUNE) as i32;
        let luck = enchant::get_level(es, enchant::ENCH_LUCK_OF_THE_SEA) as i32;
        return st.item_id, silk, fort, luck, true;
    }
    let iid = item::id_by_name(strip_item_components(lc));
    if iid == item::ITEM_AIR {
        return item::ITEM_AIR, false, 0, 0, false;
    }
    return iid, false, 0, 0, true;
}

fn resolve_world_biome_id(tok: const u8[:], out_name: u8[>..]&) -> u8, bool {
    if !normalize_world_resloc(tok, out_name) { return 0, false; }
    let bid = blocks::biome_id_by_name(out_name);
    g_cmd_world_check.clear();
    blocks::append_biome_name(bid, g_cmd_world_check);
    if g_cmd_world_check != out_name { return 0, false; }
    return bid, true;
}

const CMDWLD_MAX_I64:           i64 = 9223372036854775807;
const CMDWLD_MAX_WEATHER_TICKS: i64 = 1728000; // 86400s * 20 ticks/s

fn cmdwld_norm_daytime(t: i64) -> i64 {
    var m = t % 24000;
    if m < 0 { m += 24000; }
    return m;
}

fn cmdwld_parse_time_amount(tok: const u8[:], allow_negative: bool) -> i64, bool {
    if tok.len == 0 { return 0, false; }
    var mult: i64 = 1;
    var num_end = tok.len;
    let last = tok[tok.len - 1];
    if last == 'd' || last == 'D' {
        mult = 24000;
        num_end = tok.len - 1;
    } else if last == 's' || last == 'S' {
        mult = 20;
        num_end = tok.len - 1;
    } else if last == 't' || last == 'T' {
        mult = 1;
        num_end = tok.len - 1;
    }
    if num_end == 0 { return 0, false; }
    let n, ok = parse_strict_i64(tok[0..num_end]);
    if !ok { return 0, false; }
    if !allow_negative && n < 0 { return 0, false; }
    let max_n = CMDWLD_MAX_I64 / mult;
    if n > max_n || n < -max_n { return 0, false; }
    return n * mult, true;
}

fn cmdwld_parse_weather_ticks(tok: const u8[:]) -> i32, bool {
    if tok.len == 0 { return 0, false; }
    var mult: i64 = 20;
    var num_end = tok.len;
    let last = tok[tok.len - 1];
    if last == 'd' || last == 'D' {
        mult = 24000;
        num_end = tok.len - 1;
    } else if last == 's' || last == 'S' {
        mult = 20;
        num_end = tok.len - 1;
    } else if last == 't' || last == 'T' {
        mult = 1;
        num_end = tok.len - 1;
    }
    if num_end == 0 { return 0, false; }
    let n, ok = parse_strict_i64(tok[0..num_end]);
    if !ok || n < 1 { return 0, false; }
    let max_n = CMDWLD_MAX_WEATHER_TICKS / mult;
    if n > max_n { return 0, false; }
    return (n * mult) as i32, true;
}

fn cmdwld_dim_y_bounds(dim: i32) -> i32, i32, bool {
    if dim == world::DIM_OVERWORLD { return chunk::MIN_Y, chunk::MAX_Y, true; }
    if dim == world::DIM_NETHER { return 0, 127, true; }
    if dim == world::DIM_END { return 0, 255, true; }
    return 0, 0, false;
}

fn cmdwld_is_finite_coord(v: f64) -> bool {
    // NaN fails ordered comparisons; +/-Inf and out-of-world values fail range bounds.
    return v >= -MAX_COORD_F64 && v <= MAX_COORD_F64;
}

fn cmdwld_validate_entity_pos(dim: i32, x: f64, y: f64, z: f64, block_aligned_y: bool) -> bool {
    if !cmdwld_is_finite_coord(x) || !cmdwld_is_finite_coord(z) { return false; }
    let min_y, max_y, ok_dim = cmdwld_dim_y_bounds(dim);
    if !ok_dim { return false; }
    let min_yf = min_y as f64;
    let max_yf = (max_y + 1) as f64;
    if block_aligned_y {
        return y >= min_yf && y < max_yf;
    }
    return y >= min_yf && y <= max_yf;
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
            let tod = cmdwld_norm_daytime(w.daytime);
            g_cmd_world_buf.clear();
            format(g_cmd_world_buf, "Current daytime: ", tod);
            res.arg_i64 = tod;
            set_out(res, g_cmd_world_buf);
            g_cmd_world_p0.clear();
            format(g_cmd_world_p0, tod);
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
                let day_num = if w.age >= 0 { w.age / 24000 } else { 0 };
                res.arg_i64 = day_num;
                format(g_cmd_world_buf, "Current day: ", day_num);
                format(g_cmd_world_p0, day_num);
                set_i18n1(res, "commands.time.query.day", g_cmd_world_p0);
            } else if qmode == "daytime" {
                let tod = cmdwld_norm_daytime(w.daytime);
                res.arg_i64 = tod;
                format(g_cmd_world_buf, "Current daytime: ", tod);
                format(g_cmd_world_p0, tod);
                set_i18n1(res, "commands.time.query.daytime", g_cmd_world_p0);
            } else {
                res.ok = false;
                set_out(res, "Usage: /time query <daytime|gametime|day>");
                return true;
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
            let delta, ok = cmdwld_parse_time_amount(args.tokens[2], true);
            if !ok {
                res.ok = false;
                set_out(res, "Invalid tick amount");
                return true;
            }
            let base_mod = w.daytime % 24000;
            let delta_mod = delta % 24000;
            w.daytime = cmdwld_norm_daytime(base_mod + delta_mod);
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
        var ticks, ok = parse_time_ticks(val_tok);
        if !ok {
            let parsed_u, ok_u = cmdwld_parse_time_amount(val_tok, false);
            if ok_u {
                ticks = cmdwld_norm_daytime(parsed_u);
                ok = true;
            }
        }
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
        let mode = lower_copy32(args.tokens[1]);
        let is_clear = mode == "clear" || mode == "sun" || mode == "sunny";
        let is_rain = mode == "rain" || mode == "rainy";
        let is_thunder = mode == "thunder" || mode == "storm" || mode == "thunderstorm";
        if !is_clear && !is_rain && !is_thunder {
            res.ok = false;
            set_out(res, "Usage: /weather <clear|rain|thunder> [seconds]");
            return true;
        }
        var custom_ticks: i32 = -1;
        if nargs >= 2 {
            let parsed_ticks, ok_s = cmdwld_parse_weather_ticks(args.tokens[2]);
            if !ok_s {
                res.ok = false;
                set_out(res, "Weather duration must be between 1 and 86400 seconds");
                return true;
            }
            custom_ticks = parsed_ticks;
        }
        if is_clear {
            let dur = if custom_ticks > 0 { custom_ticks } else { 12000 };
            weather::set_phase(w.weather_state, weather::Phase.Clear, dur);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 0;
            set_out(res, "Weather set to clear");
            set_i18n0(res, "commands.weather.clear");
        } else if is_rain {
            let dur = if custom_ticks > 0 { custom_ticks } else { 6000 };
            weather::set_phase(w.weather_state, weather::Phase.Rain, dur);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 1;
            set_out(res, "Weather set to rain");
            set_i18n0(res, "commands.weather.rain");
        } else {
            let dur = if custom_ticks > 0 { custom_ticks } else { 4000 };
            weather::set_phase(w.weather_state, weather::Phase.Thunder, dur);
            res.action = CommandActionKind.SetWeather;
            res.arg_i32 = 2;
            set_out(res, "Weather set to thunder");
            set_i18n0(res, "commands.weather.thunder");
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
        res.arg_i64 = ridx;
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
        if nargs == 2 || nargs == 3 {
            res.ok = false;
            set_out(res, "Usage: /summon <mob> [x y z]");
            return true;
        }
        if sum_tok == "falling_block" || sum_tok == "minecraft:falling_block" {
            var sx, sy, sz = sender_pos(pmgr, sender);
            let dim = sender_dim(pmgr, sender);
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
            if !cmdwld_validate_entity_pos(dim, sx, sy, sz, true) {
                res.ok = false;
                set_out(res, "Position out of world bounds");
                return true;
            }
            res.action = CommandActionKind.SummonMob;
            res.fx = sx;
            res.fy = sy;
            res.fz = sz;
            res.dim = dim;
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
        let dim = sender_dim(pmgr, sender);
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
        if !cmdwld_validate_entity_pos(dim, sx, sy, sz, false) {
            res.ok = false;
            set_out(res, "Position out of world bounds");
            return true;
        }
        res.action = CommandActionKind.SummonMob;
        res.arg_i32 = vid;
        res.fx = sx;
        res.fy = sy;
        res.fz = sz;
        res.dim = dim;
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
        if !cmdwld_is_finite_coord(sx) || !cmdwld_is_finite_coord(sy) || !cmdwld_is_finite_coord(sz) {
            res.ok = false;
            set_out(res, "Invalid coordinates for /fillbiome");
            return true;
        }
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
        let dim_min_y, dim_max_y, ok_dim = cmdwld_dim_y_bounds(dim);
        if !ok_dim {
            res.ok = false;
            set_out(res, "Unknown dimension");
            return true;
        }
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
            if !cmdwld_is_finite_coord(sx) || !cmdwld_is_finite_coord(sz) {
                res.ok = false;
                set_out(res, "Position out of world bounds");
                return true;
            }
            let bx = floor(sx) as i32;
            let bz = floor(sz) as i32;
            let scx = world::floor_div16(bx);
            let scz = world::floor_div16(bz);
            let loc_dim = sender_dim(pmgr, sender);
            var found = false;
            var best_dist_sq: i64 = 257;
            var fx:           i32 = bx;
            var fz:           i32 = bz;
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
        if !cmdwld_is_finite_coord(sx) || !cmdwld_is_finite_coord(sz) {
            res.ok = false;
            set_out(res, "Position out of world bounds");
            return true;
        }
        res.dim = sender_dim(pmgr, sender);
        set_extra(res, g_cmd_world_canon);
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "The nearest ", g_cmd_world_canon, " is at [", floor(sx) as i32, ", ~, ", floor(sz) as i32, "] (0 blocks away)");
        set_out(res, g_cmd_world_buf);
        return true;
    }

    // --- /loot <give|spawn|insert|replace> ... <loot|fish|kill|mine> ... ------------
    if cmd == "loot" {
        if !check_perm_level(sender, is_console, perms, "loot", permission::OP_LEVEL_GAMEMASTER, false) { res = deny(res, "loot"); return true; }
        if nargs < 4 {
            res.ok = false;
            set_out(res, "Usage: /loot <give|spawn|insert|replace> ... <loot|fish|kill|mine> ...");
            return true;
        }
        let target_mode = lower_copy32(args.tokens[1]);
        if target_mode != "give" && target_mode != "spawn" && target_mode != "insert" && target_mode != "replace" {
            res.ok = false;
            set_out(res, "Usage: /loot <give|spawn|insert|replace> ... <loot|fish|kill|mine> ...");
            return true;
        }

        let sx, sy, sz = sender_pos(pmgr, sender);
        if !cmdwld_is_finite_coord(sx) || !cmdwld_is_finite_coord(sy) || !cmdwld_is_finite_coord(sz) {
            res.ok = false;
            set_out(res, "Position out of world bounds");
            return true;
        }
        let dim = sender_dim(pmgr, sender);

        var targets = TargetList {};
        var spawn_x: f64 = sx;
        var spawn_y: f64 = sy;
        var spawn_z: f64 = sz;
        var blk_x:   i32 = 0;
        var blk_y:   i32 = 0;
        var blk_z:   i32 = 0;
        var replace_is_entity = false;
        var replace_slot:  i64 = 0;
        var replace_count: i64 = -1;
        var src_idx:       i64 = -1;

        if target_mode == "give" {
            let t_res, ok_sel = resolve_targets(pmgr, sender, args.tokens[2]);
            if !ok_sel || t_res.indices.len == 0 {
                res.ok = false;
                set_out(res, "Player not found");
                return true;
            }
            targets = t_res;
            src_idx = 3;
        } else if target_mode == "spawn" {
            if nargs < 6 {
                res.ok = false;
                set_out(res, "Usage: /loot spawn <x> <y> <z> <loot|fish|kill|mine> ...");
                return true;
            }
            let nx, ox = parse_coord_f64(args.tokens[2], sx);
            let ny, oy = parse_coord_f64(args.tokens[3], sy);
            let nz, oz = parse_coord_f64(args.tokens[4], sz);
            if !ox || !oy || !oz || !cmdwld_validate_entity_pos(dim, nx, ny, nz, false) {
                res.ok = false;
                set_out(res, "Invalid coordinates for /loot spawn");
                return true;
            }
            spawn_x = nx;
            spawn_y = ny;
            spawn_z = nz;
            src_idx = 5;
        } else if target_mode == "insert" {
            if nargs < 6 {
                res.ok = false;
                set_out(res, "Usage: /loot insert <x> <y> <z> <loot|fish|kill|mine> ...");
                return true;
            }
            let bx, ox = parse_coord_int(args.tokens[2], sx);
            let by, oy = parse_coord_int(args.tokens[3], sy);
            let bz, oz = parse_coord_int(args.tokens[4], sz);
            if !ox || !oy || !oz {
                res.ok = false;
                set_out(res, "Invalid coordinates for /loot insert");
                return true;
            }
            blk_x = bx;
            blk_y = by;
            blk_z = bz;
            src_idx = 5;
        } else {
            // replace entity <targets> <slot> [count] <source>
            // replace block <x> <y> <z> <slot> [count] <source>
            if nargs < 6 {
                res.ok = false;
                set_out(res, "Usage: /loot replace <entity|block> ... <loot|fish|kill|mine> ...");
                return true;
            }
            let rkind = lower_copy32(args.tokens[2]);
            if rkind == "entity" {
                replace_is_entity = true;
                let t_res, ok_sel = resolve_targets(pmgr, sender, args.tokens[3]);
                if !ok_sel || t_res.indices.len == 0 {
                    res.ok = false;
                    set_out(res, "Player not found");
                    return true;
                }
                targets = t_res;
                let s_idx, ok_slot = resolve_item_slot_name(args.tokens[4]);
                if !ok_slot {
                    res.ok = false;
                    set_out(res, "Unknown inventory slot");
                    return true;
                }
                replace_slot = s_idx;
                let opt_cnt, ok_cnt = parse_strict_i64(args.tokens[5]);
                if ok_cnt {
                    if opt_cnt < 1 || opt_cnt > 54 {
                        res.ok = false;
                        set_out(res, "Invalid slot count");
                        return true;
                    }
                    replace_count = opt_cnt;
                    src_idx = 6;
                } else {
                    src_idx = 5;
                }
            } else if rkind == "block" {
                if nargs < 8 {
                    res.ok = false;
                    set_out(res, "Usage: /loot replace block <x> <y> <z> <slot> [count] <loot|fish|kill|mine> ...");
                    return true;
                }
                let bx, ox = parse_coord_int(args.tokens[3], sx);
                let by, oy = parse_coord_int(args.tokens[4], sy);
                let bz, oz = parse_coord_int(args.tokens[5], sz);
                if !ox || !oy || !oz {
                    res.ok = false;
                    set_out(res, "Invalid coordinates for /loot replace block");
                    return true;
                }
                blk_x = bx;
                blk_y = by;
                blk_z = bz;
                let s_idx, ok_slot = resolve_item_slot_name(args.tokens[6]);
                if !ok_slot {
                    res.ok = false;
                    set_out(res, "Unknown container slot");
                    return true;
                }
                replace_slot = s_idx;
                let opt_cnt, ok_cnt = parse_strict_i64(args.tokens[7]);
                if ok_cnt {
                    if opt_cnt < 1 || opt_cnt > 54 {
                        res.ok = false;
                        set_out(res, "Invalid slot count");
                        return true;
                    }
                    replace_count = opt_cnt;
                    src_idx = 8;
                } else {
                    src_idx = 7;
                }
            } else {
                res.ok = false;
                set_out(res, "Usage: /loot replace <entity|block> ... <loot|fish|kill|mine> ...");
                return true;
            }
        }

        if src_idx < 0 || src_idx > nargs {
            res.ok = false;
            set_out(res, "Missing loot source");
            return true;
        }

        let src_kw = lower_copy32(args.tokens[src_idx]);
        g_cmd_loot_drops.clear();
        g_cmd_world_canon.clear();

        if src_kw == "loot" {
            if src_idx + 1 > nargs {
                res.ok = false;
                set_out(res, "Missing loot table ID");
                return true;
            }
            if !normalize_world_resloc(args.tokens[src_idx + 1], g_cmd_world_canon) {
                res.ok = false;
                set_out(res, "Invalid loot table ID");
                return true;
            }
            if !eval_loot_table_id(g_cmd_world_canon, w, 0, g_cmd_loot_drops) {
                res.ok = false;
                set_out(res, "Unknown loot table");
                return true;
            }
        } else if src_kw == "fish" {
            if src_idx + 1 > nargs {
                res.ok = false;
                set_out(res, "Missing fishing loot table ID");
                return true;
            }
            if !normalize_world_resloc(args.tokens[src_idx + 1], g_cmd_world_canon) {
                res.ok = false;
                set_out(res, "Invalid loot table ID");
                return true;
            }
            var fish_luck: i32 = 0;
            if src_idx + 4 <= nargs {
                let _, ox = parse_coord_int(args.tokens[src_idx + 2], sx);
                let _, oy = parse_coord_int(args.tokens[src_idx + 3], sy);
                let _, oz = parse_coord_int(args.tokens[src_idx + 4], sz);
                if !ox || !oy || !oz {
                    res.ok = false;
                    set_out(res, "Invalid coordinates for /loot fish");
                    return true;
                }
                if src_idx + 5 <= nargs {
                    let _, _, _, tluck, ok_t = resolve_loot_tool_context(args.tokens[src_idx + 5], sender, pmgr);
                    if !ok_t {
                        res.ok = false;
                        set_out(res, "Unknown tool item");
                        return true;
                    }
                    fish_luck = tluck;
                }
            }
            if !eval_loot_table_id(g_cmd_world_canon, w, fish_luck, g_cmd_loot_drops) {
                res.ok = false;
                set_out(res, "Unknown loot table");
                return true;
            }
        } else if src_kw == "kill" {
            if src_idx + 1 > nargs {
                res.ok = false;
                set_out(res, "Missing kill target");
                return true;
            }
            g_cmd_world_p0.clear();
            let has_etype = extract_kill_entity_type(args.tokens[src_idx + 1], g_cmd_world_p0);
            let kid = if has_etype { loot::mob_kind_from_name(g_cmd_world_p0) } else { -1 };
            if kid >= 0 {
                format(g_cmd_world_canon, "minecraft:entities/", g_cmd_world_p0);
                let _ = loot::eval_mob_loot_all(kid as u8, w.rng_state, g_cmd_loot_drops);
            } else {
                let ktargets, ok_kt = resolve_targets(pmgr, sender, args.tokens[src_idx + 1]);
                if !ok_kt || ktargets.indices.len == 0 {
                    res.ok = false;
                    set_out(res, "Unknown entity target for /loot kill");
                    return true;
                }
                g_cmd_world_canon.append("minecraft:entities/player");
            }
        } else if src_kw == "mine" {
            if src_idx + 3 > nargs {
                res.ok = false;
                set_out(res, "Usage: /loot ... mine <x> <y> <z> [tool|mainhand|offhand]");
                return true;
            }
            let mx, ox = parse_coord_int(args.tokens[src_idx + 1], sx);
            let my, oy = parse_coord_int(args.tokens[src_idx + 2], sy);
            let mz, oz = parse_coord_int(args.tokens[src_idx + 3], sz);
            if !ox || !oy || !oz {
                res.ok = false;
                set_out(res, "Invalid coordinates for /loot mine");
                return true;
            }
            var tool_id:  u16  = item::ITEM_AIR;
            var silk_t:   bool = false;
            var fort_lvl: i32  = 0;
            if src_idx + 4 <= nargs {
                let tid, st, fl, _, ok_t = resolve_loot_tool_context(args.tokens[src_idx + 4], sender, pmgr);
                if !ok_t {
                    res.ok = false;
                    set_out(res, "Unknown tool item");
                    return true;
                }
                tool_id = tid;
                silk_t = st;
                fort_lvl = fl;
            }
            let blk = world::get_block_dim(w, dim, mx, my, mz);
            blocks::append_name(blk, g_cmd_world_canon);
            if !blocks::is_air_like(blk) {
                var tkind = blocks::ToolKind.None;
                var ttier: u8 = 0;
                if tool_id != item::ITEM_AIR {
                    let pr = item::props(tool_id);
                    tkind = pr.tool_kind;
                    ttier = pr.tool_tier;
                }
                let _ = loot::eval_block_loot_harvested(blk, tkind, ttier, silk_t, fort_lvl, w.rng_state, g_cmd_loot_drops);
            }
        } else {
            res.ok = false;
            set_out(res, "Unknown loot source (expected loot, fish, kill, or mine)");
            return true;
        }

        var delivered_items: i32 = 0;
        if target_mode == "give" {
            for pidx in targets.indices {
                let dy = give_drop_y(pmgr.players[pidx]);
                for st in g_cmd_loot_drops {
                    if item::is_empty(st) { continue; }
                    let leftover = player::give_item_remainder(pmgr.players[pidx], st);
                    if leftover > 0 {
                        enqueue_pending_drop(
                            pmgr.players[pidx].dim,
                            pmgr.players[pidx].x,
                            dy,
                            pmgr.players[pidx].z,
                            pmgr.players[pidx].yaw,
                            pmgr.players[pidx].pitch,
                            item::ItemStack { item_id: st.item_id, count: leftover, durability: st.durability, potion_id: st.potion_id },
                            false,
                        );
                    }
                    delivered_items += st.count;
                }
            }
            res.action = CommandActionKind.GiveItem;
            set_target(res, pmgr.players[targets.indices[0]].username);
        } else if target_mode == "spawn" {
            for st in g_cmd_loot_drops {
                if item::is_empty(st) { continue; }
                enqueue_pending_drop(dim, spawn_x, spawn_y, spawn_z, 0.0, 0.0, st, false);
                delivered_items += st.count;
            }
        } else if target_mode == "insert" {
            let tblk = world::get_block_dim(w, dim, blk_x, blk_y, blk_z);
            if !is_loot_container_block(tblk) {
                res.ok = false;
                set_out(res, "Target block is not a container");
                return true;
            }
            for st in g_cmd_loot_drops {
                if item::is_empty(st) { continue; }
                enqueue_pending_drop(dim, blk_x + 0.5, blk_y + 1.0, blk_z + 0.5, 0.0, 0.0, st, false);
                delivered_items += st.count;
            }
        } else if replace_is_entity {
            let max_slots: i64 = if replace_count > 0 { replace_count } else { g_cmd_loot_drops.len };
            for pidx in targets.indices {
                let base_slot = if replace_slot < 0 { pmgr.players[pidx].selected_slot as i64 } else { replace_slot };
                var placed: i64 = 0;
                for st in g_cmd_loot_drops {
                    if placed >= max_slots { break; }
                    if item::is_empty(st) { continue; }
                    let dst_slot = base_slot + placed;
                    if dst_slot < 0 || dst_slot >= player::INVENTORY_SIZE { break; }
                    pmgr.players[pidx].inventory[dst_slot] = st;
                    clear_slot_enchants(pmgr.players[pidx].entity_id, dst_slot);
                    delivered_items += st.count;
                    placed++;
                }
            }
            res.action = CommandActionKind.GiveItem;
            set_target(res, pmgr.players[targets.indices[0]].username);
        } else {
            let tblk = world::get_block_dim(w, dim, blk_x, blk_y, blk_z);
            if !is_loot_container_block(tblk) {
                res.ok = false;
                set_out(res, "Target block is not a container");
                return true;
            }
            let max_slots: i64 = if replace_count > 0 { replace_count } else { g_cmd_loot_drops.len };
            var placed: i64 = 0;
            for st in g_cmd_loot_drops {
                if placed >= max_slots { break; }
                if item::is_empty(st) { continue; }
                enqueue_pending_drop(dim, blk_x + 0.5, blk_y + 1.0, blk_z + 0.5, 0.0, 0.0, st, false);
                delivered_items += st.count;
                placed++;
            }
        }

        res.dim = dim;
        res.arg_i32 = delivered_items;
        set_extra(res, g_cmd_world_canon);
        g_cmd_world_buf.clear();
        format(g_cmd_world_buf, "Dropped ", delivered_items, " item(s) from ", g_cmd_world_canon);
        set_out(res, g_cmd_world_buf);
        return true;
    }

    return dispatch_world_blocks(cmd, args, nargs, sender, is_console, w, pmgr, perms, res);
}
