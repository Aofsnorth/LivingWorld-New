// Dropped item & XP orb physics, merging, magnet attraction, and pickup.
namespace drops;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import entity.drops.store;
import world.world;

var g_blk_name_scratch: u8[>..] = [];

fn is_cactus_block(blk: u16) -> bool {
    return blk >= blocks::CACTUS && blk < blocks::CACTUS + 16;
}

fn is_drop_touching_cactus_dim(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    let min_x = floor(x - 0.16) as i32;
    let max_x = floor(x + 0.16) as i32;
    let min_y = floor(y - 0.05) as i32;
    let max_y = floor(y + 0.25) as i32;
    let min_z = floor(z - 0.16) as i32;
    let max_z = floor(z + 0.16) as i32;
    var bx = min_x;
    while bx <= max_x {
        var by = min_y;
        while by <= max_y {
            var bz = min_z;
            while bz <= max_z {
                if is_cactus_block(world::get_block_dim(w, dim, bx, by, bz)) {
                    return true;
                }
                bz++;
            }
            by++;
        }
        bx++;
    }
    return false;
}

fn is_drop_touching_cactus(w: world::World&, x: f64, y: f64, z: f64) -> bool {
    return is_drop_touching_cactus_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_fire_or_lava_block(blk: u16) -> bool {
    if blocks::is_lava(blk) { return true; }
    if blocks::is_air_like(blk) || blocks::is_solid(blk) { return false; }
    g_blk_name_scratch.clear();
    blocks::append_name(blk, g_blk_name_scratch);
    return g_blk_name_scratch == "minecraft:fire" || g_blk_name_scratch == "minecraft:soul_fire";
}

// Apply fire or lava hazard to a drop entity by ID.
// Non-fire-resistant items are destroyed; netherite & ancient debris survive.
// Returns true if the drop was destroyed.
fn apply_fire_damage(s: Store&, id: i64) -> bool {
    let idx = find_drop(s, id);
    if idx < 0 { return false; }
    if item::is_fire_resistant(s.items[idx].stack.item_id) {
        return false;
    }
    s.items[idx].alive = false;
    s.items[idx].despawn_notified = false;
    return true;
}

fn merge_nearby_drops(s: Store&) {
    let n = s.items.len;
    if n < 2 { return; }
    for i in n {
        if !s.items[i].alive { continue; }
        let iid = s.items[i].stack.item_id;
        let dur = s.items[i].stack.durability;
        let pid = s.items[i].stack.potion_id;
        let max_st = item::props(iid).max_stack as i32;
        if s.items[i].stack.count >= max_st { continue; }
        var j = i + 1;
        while j < n {
            if s.items[j].alive && s.items[j].dim == s.items[i].dim && s.items[j].stack.item_id == iid && s.items[j].stack.durability == dur && s.items[j].stack.potion_id == pid {
                let dx = s.items[i].x - s.items[j].x;
                let dy = s.items[i].y - s.items[j].y;
                let dz = s.items[i].z - s.items[j].z;
                if dx * dx + dy * dy + dz * dz <= MERGE_RADIUS_SQ {
                    let space = max_st - s.items[i].stack.count;
                    if space > 0 {
                        let avail = s.items[j].stack.count as i32;
                        let moved = if avail < space { avail } else { space };
                        s.items[i].stack.count = (s.items[i].stack.count + moved) as u8;
                        if s.items[j].age_ticks < s.items[i].age_ticks {
                            s.items[i].age_ticks = s.items[j].age_ticks;
                        }
                        if s.items[j].pickup_delay > s.items[i].pickup_delay {
                            s.items[i].pickup_delay = s.items[j].pickup_delay;
                        }
                        if moved >= avail {
                            s.items[j].alive = false;
                            s.items[j].despawn_notified = false;
                        } else {
                            s.items[j].stack.count = (avail - moved) as u8;
                        }
                        if s.items[i].stack.count >= max_st { break; }
                    }
                }
            }
            j++;
        }
    }
}

// Integrate one tick of vanilla drop and XP orb physics using caller-provided
// solid_at(bx: i32, by: i32, bz: i32) -> bool collision predicate.
fn tick_physics<SolidAt>(s: Store&) {
    s.tick_counter++;

    for &d in s.items {
        if !d.alive { continue; }
        d.age_ticks++;
        if d.pickup_delay > 0 { d.pickup_delay--; }
        if d.age_ticks >= DESPAWN_TICKS || d.y < VOID_Y {
            d.alive = false;
            continue;
        }
        if d.on_ground && d.vx == 0.0 && d.vy == 0.0 && d.vz == 0.0
            && SolidAt(floor(d.x) as i32, floor(d.y - 0.05) as i32, floor(d.z) as i32) {
            continue;
        }

        d.vy -= DROP_GRAVITY;

        // Integrate Y and resolve floor/ceiling collision.
        let next_y = d.y + d.vy;
        let bx = floor(d.x) as i32;
        let bz = floor(d.z) as i32;
        if d.vy < 0.0 && SolidAt(bx, floor(next_y) as i32, bz) {
            d.y = floor(next_y) + 1.0;
            d.vy = 0.0;
            d.on_ground = true;
        } else if d.vy > 0.0 {
            let cy_feet = floor(next_y) as i32;
            let cy_head = floor(next_y + DROP_HEIGHT) as i32;
            if SolidAt(bx, cy_feet, bz) {
                let stop_y = floor(next_y) - DROP_HEIGHT;
                if stop_y > d.y { d.y = stop_y; }
                d.vy = 0.0;
            } else if cy_head != cy_feet && SolidAt(bx, cy_head, bz) {
                let stop_y = floor(next_y + DROP_HEIGHT) - DROP_HEIGHT;
                if stop_y > d.y { d.y = stop_y; }
                d.vy = 0.0;
            } else {
                d.y = next_y;
            }
            d.on_ground = false;
        } else {
            d.y = next_y;
            d.on_ground = false;
        }

        // Integrate X/Z, blocking motion into solid walls.
        let next_x = d.x + d.vx;
        if !SolidAt(floor(next_x) as i32, floor(d.y) as i32, floor(d.z) as i32) {
            d.x = next_x;
        } else {
            d.vx = 0.0;
        }
        let next_z = d.z + d.vz;
        if !SolidAt(floor(d.x) as i32, floor(d.y) as i32, floor(next_z) as i32) {
            d.z = next_z;
        } else {
            d.vz = 0.0;
        }

        d.vx *= AIR_DRAG;
        d.vy *= AIR_DRAG;
        d.vz *= AIR_DRAG;
        if d.on_ground {
            d.vx *= GROUND_FRICTION;
            d.vz *= GROUND_FRICTION;
        }
        if d.on_ground && abs(d.vx) < SETTLE_EPS && abs(d.vy) < SETTLE_EPS && abs(d.vz) < SETTLE_EPS {
            d.vx = 0.0;
            d.vy = 0.0;
            d.vz = 0.0;
        }
        if d.y < VOID_Y { d.alive = false; }
    }

    merge_nearby_drops(s);

    for &o in s.orbs {
        if !o.alive { continue; }
        o.age_ticks++;
        if o.pickup_delay > 0 { o.pickup_delay--; }
        if o.age_ticks >= DESPAWN_TICKS || o.y < VOID_Y {
            o.alive = false;
            continue;
        }
        if o.on_ground && o.vx == 0.0 && o.vy == 0.0 && o.vz == 0.0
            && SolidAt(floor(o.x) as i32, floor(o.y - 0.05) as i32, floor(o.z) as i32) {
            continue;
        }

        o.vy -= ORB_GRAVITY;

        let next_y = o.y + o.vy;
        let bx = floor(o.x) as i32;
        let bz = floor(o.z) as i32;
        if o.vy < 0.0 && SolidAt(bx, floor(next_y) as i32, bz) {
            o.y = floor(next_y) + 1.0;
            o.vy = 0.0;
            o.on_ground = true;
        } else if o.vy > 0.0 {
            let cy_feet = floor(next_y) as i32;
            let cy_head = floor(next_y + ORB_HEIGHT) as i32;
            if SolidAt(bx, cy_feet, bz) {
                let stop_y = floor(next_y) - ORB_HEIGHT;
                if stop_y > o.y { o.y = stop_y; }
                o.vy = 0.0;
            } else if cy_head != cy_feet && SolidAt(bx, cy_head, bz) {
                let stop_y = floor(next_y + ORB_HEIGHT) - ORB_HEIGHT;
                if stop_y > o.y { o.y = stop_y; }
                o.vy = 0.0;
            } else {
                o.y = next_y;
            }
            o.on_ground = false;
        } else {
            o.y = next_y;
            o.on_ground = false;
        }

        let next_x = o.x + o.vx;
        if !SolidAt(floor(next_x) as i32, floor(o.y) as i32, floor(o.z) as i32) {
            o.x = next_x;
        } else {
            o.vx = 0.0;
        }
        let next_z = o.z + o.vz;
        if !SolidAt(floor(o.x) as i32, floor(o.y) as i32, floor(next_z) as i32) {
            o.z = next_z;
        } else {
            o.vz = 0.0;
        }

        o.vx *= AIR_DRAG;
        o.vy *= AIR_DRAG;
        o.vz *= AIR_DRAG;
        if o.on_ground {
            o.vx *= GROUND_FRICTION;
            o.vz *= GROUND_FRICTION;
        }
        if o.on_ground && abs(o.vx) < SETTLE_EPS && abs(o.vy) < SETTLE_EPS && abs(o.vz) < SETTLE_EPS {
            o.vx = 0.0;
            o.vy = 0.0;
            o.vz = 0.0;
        }
        if o.y < VOID_Y { o.alive = false; }
    }

    compact_dead(s);
}

fn no_solid(bx: i32, by: i32, bz: i32) -> bool {
    let _ = bx + by + bz;
    return false;
}

fn is_world_solid(w: world::World&, dim: i32, bx: i32, by: i32, bz: i32) -> bool {
    let blk = world::get_block_dim(w, dim, bx, by, bz);
    return !blocks::is_air_like(blk) && blocks::is_solid(blk);
}

fn resolve_y_world(w: world::World&, dim: i32, x: f64, y: f64, z: f64, vy: f64, height: f64) -> f64, f64, bool {
    let next_y = y + vy;
    let bx = floor(x) as i32;
    let bz = floor(z) as i32;
    if vy < 0.0 && is_world_solid(w, dim, bx, floor(next_y) as i32, bz) {
        return floor(next_y) + 1.0, 0.0, true;
    }
    if vy > 0.0 {
        let cy_feet = floor(next_y) as i32;
        let cy_head = floor(next_y + height) as i32;
        if is_world_solid(w, dim, bx, cy_feet, bz) {
            let stop_y = floor(next_y) - height;
            return if stop_y > y { stop_y } else { y }, 0.0, false;
        }
        if cy_head != cy_feet && is_world_solid(w, dim, bx, cy_head, bz) {
            let stop_y = floor(next_y + height) - height;
            return if stop_y > y { stop_y } else { y }, 0.0, false;
        }
    }
    return next_y, vy, false;
}

// World-aware drop & XP orb physics tick with real solid-block floor/ceiling/wall collision.
fn tick_world(s: Store&, w: world::World&) {
    s.tick_counter++;

    for &d in s.items {
        if !d.alive { continue; }
        d.age_ticks++;
        if d.pickup_delay > 0 { d.pickup_delay--; }
        if d.age_ticks >= DESPAWN_TICKS || d.y < VOID_Y {
            d.alive = false;
            continue;
        }
        let cur_blk = world::get_block_dim(w, d.dim, floor(d.x) as i32, floor(d.y) as i32, floor(d.z) as i32);
        if is_fire_or_lava_block(cur_blk) {
            if !item::is_fire_resistant(d.stack.item_id) {
                d.alive = false;
                continue;
            }
        }
        if is_drop_touching_cactus_dim(w, d.dim, d.x, d.y, d.z) {
            d.alive = false;
            continue;
        }
        let below_blk = world::get_block_dim(w, d.dim, floor(d.x) as i32, floor(d.y - 0.05) as i32, floor(d.z) as i32);
        let below_solid = !blocks::is_air_like(below_blk) && blocks::is_solid(below_blk);
        if d.on_ground && d.vx == 0.0 && d.vy == 0.0 && d.vz == 0.0 && below_solid {
            continue;
        }

        d.vy -= DROP_GRAVITY;

        let new_y, new_vy, new_og = resolve_y_world(w, d.dim, d.x, d.y, d.z, d.vy, DROP_HEIGHT);
        d.y = new_y;
        d.vy = new_vy;
        d.on_ground = new_og;

        let next_x = d.x + d.vx;
        let fx_blk = world::get_block_dim(w, d.dim, floor(next_x) as i32, floor(d.y) as i32, floor(d.z) as i32);
        if blocks::is_air_like(fx_blk) || !blocks::is_solid(fx_blk) {
            d.x = next_x;
        } else {
            d.vx = 0.0;
        }
        let next_z = d.z + d.vz;
        let fz_blk = world::get_block_dim(w, d.dim, floor(d.x) as i32, floor(d.y) as i32, floor(next_z) as i32);
        if blocks::is_air_like(fz_blk) || !blocks::is_solid(fz_blk) {
            d.z = next_z;
        } else {
            d.vz = 0.0;
        }

        d.vx *= AIR_DRAG;
        d.vy *= AIR_DRAG;
        d.vz *= AIR_DRAG;
        if d.on_ground {
            d.vx *= GROUND_FRICTION;
            d.vz *= GROUND_FRICTION;
        }
        if d.on_ground && abs(d.vx) < SETTLE_EPS && abs(d.vy) < SETTLE_EPS && abs(d.vz) < SETTLE_EPS {
            d.vx = 0.0;
            d.vy = 0.0;
            d.vz = 0.0;
        }
        if d.y < VOID_Y { d.alive = false; }
    }

    merge_nearby_drops(s);

    for &o in s.orbs {
        if !o.alive { continue; }
        o.age_ticks++;
        if o.pickup_delay > 0 { o.pickup_delay--; }
        if o.age_ticks >= DESPAWN_TICKS || o.y < VOID_Y {
            o.alive = false;
            continue;
        }
        let below_blk = world::get_block_dim(w, o.dim, floor(o.x) as i32, floor(o.y - 0.05) as i32, floor(o.z) as i32);
        let below_solid = !blocks::is_air_like(below_blk) && blocks::is_solid(below_blk);
        if o.on_ground && o.vx == 0.0 && o.vy == 0.0 && o.vz == 0.0 && below_solid {
            continue;
        }

        o.vy -= ORB_GRAVITY;

        let new_y, new_vy, new_og = resolve_y_world(w, o.dim, o.x, o.y, o.z, o.vy, ORB_HEIGHT);
        o.y = new_y;
        o.vy = new_vy;
        o.on_ground = new_og;

        let next_x = o.x + o.vx;
        let fx_blk = world::get_block_dim(w, o.dim, floor(next_x) as i32, floor(o.y) as i32, floor(o.z) as i32);
        if blocks::is_air_like(fx_blk) || !blocks::is_solid(fx_blk) {
            o.x = next_x;
        } else {
            o.vx = 0.0;
        }
        let next_z = o.z + o.vz;
        let fz_blk = world::get_block_dim(w, o.dim, floor(o.x) as i32, floor(o.y) as i32, floor(next_z) as i32);
        if blocks::is_air_like(fz_blk) || !blocks::is_solid(fz_blk) {
            o.z = next_z;
        } else {
            o.vz = 0.0;
        }

        o.vx *= AIR_DRAG;
        o.vy *= AIR_DRAG;
        o.vz *= AIR_DRAG;
        if o.on_ground {
            o.vx *= GROUND_FRICTION;
            o.vz *= GROUND_FRICTION;
        }
        if o.on_ground && abs(o.vx) < SETTLE_EPS && abs(o.vy) < SETTLE_EPS && abs(o.vz) < SETTLE_EPS {
            o.vx = 0.0;
            o.vy = 0.0;
            o.vz = 0.0;
        }
        if o.y < VOID_Y { o.alive = false; }
    }

    compact_dead(s);
}

// Vanilla Java 26.3 XP orb merging: orbs within 0.5 blocks combine XP (up to 32767) and keep younger age.
fn merge_nearby_orbs(s: Store&) {
    let n = s.orbs.len;
    if n < 2 { return; }
    for i in n {
        if !s.orbs[i].alive { continue; }
        var j = i + 1;
        while j < n {
            if s.orbs[j].alive && s.orbs[j].dim == s.orbs[i].dim {
                let dx = s.orbs[i].x - s.orbs[j].x;
                let dy = s.orbs[i].y - s.orbs[j].y;
                let dz = s.orbs[i].z - s.orbs[j].z;
                if dx * dx + dy * dy + dz * dz <= 0.25 {
                    let sum = (s.orbs[i].experience as i64) + s.orbs[j].experience;
                    if sum <= MAX_XP_ORB_VALUE {
                        s.orbs[i].experience = sum as i32;
                        if s.orbs[j].age_ticks < s.orbs[i].age_ticks {
                            s.orbs[i].age_ticks = s.orbs[j].age_ticks;
                        }
                        if s.orbs[j].pickup_delay > s.orbs[i].pickup_delay {
                            s.orbs[i].pickup_delay = s.orbs[j].pickup_delay;
                        }
                        s.orbs[j].alive = false;
                        s.orbs[j].despawn_notified = false;
                    }
                }
            }
            j++;
        }
    }
}

// Backwards-compatible world-less physics step.
fn tick(s: Store&) {
    tick_physics(s, no_solid);
}

fn current_tick(s: Store&) -> i64 {
    return s.tick_counter;
}

fn active_count(s: Store&) -> i64 {
    var c: i64 = 0;
    for d in s.items {
        if d.alive { c++; }
    }
    return c;
}

fn active_orb_count(s: Store&) -> i64 {
    var c: i64 = 0;
    for o in s.orbs {
        if o.alive { c++; }
    }
    return c;
}

fn find_pickup_index_dim(s: Store&, dim: i32, px: f64, py: f64, pz: f64) -> i64 {
    for i in s.items.len {
        if !s.items[i].alive || s.items[i].dim != dim || s.items[i].pickup_delay > 0 { continue; }
        let dx = s.items[i].x - px;
        let dy = s.items[i].y - py;
        let dz = s.items[i].z - pz;
        if dx * dx + dy * dy + dz * dz <= PICKUP_RADIUS_SQ {
            return i;
        }
    }
    return -1;
}

fn find_pickup_index(s: Store&, px: f64, py: f64, pz: f64) -> i64 {
    return find_pickup_index_dim(s, world::DIM_OVERWORLD, px, py, pz);
}

fn claim_drop_at(s: Store&, idx: i64) {
    if idx < 0 || idx >= s.items.len { return; }
    s.items[idx].alive = false;
    s.items[idx].despawn_notified = true;
}

fn try_pickup_dim(s: Store&, dim: i32, px: f64, py: f64, pz: f64) -> item::ItemStack, bool {
    let _, st, ok = try_pickup_with_id_dim(s, dim, px, py, pz);
    return st, ok;
}

fn try_pickup(s: Store&, px: f64, py: f64, pz: f64) -> item::ItemStack, bool {
    return try_pickup_dim(s, world::DIM_OVERWORLD, px, py, pz);
}

fn try_pickup_with_id_dim(s: Store&, dim: i32, px: f64, py: f64, pz: f64) -> i64, item::ItemStack, bool {
    let idx = find_pickup_index_dim(s, dim, px, py, pz);
    if idx < 0 { return 0, item::empty_stack(), false; }
    let id = s.items[idx].id;
    let st = s.items[idx].stack;
    claim_drop_at(s, idx);
    return id, st, true;
}

fn try_pickup_with_id(s: Store&, px: f64, py: f64, pz: f64) -> i64, item::ItemStack, bool {
    return try_pickup_with_id_dim(s, world::DIM_OVERWORLD, px, py, pz);
}

// Pull XP orbs within 8 blocks toward a player in the same dimension and pick up any within 1.5 blocks.
// Returns total XP collected this tick.
fn tick_orbs_for_player_dim(s: Store&, dim: i32, px: f64, py: f64, pz: f64) -> i32 {
    var collected: i32 = 0;
    let target_y = py + 0.5;
    for &o in s.orbs {
        if !o.alive || o.dim != dim || o.pickup_delay > 0 { continue; }
        let dx = px - o.x;
        let dy = target_y - o.y;
        let dz = pz - o.z;
        let dist_sq = dx * dx + dy * dy + dz * dz;
        if dist_sq <= ORB_PICKUP_RADIUS_SQ {
            if o.experience > 0 {
                if collected <= 2147483647 - o.experience {
                    collected += o.experience;
                } else {
                    collected = 2147483647;
                }
            }
            o.alive = false;
            // Leave despawn_notified = false so crossplay bridges can drain and remove
            // network-spawned XP orbs (un-spawned orbs are still reclaimed immediately).
            o.despawn_notified = false;
            continue;
        }
        if dist_sq <= ORB_MAGNET_RADIUS_SQ && dist_sq > 0.0001 {
            let dist = sqrt(dist_sq);
            let strength = 1.0 - (dist / ORB_MAGNET_RADIUS);
            let accel = strength * strength * 0.1;
            o.vx += (dx / dist) * accel;
            o.vy += (dy / dist) * accel;
            o.vz += (dz / dist) * accel;
            o.on_ground = false;
        }
    }
    return collected;
}

fn tick_orbs_for_player(s: Store&, px: f64, py: f64, pz: f64) -> i32 {
    return tick_orbs_for_player_dim(s, world::DIM_OVERWORLD, px, py, pz);
}
