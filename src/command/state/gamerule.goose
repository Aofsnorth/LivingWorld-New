// Vanilla Java 26.3 GameRules state, defaults, typed query/set, and world synchronization.
// Supports both canonical Java 26.3 snake_case (with optional minecraft: prefix) and Bedrock/legacy camelCase aliases.
//
// Invariants:
// - `GAMERULE_COUNT == 42`; every index in `[0, GAMERULE_COUNT)` maps to both a legacy/Bedrock
//   camelCase name (`gamerule_name_at`) and a canonical Java 26.3 snake_case name.
// - `reset_gamerules` restores all 42 fields to exact vanilla Java 26.3 defaults.
namespace command;

import std;
import world.world;
import command.parser.parser;

const GAMERULE_COUNT:                  i64 = 42;
const GAMERULE_IDX_FIRE_SPREAD_RADIUS: i64 = 5;
const FIRE_SPREAD_RADIUS_DEFAULT:      i32 = 128;

struct GameRules {
    do_daylight_cycle:                bool = true,
    do_weather_cycle:                 bool = true,
    keep_inventory:                   bool = false,
    mob_griefing:                     bool = true,
    do_mob_spawning:                  bool = true,
    do_fire_tick:                     bool = true,
    fire_spread_radius_around_player: i32  = FIRE_SPREAD_RADIUS_DEFAULT,
    do_tile_drops:                    bool = true,
    natural_regeneration:             bool = true,
    fall_damage:                      bool = true,
    fire_damage:                      bool = true,
    drowning_damage:                  bool = true,
    random_tick_speed:                i32  = 3,
    pvp:                              bool = true,
    show_death_messages:              bool = true,
    spawn_radius:                     i32  = 10,
    players_sleeping_percentage:      i32  = 100,
    max_entity_cramming:              i32  = 24,
    announce_advancements:            bool = true,
    immediate_respawn:                bool = false,
    freeze_damage:                    bool = true,
    do_entity_drops:                  bool = true,
    do_mob_loot:                      bool = true,
    do_insomnia:                      bool = true,
    do_patrol_spawning:               bool = true,
    do_trader_spawning:               bool = true,
    do_warden_spawning:               bool = true,
    command_block_output:             bool = true,
    send_command_feedback:            bool = true,
    reduced_debug_info:               bool = false,
    spectators_generate_chunks:       bool = true,
    // Canonical Java 26.3 gamerule "raids" (idx 30) is !disable_raids (default true).
    disable_raids:                       bool = false,
    forgive_dead_players:                bool = true,
    universal_anger:                     bool = false,
    water_source_conversion:             bool = true,
    lava_source_conversion:              bool = false,
    tnt_explodes:                        bool = true,
    locator_bar:                         bool = true,
    max_command_chain_length:            i32  = 65536,
    command_modification_block_limit:    i32  = 32768,
    players_nether_portal_default_delay: i32  = 80,
    snow_accumulation_height:            i32  = 1,
    minecart_max_speed:                  i32  = 8,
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
        18 => "doImmediateRespawn",
        19 => "freezeDamage",
        20 => "doEntityDrops",
        21 => "doMobLoot",
        22 => "doInsomnia",
        23 => "doPatrolSpawning",
        24 => "doTraderSpawning",
        25 => "doWardenSpawning",
        26 => "commandBlockOutput",
        27 => "sendCommandFeedback",
        28 => "reducedDebugInfo",
        29 => "spectatorsGenerateChunks",
        30 => "disableRaids",
        31 => "forgiveDeadPlayers",
        32 => "universalAnger",
        33 => "waterSourceConversion",
        34 => "lavaSourceConversion",
        35 => "tntExplodes",
        36 => "locatorBar",
        37 => "maxCommandChainLength",
        38 => "commandModificationBlockLimit",
        39 => "playersNetherPortalDefaultDelay",
        40 => "snowAccumulationHeight",
        41 => "minecartMaxSpeed",
        _ => "",
    };
}

fn gamerule_java_26_3_name_at(idx: i64) -> const u8[:] {
    return match idx {
        0 => "advance_time",
        1 => "advance_weather",
        2 => "keep_inventory",
        3 => "mob_griefing",
        4 => "spawn_mobs",
        5 => "fire_spread_radius_around_player",
        6 => "block_drops",
        7 => "natural_health_regeneration",
        8 => "fall_damage",
        9 => "fire_damage",
        10 => "drowning_damage",
        11 => "random_tick_speed",
        12 => "pvp",
        13 => "show_death_messages",
        14 => "respawn_radius",
        15 => "players_sleeping_percentage",
        16 => "max_entity_cramming",
        17 => "show_advancement_messages",
        18 => "immediate_respawn",
        19 => "freeze_damage",
        20 => "entity_drops",
        21 => "mob_drops",
        22 => "spawn_phantoms",
        23 => "spawn_patrols",
        24 => "spawn_wandering_traders",
        25 => "spawn_wardens",
        26 => "command_block_output",
        27 => "send_command_feedback",
        28 => "reduced_debug_info",
        29 => "spectators_generate_chunks",
        30 => "raids",
        31 => "forgive_dead_players",
        32 => "universal_anger",
        33 => "water_source_conversion",
        34 => "lava_source_conversion",
        35 => "tnt_explodes",
        36 => "locator_bar",
        37 => "max_command_sequence_length",
        38 => "max_block_modifications",
        39 => "players_nether_portal_default_delay",
        40 => "max_snow_accumulation_height",
        41 => "max_minecart_speed",
        _ => "",
    };
}

fn gamerule_is_int(idx: i64) -> bool {
    return idx == GAMERULE_IDX_FIRE_SPREAD_RADIUS || idx == 11 || idx == 14 || idx == 15 || idx == 16
        || idx == 37 || idx == 38 || idx == 39 || idx == 40 || idx == 41;
}

fn is_legacy_do_fire_tick_alias(name: const u8[:]) -> bool {
    var clean = name;
    if clean.len > 10 && eq_ci(clean[..10], "minecraft:") {
        clean = clean[10..];
    }
    return eq_ci(clean, "doFireTick") || eq_ci(clean, "do_fire_tick");
}

fn find_gamerule_index(name: const u8[:]) -> i64 {
    var clean = name;
    if clean.len > 10 && eq_ci(clean[..10], "minecraft:") {
        clean = clean[10..];
    }
    if eq_ci(clean, "do_daylight_cycle") { return 0; }
    if eq_ci(clean, "do_weather_cycle") { return 1; }
    if eq_ci(clean, "do_mob_spawning") { return 4; }
    if eq_ci(clean, "do_fire_tick") { return 5; }
    if eq_ci(clean, "do_tile_drops") { return 6; }
    if eq_ci(clean, "natural_regeneration") { return 7; }
    if eq_ci(clean, "spawn_radius") { return 14; }
    if eq_ci(clean, "announce_advancements") { return 17; }
    if eq_ci(clean, "do_immediate_respawn") { return 18; }
    if eq_ci(clean, "do_entity_drops") { return 20; }
    if eq_ci(clean, "do_mob_loot") { return 21; }
    if eq_ci(clean, "do_insomnia") { return 22; }
    if eq_ci(clean, "do_patrol_spawning") { return 23; }
    if eq_ci(clean, "do_trader_spawning") { return 24; }
    if eq_ci(clean, "do_warden_spawning") { return 25; }
    if eq_ci(clean, "disable_raids") { return 30; }
    if eq_ci(clean, "max_command_chain_length") { return 37; }
    if eq_ci(clean, "command_modification_block_limit") { return 38; }
    if eq_ci(clean, "max_command_modification_block_limit") { return 38; }
    if eq_ci(clean, "snow_accumulation_height") { return 40; }
    if eq_ci(clean, "minecart_max_speed") { return 41; }
    for i in GAMERULE_COUNT {
        if eq_ci(gamerule_name_at(i), clean) || eq_ci(gamerule_java_26_3_name_at(i), clean) {
            return i;
        }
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
        18 => gr.immediate_respawn,
        19 => gr.freeze_damage,
        20 => gr.do_entity_drops,
        21 => gr.do_mob_loot,
        22 => gr.do_insomnia,
        23 => gr.do_patrol_spawning,
        24 => gr.do_trader_spawning,
        25 => gr.do_warden_spawning,
        26 => gr.command_block_output,
        27 => gr.send_command_feedback,
        28 => gr.reduced_debug_info,
        29 => gr.spectators_generate_chunks,
        30 => !gr.disable_raids,
        31 => gr.forgive_dead_players,
        32 => gr.universal_anger,
        33 => gr.water_source_conversion,
        34 => gr.lava_source_conversion,
        35 => gr.tnt_explodes,
        36 => gr.locator_bar,
        _ => false,
    };
}

fn gamerule_get_int(gr: GameRules&, idx: i64) -> i32 {
    return match idx {
        5 => gr.fire_spread_radius_around_player,
        11 => gr.random_tick_speed,
        14 => gr.spawn_radius,
        15 => gr.players_sleeping_percentage,
        16 => gr.max_entity_cramming,
        37 => gr.max_command_chain_length,
        38 => gr.command_modification_block_limit,
        39 => gr.players_nether_portal_default_delay,
        40 => gr.snow_accumulation_height,
        41 => gr.minecart_max_speed,
        _ => 0,
    };
}

fn gamerule_set_bool(gr: GameRules&, idx: i64, val: bool) -> bool {
    if idx == 0 { gr.do_daylight_cycle = val; return true; }
    if idx == 1 { gr.do_weather_cycle = val; return true; }
    if idx == 2 { gr.keep_inventory = val; return true; }
    if idx == 3 { gr.mob_griefing = val; return true; }
    if idx == 4 { gr.do_mob_spawning = val; return true; }
    if idx == 5 {
        gr.do_fire_tick = val;
        gr.fire_spread_radius_around_player = if val { FIRE_SPREAD_RADIUS_DEFAULT } else { 0 };
        return true;
    }
    if idx == 6 { gr.do_tile_drops = val; return true; }
    if idx == 7 { gr.natural_regeneration = val; return true; }
    if idx == 8 { gr.fall_damage = val; return true; }
    if idx == 9 { gr.fire_damage = val; return true; }
    if idx == 10 { gr.drowning_damage = val; return true; }
    if idx == 12 { gr.pvp = val; return true; }
    if idx == 13 { gr.show_death_messages = val; return true; }
    if idx == 17 { gr.announce_advancements = val; return true; }
    if idx == 18 { gr.immediate_respawn = val; return true; }
    if idx == 19 { gr.freeze_damage = val; return true; }
    if idx == 20 { gr.do_entity_drops = val; return true; }
    if idx == 21 { gr.do_mob_loot = val; return true; }
    if idx == 22 { gr.do_insomnia = val; return true; }
    if idx == 23 { gr.do_patrol_spawning = val; return true; }
    if idx == 24 { gr.do_trader_spawning = val; return true; }
    if idx == 25 { gr.do_warden_spawning = val; return true; }
    if idx == 26 { gr.command_block_output = val; return true; }
    if idx == 27 { gr.send_command_feedback = val; return true; }
    if idx == 28 { gr.reduced_debug_info = val; return true; }
    if idx == 29 { gr.spectators_generate_chunks = val; return true; }
    if idx == 30 { gr.disable_raids = !val; return true; }
    if idx == 31 { gr.forgive_dead_players = val; return true; }
    if idx == 32 { gr.universal_anger = val; return true; }
    if idx == 33 { gr.water_source_conversion = val; return true; }
    if idx == 34 { gr.lava_source_conversion = val; return true; }
    if idx == 35 { gr.tnt_explodes = val; return true; }
    if idx == 36 { gr.locator_bar = val; return true; }
    return false;
}

fn gamerule_set_int(gr: GameRules&, idx: i64, val: i32) -> bool {
    if idx == GAMERULE_IDX_FIRE_SPREAD_RADIUS {
        if val < -1 { return false; }
        gr.fire_spread_radius_around_player = val;
        gr.do_fire_tick = val != 0;
        return true;
    }
    if val < 0 { return false; }
    if idx == 11 { gr.random_tick_speed = val; return true; }
    if idx == 14 { gr.spawn_radius = val; return true; }
    if idx == 15 { gr.players_sleeping_percentage = val; return true; }
    if idx == 16 { gr.max_entity_cramming = val; return true; }
    if idx == 37 { gr.max_command_chain_length = val; return true; }
    if idx == 38 {
        if val < 1 { return false; }
        gr.command_modification_block_limit = val;
        return true;
    }
    if idx == 39 { gr.players_nether_portal_default_delay = val; return true; }
    if idx == 40 {
        if val > 8 { return false; }
        gr.snow_accumulation_height = val;
        return true;
    }
    if idx == 41 {
        if val < 1 || val > 1000 { return false; }
        gr.minecart_max_speed = val;
        return true;
    }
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
    } else if idx == 9 {
        w.fire_damage = gr.fire_damage;
    } else if idx == 10 {
        w.drowning_damage = gr.drowning_damage;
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
