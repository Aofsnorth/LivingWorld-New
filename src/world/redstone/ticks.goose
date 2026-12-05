// Scheduled redstone tick handlers for torches, repeaters, comparators, observers, buttons, and plates.
//
// Public invariants:
// - `g_active_plates` caps at 256 entries (recycling unoccupied slots or slot 0 when full); `drain_released_plates`
//   appends pending releases to `out` and clears the internal queue.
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
import world.redstone.devices;
import world.redstone.propagate;

struct ActivePlate {
    dim:      i32,
    x:        i32,
    y:        i32,
    z:        i32,
    occupied: bool,
}

var g_active_plates:   ActivePlate[>..] = [];
var g_released_plates: BlockPos[>..]    = [];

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
    if g_active_plates.len < 256 {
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

fn tick_torch(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_redstone_torch(cur) { return false; }
    let cur_lit = get_prop_bool(cur, "lit");
    let want_unlit = torch_should_be_unlit(w, x, y, z, cur);

    if cur_lit && want_unlit {
        let next, ok = set_bool_prop(cur, "lit", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let burned = record_torch_toggle(dim, x, y, z, w.age);
            if burned {
                world::schedule_tick(w, dim, x, y, z, TORCH_BURNOUT_COOLDOWN, world::TICK_KIND_REDSTONE, 0);
            }
            if dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, x, y, z);
            }
            return true;
        }
    } else if !cur_lit && !want_unlit {
        let rem = torch_burnout_remaining_dim(w, dim, x, y, z);
        if rem > 0 {
            world::schedule_tick(w, dim, x, y, z, rem, world::TICK_KIND_REDSTONE, 0);
            return false;
        }
        let next, ok = set_bool_prop(cur, "lit", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, x, y, z);
            }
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
        if dim == world::DIM_OVERWORLD {
            let out_dir = dir_opposite(get_facing(cur));
            let _ = propagate_from(w, x, y, z);
            let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
        }
        return true;
    }
    if repeater_is_locked(w, x, y, z, cur) { return false; }

    let cur_powered = get_prop_bool(cur, "powered");
    let f = get_facing(cur);
    let want_powered = diode_back_input_power(w, x, y, z, f) > 0;
    let delay_setting = get_prop_int(cur, "delay", 1);
    let delay_clamped = if delay_setting < 1 { 1 } else if delay_setting > 4 { 4 } else { delay_setting };
    let delay_ticks: i64 = (delay_clamped as i64) * 2;

    if cur_powered && !want_powered {
        let next, ok = set_bool_prop(cur, "powered", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if dim == world::DIM_OVERWORLD {
                let out_dir = dir_opposite(f);
                let _ = propagate_from(w, x, y, z);
                let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
            }
            return true;
        }
    } else if !cur_powered {
        // Vanilla repeater pulses ON even if a short input pulse already ended, then schedules OFF
        let next, ok = set_bool_prop(cur, "powered", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if !want_powered {
                world::schedule_tick(w, dim, x, y, z, delay_ticks, world::TICK_KIND_REDSTONE, diode_tick_priority(w, x, y, z, next));
            }
            if dim == world::DIM_OVERWORLD {
                let out_dir = dir_opposite(f);
                let _ = propagate_from(w, x, y, z);
                let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
            }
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
        set_comparator_output(dim, x, y, z, 0);
        if dim == world::DIM_OVERWORLD {
            let out_dir = dir_opposite(get_facing(cur));
            let _ = propagate_from(w, x, y, z);
            let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
        }
        return true;
    }
    let want_out = compute_comparator_output(w, x, y, z, cur, container_rear);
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
    if dim == world::DIM_OVERWORLD {
        let out_dir = dir_opposite(get_facing(cur));
        let _ = propagate_from(w, x, y, z);
        let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
    }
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
    var cre: i32 = -1;
    if dim == world::DIM_OVERWORLD {
        let f = get_facing(cur);
        let bx = x + dir_dx(f);
        let bz = z + dir_dz(f);
        var csig = comparator_container_signal(cstore, w, bx, y, bz);
        let back = world::get_block(w, bx, y, bz);
        if csig == 0 && is_opaque_conductor(back) {
            let bx2 = bx + dir_dx(f);
            let bz2 = bz + dir_dz(f);
            csig = comparator_container_signal(cstore, w, bx2, y, bz2);
        }
        cre = csig;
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
            world::schedule_tick(w, dim, x, y, z, 2, world::TICK_KIND_REDSTONE, 0);
            if dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, x, y, z);
                let _ = propagate_from(w, x + dir_dx(out_dir), y + dir_dy(out_dir), z + dir_dz(out_dir));
            } else {
                let _ = notify_observers_dim(w, dim, x, y, z);
            }
            return true;
        }
    } else {
        let next, ok = set_bool_prop(cur, "powered", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, x, y, z);
                let _ = propagate_from(w, x + dir_dx(out_dir), y + dir_dy(out_dir), z + dir_dz(out_dir));
            } else {
                let _ = notify_observers_dim(w, dim, x, y, z);
            }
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
        let _ = notify_observers_dim(w, dim, x, y, z);
        if dim == world::DIM_OVERWORLD {
            let _ = propagate_from(w, x, y, z);
        }
        return true;
    }
    return false;
}

// Dispatches one due redstone tick; returns 1 if processed, 0 if skipped/unchanged,
// or -1 when the block is a dispenser/dropper requiring container::Store dispatch.
fn tick_scheduled_one(w: world::World&, st: world::ScheduledTick) -> i32 {
    let cur = world::get_block_dim(w, st.dim, st.x, st.y, st.z);
    if blocks::is_air_like(cur) { return 0; }
    var name: u8[>..] = [];
    blocks::append_name(cur, name);

    if has_sub(name, "_button") {
        let next, ok = swap_state_prop(cur, "powered=true", "powered=false");
        if ok {
            world::set_block_dim(w, st.dim, st.x, st.y, st.z, next);
            if st.dim == world::DIM_OVERWORLD {
                let _ = notify_observers(w, st.x, st.y, st.z);
                let _ = propagate_from(w, st.x, st.y, st.z);
            }
            return 1;
        }
    } else if has_sub(name, "pressure_plate") {
        let is_weighted = has_sub(name, "weighted_pressure_plate");
        if is_plate_occupied(st.dim, st.x, st.y, st.z) {
            let recheck_delay: i64 = if is_weighted { 10 } else { 20 };
            world::schedule_tick(w, st.dim, st.x, st.y, st.z, recheck_delay, world::TICK_KIND_REDSTONE, 0);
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
            if st.dim == world::DIM_OVERWORLD {
                let _ = notify_observers(w, st.x, st.y, st.z);
                let _ = propagate_from(w, st.x, st.y, st.z);
                if g_released_plates.len < 64 {
                    g_released_plates.push(BlockPos { x: st.x, y: st.y, z: st.z });
                }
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
            let _ = notify_observers_dim(w, st.dim, st.x, st.y, st.z);
            if st.dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, st.x, st.y, st.z);
            }
            return 1;
        }
    } else if is_daylight_detector(cur) {
        if tick_daylight_detector(w, st.dim, st.x, st.y, st.z) { return 1; }
    } else if cur == blocks::REDSTONE_LAMP_LIT {
        if tick_redstone_lamp(w, st.dim, st.x, st.y, st.z) { return 1; }
    } else if is_dispenser_or_dropper(cur) {
        return -1;
    } else if is_moving_piston(cur) {
        if tick_moving_piston(w, st.dim, st.x, st.y, st.z) {
            if st.dim == world::DIM_OVERWORLD {
                let _ = propagate_from(w, st.x, st.y, st.z);
            }
            return 1;
        }
    }
    return 0;
}

// Processes due TICK_KIND_REDSTONE events popped by world::tick (buttons, pressure plates,
// torches, repeaters, comparators, observers, daylight detectors, target blocks).
fn tick_scheduled(w: world::World&) -> i32 {
    if w.due_redstone.len == 0 { return 0; }
    var due: world::ScheduledTick[>..] = [];
    world::drain_due_redstone(w, due);
    var processed: i32 = 0;
    for st in due {
        let rc = tick_scheduled_one(w, st);
        if rc != 0 { processed++; }
    }
    return processed;
}

// Processes due TICK_KIND_REDSTONE events and dispatches due dispenser/dropper ticks
// against persistent `container::Store` state (ICR-W13-P07-01).
fn tick_scheduled_with_containers(w: world::World&, containers: container::Store&) -> i32 {
    if w.due_redstone.len == 0 { return 0; }
    var due: world::ScheduledTick[>..] = [];
    world::drain_due_redstone(w, due);
    var processed: i32 = 0;
    for st in due {
        let cur = world::get_block_dim(w, st.dim, st.x, st.y, st.z);
        if is_comparator(cur) {
            if tick_comparator_with_containers(w, containers, st.dim, st.x, st.y, st.z) {
                processed++;
            }
            continue;
        }
        let rc = tick_scheduled_one(w, st);
        if rc > 0 {
            processed++;
        } else if rc < 0 {
            if st.dim == world::DIM_OVERWORLD {
                var disp_rng: u64 = ((w.rng_state.rand_int(0x7FFFFFFF) as! u64) << 31) ^ (w.rng_state.rand_int(0x7FFFFFFF) as! u64);
                let _ = execute_persistent_dispenser_or_dropper_tick(w, containers, st.x, st.y, st.z, disp_rng);
            }
            processed++;
        }
    }
    return processed;
}
