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
    phase:         Phase                    = Phase.Clear,
    ticks_left:    i32                      = 12000,
    rain_level:    f32                      = 0.0,
    thunder_level: f32                      = 0.0,
    cycle_enabled: bool                     = true,
    durations:     config::WeatherDurations = config::WeatherDurations {},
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

    if w.rain_level < target_rain {
        w.rain_level += 0.01;
        if w.rain_level > 1.0 { w.rain_level = 1.0; }
    } else if w.rain_level > target_rain {
        w.rain_level -= 0.01;
        if w.rain_level < 0.0 { w.rain_level = 0.0; }
    }

    if w.thunder_level < target_thunder {
        w.thunder_level += 0.01;
        if w.thunder_level > 1.0 { w.thunder_level = 1.0; }
    } else if w.thunder_level > target_thunder {
        w.thunder_level -= 0.01;
        if w.thunder_level < 0.0 { w.thunder_level = 0.0; }
    }

    return changed;
}
