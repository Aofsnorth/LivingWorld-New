// Edition-agnostic Minecart vehicle entity store, rail placement, 20 Hz rail physics,
// passenger mount/dismount, and hurt/break mechanics.
namespace minecart;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.world;
import entity.drops;
import entity.player;
import entity.vehicle.mount;

const MINECART_GRAVITY:         f64 = 0.04;
const MINECART_MAX_SPEED:       f64 = 0.4;
const MINECART_SLOPE_ACCEL:     f64 = 0.0078125;
const MINECART_POWERED_ACCEL:   f64 = 0.06;
const MINECART_BRAKE_FACTOR:    f64 = 0.5;
const MINECART_RAIL_DRAG_EMPTY: f64 = 0.96;
const MINECART_RAIL_DRAG_RIDER: f64 = 0.997;
const MINECART_GROUND_DRAG:     f64 = 0.5;
const MINECART_AIR_DRAG:        f64 = 0.95;
const MINECART_BREAK_DAMAGE:    f32 = 40.0;
const MINECART_FLAT_Y_OFFSET:   f64 = 0.0625;
const MINECART_SLOPE_Y_OFFSET:  f64 = 0.5;
const VOID_Y:                   f64 = -64.0;

enum MinecartKind {
    Regular,
    Chest,
    Furnace,
    Tnt,
    Hopper,
}

enum RailShape {
    None,
    NorthSouth,
    EastWest,
    AscendingEast,
    AscendingWest,
    AscendingNorth,
    AscendingSouth,
    SouthEast,
    SouthWest,
    NorthWest,
    NorthEast,
}

struct Minecart {
    id:                   i32          = 0,
    kind:                 MinecartKind = MinecartKind.Regular,
    x:                    f64          = 0.0,
    y:                    f64          = 0.0,
    z:                    f64          = 0.0,
    vx:                   f64          = 0.0,
    vy:                   f64          = 0.0,
    vz:                   f64          = 0.0,
    yaw:                  f32          = 0.0,
    pitch:                f32          = 0.0,
    on_ground:            bool         = true,
    on_rail:              bool         = true,
    rider_entity_id:      i32          = -1,
    last_rider_entity_id: i32          = -1,
    rider_dirty:          bool         = false,
    hurt_damage:          f32          = 0.0,
    hurt_time:            i32          = 0,
    moved_this_tick:      bool         = true,
    alive:                bool         = true,
    spawned_net:          bool         = false,
    despawn_notified:     bool         = false,
}

root struct Store {
    next_id: i32            = 80000,
    items:   Minecart[>..<] = [],
}

var g_minecarts = Store {};
var g_mc_name_buf:  u8[>..] = [];
var g_mc_state_buf: u8[>..] = [];

fn str_has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn is_minecart_item(item_name: const u8[:]) -> bool {
    return item_name == "minecraft:minecart"
        || item_name == "minecraft:chest_minecart"
        || item_name == "minecraft:furnace_minecart"
        || item_name == "minecraft:tnt_minecart"
        || item_name == "minecraft:hopper_minecart"
        || item_name == "minecart"
        || item_name == "chest_minecart"
        || item_name == "furnace_minecart"
        || item_name == "tnt_minecart"
        || item_name == "hopper_minecart";
}

fn is_minecart_item_id(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    g_mc_name_buf.clear();
    item::append_name(item_id, g_mc_name_buf);
    return is_minecart_item(g_mc_name_buf);
}

fn kind_from_item_name(item_name: const u8[:]) -> MinecartKind {
    if item_name == "minecraft:chest_minecart" || item_name == "chest_minecart" {
        return MinecartKind.Chest;
    }
    if item_name == "minecraft:furnace_minecart" || item_name == "furnace_minecart" {
        return MinecartKind.Furnace;
    }
    if item_name == "minecraft:tnt_minecart" || item_name == "tnt_minecart" {
        return MinecartKind.Tnt;
    }
    if item_name == "minecraft:hopper_minecart" || item_name == "hopper_minecart" {
        return MinecartKind.Hopper;
    }
    return MinecartKind.Regular;
}

fn kind_to_item_name(kind: MinecartKind) -> const u8[:] {
    return match kind {
        Regular => "minecraft:minecart",
        Chest => "minecraft:chest_minecart",
        Furnace => "minecraft:furnace_minecart",
        Tnt => "minecraft:tnt_minecart",
        Hopper => "minecraft:hopper_minecart",
    };
}

// Bedrock Edition 1.26.66 actor identifiers for minecarts.
fn kind_to_actor_id(kind: MinecartKind) -> const u8[:] {
    return kind_to_item_name(kind);
}

fn is_rail_block(block_name: const u8[:]) -> bool {
    return block_name == "minecraft:rail"
        || block_name == "minecraft:powered_rail"
        || block_name == "minecraft:detector_rail"
        || block_name == "minecraft:activator_rail"
        || block_name == "rail"
        || block_name == "powered_rail"
        || block_name == "detector_rail"
        || block_name == "activator_rail";
}

fn is_rail_state(block_state: u16) -> bool {
    if blocks::is_air_like(block_state) { return false; }
    g_mc_name_buf.clear();
    blocks::append_name(block_state, g_mc_name_buf);
    return is_rail_block(g_mc_name_buf);
}

fn is_powered_rail_state(block_state: u16) -> bool {
    if blocks::is_air_like(block_state) { return false; }
    g_mc_name_buf.clear();
    blocks::append_name(block_state, g_mc_name_buf);
    return g_mc_name_buf == "minecraft:powered_rail";
}

fn is_powered_rail_powered(block_state: u16) -> bool {
    g_mc_state_buf.clear();
    blocks::append_canonical_state(block_state, g_mc_state_buf);
    return str_has_sub(g_mc_state_buf, "powered=true");
}

fn rail_shape_from_state(block_state: u16) -> RailShape {
    if !is_rail_state(block_state) { return RailShape.None; }
    g_mc_state_buf.clear();
    blocks::append_canonical_state(block_state, g_mc_state_buf);
    if str_has_sub(g_mc_state_buf, "shape=ascending_east") { return RailShape.AscendingEast; }
    if str_has_sub(g_mc_state_buf, "shape=ascending_west") { return RailShape.AscendingWest; }
    if str_has_sub(g_mc_state_buf, "shape=ascending_north") { return RailShape.AscendingNorth; }
    if str_has_sub(g_mc_state_buf, "shape=ascending_south") { return RailShape.AscendingSouth; }
    if str_has_sub(g_mc_state_buf, "shape=south_east") { return RailShape.SouthEast; }
    if str_has_sub(g_mc_state_buf, "shape=south_west") { return RailShape.SouthWest; }
    if str_has_sub(g_mc_state_buf, "shape=north_west") { return RailShape.NorthWest; }
    if str_has_sub(g_mc_state_buf, "shape=north_east") { return RailShape.NorthEast; }
    if str_has_sub(g_mc_state_buf, "shape=east_west") { return RailShape.EastWest; }
    return RailShape.NorthSouth;
}

fn is_ascending_shape(shape: RailShape) -> bool {
    return match shape {
        AscendingEast => true,
        AscendingWest => true,
        AscendingNorth => true,
        AscendingSouth => true,
        _ => false,
    };
}

fn spawn_y_for_rail(by: i32, block_state: u16) -> f64 {
    let shape = rail_shape_from_state(block_state);
    if is_ascending_shape(shape) {
        return by + MINECART_SLOPE_Y_OFFSET;
    }
    return by + MINECART_FLAT_Y_OFFSET;
}

fn initial_yaw_for_shape(shape: RailShape) -> f32 {
    return match shape {
        EastWest => 90.0,
        AscendingEast => 90.0,
        AscendingWest => 90.0,
        _ => 0.0,
    };
}

fn find_by_id(store: Store&, entity_id: i32) -> i64 {
    for i in store.items.len {
        if store.items[i].alive && store.items[i].id == entity_id {
            return i;
        }
    }
    return -1;
}

fn active_count(store: Store&) -> i64 {
    var cnt: i64 = 0;
    for &m in store.items {
        if m.alive { cnt++; }
    }
    return cnt;
}

// Place a minecart on a rail block at (bx, by, bz). Returns spawned entity_id or -1 if not a rail.
fn place_on_rail(
    store:     Store&,
    w:         world::World&,
    bx:        i32,
    by:        i32,
    bz:        i32,
    item_name: const u8[:],
) -> i32 {
    if !is_minecart_item(item_name) { return -1; }
    let blk = world::get_block(w, bx, by, bz);
    if !is_rail_state(blk) { return -1; }

    let shape = rail_shape_from_state(blk);
    let kind = kind_from_item_name(item_name);
    let eid = store.next_id;
    store.next_id++;
    if store.next_id > 89999 {
        store.next_id = 80000;
    }

    store.items.push(Minecart {
        id:              eid,
        kind:            kind,
        x:               bx + 0.5,
        y:               spawn_y_for_rail(by, blk),
        z:               bz + 0.5,
        yaw:             initial_yaw_for_shape(shape),
        on_ground:       true,
        on_rail:         true,
        moved_this_tick: true,
        alive:           true,
    });
    return eid;
}

// Mount a player into a regular minecart. Returns true on success.
fn mount_player(store: Store&, cart_id: i32, p: player::Player&) -> bool {
    let idx = find_by_id(store, cart_id);
    if idx < 0 { return false; }
    let is_regular = match store.items[idx].kind {
        Regular => true,
        _ => false,
    };
    if !is_regular { return false; }
    if store.items[idx].rider_entity_id > 0 { return false; }

    store.items[idx].rider_entity_id = p.entity_id;
    store.items[idx].rider_dirty = true;
    p.riding_entity_id = cart_id;
    p.x = store.items[idx].x;
    p.y = store.items[idx].y;
    p.z = store.items[idx].z;
    p.fall_distance = 0.0;
    return true;
}

// Dismount a player from their currently ridden minecart. Returns dismounted cart_id or -1.
fn dismount_player(store: Store&, p: player::Player&) -> i32 {
    let vid = p.riding_entity_id;
    if vid <= 0 { return -1; }
    let idx = find_by_id(store, vid);
    if idx < 0 { return -1; }
    if store.items[idx].rider_entity_id == p.entity_id {
        store.items[idx].rider_entity_id = -1;
        store.items[idx].rider_dirty = true;
    }
    p.riding_entity_id = -1;
    p.y = store.items[idx].y + 0.5;
    p.fall_distance = 0.0;
    return vid;
}

// Apply player forward/backward propulsion nudge while riding a minecart.
fn nudge_from_rider(store: Store&, cart_id: i32, yaw_deg: f32, forward: bool, backward: bool) {
    if !forward && !backward { return; }
    let idx = find_by_id(store, cart_id);
    if idx < 0 { return; }
    let rad = (yaw_deg as f64) * 0.017453292519943295;
    let dir: f64 = if forward { 1.0 } else { -1.0 };
    let ax = -sin(rad) * 0.015 * dir;
    let az = cos(rad) * 0.015 * dir;
    store.items[idx].vx += ax;
    store.items[idx].vz += az;
}

// Attack a minecart (left-click). Returns (matched, broken).
// Instant break in Creative (no drop); accumulates damage in Survival and drops item on break.
fn attack_minecart(
    store:      Store&,
    cart_id:    i32,
    damage:     f32,
    creative:   bool,
    drop_store: drops::Store&,
    pmgr:       player::Manager&,
) -> bool, bool {
    let idx = find_by_id(store, cart_id);
    if idx < 0 { return false, false; }

    let eff_dmg: f32 = if damage > 0.0 { damage * 10.0 } else { 10.0 };
    store.items[idx].hurt_time = 10;
    store.items[idx].hurt_damage += eff_dmg;

    if creative || store.items[idx].hurt_damage >= MINECART_BREAK_DAMAGE {
        let rider_id = store.items[idx].rider_entity_id;
        if rider_id > 0 {
            for &p in pmgr.players {
                if p.entity_id == rider_id && p.riding_entity_id == cart_id {
                    p.riding_entity_id = -1;
                    p.y = store.items[idx].y + 0.5;
                }
            }
            store.items[idx].rider_entity_id = -1;
            store.items[idx].rider_dirty = true;
        }
        if !creative {
            let iname = kind_to_item_name(store.items[idx].kind);
            let iid = item::id_by_name(iname);
            if iid != item::ITEM_AIR {
                let _ = drops::spawn(
                    drop_store,
                    store.items[idx].x,
                    store.items[idx].y + 0.35,
                    store.items[idx].z,
                    item::ItemStack { item_id: iid, count: 1 },
                );
            }
        }
        store.items[idx].alive = false;
        return true, true;
    }
    return true, false;
}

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
                    let west_solid = blocks::is_solid(world::get_block(w, bx - 1, by, bz));
                    let east_solid = blocks::is_solid(world::get_block(w, bx + 1, by, bz));
                    if west_solid && !east_solid {
                        m.vx = 0.02;
                    } else if east_solid && !west_solid {
                        m.vx = -0.02;
                    }
                } else {
                    let north_solid = blocks::is_solid(world::get_block(w, bx, by, bz - 1));
                    let south_solid = blocks::is_solid(world::get_block(w, bx, by, bz + 1));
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

    // Stop against solid wall blocks at cart height (unless ascending into the slope)
    let nbx = floor(next_x) as i32;
    let nbz = floor(next_z) as i32;
    if (nbx != bx || nbz != bz) && !is_ascending_shape(shape) {
        let next_blk = world::get_block(w, nbx, by, nbz);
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

    let bx = floor(next_x) as i32;
    let by = floor(next_y) as i32;
    let bz = floor(next_z) as i32;
    let below = world::get_block(w, bx, by, bz);
    if blocks::is_solid(below) && m.vy <= 0.0 {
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
    let side_blk = world::get_block(w, bx, floor(m.y + 0.1) as i32, bz);
    if !blocks::is_solid(side_blk) || is_rail_state(side_blk) {
        m.x = next_x;
        m.z = next_z;
    } else {
        m.vx = 0.0;
        m.vz = 0.0;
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
            if !p.online || !p.alive || p.gamemode == 3 { continue; }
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
        var blk = world::get_block(w, bx, by, bz);
        if !is_rail_state(blk) {
            let below = world::get_block(w, bx, by - 1, bz);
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

        // Sync mounted rider position or dismount if rider left/died
        if m.rider_entity_id > 0 {
            var found_rider = false;
            for &p in pmgr.players {
                if p.entity_id == m.rider_entity_id {
                    if !p.online || !p.alive || p.riding_entity_id != m.id || !m.alive {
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
