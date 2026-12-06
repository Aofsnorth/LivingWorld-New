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

fn clamp_i32_display(v: f64) -> i32 {
    if !is_finite(v) { return 0; }
    if v >= 2147483647.0 { return 2147483647; }
    if v <= -2147483648.0 { return -2147483647 - 1; }
    return v as i32;
}

fn inspect_speed_scaled(ctx: PlayerCtx, ev: MoveEvent, speed_mult: f64) -> CheckResult {
    if !is_finite(ev.dt) || ev.dt <= 0.0 || ev.from_dim != ev.to_dim { return CheckResult {}; }
    if !is_finite(ev.from.x) || !is_finite(ev.from.y) || !is_finite(ev.from.z)
        || !is_finite(ev.to.x) || !is_finite(ev.to.y) || !is_finite(ev.to.z) {
        var nres = CheckResult { vio: 100.0, mitigate: Mitigation.Setback };
        copy64(nres.reason, "hspeed non-finite");
        return nres;
    }
    let dx = ev.to.x - ev.from.x;
    let dz = ev.to.z - ev.from.z;
    let dy = ev.to.y - ev.from.y;
    let speed = sqrt(dx * dx + dz * dz) / ev.dt;
    if !is_finite(speed) || !is_finite(dy) {
        var ores = CheckResult { vio: 100.0, mitigate: Mitigation.Setback };
        copy64(ores.reason, "hspeed overflow");
        return ores;
    }
    let mult = if is_finite(speed_mult) && speed_mult > 1.0 {
        if speed_mult > 1000.0 { 1000.0 } else { speed_mult }
    } else {
        1.0
    };
    // Allow vanilla sprint-jump impulse, head-hitters, step-ups, and UDP tick jitter
    // without false-positive rollbacks while still catching genuine speed/teleport hacks.
    let airborne_or_jump = !ctx.on_ground || dy > 0.05;
    let base_limit = if ctx.sprinting || airborne_or_jump { 13.5 } else { 8.5 };
    let limit = base_limit * mult;
    if speed <= limit { return CheckResult {}; }
    let raw_vio = speed - limit;
    let vio = if is_finite(raw_vio) { raw_vio } else { 100.0 };
    var res = CheckResult { vio: vio, mitigate: Mitigation.Setback };
    var buf: u8[>..] = [];
    format(buf, "hspeed ", clamp_i32_display(speed), ">", clamp_i32_display(limit), " b/s");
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
    let limit = REACH_MAX + REACH_TOL;
    if !is_finite(ctx.pos.x) || !is_finite(ctx.pos.y) || !is_finite(ctx.pos.z)
        || !is_finite(ctx.eye_height)
        || !is_finite(ev.target_pos.x) || !is_finite(ev.target_pos.y) || !is_finite(ev.target_pos.z) {
        var nres = CheckResult { vio: limit, mitigate: Mitigation.Cancel };
        copy64(nres.reason, "reach non-finite");
        return nres;
    }
    let dx = ev.target_pos.x - ctx.pos.x;
    let dy = ev.target_pos.y - (ctx.pos.y + ctx.eye_height);
    let dz = ev.target_pos.z - ctx.pos.z;
    let dist = sqrt(dx * dx + dy * dy + dz * dz);
    if !is_finite(dist) {
        var ores = CheckResult { vio: limit, mitigate: Mitigation.Cancel };
        copy64(ores.reason, "reach overflow");
        return ores;
    }
    if dist <= limit { return CheckResult {}; }
    let raw_vio = dist - limit;
    var res = CheckResult { vio: if is_finite(raw_vio) { raw_vio } else { limit }, mitigate: Mitigation.Cancel };
    var buf: u8[>..] = [];
    format(buf, "reach ", dist, ">", limit);
    copy64(res.reason, buf);
    return res;
}

fn inspect_timer(ev: MoveEvent) -> CheckResult {
    if !is_finite(ev.dt) || !is_finite(ev.real_dt) || ev.dt <= 0.0 || ev.real_dt <= 0.0 {
        return CheckResult {};
    }
    let ratio = ev.dt / ev.real_dt;
    if !is_finite(ratio) {
        var ores = CheckResult { vio: 100.0, mitigate: Mitigation.None };
        copy64(ores.reason, "timer overflow");
        return ores;
    }
    if ratio <= TIMER_MAX_RATIO { return CheckResult {}; }
    let raw_vio = ratio - TIMER_MAX_RATIO;
    var res = CheckResult { vio: if is_finite(raw_vio) { raw_vio } else { 100.0 }, mitigate: Mitigation.None };
    var buf: u8[>..] = [];
    format(buf, "timer ", ratio, "x");
    copy64(res.reason, buf);
    return res;
}

fn inspect_autoclicker(ev: AttackEvent) -> CheckResult {
    if !is_finite(ev.interval) || ev.interval <= 0.0 { return CheckResult {}; }
    let cps = 1.0 / ev.interval;
    if !is_finite(cps) {
        var ores = CheckResult { vio: 100.0, mitigate: Mitigation.None };
        copy64(ores.reason, "cps overflow");
        return ores;
    }
    if cps <= MAX_CPS { return CheckResult {}; }
    let raw_vio = cps - MAX_CPS;
    var res = CheckResult { vio: if is_finite(raw_vio) { raw_vio } else { 100.0 }, mitigate: Mitigation.None };
    var buf: u8[>..] = [];
    format(buf, "cps ", cps);
    copy64(res.reason, buf);
    return res;
}

fn inspect_killaura(ctx: PlayerCtx, ev: AttackEvent) -> CheckResult {
    if ctx.dim != ev.target_dim { return CheckResult {}; }
    if !is_finite(ctx.pos.x) || !is_finite(ctx.pos.y) || !is_finite(ctx.pos.z)
        || !is_finite(ctx.eye_height) || !is_finite(ctx.yaw) || !is_finite(ctx.pitch)
        || !is_finite(ev.target_pos.x) || !is_finite(ev.target_pos.y) || !is_finite(ev.target_pos.z) {
        var nres = CheckResult { vio: 1.0, mitigate: Mitigation.Cancel };
        copy64(nres.reason, "aim non-finite");
        return nres;
    }
    let dx = ev.target_pos.x - ctx.pos.x;
    let dy = ev.target_pos.y - (ctx.pos.y + ctx.eye_height);
    let dz = ev.target_pos.z - ctx.pos.z;
    // Allow overlapping close-range melee (player width 0.6): eye-to-center dy (-0.62)
    // produces a ~90 deg vertical angle even when looking straight ahead at pitch=0.
    let horiz_sq = dx * dx + dz * dz;
    if !is_finite(horiz_sq) || !is_finite(dy) {
        var ores = CheckResult { vio: 1.0, mitigate: Mitigation.Cancel };
        copy64(ores.reason, "aim overflow");
        return ores;
    }
    if horiz_sq <= 0.4225 && dy >= -2.0 && dy <= 2.0 { return CheckResult {}; }
    let dist = sqrt(horiz_sq + dy * dy);
    if !is_finite(dist) {
        var dres = CheckResult { vio: 1.0, mitigate: Mitigation.Cancel };
        copy64(dres.reason, "aim overflow");
        return dres;
    }
    if dist == 0.0 { return CheckResult {}; }

    let yaw = ctx.yaw * DEG2RAD;
    let pitch = ctx.pitch * DEG2RAD;
    let lx = -cos(pitch) * sin(yaw);
    let ly = -sin(pitch);
    let lz = cos(pitch) * cos(yaw);
    var dot = (lx * dx + ly * dy + lz * dz) / dist;
    if !is_finite(dot) {
        var bres = CheckResult { vio: 1.0, mitigate: Mitigation.Cancel };
        copy64(bres.reason, "aim non-finite");
        return bres;
    }
    if dot > 1.0 { dot = 1.0; }
    else if dot < -1.0 { dot = -1.0; }
    let angle = acos(dot) * RAD2DEG;
    if !is_finite(angle) {
        var ares = CheckResult { vio: 1.0, mitigate: Mitigation.Cancel };
        copy64(ares.reason, "aim non-finite");
        return ares;
    }
    if angle <= MAX_AIM_ANGLE_DEG { return CheckResult {}; }

    var res = CheckResult { vio: (angle - MAX_AIM_ANGLE_DEG) / 30.0, mitigate: Mitigation.Cancel };
    var buf: u8[>..] = [];
    format(buf, "aim ", clamp_i32_display(angle), " deg");
    copy64(res.reason, buf);
    return res;
}

// --- Engine profile management & dispatch ------------------------------------------
