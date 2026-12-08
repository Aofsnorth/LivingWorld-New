// Edition-agnostic Boat & Chest Boat entity store (boarding, steering, dismounting, breaking, crossplay sync).
//
// Invariants:
// - Boat entity IDs start at `BOAT_EID_START` (90000); active store is bounded to 128 boats
//   (`g_boats: Boat[..128]`) and 64 queued crossplay sync events (`g_sync_events: SyncEvent[..64]`).
// - `push_event` coalesces repeated `EV_MOVE` updates per `(entity_id, origin)` in place to avoid
//   overflowing the 64-entry sync queue; `find_by_entity_id`/`find_by_passenger` ignore dead boats.
namespace boat;

import gameplay.item;

const BOAT_EID_START:       i32 = 90000;
const BOAT_BREAK_THRESHOLD: f32 = 40.0;

// Cross-edition sync event kinds
const EV_SPAWN:    u8 = 1;
const EV_REMOVE:   u8 = 2;
const EV_MOUNT:    u8 = 3;
const EV_DISMOUNT: u8 = 4;
const EV_MOVE:     u8 = 5;
const EV_HURT:     u8 = 6;

const ORIGIN_JAVA:    u8 = 1;
const ORIGIN_BEDROCK: u8 = 2;

struct Boat {
    entity_id:           i32  = 0,
    item_id:             u16  = 0,
    is_chest_boat:       bool = false,
    wood_variant:        i32  = 0,
    x:                   f64  = 0.0,
    y:                   f64  = 0.0,
    z:                   f64  = 0.0,
    yaw:                 f32  = 0.0,
    passenger_id:        i32  = -1,
    second_passenger_id: i32  = -1,
    bubble_ticks:        i32  = 0,
    damage:              f32  = 0.0,
    alive:               bool = false,
    dim:                 i32  = 0,
}

struct SyncEvent {
    kind:          u8   = 0,
    origin:        u8   = 0,
    entity_id:     i32  = 0,
    passenger_id:  i32  = -1,
    item_id:       u16  = 0,
    is_chest_boat: bool = false,
    wood_variant:  i32  = 0,
    x:             f64  = 0.0,
    y:             f64  = 0.0,
    z:             f64  = 0.0,
    yaw:           f32  = 0.0,
    dim:           i32  = 0,
}

var g_next_eid:    i32             = BOAT_EID_START;
var g_boats:       Boat[..128]     = [];
var g_sync_events: SyncEvent[..64] = [];

fn is_finite_f64(v: f64) -> bool {
    return (v - v) == 0.0;
}

fn is_finite_f32(v: f32) -> bool {
    return (v - v) == 0.0;
}

fn reset() {
    g_next_eid = BOAT_EID_START;
    g_boats.clear();
    g_sync_events.clear();
}

fn push_event(ev: SyncEvent) {
    if ev.kind == EV_MOVE {
        for &cur in g_sync_events {
            if cur.kind == EV_MOVE && cur.entity_id == ev.entity_id && cur.origin == ev.origin {
                cur.x = ev.x;
                cur.y = ev.y;
                cur.z = ev.z;
                cur.yaw = ev.yaw;
                cur.dim = ev.dim;
                return;
            }
        }
    }
    if g_sync_events.len < 64 {
        g_sync_events.push(ev);
    }
}

fn find_by_entity_id(eid: i32) -> i64 {
    if eid <= 0 { return -1; }
    for i in g_boats.len {
        if g_boats[i].alive && g_boats[i].entity_id == eid {
            return i;
        }
    }
    return -1;
}

fn find_by_entity_id_dim(dim: i32, eid: i32) -> i64 {
    if eid <= 0 { return -1; }
    for i in g_boats.len {
        if g_boats[i].alive && g_boats[i].dim == dim && g_boats[i].entity_id == eid {
            return i;
        }
    }
    return -1;
}

fn find_by_passenger(player_eid: i32) -> i64 {
    if player_eid <= 0 { return -1; }
    for i in g_boats.len {
        if g_boats[i].alive && (g_boats[i].passenger_id == player_eid || g_boats[i].second_passenger_id == player_eid) {
            return i;
        }
    }
    return -1;
}

fn spawn_dim(
    dim:           i32,
    item_id:       u16,
    is_chest_boat: bool,
    wood_variant:  i32,
    x:             f64,
    y:             f64,
    z:             f64,
    yaw:           f32,
    origin:        u8,
) -> i32 {
    if !is_finite_f64(x) || !is_finite_f64(y) || !is_finite_f64(z) || !is_finite_f32(yaw) {
        return -1;
    }
    var slot: i64 = -1;
    for i in g_boats.len {
        if !g_boats[i].alive {
            slot = i;
            break;
        }
    }
    if slot < 0 && g_boats.len >= 128 {
        return -1;
    }
    let eid = g_next_eid;
    g_next_eid++;
    let b = Boat {
        entity_id:           eid,
        item_id:             item_id,
        is_chest_boat:       is_chest_boat,
        wood_variant:        wood_variant,
        x:                   x,
        y:                   y,
        z:                   z,
        yaw:                 yaw,
        passenger_id:        -1,
        second_passenger_id: -1,
        bubble_ticks:        0,
        damage:              0.0,
        alive:               true,
        dim:                 dim,
    };
    if slot >= 0 {
        g_boats[slot] = b;
    } else {
        g_boats.push(b);
    }
    push_event(SyncEvent {
        kind:          EV_SPAWN,
        origin:        origin,
        entity_id:     eid,
        item_id:       item_id,
        is_chest_boat: is_chest_boat,
        wood_variant:  wood_variant,
        x:             x,
        y:             y,
        z:             z,
        yaw:           yaw,
        dim:           dim,
    });
    return eid;
}

fn spawn(
    item_id:       u16,
    is_chest_boat: bool,
    wood_variant:  i32,
    x:             f64,
    y:             f64,
    z:             f64,
    yaw:           f32,
    origin:        u8,
) -> i32 {
    return spawn_dim(0, item_id, is_chest_boat, wood_variant, x, y, z, yaw, origin);
}

fn mount(bidx: i64, player_eid: i32, origin: u8) -> bool {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive { return false; }
    if player_eid <= 0 || player_eid == g_boats[bidx].entity_id || g_boats[bidx].passenger_id > 0 { return false; }
    if find_by_passenger(player_eid) >= 0 { return false; }
    g_boats[bidx].passenger_id = player_eid;
    push_event(SyncEvent {
        kind:         EV_MOUNT,
        origin:       origin,
        entity_id:    g_boats[bidx].entity_id,
        passenger_id: player_eid,
        x:            g_boats[bidx].x,
        y:            g_boats[bidx].y,
        z:            g_boats[bidx].z,
        yaw:          g_boats[bidx].yaw,
        dim:          g_boats[bidx].dim,
    });
    return true;
}

fn mount_dim(bidx: i64, dim: i32, player_eid: i32, origin: u8) -> bool {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive || g_boats[bidx].dim != dim {
        return false;
    }
    return mount(bidx, player_eid, origin);
}

fn dismount(bidx: i64, player_eid: i32, origin: u8) -> bool {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive || player_eid <= 0 { return false; }
    if g_boats[bidx].second_passenger_id == player_eid {
        g_boats[bidx].second_passenger_id = -1;
        push_event(SyncEvent {
            kind:         EV_DISMOUNT,
            origin:       origin,
            entity_id:    g_boats[bidx].entity_id,
            passenger_id: player_eid,
            x:            g_boats[bidx].x,
            y:            g_boats[bidx].y,
            z:            g_boats[bidx].z,
            yaw:          g_boats[bidx].yaw,
            dim:          g_boats[bidx].dim,
        });
        return true;
    }
    if g_boats[bidx].passenger_id != player_eid { return false; }
    // Vanilla Entity.removePassenger compacts the passenger list so seat 1 promotes to driver (seat 0).
    g_boats[bidx].passenger_id = g_boats[bidx].second_passenger_id;
    g_boats[bidx].second_passenger_id = -1;
    push_event(SyncEvent {
        kind:         EV_DISMOUNT,
        origin:       origin,
        entity_id:    g_boats[bidx].entity_id,
        passenger_id: player_eid,
        x:            g_boats[bidx].x,
        y:            g_boats[bidx].y,
        z:            g_boats[bidx].z,
        yaw:          g_boats[bidx].yaw,
        dim:          g_boats[bidx].dim,
    });
    return true;
}

fn dismount_player(player_eid: i32, origin: u8) -> i32 {
    let bidx = find_by_passenger(player_eid);
    if bidx < 0 || bidx >= g_boats.len { return -1; }
    let eid = g_boats[bidx].entity_id;
    if !dismount(bidx, player_eid, origin) { return -1; }
    return eid;
}

fn move_to(bidx: i64, x: f64, y: f64, z: f64, yaw: f32, origin: u8) {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive { return; }
    if !is_finite_f64(x) || !is_finite_f64(y) || !is_finite_f64(z) || !is_finite_f32(yaw) { return; }
    g_boats[bidx].x = x;
    g_boats[bidx].y = y;
    g_boats[bidx].z = z;
    g_boats[bidx].yaw = yaw;
    push_event(SyncEvent {
        kind:      EV_MOVE,
        origin:    origin,
        entity_id: g_boats[bidx].entity_id,
        x:         x,
        y:         y,
        z:         z,
        yaw:       yaw,
        dim:       g_boats[bidx].dim,
    });
}

fn move_to_dim(bidx: i64, dim: i32, x: f64, y: f64, z: f64, yaw: f32, origin: u8) {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive || g_boats[bidx].dim != dim {
        return;
    }
    move_to(bidx, x, y, z, yaw, origin);
}

// Apply melee damage to a boat. Vanilla threshold: 40.0 damage (amount * 10.0 per hit, or instant in Creative).
// Returns (broken, old_passenger_id, drop_item_id, x, y, z).
fn damage_boat(bidx: i64, amount: f32, instant_break: bool, origin: u8) -> bool, i32, u16, f64, f64, f64 {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive {
        return false, -1, item::ITEM_AIR, 0.0, 0.0, 0.0;
    }
    let bx = g_boats[bidx].x;
    let by = g_boats[bidx].y;
    let bz = g_boats[bidx].z;
    let eid = g_boats[bidx].entity_id;
    let bdim = g_boats[bidx].dim;
    let hit_amt: f32 = if is_finite_f32(amount) && amount > 0.0 { amount } else { 1.0 };
    g_boats[bidx].damage += hit_amt * 10.0;
    if !instant_break && g_boats[bidx].damage <= BOAT_BREAK_THRESHOLD {
        push_event(SyncEvent {
            kind:      EV_HURT,
            origin:    origin,
            entity_id: eid,
            x:         bx,
            y:         by,
            z:         bz,
            dim:       bdim,
        });
        return false, -1, item::ITEM_AIR, bx, by, bz;
    }
    let old_rider = g_boats[bidx].passenger_id;
    let old_second = g_boats[bidx].second_passenger_id;
    let byaw = g_boats[bidx].yaw;
    let drop_item = g_boats[bidx].item_id;
    g_boats[bidx].passenger_id = -1;
    g_boats[bidx].second_passenger_id = -1;
    g_boats[bidx].bubble_ticks = 0;
    g_boats[bidx].damage = 0.0;
    g_boats[bidx].alive = false;
    if old_second > 0 {
        push_event(SyncEvent {
            kind:         EV_DISMOUNT,
            origin:       origin,
            entity_id:    eid,
            passenger_id: old_second,
            x:            bx,
            y:            by,
            z:            bz,
            yaw:          byaw,
            dim:          bdim,
        });
    }
    push_event(SyncEvent {
        kind:         EV_REMOVE,
        origin:       origin,
        entity_id:    eid,
        passenger_id: old_rider,
        item_id:      drop_item,
        x:            bx,
        y:            by,
        z:            bz,
        dim:          bdim,
    });
    return true, old_rider, drop_item, bx, by, bz;
}

fn damage_boat_dim(bidx: i64, dim: i32, amount: f32, instant_break: bool, origin: u8) -> bool, i32, u16, f64, f64, f64 {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive || g_boats[bidx].dim != dim {
        return false, -1, item::ITEM_AIR, 0.0, 0.0, 0.0;
    }
    return damage_boat(bidx, amount, instant_break, origin);
}

// --- MB13 / VP-MB10: 2-Passenger Boats, Vanilla Surface Friction, Buoyancy & Bubble Column Sink ---

const BOAT_WIDTH:                 f64 = 1.375;
const BOAT_HEIGHT:                f64 = 0.5625;
const BOAT_GRAVITY:               f64 = 0.04;
const BOAT_UNDER_FLOWING_GRAVITY: f64 = 0.0007;
const BOAT_UNDER_WATER_BUOYANCY:  f64 = 0.01;
const BOAT_MAX_PASSENGERS:        i32 = 2;
const BOAT_MAX_PASSENGERS_CHEST:  i32 = 1;

// Vanilla AbstractBoat.floatBoat() / BlockBehaviour.Properties friction values.
const BOAT_FRICTION_UNDERWATER: f64 = 0.45;
const BOAT_FRICTION_LAND:       f64 = 0.60;
const BOAT_FRICTION_SLIME:      f64 = 0.80;
const BOAT_FRICTION_WATER:      f64 = 0.90;
const BOAT_FRICTION_AIR:        f64 = 0.90;
const BOAT_FRICTION_ICE:        f64 = 0.98;
const BOAT_FRICTION_BLUE_ICE:   f64 = 0.989;
const BOAT_BUBBLE_SINK_TICKS:   i32 = 60;

enum BoatStatus {
    InWater,
    UnderWater,
    UnderFlowingWater,
    OnLand,
    InAir,
}

fn max_passengers(is_chest_boat: bool) -> i32 {
    return if is_chest_boat { BOAT_MAX_PASSENGERS_CHEST } else { BOAT_MAX_PASSENGERS };
}

fn boat_surface_friction(block_name: const u8[:]) -> f64 {
    if block_name == "minecraft:blue_ice" || block_name == "blue_ice" { return BOAT_FRICTION_BLUE_ICE; }
    if block_name == "minecraft:ice" || block_name == "ice"
        || block_name == "minecraft:packed_ice" || block_name == "packed_ice"
        || block_name == "minecraft:frosted_ice" || block_name == "frosted_ice" {
        return BOAT_FRICTION_ICE;
    }
    if block_name == "minecraft:slime_block" || block_name == "slime_block" { return BOAT_FRICTION_SLIME; }
    if block_name == "minecraft:water" || block_name == "water" { return BOAT_FRICTION_WATER; }
    if block_name == "minecraft:air" || block_name == "air"
        || block_name == "minecraft:cave_air" || block_name == "cave_air"
        || block_name == "minecraft:void_air" || block_name == "void_air" {
        return BOAT_FRICTION_AIR;
    }
    return BOAT_FRICTION_LAND;
}

// Vanilla AbstractBoat.floatBoat() invFriction by immersion status.
fn boat_status_friction(status: BoatStatus, land_friction: f64) -> f64 {
    let clamped_land: f64 = if !is_finite_f64(land_friction) {
        BOAT_FRICTION_LAND
    } else if land_friction < 0.0 {
        0.0
    } else if land_friction > 1.0 {
        1.0
    } else {
        land_friction
    };
    return match status {
        InWater => BOAT_FRICTION_WATER,
        UnderFlowingWater => BOAT_FRICTION_WATER,
        UnderWater => BOAT_FRICTION_UNDERWATER,
        InAir => BOAT_FRICTION_AIR,
        OnLand => clamped_land,
    };
}

// Vanilla AbstractBoat.floatBoat() vertical velocity step (gravity + buoyancy).
fn boat_step_vy(status: BoatStatus, cur_vy: f64, boat_y: f64, water_level: f64) -> f64 {
    if !is_finite_f64(cur_vy) || !is_finite_f64(boat_y) || !is_finite_f64(water_level) {
        return 0.0;
    }
    var vspeed:   f64 = -BOAT_GRAVITY;
    var buoyancy: f64 = 0.0;
    match status {
        InWater => {
            buoyancy = (water_level - boat_y) / BOAT_HEIGHT;
        },
        UnderFlowingWater => {
            vspeed = -BOAT_UNDER_FLOWING_GRAVITY;
        },
        UnderWater => {
            buoyancy = BOAT_UNDER_WATER_BUOYANCY;
        },
        _ => {},
    }
    var vy = cur_vy + vspeed;
    if buoyancy > 0.0 {
        vy = (vy + buoyancy * (BOAT_GRAVITY / 0.65)) * 0.75;
    }
    return vy;
}

// Vanilla AbstractBoat.tick() damage decay (-1.0 per tick).
fn tick_damage(bidx: i64) {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive { return; }
    if !is_finite_f32(g_boats[bidx].damage) {
        g_boats[bidx].damage = 0.0;
        return;
    }
    if g_boats[bidx].damage > 0.0 {
        g_boats[bidx].damage -= 1.0;
        if g_boats[bidx].damage < 0.0 {
            g_boats[bidx].damage = 0.0;
        }
    }
}

fn passenger_count(bidx: i64) -> i32 {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive { return 0; }
    var cnt: i32 = 0;
    if g_boats[bidx].passenger_id > 0 { cnt++; }
    if g_boats[bidx].second_passenger_id > 0 { cnt++; }
    return cnt;
}

// Mounts a second passenger in a regular boat (chest boats only allow 1 passenger in vanilla).
fn mount_passenger(bidx: i64, entity_eid: i32, origin: u8) -> bool {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive || entity_eid <= 0 { return false; }
    if entity_eid == g_boats[bidx].entity_id { return false; }
    if find_by_passenger(entity_eid) >= 0 { return false; }
    if g_boats[bidx].passenger_id <= 0 {
        return mount(bidx, entity_eid, origin);
    }
    if g_boats[bidx].is_chest_boat || g_boats[bidx].second_passenger_id > 0 { return false; }
    g_boats[bidx].second_passenger_id = entity_eid;
    push_event(SyncEvent {
        kind:         EV_MOUNT,
        origin:       origin,
        entity_id:    g_boats[bidx].entity_id,
        passenger_id: entity_eid,
        x:            g_boats[bidx].x,
        y:            g_boats[bidx].y,
        z:            g_boats[bidx].z,
        yaw:          g_boats[bidx].yaw,
        dim:          g_boats[bidx].dim,
    });
    return true;
}

fn mount_passenger_dim(bidx: i64, dim: i32, entity_eid: i32, origin: u8) -> bool {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive || g_boats[bidx].dim != dim {
        return false;
    }
    return mount_passenger(bidx, entity_eid, origin);
}

// Vanilla bubble column sink: after 60 ticks in a bubble column, boat ejects all passengers and sinks.
fn tick_bubble_column(bidx: i64, in_bubble_column: bool) -> bool {
    if bidx < 0 || bidx >= g_boats.len || !g_boats[bidx].alive { return false; }
    if !in_bubble_column {
        g_boats[bidx].bubble_ticks = 0;
        return false;
    }
    g_boats[bidx].bubble_ticks++;
    if g_boats[bidx].bubble_ticks >= BOAT_BUBBLE_SINK_TICKS {
        let old_p1 = g_boats[bidx].passenger_id;
        let old_p2 = g_boats[bidx].second_passenger_id;
        let eid = g_boats[bidx].entity_id;
        let bx = g_boats[bidx].x;
        let by = g_boats[bidx].y;
        let bz = g_boats[bidx].z;
        let byaw = g_boats[bidx].yaw;
        let bdim = g_boats[bidx].dim;
        g_boats[bidx].passenger_id = -1;
        g_boats[bidx].second_passenger_id = -1;
        g_boats[bidx].bubble_ticks = 0;
        // Server-initiated ejection: emit for both relay origins so crossplay/sync notifies both Bedrock & Java.
        if old_p1 > 0 {
            push_event(SyncEvent { kind: EV_DISMOUNT, origin: ORIGIN_JAVA, entity_id: eid, passenger_id: old_p1, x: bx, y: by, z: bz, yaw: byaw, dim: bdim });
            push_event(SyncEvent { kind: EV_DISMOUNT, origin: ORIGIN_BEDROCK, entity_id: eid, passenger_id: old_p1, x: bx, y: by, z: bz, yaw: byaw, dim: bdim });
        }
        if old_p2 > 0 {
            push_event(SyncEvent { kind: EV_DISMOUNT, origin: ORIGIN_JAVA, entity_id: eid, passenger_id: old_p2, x: bx, y: by, z: bz, yaw: byaw, dim: bdim });
            push_event(SyncEvent { kind: EV_DISMOUNT, origin: ORIGIN_BEDROCK, entity_id: eid, passenger_id: old_p2, x: bx, y: by, z: bz, yaw: byaw, dim: bdim });
        }
        return true;
    }
    return false;
}
