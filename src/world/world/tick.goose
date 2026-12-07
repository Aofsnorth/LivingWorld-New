// World Manager time/day-night cycle, weather/sleep helpers, and main world tick loop.
//
// Public invariants:
// - `set_daytime` normalizes `daytime` into `[0..DAY_LENGTH_TICKS - 1]`; `sky_darkness` returns bounded `[0..11]`.
// - `is_simulation_paused` holds iff `tick_frozen && tick_step_remaining <= 0`; `skip_night_sleep` is a no-op outside valid sleep windows.
namespace world;

import std;
import gameplay.blocks;
import world.chunk;
import world.weather;
import world.world.types;
import world.world.scheduler;
import world.world.lighting;
import world.world.blocks;
import world.world.support;

const SUPPORT_CHECK_TICK_BUDGET: i64 = 128;
var g_deferred_support_checks: PendingSupportCheck[>..] = [];

fn process_pending_support_checks_budgeted(w: World&, max_checks: i64) -> i32 {
    if max_checks <= 0 || g_pending_support_checks.len == 0 { return 0; }
    if g_pending_support_checks.len <= max_checks {
        return process_pending_support_checks(w);
    }
    g_deferred_support_checks.clear();
    for i in max_checks..g_pending_support_checks.len {
        g_deferred_support_checks.push(g_pending_support_checks[i]);
    }
    while g_pending_support_checks.len > max_checks {
        let _ = g_pending_support_checks.pop();
    }
    let broken = process_pending_support_checks(w);
    for c in g_deferred_support_checks {
        if g_pending_support_checks.len < 4096 {
            g_pending_support_checks.push(c);
        }
    }
    g_deferred_support_checks.clear();
    return broken;
}

fn set_daytime(w: World&, t: i64) {
    let m = t % DAY_LENGTH_TICKS;
    w.daytime = if m < 0 { m + DAY_LENGTH_TICKS } else { m };
}

fn set_do_daylight_cycle(w: World&, enabled: bool) {
    w.day_night_cycle = enabled;
}

fn set_do_weather_cycle(w: World&, enabled: bool) {
    w.weather_state.cycle_enabled = enabled;
}

// Vanilla Java Edition bed sleep window:
// - Thunderstorm: always sleepable
// - Rain: ticks 12010..23991
// - Clear: ticks 12542..23459
fn can_sleep(w: World&) -> bool {
    let raining = weather::is_raining(w.weather_state) || w.weather_state.phase != weather::Phase.Clear;
    let thundering = weather::is_thundering(w.weather_state) || w.weather_state.phase == weather::Phase.Thunder;
    return weather::can_sleep_at(w.daytime, raining, thundering);
}

// Vanilla night-skip on sleep: advances daytime monotonically to the next 24000-tick morning
// boundary (preserving day count and moon phase, matching `weather::perform_sleep_skip`) when
// doDaylightCycle is true, and clears rain/thunder when doWeatherCycle is true.
fn skip_night_sleep(w: World&) -> bool {
    if !can_sleep(w) { return false; }
    if w.day_night_cycle && !w.always_day {
        w.daytime = weather::next_morning_time(w.daytime);
    }
    if weather::reset_on_sleep(w.weather_state, w.rng_state) {
        w.weather_changed = true;
    }
    return true;
}

// Exact vanilla Java Edition celestial angle (`DimensionType.timeOfDay`) and sky darkening
// (`Level.updateSkyBrightness`): returns bounded [0..11] (0 = bright noon, 11 = midnight / storm).
fn sky_darkness(w: World&) -> i32 {
    var tod = w.daytime % DAY_LENGTH_TICKS;
    if tod < 0 { tod += DAY_LENGTH_TICKS; }
    let raw = (tod as f64) / 24000.0 - 0.25;
    let d0 = raw - floor(raw);
    let pi: f64 = 3.14159265358979323846;
    let d1 = 0.5 - cos(d0 * pi) * 0.5;
    let angle = (d0 * 2.0 + d1) / 3.0;
    var c = cos(angle * 2.0 * pi);
    if c < -0.25 { c = -0.25; } else if c > 0.25 { c = 0.25; }
    let sun = 0.5 + 2.0 * c;
    let wf = weather::sky_brightness_factor(w.weather_state) as f64;
    let d = ((1.0 - sun * wf) * 11.0) as i32;
    return if d < 0 { 0 } else if d > 11 { 11 } else { d };
}

fn consume_lightning(w: World&) -> bool {
    return weather::consume_lightning_pending(w.weather_state);
}

fn is_simulation_paused(w: World&) -> bool {
    return w.tick_frozen && w.tick_step_remaining <= 0;
}

fn tick_interval_ns(w: World&) -> i64 {
    if !w.tick_frozen && w.tick_sprint_remaining > 0 {
        return 0;
    }
    var rate: f64 = w.tick_rate;
    if !is_finite(rate) || rate < 1.0 { rate = 1.0; }
    if rate > 10000.0 { rate = 10000.0; }
    return (1000000000.0 / rate) as i64;
}

fn tick_budgeted(w: World&, max_scheduled: i32, max_light_chunks: i32) {
    if w.tick_frozen {
        if w.tick_step_remaining <= 0 {
            return;
        }
        w.tick_step_remaining--;
        if w.tick_step_remaining == 0 {
            w.tick_state_dirty = true;
        }
    } else if w.tick_sprint_remaining > 0 {
        w.tick_sprint_remaining--;
        if w.tick_sprint_remaining == 0 {
            w.tick_state_dirty = true;
        }
    }
    w.age++;
    if w.day_night_cycle && !w.always_day {
        w.daytime++;
    } else if w.always_day {
        w.daytime = 6000;
    }
    if weather::tick(w.weather_state, w.rng_state) {
        w.weather_changed = true;
    }

    // Process pending neighbor support cascades queued by set_block_dim with a per-tick budget cap.
    let _ = process_pending_support_checks_budgeted(w, SUPPORT_CHECK_TICK_BUDGET);

    // Process due scheduled ticks from min-heap (O(1) skip when empty or none due)
    var budget: i32 = if max_scheduled > 0 { max_scheduled } else { 0 };
    while w.scheduled.len > 0 && w.scheduled[0].due_tick <= w.age && budget > 0 {
        let st, ok = pop_scheduled_tick(w);
        if !ok { break; }
        budget--;
        if st.kind == TICK_KIND_GRAVITY {
            if w.falling_entities_enabled {
                w.due_gravity.push(st);
            } else {
                let cur = get_block_dim(w, st.dim, st.x, st.y, st.z);
                let min_y = chunk::dim_min_y(st.dim);
                if blocks::has_gravity(cur) && st.y > min_y {
                    let ny = st.y - 1;
                    let below = get_block_dim(w, st.dim, st.x, ny, st.z);
                    if blocks::is_air_like(below) || blocks::is_fluid(below) {
                        set_block_dim(w, st.dim, st.x, st.y, st.z, blocks::AIR);
                        set_block_dim(w, st.dim, st.x, ny, st.z, cur);
                        if ny > min_y {
                            let next_below = get_block_dim(w, st.dim, st.x, ny - 1, st.z);
                            if blocks::is_air_like(next_below) || blocks::is_fluid(next_below) {
                                schedule_tick(w, st.dim, st.x, ny, st.z, 2, TICK_KIND_GRAVITY, TICK_PRIORITY_NORMAL);
                            }
                        }
                    }
                }
            }
        } else if st.kind == TICK_KIND_REDSTONE {
            w.due_redstone.push(st);
        } else if st.kind == TICK_KIND_FLUID {
            w.due_fluids.push(st);
        } else if st.kind == TICK_KIND_FIRE {
            push_due_fire(st);
        }
    }

    // Relight up to max_light_chunks dirty chunks (and incremental block-light edits) per tick
    // so rapid block edits or explosions spread lighting smoothly within the 50ms budget.
    if max_light_chunks > 0 && w.chunks.len > 0 && (w.pending_light_edits.len > 0 || w.dirty_light.len > 0) {
        let _ = process_dirty_light_budgeted(w, max_light_chunks, LIGHT_EDIT_BUDGET_NS);
    }
}

fn tick(w: World&) {
    tick_budgeted(w, 256, 2);
}
