// Vanilla weather state machine: Clear -> Rain -> Thunder with smooth transitions,
// exact Java 26.3 dual-timer cycle, multiplicative thunder levels, and lightning conditions.
//
// Public invariants:
// - `rain_level` and `thunder_level` transition smoothly in `[0.0, 1.0]` by `WEATHER_LEVEL_STEP (0.01)` per 20 Hz tick,
//   snapping at `0.0001`/`0.9999`; active thresholds are `rain >= 0.2` and `thunder >= 0.9`.
// - Dual-timer RNG bounds match Java 26.3 `ServerLevel` UniformInt constants; sky darkening caps at `SKY_DARKENING_MAX = 11`.
namespace weather;

import std;
import core.config;
import world.weather_time;
import world.weather_sleep;

const TICKS_PER_SECOND:         i32 = 20;
const DEFAULT_CLEAR_TICKS:      i32 = 12000;
const DEFAULT_PHASE_TICKS:      i32 = 6000;
const MIN_FALLBACK_SEC:         i32 = 120;
const WEATHER_LEVEL_STEP:       f32 = 0.01;
const WEATHER_LEVEL_SNAP_HI:    f32 = 0.9999;
const WEATHER_LEVEL_SNAP_LO:    f32 = 0.0001;
const RAIN_ACTIVE_THRESHOLD:    f32 = 0.2;
const THUNDER_ACTIVE_THRESHOLD: f32 = 0.9;
const SKY_WEATHER_WEIGHT:       f32 = 5.0;
const SKY_WEATHER_DIVISOR:      f32 = 16.0;
const SKY_DARKENING_MAX:        i32 = 11;
const LIGHTNING_CHANCE_DENOM:   i32 = 100000;
const LIGHTNING_COOLDOWN_MIN:   i32 = 100;
const LIGHTNING_COOLDOWN_SPAN:  i32 = 300;
const SKELETON_TRAP_SCALE:      f64 = 0.01;

// Vanilla Java 26.3 ServerLevel UniformInt weather RNG bounds (ticks, inclusive).
const VANILLA_RAIN_DELAY_MIN:       i32 = 12000;
const VANILLA_RAIN_DELAY_MAX:       i32 = 180000;
const VANILLA_RAIN_DURATION_MIN:    i32 = 12000;
const VANILLA_RAIN_DURATION_MAX:    i32 = 24000;
const VANILLA_THUNDER_DELAY_MIN:    i32 = 12000;
const VANILLA_THUNDER_DELAY_MAX:    i32 = 180000;
const VANILLA_THUNDER_DURATION_MIN: i32 = 3600;
const VANILLA_THUNDER_DURATION_MAX: i32 = 15600;

enum Phase {
    Clear,
    Rain,
    Thunder,
}

struct WeatherState {
    phase:                 Phase                    = Phase.Clear,
    ticks_left:            i32                      = DEFAULT_CLEAR_TICKS,
    o_rain_level:          f32                      = 0.0,
    rain_level:            f32                      = 0.0,
    o_thunder_level:       f32                      = 0.0,
    thunder_level:         f32                      = 0.0,
    rain_level_changed:    bool                     = false,
    thunder_level_changed: bool                     = false,
    cycle_enabled:         bool                     = true,
    durations:             config::WeatherDurations = config::WeatherDurations {},
    lightning_cooldown:    i32                      = 0,
    lightning_pending:     bool                     = false,
}

// Vanilla Java 26.3 ServerLevel / WeatherData independent dual-timer weather cycle.
struct VanillaWeatherCycle {
    clear_weather_time:    i32  = 0,
    rain_time:             i32  = 0,
    thunder_time:          i32  = 0,
    raining:               bool = false,
    thundering:            bool = false,
    cycle_enabled:         bool = true,
    o_rain_level:          f32  = 0.0,
    rain_level:            f32  = 0.0,
    o_thunder_level:       f32  = 0.0,
    thunder_level:         f32  = 0.0,
    rain_level_changed:    bool = false,
    thunder_level_changed: bool = false,
}

fn phase_name(p: Phase) -> const u8[:] {
    return match p {
        Clear => "clear",
        Rain => "rain",
        Thunder => "thunder",
    };
}

fn clamp_unit_f32(v: f32) -> f32 {
    if v != v || v < 0.0 { return 0.0; }
    if v > 1.0 { return 1.0; }
    return v;
}

fn lerp_f32(delta: f32, a: f32, b: f32) -> f32 {
    return a + delta * (b - a);
}

fn step_weather_level(cur: f32, target: f32) -> f32 {
    let c = clamp_unit_f32(cur);
    let t = clamp_unit_f32(target);
    if c < t {
        let next = c + WEATHER_LEVEL_STEP;
        return if next > WEATHER_LEVEL_SNAP_HI { 1.0 } else if next > t { t } else { next };
    }
    if c > t {
        let next = c - WEATHER_LEVEL_STEP;
        return if next < WEATHER_LEVEL_SNAP_LO { 0.0 } else if next < t { t } else { next };
    }
    return c;
}

fn roll_uniform_ticks(lo: i32, hi: i32, r: rng&) -> i32 {
    if hi <= lo { return lo; }
    let span = hi - lo + 1;
    return lo + (r.rand_int(span) as i32);
}

fn roll_ticks(min_sec: i32, max_sec: i32, r: rng&) -> i32 {
    let lo = if min_sec > 0 { min_sec } else { MIN_FALLBACK_SEC };
    let hi = if max_sec >= lo { max_sec } else { lo };
    if lo == hi { return lo * TICKS_PER_SECOND; }
    let span = hi - lo + 1;
    let sec = lo + (r.rand_int(span) as i32);
    return sec * TICKS_PER_SECOND;
}

fn set_phase(w: WeatherState&, p: Phase, duration_ticks: i32) {
    w.phase = p;
    w.ticks_left = if duration_ticks > 0 { duration_ticks } else { DEFAULT_PHASE_TICKS };
    if p != Phase.Thunder {
        w.lightning_cooldown = 0;
        w.lightning_pending = false;
    }
}

// Vanilla Level.getRainLevel(delta): Mth.lerp(delta, oRainLevel, rainLevel).
fn get_rain_level(w: WeatherState&, delta: f32) -> f32 {
    return clamp_unit_f32(lerp_f32(delta, w.o_rain_level, w.rain_level));
}

// Vanilla Level.getThunderLevel(delta): Mth.lerp(delta, oThunderLevel, thunderLevel) * getRainLevel(delta).
fn get_thunder_level(w: WeatherState&, delta: f32) -> f32 {
    let raw = clamp_unit_f32(lerp_f32(delta, w.o_thunder_level, w.thunder_level));
    return raw * get_rain_level(w, delta);
}

// Vanilla Level.isRaining(): getRainLevel(1.0) > 0.2.
fn is_raining(w: WeatherState&) -> bool {
    return w.rain_level > RAIN_ACTIVE_THRESHOLD;
}

// Vanilla Level.isThundering(): getThunderLevel(1.0) > 0.9 (multiplicative with rain_level).
fn is_thundering(w: WeatherState&) -> bool {
    return (w.thunder_level * w.rain_level) > THUNDER_ACTIVE_THRESHOLD;
}

// Vanilla ServerLevel.resetWeatherCycle(): clears rain/thunder when players sleep through the night.
fn reset_on_sleep(w: WeatherState&, r: rng&) -> bool {
    if !w.cycle_enabled { return false; }
    if w.phase == Phase.Clear && w.rain_level <= 0.0 && w.thunder_level <= 0.0 { return false; }
    w.phase = Phase.Clear;
    w.ticks_left = roll_ticks(w.durations.clear_min_sec, w.durations.clear_max_sec, r);
    w.o_rain_level = w.rain_level;
    w.o_thunder_level = w.thunder_level;
    w.rain_level = 0.0;
    w.thunder_level = 0.0;
    w.rain_level_changed = true;
    w.thunder_level_changed = true;
    w.lightning_cooldown = 0;
    w.lightning_pending = false;
    return true;
}

// Full sleep night-skip execution: checks eligibility, advances dayTime to next morning when
// doDaylightCycle is enabled, and clears weather when doWeatherCycle is enabled.
fn perform_sleep_skip(
    day_time:          i64,
    do_daylight_cycle: bool,
    w:                 WeatherState&,
    r:                 rng&,
) -> i64, bool, bool {
    let raining = is_raining(w) || w.phase != Phase.Clear;
    let thundering = is_thundering(w) || w.phase == Phase.Thunder;
    if !can_sleep_at(day_time, raining, thundering) {
        return day_time, false, false;
    }
    let next_time = if do_daylight_cycle { next_morning_time(day_time) } else { day_time };
    let weather_cleared = reset_on_sleep(w, r);
    return next_time, weather_cleared, true;
}

// Vanilla Level.updateSkyBrightness() weather attenuation factor in [0.47265625, 1.0].
// Uses effective thunder level (thunder_level * rain_level) per Vanilla Level.getThunderLevel(1.0).
fn sky_brightness_factor(w: WeatherState&) -> f32 {
    let eff_thunder = w.thunder_level * w.rain_level;
    let rain_fac:    f32 = 1.0 - (w.rain_level * SKY_WEATHER_WEIGHT) / SKY_WEATHER_DIVISOR;
    let thunder_fac: f32 = 1.0 - (eff_thunder * SKY_WEATHER_WEIGHT) / SKY_WEATHER_DIVISOR;
    return rain_fac * thunder_fac;
}

// Vanilla sky darkening levels from weather alone at midday (0 = clear, 3 = full rain, 5 = full thunder).
fn sky_darkening(w: WeatherState&) -> i32 {
    let f = sky_brightness_factor(w);
    let d = ((1.0 - f) * SKY_DARKENING_MAX) as i32;
    return if d < 0 { 0 } else if d > SKY_DARKENING_MAX { SKY_DARKENING_MAX } else { d };
}

fn consume_lightning_pending(w: WeatherState&) -> bool {
    if !w.lightning_pending { return false; }
    w.lightning_pending = false;
    return true;
}

// Vanilla ServerLevel.tickThunder() environmental conditions for a lightning strike at a column.
fn can_lightning_strike_at(w: WeatherState&, has_sky_access: bool, biome_has_rain: bool) -> bool {
    return is_raining(w) && is_thundering(w) && has_sky_access && biome_has_rain;
}

// Vanilla ServerLevel.tickThunder() per-chunk lightning roll (1 in 100,000 per tick when isRaining && isThundering).
fn roll_lightning_chunk(w: WeatherState&, r: rng&, cx: i32, cz: i32) -> i32, i32, bool {
    if !is_raining(w) || !is_thundering(w) {
        return 0, 0, false;
    }
    if r.rand_int(LIGHTNING_CHANCE_DENOM) == 0 {
        let lx = r.rand_int(16) as i32;
        let lz = r.rand_int(16) as i32;
        return cx * 16 + lx, cz * 16 + lz, true;
    }
    return 0, 0, false;
}

// Vanilla ServerLevel.tickThunder() skeleton horse trap check:
// doMobSpawning && random.nextDouble() < effectiveDifficulty * 0.01 && !belowIsLightningRod.
fn roll_skeleton_horse_trap(
    r:                      rng&,
    do_mob_spawning:        bool,
    effective_difficulty:   f64,
    below_is_lightning_rod: bool,
) -> bool {
    if !do_mob_spawning || below_is_lightning_rod || effective_difficulty <= 0.0 {
        return false;
    }
    let threshold = effective_difficulty * SKELETON_TRAP_SCALE;
    let roll = (r.rand_int(1000000) as f64) / 1000000.0;
    return roll < threshold;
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
                    if r.rand_int(3) == 0 {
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

    w.o_rain_level = prev_rain;
    w.o_thunder_level = prev_thunder;
    w.rain_level = step_weather_level(w.rain_level, target_rain);
    w.thunder_level = step_weather_level(w.thunder_level, target_thunder);

    w.rain_level_changed = w.rain_level != prev_rain;
    w.thunder_level_changed = w.thunder_level != prev_thunder;

    // Deterministic thunderstorm lightning strike scheduling
    if w.phase == Phase.Thunder {
        if w.lightning_cooldown <= 0 {
            w.lightning_cooldown = LIGHTNING_COOLDOWN_MIN + (r.rand_int(LIGHTNING_COOLDOWN_SPAN) as i32);
        } else {
            w.lightning_cooldown--;
            if w.lightning_cooldown <= 0 {
                w.lightning_pending = true;
                w.lightning_cooldown = LIGHTNING_COOLDOWN_MIN + (r.rand_int(LIGHTNING_COOLDOWN_SPAN) as i32);
            }
        }
    } else {
        w.lightning_cooldown = 0;
        w.lightning_pending = false;
    }

    return changed;
}

// --- Exact Vanilla Java 26.3 ServerLevel.advanceWeatherCycle() / resetWeatherCycle() ---

fn vanilla_set_clear(vc: VanillaWeatherCycle&, duration_ticks: i32) {
    vc.clear_weather_time = if duration_ticks > 0 { duration_ticks } else { 0 };
    vc.rain_time = 0;
    vc.thunder_time = 0;
    vc.raining = false;
    vc.thundering = false;
}

fn vanilla_set_rain(vc: VanillaWeatherCycle&, duration_ticks: i32) {
    vc.clear_weather_time = 0;
    vc.rain_time = if duration_ticks > 0 { duration_ticks } else { DEFAULT_CLEAR_TICKS };
    vc.thunder_time = vc.rain_time;
    vc.raining = true;
    vc.thundering = false;
}

fn vanilla_set_thunder(vc: VanillaWeatherCycle&, duration_ticks: i32) {
    vc.clear_weather_time = 0;
    vc.rain_time = if duration_ticks > 0 { duration_ticks } else { DEFAULT_CLEAR_TICKS };
    vc.thunder_time = vc.rain_time;
    vc.raining = true;
    vc.thundering = true;
}

fn vanilla_reset_weather_cycle(vc: VanillaWeatherCycle&) {
    vc.rain_time = 0;
    vc.raining = false;
    vc.thunder_time = 0;
    vc.thundering = false;
}

fn vanilla_get_rain_level(vc: VanillaWeatherCycle&, delta: f32) -> f32 {
    return clamp_unit_f32(lerp_f32(delta, vc.o_rain_level, vc.rain_level));
}

fn vanilla_get_thunder_level(vc: VanillaWeatherCycle&, delta: f32) -> f32 {
    let raw = clamp_unit_f32(lerp_f32(delta, vc.o_thunder_level, vc.thunder_level));
    return raw * vanilla_get_rain_level(vc, delta);
}

fn vanilla_is_raining(vc: VanillaWeatherCycle&) -> bool {
    return vc.rain_level > RAIN_ACTIVE_THRESHOLD;
}

fn vanilla_is_thundering(vc: VanillaWeatherCycle&) -> bool {
    return (vc.thunder_level * vc.rain_level) > THUNDER_ACTIVE_THRESHOLD;
}

fn vanilla_tick(vc: VanillaWeatherCycle&, r: rng&) {
    if vc.cycle_enabled {
        var clear_t = vc.clear_weather_time;
        var thunder_t = vc.thunder_time;
        var rain_t = vc.rain_time;
        var is_th = vc.thundering;
        var is_rn = vc.raining;

        if clear_t > 0 {
            clear_t--;
            thunder_t = if is_th { 0 } else { 1 };
            rain_t = if is_rn { 0 } else { 1 };
            is_th = false;
            is_rn = false;
        } else {
            if thunder_t > 0 {
                thunder_t--;
                if thunder_t == 0 {
                    is_th = !is_th;
                }
            } else if is_th {
                thunder_t = roll_uniform_ticks(VANILLA_THUNDER_DURATION_MIN, VANILLA_THUNDER_DURATION_MAX, r);
            } else {
                thunder_t = roll_uniform_ticks(VANILLA_THUNDER_DELAY_MIN, VANILLA_THUNDER_DELAY_MAX, r);
            }

            if rain_t > 0 {
                rain_t--;
                if rain_t == 0 {
                    is_rn = !is_rn;
                }
            } else if is_rn {
                rain_t = roll_uniform_ticks(VANILLA_RAIN_DURATION_MIN, VANILLA_RAIN_DURATION_MAX, r);
            } else {
                rain_t = roll_uniform_ticks(VANILLA_RAIN_DELAY_MIN, VANILLA_RAIN_DELAY_MAX, r);
            }
        }

        vc.clear_weather_time = clear_t;
        vc.thunder_time = thunder_t;
        vc.rain_time = rain_t;
        vc.thundering = is_th;
        vc.raining = is_rn;
    }

    let prev_rain = vc.rain_level;
    let prev_thunder = vc.thunder_level;
    vc.o_rain_level = prev_rain;
    vc.o_thunder_level = prev_thunder;
    vc.thunder_level = step_weather_level(vc.thunder_level, if vc.thundering { 1.0 } else { 0.0 });
    vc.rain_level = step_weather_level(vc.rain_level, if vc.raining { 1.0 } else { 0.0 });
    vc.rain_level_changed = vc.rain_level != prev_rain;
    vc.thunder_level_changed = vc.thunder_level != prev_thunder;
}
