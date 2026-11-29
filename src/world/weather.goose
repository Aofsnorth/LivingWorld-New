// Vanilla weather state machine: Clear -> Rain -> Thunder with smooth transitions.
namespace weather;

import std;
import core.config;

enum Phase {
    Clear,
    Rain,
    Thunder,
}

struct WeatherState {
    phase:                 Phase                    = Phase.Clear,
    ticks_left:            i32                      = 12000,
    rain_level:            f32                      = 0.0,
    thunder_level:         f32                      = 0.0,
    rain_level_changed:    bool                     = false,
    thunder_level_changed: bool                     = false,
    cycle_enabled:         bool                     = true,
    durations:             config::WeatherDurations = config::WeatherDurations {},
    lightning_cooldown:    i32                      = 0,
    lightning_pending:     bool                     = false,
}

fn phase_name(p: Phase) -> const u8[:] {
    return match p {
        Clear => "clear",
        Rain => "rain",
        Thunder => "thunder",
    };
}

fn roll_ticks(min_sec: i32, max_sec: i32, r: rng&) -> i32 {
    let lo = if min_sec > 0 { min_sec } else { 120 };
    let hi = if max_sec >= lo { max_sec } else { lo };
    if lo == hi { return lo * 20; }
    let span = hi - lo + 1;
    let sec = lo + (r.rand_int(span) as i32);
    return sec * 20;
}

fn set_phase(w: WeatherState&, p: Phase, duration_ticks: i32) {
    w.phase = p;
    w.ticks_left = if duration_ticks > 0 { duration_ticks } else { 6000 };
    if p != Phase.Thunder {
        w.lightning_cooldown = 0;
        w.lightning_pending = false;
    }
}

// Vanilla ServerLevel.resetWeatherCycle(): clears rain/thunder when players sleep through the night.
fn reset_on_sleep(w: WeatherState&, r: rng&) -> bool {
    if !w.cycle_enabled { return false; }
    if w.phase == Phase.Clear && w.rain_level <= 0.0 && w.thunder_level <= 0.0 { return false; }
    w.phase = Phase.Clear;
    w.ticks_left = roll_ticks(w.durations.clear_min_sec, w.durations.clear_max_sec, r);
    w.rain_level = 0.0;
    w.thunder_level = 0.0;
    w.rain_level_changed = true;
    w.thunder_level_changed = true;
    w.lightning_cooldown = 0;
    w.lightning_pending = false;
    return true;
}

// Vanilla Level.updateSkyBrightness() weather attenuation factor in [0.47265625, 1.0].
fn sky_brightness_factor(w: WeatherState&) -> f32 {
    let rain_fac:    f32 = 1.0 - (w.rain_level * 5.0) / 16.0;
    let thunder_fac: f32 = 1.0 - (w.thunder_level * 5.0) / 16.0;
    return rain_fac * thunder_fac;
}

// Vanilla sky darkening levels from weather alone at midday (0 = clear, 3 = full rain, 5 = full thunder).
fn sky_darkening(w: WeatherState&) -> i32 {
    let f = sky_brightness_factor(w);
    let d = ((1.0 - f) * 11.0) as i32;
    return if d < 0 { 0 } else if d > 11 { 11 } else { d };
}

fn consume_lightning_pending(w: WeatherState&) -> bool {
    if !w.lightning_pending { return false; }
    w.lightning_pending = false;
    return true;
}

// Vanilla ServerLevel.tickChunk() per-chunk lightning roll (1 in 100,000 per tick during thunderstorm).
fn roll_lightning_chunk(w: WeatherState&, r: rng&, cx: i32, cz: i32) -> i32, i32, bool {
    if w.phase != Phase.Thunder || w.rain_level < 0.2 || w.thunder_level < 0.2 {
        return 0, 0, false;
    }
    if r.rand_int(100000) == 0 {
        let lx = r.rand_int(16) as i32;
        let lz = r.rand_int(16) as i32;
        return cx * 16 + lx, cz * 16 + lz, true;
    }
    return 0, 0, false;
}

fn tick(w: WeatherState&, r: rng&) -> bool {
    var changed = false;
    if w.cycle_enabled {
        w.ticks_left--;
        if w.ticks_left <= 0 {
            changed = true;
            match w.phase {
                Clear => {
                    w.phase = Phase.Rain;
                    w.ticks_left = roll_ticks(w.durations.rain_min_sec, w.durations.rain_max_sec, r);
                },
                Rain => {
                    if (r.rand_int(3) == 0) {
                        w.phase = Phase.Thunder;
                        w.ticks_left = roll_ticks(w.durations.thunder_min_sec, w.durations.thunder_max_sec, r);
                    } else {
                        w.phase = Phase.Clear;
                        w.ticks_left = roll_ticks(w.durations.clear_min_sec, w.durations.clear_max_sec, r);
                    }
                },
                Thunder => {
                    w.phase = Phase.Clear;
                    w.ticks_left = roll_ticks(w.durations.clear_min_sec, w.durations.clear_max_sec, r);
                },
            }
        }
    }

    let target_rain:    f32 = match w.phase { Clear => 0.0, _ => 1.0 };
    let target_thunder: f32 = match w.phase { Thunder => 1.0, _ => 0.0 };
    let prev_rain:      f32 = w.rain_level;
    let prev_thunder:   f32 = w.thunder_level;

    if w.rain_level < target_rain {
        w.rain_level += 0.01;
        if w.rain_level > 0.9999 { w.rain_level = 1.0; }
    } else if w.rain_level > target_rain {
        w.rain_level -= 0.01;
        if w.rain_level < 0.0001 { w.rain_level = 0.0; }
    }

    if w.thunder_level < target_thunder {
        w.thunder_level += 0.01;
        if w.thunder_level > 0.9999 { w.thunder_level = 1.0; }
    } else if w.thunder_level > target_thunder {
        w.thunder_level -= 0.01;
        if w.thunder_level < 0.0001 { w.thunder_level = 0.0; }
    }

    w.rain_level_changed = w.rain_level != prev_rain;
    w.thunder_level_changed = w.thunder_level != prev_thunder;

    // Deterministic thunderstorm lightning strike scheduling
    if w.phase == Phase.Thunder {
        if w.lightning_cooldown <= 0 {
            w.lightning_cooldown = 100 + (r.rand_int(300) as i32);
        } else {
            w.lightning_cooldown--;
            if w.lightning_cooldown <= 0 {
                w.lightning_pending = true;
                w.lightning_cooldown = 100 + (r.rand_int(300) as i32);
            }
        }
    } else {
        w.lightning_cooldown = 0;
        w.lightning_pending = false;
    }

    return changed;
}
