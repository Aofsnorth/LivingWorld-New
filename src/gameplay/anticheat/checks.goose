// Anti-cheat movement and combat check inspectors (speed, reach, timer, autoclicker, killaura).
//
// Public invariants:
// - Pure stateless inspectors: non-positive `dt`/`real_dt`/`interval` or zero target distance return zero-violation `CheckResult {}`.
// - `inspect_speed_scaled` clamps `speed_mult >= 1.0`; `inspect_killaura` clamps dot product to `[-1.0, 1.0]` before `acos`.
// - Reason strings are truncated safely into fixed 64-byte inline buffers (`copy64`).
namespace anticheat;

import std;
import math;
import gameplay.anticheat.types;

fn inspect_speed_scaled(ctx: PlayerCtx, ev: MoveEvent, speed_mult: f64) -> CheckResult {
    if ev.dt <= 0.0 || ev.from_dim != ev.to_dim { return CheckResult {}; }
    let dx = ev.to.x - ev.from.x;
    let dz = ev.to.z - ev.from.z;
    let dy = ev.to.y - ev.from.y;
    let speed = sqrt(dx * dx + dz * dz) / ev.dt;
    let mult = if speed_mult > 1.0 { speed_mult } else { 1.0 };
    // Allow vanilla sprint-jump impulse, head-hitters, step-ups, and UDP tick jitter
    // without false-positive rollbacks while still catching genuine speed/teleport hacks.
    let airborne_or_jump = !ctx.on_ground || dy > 0.05;
    let base_limit = if ctx.sprinting || airborne_or_jump { 13.5 } else { 8.5 };
    let limit = base_limit * mult;
    if speed <= limit { return CheckResult {}; }
    var res = CheckResult { vio: speed - limit, mitigate: Mitigation.Setback };
    var buf: u8[>..] = [];
    format(buf, "hspeed ", speed as i32, ">", limit as i32, " b/s");
    copy64(res.reason, buf);
    return res;
}

fn inspect_speed(ctx: PlayerCtx, ev: MoveEvent) -> CheckResult {
    return inspect_speed_scaled(ctx, ev, 1.0);
}

fn inspect_reach(ctx: PlayerCtx, ev: AttackEvent) -> CheckResult {
    if ctx.dim != ev.target_dim {
        var xres = CheckResult { vio: REACH_MAX + REACH_TOL, mitigate: Mitigation.Cancel };
        copy64(xres.reason, "cross-dim reach");
        return xres;
    }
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
    if ctx.dim != ev.target_dim { return CheckResult {}; }
    let dx = ev.target_pos.x - ctx.pos.x;
    let dy = ev.target_pos.y - (ctx.pos.y + ctx.eye_height);
    let dz = ev.target_pos.z - ctx.pos.z;
    // Allow overlapping close-range melee (player width 0.6): eye-to-center dy (-0.62)
    // produces a ~90 deg vertical angle even when looking straight ahead at pitch=0.
    let horiz_sq = dx * dx + dz * dz;
    if horiz_sq <= 0.4225 && dy >= -2.0 && dy <= 2.0 { return CheckResult {}; }
    let dist = sqrt(horiz_sq + dy * dy);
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
