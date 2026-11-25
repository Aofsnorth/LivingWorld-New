// Server-authoritative edition-agnostic anticheat engine:
// weighted decaying violation profiles, latency/TPS compensation,
// staged mitigation actions (log -> warn -> setback -> kick -> ban),
// pure checks (Speed, Reach, Timer, Autoclicker, KillAura), and exemptions.
namespace anticheat;

import std;
import math;

const CHECK_SPEED:       i32 = 0;
const CHECK_REACH:       i32 = 1;
const CHECK_TIMER:       i32 = 2;
const CHECK_AUTOCLICKER: i32 = 3;
const CHECK_KILLAURA:    i32 = 4;
const NUM_CHECKS:        i64 = 5;

const WALK_SPEED:        f64 = 4.3;  // blocks/sec
const SPRINT_SPEED:      f64 = 5.6;  // blocks/sec
const SPEED_TOL:         f64 = 1.3;  // jump/ice/slime headroom
const REACH_MAX:         f64 = 3.0;  // survival attack reach
const REACH_TOL:         f64 = 0.5;
const TIMER_MAX_RATIO:   f64 = 1.2;  // client-time / real-time speedup tolerance
const MAX_CPS:           f64 = 20.0; // attacks/sec threshold
const MAX_AIM_ANGLE_DEG: f64 = 80.0; // max degrees off-crosshair
const DECAY_CLEAR_EPS:   f64 = 0.01;
const DEG2RAD:           f64 = 3.141592653589793 / 180.0;
const RAD2DEG:           f64 = 180.0 / 3.141592653589793;

// Legacy quick-check thresholds retained for backwards compatibility.
const MAX_REACH_SURVIVAL:  f64 = 6.0;
const MAX_SPEED_PER_TICK:  f64 = 0.85;
const MAX_AIR_TICKS:       i32 = 80;
const MAX_PACKETS_PER_SEC: i32 = 200;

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
    enabled:        bool           = true,
    decay_per_tick: f64            = 0.98,
    checks:         CheckConfig[5] = [CheckConfig {}; 5],
}

struct PlayerCtx {
    key:        u8[..40] = "",
    name:       u8[..32] = "",
    pos:        Vec3     = Vec3 {},
    eye_height: f64      = 1.62,
    yaw:        f64      = 0.0,
    pitch:      f64      = 0.0,
    sprinting:  bool     = false,
    on_ground:  bool     = true,
    latency_ms: i32      = 0,
    tps:        f64      = 20.0,
    exempt:     bool     = false,
}

struct MoveEvent {
    from:      Vec3 = Vec3 {},
    to:        Vec3 = Vec3 {},
    dt:        f64  = 0.05,
    real_dt:   f64  = 0.05,
    cancelled: bool = false,
}

struct AttackEvent {
    target_pos: Vec3 = Vec3 {},
    interval:   f64  = 0.0,
    cancelled:  bool = false,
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
    return Config {
        enabled:        true,
        decay_per_tick: 0.98,
        checks: [
            CheckConfig { disabled: false, weight: 1.0, warn: 3.0, setback: 6.0, kick: 15.0, ban: 30.0 },
            CheckConfig { disabled: false, weight: 1.0, warn: 2.0, setback: 4.0, kick: 10.0, ban: 20.0 },
            CheckConfig { disabled: false, weight: 1.0, warn: 2.0, setback: 5.0, kick: 12.0, ban: 25.0 },
            CheckConfig { disabled: false, weight: 1.0, warn: 5.0, setback: 10.0, kick: 20.0, ban: 40.0 },
            CheckConfig { disabled: false, weight: 1.0, warn: 3.0, setback: 6.0, kick: 12.0, ban: 24.0 },
        ],
    };
}

fn effective_weight(cc: CheckConfig) -> f64 {
    return if cc.weight <= 0.0 { 1.0 } else { cc.weight };
}

fn staged_action(cc: CheckConfig, score: f64) -> Action {
    if cc.ban > 0.0 && score >= cc.ban { return Action.Ban; }
    if cc.kick > 0.0 && score >= cc.kick { return Action.Kick; }
    if cc.setback > 0.0 && score >= cc.setback { return Action.Setback; }
    if cc.warn > 0.0 && score >= cc.warn { return Action.Warn; }
    return Action.Log;
}

// Lag and TPS compensation in [0.25, 1.0] so high-latency or low-TPS players aren't falsely flagged.
fn compensation(ctx: PlayerCtx) -> f64 {
    var f = 1.0;
    if ctx.latency_ms > 100 {
        f -= (ctx.latency_ms - 100) / 1000.0;
    }
    if ctx.tps > 0.0 && ctx.tps < 20.0 {
        f *= ctx.tps / 20.0;
    }
    if f < 0.25 { f = 0.25; }
    return f;
}

fn profile_add(prof: Profile&, check: i32, weighted: f64) -> f64 {
    if check < 0 || check >= (NUM_CHECKS as i32) { return 0.0; }
    prof.scores[check] += weighted;
    prof.violations++;
    return prof.scores[check];
}

// Apply one tick of exponential decay. Returns true when all scores have cleared.
fn profile_decay(prof: Profile&) -> bool {
    let factor = if prof.decay <= 0.0 || prof.decay > 1.0 { 1.0 } else { prof.decay };
    var any_nonzero = false;
    for i in NUM_CHECKS {
        if prof.scores[i] > 0.0 {
            let next = prof.scores[i] * factor;
            if next < DECAY_CLEAR_EPS {
                prof.scores[i] = 0.0;
            } else {
                prof.scores[i] = next;
                any_nonzero = true;
            }
        }
    }
    return !any_nonzero;
}

// --- Pure detection checks (matching Go checks.go) ---------------------------------

fn inspect_speed(ctx: PlayerCtx, ev: MoveEvent) -> CheckResult {
    if ev.dt <= 0.0 { return CheckResult {}; }
    let dx = ev.to.x - ev.from.x;
    let dz = ev.to.z - ev.from.z;
    let speed = sqrt(dx * dx + dz * dz) / ev.dt;
    let base = if ctx.sprinting { SPRINT_SPEED } else { WALK_SPEED };
    let limit = base * SPEED_TOL;
    if speed <= limit { return CheckResult {}; }
    var res = CheckResult { vio: speed - limit, mitigate: Mitigation.Setback };
    var buf: u8[>..] = [];
    format(buf, "hspeed ", speed as i32, ">", limit as i32, " b/s");
    copy64(res.reason, buf);
    return res;
}

fn inspect_reach(ctx: PlayerCtx, ev: AttackEvent) -> CheckResult {
    let dx = ev.target_pos.x - ctx.pos.x;
    let dy = ev.target_pos.y - (ctx.pos.y + ctx.eye_height);
    let dz = ev.target_pos.z - ctx.pos.z;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    let limit = REACH_MAX + REACH_TOL;
    if dist <= limit { return CheckResult {}; }
    var res = CheckResult { vio: dist - limit, mitigate: Mitigation.Cancel };
    var buf: u8[>..] = [];
    format(buf, "reach ", dist, ">", limit);
    copy64(res.reason, buf);
    return res;
}

fn inspect_timer(ev: MoveEvent) -> CheckResult {
    if ev.dt <= 0.0 || ev.real_dt <= 0.0 { return CheckResult {}; }
    let ratio = ev.dt / ev.real_dt;
    if ratio <= TIMER_MAX_RATIO { return CheckResult {}; }
    var res = CheckResult { vio: ratio - TIMER_MAX_RATIO, mitigate: Mitigation.None };
    var buf: u8[>..] = [];
    format(buf, "timer ", ratio, "x");
    copy64(res.reason, buf);
    return res;
}

fn inspect_autoclicker(ev: AttackEvent) -> CheckResult {
    if ev.interval <= 0.0 { return CheckResult {}; }
    let cps = 1.0 / ev.interval;
    if cps <= MAX_CPS { return CheckResult {}; }
    var res = CheckResult { vio: cps - MAX_CPS, mitigate: Mitigation.None };
    var buf: u8[>..] = [];
    format(buf, "cps ", cps);
    copy64(res.reason, buf);
    return res;
}

fn inspect_killaura(ctx: PlayerCtx, ev: AttackEvent) -> CheckResult {
    let dx = ev.target_pos.x - ctx.pos.x;
    let dy = ev.target_pos.y - (ctx.pos.y + ctx.eye_height);
    let dz = ev.target_pos.z - ctx.pos.z;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    if dist == 0.0 { return CheckResult {}; }

    let yaw = ctx.yaw * DEG2RAD;
    let pitch = ctx.pitch * DEG2RAD;
    let lx = -cos(pitch) * sin(yaw);
    let ly = -sin(pitch);
    let lz = cos(pitch) * cos(yaw);
    var dot = (lx * dx + ly * dy + lz * dz) / dist;
    if dot > 1.0 { dot = 1.0; }
    else if dot < -1.0 { dot = -1.0; }
    let angle = acos(dot) * RAD2DEG;
    if angle <= MAX_AIM_ANGLE_DEG { return CheckResult {}; }

    var res = CheckResult { vio: (angle - MAX_AIM_ANGLE_DEG) / 30.0, mitigate: Mitigation.Cancel };
    var buf: u8[>..] = [];
    format(buf, "aim ", angle as i32, " deg");
    copy64(res.reason, buf);
    return res;
}

// --- Engine profile management & dispatch ------------------------------------------

fn init_engine(eng: Engine&, cfg: Config) {
    eng.cfg = cfg;
    eng.slots.clear();
}

fn find_slot(eng: Engine&, key: const u8[:]) -> i64 {
    for i in eng.slots.len {
        if eng.slots[i].active && eng.slots[i].key == key { return i; }
    }
    return -1;
}

fn ensure_slot(eng: Engine&, key: const u8[:]) -> i64 {
    let existing = find_slot(eng, key);
    if existing >= 0 { return existing; }
    let decay = if eng.cfg.decay_per_tick > 0.0 && eng.cfg.decay_per_tick <= 1.0 { eng.cfg.decay_per_tick } else { 1.0 };
    for i in eng.slots.len {
        if !eng.slots[i].active {
            copy40(eng.slots[i].key, key);
            eng.slots[i].active = true;
            eng.slots[i].profile = Profile { decay: decay };
            return i;
        }
    }
    var slot = ProfileSlot { active: true, profile: Profile { decay: decay } };
    copy40(slot.key, key);
    eng.slots.push(slot);
    return eng.slots.len - 1;
}

fn set_exempt(eng: Engine&, key: const u8[:], exempt: bool) {
    let idx = ensure_slot(eng, key);
    eng.slots[idx].profile.exempt = exempt;
}

fn is_exempt(eng: Engine&, key: const u8[:]) -> bool {
    let idx = find_slot(eng, key);
    return idx >= 0 && eng.slots[idx].profile.exempt;
}

fn profile_score(eng: Engine&, key: const u8[:], check: i32) -> f64 {
    if check < 0 || check >= (NUM_CHECKS as i32) { return 0.0; }
    let idx = find_slot(eng, key);
    if idx < 0 { return 0.0; }
    return eng.slots[idx].profile.scores[check];
}

fn forget(eng: Engine&, key: const u8[:]) {
    let idx = find_slot(eng, key);
    if idx >= 0 {
        eng.slots[idx].active = false;
        eng.slots[idx].profile = Profile {};
    }
}

fn decay_all(eng: Engine&) {
    for &sl in eng.slots {
        if !sl.active { continue; }
        let cleared = profile_decay(sl.profile);
        if cleared && !sl.profile.exempt {
            sl.active = false;
        }
    }
}

fn record_check_outcome(
    eng:   Engine&,
    sidx:  i64,
    check: i32,
    comp:  f64,
    res:   CheckResult,
    out:   Outcome[>..]&,
) -> bool {
    if res.vio <= 0.0 { return false; }
    let cc = eng.cfg.checks[check];
    if cc.disabled { return false; }
    let score = profile_add(eng.slots[sidx].profile, check, res.vio * effective_weight(cc) * comp);
    let act = staged_action(cc, score);
    out.push(Outcome {
        check:    check,
        score:    score,
        action:   act,
        mitigate: res.mitigate,
        reason:   res.reason,
    });
    return true;
}

// Run all movement checks (Speed, Timer). Sets ev.cancelled on Cancel/Setback mitigation.
fn handle_move(eng: Engine&, ctx: PlayerCtx, ev: MoveEvent&, out: Outcome[>..]&) -> i32 {
    if !eng.cfg.enabled || ctx.exempt { return 0; }
    let sidx = ensure_slot(eng, ctx.key);
    if eng.slots[sidx].profile.exempt { return 0; }

    let comp = compensation(ctx);
    var count: i32 = 0;

    if !eng.cfg.checks[CHECK_SPEED].disabled {
        let r = inspect_speed(ctx, ev);
        if record_check_outcome(eng, sidx, CHECK_SPEED, comp, r, out) {
            count++;
            match r.mitigate {
                Cancel => { ev.cancelled = true; },
                Setback => { ev.cancelled = true; },
                _ => {},
            }
        }
    }
    if !eng.cfg.checks[CHECK_TIMER].disabled {
        let r = inspect_timer(ev);
        if record_check_outcome(eng, sidx, CHECK_TIMER, comp, r, out) {
            count++;
        }
    }
    return count;
}

// Run all combat checks (Reach, Autoclicker, KillAura). Sets ev.cancelled on Cancel mitigation.
fn handle_attack(eng: Engine&, ctx: PlayerCtx, ev: AttackEvent&, out: Outcome[>..]&) -> i32 {
    if !eng.cfg.enabled || ctx.exempt { return 0; }
    let sidx = ensure_slot(eng, ctx.key);
    if eng.slots[sidx].profile.exempt { return 0; }

    let comp = compensation(ctx);
    var count: i32 = 0;

    if !eng.cfg.checks[CHECK_REACH].disabled {
        let r = inspect_reach(ctx, ev);
        if record_check_outcome(eng, sidx, CHECK_REACH, comp, r, out) {
            count++;
            match r.mitigate {
                Cancel => { ev.cancelled = true; },
                _ => {},
            }
        }
    }
    if !eng.cfg.checks[CHECK_AUTOCLICKER].disabled {
        let r = inspect_autoclicker(ev);
        if record_check_outcome(eng, sidx, CHECK_AUTOCLICKER, comp, r, out) {
            count++;
        }
    }
    if !eng.cfg.checks[CHECK_KILLAURA].disabled {
        let r = inspect_killaura(ctx, ev);
        if record_check_outcome(eng, sidx, CHECK_KILLAURA, comp, r, out) {
            count++;
            match r.mitigate {
                Cancel => { ev.cancelled = true; },
                _ => {},
            }
        }
    }
    return count;
}

// --- Backwards-compatible quick-check helpers --------------------------------------

fn check_reach(px: f64, py: f64, pz: f64, tx: f64, ty: f64, tz: f64, creative: bool, prof: Profile&) -> bool {
    if prof.exempt { return true; }
    let limit = if creative { 7.5 } else { MAX_REACH_SURVIVAL };
    let dx = px - tx;
    let dy = py - ty;
    let dz = pz - tz;
    if dx * dx + dy * dy + dz * dz > limit * limit {
        prof.violations++;
        return false;
    }
    return true;
}

fn check_movement(dx: f64, dy: f64, dz: f64, on_ground: bool, creative: bool, prof: Profile&) -> bool {
    if creative || prof.exempt {
        prof.air_ticks = 0;
        return true;
    }
    let horiz = sqrt(dx * dx + dz * dz);
    if horiz > MAX_SPEED_PER_TICK {
        prof.violations++;
        return false;
    }
    if on_ground || dy < -0.05 {
        prof.air_ticks = 0;
    } else {
        prof.air_ticks++;
        if prof.air_ticks > MAX_AIR_TICKS {
            prof.violations++;
            return false;
        }
    }
    return true;
}

fn check_packet_rate(prof: Profile&) -> bool {
    if prof.exempt { return true; }
    prof.packets_this_sec++;
    if prof.packets_this_sec > MAX_PACKETS_PER_SEC {
        prof.violations++;
        return false;
    }
    return true;
}
