// Vanilla sleep eligibility windows, 100-tick deep sleep timer, and playersSleepingPercentage logic.
// Matches Java 26.3 SleepStatus.java / Player.java / ServerLevel.java and Bedrock 26.66.
//
// Public invariants:
// - Sleep windows: Thunder = always; Rain = `[12010..23991]`; Clear = `[12542..23459]`; deep sleep requires `>= 100` ticks.
// - `sleepers_needed` always returns `>= 1`; spectators are excluded from `SleepStatus.active_players`.
namespace weather;

import std;
import world.weather_time;

const SLEEP_DURATION_TICKS: i32 = 100;
const SLEEP_CLEAR_MIN_TOD:  i64 = 12542;
const SLEEP_CLEAR_MAX_TOD:  i64 = 23459;
const SLEEP_RAIN_MIN_TOD:   i64 = 12010;
const SLEEP_RAIN_MAX_TOD:   i64 = 23991;
const SLEEP_MAX_PERCENTAGE: i32 = 100;

struct SleepStatus {
    active_players:        i32 = 0,
    sleeping_players:      i32 = 0,
    deep_sleeping_players: i32 = 0,
}

// Vanilla Java 26.3 bed sleep eligibility window:
// - Thunderstorm (isThundering): always sleepable
// - Rain (isRaining): ticks 12010..23991 (inclusive)
// - Clear: ticks 12542..23459 (inclusive)
fn can_sleep_at(day_time: i64, raining: bool, thundering: bool) -> bool {
    if thundering { return true; }
    let tod = time_of_day(day_time);
    if raining {
        return tod >= SLEEP_RAIN_MIN_TOD && tod <= SLEEP_RAIN_MAX_TOD;
    }
    return tod >= SLEEP_CLEAR_MIN_TOD && tod <= SLEEP_CLEAR_MAX_TOD;
}

// Vanilla ServerLevel.canSleepThroughNights(): playersSleepingPercentage <= 100.
fn can_sleep_through_nights(percentage: i32) -> bool {
    return percentage <= SLEEP_MAX_PERCENTAGE;
}

// Vanilla SleepStatus.sleepersNeeded(int): Math.max(1, Mth.ceil((activePlayers * pct) / 100.0f)).
fn sleepers_needed(active_players: i32, percentage: i32) -> i32 {
    if active_players <= 0 || percentage <= 0 {
        return 1;
    }
    let scaled:   i64 = (active_players as i64) * percentage;
    let ceil_i64: i64 = (scaled + 99) / 100;
    if ceil_i64 < 1 { return 1; }
    if ceil_i64 > 2147483647 { return 2147483647; }
    return ceil_i64 as i32;
}

// Vanilla Player.isSleepingLongEnough(): isSleeping() && sleepCounter >= 100.
fn is_deep_sleeping(sleeping: bool, sleep_ticks: i32) -> bool {
    return sleeping && sleep_ticks >= SLEEP_DURATION_TICKS;
}

fn sleep_status_reset(s: SleepStatus&) {
    s.active_players = 0;
    s.sleeping_players = 0;
    s.deep_sleeping_players = 0;
}

fn sleep_status_add_player(s: SleepStatus&, is_spectator: bool, sleeping: bool, sleep_ticks: i32) {
    if is_spectator { return; }
    s.active_players++;
    if sleeping {
        s.sleeping_players++;
        if is_deep_sleeping(sleeping, sleep_ticks) {
            s.deep_sleeping_players++;
        }
    }
}

fn sleep_status_remove_all_sleepers(s: SleepStatus&) {
    s.sleeping_players = 0;
    s.deep_sleeping_players = 0;
}

fn are_enough_sleeping(s: SleepStatus&, percentage: i32) -> bool {
    if !can_sleep_through_nights(percentage) || s.active_players <= 0 {
        return false;
    }
    return s.sleeping_players >= sleepers_needed(s.active_players, percentage);
}

fn are_enough_deep_sleeping(s: SleepStatus&, percentage: i32) -> bool {
    if !can_sleep_through_nights(percentage) || s.active_players <= 0 {
        return false;
    }
    return s.deep_sleeping_players >= sleepers_needed(s.active_players, percentage);
}

fn should_skip_night(s: SleepStatus&, percentage: i32) -> bool {
    return are_enough_sleeping(s, percentage) && are_enough_deep_sleeping(s, percentage);
}
