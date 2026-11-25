// Edition-agnostic item drop and XP orb entity store:
// solid-block collision physics, air drag, ground friction, stack merging,
// player throw arcs, pickup delay, XP orb magnetic pull, and 6000-tick despawn.
namespace drops;

import std;
import math;
import gameplay.item;

const DESPAWN_TICKS:        i32 = 6000;
const DEFAULT_PICKUP_DELAY: i32 = 10;
const PLAYER_THROW_DELAY:   i32 = 40;
const PICKUP_RADIUS_SQ:     f64 = 2.25; // 1.5 blocks squared
const MERGE_RADIUS_SQ:      f64 = 1.0;
const ORB_MAGNET_RADIUS:    f64 = 8.0;
const ORB_MAGNET_RADIUS_SQ: f64 = 64.0;
const ORB_PICKUP_RADIUS_SQ: f64 = 2.25;

const DROP_GRAVITY:    f64 = 0.04;
const ORB_GRAVITY:     f64 = 0.05;
const AIR_DRAG:        f64 = 0.98;
const GROUND_FRICTION: f64 = 0.6;
const SETTLE_EPS:      f64 = 0.005;
const VOID_Y:          f64 = -64.0;
const DEG_TO_RAD:      f64 = 3.141592653589793 / 180.0;

struct DropEntity {
    id:               i64,
    x:                f64,
    y:                f64,
    z:                f64,
    vx:               f64 = 0.0,
    vy:               f64 = 0.0,
    vz:               f64 = 0.0,
    stack:            item::ItemStack,
    age_ticks:        i32  = 0,
    pickup_delay:     i32  = DEFAULT_PICKUP_DELAY,
    on_ground:        bool = false,
    alive:            bool = true,
    spawned_net:      bool = false,
    despawn_notified: bool = false,
}

struct XPOrb {
    id:               i64,
    experience:       i32,
    x:                f64,
    y:                f64,
    z:                f64,
    vx:               f64  = 0.0,
    vy:               f64  = 0.0,
    vz:               f64  = 0.0,
    age_ticks:        i32  = 0,
    pickup_delay:     i32  = DEFAULT_PICKUP_DELAY,
    on_ground:        bool = false,
    alive:            bool = true,
    spawned_net:      bool = false,
    despawn_notified: bool = false,
}

root struct Store {
    next_id:      i64              = 50000,
    tick_counter: i64              = 0,
    items:        DropEntity[>..<] = [],
    orbs:         XPOrb[>..<]      = [],
}

fn is_reclaimable_drop(d: DropEntity) -> bool {
    return !d.alive && (!d.spawned_net || d.despawn_notified);
}

fn is_reclaimable_orb(o: XPOrb) -> bool {
    return !o.alive && (!o.spawned_net || o.despawn_notified);
}

fn insert_drop(s: Store&, ent: DropEntity) {
    for i in s.items.len {
        if is_reclaimable_drop(s.items[i]) {
            s.items[i] = ent;
            return;
        }
    }
    s.items.push(ent);
}

fn insert_orb(s: Store&, orb: XPOrb) {
    for i in s.orbs.len {
        if is_reclaimable_orb(s.orbs[i]) {
            s.orbs[i] = orb;
            return;
        }
    }
    s.orbs.push(orb);
}

// Compact finished dead slots (never sent to network or already despawn-notified)
// so store arrays stay bounded to active entities over long uptime.
fn compact_dead(s: Store&) {
    var i: i64 = 0;
    while i < s.items.len {
        if is_reclaimable_drop(s.items[i]) {
            let last = s.items.len - 1;
            if i != last { s.items[i] = s.items[last]; }
            s.items.pop();
        } else {
            i++;
        }
    }
    var j: i64 = 0;
    while j < s.orbs.len {
        if is_reclaimable_orb(s.orbs[j]) {
            let last = s.orbs.len - 1;
            if j != last { s.orbs[j] = s.orbs[last]; }
            s.orbs.pop();
        } else {
            j++;
        }
    }
}

fn scatter_vel(id: i64) -> f64, f64 {
    let m1 = id % 200;
    let m2 = id % 173;
    let p1 = if m1 < 0 { m1 + 200 } else { m1 };
    let p2 = if m2 < 0 { m2 + 173 } else { m2 };
    let rx = ((p1 as f64) - 100.0) / 666.0; // +/- 0.15 blocks/tick
    let rz = ((p2 as f64) - 86.0) / 666.0;
    return rx, rz;
}

// Spawn a broken-block or loot drop with vanilla upward scatter pop and nearby stack merging.
fn spawn(s: Store&, x: f64, y: f64, z: f64, stack: item::ItemStack) -> i64 {
    if item::is_empty(stack) { return 0; }
    let max_st = item::props(stack.item_id).max_stack;
    var rem:       i32 = stack.count;
    var merged_id: i64 = 0;

    // Try merging into nearby compatible drops (supporting partial fills across stacks).
    for &d in s.items {
        if !d.alive || d.stack.item_id != stack.item_id { continue; }
        let dx = d.x - x;
        let dy = d.y - y;
        let dz = d.z - z;
        if dx * dx + dy * dy + dz * dz <= MERGE_RADIUS_SQ {
            let space = (max_st as i32) - d.stack.count;
            if space > 0 {
                let add = if rem < space { rem } else { space };
                d.stack.count = (d.stack.count + add) as u8;
                d.age_ticks = 0;
                rem -= add;
                merged_id = d.id;
                if rem <= 0 { return d.id; }
            }
        }
    }

    let id = s.next_id;
    s.next_id++;
    let vx, vz = scatter_vel(id);
    var out_stack = stack;
    out_stack.count = rem as u8;
    insert_drop(s, DropEntity {
        id:           id,
        x:            x,
        y:            y,
        z:            z,
        vx:           vx,
        vy:           0.2,
        vz:           vz,
        stack:        out_stack,
        pickup_delay: DEFAULT_PICKUP_DELAY,
    });
    if merged_id != 0 && rem == 0 { return merged_id; }
    return id;
}

fn spawn_with_vel(s: Store&, x: f64, y: f64, z: f64, vx: f64, vy: f64, vz: f64, stack: item::ItemStack, delay: i32) -> i64 {
    if item::is_empty(stack) { return 0; }
    let id = s.next_id;
    s.next_id++;
    insert_drop(s, DropEntity {
        id:           id,
        x:            x,
        y:            y,
        z:            z,
        vx:           vx,
        vy:           vy,
        vz:           vz,
        stack:        stack,
        pickup_delay: delay,
    });
    return id;
}

// Player-thrown drop (Q / Ctrl+Q): vanilla 3D look-vector throw arc (0.3 b/t + 0.1 upward)
// and 40-tick (2.0s) pickup delay so the thrower does not immediately re-collect it.
fn spawn_from_player(
    s:         Store&,
    x:         f64,
    y:         f64,
    z:         f64,
    pitch_deg: f64,
    yaw_deg:   f64,
    stack:     item::ItemStack,
) -> i64 {
    if item::is_empty(stack) { return 0; }
    let pitch_rad = pitch_deg * DEG_TO_RAD;
    let yaw_rad = yaw_deg * DEG_TO_RAD;
    let sin_pitch = sin(pitch_rad);
    let cos_pitch = cos(pitch_rad);
    let sin_yaw = sin(yaw_rad);
    let cos_yaw = cos(yaw_rad);
    let throw_x = -sin_yaw * cos_pitch * 0.3;
    let throw_y = -sin_pitch * 0.3 + 0.1;
    let throw_z = cos_yaw * cos_pitch * 0.3;
    return spawn_with_vel(s, x, y, z, throw_x, throw_y, throw_z, stack, PLAYER_THROW_DELAY);
}

// Spawn an experience orb with vanilla scatter velocity, merging into nearby orbs.
fn spawn_xp(s: Store&, amount: i32, x: f64, y: f64, z: f64) -> i64 {
    if amount <= 0 { return 0; }
    for &o in s.orbs {
        if !o.alive { continue; }
        let dx = o.x - x;
        let dy = o.y - y;
        let dz = o.z - z;
        if dx * dx + dy * dy + dz * dz <= MERGE_RADIUS_SQ {
            o.experience += amount;
            o.age_ticks = 0;
            return o.id;
        }
    }
    let id = s.next_id;
    s.next_id++;
    let vx, vz = scatter_vel(id);
    insert_orb(s, XPOrb {
        id:           id,
        experience:   amount,
        x:            x,
        y:            y,
        z:            z,
        vx:           vx,
        vy:           0.2,
        vz:           vz,
        pickup_delay: DEFAULT_PICKUP_DELAY,
    });
    return id;
}

fn find_drop(s: Store&, id: i64) -> i64 {
    for i in s.items.len {
        if s.items[i].alive && s.items[i].id == id { return i; }
    }
    return -1;
}

fn find_orb(s: Store&, id: i64) -> i64 {
    for i in s.orbs.len {
        if s.orbs[i].alive && s.orbs[i].id == id { return i; }
    }
    return -1;
}

// Remove deletes a drop by ID and leaves despawn_notified=false so bridges broadcast despawn.
fn remove_drop(s: Store&, id: i64) -> bool {
    let idx = find_drop(s, id);
    if idx < 0 { return false; }
    s.items[idx].alive = false;
    s.items[idx].despawn_notified = false;
    return true;
}

// Claim atomically removes a drop WITHOUT flagging a generic despawn broadcast
// (used for pickups so the client take-item animation is not cancelled).
fn claim_drop(s: Store&, id: i64) -> bool {
    let idx = find_drop(s, id);
    if idx < 0 { return false; }
    s.items[idx].alive = false;
    s.items[idx].despawn_notified = true;
    return true;
}

// Remove an XP orb by ID, leaving despawn_notified=false for bridge despawn broadcast.
fn remove_orb(s: Store&, id: i64) -> bool {
    let idx = find_orb(s, id);
    if idx < 0 { return false; }
    s.orbs[idx].alive = false;
    s.orbs[idx].despawn_notified = false;
    return true;
}

// Claim an XP orb on pickup so bridge does not emit a separate timeout despawn.
fn claim_orb(s: Store&, id: i64) -> bool {
    let idx = find_orb(s, id);
    if idx < 0 { return false; }
    s.orbs[idx].alive = false;
    s.orbs[idx].despawn_notified = true;
    return true;
}

// Merge nearby compatible item drops that have rolled close together.
fn merge_nearby_drops(s: Store&) {
    let n = s.items.len;
    for i in n {
        if !s.items[i].alive { continue; }
        let iid = s.items[i].stack.item_id;
        let max_st = item::props(iid).max_stack as i32;
        if s.items[i].stack.count >= max_st { continue; }
        var j = i + 1;
        while j < n {
            if s.items[j].alive && s.items[j].stack.item_id == iid {
                let dx = s.items[i].x - s.items[j].x;
                let dy = s.items[i].y - s.items[j].y;
                let dz = s.items[i].z - s.items[j].z;
                if dx * dx + dy * dy + dz * dz <= MERGE_RADIUS_SQ {
                    let space = max_st - s.items[i].stack.count;
                    if space > 0 {
                        let avail = s.items[j].stack.count as i32;
                        let moved = if avail < space { avail } else { space };
                        s.items[i].stack.count = (s.items[i].stack.count + moved) as u8;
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

        // Integrate Y and resolve floor landing.
        let next_y = d.y + d.vy;
        if d.vy < 0.0 && SolidAt(floor(d.x) as i32, floor(next_y) as i32, floor(d.z) as i32) {
            d.y = floor(next_y) + 1.0;
            d.vy = 0.0;
            d.on_ground = true;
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
        if o.vy < 0.0 && SolidAt(floor(o.x) as i32, floor(next_y) as i32, floor(o.z) as i32) {
            o.y = floor(next_y) + 1.0;
            o.vy = 0.0;
            o.on_ground = true;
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

fn try_pickup(s: Store&, px: f64, py: f64, pz: f64) -> item::ItemStack, bool {
    let _, st, ok = try_pickup_with_id(s, px, py, pz);
    return st, ok;
}

fn try_pickup_with_id(s: Store&, px: f64, py: f64, pz: f64) -> i64, item::ItemStack, bool {
    for &d in s.items {
        if !d.alive || d.pickup_delay > 0 { continue; }
        let dx = d.x - px;
        let dy = d.y - py;
        let dz = d.z - pz;
        if dx * dx + dy * dy + dz * dz <= PICKUP_RADIUS_SQ {
            d.alive = false;
            d.despawn_notified = true;
            return d.id, d.stack, true;
        }
    }
    return 0, item::empty_stack(), false;
}

// Pull XP orbs within 8 blocks toward a player and pick up any within 1.5 blocks.
// Returns total XP collected this tick.
fn tick_orbs_for_player(s: Store&, px: f64, py: f64, pz: f64) -> i32 {
    var collected: i32 = 0;
    let target_y = py + 0.5;
    for &o in s.orbs {
        if !o.alive || o.pickup_delay > 0 { continue; }
        let dx = px - o.x;
        let dy = target_y - o.y;
        let dz = pz - o.z;
        let dist_sq = dx * dx + dy * dy + dz * dz;
        if dist_sq <= ORB_PICKUP_RADIUS_SQ {
            collected += o.experience;
            o.alive = false;
            o.despawn_notified = true;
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
