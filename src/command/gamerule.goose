// Vanilla Java 26.3 GameRules state, defaults, typed query/set, and world synchronization.
namespace command;

import std;
import world.world;
import command.parser;

const GAMERULE_COUNT: i64 = 18;

struct GameRules {
    do_daylight_cycle:           bool = true,
    do_weather_cycle:            bool = true,
    keep_inventory:              bool = false,
    mob_griefing:                bool = true,
    do_mob_spawning:             bool = true,
    do_fire_tick:                bool = true,
    do_tile_drops:               bool = true,
    natural_regeneration:        bool = true,
    fall_damage:                 bool = true,
    fire_damage:                 bool = true,
    drowning_damage:             bool = true,
    random_tick_speed:           i32  = 3,
    pvp:                         bool = true,
    show_death_messages:         bool = true,
    spawn_radius:                i32  = 10,
    players_sleeping_percentage: i32  = 100,
    max_entity_cramming:         i32  = 24,
    announce_advancements:       bool = true,
}

var g_gamerules = GameRules {};

fn reset_gamerules() {
    g_gamerules = GameRules {};
}

fn gamerule_name_at(idx: i64) -> const u8[:] {
    return match idx {
        0 => "doDaylightCycle",
        1 => "doWeatherCycle",
        2 => "keepInventory",
        3 => "mobGriefing",
        4 => "doMobSpawning",
        5 => "doFireTick",
        6 => "doTileDrops",
        7 => "naturalRegeneration",
        8 => "fallDamage",
        9 => "fireDamage",
        10 => "drowningDamage",
        11 => "randomTickSpeed",
        12 => "pvp",
        13 => "showDeathMessages",
        14 => "spawnRadius",
        15 => "playersSleepingPercentage",
        16 => "maxEntityCramming",
        17 => "announceAdvancements",
        _ => "",
    };
}

fn gamerule_is_int(idx: i64) -> bool {
    return idx == 11 || idx == 14 || idx == 15 || idx == 16;
}

fn find_gamerule_index(name: const u8[:]) -> i64 {
    // Java 26.3 and Bedrock 26.66 spell this shared rule differently.
    if name == "natural_health_regeneration" || name == "minecraft:natural_health_regeneration" { return 7; }
    if name == "fall_damage" || name == "minecraft:fall_damage" { return 8; }
    if name == "random_tick_speed" || name == "minecraft:random_tick_speed" { return 11; }
    if name == "show_advancement_messages" || name == "minecraft:show_advancement_messages" { return 17; }
    for i in GAMERULE_COUNT {
        if eq_ci(gamerule_name_at(i), name) { return i; }
    }
    return -1;
}

fn gamerule_get_bool(gr: GameRules&, idx: i64) -> bool {
    return match idx {
        0 => gr.do_daylight_cycle,
        1 => gr.do_weather_cycle,
        2 => gr.keep_inventory,
        3 => gr.mob_griefing,
        4 => gr.do_mob_spawning,
        5 => gr.do_fire_tick,
        6 => gr.do_tile_drops,
        7 => gr.natural_regeneration,
        8 => gr.fall_damage,
        9 => gr.fire_damage,
        10 => gr.drowning_damage,
        12 => gr.pvp,
        13 => gr.show_death_messages,
        17 => gr.announce_advancements,
        _ => false,
    };
}

fn gamerule_get_int(gr: GameRules&, idx: i64) -> i32 {
    return match idx {
        11 => gr.random_tick_speed,
        14 => gr.spawn_radius,
        15 => gr.players_sleeping_percentage,
        16 => gr.max_entity_cramming,
        _ => 0,
    };
}

fn gamerule_set_bool(gr: GameRules&, idx: i64, val: bool) -> bool {
    if idx == 0 { gr.do_daylight_cycle = val; return true; }
    if idx == 1 { gr.do_weather_cycle = val; return true; }
    if idx == 2 { gr.keep_inventory = val; return true; }
    if idx == 3 { gr.mob_griefing = val; return true; }
    if idx == 4 { gr.do_mob_spawning = val; return true; }
    if idx == 5 { gr.do_fire_tick = val; return true; }
    if idx == 6 { gr.do_tile_drops = val; return true; }
    if idx == 7 { gr.natural_regeneration = val; return true; }
    if idx == 8 { gr.fall_damage = val; return true; }
    if idx == 9 { gr.fire_damage = val; return true; }
    if idx == 10 { gr.drowning_damage = val; return true; }
    if idx == 12 { gr.pvp = val; return true; }
    if idx == 13 { gr.show_death_messages = val; return true; }
    if idx == 17 { gr.announce_advancements = val; return true; }
    return false;
}

fn gamerule_set_int(gr: GameRules&, idx: i64, val: i32) -> bool {
    if val < 0 { return false; }
    if idx == 11 { gr.random_tick_speed = val; return true; }
    if idx == 14 { gr.spawn_radius = val; return true; }
    if idx == 15 { gr.players_sleeping_percentage = val; return true; }
    if idx == 16 { gr.max_entity_cramming = val; return true; }
    return false;
}

fn format_gamerule_value(gr: GameRules&, idx: i64, out: u8[>..]&) {
    if gamerule_is_int(idx) {
        format(out, gamerule_get_int(gr, idx));
    } else {
        out.append(if gamerule_get_bool(gr, idx) { "true" } else { "false" });
    }
}

fn sync_gamerule_to_world(gr: GameRules&, w: world::World&, idx: i64) {
    if idx == 0 {
        w.day_night_cycle = gr.do_daylight_cycle;
    } else if idx == 1 {
        w.weather_state.cycle_enabled = gr.do_weather_cycle;
    } else if idx == 7 {
        w.natural_health_regeneration = gr.natural_regeneration;
    } else if idx == 8 {
        w.fall_damage = gr.fall_damage;
    } else if idx == 11 {
        w.random_tick_speed = gr.random_tick_speed;
    }
}

fn parse_bool_strict(tok: const u8[:]) -> bool, bool {
    let lc = lower_copy32(tok);
    if lc == "true" { return true, true; }
    if lc == "false" { return false, true; }
    return false, false;
}
