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
import lw.world.world;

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

fn test_monotonic_daytime_and_sleep_interaction() {
    // Multi-day monotonic tick progression across 24000-tick boundaries without reset or wrap
    var dt: i64 = 23995;
    for _ in 10 {
        let next = weather::advance_day_time(dt, true, false);
        assert(next == dt + 1);
        assert(next > dt);
        dt = next;
    }
    assert(dt == 24005);
    assert(weather::day_number(dt) == 1);
    assert(weather::time_of_day(dt) == 5);
    assert(weather::moon_phase(dt) == 1);

    // Crossing day 1 -> day 2 and full 8-day lunar cycle boundary (day 7 -> day 8)
    var dt2: i64 = 47998;
    for _ in 5 {
        dt2 = weather::advance_day_time(dt2, true, false);
    }
    assert(dt2 == 48003);
    assert(weather::day_number(dt2) == 2);
    assert(weather::time_of_day(dt2) == 3);
    assert(weather::moon_phase(dt2) == 2);

    var dt_lunar: i64 = 191999;
    dt_lunar = weather::advance_day_time(dt_lunar, true, false);
    assert(dt_lunar == 192000);
    assert(weather::day_number(dt_lunar) == 8);
    assert(weather::time_of_day(dt_lunar) == 0);
    assert(weather::moon_phase(dt_lunar) == 0);

    // doDaylightCycle = false freezes multi-day timestamp without losing day/phase; re-enabling resumes monotonically
    var frozen: i64 = 72500;
    for _ in 5 {
        frozen = weather::advance_day_time(frozen, false, false);
    }
    assert(frozen == 72500);
    assert(weather::day_number(frozen) == 3);
    assert(weather::time_of_day(frozen) == 500);
    assert(weather::moon_phase(frozen) == 3);
    frozen = weather::advance_day_time(frozen, true, false);
    assert(frozen == 72501);

    // always_day pins to TIME_NOON regardless of doDaylightCycle
    assert(weather::advance_day_time(72500, true, true) == weather::TIME_NOON);
    assert(weather::advance_day_time(72500, false, true) == weather::TIME_NOON);

    // Sleep skip advances monotonically from multi-day night to next day's morning (never resets to 0 or 24000)
    var r = rng { 8901 };
    var ws_sleep = weather::WeatherState {
        phase:         weather::Phase.Rain,
        rain_level:    0.8,
        thunder_level: 0.0,
        cycle_enabled: true,
    };
    let day2_night: i64 = 2 * weather::DAY_LENGTH_TICKS + 14000;
    let next_dt, weather_cleared, skipped = weather::perform_sleep_skip(day2_night, true, ws_sleep, r);
    assert(skipped);
    assert(next_dt == 72000);
    assert(weather::day_number(next_dt) == 3);
    assert(weather::time_of_day(next_dt) == 0);
    assert(weather::moon_phase(next_dt) == 3);
    assert(weather_cleared);
    assert(!weather::is_raining(ws_sleep));

    // Sleep skip with doDaylightCycle = false preserves multi-day daytime while still clearing weather
    var ws_sleep2 = weather::WeatherState {
        phase:         weather::Phase.Rain,
        rain_level:    0.9,
        thunder_level: 0.0,
        cycle_enabled: true,
    };
    let kept_dt, cleared2, skipped2 = weather::perform_sleep_skip(day2_night, false, ws_sleep2, r);
    assert(skipped2);
    assert(kept_dt == day2_night);
    assert(cleared2);

    // Explicit set-time to a higher day night continues monotonically on tick and sleep
    var set_dt: i64 = 5 * weather::DAY_LENGTH_TICKS + 13000;
    set_dt = weather::advance_day_time(set_dt, true, false);
    assert(set_dt == 133001);
    assert(weather::next_morning_time(set_dt) == 144000);

    // Negative daytime edge-case normalization
    assert(weather::day_number(-1) == 0);
    assert(weather::time_of_day(-1) == 23999);
    assert(weather::next_morning_time(-100) == 24000);
}

fn test_rain_level_threshold_transitions() {
    assert(approx_eq(weather::RAIN_ACTIVE_THRESHOLD, 0.2, 0.0001));
    assert(approx_eq(weather::THUNDER_ACTIVE_THRESHOLD, 0.9, 0.0001));

    var r = rng { 8902 };

    // 1. WeatherState ramp-up across rain_level > 0.2 threshold
    var ws = weather::WeatherState { phase: weather::Phase.Clear, ticks_left: 6000, cycle_enabled: false };
    assert(!weather::is_raining(ws));
    weather::set_phase(ws, weather::Phase.Rain, 6000);
    for _ in 19 {
        let _ = weather::tick(ws, r);
    }
    assert(approx_eq(ws.rain_level, 0.19, 0.001));
    assert(!weather::is_raining(ws));
    for _ in 2 {
        let _ = weather::tick(ws, r);
    }
    assert(approx_eq(ws.rain_level, 0.21, 0.001));
    assert(weather::is_raining(ws));

    // 2. WeatherState ramp-down from 1.0 to Clear across rain_level > 0.2 threshold
    ws.rain_level = 1.0;
    ws.o_rain_level = 1.0;
    weather::set_phase(ws, weather::Phase.Clear, 6000);
    for _ in 79 {
        let _ = weather::tick(ws, r);
    }
    assert(approx_eq(ws.rain_level, 0.21, 0.001));
    assert(weather::is_raining(ws));
    for _ in 2 {
        let _ = weather::tick(ws, r);
    }
    assert(approx_eq(ws.rain_level, 0.19, 0.001));
    assert(!weather::is_raining(ws));
    for _ in 19 {
        let _ = weather::tick(ws, r);
    }
    assert(approx_eq(ws.rain_level, 0.0, 0.0001));
    assert(!weather::is_raining(ws));

    // 3. Strict > 0.2 and multiplicative thunder > 0.9 boundaries on WeatherState
    ws.rain_level = 0.199;
    ws.thunder_level = 1.0;
    assert(!weather::is_raining(ws));
    assert(!weather::is_thundering(ws));
    ws.rain_level = 0.2;
    assert(!weather::is_raining(ws));
    assert(!weather::is_thundering(ws));
    ws.rain_level = 0.201;
    assert(weather::is_raining(ws));
    assert(!weather::is_thundering(ws));
    ws.rain_level = 0.9;
    ws.thunder_level = 1.0;
    assert(weather::is_raining(ws));
    assert(!weather::is_thundering(ws));
    ws.rain_level = 0.95;
    ws.thunder_level = 0.95;
    assert(weather::is_raining(ws));
    assert(weather::is_thundering(ws));

    // 4. Clear weather reset_on_sleep clears levels immediately; already-clear is a no-op
    ws.phase = weather::Phase.Thunder;
    ws.cycle_enabled = true;
    assert(weather::reset_on_sleep(ws, r));
    assert(ws.phase == weather::Phase.Clear);
    assert(approx_eq(ws.rain_level, 0.0, 0.0001));
    assert(approx_eq(ws.thunder_level, 0.0, 0.0001));
    assert(!weather::is_raining(ws));
    assert(!weather::is_thundering(ws));
    assert(!weather::reset_on_sleep(ws, r));

    // 5. VanillaWeatherCycle ramp-up, multiplicative thunder, and clear ramp-down across > 0.2
    var vc = weather::VanillaWeatherCycle {};
    weather::vanilla_set_rain(vc, 5000);
    for _ in 19 {
        weather::vanilla_tick(vc, r);
    }
    assert(!weather::vanilla_is_raining(vc));
    for _ in 2 {
        weather::vanilla_tick(vc, r);
    }
    assert(weather::vanilla_is_raining(vc));
    assert(!weather::vanilla_is_thundering(vc));

    vc.rain_level = 0.9;
    vc.thunder_level = 1.0;
    assert(weather::vanilla_is_raining(vc));
    assert(!weather::vanilla_is_thundering(vc));
    vc.rain_level = 0.95;
    vc.thunder_level = 0.95;
    assert(weather::vanilla_is_thundering(vc));

    // Clear weather transitions rain_level smoothly back below 0.2
    vc.rain_level = 1.0;
    vc.thunder_level = 1.0;
    weather::vanilla_set_clear(vc, 200);
    for _ in 79 {
        weather::vanilla_tick(vc, r);
    }
    assert(weather::vanilla_is_raining(vc));
    assert(!weather::vanilla_is_thundering(vc));
    for _ in 2 {
        weather::vanilla_tick(vc, r);
    }
    assert(!weather::vanilla_is_raining(vc));
    assert(vc.clear_weather_time == 119);
}

fn test_world_tick_monotonic_and_rain_threshold_sleep() {
    // 1. world::tick advances w.daytime monotonically across 24000 without wrapping to 0
    var w = world::World {};
    var cfg = config::WorldConfig {};
    cfg.world_type = "superflat";
    cfg.persistence = false;
    world::init(w, cfg, 8903);

    w.daytime = 23998;
    for _ in 4 {
        world::tick(w);
    }
    assert(w.daytime == 24002);
    assert(weather::day_number(w.daytime) == 1);
    assert(weather::time_of_day(w.daytime) == 2);
    assert(weather::moon_phase(w.daytime) == 1);

    // 2. world::skip_night_sleep advances multi-day night monotonically to next day's morning
    w.daytime = weather::DAY_LENGTH_TICKS + 14000;
    assert(world::skip_night_sleep(w));
    assert(w.daytime == 48000);
    assert(weather::day_number(w.daytime) == 2);
    assert(weather::moon_phase(w.daytime) == 2);

    // 3. perform_sleep_skip + reset_on_sleep gate strictly on rain_level > 0.2 (not phase alone)
    var r = rng { 8904 };
    var ws_sub = weather::WeatherState {
        phase:         weather::Phase.Rain,
        rain_level:    0.2,
        thunder_level: 0.0,
        cycle_enabled: true,
    };
    // 12200 is inside the rain-only window (12010..12541), outside the clear window (12542..23459)
    let dt_no, clr_no, skip_no = weather::perform_sleep_skip(12200, true, ws_sub, r);
    assert(!skip_no && !clr_no && dt_no == 12200);

    // Crossing strictly above 0.2 enables the rain sleep window and clears weather on wake
    ws_sub.rain_level = 0.21;
    let dt_ok, clr_ok, skip_ok = weather::perform_sleep_skip(12200, true, ws_sub, r);
    assert(skip_ok && clr_ok && dt_ok == 24000);
    assert(!weather::is_raining(ws_sub));

    // In clear night window (14000), ramping rain_level <= 0.2 skips night without resetting weather
    var ws_ramp = weather::WeatherState {
        phase:         weather::Phase.Rain,
        rain_level:    0.15,
        thunder_level: 0.0,
        cycle_enabled: true,
    };
    let dt_night, clr_night, skip_night = weather::perform_sleep_skip(14000, true, ws_ramp, r);
    assert(skip_night && !clr_night && dt_night == 24000);
    assert(ws_ramp.phase == weather::Phase.Rain);

    // 4. Daytime thunderstorm sleep requires effective thunder (thunder_level * rain_level) > 0.9
    var ws_th = weather::WeatherState {
        phase:         weather::Phase.Thunder,
        rain_level:    1.0,
        thunder_level: 0.85,
        cycle_enabled: true,
    };
    let dt_th_no, clr_th_no, skip_th_no = weather::perform_sleep_skip(6000, true, ws_th, r);
    assert(!skip_th_no && !clr_th_no && dt_th_no == 6000);

    ws_th.thunder_level = 0.95;
    let dt_th_ok, clr_th_ok, skip_th_ok = weather::perform_sleep_skip(6000, true, ws_th, r);
    assert(skip_th_ok && clr_th_ok && dt_th_ok == 24000);
    assert(!weather::is_thundering(ws_th));
}

fn test_weather_state_vanilla_cycle_parity() {
    var r = rng { 14009 };

    // 1. clear_weather_time suppresses active rain & thunder and holds Clear until exhausted
    var ws_clr = weather::WeatherState {};
    weather::set_thunder(ws_clr, 5000);
    ws_clr.rain_level = 1.0;
    ws_clr.thunder_level = 1.0;
    ws_clr.clear_weather_time = 4;

    // Tick 1: clears active thunder -> rain_time & thunder_time set to 0 (were active), phase -> Clear
    assert(weather::tick(ws_clr, r));
    assert(ws_clr.clear_weather_time == 3);
    assert(!ws_clr.raining && !ws_clr.thundering);
    assert(ws_clr.rain_time == 0 && ws_clr.thunder_time == 0);
    assert(ws_clr.phase == weather::Phase.Clear);
    assert(ws_clr.ticks_left == 3);
    assert(approx_eq(ws_clr.o_rain_level, 1.0, 0.0001));
    assert(approx_eq(ws_clr.rain_level, 0.99, 0.001));
    assert(approx_eq(ws_clr.thunder_level, 0.99, 0.001));

    // Ticks 2..4: flags already false -> timers held at 1 while clear_weather_time drains to 0
    for _ in 3 {
        assert(!weather::tick(ws_clr, r));
        assert(!ws_clr.raining && !ws_clr.thundering);
        assert(ws_clr.rain_time == 1 && ws_clr.thunder_time == 1);
        assert(ws_clr.phase == weather::Phase.Clear);
    }
    assert(ws_clr.clear_weather_time == 0);
    assert(ws_clr.ticks_left == 1);

    // Tick 5: both 1->0 timers flip active and roll within Vanilla Java 26.3 UniformInt bounds
    assert(weather::tick(ws_clr, r));
    assert(ws_clr.raining && ws_clr.thundering);
    assert(ws_clr.phase == weather::Phase.Thunder);
    assert(ws_clr.rain_time >= weather::VANILLA_RAIN_DURATION_MIN && ws_clr.rain_time <= weather::VANILLA_RAIN_DURATION_MAX);
    assert(ws_clr.thunder_time >= weather::VANILLA_THUNDER_DURATION_MIN && ws_clr.thunder_time <= weather::VANILLA_THUNDER_DURATION_MAX);

    // 2. Independent rain & thunder timer transitions with Vanilla ranges
    var ws_ind = weather::WeatherState {};
    ws_ind.clear_weather_time = 0;
    ws_ind.rain_time = 2;
    ws_ind.thunder_time = 1000;
    ws_ind.raining = false;
    ws_ind.thundering = false;
    assert(!weather::tick(ws_ind, r));
    assert(!ws_ind.raining && ws_ind.rain_time == 1 && ws_ind.thunder_time == 999);
    assert(ws_ind.phase == weather::Phase.Clear);

    // Rain flips true independently while thunder continues counting down
    assert(weather::tick(ws_ind, r));
    assert(ws_ind.raining && !ws_ind.thundering);
    assert(ws_ind.phase == weather::Phase.Rain);
    assert(ws_ind.thunder_time == 998);
    assert(ws_ind.rain_time >= weather::VANILLA_RAIN_DURATION_MIN && ws_ind.rain_time <= weather::VANILLA_RAIN_DURATION_MAX);
    assert(ws_ind.ticks_left == ws_ind.rain_time);

    // Rain ends -> rolls clear rain delay [12000, 180000] without disturbing thunder
    ws_ind.rain_time = 1;
    ws_ind.thunder_time = 500;
    assert(weather::tick(ws_ind, r));
    assert(!ws_ind.raining && !ws_ind.thundering && ws_ind.phase == weather::Phase.Clear);
    assert(ws_ind.thunder_time == 499);
    assert(ws_ind.rain_time >= weather::VANILLA_RAIN_DELAY_MIN && ws_ind.rain_time <= weather::VANILLA_RAIN_DELAY_MAX);

    // Thunder ends during rain -> Thunder -> Rain, rolls clear-thunder delay [12000, 180000]
    weather::set_thunder(ws_ind, 5000);
    ws_ind.thunder_time = 1;
    assert(weather::tick(ws_ind, r));
    assert(ws_ind.raining && !ws_ind.thundering && ws_ind.phase == weather::Phase.Rain);
    assert(ws_ind.rain_time == 4999);
    assert(ws_ind.thunder_time >= weather::VANILLA_THUNDER_DELAY_MIN && ws_ind.thunder_time <= weather::VANILLA_THUNDER_DELAY_MAX);

    // Zero-initialized timers roll Vanilla delays without toggling flags
    var ws_zero = weather::WeatherState { phase: weather::Phase.Clear, ticks_left: 0 };
    assert(!weather::tick(ws_zero, r));
    assert(!ws_zero.raining && !ws_zero.thundering && ws_zero.phase == weather::Phase.Clear);
    assert(ws_zero.rain_time >= weather::VANILLA_RAIN_DELAY_MIN && ws_zero.rain_time <= weather::VANILLA_RAIN_DELAY_MAX);
    assert(ws_zero.thunder_time >= weather::VANILLA_THUNDER_DELAY_MIN && ws_zero.thunder_time <= weather::VANILLA_THUNDER_DELAY_MAX);

    // 3. Dry thunder (raining=false, thundering=true) stays Phase.Clear until raining starts
    var ws_dry = weather::WeatherState {};
    ws_dry.raining = false;
    ws_dry.thundering = true;
    ws_dry.rain_time = 3;
    ws_dry.thunder_time = 500;
    assert(!weather::tick(ws_dry, r));
    assert(ws_dry.phase == weather::Phase.Clear);
    assert(approx_eq(ws_dry.rain_level, 0.0, 0.0001));
    assert(approx_eq(ws_dry.thunder_level, 0.01, 0.0005));
    assert(approx_eq(weather::get_thunder_level(ws_dry, 1.0), 0.0, 0.0001));
    assert(!weather::is_thundering(ws_dry));
    assert(weather::sky_darkening(ws_dry) == 0);
    assert(!weather::consume_lightning_pending(ws_dry));

    assert(!weather::tick(ws_dry, r));
    assert(ws_dry.phase == weather::Phase.Clear);
    assert(approx_eq(ws_dry.thunder_level, 0.02, 0.0005));

    // When rain starts while thundering is already true, phase jumps straight Clear -> Thunder
    assert(weather::tick(ws_dry, r));
    assert(ws_dry.raining && ws_dry.thundering);
    assert(ws_dry.phase == weather::Phase.Thunder);
    assert(approx_eq(ws_dry.rain_level, 0.01, 0.0005));
    assert(approx_eq(ws_dry.thunder_level, 0.03, 0.0005));
    let expected_min = if ws_dry.rain_time <= ws_dry.thunder_time { ws_dry.rain_time } else { ws_dry.thunder_time };
    assert(ws_dry.ticks_left == expected_min);

    // When rain stops while thundering remains true, phase drops Thunder -> Clear and clears lightning
    ws_dry.rain_time = 1;
    ws_dry.thunder_time = 400;
    ws_dry.lightning_pending = true;
    assert(weather::tick(ws_dry, r));
    assert(!ws_dry.raining && ws_dry.thundering);
    assert(ws_dry.phase == weather::Phase.Clear);
    assert(ws_dry.lightning_cooldown == 0 && !ws_dry.lightning_pending);

    // 4. /weather override helpers (set_clear, set_rain, set_thunder, set_phase) & reset_on_sleep
    var ws_cmd = weather::WeatherState {};
    weather::set_rain(ws_cmd, 2400);
    assert(ws_cmd.clear_weather_time == 0 && ws_cmd.rain_time == 2400 && ws_cmd.thunder_time == 2400);
    assert(ws_cmd.raining && !ws_cmd.thundering && ws_cmd.phase == weather::Phase.Rain && ws_cmd.ticks_left == 2400);

    weather::set_thunder(ws_cmd, 4000);
    assert(ws_cmd.clear_weather_time == 0 && ws_cmd.rain_time == 4000 && ws_cmd.thunder_time == 4000);
    assert(ws_cmd.raining && ws_cmd.thundering && ws_cmd.phase == weather::Phase.Thunder && ws_cmd.ticks_left == 4000);

    ws_cmd.lightning_cooldown = 150;
    ws_cmd.lightning_pending = true;
    weather::set_clear(ws_cmd, 1200);
    assert(ws_cmd.clear_weather_time == 1200 && ws_cmd.rain_time == 0 && ws_cmd.thunder_time == 0);
    assert(!ws_cmd.raining && !ws_cmd.thundering && ws_cmd.phase == weather::Phase.Clear && ws_cmd.ticks_left == 1200);
    assert(ws_cmd.lightning_cooldown == 0 && !ws_cmd.lightning_pending);

    weather::set_clear(ws_cmd, 0);
    assert(ws_cmd.clear_weather_time == 0 && ws_cmd.ticks_left == 0);
    assert(!weather::tick(ws_cmd, r));
    assert(ws_cmd.rain_time >= weather::VANILLA_RAIN_DELAY_MIN && ws_cmd.rain_time <= weather::VANILLA_RAIN_DELAY_MAX);

    weather::set_phase(ws_cmd, weather::Phase.Rain, 0);
    assert(ws_cmd.raining && !ws_cmd.thundering && ws_cmd.rain_time == weather::DEFAULT_PHASE_TICKS && ws_cmd.ticks_left == weather::DEFAULT_PHASE_TICKS);

    ws_cmd.rain_level = 0.8;
    assert(weather::reset_on_sleep(ws_cmd, r));
    assert(!ws_cmd.raining && !ws_cmd.thundering && ws_cmd.clear_weather_time == 0 && ws_cmd.thunder_time == 0);
    assert(ws_cmd.phase == weather::Phase.Clear && ws_cmd.rain_time == ws_cmd.ticks_left);
    assert(ws_cmd.rain_time >= weather::VANILLA_RAIN_DELAY_MIN && ws_cmd.rain_time <= weather::VANILLA_RAIN_DELAY_MAX);

    // 5. +/-0.01/tick level clamping and cycle_enabled=false timer freeze with live smoothing
    var ws_lvl = weather::WeatherState {};
    weather::set_thunder(ws_lvl, 300);
    ws_lvl.cycle_enabled = false;
    assert(!weather::tick(ws_lvl, r));
    assert(ws_lvl.rain_time == 300 && ws_lvl.thunder_time == 300 && ws_lvl.ticks_left == 300);
    assert(approx_eq(ws_lvl.o_rain_level, 0.0, 0.0001) && approx_eq(ws_lvl.rain_level, 0.01, 0.0005));
    assert(approx_eq(ws_lvl.o_thunder_level, 0.0, 0.0001) && approx_eq(ws_lvl.thunder_level, 0.01, 0.0005));
    assert(ws_lvl.rain_level_changed && ws_lvl.thunder_level_changed);

    // Out-of-bounds values clamp strictly to [0.0, 1.0]
    ws_lvl.rain_level = 1.5;
    ws_lvl.thunder_level = -0.25;
    assert(!weather::tick(ws_lvl, r));
    assert(ws_lvl.rain_level == 1.0 && ws_lvl.rain_level_changed);
    assert(approx_eq(ws_lvl.thunder_level, 0.01, 0.0005) && ws_lvl.thunder_level_changed);

    weather::set_clear(ws_lvl, 50);
    ws_lvl.rain_level = -0.4;
    ws_lvl.thunder_level = 1.8;
    assert(!weather::tick(ws_lvl, r));
    assert(ws_lvl.clear_weather_time == 50 && ws_lvl.ticks_left == 50);
    assert(ws_lvl.rain_level == 0.0 && ws_lvl.rain_level_changed);
    assert(approx_eq(ws_lvl.thunder_level, 0.99, 0.001) && ws_lvl.thunder_level_changed);
}

fn run_all() {
    test_time_progression_and_moon_phases();
    test_weather_levels_thresholds_and_lightning();
    test_vanilla_dual_timer_weather_cycle();
    test_sleep_eligibility_timer_and_percentage();
    test_monotonic_daytime_and_sleep_interaction();
    test_rain_level_threshold_transitions();
    test_world_tick_monotonic_and_rain_threshold_sleep();
    test_weather_state_vanilla_cycle_parity();
    print("[PASS] test_area12_ws1_time_weather");
}

fn main() {
    run_all();
}
