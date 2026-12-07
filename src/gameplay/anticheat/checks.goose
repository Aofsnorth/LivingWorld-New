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
    if !ctx.elytra_flying && speed > limit {
        let raw_vio = speed - limit;
        let vio = if is_finite(raw_vio) && raw_vio > 0.0 { raw_vio } else { 100.0 };
        var res = CheckResult { vio: vio, mitigate: Mitigation.Setback };
        var buf: u8[>..] = [];
        format(buf, "hspeed ", clamp_i32_display(speed), ">", clamp_i32_display(limit), " b/s");
        copy64(res.reason, buf);
        return res;
    }
    // Enforce Vanilla Java 26.3 3D "moved too quickly" cap per tick so pure vertical
    // teleports (dx == 0, dz == 0, large dy) cannot bypass the horizontal speed check.
    // Cap ticks to 20.0 (1.0s) so huge finite ev.dt cannot overflow ticks -> +Inf (inv_ticks == 0).
    let raw_ticks = if ev.dt > 0.05 { ev.dt / 0.05 } else { 1.0 };
    let ticks = if is_finite(raw_ticks) && raw_ticks <= 20.0 { raw_ticks } else { 20.0 };
    let inv_ticks = 1.0 / ticks;
    let ptx = dx * inv_ticks;
    let pty = dy * inv_ticks;
    let ptz = dz * inv_ticks;
    let pt_dist_sq = ptx * ptx + pty * pty + ptz * ptz;
    let max_3d_sq = if ctx.elytra_flying { MOVED_TOO_QUICKLY_ELYTRA_SQ } else { MOVED_TOO_QUICKLY_MAX_SQ };
    if !is_finite(pt_dist_sq) || pt_dist_sq > max_3d_sq {
        let raw_vio = if is_finite(pt_dist_sq) { (sqrt(pt_dist_sq) - sqrt(max_3d_sq)) * 20.0 } else { 100.0 };
        let vio = if is_finite(raw_vio) && raw_vio > 0.0 { raw_vio } else { 100.0 };
        var vres = CheckResult { vio: vio, mitigate: Mitigation.Setback };
        copy64(vres.reason, "moved too quickly");
        return vres;
    }
    return CheckResult {};
}

fn inspect_speed(ctx: PlayerCtx, ev: MoveEvent) -> CheckResult {
    return inspect_speed_scaled(ctx, ev, 1.0);
}

// Vanilla Java 26.3 ServerGamePacketListenerImpl.handleMovePlayer "moved too quickly!" check:
// compares (dist_sq - expected_sq) against (elytra ? 300.0 : 100.0) * clamp(packet_count, 1, 5).
fn inspect_moved_too_quickly(
    dx:            f64,
    dy:            f64,
    dz:            f64,
    expected_dx:   f64,
    expected_dy:   f64,
    expected_dz:   f64,
    packet_count:  i32,
    elytra_flying: bool,
) -> CheckResult {
    if !is_finite(dx) || !is_finite(dy) || !is_finite(dz)
        || !is_finite(expected_dx) || !is_finite(expected_dy) || !is_finite(expected_dz) {
        var nres = CheckResult { vio: 100.0, mitigate: Mitigation.Setback };
        copy64(nres.reason, "moved too quickly");
        return nres;
    }
    var packets = packet_count;
    if packets < 1 { packets = 1; }
    if packets > MOVED_TOO_QUICKLY_MAX_PACKETS { packets = MOVED_TOO_QUICKLY_MAX_PACKETS; }
    let dist_sq = dx * dx + dy * dy + dz * dz;
    let exp_sq = expected_dx * expected_dx + expected_dy * expected_dy + expected_dz * expected_dz;
    let diff_sq = dist_sq - exp_sq;
    let per_pkt = if elytra_flying { MOVED_TOO_QUICKLY_ELYTRA_SQ } else { MOVED_TOO_QUICKLY_MAX_SQ };
    let max_sq = per_pkt * packets;
    if !is_finite(dist_sq) || (is_finite(diff_sq) && diff_sq > max_sq) {
        let raw_vio = if is_finite(dist_sq) && is_finite(diff_sq) { diff_sq - max_sq } else { 100.0 };
        var res = CheckResult {
            vio:      if is_finite(raw_vio) && raw_vio > 0.0 { raw_vio } else { 100.0 },
            mitigate: Mitigation.Setback,
        };
        copy64(res.reason, "moved too quickly");
        return res;
    }
    return CheckResult {};
}

// Vanilla Java 26.3 ServerGamePacketListenerImpl "moved wrongly!" post-collision check:
// rejects residual squared displacement > 0.0625 (0.25^2 blocks^2) between server-moved and client pos.
// Note: handleMovePlayer zeroes residual_dy in Vanilla; handleMoveVehicle passes full 3D residual_dy.
fn inspect_moved_wrongly(residual_dx: f64, residual_dy: f64, residual_dz: f64) -> CheckResult {
    if !is_finite(residual_dx) || !is_finite(residual_dy) || !is_finite(residual_dz) {
        var nres = CheckResult { vio: 1.0, mitigate: Mitigation.Setback };
        copy64(nres.reason, "moved wrongly");
        return nres;
    }
    let dist_sq = residual_dx * residual_dx + residual_dy * residual_dy + residual_dz * residual_dz;
    if !is_finite(dist_sq) || dist_sq > MOVED_WRONGLY_THRESHOLD_SQ {
        let raw_vio = if is_finite(dist_sq) { dist_sq - MOVED_WRONGLY_THRESHOLD_SQ } else { 1.0 };
        var res = CheckResult {
            vio:      if is_finite(raw_vio) && raw_vio > 0.0 { raw_vio } else { 1.0 },
            mitigate: Mitigation.Setback,
        };
        copy64(res.reason, "moved wrongly");
        return res;
    }
    return CheckResult {};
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
    if !is_finite(ev.dt) || !is_finite(ev.real_dt) || ev.dt <= 0.0 || ev.real_dt <= 0.0 || ev.from_dim != ev.to_dim {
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
