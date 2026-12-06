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

fn clamp_f64(v: f64, lo: f64, hi: f64) -> f64 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn tick_minecart_on_rail(m: Minecart&, w: world::World&, bx: i32, by: i32, bz: i32, rail_blk: u16) {
    let shape = rail_shape_from_state(rail_blk);
    let e0x, e0y, e0z, e1x, e1y, e1z = rail_exit_vectors(shape);

    // 1. Slope gravity
    match shape {
        AscendingEast => { m.vx -= MINECART_SLOPE_ACCEL; },
        AscendingWest => { m.vx += MINECART_SLOPE_ACCEL; },
        AscendingNorth => { m.vz += MINECART_SLOPE_ACCEL; },
        AscendingSouth => { m.vz -= MINECART_SLOPE_ACCEL; },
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
                // Vanilla launch-pad kick: if an adjacent solid block sits at one end of the rail, launch away from it.
                let is_ew = match shape {
                    EastWest => true,
                    AscendingEast => true,
                    AscendingWest => true,
                    _ => false,
                };
                if is_ew {
                    let west_solid = blocks::is_solid(world::get_block_dim(w, m.dim, bx - 1, by, bz));
                    let east_solid = blocks::is_solid(world::get_block_dim(w, m.dim, bx + 1, by, bz));
                    if west_solid && !east_solid {
                        m.vx = 0.02;
                    } else if east_solid && !west_solid {
                        m.vx = -0.02;
                    }
                } else {
                    let north_solid = blocks::is_solid(world::get_block_dim(w, m.dim, bx, by, bz - 1));
                    let south_solid = blocks::is_solid(world::get_block_dim(w, m.dim, bx, by, bz + 1));
                    if north_solid && !south_solid {
                        m.vz = 0.02;
                    } else if south_solid && !north_solid {
                        m.vz = -0.02;
                    }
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

    // 4. Clamp to vanilla max rail speed and advance horizontally
    let move_x = clamp_f64(m.vx, -MINECART_MAX_SPEED, MINECART_MAX_SPEED);
    let move_z = clamp_f64(m.vz, -MINECART_MAX_SPEED, MINECART_MAX_SPEED);
    let next_x = m.x + move_x;
    let next_z = m.z + move_z;

    // Stop against solid wall blocks at cart height (check by + 1 when climbing out the high end of an ascending rail)
    let nbx = floor(next_x) as i32;
    let nbz = floor(next_z) as i32;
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
        _ => {
            // Curved rail: keep flat rail height
            m.y = by + MINECART_FLAT_Y_OFFSET;
        },
    }

    // 6. Apply rail drag (less drag when occupied by a player)
    let drag = if m.rider_entity_id > 0 { MINECART_RAIL_DRAG_RIDER } else { MINECART_RAIL_DRAG_EMPTY };
    m.vx *= drag;
    m.vz *= drag;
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

fn tick_minecart_off_rail(m: Minecart&, w: world::World&) {
    m.on_rail = false;
    m.vy -= MINECART_GRAVITY;
    let next_x = m.x + clamp_f64(m.vx, -MINECART_MAX_SPEED, MINECART_MAX_SPEED);
    let next_y = m.y + m.vy;
    let next_z = m.z + clamp_f64(m.vz, -MINECART_MAX_SPEED, MINECART_MAX_SPEED);

    // Resolve horizontal wall collision first so off-rail carts cannot climb vertical walls.
    let cur_bx = floor(m.x) as i32;
    let cur_bz = floor(m.z) as i32;
    let next_bx = floor(next_x) as i32;
    let next_bz = floor(next_z) as i32;
    if next_bx != cur_bx || next_bz != cur_bz {
        let side_blk = world::get_block_dim(w, m.dim, next_bx, floor(m.y + 0.1) as i32, next_bz);
        if !blocks::is_solid(side_blk) || is_rail_state(side_blk) {
            m.x = next_x;
            m.z = next_z;
        } else {
            m.vx = 0.0;
            m.vz = 0.0;
        }
    } else {
        m.x = next_x;
        m.z = next_z;
    }

    let rbx = floor(m.x) as i32;
    let rbz = floor(m.z) as i32;
    let cur_by = floor(m.y) as i32;
    let by = floor(next_y) as i32;
    let below = world::get_block_dim(w, m.dim, rbx, by, rbz);
    if blocks::is_solid(below) && !is_rail_state(below) && m.vy <= 0.0 && (by < cur_by || (by + 1) <= m.y + 0.05) {
        m.y = by + 1;
        m.vy = 0.0;
        m.on_ground = true;
        m.vx *= MINECART_GROUND_DRAG;
        m.vz *= MINECART_GROUND_DRAG;
    } else {
        m.y = next_y;
        m.on_ground = false;
        m.vx *= MINECART_AIR_DRAG;
        m.vy *= MINECART_AIR_DRAG;
        m.vz *= MINECART_AIR_DRAG;
    }
    if abs(m.vx) < 0.0005 { m.vx = 0.0; }
    if abs(m.vz) < 0.0005 { m.vz = 0.0; }
}

// Step all active minecarts at 20 Hz.
fn tick_all(store: Store&, w: world::World&, pmgr: player::Manager&) {
    for &m in store.items {
        if !m.alive { continue; }

        if m.hurt_time > 0 { m.hurt_time--; }
        if m.hurt_damage > 0.0 {
            m.hurt_damage -= 1.0;
            if m.hurt_damage < 0.0 { m.hurt_damage = 0.0; }
        }

        // Player-to-minecart push when walking into an unoccupied or occupied cart
        for &p in pmgr.players {
            if !p.online || !p.alive || p.gamemode == 3 || p.dim != m.dim { continue; }
            if p.entity_id == m.rider_entity_id { continue; }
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

        let bx = floor(m.x) as i32;
        var by = floor(m.y) as i32;
        let bz = floor(m.z) as i32;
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
        } else {
            tick_minecart_off_rail(m, w);
        }

        if m.y < VOID_Y {
            m.alive = false;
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
