// Redstone component evaluation & scheduling: torches, repeaters, comparators, observers,
// daylight detectors, target blocks, buttons, and pressure plates.
//
// Public invariants:
// - TickPriority follows Java 26.3 ordering (`-3` ExtremelyHigh .. `0` Normal; lower runs earlier on the same tick).
// - Torch burnout table caps at 128 entries (evicting slot 0 when full) and triggers on `>= 8` toggles within `60` ticks.
namespace redstone;

import std;
import math;
import gameplay.blocks;
import world.world;
import world.redstone.types;
import world.redstone.power;

// Vanilla Java 26.3 TickPriority ordering (lower value executes earlier on the same tick)
const TICK_PRIORITY_EXTREMELY_HIGH: i8 = -3;
const TICK_PRIORITY_VERY_HIGH:      i8 = -2;
const TICK_PRIORITY_HIGH:           i8 = -1;
const TICK_PRIORITY_NORMAL:         i8 = 0;

// --- Redstone Torch Inversion & Burnout (8 toggles in 60 ticks) --------------------

fn find_or_add_burnout(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in g_torch_burnout.len {
        if g_torch_burnout[i].dim == dim && g_torch_burnout[i].x == x &&
           g_torch_burnout[i].y == y && g_torch_burnout[i].z == z {
            return i;
        }
    }
    if g_torch_burnout.len < 128 {
        let idx = g_torch_burnout.len;
        g_torch_burnout.push(TorchBurnoutEntry { dim: dim, x: x, y: y, z: z });
        return idx;
    }
    g_torch_burnout[0] = TorchBurnoutEntry { dim: dim, x: x, y: y, z: z };
    return 0;
}

// Returns remaining ticks until the scheduled 160-tick burnout auto-restart tick, or 0 if elapsed.
fn torch_restart_remaining_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for e in g_torch_burnout {
        if e.dim == dim && e.x == x && e.y == y && e.z == z {
            if w.age < e.burned_until { return e.burned_until - w.age; }
            return 0;
        }
    }
    return 0;
}

// Vanilla Java 26.3 RedstoneTorchBlock uses a 60-tick sliding toggle window
// (RECENT_TOGGLE_TIMER = 60, MAX_RECENT_TOGGLES = 8; 160t is only the auto-restart delay).
// Returns ticks remaining until fewer than 8 toggles fall inside the 60-tick window, or 0 when
// an external neighbor update may relight the torch (BH-R1-042).
fn torch_burnout_remaining_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for e in g_torch_burnout {
        if e.dim == dim && e.x == x && e.y == y && e.z == z {
            let raw_cnt = e.count as i64;
            let cnt = if raw_cnt > 8 { 8 } else { raw_cnt };
            var recent: u8  = 0;
            var oldest: i64 = 0;
            for i in cnt {
                let t = e.ticks[i];
                if w.age >= t && w.age - t <= TORCH_BURNOUT_WINDOW {
                    if recent == 0 || t < oldest { oldest = t; }
                    recent++;
                }
            }
            if recent >= TORCH_BURNOUT_LIMIT {
                let expire = oldest + TORCH_BURNOUT_WINDOW + 1;
                if w.age < expire { return expire - w.age; }
            }
            return 0;
        }
    }
    return 0;
}

fn torch_burnout_remaining(w: world::World&, x: i32, y: i32, z: i32) -> i64 {
    return torch_burnout_remaining_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_torch_burned_out_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return torch_burnout_remaining_dim(w, dim, x, y, z) > 0;
}

fn is_torch_burned_out(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_torch_burned_out_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Records a torch toggle at `now_tick` and returns true if the torch just burned out (>= 8 toggles in 60 ticks).
fn record_torch_toggle(dim: i32, x: i32, y: i32, z: i32, now_tick: i64) -> bool {
    let idx = find_or_add_burnout(dim, x, y, z);
    if idx < 0 || idx >= g_torch_burnout.len { return false; }
    // Prune timestamps older than 60 ticks
    var kept: i64[8] = [0; 8];
    var kc:   u8     = 0;
    let raw_cnt = g_torch_burnout[idx].count as i64;
    let cnt = if raw_cnt > 8 { 8 } else { raw_cnt };
    for i in cnt {
        let t = g_torch_burnout[idx].ticks[i];
        if now_tick >= t && now_tick - t <= TORCH_BURNOUT_WINDOW {
            if kc < 8 {
                kept[kc] = t;
                kc++;
            }
        }
    }
    if kc < 8 {
        kept[kc] = now_tick;
        kc++;
    } else {
        // Shift left and append newest
        for i in 7 { kept[i] = kept[i + 1]; }
        kept[7] = now_tick;
    }
    g_torch_burnout[idx].ticks = kept;
    g_torch_burnout[idx].count = kc;
    if kc >= TORCH_BURNOUT_LIMIT {
        // Track the 160-tick Vanilla auto-restart deadline separately from the 60-tick lockout window.
        g_torch_burnout[idx].burned_until = now_tick + TORCH_BURNOUT_COOLDOWN;
        return true;
    }
    return false;
}

fn torch_should_be_unlit_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, id: u16) -> bool {
    let att = mounted_attach_dir(id);
    if att == DIR_NONE { return false; }
    let ax = x + dir_dx(att);
    let ay = y + dir_dy(att);
    let az = z + dir_dz(att);
    let exclude = dir_opposite(att);
    // 1. Attached block itself emits power toward the torch (e.g. torch mounted on a redstone block or active target).
    if emitted_power_in_dir_dim(w, dim, ax, ay, az, exclude, false, true) > 0 {
        return true;
    }
    // 2. If attached block is an opaque redstone conductor, check whether any of its 5 other
    //    neighbors provides strong power or wire signal into it (Vanilla Java SignalGetter.getSignal).
    let attached = world::get_block_dim(w, dim, ax, ay, az);
    if !is_opaque_conductor(attached) { return false; }
    for d in 6 {
        let dir = d as u8;
        if dir == exclude { continue; }
        let nx = ax + dir_dx(dir);
        let ny = ay + dir_dy(dir);
        let nz = az + dir_dz(dir);
        if emitted_power_in_dir_dim(w, dim, nx, ny, nz, dir_opposite(dir), true, true) > 0 {
            return true;
        }
    }
    return false;
}

fn torch_should_be_unlit(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    return torch_should_be_unlit_dim(w, world::DIM_OVERWORLD, x, y, z, id);
}

fn schedule_torch_check_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) {
    let id = world::get_block_dim(w, dim, x, y, z);
    if !is_redstone_torch(id) { return; }
    let cur_lit = get_prop_bool(id, "lit");
    let want_unlit = torch_should_be_unlit_dim(w, dim, x, y, z, id);
    if cur_lit == want_unlit {
        world::schedule_tick(w, dim, x, y, z, 2, world::TICK_KIND_REDSTONE, 0);
    }
}

fn schedule_torch_check(w: world::World&, x: i32, y: i32, z: i32) {
    schedule_torch_check_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// --- Repeater Delays (2/4/6/8 ticks), Locking & Diode Priority ---------------------

// Vanilla Java 26.3 DiodeBlock.shouldPrioritize (1.8+ / MC-54711): returns true when this diode
// outputs directly into another diode whose FACING != out_dir (i.e. not pointing back into it).
fn diode_should_prioritize_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, id: u16) -> bool {
    let f = get_facing(id);
    let out_dir = dir_opposite(f);
    if out_dir == DIR_NONE { return false; }
    let fx = x + dir_dx(out_dir);
    let fz = z + dir_dz(out_dir);
    let front = world::get_block_dim(w, dim, fx, y, fz);
    if is_repeater(front) || is_comparator(front) {
        return get_facing(front) != out_dir;
    }
    return false;
}

fn diode_should_prioritize(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    return diode_should_prioritize_dim(w, world::DIM_OVERWORLD, x, y, z, id);
}

// Vanilla Java 26.3 DiodeBlock.checkTickOnNeighbor tick priority:
//   EXTREMELY_HIGH (-3) when facing into another diode,
//   VERY_HIGH (-2) when currently powered (turning OFF),
//   HIGH (-1) when currently unpowered (turning ON).
fn diode_tick_priority_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, id: u16) -> i8 {
    if diode_should_prioritize_dim(w, dim, x, y, z, id) {
        return TICK_PRIORITY_EXTREMELY_HIGH;
    }
    if get_prop_bool(id, "powered") {
        return TICK_PRIORITY_VERY_HIGH;
    }
    return TICK_PRIORITY_HIGH;
}

fn diode_tick_priority(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> i8 {
    return diode_tick_priority_dim(w, world::DIM_OVERWORLD, x, y, z, id);
}

// Returns true if a powered repeater or comparator points into the side of this repeater.
fn repeater_is_locked_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, id: u16) -> bool {
    let f = get_facing(id);
    let sides: u8[2] = [dir_left(f), dir_right(f)];
    for s in sides {
        if s == DIR_NONE { continue; }
        let sx = x + dir_dx(s);
        let sz = z + dir_dz(s);
        let sb = world::get_block_dim(w, dim, sx, y, sz);
        if is_repeater(sb) {
            // Side repeater outputs into (x,y,z) iff its output dir == dir_opposite(s), i.e., its facing == s
            if get_facing(sb) == s && get_prop_bool(sb, "powered") {
                return true;
            }
        } else if is_comparator(sb) {
            if get_facing(sb) == s && (get_prop_bool(sb, "powered") || get_comparator_output(dim, sx, y, sz) > 0) {
                return true;
            }
        }
    }
    return false;
}

fn repeater_is_locked(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    return repeater_is_locked_dim(w, world::DIM_OVERWORLD, x, y, z, id);
}

// Reads back-input signal (0..15) for a repeater or comparator facing `f` (back is in direction `f`).
fn diode_back_input_power_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, f: u8) -> u8 {
    let bx = x + dir_dx(f);
    let bz = z + dir_dz(f);
    let back = world::get_block_dim(w, dim, bx, y, bz);
    var best = emitted_power_in_dir_dim(w, dim, bx, y, bz, dir_opposite(f), false, true);
    if is_opaque_conductor(back) {
        let cond = get_opaque_received_power_dim(w, dim, bx, y, bz);
        if cond > best { best = cond; }
    }
    return best;
}

fn diode_back_input_power(w: world::World&, x: i32, y: i32, z: i32, f: u8) -> u8 {
    return diode_back_input_power_dim(w, world::DIM_OVERWORLD, x, y, z, f);
}

fn update_repeater_state_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, changed: ChangedBlock[>..]&) -> bool {
    var cur = world::get_block_dim(w, dim, x, y, z);
    if !is_repeater(cur) { return false; }

    if !can_survive_dim(w, dim, x, y, z, cur) {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        queue_popped_drop_dim(dim, x, y, z, cur);
        changed.push(ChangedBlock { x: x, y: y, z: z, state: blocks::AIR });
        return true;
    }

    var lock_changed = false;
    let now_locked = repeater_is_locked_dim(w, dim, x, y, z, cur);
    let was_locked = get_prop_bool(cur, "locked");
    if now_locked != was_locked {
        let lnext, lok = set_bool_prop(cur, "locked", now_locked);
        if lok {
            world::set_block_dim(w, dim, x, y, z, lnext);
            changed.push(ChangedBlock { x: x, y: y, z: z, state: lnext });
            cur = lnext;
            lock_changed = true;
        }
    }
    if now_locked { return lock_changed; }

    let cur_powered = get_prop_bool(cur, "powered");
    let want_powered = diode_back_input_power_dim(w, dim, x, y, z, get_facing(cur)) > 0;
    if cur_powered != want_powered {
        let delay_setting = get_prop_int(cur, "delay", 1);
        let delay_clamped = if delay_setting < 1 { 1 } else if delay_setting > 4 { 4 } else { delay_setting };
        let delay_ticks: i64 = (delay_clamped as i64) * 2;
        let prio = diode_tick_priority_dim(w, dim, x, y, z, cur);
        world::schedule_tick(w, dim, x, y, z, delay_ticks, world::TICK_KIND_REDSTONE, prio);
    }
    return lock_changed;
}

fn update_repeater_state(w: world::World&, x: i32, y: i32, z: i32, changed: ChangedBlock[>..]&) -> bool {
    return update_repeater_state_dim(w, world::DIM_OVERWORLD, x, y, z, changed);
}

// --- Comparator: Compare/Subtract Modes & Container Fullness (0..15) ---------------

const COMP_SIG_CACHED:     u8 = 0x80;
const COMP_SIG_HAS_ANALOG: u8 = 0x40;
var g_comp_sig_cache: u8[>..] = [];

// Reads comparator analog signal (0..15) from blockstate-only containers (composter, cauldron,
// cake, beehive, respawn anchor, end portal frame, jukebox). Cached O(1) by block state ID.
