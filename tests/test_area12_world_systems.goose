// Area 12 deterministic tests: DataVersion 5023 save/load, legacy pre-5023 one-way upgrade,
// future-version & unknown chunk format refusal, Anvil 5023 NBT roundtrip, cross-chunk BFS
// skylight/blocklight & darkness-BFS relight, day/night/sleep cycle, weather/darkening/lightning,
// and chunk lifecycle (dirty tracking, unload/save flush, pooled section reuse).
import std;
import os;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.light;
import lw.world.weather;
import lw.world.persistence;
import lw.world.convert;
import lw.world.world;
import lw.protocol.java_packets;
import lw.protocol.bedrock_packets;

fn contains_bytes(haystack: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if haystack.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= haystack.len {
        if haystack[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn test_level_meta_5023_save_load_and_upgrade() {
    let tmp_dir = "worlds_area12_meta_tmp";
    let _ = make_dir(tmp_dir);
    let path = "worlds_area12_meta_tmp/level.json";

    // 1. Fresh 26.3 level.json writes dataVersion 5023, minecraftVersion "26.3", versionHistory ["26.3"]
    let fresh = persistence::LevelMeta {
        seed:       7788990011,
        daytime:    4200,
        raining:    false,
        thundering: false,
    };
    assert(persistence::save_level_meta(path, fresh));
    var raw_fresh: u8[>..] = [];
    assert(read_file(path, raw_fresh));
    assert(contains_bytes(raw_fresh, "\"dataVersion\":5023"));
    assert(contains_bytes(raw_fresh, "\"minecraftVersion\":\"26.3\""));
    assert(contains_bytes(raw_fresh, "\"versionHistory\":[\"26.3\"]"));

    let loaded_fresh, ok_fresh = persistence::load_level_meta(path);
    assert(ok_fresh);
    assert(loaded_fresh.data_version == 5023);
    assert(loaded_fresh.seed == 7788990011);
    assert(loaded_fresh.daytime == 4200);
    assert(!loaded_fresh.upgraded_from_legacy);
    assert(loaded_fresh.version_history == "[\"26.3\"]");

    // 2. Legacy pre-5023 LWR2 v5 level.json (no dataVersion) -> one-way metadata upgrade to 5023
    let legacy_json: const u8[:] = "{\"raining\":true,\"thundering\":false,\"dayTime\":14200,\"seed\":99112233}";
    assert(write_file_atomic(path, legacy_json));

    let upgraded, ok_up = persistence::load_level_meta(path);
    assert(ok_up);
    assert(upgraded.data_version == 5023);
    assert(upgraded.upgraded_from_legacy);
    assert(upgraded.seed == 99112233);
    assert(upgraded.daytime == 14200);
    assert(upgraded.raining && !upgraded.thundering);
    assert(upgraded.version_history == "[\"pre-5023\",\"26.3\"]");

    // Verify upgraded metadata was persisted on disk
    var raw_up: u8[>..] = [];
    assert(read_file(path, raw_up));
    assert(contains_bytes(raw_up, "\"dataVersion\":5023"));
    assert(contains_bytes(raw_up, "\"minecraftVersion\":\"26.3\""));
    assert(contains_bytes(raw_up, "\"versionHistory\":[\"pre-5023\",\"26.3\"]"));

    // Subsequent load preserves versionHistory and does not re-trigger upgrade flag
    let reloaded, ok_re = persistence::load_level_meta(path);
    assert(ok_re);
    assert(!reloaded.upgraded_from_legacy);
    assert(reloaded.version_history == "[\"pre-5023\",\"26.3\"]");

    // 3. Future dataVersion (> 5023) is refused with clear error message and file is NOT overwritten
    let future_json: const u8[:] = "{\"dataVersion\":5024,\"minecraftVersion\":\"26.4\",\"raining\":false,\"thundering\":false,\"dayTime\":1000,\"seed\":42}";
    assert(write_file_atomic(path, future_json));

    let rej, ok_rej = persistence::load_level_meta(path);
    assert(!ok_rej);
    assert(rej.data_version == 5024);
    assert(rej.error_msg.len > 0);
    assert(contains_bytes(rej.error_msg, "5024"));
    assert(contains_bytes(rej.error_msg, "5023"));

    var raw_after_rej: u8[>..] = [];
    assert(read_file(path, raw_after_rej));
    assert(contains_bytes(raw_after_rej, "\"dataVersion\":5024"));

    let _ = delete_file(path);
    let _ = delete_dir(tmp_dir);
}

fn test_anvil_5023_and_unknown_chunk_version_refusal() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, -2, 3);
    chunk::set_block(c, 4, 5, 6, blocks::GLOWSTONE);
    chunk::set_biome_3d(c, 4, 64, 6, terrain::BIOME_DESERT);

    // 1. Anvil .mca writes DataVersion: 5023 and roundtrips cleanly
    var mca: u8[>..] = [];
    worldconvert::encode_anvil_region_single(c, 1700000123, mca);
    let dv, ok_dv = worldconvert::read_anvil_data_version(mca, -2, 3);
    assert(ok_dv && dv == 5023);

    var dec = chunk::Chunk {};
    var err: u8[>..] = [];
    assert(worldconvert::decode_anvil_chunk_checked(mca, -2, 3, dec, err));
    assert(err.len == 0);
    assert(chunk::get_block(dec, 4, 5, 6) == blocks::GLOWSTONE);
    assert(chunk::get_biome_3d(dec, 4, 64, 6) == terrain::BIOME_DESERT);

    // 2. Anvil .mca with DataVersion > 5023 is refused with a clear error message
    var future_mca: u8[>..] = [];
    worldconvert::encode_anvil_region_with_version(c, 1700000123, 5099, future_mca);
    let fdv, ok_fdv = worldconvert::read_anvil_data_version(future_mca, -2, 3);
    assert(ok_fdv && fdv == 5099);

    var dec_bad = chunk::Chunk {};
    var err_future: u8[>..] = [];
    assert(!worldconvert::decode_anvil_chunk_checked(future_mca, -2, 3, dec_bad, err_future));
    assert(err_future.len > 0);
    assert(contains_bytes(err_future, "5099"));
    assert(contains_bytes(err_future, "5023"));

    // 3. Unknown LWR2 chunk format version (e.g. version 99 != v5) is refused with a clear error message
    var bad_chunk_blob: u8[>..] = [99, 0, 0, 0, 0, 0, 0, 0, 0];
    var err_ver:        u8[>..] = [];
    assert(!persistence::decode_chunk_lwr2_checked(bad_chunk_blob, 0, 0, dec_bad, err_ver));
    assert(err_ver.len > 0);
    assert(contains_bytes(err_ver, "99"));
    assert(contains_bytes(err_ver, "v5"));
}

fn test_cross_chunk_bfs_lighting_and_relight() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 101);
    let _ = world::ensure_chunk(w, 0, 0);
    let _ = world::ensure_chunk(w, 1, 0);

    // 1. Blocklight emission levels across chunk border x=15 -> x=16
    // Torch (14)
    world::set_block(w, 15, 4, 8, blocks::TORCH);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 15, 4, 8) == 14);
    assert(world::get_block_light_if_loaded(w, 16, 4, 8) == 13);
    assert(world::get_block_light_if_loaded(w, 17, 4, 8) == 12);

    // Light removal across chunk border: breaking torch eliminates ALL ghost light in neighbor chunk!
    world::set_block(w, 15, 4, 8, blocks::AIR);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 15, 4, 8) == 0);
    assert(world::get_block_light_if_loaded(w, 16, 4, 8) == 0);
    assert(world::get_block_light_if_loaded(w, 17, 4, 8) == 0);

    // Overlapping sources across chunk border: breaking one preserves the other's light accurately
    world::set_block(w, 15, 4, 8, blocks::TORCH);
    world::set_block(w, 18, 4, 8, blocks::TORCH);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 16, 4, 8) == 13);
    world::set_block(w, 15, 4, 8, blocks::AIR);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 18, 4, 8) == 14);
    assert(world::get_block_light_if_loaded(w, 17, 4, 8) == 13);
    assert(world::get_block_light_if_loaded(w, 16, 4, 8) == 12);
    assert(world::get_block_light_if_loaded(w, 15, 4, 8) == 11);
    world::set_block(w, 18, 4, 8, blocks::AIR);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 15, 4, 8) == 0);

    // Glowstone (15), Lava (15), Lantern (15), Lit Furnace (13), Redstone Torch (7)
    world::set_block(w, 15, 4, 2, blocks::GLOWSTONE);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 15, 4, 2) == 15);
    assert(world::get_block_light_if_loaded(w, 16, 4, 2) == 14);
    world::set_block(w, 15, 4, 2, blocks::AIR);

    let lantern_id = blocks::id_by_name("minecraft:lantern");
    assert(lantern_id != blocks::AIR);
    world::set_block(w, 15, 4, 2, lantern_id);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 15, 4, 2) == 15);
    assert(world::get_block_light_if_loaded(w, 16, 4, 2) == 14);
    world::set_block(w, 15, 4, 2, blocks::AIR);

    world::set_block(w, 15, 4, 2, blocks::LAVA);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 15, 4, 2) == 15);
    world::set_block(w, 15, 4, 2, blocks::AIR);

    let lit_furnace_i = blocks::id_by_state_str("minecraft:furnace[facing=north,lit=true]");
    assert(lit_furnace_i >= 0);
    world::set_block(w, 15, 4, 2, lit_furnace_i as u16);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 15, 4, 2) == 13);
    assert(world::get_block_light_if_loaded(w, 16, 4, 2) == 12);
    world::set_block(w, 15, 4, 2, blocks::AIR);

    world::set_block(w, 15, 4, 2, blocks::REDSTONE_TORCH);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 15, 4, 2) == 7);
    assert(world::get_block_light_if_loaded(w, 16, 4, 2) == 6);
    world::set_block(w, 15, 4, 2, blocks::AIR);
    let _ = world::process_dirty_light(w, 8);

    // 2. Skylight: 15 from open sky, -1 through leaves/water, -15 through opaque roof + relight on break
    assert(world::get_sky_light_if_loaded(w, 8, 20, 8) == 15);
    assert(world::get_sky_light_if_loaded(w, 8, 4, 8) == 15);

    // Semi-transparent leaves & water attenuate skylight by -1 per layer vertically (walled shaft)
    for wy in 8..11 {
        world::set_block(w, 7, wy as i32, 8, blocks::STONE);
        world::set_block(w, 9, wy as i32, 8, blocks::STONE);
        world::set_block(w, 8, wy as i32, 7, blocks::STONE);
        world::set_block(w, 8, wy as i32, 9, blocks::STONE);
    }
    world::set_block(w, 8, 10, 8, blocks::OAK_LEAVES);
    world::set_block(w, 8, 9, 8, blocks::WATER);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_sky_light_if_loaded(w, 8, 11, 8) == 15);
    assert(world::get_sky_light_if_loaded(w, 8, 10, 8) == 14);
    assert(world::get_sky_light_if_loaded(w, 8, 9, 8) == 13);

    // Sealed 3x3x3 opaque stone box across chunk border (x=14..16, y=4..6, z=11..13), hollow at (15, 5, 12)
    for bx in 14..17 {
        for by in 4..7 {
            for bz in 11..14 {
                if bx == 15 && by == 5 && bz == 12 { continue; }
                world::set_block(w, bx as i32, by as i32, bz as i32, blocks::STONE);
            }
        }
    }
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_sky_light_if_loaded(w, 15, 5, 12) == 0);

    // Break roof block above (15, 5, 12) -> skylight 15 floods straight down!
    world::set_block(w, 15, 6, 12, blocks::AIR);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_sky_light_if_loaded(w, 15, 6, 12) == 15);
    assert(world::get_sky_light_if_loaded(w, 15, 5, 12) == 15);
}

fn test_day_night_cycle_and_sleep_skip() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 202);

    // 1. 24000-tick monotonic daytime advance (Vanilla Java 26.3 parity; time_of_day wraps at 24000)
    world::set_daytime(w, 23998);
    for _ in 4 { world::tick(w); }
    assert(w.daytime == 24002);
    assert(weather::time_of_day(w.daytime) == 2);

    // 2. doDaylightCycle = false freezes daytime
    world::set_do_daylight_cycle(w, false);
    world::set_daytime(w, 6000);
    for _ in 50 { world::tick(w); }
    assert(w.daytime == 6000);
    world::set_do_daylight_cycle(w, true);

    // 3. Sleep rules & night-skip
    world::set_daytime(w, 6000);
    weather::set_phase(w.weather_state, weather::Phase.Clear, 12000);
    assert(!world::can_sleep(w));
    assert(!world::skip_night_sleep(w));

    // Night + clear -> skip to morning (24000)
    world::set_daytime(w, 13000);
    assert(world::can_sleep(w));
    assert(world::skip_night_sleep(w));
    assert(w.daytime == 24000);

    // Daytime thunderstorm -> sleepable, resets rain/thunder & advances to morning
    world::set_daytime(w, 6000);
    weather::set_phase(w.weather_state, weather::Phase.Thunder, 6000);
    w.weather_state.rain_level = 1.0;
    w.weather_state.thunder_level = 1.0;
    assert(world::can_sleep(w));
    assert(world::skip_night_sleep(w));
    assert(w.daytime == 24000);
    assert(w.weather_state.phase == weather::Phase.Clear);
    assert(w.weather_state.rain_level == 0.0 && w.weather_state.thunder_level == 0.0);
    assert(w.weather_changed);

    // Night rain with doWeatherCycle = false -> advances time to morning but preserves rain
    world::set_daytime(w, 12500);
    weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);
    world::set_do_weather_cycle(w, false);
    assert(world::can_sleep(w));
    assert(world::skip_night_sleep(w));
    assert(w.daytime == 24000);
    assert(w.weather_state.phase == weather::Phase.Rain);
}

fn test_weather_cycle_darkening_and_lightning() {
    let durs = config::WeatherDurations {
        clear_min_sec:   10,
        clear_max_sec:   20,
        rain_min_sec:    5,
        rain_max_sec:    10,
        thunder_min_sec: 4,
        thunder_max_sec: 8,
    };

    // 1. Deterministic transitions & configured duration bounds
    var r1 = rng { 4242 };
    var ws1 = weather::WeatherState { phase: weather::Phase.Clear, ticks_left: 3, durations: durs };
    assert(!weather::tick(ws1, r1));
    assert(!weather::tick(ws1, r1));
    assert(weather::tick(ws1, r1));
    assert(ws1.phase == weather::Phase.Rain);
    assert(ws1.ticks_left >= 5 * 20 && ws1.ticks_left <= 10 * 20);

    // Identical seed produces identical transition ticks
    var r2 = rng { 4242 };
    var ws2 = weather::WeatherState { phase: weather::Phase.Clear, ticks_left: 3, durations: durs };
    let _ = weather::tick(ws2, r2);
    let _ = weather::tick(ws2, r2);
    let _ = weather::tick(ws2, r2);
    assert(ws2.phase == ws1.phase && ws2.ticks_left == ws1.ticks_left);

    // 2. doWeatherCycle = false prevents phase transitions & countdown
    var ws_frozen = weather::WeatherState { phase: weather::Phase.Clear, ticks_left: 2, cycle_enabled: false, durations: durs };
    for _ in 20 { assert(!weather::tick(ws_frozen, r1)); }
    assert(ws_frozen.phase == weather::Phase.Clear && ws_frozen.ticks_left == 2);

    // 3. Sky darkening progression: Clear (0) < Rain (3) < Thunder (5)
    var ws_sky = weather::WeatherState { phase: weather::Phase.Clear, rain_level: 0.0, thunder_level: 0.0 };
    assert(weather::sky_darkening(ws_sky) == 0);
    ws_sky.phase = weather::Phase.Rain;
    ws_sky.rain_level = 1.0;
    assert(weather::sky_darkening(ws_sky) == 3);
    ws_sky.phase = weather::Phase.Thunder;
    ws_sky.thunder_level = 1.0;
    assert(weather::sky_darkening(ws_sky) == 5);

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 303);
    world::set_daytime(w, 6000);
    assert(world::sky_darkness(w) == 0);
    world::set_daytime(w, 18000);
    assert(world::sky_darkness(w) == 11);

    // 4. Lightning scheduling: never fires in Clear/Rain, fires deterministically in Thunder
    var r_clr = rng { 99 };
    var ws_clr = weather::WeatherState { phase: weather::Phase.Clear, ticks_left: 2000, cycle_enabled: false };
    for _ in 500 {
        let _ = weather::tick(ws_clr, r_clr);
        assert(!weather::consume_lightning_pending(ws_clr));
    }

    var r_th1 = rng { 777 };
    var ws_th1 = weather::WeatherState { phase: weather::Phase.Thunder, ticks_left: 2000, cycle_enabled: false };
    var first_strike_1: i32 = -1;
    for t in 500 {
        let _ = weather::tick(ws_th1, r_th1);
        if weather::consume_lightning_pending(ws_th1) && first_strike_1 < 0 {
            first_strike_1 = t as i32;
        }
    }
    assert(first_strike_1 >= 100 && first_strike_1 < 450);

    var r_th2 = rng { 777 };
    var ws_th2 = weather::WeatherState { phase: weather::Phase.Thunder, ticks_left: 2000, cycle_enabled: false };
    var first_strike_2: i32 = -1;
    for t in 500 {
        let _ = weather::tick(ws_th2, r_th2);
        if weather::consume_lightning_pending(ws_th2) && first_strike_2 < 0 {
            first_strike_2 = t as i32;
        }
    }
    assert(first_strike_1 == first_strike_2);

    // 5. world::tick preserves pending weather_changed flag set by /weather commands or sleep
    weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);
    w.weather_changed = true;
    world::tick(w);
    assert(w.weather_changed);
    w.weather_changed = false;
    world::tick(w);
    assert(!w.weather_changed);

    // 6. Smooth rain/thunder intro & outro ramp (0.01/tick = 100 ticks) + Java/Bedrock packet encoding
    var r_smooth = rng { 555 };
    var ws_smooth = weather::WeatherState { phase: weather::Phase.Clear, ticks_left: 6000, cycle_enabled: false };
    weather::set_phase(ws_smooth, weather::Phase.Rain, 6000);
    // Initial transition does NOT snap rain_level to 1.0
    assert(ws_smooth.rain_level == 0.0);
    for t in 100 {
        let _ = weather::tick(ws_smooth, r_smooth);
        assert(ws_smooth.rain_level_changed);
        assert(!ws_smooth.thunder_level_changed);
        if t < 99 {
            assert(ws_smooth.rain_level > 0.0 && ws_smooth.rain_level < 1.0);
        }
    }
    assert(ws_smooth.rain_level == 1.0);
    let _ = weather::tick(ws_smooth, r_smooth);
    assert(!ws_smooth.rain_level_changed && ws_smooth.rain_level == 1.0);

    // Smooth thunder intro while rain stays at 1.0
    weather::set_phase(ws_smooth, weather::Phase.Thunder, 6000);
    for t in 100 {
        let _ = weather::tick(ws_smooth, r_smooth);
        assert(!ws_smooth.rain_level_changed);
        assert(ws_smooth.thunder_level_changed);
        if t < 99 {
            assert(ws_smooth.thunder_level > 0.0 && ws_smooth.thunder_level < 1.0);
        }
    }
    assert(ws_smooth.thunder_level == 1.0);

    // Smooth rain + thunder outro (1.0 -> 0.0 over 100 ticks)
    weather::set_phase(ws_smooth, weather::Phase.Clear, 6000);
    assert(ws_smooth.rain_level == 1.0 && ws_smooth.thunder_level == 1.0);
    for t in 100 {
        let _ = weather::tick(ws_smooth, r_smooth);
        assert(ws_smooth.rain_level_changed && ws_smooth.thunder_level_changed);
        if t < 99 {
            assert(ws_smooth.rain_level > 0.0 && ws_smooth.rain_level < 1.0);
            assert(ws_smooth.thunder_level > 0.0 && ws_smooth.thunder_level < 1.0);
        }
    }
    assert(ws_smooth.rain_level == 0.0 && ws_smooth.thunder_level == 0.0);
    let _ = weather::tick(ws_smooth, r_smooth);
    assert(!ws_smooth.rain_level_changed && !ws_smooth.thunder_level_changed);

    // Java encode_weather emits gradual level (not snapped 1.0) and encode_weather_levels emits only changed fields
    var jp_trans: u8[>..] = [];
    java_packets::encode_weather(jp_trans, true, 0.0, 0.0);
    var jp_snap: u8[>..] = [];
    java_packets::encode_weather(jp_snap, true, 1.0, 0.0);
    assert(jp_trans.len > 0 && jp_trans.len == jp_snap.len && jp_trans != jp_snap);

    var jp_lvl_none: u8[>..] = [];
    java_packets::encode_weather_levels(jp_lvl_none, false, 0.5, false, 0.0);
    assert(jp_lvl_none.len == 0);

    var jp_lvl_rain: u8[>..] = [];
    java_packets::encode_weather_levels(jp_lvl_rain, true, 0.5, false, 0.0);
    var jp_lvl_both: u8[>..] = [];
    java_packets::encode_weather_levels(jp_lvl_both, true, 0.5, true, 0.25);
    assert(jp_lvl_rain.len > 0 && jp_lvl_both.len == jp_lvl_rain.len * 2);

    // Bedrock smooth transition data uses 10000 (not instant 65535 snap)
    assert(bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA == 10000);
    assert(bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA < bedrock_packets::LEVEL_EVENT_WEATHER_MAX_DATA);
}

fn test_chunk_lifecycle_dirty_unload_and_pool_reuse() {
    let tmp_world = "worlds_area12_lifecycle_tmp";
    var w = world::World {};
    var cfg = config::WorldConfig { world_type: "superflat", persistence: true, directory: "worlds_area12_lifecycle_tmp" };
    world::init(w, cfg, 505);

    let blk_before = chunk::pool_active_block_sections();
    let lgt_before = chunk::pool_active_light_sections();

    let cidx = world::ensure_chunk(w, 2, -1);
    assert(cidx >= 0 && !w.chunks[cidx].dirty);
    world::set_block(w, 35, 5, -10, blocks::DIAMOND_ORE);
    assert(w.chunks[cidx].dirty);

    // Unload flushes dirty chunk to disk and releases pooled sections back to freelist
    assert(world::unload_chunk_dim(w, world::DIM_OVERWORLD, 2, -1));
    assert(world::find_chunk(w, 2, -1) < 0);
    assert(chunk::pool_active_block_sections() == blk_before);
    assert(chunk::pool_active_light_sections() == lgt_before);

    // Reload from disk verifies persistence flush succeeded
    let cidx2 = world::ensure_chunk(w, 2, -1);
    assert(cidx2 >= 0);
    assert(world::get_block(w, 35, 5, -10) == blocks::DIAMOND_ORE);
    assert(!w.chunks[cidx2].dirty);
    assert(world::unload_chunk_dim(w, world::DIM_OVERWORLD, 2, -1));

    let _ = delete_file("worlds_area12_lifecycle_tmp/dimensions/region/r.0.-1.lwr");
    let _ = delete_dir("worlds_area12_lifecycle_tmp/dimensions/region");
    let _ = delete_dir("worlds_area12_lifecycle_tmp/dimensions");
    let _ = delete_dir(tmp_world);
}

fn run_all() {
    test_level_meta_5023_save_load_and_upgrade();
    test_anvil_5023_and_unknown_chunk_version_refusal();
    test_cross_chunk_bfs_lighting_and_relight();
    test_day_night_cycle_and_sleep_skip();
    test_weather_cycle_darkening_and_lightning();
    test_chunk_lifecycle_dirty_unload_and_pool_reuse();
    print("[PASS] test_area12_world_systems");
}

fn main() {
    run_all();
}
