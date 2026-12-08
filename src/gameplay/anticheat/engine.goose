// Anti-cheat engine state, violation scoring, decay, and legacy check adapters.
//
// Public invariants:
// - Player profile slots are keyed by up to 40-byte IDs and recycled via the `active` flag on `forget`/`decay_all`.
// - `decay_per_tick` outside `(0.0, 1.0]` defaults to `1.0` (no decay); out-of-range check IDs (`< 0 || >= NUM_CHECKS`) are safe no-ops.
// - `decay_all` automatically frees cleared non-exempt slots so idle player tables stay bounded.
namespace anticheat;

import std;
import math;
import gameplay.anticheat.types;
import gameplay.anticheat.checks;

fn init_engine(eng: Engine&, cfg: Config) {
    eng.cfg = cfg;
    eng.slots.clear();
}

fn find_slot(eng: Engine&, key: const u8[:]) -> i64 {
    let k = if key.len > 40 { key[..40] } else { key };
    for i in eng.slots.len {
        if eng.slots[i].active && eng.slots[i].key == k { return i; }
    }
    return -1;
}

fn ensure_slot(eng: Engine&, key: const u8[:]) -> i64 {
    let existing = find_slot(eng, key);
    if existing >= 0 { return existing; }
    let decay = if is_finite(eng.cfg.decay_per_tick) && eng.cfg.decay_per_tick > 0.0 && eng.cfg.decay_per_tick <= 1.0 { eng.cfg.decay_per_tick } else { 1.0 };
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

fn reset_check_score(eng: Engine&, key: const u8[:], check: i32) {
    if check < 0 || check >= (NUM_CHECKS as i32) { return; }
    let idx = find_slot(eng, key);
    if idx >= 0 {
        eng.slots[idx].profile.scores[check] = 0.0;
    }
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
    if check < 0 || check >= (NUM_CHECKS as i32) { return false; }
    if sidx < 0 || sidx >= eng.slots.len { return false; }
    if !is_finite(res.vio) || !(res.vio > 0.0) { return false; }
    let cc = eng.cfg.checks[check];
    if cc.disabled { return false; }
    let safe_comp = if is_finite(comp) && comp > 0.0 { comp } else { 0.25 };
    let weighted = res.vio * effective_weight(cc) * safe_comp;
    if !is_finite(weighted) || !(weighted > 0.0) { return false; }
    let score = profile_add(eng.slots[sidx].profile, check, weighted);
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
fn handle_move_scaled(
    eng:        Engine&,
    ctx:        PlayerCtx,
    ev:         MoveEvent&,
    speed_mult: f64,
    out:        Outcome[>..]&,
) -> i32 {
    if !eng.cfg.enabled || ctx.exempt { return 0; }
    let sidx = ensure_slot(eng, ctx.key);
    if eng.slots[sidx].profile.exempt { return 0; }

    let comp = compensation(ctx);
    var count: i32 = 0;

    if !eng.cfg.checks[CHECK_SPEED].disabled {
        let r = inspect_speed_scaled(ctx, ev, speed_mult);
        if record_check_outcome(eng, sidx, CHECK_SPEED, comp, r, out) {
            count++;
            let act = out[out.len - 1].action;
            let should_rollback = match act {
                Setback => true,
                Kick => true,
                Ban => true,
                _ => false,
            };
            if should_rollback {
                match r.mitigate {
                    Cancel => { ev.cancelled = true; },
                    Setback => { ev.cancelled = true; },
                    _ => {},
                }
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

fn handle_move(eng: Engine&, ctx: PlayerCtx, ev: MoveEvent&, out: Outcome[>..]&) -> i32 {
    return handle_move_scaled(eng, ctx, ev, 1.0, out);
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
    let dist_sq = dx * dx + dy * dy + dz * dz;
    if !is_finite(dist_sq) || dist_sq > limit * limit {
        if prof.violations < 2147483647 { prof.violations++; }
        return false;
    }
    return true;
}

fn check_reach_dim(
    p_dim:    i32,
    px:       f64,
    py:       f64,
    pz:       f64,
    t_dim:    i32,
    tx:       f64,
    ty:       f64,
    tz:       f64,
    creative: bool,
    prof:     Profile&,
) -> bool {
    if p_dim != t_dim {
        if !prof.exempt && prof.violations < 2147483647 { prof.violations++; }
        return false;
    }
    if prof.exempt { return true; }
    return check_reach(px, py, pz, tx, ty, tz, creative, prof);
}

fn check_movement(dx: f64, dy: f64, dz: f64, on_ground: bool, creative: bool, prof: Profile&) -> bool {
    if creative || prof.exempt {
        prof.air_ticks = 0;
        return true;
    }
    let horiz = sqrt(dx * dx + dz * dz);
    let dist_sq = dx * dx + dy * dy + dz * dz;
    if !is_finite(horiz) || !is_finite(dy) || !is_finite(dist_sq)
        || horiz > MAX_SPEED_PER_TICK || dist_sq > MOVED_TOO_QUICKLY_MAX_SQ {
        if prof.violations < 2147483647 { prof.violations++; }
        return false;
    }
    if on_ground || dy < FLOATING_DY_THRESHOLD {
        prof.air_ticks = 0;
    } else {
        if prof.air_ticks < 2147483647 { prof.air_ticks++; }
        if prof.air_ticks > MAX_AIR_TICKS {
            if prof.violations < 2147483647 { prof.violations++; }
            return false;
        }
    }
    return true;
}

// Vanilla Java 26.3 ServerGamePacketListenerImpl floating kick tracker:
// counts consecutive ticks with dy >= -0.03125 without ground/support/exemption and returns false
// (kick: multiplayer.disconnect.flying) once air_ticks exceeds MAX_AIR_TICKS (80 ticks = 4.0s).
fn check_floating_tick(
    prof:               Profile&,
    dy:                 f64,
    exempt:             bool,
    allow_flight:       bool,
    has_support_around: bool,
) -> bool {
    if prof.exempt || exempt || allow_flight || has_support_around || (is_finite(dy) && dy < FLOATING_DY_THRESHOLD) {
        prof.air_ticks = 0;
        return true;
    }
    if prof.air_ticks < 2147483647 { prof.air_ticks++; }
    if prof.air_ticks > MAX_AIR_TICKS {
        if prof.violations < 2147483647 { prof.violations++; }
        return false;
    }
    return true;
}

fn check_packet_rate(prof: Profile&) -> bool {
    if prof.exempt { return true; }
    if prof.packets_this_sec < 2147483647 { prof.packets_this_sec++; }
    if prof.packets_this_sec > MAX_PACKETS_PER_SEC {
        if prof.violations < 2147483647 { prof.violations++; }
        return false;
    }
    return true;
}

// Global runtime anticheat engine shared across Java, Bedrock, and server tick.
var g_engine = Engine {};
var g_ac_outs: Outcome[>..] = [];

fn make_ctx(
    key:       const u8[:],
    x:         f64,
    y:         f64,
    z:         f64,
    yaw:       f64,
    pitch:     f64,
    sprinting: bool,
    on_ground: bool,
    exempt:    bool,
) -> PlayerCtx {
    var ctx = PlayerCtx {
        pos:       Vec3 { x: x, y: y, z: z },
        yaw:       yaw,
        pitch:     pitch,
        sprinting: sprinting,
        on_ground: on_ground,
        exempt:    exempt,
    };
    copy40(ctx.key, key);
    let n = if key.len < 32 { key.len } else { 32 };
    for i in n { ctx.name.push(key[i]); }
    return ctx;
}

fn make_ctx_dim(
    key:       const u8[:],
    x:         f64,
    y:         f64,
    z:         f64,
    yaw:       f64,
    pitch:     f64,
    sprinting: bool,
    on_ground: bool,
    exempt:    bool,
    dim:       i32,
) -> PlayerCtx {
    var ctx = make_ctx(key, x, y, z, yaw, pitch, sprinting, on_ground, exempt);
    ctx.dim = dim;
    return ctx;
}

// Returns true if movement is allowed, false if cancelled/setback by anticheat.
// Uses actual elapsed dt (clamped to [0.05, 1.00]s) and speed_mult (Speed effect/ice/knockback),
// and resets the Speed violation score when issuing a setback to prevent rollback death spirals.
fn check_player_move_dt(
    key:        const u8[:],
    fx:         f64,
    fy:         f64,
    fz:         f64,
    tx:         f64,
    ty:         f64,
    tz:         f64,
    yaw:        f64,
    pitch:      f64,
    sprinting:  bool,
    on_ground:  bool,
    exempt:     bool,
    dt:         f64,
    speed_mult: f64,
) -> bool {
    if !g_engine.cfg.enabled || exempt { return true; }
    var eff_dt = if is_finite(dt) { dt } else { 0.05 };
    if eff_dt < 0.05 { eff_dt = 0.05; }
    if eff_dt > 1.00 { eff_dt = 1.00; }
    // Fast path: legal horizontal speed produces zero Speed & Timer violations
    // (ev.dt == ev.real_dt => timer ratio == 1.0 <= TIMER_MAX_RATIO), so skip
    // PlayerCtx construction, O(N) slot scan, and sqrt. Strict `<` preserves
    // boundary and NaN behavior identically to inspect_speed_scaled.
    let dx = tx - fx;
    let dz = tz - fz;
    let dy = ty - fy;
    let mult = if is_finite(speed_mult) && speed_mult > 1.0 {
        if speed_mult > 1000.0 { 1000.0 } else { speed_mult }
    } else {
        1.0
    };
    let base_limit = if sprinting || !on_ground || dy > 0.05 { 13.5 } else { 8.5 };
    let max_dist = base_limit * mult * eff_dt;
    let ticks = eff_dt / 0.05;
    let max_3d_sq = MOVED_TOO_QUICKLY_MAX_SQ * ticks * ticks;
    let h_dist_sq = dx * dx + dz * dz;
    if is_finite(fx) && is_finite(fy) && is_finite(fz)
        && is_finite(tx) && is_finite(ty) && is_finite(tz)
        && h_dist_sq < max_dist * max_dist
        && h_dist_sq + dy * dy < max_3d_sq
    {
        return true;
    }
    let ctx = make_ctx(key, fx, fy, fz, yaw, pitch, sprinting, on_ground, exempt);
    var ev = MoveEvent {
        from:    Vec3 { x: fx, y: fy, z: fz },
        to:      Vec3 { x: tx, y: ty, z: tz },
        dt:      eff_dt,
        real_dt: eff_dt,
    };
    g_ac_outs.clear();
    let _ = handle_move_scaled(g_engine, ctx, ev, speed_mult, g_ac_outs);
    if ev.cancelled {
        reset_check_score(g_engine, key, CHECK_SPEED);
        return false;
    }
    return true;
}

fn check_player_move_dt_dim(
    key:        const u8[:],
    from_dim:   i32,
    fx:         f64,
    fy:         f64,
    fz:         f64,
    to_dim:     i32,
    tx:         f64,
    ty:         f64,
    tz:         f64,
    yaw:        f64,
    pitch:      f64,
    sprinting:  bool,
    on_ground:  bool,
    exempt:     bool,
    dt:         f64,
    speed_mult: f64,
) -> bool {
    if !g_engine.cfg.enabled || exempt || from_dim != to_dim { return true; }
    return check_player_move_dt(key, fx, fy, fz, tx, ty, tz, yaw, pitch, sprinting, on_ground, exempt, dt, speed_mult);
}

fn check_player_move(
    key:       const u8[:],
    fx:        f64,
    fy:        f64,
    fz:        f64,
    tx:        f64,
    ty:        f64,
    tz:        f64,
    yaw:       f64,
    pitch:     f64,
    sprinting: bool,
    on_ground: bool,
    exempt:    bool,
) -> bool {
    return check_player_move_dt(key, fx, fy, fz, tx, ty, tz, yaw, pitch, sprinting, on_ground, exempt, 0.05, 1.0);
}

fn check_player_move_dim(
    key:       const u8[:],
    from_dim:  i32,
    fx:        f64,
    fy:        f64,
    fz:        f64,
    to_dim:    i32,
    tx:        f64,
    ty:        f64,
    tz:        f64,
    yaw:       f64,
    pitch:     f64,
    sprinting: bool,
    on_ground: bool,
    exempt:    bool,
) -> bool {
    return check_player_move_dt_dim(key, from_dim, fx, fy, fz, to_dim, tx, ty, tz, yaw, pitch, sprinting, on_ground, exempt, 0.05, 1.0);
}

// Dimension-aware sibling of `check_player_attack`; always rejects cross-dimension targets.
fn check_player_attack_dim(
    key:    const u8[:],
    p_dim:  i32,
    px:     f64,
    py:     f64,
    pz:     f64,
    yaw:    f64,
    pitch:  f64,
    t_dim:  i32,
    tx:     f64,
    ty:     f64,
    tz:     f64,
    exempt: bool,
) -> bool {
    if p_dim != t_dim && (!g_engine.cfg.enabled || exempt) { return false; }
    if !g_engine.cfg.enabled || exempt { return true; }
    let ctx = make_ctx_dim(key, px, py, pz, yaw, pitch, false, true, exempt, p_dim);
    var ev = AttackEvent {
        target_pos: Vec3 { x: tx, y: ty, z: tz },
        interval:   0.25,
        target_dim: t_dim,
    };
    g_ac_outs.clear();
    let _ = handle_attack(g_engine, ctx, ev, g_ac_outs);
    if p_dim != t_dim { return false; }
    return !ev.cancelled;
}

// Returns true if attack is allowed, false if cancelled by anticheat (Reach / KillAura / Autoclicker).
fn check_player_attack(
    key:    const u8[:],
    px:     f64,
    py:     f64,
    pz:     f64,
    yaw:    f64,
    pitch:  f64,
    tx:     f64,
    ty:     f64,
    tz:     f64,
    exempt: bool,
) -> bool {
    return check_player_attack_dim(key, 0, px, py, pz, yaw, pitch, 0, tx, ty, tz, exempt);
}

// Returns true if block break/place reach is within allowed range.
fn check_player_block_reach(
    px:       f64,
    py:       f64,
    pz:       f64,
    bx:       i32,
    by:       i32,
    bz:       i32,
    creative: bool,
    prof:     Profile&,
) -> bool {
    if !g_engine.cfg.enabled || prof.exempt { return true; }
    return check_reach(px, py + PLAYER_EYE_STANDING, pz, bx + 0.5, by + 0.5, bz + 0.5, creative, prof);
}

// Dimension-aware sibling of `check_player_block_reach` accepting explicit pose eye height
// (`player_eye_height`: standing 1.62, sneak 1.27, swim/crawl/elytra 0.4, sleep 0.2).
fn check_player_block_reach_dim_eye(
    p_dim:      i32,
    px:         f64,
    py:         f64,
    pz:         f64,
    eye_height: f64,
    b_dim:      i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    creative:   bool,
    prof:       Profile&,
) -> bool {
    if p_dim != b_dim && (!g_engine.cfg.enabled || prof.exempt) { return false; }
    if !g_engine.cfg.enabled || prof.exempt { return true; }
    let eye = if is_finite(eye_height) { eye_height } else { PLAYER_EYE_STANDING };
    return check_reach_dim(p_dim, px, py + eye, pz, b_dim, bx + 0.5, by + 0.5, bz + 0.5, creative, prof);
}

// Dimension-aware sibling of `check_player_block_reach`; rejects cross-dimension block actions.
fn check_player_block_reach_dim(
    p_dim:    i32,
    px:       f64,
    py:       f64,
    pz:       f64,
    b_dim:    i32,
    bx:       i32,
    by:       i32,
    bz:       i32,
    creative: bool,
    prof:     Profile&,
) -> bool {
    return check_player_block_reach_dim_eye(p_dim, px, py, pz, PLAYER_EYE_STANDING, b_dim, bx, by, bz, creative, prof);
}
