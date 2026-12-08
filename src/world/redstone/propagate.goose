// Multi-source redstone wire propagation engine and mechanism updates.
//
// Public invariants:
// - `collect_wire_component` bounds BFS discovery to `256` connected wires (including 1-block step-up/step-down
//   unless blocked by an opaque conductor) and deduplicates coordinates.
namespace redstone;

import std;
import gameplay.blocks;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;
import world.redstone.pistons;
import world.redstone.devices;

const wrsg_MAX_WIRE_COMPONENT: i64 = 256;
const wrsg_MAX_REGION_VOLUME:  i64 = 4096;
const wrsg_MAX_REGION_RUNS:    i32 = 64;

// Module-level reusable scratch buffers for zero-allocation hot-path propagation (VP-PF03).
var _rsprop_seeds_buf:        BlockPos[>..]     = [];
var _rsprop_raw_wires_buf:    WirePos[>..]      = [];
var _rsprop_broken_wires_buf: BlockPos[>..]     = [];
var _rsprop_wires_buf:        WirePos[>..]      = [];
var _rsprop_targets_buf:      BlockPos[>..]     = [];
var _rsprop_st_buf:           u8[>..]           = [];
var _rsprop_changed_buf:      ChangedBlock[>..] = [];
var _rsprop_tnt_hits_buf:     ChangedBlock[>..] = [];
var _rsprop_seen_wires_buf:   WirePos[>..]      = [];
var _rsprop_local_chg_buf:    ChangedBlock[>..] = [];
var _rsprop_reg_changed_buf:  ChangedBlock[>..] = [];
var _rsprop_reg_tnt_buf:      ChangedBlock[>..] = [];

fn push_unique_pos(list: BlockPos[>..]&, x: i32, y: i32, z: i32) {
    for p in list {
        if p.x == x && p.y == y && p.z == z { return; }
    }
    list.push(BlockPos { x: x, y: y, z: z });
}

checkfree fn find_wire_idx(wires: const WirePos[:], x: i32, y: i32, z: i32) -> i64 {
    for i in wires.len {
        if wires[i].x == x && wires[i].y == y && wires[i].z == z { return i; }
    }
    return -1;
}

// Discovers all redstone wires connected to (wx, wy, wz) including step-up and step-down 1 block.
fn collect_wire_component_dim(w: world::World&, dim: i32, seed_x: i32, seed_y: i32, seed_z: i32, wires: WirePos[>..]&) {
    if wires.len >= wrsg_MAX_WIRE_COMPONENT { return; }
    if !in_dim_y_bounds(dim, seed_y) { return; }
    if find_wire_idx(wires, seed_x, seed_y, seed_z) >= 0 { return; }
    if !is_redstone_wire(world::get_block_dim(w, dim, seed_x, seed_y, seed_z)) { return; }

    var head = wires.len;
    let cn0, ce0, cs0, cw0 = compute_wire_connections_dim(w, dim, seed_x, seed_y, seed_z);
    wires.push(WirePos { x: seed_x, y: seed_y, z: seed_z, power: 0, n: cn0, e: ce0, s: cs0, w: cw0 });

    let hdirs: u8[4] = [DIR_NORTH, DIR_EAST, DIR_SOUTH, DIR_WEST];
    while head < wires.len && wires.len < wrsg_MAX_WIRE_COMPONENT {
        let cur = wires[head];
        head++;
        let has_above = in_dim_y_bounds(dim, cur.y + 1);
        let has_below = in_dim_y_bounds(dim, cur.y - 1);
        let above_opaque = has_above && is_opaque_conductor(world::get_block_dim(w, dim, cur.x, cur.y + 1, cur.z));
        for d in hdirs {
            if wires.len >= wrsg_MAX_WIRE_COMPONENT { break; }
            let nx = cur.x + dir_dx(d);
            let nz = cur.z + dir_dz(d);
            let nb = world::get_block_dim(w, dim, nx, cur.y, nz);

            // Same-level wire
            if wires.len < wrsg_MAX_WIRE_COMPONENT && is_redstone_wire(nb) && find_wire_idx(wires, nx, cur.y, nz) < 0 {
                let cn, ce, cs, cw = compute_wire_connections_dim(w, dim, nx, cur.y, nz);
                wires.push(WirePos { x: nx, y: cur.y, z: nz, power: 0, n: cn, e: ce, s: cs, w: cw });
            }
            // Step-up wire (blocked if block above cur is opaque or neighbor lacks a sturdy top face)
            if wires.len < wrsg_MAX_WIRE_COMPONENT && has_above && !above_opaque && has_sturdy_top_face(nb) {
                let nb_up = world::get_block_dim(w, dim, nx, cur.y + 1, nz);
                if is_redstone_wire(nb_up) && find_wire_idx(wires, nx, cur.y + 1, nz) < 0 {
                    let cn, ce, cs, cw = compute_wire_connections_dim(w, dim, nx, cur.y + 1, nz);
                    wires.push(WirePos { x: nx, y: cur.y + 1, z: nz, power: 0, n: cn, e: ce, s: cs, w: cw });
                }
            }
            // Step-down wire (blocked if block at (nx, cur.y, nz) is opaque)
            if wires.len < wrsg_MAX_WIRE_COMPONENT && has_below && !is_opaque_conductor(nb) {
                let nb_dn = world::get_block_dim(w, dim, nx, cur.y - 1, nz);
                if is_redstone_wire(nb_dn) && find_wire_idx(wires, nx, cur.y - 1, nz) < 0 {
                    let cn, ce, cs, cw = compute_wire_connections_dim(w, dim, nx, cur.y - 1, nz);
                    wires.push(WirePos { x: nx, y: cur.y - 1, z: nz, power: 0, n: cn, e: ce, s: cs, w: cw });
                }
            }
        }
    }
}

fn collect_wire_component(w: world::World&, seed_x: i32, seed_y: i32, seed_z: i32, wires: WirePos[>..]&) {
    collect_wire_component_dim(w, world::DIM_OVERWORLD, seed_x, seed_y, seed_z, wires);
}

fn collect_affected_around_dim(w: world::World&, dim: i32, cx: i32, cy: i32, cz: i32, targets: BlockPos[>..]&) {
    push_unique_pos(targets, cx, cy, cz);
    for d in 6 {
        let dir = d as u8;
        let nx = cx + dir_dx(dir);
        let ny = cy + dir_dy(dir);
        let nz = cz + dir_dz(dir);
        push_unique_pos(targets, nx, ny, nz);
        let nb = world::get_block_dim(w, dim, nx, ny, nz);
        // Also check mechanisms touching an adjacent opaque conductor block
        if is_opaque_conductor(nb) {
            for d2 in 6 {
                let dir2 = d2 as u8;
                let nnx = nx + dir_dx(dir2);
                let nny = ny + dir_dy(dir2);
                let nnz = nz + dir_dz(dir2);
                push_unique_pos(targets, nnx, nny, nnz);
            }
        }
    }
}

fn collect_affected_around(w: world::World&, cx: i32, cy: i32, cz: i32, targets: BlockPos[>..]&) {
    collect_affected_around_dim(w, world::DIM_OVERWORLD, cx, cy, cz, targets);
}

// Propagates redstone power (0..15) from (sx, sy, sz), updating wire power & directional
// connections, lamps, doors/trapdoors/fence gates, TNT hits, torches, repeaters, comparators,
// and pistons/sticky pistons.
fn propagate_collect_dim(
    w:        world::World&,
    dim:      i32,
    sx:       i32,
    sy:       i32,
    sz:       i32,
    changed:  ChangedBlock[>..]&,
    tnt_hits: ChangedBlock[>..]&,
) -> i32 {
    _rsprop_seeds_buf.clear();
    _rsprop_seeds_buf.push(BlockPos { x: sx, y: sy, z: sz });
    let _ = notify_observers_dim(w, dim, sx, sy, sz);
    var seed_idx:      i64 = 0;
    var lamps_updated: i32 = 0;

    while seed_idx < _rsprop_seeds_buf.len && seed_idx < 64 {
        let cur_sx = _rsprop_seeds_buf[seed_idx].x;
        let cur_sy = _rsprop_seeds_buf[seed_idx].y;
        let cur_sz = _rsprop_seeds_buf[seed_idx].z;
        seed_idx++;

        // Pre-update a daylight detector at the seed position before Phase 2 wire relaxation
        // so adjacent wires immediately observe its computed power on placement/update.
        let seed_blk = world::get_block_dim(w, dim, cur_sx, cur_sy, cur_sz);
        if is_daylight_detector(seed_blk) {
            if update_daylight_detector(w, dim, cur_sx, cur_sy, cur_sz) {
                let after = world::get_block_dim(w, dim, cur_sx, cur_sy, cur_sz);
                changed.push(ChangedBlock { x: cur_sx, y: cur_sy, z: cur_sz, state: after });
            }
            schedule_daylight_detector_tick(w, dim, cur_sx, cur_sy, cur_sz);
        }

        // Phase 1: Discover all connected wire components touching (cur_sx, cur_sy, cur_sz) or its conducted blocks
        _rsprop_raw_wires_buf.clear();
        collect_wire_component_dim(w, dim, cur_sx, cur_sy, cur_sz, _rsprop_raw_wires_buf);
        for d in 6 {
            let dir = d as u8;
            let nx = cur_sx + dir_dx(dir);
            let ny = cur_sy + dir_dy(dir);
            let nz = cur_sz + dir_dz(dir);
            collect_wire_component_dim(w, dim, nx, ny, nz, _rsprop_raw_wires_buf);
            for d2 in 6 {
                let dir2 = d2 as u8;
                collect_wire_component_dim(w, dim, nx + dir_dx(dir2), ny + dir_dy(dir2), nz + dir_dz(dir2), _rsprop_raw_wires_buf);
            }
        }

        // Phase 1b: Enforce canSurvive() on discovered wires — break unsupported wires to air
        // before computing connections and propagating signal.
        _rsprop_broken_wires_buf.clear();
        _rsprop_wires_buf.clear();
        for wp in _rsprop_raw_wires_buf {
            let cur = world::get_block_dim(w, dim, wp.x, wp.y, wp.z);
            if !can_survive_dim(w, dim, wp.x, wp.y, wp.z, cur) {
                world::set_block_dim(w, dim, wp.x, wp.y, wp.z, blocks::AIR);
                queue_popped_drop_dim(dim, wp.x, wp.y, wp.z, cur);
                changed.push(ChangedBlock { x: wp.x, y: wp.y, z: wp.z, state: blocks::AIR });
                let _ = notify_observers_dim(w, dim, wp.x, wp.y, wp.z);
                push_unique_pos(_rsprop_broken_wires_buf, wp.x, wp.y, wp.z);
            } else {
                _rsprop_wires_buf.push(wp);
            }
        }
        if _rsprop_broken_wires_buf.len > 0 {
            for &wp in _rsprop_wires_buf {
                let cn, ce, cs, cw = compute_wire_connections_dim(w, dim, wp.x, wp.y, wp.z);
                wp.n = cn;
                wp.e = ce;
                wp.s = cs;
                wp.w = cw;
            }
        }

        // Phase 2: Multi-source relaxation across wire component (0..15)
        for &wp in _rsprop_wires_buf {
            wp.power = get_wire_external_power_dim(w, dim, wp.x, wp.y, wp.z);
        }

        let wslice: WirePos[:] = _rsprop_wires_buf;
        let hdirs:  u8[4]      = [DIR_NORTH, DIR_EAST, DIR_SOUTH, DIR_WEST];
        var relaxed = true;
        var iter: i32 = 0;
        while relaxed && iter < 32 {
            relaxed = false;
            iter++;
            for i in wslice.len {
                let p = wslice[i].power;
                if p <= 1 { continue; }
                let next_p: u8 = p - 1;
                let cx = wslice[i].x;
                let cy = wslice[i].y;
                let cz = wslice[i].z;

                for d in hdirs {
                    let nx = cx + dir_dx(d);
                    let nz = cz + dir_dz(d);

                    let idx0 = find_wire_idx(wslice, nx, cy, nz);
                    if idx0 >= 0 && idx0 < wslice.len && wslice[idx0].power < next_p {
                        wslice[idx0].power = next_p;
                        relaxed = true;
                    }
                    if wire_can_propagate_up_dim(w, dim, cx, cy, cz, d) {
                        let idx_u = find_wire_idx(wslice, nx, cy + 1, nz);
                        if idx_u >= 0 && idx_u < wslice.len && wslice[idx_u].power < next_p {
                            wslice[idx_u].power = next_p;
                            relaxed = true;
                        }
                    }
                    if wire_can_propagate_down_dim(w, dim, cx, cy, cz, d) {
                        let idx_d = find_wire_idx(wslice, nx, cy - 1, nz);
                        if idx_d >= 0 && idx_d < wslice.len && wslice[idx_d].power < next_p {
                            wslice[idx_d].power = next_p;
                            relaxed = true;
                        }
                    }
                }
            }
        }

        // Phase 3: Commit updated wire states (connections + power) once per wire
        for wp in _rsprop_wires_buf {
            let cur = world::get_block_dim(w, dim, wp.x, wp.y, wp.z);
            let next, ok = build_wire_state(wp.n, wp.e, wp.s, wp.w, wp.power);
            if ok && next != cur {
                world::set_block_dim(w, dim, wp.x, wp.y, wp.z, next);
                changed.push(ChangedBlock { x: wp.x, y: wp.y, z: wp.z, state: next });
                let _ = notify_observers_dim(w, dim, wp.x, wp.y, wp.z);
            }
        }

        // Phase 4: Gather affected non-wire mechanisms & update them
        _rsprop_targets_buf.clear();
        collect_affected_around_dim(w, dim, cur_sx, cur_sy, cur_sz, _rsprop_targets_buf);
        for wp in _rsprop_wires_buf {
            collect_affected_around_dim(w, dim, wp.x, wp.y, wp.z, _rsprop_targets_buf);
        }
        for bw in _rsprop_broken_wires_buf {
            collect_affected_around_dim(w, dim, bw.x, bw.y, bw.z, _rsprop_targets_buf);
        }

        for tp in _rsprop_targets_buf {
            let tx = tp.x;
            let ty = tp.y;
            let tz = tp.z;
            let blk = world::get_block_dim(w, dim, tx, ty, tz);
            if blocks::is_air_like(blk) || is_redstone_wire(blk) { continue; }

            if is_redstone_lamp(blk) {
                if update_redstone_lamp_dim(w, dim, tx, ty, tz) {
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: world::get_block_dim(w, dim, tx, ty, tz) });
                    lamps_updated++;
                }
            } else if is_tnt(blk) {
                let ignited = get_power_into_component_dim(w, dim, tx, ty, tz, DIR_NONE) > 0;
                if ignited {
                    var already = false;
                    for t in tnt_hits {
                        if t.x == tx && t.y == ty && t.z == tz {
                            already = true;
                            break;
                        }
                    }
                    if !already {
                        tnt_hits.push(ChangedBlock { x: tx, y: ty, z: tz, state: blk });
                    }
                }
            } else if is_door(blk) {
                let powered = get_power_into_component_dim(w, dim, tx, ty, tz, DIR_NONE) > 0;
                _rsprop_st_buf.clear();
                blocks::append_canonical_state(blk, _rsprop_st_buf);
                let other_y = if has_sub(_rsprop_st_buf, "half=lower") { ty + 1 } else { ty - 1 };
                let other = world::get_block_dim(w, dim, tx, other_y, tz);
                let other_powered = is_door(other) && get_power_into_component_dim(w, dim, tx, other_y, tz, DIR_NONE) > 0;
                let want_powered = powered || other_powered;
                let cur_powered = get_prop_bool(blk, "powered");
                let other_cur_powered = is_door(other) && get_prop_bool(other, "powered");
                // Edge-triggered on `powered`: only override `open` when redstone signal changes,
                // preserving manual hand-toggled open/closed state on wooden and copper doors.
                if want_powered != cur_powered || (is_door(other) && want_powered != other_cur_powered) {
                    var cur_b = blk;
                    let p1, ok1 = set_bool_prop(cur_b, "powered", want_powered);
                    if ok1 { cur_b = p1; }
                    let p2, ok2 = set_bool_prop(cur_b, "open", want_powered);
                    if ok2 { cur_b = p2; }
                    if cur_b != blk {
                        world::set_block_dim(w, dim, tx, ty, tz, cur_b);
                        changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: cur_b });
                    }
                    if is_door(other) {
                        var cur_o = other;
                        let o1, ook1 = set_bool_prop(cur_o, "powered", want_powered);
                        if ook1 { cur_o = o1; }
                        let o2, ook2 = set_bool_prop(cur_o, "open", want_powered);
                        if ook2 { cur_o = o2; }
                        if cur_o != other {
                            world::set_block_dim(w, dim, tx, other_y, tz, cur_o);
                            changed.push(ChangedBlock { x: tx, y: other_y, z: tz, state: cur_o });
                        }
                    }
                }
            } else if is_trapdoor(blk) || is_fence_gate(blk) {
                let want_powered = get_power_into_component_dim(w, dim, tx, ty, tz, DIR_NONE) > 0;
                let cur_powered = get_prop_bool(blk, "powered");
                if want_powered != cur_powered {
                    var cur_b = blk;
                    let p1, ok1 = set_bool_prop(cur_b, "powered", want_powered);
                    if ok1 { cur_b = p1; }
                    let p2, ok2 = set_bool_prop(cur_b, "open", want_powered);
                    if ok2 { cur_b = p2; }
                    if cur_b != blk {
                        world::set_block_dim(w, dim, tx, ty, tz, cur_b);
                        changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: cur_b });
                    }
                }
            } else if is_bell(blk) {
                let want_powered = get_power_into_component_dim(w, dim, tx, ty, tz, DIR_NONE) > 0;
                let cur_powered = get_prop_bool(blk, "powered");
                if want_powered != cur_powered {
                    let next, ok = set_bool_prop(blk, "powered", want_powered);
                    if ok && next != blk {
                        world::set_block_dim(w, dim, tx, ty, tz, next);
                        changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: next });
                    }
                }
            } else if is_redstone_torch(blk) {
                schedule_torch_check_dim(w, dim, tx, ty, tz);
            } else if is_repeater(blk) {
                if update_repeater_state_dim(w, dim, tx, ty, tz, changed) {
                    push_unique_pos(_rsprop_seeds_buf, tx, ty, tz);
                }
            } else if is_comparator(blk) {
                if !can_survive_dim(w, dim, tx, ty, tz, blk) {
                    world::set_block_dim(w, dim, tx, ty, tz, blocks::AIR);
                    queue_popped_drop_dim(dim, tx, ty, tz, blk);
                    set_comparator_output(dim, tx, ty, tz, 0);
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: blocks::AIR });
                    push_unique_pos(_rsprop_seeds_buf, tx, ty, tz);
                } else {
                    schedule_comparator_check_dim(w, dim, tx, ty, tz);
                }
            } else if is_daylight_detector(blk) {
                if update_daylight_detector(w, dim, tx, ty, tz) {
                    let after = world::get_block_dim(w, dim, tx, ty, tz);
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: after });
                    push_unique_pos(_rsprop_seeds_buf, tx, ty, tz);
                }
                schedule_daylight_detector_tick(w, dim, tx, ty, tz);
            } else if is_dispenser_or_dropper(blk) {
                let _ = update_dispenser_or_dropper_dim(w, dim, tx, ty, tz);
                let after = world::get_block_dim(w, dim, tx, ty, tz);
                if after != blk {
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: after });
                }
            } else if is_copper_bulb(blk) {
                if update_copper_bulb_dim(w, dim, tx, ty, tz) {
                    let after = world::get_block_dim(w, dim, tx, ty, tz);
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: after });
                    push_unique_pos(_rsprop_seeds_buf, tx, ty, tz);
                }
            } else if is_note_block(blk) {
                let _ = update_note_block_redstone_dim(w, dim, tx, ty, tz);
                let after = world::get_block_dim(w, dim, tx, ty, tz);
                if after != blk {
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: after });
                }
            } else if is_hopper(blk) {
                if update_hopper_blockstate_lock_dim(w, dim, tx, ty, tz) {
                    let after = world::get_block_dim(w, dim, tx, ty, tz);
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: after });
                }
            } else if is_crafter(blk) {
                if update_crafter_redstone_dim(w, dim, tx, ty, tz) {
                    let after = world::get_block_dim(w, dim, tx, ty, tz);
                    changed.push(ChangedBlock { x: tx, y: ty, z: tz, state: after });
                }
            } else if is_any_piston(blk) {
                update_piston_dim(w, dim, tx, ty, tz, changed);
            }
        }
    }

    return lamps_updated;
}

fn propagate_collect(
    w:        world::World&,
    sx:       i32,
    sy:       i32,
    sz:       i32,
    changed:  ChangedBlock[>..]&,
    tnt_hits: ChangedBlock[>..]&,
) -> i32 {
    return propagate_collect_dim(w, world::DIM_OVERWORLD, sx, sy, sz, changed, tnt_hits);
}

fn propagate_from_dim(w: world::World&, dim: i32, sx: i32, sy: i32, sz: i32) -> i32 {
    _rsprop_changed_buf.clear();
    _rsprop_tnt_hits_buf.clear();
    return propagate_collect_dim(w, dim, sx, sy, sz, _rsprop_changed_buf, _rsprop_tnt_hits_buf);
}

fn propagate_from(w: world::World&, sx: i32, sy: i32, sz: i32) -> i32 {
    return propagate_from_dim(w, world::DIM_OVERWORLD, sx, sy, sz);
}

fn push_changed_dedup(changed: ChangedBlock[>..]&, x: i32, y: i32, z: i32, state: u16) {
    for i in changed.len {
        if changed[i].x == x && changed[i].y == y && changed[i].z == z {
            changed[i].state = state;
            return;
        }
    }
    changed.push(ChangedBlock { x: x, y: y, z: z, state: state });
}

fn has_adjacent_redstone_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    for d in 6 {
        let dir = d as u8;
        let nb = world::get_block_dim(w, dim, x + dir_dx(dir), y + dir_dy(dir), z + dir_dz(dir));
        if is_redstone_block(nb) { return true; }
    }
    return false;
}

fn has_adjacent_redstone(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return has_adjacent_redstone_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Propagates redstone wire shapes, signal levels, and mechanism states across all blocks in
// an axis-aligned region [x1..x2, y1..y2, z1..z2] (e.g. after `/fill`), ensuring even
// disconnected wire segments compute cardinal connections and emit deduplicated updates.
fn propagate_region_collect_dim(
    w:        world::World&,
    dim:      i32,
    x1:       i32,
    y1:       i32,
    z1:       i32,
    x2:       i32,
    y2:       i32,
    z2:       i32,
    changed:  ChangedBlock[>..]&,
    tnt_hits: ChangedBlock[>..]&,
) -> i32 {
    let min_x = if x1 <= x2 { x1 } else { x2 };
    let max_x = if x1 <= x2 { x2 } else { x1 };
    let min_y = if y1 <= y2 { y1 } else { y2 };
    let max_y = if y1 <= y2 { y2 } else { y1 };
    let min_z = if z1 <= z2 { z1 } else { z2 };
    let max_z = if z1 <= z2 { z2 } else { z1 };

    let dx = (max_x as i64) - min_x + 1;
    let dy = (max_y as i64) - min_y + 1;
    let dz = (max_z as i64) - min_z + 1;
    if dx <= 0 || dy <= 0 || dz <= 0 { return 0; }
    if dx > wrsg_MAX_REGION_VOLUME || dy > wrsg_MAX_REGION_VOLUME || dz > wrsg_MAX_REGION_VOLUME { return 0; }
    if dx * dy > wrsg_MAX_REGION_VOLUME || dx * dy * dz > wrsg_MAX_REGION_VOLUME { return 0; }

    _rsprop_seen_wires_buf.clear();
    _rsprop_local_chg_buf.clear();
    var total_lamps: i32 = 0;
    var runs:        i32 = 0;

    var xi: i64 = 0;
    while xi < dx && runs < wrsg_MAX_REGION_RUNS {
        let x = (min_x + xi) as i32;
        var yi: i64 = 0;
        while yi < dy && runs < wrsg_MAX_REGION_RUNS {
            let y = (min_y + yi) as i32;
            var zi: i64 = 0;
            while zi < dz && runs < wrsg_MAX_REGION_RUNS {
                let z = (min_z + zi) as i32;
                let blk = world::get_block_dim(w, dim, x, y, z);
                var should_run = false;
                if is_redstone_wire(blk) {
                    if find_wire_idx(_rsprop_seen_wires_buf, x, y, z) < 0 {
                        collect_wire_component_dim(w, dim, x, y, z, _rsprop_seen_wires_buf);
                        should_run = true;
                    }
                } else if is_redstone_block(blk) || has_adjacent_redstone_dim(w, dim, x, y, z) {
                    should_run = true;
                }
                if should_run {
                    _rsprop_local_chg_buf.clear();
                    total_lamps += propagate_collect_dim(w, dim, x, y, z, _rsprop_local_chg_buf, tnt_hits);
                    for ch in _rsprop_local_chg_buf {
                        push_changed_dedup(changed, ch.x, ch.y, ch.z, ch.state);
                    }
                    runs++;
                }
                zi++;
            }
            yi++;
        }
        xi++;
    }
    return total_lamps;
}

fn propagate_region_collect(
    w:        world::World&,
    x1:       i32,
    y1:       i32,
    z1:       i32,
    x2:       i32,
    y2:       i32,
    z2:       i32,
    changed:  ChangedBlock[>..]&,
    tnt_hits: ChangedBlock[>..]&,
) -> i32 {
    return propagate_region_collect_dim(w, world::DIM_OVERWORLD, x1, y1, z1, x2, y2, z2, changed, tnt_hits);
}

fn propagate_region_dim(w: world::World&, dim: i32, x1: i32, y1: i32, z1: i32, x2: i32, y2: i32, z2: i32) -> i32 {
    _rsprop_reg_changed_buf.clear();
    _rsprop_reg_tnt_buf.clear();
    return propagate_region_collect_dim(w, dim, x1, y1, z1, x2, y2, z2, _rsprop_reg_changed_buf, _rsprop_reg_tnt_buf);
}

fn propagate_region(w: world::World&, x1: i32, y1: i32, z1: i32, x2: i32, y2: i32, z2: i32) -> i32 {
    return propagate_region_dim(w, world::DIM_OVERWORLD, x1, y1, z1, x2, y2, z2);
}
