// Vanilla Overworld time-of-day, monotonic dayTime progression, moon phases, and wake-up math.
// Matches Java 26.3 (Protocol 777 / ClockTimeMarker) and Bedrock 26.66 (Protocol 2225).
//
// Public invariants:
// - `DAY_LENGTH_TICKS = 24000`, `MOON_PHASE_COUNT = 8`; `day_number` clamps negative `day_time` to `0`.
// - `next_morning_time` advances strictly forward to the next `24000`-tick boundary so day count and moon phase never regress.
namespace weather;

import std;

const DAY_LENGTH_TICKS: i64 = 24000;
const TIME_DAY:         i64 = 1000;
const TIME_NOON:        i64 = 6000;
const TIME_NIGHT:       i64 = 13000;
const TIME_MIDNIGHT:    i64 = 18000;
const MOON_PHASE_COUNT: i64 = 8;

const MOON_BRIGHTNESS_LUT: f32[8] = [1.0, 0.75, 0.5, 0.25, 0.0, 0.25, 0.5, 0.75];

fn day_number(day_time: i64) -> i64 {
    if day_time <= 0 { return 0; }
    return day_time / DAY_LENGTH_TICKS;
}

fn time_of_day(day_time: i64) -> i64 {
    let rem = day_time % DAY_LENGTH_TICKS;
    return if rem < 0 { rem + DAY_LENGTH_TICKS } else { rem };
}

// Vanilla 8-phase lunar cycle: (dayTime / 24000) % 8.
fn moon_phase(day_time: i64) -> i32 {
    return (day_number(day_time) % MOON_PHASE_COUNT) as i32;
}

fn moon_phase_name(phase: i32) -> const u8[:] {
    let rem = phase % (MOON_PHASE_COUNT as i32);
    let idx = if rem < 0 { rem + (MOON_PHASE_COUNT as i32) } else { rem };
    return match idx {
        0 => "full_moon",
        1 => "waning_gibbous",
        2 => "last_quarter",
        3 => "waning_crescent",
        4 => "new_moon",
        5 => "waxing_crescent",
        6 => "first_quarter",
        7 => "waxing_gibbous",
        _ => "full_moon",
    };
}

fn moon_brightness(day_time: i64) -> f32 {
    let idx = moon_phase(day_time);
    return MOON_BRIGHTNESS_LUT[idx];
}

// Vanilla Java 26.3 ClockTimeMarker.resolveTimeToMoveTo() for WAKE_UP_FROM_SLEEP (ticks=0, period=24000):
// Advances monotonically to the next 24000-tick day boundary so day count and moon phase advance.
fn next_morning_time(day_time: i64) -> i64 {
    let base = if day_time < 0 { 0 } else { day_time };
    let tod = base % DAY_LENGTH_TICKS;
    let delta = DAY_LENGTH_TICKS - tod;
    if base > 9223372036854775807 - delta { return 9223372036854775807; }
    return base + delta;
}

// Monotonic Overworld dayTime tick step (preserves day count & moon phase).
fn advance_day_time(day_time: i64, do_daylight_cycle: bool, always_day: bool) -> i64 {
    if always_day { return TIME_NOON; }
    if !do_daylight_cycle { return day_time; }
    if day_time >= 9223372036854775807 { return day_time; }
    return day_time + 1;
}
