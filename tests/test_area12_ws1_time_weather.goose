// Area 12 WS1 Oracle Parity Tests (Java 26.3 / Protocol 777 & Bedrock 26.66 / Protocol 2225):
// - Time of day, monotonic dayTime/gameTime progression, 8 moon phases & moon brightness
// - Weather cycles (independent rain/thunder timers, clearWeatherTime, vanilla RNG ranges)
// - Smooth rain/thunder level interpolation, multiplicative thunder level, isRaining/isThundering
// - Lightning strike conditions (>0.2 rain, >0.9 effective thunder, 1/100000 chunk roll, trap roll)
// - Sleep eligibility windows (clear/rain/thunder), 100-tick deep sleep timer, playersSleepingPercentage
import std;
import lw from "../src";
import lw.core.config;
import lw.world.weather;

fn approx_eq(a: f32, b: f32, eps: f32) -> bool {
    let diff = if a >= b { a - b } else { b - a };
    return diff <= eps;
}

fn test_time_progression_and_moon_phases() {
    assert(weather::DAY_LENGTH_TICKS == 24000);
    assert(weather::TIME_DAY == 1000);
    assert(weather::TIME_NOON == 6000);
    assert(weather::TIME_NIGHT == 13000);
    assert(weather::TIME_MIDNIGHT == 18000);
    assert(weather::MOON_PHASE_COUNT == 8);

    // Day number & time-of-day extraction across multiple days
    assert(weather::day_number(0) == 0);
    assert(weather::day_number(23999) == 0);
    assert(weather::day_number(24000) == 1);
    assert(weather::day_number(48000) == 2);
    assert(weather::day_number(192000) == 8);

    assert(weather::time_of_day(0) == 0);
    assert(weather::time_of_day(23999) == 23999);
    assert(weather::time_of_day(24000) == 0);
    assert(weather::time_of_day(25000) == 1000);
    assert(weather::time_of_day(47999) == 23999);

    // 8 vanilla moon phases: (dayTime / 24000) % 8
    let expected_brightness: f32[8] = [1.0, 0.75, 0.5, 0.25, 0.0, 0.25, 0.5, 0.75];
    for d in 16 {
        let day_time:       i64 = d * 24000 + 18000;
        let expected_phase: i32 = (d % 8) as i32;
        assert(weather::moon_phase(day_time) == expected_phase);
        assert(approx_eq(weather::moon_brightness(day_time), expected_brightness[expected_phase], 0.0001));
    }
    assert(weather::moon_phase_name(0) == "full_moon");
    assert(weather::moon_phase_name(4) == "new_moon");
    assert(weather::moon_phase_name(7) == "waxing_gibbous");

    // Vanilla ClockTimeMarker WAKE_UP_FROM_SLEEP: dayTime + (24000 - (dayTime % 24000))
    assert(weather::next_morning_time(13000) == 24000);
    assert(weather::next_morning_time(18000) == 24000);
    assert(weather::next_morning_time(23999) == 24000);
    assert(weather::next_morning_time(24000) == 48000);
    assert(weather::next_morning_time(30000) == 48000);
    assert(weather::moon_phase(weather::next_morning_time(13000)) == 1);

    // Monotonic dayTime progression (does NOT wrap at 24000)
    var dt: i64 = 23998;
    for _ in 4 {
        dt = weather::advance_day_time(dt, true, false);
    }
    assert(dt == 24002);
    assert(weather::day_number(dt) == 1);
    assert(weather::time_of_day(dt) == 2);
    assert(weather::moon_phase(dt) == 1);

    // doDaylightCycle = false freezes dayTime
    assert(weather::advance_day_time(15000, false, false) == 15000);
    // always_day pins to noon
    assert(weather::advance_day_time(15000, true, true) == weather::TIME_NOON);
}

fn test_weather_levels_thresholds_and_lightning() {
    // Vanilla Level.isRaining (> 0.2) and Level.isThundering (thunder * rain > 0.9)
    var ws = weather::WeatherState { phase: weather::Phase.Thunder, ticks_left: 6000, cycle_enabled: false };
    ws.rain_level = 0.2;
    ws.thunder_level = 1.0;
    assert(!weather::is_raining(ws));
    assert(!weather::is_thundering(ws));

    ws.rain_level = 0.21;
    assert(weather::is_raining(ws));
    assert(!weather::is_thundering(ws));

    ws.rain_level = 1.0;
    ws.thunder_level = 0.9;
    assert(weather::is_raining(ws));
    assert(!weather::is_thundering(ws));

    ws.thunder_level = 0.91;
    assert(weather::is_thundering(ws));

    // Multiplicative thunder level: get_thunder_level(delta) = lerp(oThunder, thunder) * get_rain_level(delta)
    ws.o_rain_level = 0.4;
    ws.rain_level = 0.6;
    ws.o_thunder_level = 0.8;
    ws.thunder_level = 1.0;
    assert(approx_eq(weather::get_rain_level(ws, 0.5), 0.5, 0.0001));
    assert(approx_eq(weather::get_thunder_level(ws, 0.5), 0.45, 0.0001));

    // Sky brightness uses effective thunder level (thunder * rain), so rain=0 + thunder=1 -> 1.0
    var ws_dry_th = weather::WeatherState { phase: weather::Phase.Clear, rain_level: 0.0, thunder_level: 1.0 };
    assert(approx_eq(weather::sky_brightness_factor(ws_dry_th), 1.0, 0.0001));
    assert(weather::sky_darkening(ws_dry_th) == 0);

    // roll_lightning_chunk MUST enforce is_raining && is_thundering (>0.9 effective thunder)
    var r = rng { 12345 };
    var ws_low_th = weather::WeatherState {
        phase:         weather::Phase.Thunder,
        rain_level:    1.0,
        thunder_level: 0.5,
        cycle_enabled: false,
    };
    for _ in 5000 {
        let _, _, struck = weather::roll_lightning_chunk(ws_low_th, r, 2, -3);
        assert(!struck);
    }

    // Condition check helper: open sky + rain precipitation required
    var ws_full_th = weather::WeatherState {
        phase:         weather::Phase.Thunder,
        rain_level:    1.0,
        thunder_level: 1.0,
        cycle_enabled: false,
    };
    assert(weather::can_lightning_strike_at(ws_full_th, true, true));
    assert(!weather::can_lightning_strike_at(ws_full_th, false, true));
    assert(!weather::can_lightning_strike_at(ws_full_th, true, false));
    assert(!weather::can_lightning_strike_at(ws_low_th, true, true));

    // Skeleton horse trap roll: blocked by doMobSpawning=false or lightning rod below
    assert(!weather::roll_skeleton_horse_trap(r, false, 3.0, false));
    assert(!weather::roll_skeleton_horse_trap(r, true, 3.0, true));
    assert(weather::LIGHTNING_CHANCE_DENOM == 100000);
}

fn test_vanilla_dual_timer_weather_cycle() {
    assert(weather::VANILLA_RAIN_DELAY_MIN == 12000);
    assert(weather::VANILLA_RAIN_DELAY_MAX == 180000);
    assert(weather::VANILLA_RAIN_DURATION_MIN == 12000);
    assert(weather::VANILLA_RAIN_DURATION_MAX == 24000);
    assert(weather::VANILLA_THUNDER_DELAY_MIN == 12000);
    assert(weather::VANILLA_THUNDER_DELAY_MAX == 180000);
    assert(weather::VANILLA_THUNDER_DURATION_MIN == 3600);
    assert(weather::VANILLA_THUNDER_DURATION_MAX == 15600);

    var r = rng { 26001 };
    var vc = weather::VanillaWeatherCycle {};

    // 1. clear_weather_time forces clear until exhausted
    weather::vanilla_set_clear(vc, 5);
    assert(vc.clear_weather_time == 5 && !vc.raining && !vc.thundering);
    for _ in 5 {
        weather::vanilla_tick(vc, r);
    }
    assert(vc.clear_weather_time == 0 && !vc.raining && !vc.thundering);

    // 2. Rain countdown toggles raining=true when rain_time reaches 0, then rolls RAIN_DURATION on next tick
    vc.clear_weather_time = 0;
    vc.raining = false;
    vc.rain_time = 2;
    vc.thundering = false;
    vc.thunder_time = 1000;
    weather::vanilla_tick(vc, r);
    assert(!vc.raining && vc.rain_time == 1);
    weather::vanilla_tick(vc, r);
    assert(vc.raining && vc.rain_time == 0);
    weather::vanilla_tick(vc, r);
    assert(vc.raining);
    assert(vc.rain_time >= weather::VANILLA_RAIN_DURATION_MIN && vc.rain_time <= weather::VANILLA_RAIN_DURATION_MAX);

    // 3. Thunder countdown toggles independently and rolls THUNDER_DURATION
    vc.thundering = false;
    vc.thunder_time = 1;
    weather::vanilla_tick(vc, r);
    assert(vc.thundering && vc.thunder_time == 0);
    weather::vanilla_tick(vc, r);
    assert(vc.thundering);
    assert(vc.thunder_time >= weather::VANILLA_THUNDER_DURATION_MIN && vc.thunder_time <= weather::VANILLA_THUNDER_DURATION_MAX);

    // 4. Smooth level interpolation tracks o_rain_level & o_thunder_level
    var vc2 = weather::VanillaWeatherCycle {};
    weather::vanilla_set_thunder(vc2, 5000);
    for _ in 100 {
        weather::vanilla_tick(vc2, r);
    }
    assert(approx_eq(vc2.rain_level, 1.0, 0.0001));
    assert(approx_eq(vc2.thunder_level, 1.0, 0.0001));
    assert(weather::vanilla_is_raining(vc2));
    assert(weather::vanilla_is_thundering(vc2));

    // 5. Vanilla reset_weather_cycle clears flags/timers and lets levels ramp down smoothly
    weather::vanilla_reset_weather_cycle(vc2);
    assert(!vc2.raining && !vc2.thundering && vc2.rain_time == 0 && vc2.thunder_time == 0);
    // Levels ramp down over 100 ticks (not snapped)
    weather::vanilla_tick(vc2, r);
    assert(approx_eq(vc2.rain_level, 0.99, 0.001));
    assert(approx_eq(vc2.thunder_level, 0.99, 0.001));

    // 6. cycle_enabled = false freezes timers while still smoothing rain/thunder levels
    vc2.cycle_enabled = false;
    vc2.rain_time = 77;
    vc2.thunder_time = 88;
    weather::vanilla_tick(vc2, r);
    assert(vc2.rain_time == 77 && vc2.thunder_time == 88);
    assert(approx_eq(vc2.rain_level, 0.98, 0.001));
    assert(approx_eq(vc2.thunder_level, 0.98, 0.001));
}

fn test_sleep_eligibility_timer_and_percentage() {
    assert(weather::SLEEP_DURATION_TICKS == 100);

    // Clear sky sleep window: 12542..23459 (inclusive)
    assert(!weather::can_sleep_at(12541, false, false));
    assert(weather::can_sleep_at(12542, false, false));
    assert(weather::can_sleep_at(18000, false, false));
    assert(weather::can_sleep_at(23459, false, false));
    assert(!weather::can_sleep_at(23460, false, false));
    // Multi-day dayTime uses time_of_day
    assert(weather::can_sleep_at(24000 + 12542, false, false));
    assert(!weather::can_sleep_at(48000 + 6000, false, false));

    // Rain sleep window: 12010..23991 (inclusive)
    assert(!weather::can_sleep_at(12009, true, false));
    assert(weather::can_sleep_at(12010, true, false));
    assert(weather::can_sleep_at(23991, true, false));
    assert(!weather::can_sleep_at(23992, true, false));

    // Thunderstorm: always sleepable
    assert(weather::can_sleep_at(0, true, true));
    assert(weather::can_sleep_at(6000, true, true));
    assert(weather::can_sleep_at(12000, true, true));

    // playersSleepingPercentage formula: max(1, ceil(active * pct / 100.0))
    assert(weather::can_sleep_through_nights(0));
    assert(weather::can_sleep_through_nights(50));
    assert(weather::can_sleep_through_nights(100));
    assert(!weather::can_sleep_through_nights(101));

    assert(weather::sleepers_needed(1, 100) == 1);
    assert(weather::sleepers_needed(4, 100) == 4);
    assert(weather::sleepers_needed(4, 50) == 2);
    assert(weather::sleepers_needed(3, 50) == 2);
    assert(weather::sleepers_needed(3, 1) == 1);
    assert(weather::sleepers_needed(3, 0) == 1);
    assert(weather::sleepers_needed(0, 100) == 1);
    assert(weather::sleepers_needed(2, 101) == 3);

    // SleepStatus 100-tick deep sleep evaluation
    var ss = weather::SleepStatus {
        active_players:        4,
        sleeping_players:      2,
        deep_sleeping_players: 1,
    };
    // 50% of 4 = 2 needed: 2 sleeping (enough), only 1 deep sleeping (not ready yet)
    assert(weather::are_enough_sleeping(ss, 50));
    assert(!weather::are_enough_deep_sleeping(ss, 50));
    assert(!weather::should_skip_night(ss, 50));

    // Once 2 players reach 100 sleep ticks -> ready to skip night
    ss.deep_sleeping_players = 2;
    assert(weather::are_enough_deep_sleeping(ss, 50));
    assert(weather::should_skip_night(ss, 50));

    // 101% disables night skip even if all players are deep sleeping
    var ss_all = weather::SleepStatus {
        active_players:        2,
        sleeping_players:      2,
        deep_sleeping_players: 2,
    };
    assert(!weather::should_skip_night(ss_all, 101));

    // Spectator exclusion & incremental SleepStatus builder
    var ss_dyn = weather::SleepStatus {};
    weather::sleep_status_reset(ss_dyn);
    weather::sleep_status_add_player(ss_dyn, true, false, 0);   // spectator ignored
    weather::sleep_status_add_player(ss_dyn, false, true, 99);  // sleeping, not deep yet
    weather::sleep_status_add_player(ss_dyn, false, true, 100); // deep sleeping
    assert(ss_dyn.active_players == 2);
    assert(ss_dyn.sleeping_players == 2);
    assert(ss_dyn.deep_sleeping_players == 1);
    assert(weather::are_enough_sleeping(ss_dyn, 100));
    assert(!weather::are_enough_deep_sleeping(ss_dyn, 100));
    assert(weather::should_skip_night(ss_dyn, 50));
    weather::sleep_status_remove_all_sleepers(ss_dyn);
    assert(ss_dyn.sleeping_players == 0 && ss_dyn.deep_sleeping_players == 0);

    // End-to-end sleep skip execution helper
    var r = rng { 777 };
    var ws = weather::WeatherState {
        phase:         weather::Phase.Thunder,
        rain_level:    1.0,
        thunder_level: 1.0,
        cycle_enabled: true,
    };
    let next_dt, weather_cleared, skipped = weather::perform_sleep_skip(13500, true, ws, r);
    assert(skipped);
    assert(next_dt == 24000);
    assert(weather_cleared);
    assert(ws.phase == weather::Phase.Clear);

    // With doDaylightCycle=false and doWeatherCycle=false: preserves both
    var ws_keep = weather::WeatherState {
        phase:         weather::Phase.Rain,
        rain_level:    1.0,
        thunder_level: 0.0,
        cycle_enabled: false,
    };
    let next_dt2, weather_cleared2, skipped2 = weather::perform_sleep_skip(14000, false, ws_keep, r);
    assert(skipped2);
    assert(next_dt2 == 14000);
    assert(!weather_cleared2);
    assert(ws_keep.phase == weather::Phase.Rain);
}

fn run_all() {
    test_time_progression_and_moon_phases();
    test_weather_levels_thresholds_and_lightning();
    test_vanilla_dual_timer_weather_cycle();
    test_sleep_eligibility_timer_and_percentage();
    print("[PASS] test_area12_ws1_time_weather");
}

fn main() {
    run_all();
}
