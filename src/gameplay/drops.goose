// Edition-agnostic item drop entity store: gravity, merge, pickup radius, 6000-tick despawn.
namespace drops;

import std;
import gameplay.item;

const DESPAWN_TICKS:    i32 = 6000;
const PICKUP_RADIUS_SQ: f64 = 2.25; // 1.5 blocks squared
const MERGE_RADIUS_SQ:  f64 = 1.0;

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
    pickup_delay:     i32  = 10,
    alive:            bool = true,
    spawned_net:      bool = false,
    despawn_notified: bool = false,
}

root struct Store {
    next_id: i64              = 50000,
    items:   DropEntity[>..<] = [],
}

fn spawn(s: Store&, x: f64, y: f64, z: f64, stack: item::ItemStack) -> i64 {
    if item::is_empty(stack) { return 0; }
    // Try merging into a nearby compatible drop first
    let max_st = item::props(stack.item_id).max_stack;
    for &d in s.items {
        if !d.alive || d.stack.item_id != stack.item_id { continue; }
        let dx = d.x - x;
        let dy = d.y - y;
        let dz = d.z - z;
        if dx * dx + dy * dy + dz * dz <= MERGE_RADIUS_SQ {
            let space = (max_st as i32) - d.stack.count;
            if space >= stack.count {
                d.stack.count = ((d.stack.count as i32) + stack.count) as u8;
                d.age_ticks = 0;
                return d.id;
            }
        }
    }
    let id = s.next_id;
    s.next_id++;
    s.items.push(DropEntity { id: id, x: x, y: y, z: z, stack: stack });
    return id;
}

fn spawn_with_vel(s: Store&, x: f64, y: f64, z: f64, vx: f64, vy: f64, vz: f64, stack: item::ItemStack, delay: i32) -> i64 {
    if item::is_empty(stack) { return 0; }
    let id = s.next_id;
    s.next_id++;
    s.items.push(DropEntity {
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

fn tick(s: Store&) {
    for &d in s.items {
        if !d.alive { continue; }
        d.age_ticks++;
        if d.pickup_delay > 0 { d.pickup_delay--; }
        if d.age_ticks >= DESPAWN_TICKS {
            d.alive = false;
            continue;
        }
        // Simple gravity & drag
        d.vy -= 0.04;
        d.x += d.vx;
        d.y += d.vy;
        d.z += d.vz;
        d.vx *= 0.98;
        d.vz *= 0.98;
        if d.y < -64.0 { d.alive = false; }
    }
}

fn active_count(s: Store&) -> i64 {
    var c: i64 = 0;
    for d in s.items {
        if d.alive { c++; }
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
