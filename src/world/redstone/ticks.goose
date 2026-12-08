// Scheduled redstone tick handlers for torches, repeaters, comparators, observers, buttons, plates,
// lamps, crafters, target blocks, pistons, and dispensers/droppers.
//
// Public invariants:
// - `g_active_plates` caps at 256 entries (recycling unoccupied slots or slot 0 when full).
// - `drain_released_plates` (Overworld `BlockPos`, cap 64), `drain_released_plates_dim` (all dims, cap 64),
//   `drain_pending_dispenses` (fired dispenser/dropper results, cap 128), and `drain_pending_tnt_ignitions`
//   (all-dimension TNT hits validated via `check_tnt_redstone_ignition_dim`, cap 128) append pending items to `out`
//   and clear their internal queues.
// - `propagate_scheduled_dim` runs `propagate_collect_dim` across all dimensions (capturing TNT hits and
//   notifying observers).
// - `tick_torch` verifies the target is still a redstone torch before toggling or recording burnout.
namespace redstone;

import std;
import gameplay.blocks;
import gameplay.container;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;
import world.redstone.pistons;
import world.redstone.devices_io;
import world.redstone.devices;
import world.redstone.propagate;

const MAX_ACTIVE_PLATES:    i64 = 256;
const MAX_RELEASED_PLATES:  i64 = 64;
const MAX_PENDING_DISPENSE: i64 = 128;
const MAX_PENDING_TNT_HITS: i64 = 128;
const TICK_I64_MAX:         i64 = 9223372036854775807;

struct ActivePlate {
    dim:      i32,
    x:        i32,
    y:        i32,
    z:        i32,
    occupied: bool,
}

struct ReleasedPlate {
    dim: i32,
    x:   i32,
    y:   i32,
    z:   i32,
}

struct PendingDispense {
    dim:    i32,
    src_x:  i32,
    src_y:  i32,
    src_z:  i32,
    result: DispenseResult,
}

struct PendingTntHit {
    dim: i32,
    x:   i32,
    y:   i32,
    z:   i32,
}

var g_active_plates:       ActivePlate[>..]     = [];
var g_released_plates:     BlockPos[>..]        = [];
var g_released_plates_dim: ReleasedPlate[>..]   = [];
var g_pending_dispenses:   PendingDispense[>..] = [];
var g_pending_tnt_hits:    PendingTntHit[>..]   = [];

var _rstick_name_buf:    u8[>..]                   = [];
var _rstick_changed_buf: ChangedBlock[>..]         = [];
var _rstick_tnt_buf:     ChangedBlock[>..]         = [];
var _rstick_due_buf:     world::ScheduledTick[>..] = [];

fn set_plate_occupied(dim: i32, x: i32, y: i32, z: i32, occupied: bool) {
    for i in g_active_plates.len {
        if g_active_plates[i].dim == dim
            && g_active_plates[i].x == x
            && g_active_plates[i].y == y
            && g_active_plates[i].z == z {
            g_active_plates[i].occupied = occupied;
            return;
        }
    }
    if !occupied { return; }
    if g_active_plates.len < MAX_ACTIVE_PLATES {
        g_active_plates.push(ActivePlate { dim: dim, x: x, y: y, z: z, occupied: true });
    } else {
        for i in g_active_plates.len {
            if !g_active_plates[i].occupied {
                g_active_plates[i] = ActivePlate { dim: dim, x: x, y: y, z: z, occupied: true };
                return;
            }
        }
        g_active_plates[0] = ActivePlate { dim: dim, x: x, y: y, z: z, occupied: true };
    }
}

fn is_plate_occupied(dim: i32, x: i32, y: i32, z: i32) -> bool {
    for &ap in g_active_plates {
        if ap.occupied && ap.dim == dim && ap.x == x && ap.y == y && ap.z == z {
            return true;
        }
    }
    return false;
}

fn drain_released_plates(out: BlockPos[>..]&) {
    for &p in g_released_plates {
        out.push(p);
    }
    g_released_plates.clear();
}

fn drain_released_plates_dim(out: ReleasedPlate[>..]&) {
    for &p in g_released_plates_dim {
        out.push(p);
    }
    g_released_plates_dim.clear();
}

fn drain_pending_dispenses(out: PendingDispense[>..]&) {
    for &d in g_pending_dispenses {
        out.push(d);
    }
    g_pending_dispenses.clear();
}

fn queue_pending_tnt_hit(dim: i32, x: i32, y: i32, z: i32) {
    for &p in g_pending_tnt_hits {
        if p.dim == dim && p.x == x && p.y == y && p.z == z {
            return;
        }
    }
    if g_pending_tnt_hits.len < MAX_PENDING_TNT_HITS {
        g_pending_tnt_hits.push(PendingTntHit { dim: dim, x: x, y: y, z: z });
    }
}

// Evaluates queued TNT redstone hits across all dimensions via `check_tnt_redstone_ignition_dim`,
// clearing ignited TNT blocks to air and appending 80-tick fuse records to `out`.
fn drain_pending_tnt_ignitions(w: world::World&, out: TntIgnition[>..]&) {
    for i in g_pending_tnt_hits.len {
        let h = g_pending_tnt_hits[i];
        let ign = check_tnt_redstone_ignition_dim(w, h.dim, h.x, h.y, h.z);
        if ign.ignited {
            out.push(ign);
        }
    }
    g_pending_tnt_hits.clear();
}

// Dimension-safe propagation helper for scheduled ticks: runs `propagate_collect_dim`
// (capturing TNT hits and notifying observers) across all dimensions.
fn propagate_scheduled_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) {
    _rstick_changed_buf.clear();
    _rstick_tnt_buf.clear();
    let _ = propagate_collect_dim(w, dim, x, y, z, _rstick_changed_buf, _rstick_tnt_buf);
    for i in _rstick_tnt_buf.len {
        let h = _rstick_tnt_buf[i];
        queue_pending_tnt_hit(dim, h.x, h.y, h.z);
    }
}

fn schedule_redstone_tick_safe(
    w:           world::World&,
    dim:         i32,
    x:           i32,
    y:           i32,
    z:           i32,
    delay_ticks: i64,
    priority:    i8,
) {
    var delay: i64 = if delay_ticks > 0 { delay_ticks } else { 1 };
    if w.age >= 0 {
        let headroom = TICK_I64_MAX - w.age;
        if headroom <= 0 { return; }
        if delay > headroom { delay = headroom; }
    }
    world::schedule_tick(w, dim, x, y, z, delay, world::TICK_KIND_REDSTONE, priority);
}

fn propagate_diode_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, out_dir: u8) {
    propagate_scheduled_dim(w, dim, x, y, z);
    if out_dir != DIR_NONE {
        propagate_scheduled_dim(w, dim, x + dir_dx(out_dir), y + dir_dy(out_dir), z + dir_dz(out_dir));
    }
}

fn tick_torch(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_redstone_torch(cur) { return false; }
    let cur_lit = get_prop_bool(cur, "lit");
    let want_unlit = torch_should_be_unlit_dim(w, dim, x, y, z, cur);

    if cur_lit && want_unlit {
        let next, ok = set_bool_prop(cur, "lit", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let burned = record_torch_toggle(dim, x, y, z, w.age);
            if burned {
                schedule_redstone_tick_safe(w, dim, x, y, z, TORCH_BURNOUT_COOLDOWN, TICK_PRIORITY_NORMAL);
            }
            propagate_scheduled_dim(w, dim, x, y, z);
            return true;
        }
    } else if !cur_lit && !want_unlit {
        let rem = torch_burnout_remaining_dim(w, dim, x, y, z);
        if rem > 0 {
            // BH-R1-042: Torch still has >= 8 toggles within the 60-tick sliding window; stay unlit
            // and preserve the 160-tick Vanilla auto-restart tick (scheduler keeps 1 tick per pos).
            let restart = torch_restart_remaining_dim(w, dim, x, y, z);
            let delay = if restart > rem { restart } else { rem };
            schedule_redstone_tick_safe(w, dim, x, y, z, delay, TICK_PRIORITY_NORMAL);
            return false;
        }
        let next, ok = set_bool_prop(cur, "lit", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            propagate_scheduled_dim(w, dim, x, y, z);
            return true;
        }
    }
    return false;
}

fn tick_repeater(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_repeater(cur) { return false; }
    if !can_survive_dim(w, dim, x, y, z, cur) {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        queue_popped_drop_dim(dim, x, y, z, cur);
        propagate_diode_dim(w, dim, x, y, z, dir_opposite(get_facing(cur)));
        return true;
    }
    if repeater_is_locked_dim(w, dim, x, y, z, cur) { return false; }

    let cur_powered = get_prop_bool(cur, "powered");
    let f = get_facing(cur);
    let want_powered = diode_back_input_power_dim(w, dim, x, y, z, f) > 0;
    let delay_setting = get_prop_int(cur, "delay", 1);
    let delay_clamped = if delay_setting < 1 { 1 } else if delay_setting > 4 { 4 } else { delay_setting };
    let delay_ticks: i64 = (delay_clamped as i64) * 2;

    if cur_powered && !want_powered {
        let next, ok = set_bool_prop(cur, "powered", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            propagate_diode_dim(w, dim, x, y, z, dir_opposite(f));
            return true;
        }
    } else if !cur_powered {
        // Vanilla repeater pulses ON even if a short input pulse already ended, then schedules OFF
        let next, ok = set_bool_prop(cur, "powered", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if !want_powered {
                schedule_redstone_tick_safe(w, dim, x, y, z, delay_ticks, diode_tick_priority_dim(w, dim, x, y, z, next));
            }
            propagate_diode_dim(w, dim, x, y, z, dir_opposite(f));
            return true;
        }
    }
    return false;
}

fn tick_comparator_core(w: world::World&, dim: i32, x: i32, y: i32, z: i32, container_rear: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_comparator(cur) { return false; }
    if !can_survive_dim(w, dim, x, y, z, cur) {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        queue_popped_drop_dim(dim, x, y, z, cur);
        set_comparator_output(dim, x, y, z, 0);
        propagate_diode_dim(w, dim, x, y, z, dir_opposite(get_facing(cur)));
        return true;
    }
    let want_out = compute_comparator_output_dim(w, dim, x, y, z, cur, container_rear);
    let cur_out = get_comparator_output(dim, x, y, z);
    let want_powered = want_out > 0;
    let cur_powered = get_prop_bool(cur, "powered");

    if want_out == cur_out && want_powered == cur_powered { return false; }

    set_comparator_output(dim, x, y, z, want_out);
    if want_powered != cur_powered {
        let next, ok = set_bool_prop(cur, "powered", want_powered);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
        }
    }
    propagate_diode_dim(w, dim, x, y, z, dir_opposite(get_facing(cur)));
    return true;
}

fn tick_comparator(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return tick_comparator_core(w, dim, x, y, z, -1);
}

fn tick_comparator_with_containers(
    w:      world::World&,
    cstore: container::Store&,
    dim:    i32,
    x:      i32,
    y:      i32,
    z:      i32,
) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_comparator(cur) { return false; }
    let f = get_facing(cur);
    let bx = x + dir_dx(f);
    let bz = z + dir_dz(f);
    // BH-R1-040: Preserve 0 for empty containers vs -1 for absent containers so
    // `compute_comparator_output_dim` applies the MC-64394 weak-signal (<15) override.
    var cre = comparator_container_signal_opt_dim(cstore, w, dim, bx, y, bz);
    if cre < 0 {
        let back = world::get_block_dim(w, dim, bx, y, bz);
        if is_opaque_conductor(back) {
            let bx2 = bx + dir_dx(f);
            let bz2 = bz + dir_dz(f);
            cre = comparator_container_signal_opt_dim(cstore, w, dim, bx2, y, bz2);
        }
    }
    return tick_comparator_core(w, dim, x, y, z, cre);
}

fn tick_observer(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_observer(cur) { return false; }
    let cur_powered = get_prop_bool(cur, "powered");
    let out_dir = dir_opposite(get_facing(cur));
    if !cur_powered {
        let next, ok = set_bool_prop(cur, "powered", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            schedule_redstone_tick_safe(w, dim, x, y, z, 2, TICK_PRIORITY_NORMAL);
            propagate_diode_dim(w, dim, x, y, z, out_dir);
            return true;
        }
    } else {
        let next, ok = set_bool_prop(cur, "powered", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            propagate_diode_dim(w, dim, x, y, z, out_dir);
            return true;
        }
    }
    return false;
}

fn tick_daylight_detector(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_daylight_detector(cur) { return false; }
    let changed = update_daylight_detector(w, dim, x, y, z);
    schedule_daylight_detector_tick(w, dim, x, y, z);
    if changed {
        propagate_scheduled_dim(w, dim, x, y, z);
        return true;
    }
    return false;
}

fn wrst_cleanup_stale_pos(w: world::World&, dim: i32, x: i32, y: i32, z: i32, cur: u16) -> bool {
    if !is_pressure_plate(cur) && g_active_plates.len > 0 {
        set_plate_occupied(dim, x, y, z, false);
    }
    if !is_moving_piston(cur) {
        if tick_moving_piston(w, dim, x, y, z) {
            propagate_scheduled_dim(w, dim, x, y, z);
            return true;
        }
    }
    return false;
}

// Dispatches one due redstone tick; returns 1 if processed, 0 if skipped/unchanged,
// or -1 when the block is a dispenser/dropper requiring container::Store dispatch.
fn tick_scheduled_one(w: world::World&, st: world::ScheduledTick) -> i32 {
    let cur = world::get_block_dim(w, st.dim, st.x, st.y, st.z);
    let stale_changed = wrst_cleanup_stale_pos(w, st.dim, st.x, st.y, st.z, cur);
    if blocks::is_air_like(cur) { return if stale_changed { 1 } else { 0 }; }
    _rstick_name_buf.clear();
    blocks::append_name(cur, _rstick_name_buf);

    if has_sub(_rstick_name_buf, "_button") {
        let next, ok = swap_state_prop(cur, "powered=true", "powered=false");
        if ok {
            world::set_block_dim(w, st.dim, st.x, st.y, st.z, next);
            propagate_scheduled_dim(w, st.dim, st.x, st.y, st.z);
            return 1;
        }
    } else if has_sub(_rstick_name_buf, "pressure_plate") {
        let is_weighted = has_sub(_rstick_name_buf, "weighted_pressure_plate");
        if is_plate_occupied(st.dim, st.x, st.y, st.z) {
            let recheck_delay: i64 = if is_weighted { 10 } else { 20 };
            schedule_redstone_tick_safe(w, st.dim, st.x, st.y, st.z, recheck_delay, TICK_PRIORITY_NORMAL);
            return 0;
        }
        var updated = false;
        if is_weighted {
            let next, ok = set_prop_int(cur, "power", 0);
            if ok {
                world::set_block_dim(w, st.dim, st.x, st.y, st.z, next);
                updated = true;
            }
        } else {
            let next, ok = set_bool_prop(cur, "powered", false);
            if ok {
                world::set_block_dim(w, st.dim, st.x, st.y, st.z, next);
                updated = true;
            }
        }
        if updated {
            propagate_scheduled_dim(w, st.dim, st.x, st.y, st.z);
            if g_released_plates_dim.len < MAX_RELEASED_PLATES {
                g_released_plates_dim.push(ReleasedPlate { dim: st.dim, x: st.x, y: st.y, z: st.z });
            }
            if st.dim == world::DIM_OVERWORLD && g_released_plates.len < MAX_RELEASED_PLATES {
                g_released_plates.push(BlockPos { x: st.x, y: st.y, z: st.z });
            }
            return 1;
        }
    } else if is_redstone_torch(cur) {
        if tick_torch(w, st.dim, st.x, st.y, st.z) { return 1; }
    } else if is_repeater(cur) {
        if tick_repeater(w, st.dim, st.x, st.y, st.z) { return 1; }
    } else if is_comparator(cur) {
        if tick_comparator(w, st.dim, st.x, st.y, st.z) { return 1; }
    } else if is_observer(cur) {
        if tick_observer(w, st.dim, st.x, st.y, st.z) { return 1; }
    } else if is_target_block(cur) {
        if reset_target_block(w, st.dim, st.x, st.y, st.z) {
            propagate_scheduled_dim(w, st.dim, st.x, st.y, st.z);
            return 1;
        }
    } else if is_daylight_detector(cur) {
        if tick_daylight_detector(w, st.dim, st.x, st.y, st.z) { return 1; }
    } else if cur == blocks::REDSTONE_LAMP_LIT {
        if tick_redstone_lamp(w, st.dim, st.x, st.y, st.z) { return 1; }
    } else if is_crafter(cur) {
        if tick_crafter_reset_crafting(w, st.dim, st.x, st.y, st.z) { return 1; }
    } else if is_dispenser_or_dropper(cur) {
        return -1;
    } else if is_moving_piston(cur) {
        if tick_moving_piston(w, st.dim, st.x, st.y, st.z) {
            propagate_scheduled_dim(w, st.dim, st.x, st.y, st.z);
            return 1;
        }
    }
    return if stale_changed { 1 } else { 0 };
}

// Processes due TICK_KIND_REDSTONE events popped by world::tick (buttons, pressure plates,
// torches, repeaters, comparators, observers, daylight detectors, target blocks, lamps, crafters, pistons).
fn tick_scheduled(w: world::World&) -> i32 {
    if w.due_redstone.len == 0 { return 0; }
    _rstick_due_buf.clear();
    world::drain_due_redstone(w, _rstick_due_buf);
    var processed: i32 = 0;
    for i in _rstick_due_buf.len {
        let st = _rstick_due_buf[i];
        let rc = tick_scheduled_one(w, st);
        if rc > 0 { processed++; }
    }
    _rstick_due_buf.clear();
    return processed;
}

// Processes due TICK_KIND_REDSTONE events and dispatches due dispenser/dropper ticks
// against persistent `container::Store` state (ICR-W13-P07-01).
fn tick_scheduled_with_containers(w: world::World&, containers: container::Store&) -> i32 {
    if w.due_redstone.len == 0 { return 0; }
    _rstick_due_buf.clear();
    world::drain_due_redstone(w, _rstick_due_buf);
    var processed: i32 = 0;
    for i in _rstick_due_buf.len {
        let st = _rstick_due_buf[i];
        let cur = world::get_block_dim(w, st.dim, st.x, st.y, st.z);
        if is_comparator(cur) {
            let stale_changed = wrst_cleanup_stale_pos(w, st.dim, st.x, st.y, st.z, cur);
            if tick_comparator_with_containers(w, containers, st.dim, st.x, st.y, st.z) || stale_changed {
                processed++;
            }
            continue;
        }
        let rc = tick_scheduled_one(w, st);
        if rc > 0 {
            processed++;
        } else if rc < 0 {
            let disp_rng: u64 = ((w.rng_state.rand_int(0x7FFFFFFF) as! u64) << 31) ^ (w.rng_state.rand_int(0x7FFFFFFF) as! u64);
            let dres = execute_persistent_dispenser_or_dropper_tick_dim(w, st.dim, containers, st.x, st.y, st.z, disp_rng);
            if dres.fired && g_pending_dispenses.len < MAX_PENDING_DISPENSE {
                g_pending_dispenses.push(PendingDispense {
                    dim:    st.dim,
                    src_x:  st.x,
                    src_y:  st.y,
                    src_z:  st.z,
                    result: dres,
                });
            }
            processed++;
        }
    }
    _rstick_due_buf.clear();
    return processed;
}
