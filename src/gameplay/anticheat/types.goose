// Server-authoritative edition-agnostic anticheat engine:
// weighted decaying violation profiles, latency/TPS compensation,
// staged mitigation actions (log -> warn -> setback -> kick -> ban),
// pure checks (Speed, Reach, Timer, Autoclicker, KillAura), and exemptions.
//
// Public invariants:
// - `Profile` is a fixed-size inline struct (`scores: f64[5]` for `NUM_CHECKS = 5`) with zero dynamic allocation.
// - Check IDs are dense `[0..NUM_CHECKS - 1]`; unknown IDs map to `"Unknown"` in `check_name`.
namespace anticheat;

import std;
import math;

const CHECK_SPEED:       i32 = 0;
const CHECK_REACH:       i32 = 1;
const CHECK_TIMER:       i32 = 2;
const CHECK_AUTOCLICKER: i32 = 3;
const CHECK_KILLAURA:    i32 = 4;
const NUM_CHECKS:        i64 = 5;

const WALK_SPEED:        f64 = 4.317; // Vanilla Java 26.3 blocks/sec
const SPRINT_SPEED:      f64 = 5.612; // Vanilla Java 26.3 blocks/sec (1.3x walk)
const SPEED_TOL:         f64 = 1.3;  // jump/ice/slime headroom
const REACH_MAX:         f64 = 3.0;  // survival attack reach
const REACH_TOL:         f64 = 1.0;  // hitbox radius + cross-edition/network tolerance
const TIMER_MAX_RATIO:   f64 = 1.2;  // client-time / real-time speedup tolerance
const MAX_CPS:           f64 = 20.0; // attacks/sec threshold
const MAX_AIM_ANGLE_DEG: f64 = 80.0; // max degrees off-crosshair
const DECAY_CLEAR_EPS:   f64 = 0.01;
const ACTY_MAX_SCORE:    f64 = 1000000000.0;
const DEG2RAD:           f64 = 3.141592653589793 / 180.0;
const RAD2DEG:           f64 = 180.0 / 3.141592653589793;

// Legacy quick-check thresholds retained for backwards compatibility.
const MAX_REACH_SURVIVAL:  f64 = 6.0;
const MAX_SPEED_PER_TICK:  f64 = 0.85;
const MAX_AIR_TICKS:       i32 = 80;
const MAX_PACKETS_PER_SEC: i32 = 200;

// Vanilla Java 26.3 ServerGamePacketListenerImpl movement validation thresholds.
const MOVED_TOO_QUICKLY_MAX_SQ:      f64 = 100.0;    // handleMovePlayer standard cap (blocks^2 / packet)
const MOVED_TOO_QUICKLY_ELYTRA_SQ:   f64 = 300.0;    // handleMovePlayer isFallFlying() cap (blocks^2 / packet)
const MOVED_TOO_QUICKLY_VEHICLE_SQ:  f64 = 100.0;    // handleMoveVehicle cap (blocks^2 / tick)
const MOVED_TOO_QUICKLY_MAX_PACKETS: i32 = 5;        // deltaPackets clamp upper bound
const MOVED_WRONGLY_THRESHOLD_SQ:    f64 = 0.0625;   // 0.25^2 blocks^2 post-collision discrepancy
const FLOATING_DY_THRESHOLD:         f64 = -0.03125; // -1/32 blocks/tick; dy >= threshold counts as floating
const MAX_VEHICLE_AIR_TICKS:         i32 = 80;       // aboveGroundVehicleTickCount kick threshold (4.0s)

// Vanilla Java 26.3 Player.POSES hitbox widths, heights, and eye heights.
const PLAYER_WIDTH:           f64 = 0.6;
const PLAYER_WIDTH_SLEEPING:  f64 = 0.2;
const PLAYER_HEIGHT_STANDING: f64 = 1.8;
const PLAYER_HEIGHT_SNEAKING: f64 = 1.5;
const PLAYER_HEIGHT_SWIMMING: f64 = 0.6; // swimming, crawling, fall-flying, spin-attack
const PLAYER_HEIGHT_SLEEPING: f64 = 0.2;
const PLAYER_EYE_STANDING:    f64 = 1.62;
const PLAYER_EYE_SNEAKING:    f64 = 1.27;
const PLAYER_EYE_SWIMMING:    f64 = 0.4;
const PLAYER_EYE_SLEEPING:    f64 = 0.2;

enum Mitigation {
    None,
    Cancel,
    Setback,
    Velocity,
}

enum Action {
    Log,
    Warn,
    Setback,
    Kick,
    Ban,
}

fn action_name(a: Action) -> const u8[:] {
    return match a {
        Log => "log",
        Warn => "warn",
        Setback => "setback",
        Kick => "kick",
        Ban => "ban",
    };
}

fn check_name(kind: i32) -> const u8[:] {
    return match kind {
        CHECK_SPEED => "Speed",
        CHECK_REACH => "Reach",
        CHECK_TIMER => "Timer",
        CHECK_AUTOCLICKER => "Autoclicker",
        CHECK_KILLAURA => "KillAura",
        _ => "Unknown",
    };
}

struct Vec3 {
    x: f64 = 0.0,
    y: f64 = 0.0,
    z: f64 = 0.0,
}

// Inline fixed-size profile (embeddable directly inside entity::Player).
struct Profile {
    violations:       i32    = 0,
    air_ticks:        i32    = 0,
    packets_this_sec: i32    = 0,
    scores:           f64[5] = [0.0; 5],
    decay:            f64    = 0.98,
    exempt:           bool   = false,
}

struct CheckConfig {
    disabled: bool = false,
    weight:   f64  = 1.0,
    warn:     f64  = 0.0,
    setback:  f64  = 0.0,
    kick:     f64  = 0.0,
    ban:      f64  = 0.0,
}

struct Config {
    enabled:        bool = true,
    decay_per_tick: f64  = 0.98,
    checks: CheckConfig[5] = [
        CheckConfig { disabled: false, weight: 1.0, warn: 3.0, setback: 6.0, kick: 15.0, ban: 30.0 },
        CheckConfig { disabled: false, weight: 1.0, warn: 2.0, setback: 4.0, kick: 10.0, ban: 20.0 },
        CheckConfig { disabled: false, weight: 1.0, warn: 2.0, setback: 5.0, kick: 12.0, ban: 25.0 },
        CheckConfig { disabled: false, weight: 1.0, warn: 5.0, setback: 10.0, kick: 20.0, ban: 40.0 },
        CheckConfig { disabled: false, weight: 1.0, warn: 3.0, setback: 6.0, kick: 12.0, ban: 24.0 },
    ],
}

struct PlayerCtx {
    key:           u8[..40] = "",
    name:          u8[..32] = "",
    pos:           Vec3     = Vec3 {},
    eye_height:    f64      = 1.62,
    yaw:           f64      = 0.0,
    pitch:         f64      = 0.0,
    sprinting:     bool     = false,
    on_ground:     bool     = true,
    elytra_flying: bool     = false,
    latency_ms:    i32      = 0,
    tps:           f64      = 20.0,
    exempt:        bool     = false,
    dim:           i32      = 0,
}

struct MoveEvent {
    from:      Vec3 = Vec3 {},
    to:        Vec3 = Vec3 {},
    dt:        f64  = 0.05,
    real_dt:   f64  = 0.05,
    cancelled: bool = false,
    from_dim:  i32  = 0,
    to_dim:    i32  = 0,
}

struct AttackEvent {
    target_pos: Vec3 = Vec3 {},
    interval:   f64  = 0.0,
    cancelled:  bool = false,
    target_dim: i32  = 0,
}

struct CheckResult {
    vio:      f64        = 0.0,
    mitigate: Mitigation = Mitigation.None,
    reason:   u8[..64]   = "",
}

struct Outcome {
    check:    i32        = 0,
    score:    f64        = 0.0,
    action:   Action     = Action.Log,
    mitigate: Mitigation = Mitigation.None,
    reason:   u8[..64]   = "",
}

struct ProfileSlot {
    key:     u8[..40] = "",
    active:  bool     = false,
    profile: Profile  = Profile {},
}

root struct Engine {
    cfg:   Config           = Config {},
    slots: ProfileSlot[>..] = [],
}

fn copy64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn copy40(dst: u8[..40]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 40 { src.len } else { 40 };
    for i in n { dst.push(src[i]); }
}

fn default_config() -> Config {
    return Config {};
}

fn effective_weight(cc: CheckConfig) -> f64 {
    return if !is_finite(cc.weight) || cc.weight <= 0.0 { 1.0 } else { cc.weight };
}

fn staged_action(cc: CheckConfig, score: f64) -> Action {
    if !is_finite(score) { return Action.Log; }
    if is_finite(cc.ban) && cc.ban > 0.0 && score >= cc.ban { return Action.Ban; }
    if is_finite(cc.kick) && cc.kick > 0.0 && score >= cc.kick { return Action.Kick; }
    if is_finite(cc.setback) && cc.setback > 0.0 && score >= cc.setback { return Action.Setback; }
    if is_finite(cc.warn) && cc.warn > 0.0 && score >= cc.warn { return Action.Warn; }
    return Action.Log;
}

// Lag and TPS compensation in [0.25, 1.0] so high-latency or low-TPS players aren't falsely flagged.
fn compensation(ctx: PlayerCtx) -> f64 {
    var f = 1.0;
    if ctx.latency_ms > 100 {
        f -= (ctx.latency_ms - 100) / 1000.0;
    }
    if is_finite(ctx.tps) && ctx.tps > 0.0 && ctx.tps < 20.0 {
        f *= ctx.tps / 20.0;
    }
    if !is_finite(f) || f < 0.25 { f = 0.25; }
    if f > 1.0 { f = 1.0; }
    return f;
}

fn profile_add(prof: Profile&, check: i32, weighted: f64) -> f64 {
    if check < 0 || check >= (NUM_CHECKS as i32) { return 0.0; }
    let base = if is_finite(prof.scores[check]) && prof.scores[check] > 0.0 {
        if prof.scores[check] > ACTY_MAX_SCORE { ACTY_MAX_SCORE } else { prof.scores[check] }
    } else {
        0.0
    };
    if !is_finite(weighted) || !(weighted > 0.0) {
        prof.scores[check] = base;
        return base;
    }
    let next = base + weighted;
    prof.scores[check] = if is_finite(next) && next <= ACTY_MAX_SCORE { next } else { ACTY_MAX_SCORE };
    if prof.violations < 0 {
        prof.violations = 1;
    } else if prof.violations < 2147483647 {
        prof.violations++;
    }
    return prof.scores[check];
}

// Apply one tick of exponential decay. Returns true when all scores have cleared.
fn profile_decay(prof: Profile&) -> bool {
    let factor = if !is_finite(prof.decay) || prof.decay <= 0.0 || prof.decay > 1.0 { 1.0 } else { prof.decay };
    var any_nonzero = false;
    for i in NUM_CHECKS {
        if !is_finite(prof.scores[i]) || prof.scores[i] <= 0.0 {
            prof.scores[i] = 0.0;
            continue;
        }
        let next = prof.scores[i] * factor;
        if !is_finite(next) || next < DECAY_CLEAR_EPS {
            prof.scores[i] = 0.0;
        } else {
            prof.scores[i] = next;
            any_nonzero = true;
        }
    }
    return !any_nonzero;
}

// Returns Vanilla Java 26.3 player hitbox (width, height) for the given pose flags.
fn player_hitbox_dims(sneaking: bool, swimming: bool, elytra_flying: bool, sleeping: bool) -> f64, f64 {
    if sleeping { return PLAYER_WIDTH_SLEEPING, PLAYER_HEIGHT_SLEEPING; }
    if swimming || elytra_flying { return PLAYER_WIDTH, PLAYER_HEIGHT_SWIMMING; }
    if sneaking { return PLAYER_WIDTH, PLAYER_HEIGHT_SNEAKING; }
    return PLAYER_WIDTH, PLAYER_HEIGHT_STANDING;
}

// Returns Vanilla Java 26.3 player eye height for the given pose flags.
fn player_eye_height(sneaking: bool, swimming: bool, elytra_flying: bool, sleeping: bool) -> f64 {
    if sleeping { return PLAYER_EYE_SLEEPING; }
    if swimming || elytra_flying { return PLAYER_EYE_SWIMMING; }
    if sneaking { return PLAYER_EYE_SNEAKING; }
    return PLAYER_EYE_STANDING;
}
