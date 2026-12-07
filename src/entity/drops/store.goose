// Edition-agnostic item drop and XP orb entity store:
// solid-block collision physics, air drag, ground friction, stack merging,
// player throw arcs, pickup delay, XP orb magnetic pull, and 6000-tick despawn.
//
// Invariants:
// - Entity IDs wrap inside `[DROP_EID_MIN, DROP_EID_MAX]` (`50000..69999`), disjoint from
//   `falling` (`70000..79999`), `minecart` (`80000..89999`), and `boat` (`90000+`).
// - A slot is reclaimable (`is_reclaimable_drop`/`is_reclaimable_orb`) only when
//   `!alive && (!spawned_net || despawn_notified)`, preventing premature reuse before net despawn.
// - `compact_dead` swap-removes reclaimable slots to bound array growth; callers must not cache
//   raw array indices across ticks.
namespace drops;

import std;
import os;
import math;
import gameplay.item;
import gameplay.experience;

const DROP_EID_MIN:         i64 = 50000;
const DROP_EID_MAX:         i64 = 69999;
const MAX_XP_ORB_VALUE:     i32 = 32767;
const DESPAWN_TICKS:        i32 = 6000;
const DEFAULT_PICKUP_DELAY: i32 = 10;
const PLAYER_THROW_DELAY:   i32 = 40;
const PICKUP_RADIUS_SQ:     f64 = 2.25; // 1.5 blocks squared
const MERGE_RADIUS_SQ:      f64 = 0.25; // 0.5 blocks squared (vanilla ItemEntity merge radius)
const ORB_MAGNET_RADIUS:    f64 = 8.0;
const ORB_MAGNET_RADIUS_SQ: f64 = 64.0;
const ORB_PICKUP_RADIUS_SQ: f64 = 2.25;
const DROP_HEIGHT:          f64 = 0.25;
const ORB_HEIGHT:           f64 = 0.5;

const DROP_GRAVITY:    f64 = 0.04;
const ORB_GRAVITY:     f64 = 0.03; // Vanilla Java 26.3 ExperienceOrb.getDefaultGravity()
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
    last_sync_ground: bool = false,
    settled_synced:   bool = false,
    last_sync_x:      f64  = 0.0,
    last_sync_y:      f64  = 0.0,
    last_sync_z:      f64  = 0.0,
    dim:              i32  = 0,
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
    dim:              i32  = 0,
}

root struct Store {
    next_id:       i64              = DROP_EID_MIN,
    tick_counter:  i64              = 0,
    has_new_drops: bool             = false,
    items:         DropEntity[>..<] = [],
    orbs:          XPOrb[>..<]      = [],
}

fn is_id_in_use(s: Store&, id: i64) -> bool {
    for d in s.items {
        if (d.alive || (d.spawned_net && !d.despawn_notified)) && d.id == id { return true; }
    }
    for o in s.orbs {
        if (o.alive || (o.spawned_net && !o.despawn_notified)) && o.id == id { return true; }
    }
    return false;
}

fn alloc_id(s: Store&) -> i64 {
    let span = DROP_EID_MAX - DROP_EID_MIN + 1;
    var tries: i64 = 0;
    while tries < span {
        if s.next_id < DROP_EID_MIN || s.next_id > DROP_EID_MAX {
            s.next_id = DROP_EID_MIN;
        }
        let id = s.next_id;
        s.next_id++;
        if s.next_id > DROP_EID_MAX {
            s.next_id = DROP_EID_MIN;
        }
        if !is_id_in_use(s, id) {
            return id;
        }
        tries++;
    }
    let fallback = if s.next_id >= DROP_EID_MIN && s.next_id <= DROP_EID_MAX { s.next_id } else { DROP_EID_MIN };
    s.next_id = if fallback >= DROP_EID_MAX { DROP_EID_MIN } else { fallback + 1 };
    return fallback;
}

fn is_reclaimable_drop(d: DropEntity) -> bool {
    return !d.alive && (!d.spawned_net || d.despawn_notified);
}

fn is_reclaimable_orb(o: XPOrb) -> bool {
    return !o.alive && (!o.spawned_net || o.despawn_notified);
}

fn insert_drop(s: Store&, ent: DropEntity) {
    s.has_new_drops = true;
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

fn splitmix64(x: u64) -> u64 {
    var z = x + 0x9E3779B97F4A7C15;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn scatter_vel(id: i64) -> f64, f64 {
    // Mix monotonic clock and entity ID through SplitMix64 so consecutive broken blocks
    // scatter uniformly in all 360 degrees (vanilla ItemEntity +/- 0.1 blocks/tick).
    let seed = (time_ns() as! u64) ^ ((id as! u64) * 0x9E3779B97F4A7C15);
    let h1 = splitmix64(seed);
    let h2 = splitmix64(h1);
    let u_angle = ((h1 & 0xFFFFFF) as f64) / 16777216.0;
    let u_speed = ((h2 & 0xFFFFFF) as f64) / 16777216.0;
    let angle = u_angle * 6.283185307179586; // [0, 2*pi)
    let speed = 0.04 + u_speed * 0.08;       // [0.04, 0.12] blocks/tick
    return cos(angle) * speed, sin(angle) * speed;
}

fn drst_coords_finite(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

// Spawn a broken-block or loot drop with vanilla upward scatter pop and nearby stack merging.
fn spawn_dim(s: Store&, dim: i32, x: f64, y: f64, z: f64, stack: item::ItemStack) -> i64 {
    if item::is_empty(stack) || !drst_coords_finite(x, y, z) { return 0; }
    let max_st = item::props(stack.item_id).max_stack;
    var rem:       i32 = stack.count;
    var merged_id: i64 = 0;

    // Try merging into nearby compatible drops (supporting partial fills across stacks).
    for &d in s.items {
        if !d.alive || d.dim != dim || d.stack.item_id != stack.item_id || d.stack.durability != stack.durability || d.stack.potion_id != stack.potion_id { continue; }
        let dx = d.x - x;
        let dy = d.y - y;
        let dz = d.z - z;
        if dx * dx + dy * dy + dz * dz <= MERGE_RADIUS_SQ {
            let space = (max_st as i32) - d.stack.count;
            if space > 0 {
                let add = if rem < space { rem } else { space };
                d.stack.count = (d.stack.count + add) as u8;
                d.age_ticks = 0;
                if DEFAULT_PICKUP_DELAY > d.pickup_delay {
                    d.pickup_delay = DEFAULT_PICKUP_DELAY;
                }
                rem -= add;
                merged_id = d.id;
                if rem <= 0 { return d.id; }
            }
        }
    }

    let id = alloc_id(s);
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
        dim:          dim,
    });
    if merged_id != 0 && rem == 0 { return merged_id; }
    return id;
}

fn spawn(s: Store&, x: f64, y: f64, z: f64, stack: item::ItemStack) -> i64 {
    return spawn_dim(s, 0, x, y, z, stack);
}

fn spawn_with_vel_dim(s: Store&, dim: i32, x: f64, y: f64, z: f64, vx: f64, vy: f64, vz: f64, stack: item::ItemStack, delay: i32) -> i64 {
    if item::is_empty(stack) || !drst_coords_finite(x, y, z) { return 0; }
    let svx = if is_finite(vx) { vx } else { 0.0 };
    let svy = if is_finite(vy) { vy } else { 0.0 };
    let svz = if is_finite(vz) { vz } else { 0.0 };
    let id = alloc_id(s);
    insert_drop(s, DropEntity {
        id:           id,
        x:            x,
        y:            y,
        z:            z,
        vx:           svx,
        vy:           svy,
        vz:           svz,
        stack:        stack,
        pickup_delay: if delay < 0 { 0 } else { delay },
        dim:          dim,
    });
    return id;
}

fn spawn_with_vel(s: Store&, x: f64, y: f64, z: f64, vx: f64, vy: f64, vz: f64, stack: item::ItemStack, delay: i32) -> i64 {
    return spawn_with_vel_dim(s, 0, x, y, z, vx, vy, vz, stack, delay);
}

// Player-thrown drop (Q / Ctrl+Q): vanilla 3D look-vector throw arc (0.3 b/t + 0.1 upward)
// and 40-tick (2.0s) pickup delay so the thrower does not immediately re-collect it.
fn spawn_from_player_dim(
    s:         Store&,
    dim:       i32,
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
    return spawn_with_vel_dim(s, dim, x, y, z, throw_x, throw_y, throw_z, stack, PLAYER_THROW_DELAY);
}

fn spawn_from_player(
    s:         Store&,
    x:         f64,
    y:         f64,
    z:         f64,
    pitch_deg: f64,
    yaw_deg:   f64,
    stack:     item::ItemStack,
) -> i64 {
    return spawn_from_player_dim(s, 0, x, y, z, pitch_deg, yaw_deg, stack);
}

// Spawn an experience orb with vanilla scatter velocity, merging into nearby orbs (capped at 32767).
fn spawn_xp_dim(s: Store&, dim: i32, amount: i32, x: f64, y: f64, z: f64) -> i64 {
    if amount <= 0 || !drst_coords_finite(x, y, z) { return 0; }
    let capped = if amount > MAX_XP_ORB_VALUE { MAX_XP_ORB_VALUE } else { amount };
    for &o in s.orbs {
        if !o.alive || o.dim != dim { continue; }
        let dx = o.x - x;
        let dy = o.y - y;
        let dz = o.z - z;
        if dx * dx + dy * dy + dz * dz <= MERGE_RADIUS_SQ {
            if o.experience < MAX_XP_ORB_VALUE && capped <= MAX_XP_ORB_VALUE - o.experience {
                o.experience += capped;
                o.age_ticks = 0;
                if DEFAULT_PICKUP_DELAY > o.pickup_delay {
                    o.pickup_delay = DEFAULT_PICKUP_DELAY;
                }
                return o.id;
            }
        }
    }
    let id = alloc_id(s);
    let vx, vz = scatter_vel(id);
    insert_orb(s, XPOrb {
        id:           id,
        experience:   capped,
        x:            x,
        y:            y,
        z:            z,
        vx:           vx,
        vy:           0.2,
        vz:           vz,
        pickup_delay: DEFAULT_PICKUP_DELAY,
        dim:          dim,
    });
    return id;
}

fn spawn_xp(s: Store&, amount: i32, x: f64, y: f64, z: f64) -> i64 {
    return spawn_xp_dim(s, 0, amount, x, y, z);
}

// Spawn vanilla-split experience orbs (using experience::split_into_orbs) without merging them together.
// Returns the number of orbs spawned.
fn spawn_xp_split_dim(s: Store&, dim: i32, total_xp: i32, x: f64, y: f64, z: f64) -> i32 {
    if total_xp <= 0 || !drst_coords_finite(x, y, z) { return 0; }
    let sizes = experience::split_into_orbs(total_xp);
    var spawned: i32 = 0;
    for sz in sizes {
        if sz <= 0 { continue; }
        let capped_sz = if sz > MAX_XP_ORB_VALUE { MAX_XP_ORB_VALUE } else { sz };
        let id = alloc_id(s);
        let vx, vz = scatter_vel(id);
        insert_orb(s, XPOrb {
            id:           id,
            experience:   capped_sz,
            x:            x,
            y:            y,
            z:            z,
            vx:           vx,
            vy:           0.2,
            vz:           vz,
            pickup_delay: DEFAULT_PICKUP_DELAY,
            dim:          dim,
        });
        spawned++;
    }
    return spawned;
}

fn spawn_xp_split(s: Store&, total_xp: i32, x: f64, y: f64, z: f64) -> i32 {
    return spawn_xp_split_dim(s, 0, total_xp, x, y, z);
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
