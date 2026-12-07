// Edition-agnostic Minecart vehicle entity store, rail placement, 20 Hz rail physics,
// passenger mount/dismount, and hurt/break mechanics.
//
// Invariants:
// - Rail motion projects velocity onto the active `RailShape` chord, clamps horizontal movement
//   to `[-MINECART_MAX_SPEED, MINECART_MAX_SPEED]`, and halts against solid walls on flat rails.
// - Powered rails accelerate moving carts (or launch stationary carts away from a single solid
//   end block); unpowered powered rails apply braking and snap speeds < 0.03 to zero.
namespace minecart;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.player;
import entity.vehicle.mount;

import entity.vehicle.minecart_rails;

fn rail_exit_vectors(shape: RailShape) -> f64, f64, f64, f64, f64, f64 {
    match shape {
        NorthSouth => { return 0.0, 0.0, -1.0, 0.0, 0.0, 1.0; },
        EastWest => { return -1.0, 0.0, 0.0, 1.0, 0.0, 0.0; },
        AscendingEast => { return -1.0, 0.0, 0.0, 1.0, 1.0, 0.0; },
        AscendingWest => { return -1.0, 1.0, 0.0, 1.0, 0.0, 0.0; },
        AscendingNorth => { return 0.0, 1.0, -1.0, 0.0, 0.0, 1.0; },
        AscendingSouth => { return 0.0, 0.0, -1.0, 0.0, 1.0, 1.0; },
        SouthEast => { return 0.0, 0.0, 1.0, 1.0, 0.0, 0.0; },
        SouthWest => { return 0.0, 0.0, 1.0, -1.0, 0.0, 0.0; },
        NorthWest => { return 0.0, 0.0, -1.0, -1.0, 0.0, 0.0; },
        NorthEast => { return 0.0, 0.0, -1.0, 1.0, 0.0, 0.0; },
        None => { return 0.0, 0.0, -1.0, 0.0, 0.0, 1.0; },
    }
    return 0.0, 0.0, -1.0, 0.0, 0.0, 1.0;
}

const MINECART_MAX_COORD: f64 = 30000000.0;
const MINECART_MAX_VY:    f64 = 3.92;

fn is_finite_f64(v: f64) -> bool {
    return (v - v) == 0.0;
}

fn is_finite_f32(v: f32) -> bool {
    return (v - v) == 0.0;
}

fn clamp_f64(v: f64, lo: f64, hi: f64) -> f64 {
    if v != v {
        return if lo <= 0.0 && hi >= 0.0 { 0.0 } else { lo };
    }
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn floor_to_i32(v: f64) -> i32 {
    if !is_finite_f64(v) { return 0; }
    return floor(clamp_f64(v, -MINECART_MAX_COORD, MINECART_MAX_COORD)) as i32;
}

fn snap_to_curve_chord(m: Minecart&, cx: f64, cz: f64, e0x: f64, e0z: f64, e1x: f64, e1z: f64) {
    let p0x = cx + e0x * 0.5;
    let p0z = cz + e0z * 0.5;
    let cdx = (e1x - e0x) * 0.5;
    let cdz = (e1z - e0z) * 0.5;
    let len2 = cdx * cdx + cdz * cdz;
    if len2 > 0.0001 {
        let t = ((m.x - p0x) * cdx + (m.z - p0z) * cdz) / len2;
        m.x = p0x + t * cdx;
        m.z = p0z + t * cdz;
    }
}

fn tick_minecart_on_rail(m: Minecart&, w: world::World&, bx: i32, by: i32, bz: i32, rail_blk: u16) {
    let shape = rail_shape_from_state(rail_blk);
    let e0x, e0y, e0z, e1x, e1y, e1z = rail_exit_vectors(shape);
    let in_water = blocks::is_waterlogged(rail_blk) || blocks::is_water(rail_blk);
    let slope_accel = if in_water { MINECART_SLOPE_ACCEL_WATER } else { MINECART_SLOPE_ACCEL };
    let max_speed = if in_water { MINECART_MAX_SPEED_WATER } else { MINECART_MAX_SPEED };

    // 1. Slope gravity
    match shape {
        AscendingEast => { m.vx -= slope_accel; },
        AscendingWest => { m.vx += slope_accel; },
        AscendingNorth => { m.vz += slope_accel; },
        AscendingSouth => { m.vz -= slope_accel; },
        _ => {},
    }

    // 2. Project velocity along the rail chord (dx, dz) so curves turn smoothly
    var dx = e1x - e0x;
    var dz = e1z - e0z;
    let chord_len = sqrt(dx * dx + dz * dz);
    if chord_len > 0.0001 {
        if m.vx * dx + m.vz * dz < 0.0 {
            dx = -dx;
            dz = -dz;
        }
        let speed = sqrt(m.vx * m.vx + m.vz * m.vz);
        let clamped_speed = if speed > 2.0 { 2.0 } else { speed };
        m.vx = clamped_speed * dx / chord_len;
        m.vz = clamped_speed * dz / chord_len;
    }

    // 3. Powered rail boost or braking
    if is_powered_rail_state(rail_blk) {
        let speed = sqrt(m.vx * m.vx + m.vz * m.vz);
        if is_powered_rail_powered(rail_blk) {
            if speed > 0.01 {
                m.vx += (m.vx / speed) * MINECART_POWERED_ACCEL;
                m.vz += (m.vz / speed) * MINECART_POWERED_ACCEL;
            } else {
                // Vanilla OldMinecartBehavior launch-pad kick: flat rails only, against redstone conductor blocks.
                match shape {
                    EastWest => {
                        let west_solid = blocks::is_redstone_solid(world::get_block_dim(w, m.dim, bx - 1, by, bz));
                        let east_solid = blocks::is_redstone_solid(world::get_block_dim(w, m.dim, bx + 1, by, bz));
                        if west_solid && !east_solid {
                            m.vx = 0.02;
                        } else if east_solid && !west_solid {
                            m.vx = -0.02;
                        }
                    },
                    NorthSouth => {
                        let north_solid = blocks::is_redstone_solid(world::get_block_dim(w, m.dim, bx, by, bz - 1));
                        let south_solid = blocks::is_redstone_solid(world::get_block_dim(w, m.dim, bx, by, bz + 1));
                        if north_solid && !south_solid {
                            m.vz = 0.02;
                        } else if south_solid && !north_solid {
                            m.vz = -0.02;
                        }
                    },
                    _ => {},
                }
            }
        } else {
            if speed < 0.03 {
                m.vx = 0.0;
                m.vz = 0.0;
            } else {
                m.vx *= MINECART_BRAKE_FACTOR;
                m.vz *= MINECART_BRAKE_FACTOR;
            }
        }
    }

    // 4. Clamp to vanilla max rail speed (8 m/s dry, 4 m/s in water) and advance horizontally
    let move_x = clamp_f64(m.vx, -max_speed, max_speed);
    let move_z = clamp_f64(m.vz, -max_speed, max_speed);
    let next_x = clamp_f64(m.x + move_x, -MINECART_MAX_COORD, MINECART_MAX_COORD);
    let next_z = clamp_f64(m.z + move_z, -MINECART_MAX_COORD, MINECART_MAX_COORD);

    // Stop against solid wall blocks at cart height (check by + 1 when climbing out the high end of an ascending rail)
    let nbx = floor_to_i32(next_x);
    let nbz = floor_to_i32(next_z);
    if nbx != bx || nbz != bz {
        let moving_up_slope = match shape {
            AscendingEast => nbx > bx,
            AscendingWest => nbx < bx,
            AscendingNorth => nbz < bz,
            AscendingSouth => nbz > bz,
            _ => false,
        };
        let check_y = if moving_up_slope { by + 1 } else { by };
        let next_blk = world::get_block_dim(w, m.dim, nbx, check_y, nbz);
        if blocks::is_solid(next_blk) && !is_rail_state(next_blk) {
            m.vx = 0.0;
            m.vz = 0.0;
        } else {
            m.x = next_x;
            m.z = next_z;
        }
    } else {
        m.x = next_x;
        m.z = next_z;
    }

    // 5. Snap to rail centerline and slope height
    let cx = bx + 0.5;
    let cz = bz + 0.5;
    match shape {
        NorthSouth => {
            m.x = cx;
            m.y = by + MINECART_FLAT_Y_OFFSET;
        },
        EastWest => {
            m.z = cz;
            m.y = by + MINECART_FLAT_Y_OFFSET;
        },
        AscendingEast => {
            m.z = cz;
            let t = clamp_f64(m.x - bx, 0.0, 1.0);
            m.y = by + MINECART_FLAT_Y_OFFSET + t;
        },
        AscendingWest => {
            m.z = cz;
            let t = clamp_f64(1.0 - (m.x - bx), 0.0, 1.0);
            m.y = by + MINECART_FLAT_Y_OFFSET + t;
        },
        AscendingNorth => {
            m.x = cx;
            let t = clamp_f64(1.0 - (m.z - bz), 0.0, 1.0);
            m.y = by + MINECART_FLAT_Y_OFFSET + t;
        },
        AscendingSouth => {
            m.x = cx;
            let t = clamp_f64(m.z - bz, 0.0, 1.0);
            m.y = by + MINECART_FLAT_Y_OFFSET + t;
        },
        SouthEast => {
            snap_to_curve_chord(m, cx, cz, e0x, e0z, e1x, e1z);
            m.y = by + MINECART_FLAT_Y_OFFSET;
        },
        SouthWest => {
            snap_to_curve_chord(m, cx, cz, e0x, e0z, e1x, e1z);
            m.y = by + MINECART_FLAT_Y_OFFSET;
        },
        NorthWest => {
            snap_to_curve_chord(m, cx, cz, e0x, e0z, e1x, e1z);
            m.y = by + MINECART_FLAT_Y_OFFSET;
        },
        NorthEast => {
            snap_to_curve_chord(m, cx, cz, e0x, e0z, e1x, e1z);
            m.y = by + MINECART_FLAT_Y_OFFSET;
        },
        _ => {
            m.y = by + MINECART_FLAT_Y_OFFSET;
        },
    }

    // 6. Apply rail drag (less drag when occupied by a player; extra 0.95x in water)
    let drag = if m.rider_entity_id > 0 { MINECART_RAIL_DRAG_RIDER } else { MINECART_RAIL_DRAG_EMPTY };
    m.vx *= drag;
    m.vz *= drag;
    if in_water {
        m.vx *= MINECART_AIR_DRAG;
        m.vz *= MINECART_AIR_DRAG;
    }
    if abs(m.vx) < 0.0005 { m.vx = 0.0; }
    if abs(m.vz) < 0.0005 { m.vz = 0.0; }
    m.vy = 0.0;
    m.on_ground = true;
    m.on_rail = true;

    // 7. Update facing yaw when moving
    if abs(m.vx) > 0.001 || abs(m.vz) > 0.001 {
        let ang = atan2(m.vz, m.vx) * 57.29577951308232;
        m.yaw = (ang - 90.0) as f32;
    }
    let _ = e0y;
    let _ = e1y;
}

fn mcrt_is_passable(blk: u16) -> bool {
    return !blocks::is_solid(blk) || is_rail_state(blk);
}

fn tick_minecart_off_rail(m: Minecart&, w: world::World&) {
    m.on_rail = false;
    let cur_blk = world::get_block_dim(w, m.dim, floor_to_i32(m.x), floor_to_i32(m.y), floor_to_i32(m.z));
    let in_water = blocks::is_water(cur_blk) || blocks::is_waterlogged(cur_blk);
    let grav = if in_water { MINECART_GRAVITY_WATER } else { MINECART_GRAVITY };
    let max_speed = if in_water { MINECART_MAX_SPEED_WATER } else { MINECART_MAX_SPEED };
    m.vx = clamp_f64(m.vx, -max_speed, max_speed);
    m.vz = clamp_f64(m.vz, -max_speed, max_speed);
    m.vy = clamp_f64(m.vy - grav, -MINECART_MAX_VY, MINECART_MAX_VY);
    let next_x = clamp_f64(m.x + m.vx, -MINECART_MAX_COORD, MINECART_MAX_COORD);
    let next_y = m.y + m.vy;
    let next_z = clamp_f64(m.z + m.vz, -MINECART_MAX_COORD, MINECART_MAX_COORD);

    // Resolve horizontal wall collision per-axis so off-rail carts slide along walls and cannot climb them.
    let side_y = floor_to_i32(m.y + 0.1);
    var cur_bx = floor_to_i32(m.x);
    let cur_bz = floor_to_i32(m.z);
    let next_bx = floor_to_i32(next_x);
    let next_bz = floor_to_i32(next_z);
    if next_bx != cur_bx {
        let side_x = world::get_block_dim(w, m.dim, next_bx, side_y, cur_bz);
        if mcrt_is_passable(side_x) {
            m.x = next_x;
            cur_bx = next_bx;
        } else {
            m.vx = 0.0;
        }
    } else {
        m.x = next_x;
    }
    if next_bz != cur_bz {
        let side_z = world::get_block_dim(w, m.dim, cur_bx, side_y, next_bz);
        if mcrt_is_passable(side_z) {
            m.z = next_z;
        } else {
            m.vz = 0.0;
        }
    } else {
        m.z = next_z;
    }

    let rbx = floor_to_i32(m.x);
    let rbz = floor_to_i32(m.z);
    if m.vy > 0.0 {
        let start_cy = floor_to_i32(m.y + 0.7) + 1;
        let end_cy = floor_to_i32(next_y + 0.7);
        var hit_ceil = false;
        var sy = start_cy;
        while sy <= end_cy {
            let above = world::get_block_dim(w, m.dim, rbx, sy, rbz);
            if !mcrt_is_passable(above) {
                let clamp_y = sy - 0.7;
                if clamp_y > m.y {
                    m.y = clamp_y;
                }
                m.vy = 0.0;
                hit_ceil = true;
                break;
            }
            sy++;
        }
        if !hit_ceil {
            m.y = next_y;
            m.vy *= MINECART_AIR_DRAG;
        }
        m.on_ground = false;
        m.vx *= MINECART_AIR_DRAG;
        m.vz *= MINECART_AIR_DRAG;
    } else {
        let cur_by = floor_to_i32(m.y);
        let by = floor_to_i32(next_y);
        var landed = false;
        var sy = cur_by;
        while sy >= by {
            if sy == cur_by && (sy + 1) > m.y + 0.05 {
                sy--;
                continue;
            }
            let blk = world::get_block_dim(w, m.dim, rbx, sy, rbz);
            if blocks::is_solid(blk) && !is_rail_state(blk) {
                m.y = sy + 1;
                m.vy = 0.0;
                m.on_ground = true;
                m.vx *= MINECART_GROUND_DRAG;
                m.vz *= MINECART_GROUND_DRAG;
                landed = true;
                break;
            }
            if is_rail_state(blk) && sy < cur_by {
                m.y = sy + MINECART_FLAT_Y_OFFSET;
                m.vy = 0.0;
                m.on_ground = true;
                m.vx *= MINECART_GROUND_DRAG;
                m.vz *= MINECART_GROUND_DRAG;
                landed = true;
                break;
            }
            sy--;
        }
        if !landed {
            m.y = next_y;
            m.on_ground = false;
            m.vx *= MINECART_AIR_DRAG;
            m.vy *= MINECART_AIR_DRAG;
            m.vz *= MINECART_AIR_DRAG;
        }
    }
    if abs(m.vx) < 0.0005 { m.vx = 0.0; }
    if abs(m.vz) < 0.0005 { m.vz = 0.0; }
}

struct DetectorPos {
    dim: i32 = 0,
    x:   i32 = 0,
    y:   i32 = 0,
    z:   i32 = 0,
}

fn release_detector_rail_if_empty(store: Store&, w: world::World&, dim: i32, rx: i32, ry: i32, rz: i32) {
    for j in store.items.len {
        if store.items[j].alive
            && store.items[j].on_detector_rail
            && store.items[j].detector_dim == dim
            && store.items[j].detector_x == rx
            && store.items[j].detector_y == ry
            && store.items[j].detector_z == rz {
            return;
        }
    }
    let cur = world::get_block_dim(w, dim, rx, ry, rz);
    if is_detector_rail_state(cur) && is_rail_powered(cur) {
        let off_state, ok = set_rail_powered_state(cur, false);
        if ok && off_state != cur {
            world::set_block_dim(w, dim, rx, ry, rz, off_state);
        }
    }
}

fn activate_minecart_on_rail(m: Minecart&, w: world::World&, pmgr: player::Manager&, powered: bool) {
    match m.kind {
        Regular => {
            if powered {
                if m.rider_entity_id > 0 {
                    let rider_id = m.rider_entity_id;
                    m.hurt_time = 10;
                    for &p in pmgr.players {
                        if p.entity_id == rider_id && p.riding_entity_id == m.id {
                            p.riding_entity_id = -1;
                            if p.dim == m.dim {
                                let sx, sy, sz = find_safe_dismount_pos(w, m.dim, m.x, m.y, m.z);
                                p.x = sx;
                                p.y = sy;
                                p.z = sz;
                                p.fall_distance = 0.0;
                            }
                            break;
                        }
                    }
                    m.rider_entity_id = -1;
                    m.rider_dirty = true;
                } else if m.hurt_time == 0 {
                    m.hurt_time = 10;
                }
            }
        },
        Hopper => {
            // Vanilla MinecartHopper.activateMinecart: powered activator rail locks/disables pickup.
            m.hopper_enabled = !powered;
        },
        Tnt => {
            // Vanilla MinecartTNT.activateMinecart: powered activator rail primes 80-tick fuse.
            if powered && !m.tnt_primed {
                m.tnt_primed = true;
                m.tnt_fuse_ticks = MINECART_TNT_FUSE_TICKS;
            }
        },
        _ => {},
    }
}

// Step all active minecarts at 20 Hz.
fn tick_all(store: Store&, w: world::World&, pmgr: player::Manager&) {
    var pending_release: DetectorPos[>..] = [];

    for &m in store.items {
        if !m.alive {
            if m.on_detector_rail {
                pending_release.push(DetectorPos {
                    dim: m.detector_dim,
                    x:   m.detector_x,
                    y:   m.detector_y,
                    z:   m.detector_z,
                });
                m.on_detector_rail = false;
            }
            continue;
        }

        if !is_finite_f64(m.x) || !is_finite_f64(m.y) || !is_finite_f64(m.z) {
            m.alive = false;
            if m.on_detector_rail {
                pending_release.push(DetectorPos {
                    dim: m.detector_dim,
                    x:   m.detector_x,
                    y:   m.detector_y,
                    z:   m.detector_z,
                });
                m.on_detector_rail = false;
            }
            if m.rider_entity_id > 0 {
                for &p in pmgr.players {
                    if p.entity_id == m.rider_entity_id && p.riding_entity_id == m.id {
                        p.riding_entity_id = -1;
                        break;
                    }
                }
                m.rider_entity_id = -1;
                m.rider_dirty = true;
            }
            continue;
        }
        m.x = clamp_f64(m.x, -MINECART_MAX_COORD, MINECART_MAX_COORD);
        m.z = clamp_f64(m.z, -MINECART_MAX_COORD, MINECART_MAX_COORD);
        if !is_finite_f64(m.vx) { m.vx = 0.0; }
        if !is_finite_f64(m.vy) { m.vy = 0.0; }
        if !is_finite_f64(m.vz) { m.vz = 0.0; }
        if !is_finite_f32(m.yaw) { m.yaw = 0.0; }
        if !is_finite_f32(m.hurt_damage) || m.hurt_damage < 0.0 { m.hurt_damage = 0.0; }

        if m.hurt_time > 0 { m.hurt_time--; }
        if m.hurt_damage > 0.0 {
            m.hurt_damage -= 1.0;
            if m.hurt_damage < 0.0 { m.hurt_damage = 0.0; }
        }
        if m.tnt_primed {
            if m.tnt_fuse_ticks > 0 {
                m.tnt_fuse_ticks--;
            }
            if m.tnt_fuse_ticks <= 0 {
                m.tnt_primed = false;
                m.tnt_fuse_ticks = -1;
                m.alive = false;
                if m.on_detector_rail {
                    pending_release.push(DetectorPos {
                        dim: m.detector_dim,
                        x:   m.detector_x,
                        y:   m.detector_y,
                        z:   m.detector_z,
                    });
                    m.on_detector_rail = false;
                }
                continue;
            }
        }

        // Player-to-minecart push when walking into an unoccupied or occupied cart
        for &p in pmgr.players {
            if !p.online || !p.alive || p.gamemode == 3 || p.dim != m.dim { continue; }
            if p.entity_id == m.rider_entity_id { continue; }
            if !is_finite_f64(p.x) || !is_finite_f64(p.y) || !is_finite_f64(p.z) { continue; }
            let pdx = m.x - p.x;
            let pdz = m.z - p.z;
            let pdy = abs(m.y - p.y);
            let dist2 = pdx * pdx + pdz * pdz;
            if pdy < 1.0 && dist2 > 0.0004 && dist2 < 0.72 {
                let dist = sqrt(dist2);
                m.vx += (pdx / dist) * 0.05;
                m.vz += (pdz / dist) * 0.05;
            }
        }

        let old_x = m.x;
        let old_y = m.y;
        let old_z = m.z;
        let old_yaw = m.yaw;

        let bx = floor_to_i32(m.x);
        var by = floor_to_i32(m.y);
        let bz = floor_to_i32(m.z);
        var blk = world::get_block_dim(w, m.dim, bx, by, bz);
        if !is_rail_state(blk) {
            let below = world::get_block_dim(w, m.dim, bx, by - 1, bz);
            if is_rail_state(below) && (m.y - by) <= 0.35 {
                by = by - 1;
                blk = below;
            }
        }

        if is_rail_state(blk) {
            tick_minecart_on_rail(m, w, bx, by, bz, blk);
            if is_activator_rail_state(blk) {
                activate_minecart_on_rail(m, w, pmgr, is_rail_powered(blk));
            }
        } else {
            tick_minecart_off_rail(m, w);
        }

        if m.y < void_y_for_dim(m.dim) {
            m.alive = false;
        }

        // Update detector rail powered state based on post-step rail block occupancy.
        var cur_on_det = false;
        var det_x: i32 = 0;
        var det_y: i32 = 0;
        var det_z: i32 = 0;
        if m.alive {
            let pbx = floor_to_i32(m.x);
            var pby = floor_to_i32(m.y);
            let pbz = floor_to_i32(m.z);
            var pblk = world::get_block_dim(w, m.dim, pbx, pby, pbz);
            if !is_rail_state(pblk) {
                let pbelow = world::get_block_dim(w, m.dim, pbx, pby - 1, pbz);
                if is_rail_state(pbelow) && (m.y - pby) <= 0.35 {
                    pby = pby - 1;
                    pblk = pbelow;
                }
            }
            if is_detector_rail_state(pblk) {
                cur_on_det = true;
                det_x = pbx;
                det_y = pby;
                det_z = pbz;
                if !is_rail_powered(pblk) {
                    let on_state, ok_on = set_rail_powered_state(pblk, true);
                    if ok_on && on_state != pblk {
                        world::set_block_dim(w, m.dim, pbx, pby, pbz, on_state);
                    }
                }
            }
        }
        if m.on_detector_rail && (!cur_on_det || m.detector_dim != m.dim || m.detector_x != det_x || m.detector_y != det_y || m.detector_z != det_z) {
            pending_release.push(DetectorPos {
                dim: m.detector_dim,
                x:   m.detector_x,
                y:   m.detector_y,
                z:   m.detector_z,
            });
        }
        m.on_detector_rail = cur_on_det;
        if cur_on_det {
            m.detector_dim = m.dim;
            m.detector_x = det_x;
            m.detector_y = det_y;
            m.detector_z = det_z;
        }

        m.moved_this_tick = abs(m.x - old_x) > 0.0001
            || abs(m.y - old_y) > 0.0001
            || abs(m.z - old_z) > 0.0001
            || abs(m.yaw - old_yaw) > 0.1;

        // Sync mounted rider position or dismount if rider left, died, or changed dimension
        if m.rider_entity_id > 0 {
            var found_rider = false;
            for &p in pmgr.players {
                if p.entity_id == m.rider_entity_id {
                    if !p.online || !p.alive || p.dim != m.dim || p.riding_entity_id != m.id || !m.alive {
                        if p.riding_entity_id == m.id {
                            p.riding_entity_id = -1;
                        }
                        m.rider_entity_id = -1;
                        m.rider_dirty = true;
                    } else {
                        p.x = m.x;
                        p.y = m.y;
                        p.z = m.z;
                        p.fall_distance = 0.0;
                        found_rider = true;
                    }
                    break;
                }
            }
            if !found_rider && m.rider_entity_id > 0 {
                m.rider_entity_id = -1;
                m.rider_dirty = true;
            }
        }
    }

    for pos in pending_release {
        release_detector_rail_if_empty(store, w, pos.dim, pos.x, pos.y, pos.z);
    }
}

fn compact(store: Store&) {
    var i: i64 = 0;
    while i < store.items.len {
        let m = store.items[i];
        if !m.alive && (!m.spawned_net || m.despawn_notified) {
            let last = store.items.len - 1;
            if i != last {
                store.items[i] = store.items[last];
            }
            store.items.pop();
        } else {
            i++;
        }
    }
}
