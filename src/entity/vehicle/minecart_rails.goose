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

const MINECART_GRAVITY:            f64 = 0.04;
const MINECART_GRAVITY_WATER:      f64 = 0.005;
const MINECART_MAX_SPEED:          f64 = 0.4; // 8.0 m/s default (OldMinecartBehavior.getMaxSpeed)
const MINECART_MAX_SPEED_WATER:    f64 = 0.2; // 4.0 m/s in water / waterlogged rail
const MINECART_SLOPE_ACCEL:        f64 = 0.0078125;
const MINECART_SLOPE_ACCEL_WATER:  f64 = 0.005;
const MINECART_POWERED_ACCEL:      f64 = 0.06;
const MINECART_BRAKE_FACTOR:       f64 = 0.5;
const MINECART_RAIL_DRAG_EMPTY:    f64 = 0.96;
const MINECART_RAIL_DRAG_RIDER:    f64 = 0.997;
const MINECART_GROUND_DRAG:        f64 = 0.5;
const MINECART_AIR_DRAG:           f64 = 0.95;
const MINECART_BREAK_DAMAGE:       f32 = 40.0;
const MINECART_FLAT_Y_OFFSET:      f64 = 0.0625;
const MINECART_SLOPE_Y_OFFSET:     f64 = 0.5;
const MINECART_TNT_FUSE_TICKS:     i32 = 80;
const DETECTOR_RAIL_RELEASE_TICKS: i32 = 20;
const VOID_Y:                      f64 = -64.0;

// Vanilla Entity.checkBelowWorld(): discard at minY - 64 (-128 Overworld, -64 Nether/End).
fn void_y_for_dim(dim: i32) -> f64 {
    if dim == world::DIM_OVERWORLD { return -128.0; }
    return VOID_Y;
}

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
    dim:                  i32          = 0,
    hopper_enabled:       bool         = true,
    tnt_primed:           bool         = false,
    tnt_fuse_ticks:       i32          = -1,
    on_detector_rail:     bool         = false,
    detector_dim:         i32          = 0,
    detector_x:           i32          = 0,
    detector_y:           i32          = 0,
    detector_z:           i32          = 0,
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
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            let pos = i + j;
            if pos >= hay.len || hay[pos] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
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

fn str_find_sub(hay: const u8[:], needle: const u8[:]) -> i64 {
    if needle.len == 0 || hay.len < needle.len { return -1; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return i; }
        i++;
    }
    return -1;
}

fn is_powered_rail_state(block_state: u16) -> bool {
    if blocks::is_air_like(block_state) { return false; }
    g_mc_name_buf.clear();
    blocks::append_name(block_state, g_mc_name_buf);
    return g_mc_name_buf == "minecraft:powered_rail";
}

fn is_detector_rail_state(block_state: u16) -> bool {
    if blocks::is_air_like(block_state) { return false; }
    g_mc_name_buf.clear();
    blocks::append_name(block_state, g_mc_name_buf);
    return g_mc_name_buf == "minecraft:detector_rail";
}

fn is_activator_rail_state(block_state: u16) -> bool {
    if blocks::is_air_like(block_state) { return false; }
    g_mc_name_buf.clear();
    blocks::append_name(block_state, g_mc_name_buf);
    return g_mc_name_buf == "minecraft:activator_rail";
}

fn is_rail_powered(block_state: u16) -> bool {
    if !is_rail_state(block_state) { return false; }
    g_mc_state_buf.clear();
    blocks::append_canonical_state(block_state, g_mc_state_buf);
    return str_has_sub(g_mc_state_buf, "powered=true");
}

fn is_powered_rail_powered(block_state: u16) -> bool {
    return is_powered_rail_state(block_state) && is_rail_powered(block_state);
}

fn set_rail_powered_state(block_state: u16, powered: bool) -> u16, bool {
    if !is_rail_state(block_state) { return block_state, false; }
    var st: u8[>..] = [];
    blocks::append_canonical_state(block_state, st);
    let from_pat: const u8[:] = if powered { "powered=false" } else { "powered=true" };
    let to_pat:   const u8[:] = if powered { "powered=true" } else { "powered=false" };
    if str_has_sub(st, to_pat) {
        return block_state, true;
    }
    let pos = str_find_sub(st, from_pat);
    if pos < 0 { return block_state, false; }
    var out: u8[>..] = [];
    for i in pos { out.push(st[i]); }
    for ch in to_pat { out.push(ch); }
    var k = pos + from_pat.len;
    while k < st.len {
        out.push(st[k]);
        k++;
    }
    let nid = blocks::id_by_state_str(out);
    if nid < 0 || nid > 65535 { return block_state, false; }
    return nid as u16, true;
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

fn find_by_id_dim(store: Store&, dim: i32, entity_id: i32) -> i64 {
    for i in store.items.len {
        if store.items[i].alive && store.items[i].dim == dim && store.items[i].id == entity_id {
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

// Place a minecart on a rail block at (bx, by, bz) in the given dimension. Returns spawned entity_id or -1 if not a rail.
fn place_on_rail_dim(
    store:     Store&,
    w:         world::World&,
    dim:       i32,
    bx:        i32,
    by:        i32,
    bz:        i32,
    item_name: const u8[:],
) -> i32 {
    if !is_minecart_item(item_name) { return -1; }
    let blk = world::get_block_dim(w, dim, bx, by, bz);
    if !is_rail_state(blk) { return -1; }

    let shape = rail_shape_from_state(blk);
    let kind = kind_from_item_name(item_name);
    var cand = if store.next_id < 80000 || store.next_id > 89999 { 80000 } else { store.next_id };
    var eid: i32 = -1;
    for _ in 10000 {
        if find_by_id(store, cand) < 0 {
            eid = cand;
            break;
        }
        cand++;
        if cand > 89999 {
            cand = 80000;
        }
    }
    if eid < 0 { return -1; }
    store.next_id = if eid >= 89999 { 80000 } else { eid + 1 };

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
        dim:             dim,
    });
    return eid;
}

// Place a minecart on a rail block at (bx, by, bz) in Overworld. Returns spawned entity_id or -1 if not a rail.
fn place_on_rail(
    store:     Store&,
    w:         world::World&,
    bx:        i32,
    by:        i32,
    bz:        i32,
    item_name: const u8[:],
) -> i32 {
    return place_on_rail_dim(store, w, world::DIM_OVERWORLD, bx, by, bz, item_name);
}

fn is_hazard_dismount_block(blk: u16) -> bool {
    if blocks::is_lava(blk) { return true; }
    if blocks::is_air_like(blk) { return false; }
    g_mc_name_buf.clear();
    blocks::append_name(blk, g_mc_name_buf);
    return g_mc_name_buf == "minecraft:fire"
        || g_mc_name_buf == "minecraft:soul_fire"
        || g_mc_name_buf == "minecraft:campfire"
        || g_mc_name_buf == "minecraft:soul_campfire"
        || g_mc_name_buf == "minecraft:magma_block"
        || g_mc_name_buf == "minecraft:cactus"
        || g_mc_name_buf == "minecraft:sweet_berry_bush"
        || g_mc_name_buf == "minecraft:wither_rose"
        || g_mc_name_buf == "minecraft:powder_snow";
}

fn is_safe_dismount_column(w: world::World&, dim: i32, bx: i32, by: i32, bz: i32) -> bool {
    let floor_blk = world::get_block_dim(w, dim, bx, by - 1, bz);
    if !blocks::is_solid(floor_blk) || is_hazard_dismount_block(floor_blk) { return false; }
    let feet_blk = world::get_block_dim(w, dim, bx, by, bz);
    if blocks::is_solid(feet_blk) || is_hazard_dismount_block(feet_blk) { return false; }
    let head_blk = world::get_block_dim(w, dim, bx, by + 1, bz);
    if blocks::is_solid(head_blk) || is_hazard_dismount_block(head_blk) { return false; }
    return true;
}

// Vanilla DismountHelper-style safe dismount search: checks cardinal then diagonal adjacent
// columns across dy = {0, +1, -1}, then the vehicle column at dy = {0, +1, +2}.
fn find_safe_dismount_pos(w: world::World&, dim: i32, vx: f64, vy: f64, vz: f64) -> f64, f64, f64 {
    if !is_finite(vx) || !is_finite(vy) || !is_finite(vz) {
        return 0.5, 65.0, 0.5;
    }
    let safe_vx = if vx < -30000000.0 { -30000000.0 } else if vx > 30000000.0 { 30000000.0 } else { vx };
    let safe_vy = if vy < -30000000.0 { -30000000.0 } else if vy > 30000000.0 { 30000000.0 } else { vy };
    let safe_vz = if vz < -30000000.0 { -30000000.0 } else if vz > 30000000.0 { 30000000.0 } else { vz };
    let cx = floor(safe_vx) as i32;
    let cy = floor(safe_vy) as i32;
    let cz = floor(safe_vz) as i32;
    for d in 3 {
        let dy: i32 = match d {
            0 => 0,
            1 => 1,
            _ => -1,
        };
        let ty = cy + dy;
        for dir in 8 {
            let ox: i32 = match dir {
                0 => 1,
                1 => -1,
                2 => 0,
                3 => 0,
                4 => 1,
                5 => 1,
                6 => -1,
                _ => -1,
            };
            let oz: i32 = match dir {
                0 => 0,
                1 => 0,
                2 => 1,
                3 => -1,
                4 => 1,
                5 => -1,
                6 => 1,
                _ => -1,
            };
            let tx = cx + ox;
            let tz = cz + oz;
            if is_safe_dismount_column(w, dim, tx, ty, tz) {
                return tx + 0.5, ty, tz + 0.5;
            }
        }
    }
    for cdy in 3 {
        let ty = cy + (cdy as i32);
        if is_safe_dismount_column(w, dim, cx, ty, cz) {
            return cx + 0.5, ty, cz + 0.5;
        }
    }
    if blocks::is_solid(world::get_block_dim(w, dim, cx, cy, cz)) {
        return safe_vx, cy + 1.0, safe_vz;
    }
    return safe_vx, safe_vy + 0.5, safe_vz;
}

// Mount a player into a regular minecart in the same dimension. Returns true on success.
fn mount_player(store: Store&, cart_id: i32, p: player::Player&) -> bool {
    if p.entity_id <= 0 || !p.alive || !is_finite(p.health) || p.health <= 0.0 || p.gamemode == 3 || p.sneaking {
        return false;
    }
    let idx = find_by_id(store, cart_id);
    if idx < 0 || idx >= store.items.len { return false; }
    if store.items[idx].dim != p.dim { return false; }
    if !is_finite(store.items[idx].x) || !is_finite(store.items[idx].y) || !is_finite(store.items[idx].z) {
        return false;
    }
    let is_regular = match store.items[idx].kind {
        Regular => true,
        _ => false,
    };
    if !is_regular || store.items[idx].rider_entity_id > 0 { return false; }

    // Prevent ghost double-mounting: release prior minecart in this store, or reject if riding another vehicle type.
    if p.riding_entity_id > 0 && p.riding_entity_id != cart_id {
        if dismount_player(store, p) < 0 {
            return false;
        }
    }

    let cart .= store.items[idx];
    cart.rider_entity_id = p.entity_id;
    cart.rider_dirty = true;
    p.riding_entity_id = cart_id;
    p.x = cart.x;
    p.y = cart.y;
    p.z = cart.z;
    p.fall_distance = 0.0;
    return true;
}

// Dismount a player from their currently ridden minecart. Returns dismounted cart_id or -1.
fn dismount_player(store: Store&, p: player::Player&) -> i32 {
    let vid = p.riding_entity_id;
    if vid <= 0 { return -1; }
    let idx = find_by_id(store, vid);
    if idx < 0 || idx >= store.items.len { return -1; }
    let cart .= store.items[idx];
    if cart.rider_entity_id == p.entity_id {
        cart.rider_entity_id = -1;
        cart.rider_dirty = true;
    }
    p.riding_entity_id = -1;
    if cart.dim == p.dim && is_finite(cart.y) {
        p.y = cart.y + 0.5;
        p.fall_distance = 0.0;
    }
    return vid;
}

// World-aware safe dismount placing the rider at a non-suffocating, non-hazardous column.
fn dismount_player_safe(store: Store&, w: world::World&, p: player::Player&) -> i32 {
    let vid = p.riding_entity_id;
    if vid <= 0 { return -1; }
    let idx = find_by_id(store, vid);
    if idx < 0 || idx >= store.items.len { return -1; }
    let cx = store.items[idx].x;
    let cy = store.items[idx].y;
    let cz = store.items[idx].z;
    let cdim = store.items[idx].dim;
    let cart .= store.items[idx];
    if cart.rider_entity_id == p.entity_id {
        cart.rider_entity_id = -1;
        cart.rider_dirty = true;
    }
    p.riding_entity_id = -1;
    if cdim == p.dim {
        if is_finite(cx) && is_finite(cy) && is_finite(cz) {
            let sx, sy, sz = find_safe_dismount_pos(w, cdim, cx, cy, cz);
            p.x = sx;
            p.y = sy;
            p.z = sz;
        }
        p.fall_distance = 0.0;
    }
    return vid;
}

// Apply player forward/backward propulsion nudge while riding a minecart.
fn nudge_from_rider(store: Store&, cart_id: i32, yaw_deg: f32, forward: bool, backward: bool) {
    if forward == backward || !is_finite(yaw_deg) { return; }
    let idx = find_by_id(store, cart_id);
    if idx < 0 || idx >= store.items.len { return; }
    let cart .= store.items[idx];
    if cart.rider_entity_id <= 0 { return; }
    let rad = yaw_deg * 0.017453292519943295;
    let dir: f64 = if forward { 1.0 } else { -1.0 };
    let ax = -sin(rad) * 0.015 * dir;
    let az = cos(rad) * 0.015 * dir;
    if !is_finite(ax) || !is_finite(az) { return; }
    if !is_finite(cart.vx) { cart.vx = 0.0; }
    if !is_finite(cart.vz) { cart.vz = 0.0; }
    cart.vx += ax;
    cart.vz += az;
}

// Dimension-guarded variant of nudge_from_rider: ignores carts in other dimensions.
fn nudge_from_rider_dim(store: Store&, dim: i32, cart_id: i32, yaw_deg: f32, forward: bool, backward: bool) {
    if find_by_id_dim(store, dim, cart_id) < 0 { return; }
    nudge_from_rider(store, cart_id, yaw_deg, forward, backward);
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
    if idx < 0 || idx >= store.items.len { return false, false; }
    let cart .= store.items[idx];

    if !is_finite(cart.hurt_damage) || cart.hurt_damage < 0.0 {
        cart.hurt_damage = 0.0;
    }
    let eff_dmg: f32 = if is_finite(damage) && damage > 0.0 {
        if damage >= MINECART_BREAK_DAMAGE { MINECART_BREAK_DAMAGE } else { damage * 10.0 }
    } else {
        10.0
    };
    cart.hurt_time = 10;
    cart.hurt_damage += eff_dmg;

    if creative || cart.hurt_damage >= MINECART_BREAK_DAMAGE {
        let rider_id = cart.rider_entity_id;
        if rider_id > 0 {
            for &p in pmgr.players {
                if p.entity_id == rider_id && p.riding_entity_id == cart_id {
                    p.riding_entity_id = -1;
                    if p.dim == cart.dim && is_finite(cart.y) {
                        p.y = cart.y + 0.5;
                        p.fall_distance = 0.0;
                    }
                }
            }
            cart.rider_entity_id = -1;
            cart.rider_dirty = true;
        }
        if !creative {
            let iname = kind_to_item_name(cart.kind);
            let iid = item::id_by_name(iname);
            if iid != item::ITEM_AIR && is_finite(cart.x) && is_finite(cart.y) && is_finite(cart.z) {
                let _ = drops::spawn_dim(
                    drop_store,
                    cart.dim,
                    cart.x,
                    cart.y + 0.35,
                    cart.z,
                    item::ItemStack { item_id: iid, count: 1 },
                );
            }
        }
        cart.alive = false;
        return true, true;
    }
    return true, false;
}

// Dimension-guarded variant of attack_minecart: ignores carts in other dimensions.
fn attack_minecart_dim(
    store:      Store&,
    dim:        i32,
    cart_id:    i32,
    damage:     f32,
    creative:   bool,
    drop_store: drops::Store&,
    pmgr:       player::Manager&,
) -> bool, bool {
    if find_by_id_dim(store, dim, cart_id) < 0 { return false, false; }
    return attack_minecart(store, cart_id, damage, creative, drop_store, pmgr);
}
