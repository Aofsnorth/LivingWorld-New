// Anti-cheat engine state, violation scoring, decay, and legacy check adapters.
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
