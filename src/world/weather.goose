// Vanilla weather state machine with smooth transitions, exact Java 26.3 independent
// dual-timer cycle, multiplicative thunder levels, and lightning conditions.
//
// Public invariants:
// - `rain_level` and `thunder_level` transition smoothly in `[0.0, 1.0]` by `WEATHER_LEVEL_STEP (0.01)` per 20 Hz tick,
//   snapping at `0.0001`/`0.9999`; active thresholds are `rain_level > 0.2` and `thunder_level * rain_level > 0.9`.
// - Dual-timer RNG bounds match Java 26.3 `ServerLevel` UniformInt constants; sky darkening caps at `SKY_DARKENING_MAX = 11`.
// - `WeatherState::phase` reflects `(raining, thundering)`: `Thunder` when both true, `Rain` when raining only, `Clear` otherwise.
namespace weather;

import std;
import core.config;
import world.weather_time;
import world.weather_sleep;

const TICKS_PER_SECOND:         i32 = 20;
const DEFAULT_CLEAR_TICKS:      i32 = 12000;
const DEFAULT_PHASE_TICKS:      i32 = 6000;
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
    clear_weather_time:    i32                      = 0,
    rain_time:             i32                      = 0,
    thunder_time:          i32                      = 0,
    raining:               bool                     = false,
    thundering:            bool                     = false,
    cycle_synced:          bool                     = false,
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
    let span: i64 = (hi as i64) - lo + 1;
    return (lo + r.rand_int(span)) as i32;
}

fn resolve_duration_bounds(min_sec: i32, max_sec: i32, default_lo: i32, default_hi: i32) -> i32, i32 {
    let clamped_min = if min_sec > 100000000 { 100000000 } else { min_sec };
    let clamped_max = if max_sec > 100000000 { 100000000 } else { max_sec };
    let lo = if clamped_min > 0 { clamped_min * TICKS_PER_SECOND } else { default_lo };
    let raw_hi = if clamped_max > 0 { clamped_max * TICKS_PER_SECOND } else { default_hi };
    let hi = if raw_hi >= lo { raw_hi } else { lo };
    return lo, hi;
}

fn phase_from_flags(raining: bool, thundering: bool) -> Phase {
    if !raining { return Phase.Clear; }
    if thundering { return Phase.Thunder; }
    return Phase.Rain;
}

fn effective_ticks_left(w: WeatherState&) -> i32 {
    if w.clear_weather_time > 0 { return w.clear_weather_time; }
    if w.raining && w.thundering {
        if w.rain_time > 0 && w.thunder_time > 0 {
            return if w.rain_time <= w.thunder_time { w.rain_time } else { w.thunder_time };
        }
        return if w.rain_time > 0 { w.rain_time } else { w.thunder_time };
    }
    return w.rain_time;
}

fn advance_timer(
    t:              i32,
    active:         bool,
    active_lo:      i32,
    active_hi:      i32,
    idle_lo:        i32,
    idle_hi:        i32,
    roll_on_toggle: bool,
    r:              rng&,
) -> i32, bool {
    if t > 0 {
        let next = t - 1;
        if next == 0 {
            let flipped = !active;
            if roll_on_toggle {
                let rolled = if flipped {
                    roll_uniform_ticks(active_lo, active_hi, r)
                } else {
                    roll_uniform_ticks(idle_lo, idle_hi, r)
                };
                return rolled, flipped;
            }
            return 0, flipped;
        }
        return next, active;
    }
    let rolled = if active {
        roll_uniform_ticks(active_lo, active_hi, r)
    } else {
        roll_uniform_ticks(idle_lo, idle_hi, r)
    };
    return rolled, active;
}

fn ensure_cycle_synced(w: WeatherState&) {
    if w.cycle_synced { return; }
    w.cycle_synced = true;
    let has_cycle_fields = w.clear_weather_time > 0 || w.rain_time > 0 || w.thunder_time > 0 || w.raining || w.thundering;
    if has_cycle_fields { return; }
    let t = if w.ticks_left > 0 { w.ticks_left } else { 0 };
    match w.phase {
        Clear => {
            w.raining = false;
            w.thundering = false;
            w.rain_time = t;
            w.thunder_time = 0;
        },
        Rain => {
            w.raining = true;
            w.thundering = false;
            w.rain_time = t;
            w.thunder_time = t;
        },
        Thunder => {
            w.raining = true;
            w.thundering = true;
            w.rain_time = t;
            w.thunder_time = t;
        },
    }
}

fn set_clear(w: WeatherState&, duration_ticks: i32) {
    let dur = if duration_ticks > 0 { duration_ticks } else { 0 };
    w.clear_weather_time = dur;
    w.rain_time = 0;
    w.thunder_time = 0;
    w.raining = false;
    w.thundering = false;
    w.phase = Phase.Clear;
    w.ticks_left = dur;
    w.lightning_cooldown = 0;
    w.lightning_pending = false;
    w.cycle_synced = true;
}

fn set_rain(w: WeatherState&, duration_ticks: i32) {
    let dur = if duration_ticks > 0 { duration_ticks } else { DEFAULT_CLEAR_TICKS };
    w.clear_weather_time = 0;
    w.rain_time = dur;
    w.thunder_time = dur;
    w.raining = true;
    w.thundering = false;
    w.phase = Phase.Rain;
    w.ticks_left = dur;
    w.lightning_cooldown = 0;
    w.lightning_pending = false;
    w.cycle_synced = true;
}

fn set_thunder(w: WeatherState&, duration_ticks: i32) {
    let dur = if duration_ticks > 0 { duration_ticks } else { DEFAULT_CLEAR_TICKS };
    w.clear_weather_time = 0;
    w.rain_time = dur;
    w.thunder_time = dur;
    w.raining = true;
    w.thundering = true;
    w.phase = Phase.Thunder;
    w.ticks_left = dur;
    w.cycle_synced = true;
}

fn set_phase(w: WeatherState&, p: Phase, duration_ticks: i32) {
    let dur = if duration_ticks > 0 { duration_ticks } else { DEFAULT_PHASE_TICKS };
    match p {
        Clear => set_clear(w, dur),
        Rain => set_rain(w, dur),
        Thunder => set_thunder(w, dur),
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

// Vanilla ServerLevel.resetWeatherCycle(): clears rain/thunder on wake only when
// doWeatherCycle is enabled and Level.isRaining() (rain_level > 0.2) or isThundering().
fn reset_on_sleep(w: WeatherState&, r: rng&) -> bool {
    if !w.cycle_enabled { return false; }
    if !is_raining(w) && !is_thundering(w) { return false; }
    let clr_lo, clr_hi = resolve_duration_bounds(
        w.durations.clear_min_sec,
        w.durations.clear_max_sec,
        VANILLA_RAIN_DELAY_MIN,
        VANILLA_RAIN_DELAY_MAX,
    );
    let clear_ticks = roll_uniform_ticks(clr_lo, clr_hi, r);
    w.phase = Phase.Clear;
    w.ticks_left = clear_ticks;
    w.clear_weather_time = 0;
    w.rain_time = clear_ticks;
    w.thunder_time = 0;
    w.raining = false;
    w.thundering = false;
    w.cycle_synced = true;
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

// Full sleep night-skip execution: checks eligibility using Vanilla Level.isRaining() (rain_level > 0.2)
// and Level.isThundering() (thunder_level * rain_level > 0.9), advances dayTime to next morning when
// doDaylightCycle is enabled, and clears weather when doWeatherCycle is enabled.
fn perform_sleep_skip(
    day_time:          i64,
    do_daylight_cycle: bool,
    w:                 WeatherState&,
    r:                 rng&,
) -> i64, bool, bool {
    let raining = is_raining(w);
    let thundering = is_thundering(w);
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
    let rl = clamp_unit_f32(w.rain_level);
    let tl = clamp_unit_f32(w.thunder_level);
    let eff_thunder = tl * rl;
    let rain_fac:    f32 = 1.0 - (rl * SKY_WEATHER_WEIGHT) / SKY_WEATHER_DIVISOR;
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

// Vanilla Java 26.3 ServerLevel.advanceWeatherCycle() semantics on WeatherState.
// Rerolls timers immediately on decrement-to-zero transitions to keep legacy `ticks_left`
// populated for callers inspecting duration on the transition tick.
fn tick(w: WeatherState&, r: rng&) -> bool {
    let prev_phase = w.phase;
    ensure_cycle_synced(w);

    if w.cycle_enabled {
        if w.clear_weather_time > 0 {
            w.clear_weather_time--;
            w.thunder_time = if w.thundering { 0 } else { 1 };
            w.rain_time = if w.raining { 0 } else { 1 };
            w.thundering = false;
            w.raining = false;
        } else {
            let th_dur_lo, th_dur_hi = resolve_duration_bounds(
                w.durations.thunder_min_sec,
                w.durations.thunder_max_sec,
                VANILLA_THUNDER_DURATION_MIN,
                VANILLA_THUNDER_DURATION_MAX,
            );
            let th_del_lo, th_del_hi = resolve_duration_bounds(
                w.durations.clear_min_sec,
                w.durations.clear_max_sec,
                VANILLA_THUNDER_DELAY_MIN,
                VANILLA_THUNDER_DELAY_MAX,
            );
            let next_th_t, next_th = advance_timer(
                w.thunder_time,
                w.thundering,
                th_dur_lo,
                th_dur_hi,
                th_del_lo,
                th_del_hi,
                true,
                r,
            );
            w.thunder_time = next_th_t;
            w.thundering = next_th;

            let rn_dur_lo, rn_dur_hi = resolve_duration_bounds(
                w.durations.rain_min_sec,
                w.durations.rain_max_sec,
                VANILLA_RAIN_DURATION_MIN,
                VANILLA_RAIN_DURATION_MAX,
            );
            let rn_del_lo, rn_del_hi = resolve_duration_bounds(
                w.durations.clear_min_sec,
                w.durations.clear_max_sec,
                VANILLA_RAIN_DELAY_MIN,
                VANILLA_RAIN_DELAY_MAX,
            );
            let next_rn_t, next_rn = advance_timer(
                w.rain_time,
                w.raining,
                rn_dur_lo,
                rn_dur_hi,
                rn_del_lo,
                rn_del_hi,
                true,
                r,
            );
            w.rain_time = next_rn_t;
            w.raining = next_rn;
        }
        w.ticks_left = effective_ticks_left(w);
    }

    w.phase = phase_from_flags(w.raining, w.thundering);
    let changed = w.phase != prev_phase;

    let prev_rain:    f32 = w.rain_level;
    let prev_thunder: f32 = w.thunder_level;

    w.o_rain_level = prev_rain;
    w.o_thunder_level = prev_thunder;
    w.thunder_level = step_weather_level(w.thunder_level, if w.thundering { 1.0 } else { 0.0 });
    w.rain_level = step_weather_level(w.rain_level, if w.raining { 1.0 } else { 0.0 });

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
        if vc.clear_weather_time > 0 {
            vc.clear_weather_time--;
            vc.thunder_time = if vc.thundering { 0 } else { 1 };
            vc.rain_time = if vc.raining { 0 } else { 1 };
            vc.thundering = false;
            vc.raining = false;
        } else {
            let next_th_t, next_th = advance_timer(
                vc.thunder_time,
                vc.thundering,
                VANILLA_THUNDER_DURATION_MIN,
                VANILLA_THUNDER_DURATION_MAX,
                VANILLA_THUNDER_DELAY_MIN,
                VANILLA_THUNDER_DELAY_MAX,
                false,
                r,
            );
            vc.thunder_time = next_th_t;
            vc.thundering = next_th;

            let next_rn_t, next_rn = advance_timer(
                vc.rain_time,
                vc.raining,
                VANILLA_RAIN_DURATION_MIN,
                VANILLA_RAIN_DURATION_MAX,
                VANILLA_RAIN_DELAY_MIN,
                VANILLA_RAIN_DELAY_MAX,
                false,
                r,
            );
            vc.rain_time = next_rn_t;
            vc.raining = next_rn;
        }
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
