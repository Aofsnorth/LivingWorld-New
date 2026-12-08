// Vanilla Java 26.3 redstone device & container I/O helpers (acyclic leaf below propagate/ticks/interact).
//
// Public invariants:
// - Fixed vanilla device timings: `DISPENSER_TRIGGER_DELAY = 4`t, `LAMP_TURNOFF_DELAY = 4`t (0t turn-on),
//   `TNT_REDSTONE_FUSE_TICKS = 80`t, `NOTE_BLOCK_PITCH_COUNT = 25` (`0..24`).
// - Zero hardcoded raw block IDs: all classifiers query `blocks::append_name`.
namespace redstone;

import std;
import gameplay.blocks;
import gameplay.combat;
import gameplay.item;
import gameplay.container;
import world.chunk;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;

// Vanilla Java 26.3 redstone device timing & fuse constants
const DISPENSER_TRIGGER_DELAY: i64 = 4;  // 4 game ticks (2 redstone ticks)
const LAMP_TURNOFF_DELAY:      i64 = 4;  // 4 game ticks turn-off delay; instant (0t) turn-on
const TNT_REDSTONE_FUSE_TICKS: i32 = 80; // 4.0s default redstone ignition fuse at 20 Hz
const NOTE_BLOCK_PITCH_COUNT:  i32 = 25; // 25 pitches: 0..24

struct DispenserInventory {
    slots: item::ItemStack[9] = [item::ItemStack {}; 9],
}

struct DispenseResult {
    fired:                    bool = false,
    is_dropper:               bool = false,
    slot:                     i32  = -1,
    item_id:                  u16  = 0,
    durability:               i16  = 0,
    target_x:                 i32  = 0,
    target_y:                 i32  = 0,
    target_z:                 i32  = 0,
    transferred_to_container: bool = false,
    dim:                      i32  = 0,
}

struct TntIgnition {
    ignited:    bool = false,
    x:          i32  = 0,
    y:          i32  = 0,
    z:          i32  = 0,
    fuse_ticks: i32  = 0,
    dim:        i32  = 0,
}

struct NoteBlockTrigger {
    played:     bool     = false,
    note:       i32      = 0,
    instrument: u8[..32] = "",
}

// --- Device Block Classifiers (zero hardcoded raw block IDs) -----------------------

fn str_has_prefix(s: const u8[:], p: const u8[:]) -> bool {
    if s.len < p.len { return false; }
    return s[..p.len] == p;
}

checkfree fn str_has_suffix(s: const u8[:], suf: const u8[:]) -> bool {
    if s.len < suf.len { return false; }
    let start = s.len - suf.len;
    if start < 0 || start > s.len { return false; }
    return s[start..] == suf;
}

fn is_dispenser(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:dispenser";
}

fn is_dropper(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:dropper";
}

fn is_dispenser_or_dropper(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:dispenser" || name == "minecraft:dropper";
}

fn is_hopper(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:hopper";
}

fn is_redstone_lamp(id: u16) -> bool {
    return id == blocks::REDSTONE_LAMP || id == blocks::REDSTONE_LAMP_LIT;
}

fn is_copper_bulb(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "copper_bulb");
}

fn is_note_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:note_block";
}

fn is_iron_door(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:iron_door";
}

fn is_iron_trapdoor(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:iron_trapdoor";
}

fn is_tnt(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:tnt";
}

// Copper Bulb comparator analog output: 15 when lit=true, 0 when lit=false (all 8 variants).
fn copper_bulb_comparator_signal(id: u16) -> u8 {
    if !is_copper_bulb(id) { return 0; }
    return if get_prop_bool(id, "lit") { 15 } else { 0 };
}

// Hopper 5-slot container fullness comparator signal (0..15).
fn comparator_hopper_signal(h: container::HopperData&) -> u8 {
    var sum: f64 = 0.0;
    var has_any = false;
    for s in 5 {
        let st = h.slots[s];
        if !item::is_empty(st) {
            has_any = true;
            let max_s = item::props(st.item_id).max_stack;
            let denom: f64 = if max_s > 0 { max_s } else { 64.0 };
            sum += st.count / denom;
        }
    }
    if !has_any { return 0; }
    let sig = ((sum / 5.0) * 14.0) as i32 + 1;
    return if sig > 15 { 15 } else { sig as u8 };
}

// --- Java 26.3 Redstone Device & Container I/O Semantics ---------------------------

// 1. Dispenser / Dropper: rising-edge trigger (4-tick delay), quasi-connectivity,
//    and uniform random non-empty slot selection (reservoir sampling over 9 slots).
//    (Uses `in_dim_y_bounds` from `world.redstone.power`.)

// Returns true if (x, y, z) receives direct/conducted power OR quasi-connectivity power
// at (x, y + 1, z), matching Java 26.3 DispenserBlock/DropperBlock hasNeighborSignal.
fn is_qc_powered_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !in_dim_y_bounds(dim, y) { return false; }
    if get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0 { return true; }
    if combat::is_bedrock_mechanics() { return false; }
    if !in_dim_y_bounds(dim, y + 1) { return false; }
    return get_power_into_component_dim(w, dim, x, y + 1, z, DIR_NONE) > 0;
}

fn is_qc_powered(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_qc_powered_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Updates dispenser/dropper `triggered` state on rising/falling redstone edge (with QC).
// On rising edge, schedules a 4-tick delayed TICK_KIND_REDSTONE execution and returns true.
fn update_dispenser_or_dropper_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !in_dim_y_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_dispenser_or_dropper(cur) { return false; }

    let powered = is_qc_powered_dim(w, dim, x, y, z);
    let was_triggered = get_prop_bool(cur, "triggered");
    if powered && !was_triggered {
        let next, ok = set_bool_prop(cur, "triggered", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
        }
        world::schedule_tick(w, dim, x, y, z, DISPENSER_TRIGGER_DELAY, world::TICK_KIND_REDSTONE, 0);
        return true;
    }
    if !powered && was_triggered {
        let next, ok = set_bool_prop(cur, "triggered", false);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
        }
    }
    return false;
}

fn update_dispenser_or_dropper(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return update_dispenser_or_dropper_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Vanilla DispenserBlockEntity.getRandomSlot reservoir sampling over 9 slots.
// Returns selected slot index (0..8), or -1 if all 9 slots are empty.
fn select_random_non_empty_slot(inv: DispenserInventory&, rng_state: u64&) -> i32 {
    var selected: i32 = -1;
    var seen:     u64 = 1;
    for i in 9 {
        if !item::is_empty(inv.slots[i]) {
            rng_state = rng_state * 6364136223846793005 + 1442695040888963407;
            let roll = (rng_state >> 16) % seen;
            if roll == 0 {
                selected = i as i32;
            }
            seen++;
        }
    }
    return selected;
}

// Executes the 4-tick delayed dispense/drop action for a dispenser or dropper at (x, y, z).
// Dropper facing a container (chest, hopper, or dispenser/dropper) inserts 1 item into it
// (preserving potion metadata and keeping the item if full); otherwise ejects 1 item.
fn execute_dispenser_or_dropper_tick_dim(
    w:         world::World&,
    dim:       i32,
    cstore:    container::Store&,
    x:         i32,
    y:         i32,
    z:         i32,
    inv:       DispenserInventory&,
    rng_state: u64&,
) -> DispenseResult {
    var res = DispenseResult { dim: dim };
    if !in_dim_y_bounds(dim, y) { return res; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_dispenser_or_dropper(cur) { return res; }

    let is_drop = is_dropper(cur);
    res.is_dropper = is_drop;

    let slot = select_random_non_empty_slot(inv, rng_state);
    if slot < 0 || slot >= 9 { return res; }

    let st = inv.slots[slot];
    let f = get_facing(cur);
    if f == DIR_NONE { return res; }
    let tx = x + dir_dx(f);
    let ty = y + dir_dy(f);
    let tz = z + dir_dz(f);
    res.slot = slot;
    res.item_id = st.item_id;
    res.durability = st.durability;
    res.target_x = tx;
    res.target_y = ty;
    res.target_z = tz;

    if is_drop && in_dim_y_bounds(dim, ty) {
        let one = item::ItemStack {
            item_id:    st.item_id,
            count:      1,
            durability: st.durability,
            potion_id:  st.potion_id,
        };
        let cid = container::find_chest_dim(cstore, dim, tx, ty, tz);
        if cid >= 0 {
            if container::chest_insert_stack(cstore, cid, one) > 0 {
                return res; // Target container full: keep item in dropper, do not eject
            }
            if st.count <= 1 {
                inv.slots[slot] = item::empty_stack();
            } else {
                inv.slots[slot].count--;
            }
            res.fired = true;
            res.transferred_to_container = true;
            return res;
        }
        let hid = container::find_hopper_dim(cstore, dim, tx, ty, tz);
        if hid >= 0 {
            if container::hopper_insert_stack(cstore, hid, one) > 0 {
                return res;
            }
            if st.count <= 1 {
                inv.slots[slot] = item::empty_stack();
            } else {
                inv.slots[slot].count--;
            }
            res.fired = true;
            res.transferred_to_container = true;
            return res;
        }
        let did = container::find_dispenser_dim(cstore, dim, tx, ty, tz);
        if did >= 0 {
            if container::dispenser_insert_stack(cstore, did, one) > 0 {
                return res;
            }
            if st.count <= 1 {
                inv.slots[slot] = item::empty_stack();
            } else {
                inv.slots[slot].count--;
            }
            res.fired = true;
            res.transferred_to_container = true;
            return res;
        }
    }

    if st.count <= 1 {
        inv.slots[slot] = item::empty_stack();
    } else {
        inv.slots[slot].count--;
    }
    res.fired = true;
    return res;
}

fn execute_dispenser_or_dropper_tick(
    w:         world::World&,
    cstore:    container::Store&,
    x:         i32,
    y:         i32,
    z:         i32,
    inv:       DispenserInventory&,
    rng_state: u64&,
) -> DispenseResult {
    return execute_dispenser_or_dropper_tick_dim(w, world::DIM_OVERWORLD, cstore, x, y, z, inv, rng_state);
}

// 2. Hopper: redstone-lock when powered (`enabled=false` + `h.locked=true`) & 8-tick transfer cooldown.

// Synchronizes hopper `enabled` blockstate against redstone power at (x, y, z).
// Returns true if the hopper blockstate changed.
fn update_hopper_blockstate_lock_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !in_dim_y_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_hopper(cur) { return false; }

    let powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
    let want_enabled = !powered;
    if want_enabled != get_prop_bool(cur, "enabled") {
        let next, ok = set_bool_prop(cur, "enabled", want_enabled);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
    }
    return false;
}

fn update_hopper_blockstate_lock(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return update_hopper_blockstate_lock_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Synchronizes hopper `enabled` blockstate and `h.locked` against redstone power at (x, y, z).
// Returns true if the hopper blockstate changed.
fn update_hopper_redstone_lock_dim(
    w:   world::World&,
    dim: i32,
    x:   i32,
    y:   i32,
    z:   i32,
    h:   container::HopperData&,
) -> bool {
    if !in_dim_y_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_hopper(cur) || h.dim != dim { return false; }

    let powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
    h.locked = powered;
    let want_enabled = !powered;
    if want_enabled != get_prop_bool(cur, "enabled") {
        let next, ok = set_bool_prop(cur, "enabled", want_enabled);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
    }
    return false;
}

fn update_hopper_redstone_lock(
    w: world::World&,
    x: i32,
    y: i32,
    z: i32,
    h: container::HopperData&,
) -> bool {
    return update_hopper_redstone_lock_dim(w, world::DIM_OVERWORLD, x, y, z, h);
}

// Advances a hopper by 1 tick: updates redstone lock, routes push/pull across chests,
// hoppers, dispensers/droppers, and furnaces, and enforces vanilla's 8-tick transfer cooldown.
fn tick_hopper_with_redstone_dim(
    w:      world::World&,
    dim:    i32,
    cstore: container::Store&,
    x:      i32,
    y:      i32,
    z:      i32,
    h:      container::HopperData&,
) -> i32 {
    if !in_dim_y_bounds(dim, y) { return 0; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_hopper(cur) || h.dim != dim { return 0; }

    let _ = update_hopper_redstone_lock_dim(w, dim, x, y, z, h);
    if !h.active { return 0; }
    if h.cooldown_ticks > 0 {
        h.cooldown_ticks--;
    }
    if h.locked || h.cooldown_ticks > 0 { return 0; }

    var moved: i32 = 0;

    // 1. Push 1 item into target container in facing direction (down or horizontal).
    let f = get_facing(cur);
    if f != DIR_NONE && f != DIR_UP {
        let dx = x + dir_dx(f);
        let dy = y + dir_dy(f);
        let dz = z + dir_dz(f);
        if in_dim_y_bounds(dim, dy) {
            let dst_chest = container::find_chest_dim(cstore, dim, dx, dy, dz);
            if dst_chest >= 0 {
                if container::hopper_push_to_chest(cstore, h, dst_chest) {
                    moved++;
                }
            } else {
                let dst_hopper = container::find_hopper_dim(cstore, dim, dx, dy, dz);
                if dst_hopper >= 0 {
                    let self_idx = container::find_hopper_dim(cstore, dim, x, y, z);
                    let dst_already_ticked = self_idx >= 0 && dst_hopper < self_idx;
                    if container::hopper_push_to_hopper_ref(cstore, h, dst_hopper, dst_already_ticked) {
                        moved++;
                    }
                } else {
                    let dst_disp = container::find_dispenser_dim(cstore, dim, dx, dy, dz);
                    if dst_disp >= 0 {
                        if container::hopper_push_to_dispenser(cstore, h, dst_disp) {
                            moved++;
                        }
                    } else {
                        let dst_furn = container::find_furnace_dim(cstore, dim, dx, dy, dz);
                        if dst_furn >= 0 {
                            let from_side = f != DIR_DOWN;
                            if container::hopper_push_to_furnace(cstore, h, dst_furn, from_side) {
                                moved++;
                            }
                        }
                    }
                }
            }
        }
    }

    // 2. Pull 1 item from source container directly above (x, y + 1, z).
    if in_dim_y_bounds(dim, y + 1) {
        let src_chest = container::find_chest_dim(cstore, dim, x, y + 1, z);
        if src_chest >= 0 {
            if container::hopper_pull_from_chest(cstore, h, src_chest) {
                moved++;
            }
        } else {
            let src_hopper = container::find_hopper_dim(cstore, dim, x, y + 1, z);
            if src_hopper >= 0 {
                if container::hopper_pull_from_hopper_ref(cstore, h, src_hopper) {
                    moved++;
                }
            } else {
                let src_disp = container::find_dispenser_dim(cstore, dim, x, y + 1, z);
                if src_disp >= 0 {
                    if container::hopper_pull_from_dispenser(cstore, h, src_disp) {
                        moved++;
                    }
                } else {
                    let src_furn = container::find_furnace_dim(cstore, dim, x, y + 1, z);
                    if src_furn >= 0 {
                        if container::hopper_pull_from_furnace(cstore, h, src_furn) {
                            moved++;
                        }
                    }
                }
            }
        }
    }

    if moved > 0 {
        h.cooldown_ticks = container::HOPPER_TRANSFER_COOLDOWN;
    }
    return moved;
}

fn tick_hopper_with_redstone(
    w:      world::World&,
    cstore: container::Store&,
    x:      i32,
    y:      i32,
    z:      i32,
    h:      container::HopperData&,
) -> i32 {
    return tick_hopper_with_redstone_dim(w, world::DIM_OVERWORLD, cstore, x, y, z, h);
}

// 3. Redstone Lamp: instant turn-on (0t), 4-tick turn-off delay.

// Evaluates a redstone lamp at (x, y, z).
// Turns ON immediately when powered; schedules a 4-tick delayed turn-off when unpowered.
// Returns true if the lamp changed state immediately (i.e. turned ON).
fn update_redstone_lamp_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !in_dim_y_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_redstone_lamp(cur) { return false; }

    let powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
    if cur == blocks::REDSTONE_LAMP && powered {
        world::set_block_dim(w, dim, x, y, z, blocks::REDSTONE_LAMP_LIT);
        let _ = notify_observers_dim(w, dim, x, y, z);
        return true;
    }
    if cur == blocks::REDSTONE_LAMP_LIT && !powered {
        world::schedule_tick(w, dim, x, y, z, LAMP_TURNOFF_DELAY, world::TICK_KIND_REDSTONE, 0);
    }
    return false;
}

fn update_redstone_lamp(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return update_redstone_lamp_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Scheduled 4-tick turn-off handler for a redstone lamp.
// Turns OFF only if still unpowered; stays LIT if power returned within the 4-tick window.
fn tick_redstone_lamp(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !in_dim_y_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if cur != blocks::REDSTONE_LAMP_LIT { return false; }
    if get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0 { return false; }

    world::set_block_dim(w, dim, x, y, z, blocks::REDSTONE_LAMP);
    let _ = notify_observers_dim(w, dim, x, y, z);
    return true;
}

// 4. TNT ignition via redstone (80-tick fuse).

// Checks if TNT at (x, y, z) is powered by redstone. If so, clears the TNT block to air,
// notifies observers, and returns a TntIgnition record with Java 26.3's 80-tick fuse.
fn check_tnt_redstone_ignition_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> TntIgnition {
    var res = TntIgnition { dim: dim };
    if !in_dim_y_bounds(dim, y) { return res; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_tnt(cur) { return res; }

    var powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
    if !powered {
        for d in 6 {
            let dir = d as u8;
            let ny = y + dir_dy(dir);
            if !in_dim_y_bounds(dim, ny) { continue; }
            let nb = world::get_block_dim(w, dim, x + dir_dx(dir), ny, z + dir_dz(dir));
            if is_redstone_wire(nb) && wire_power_of(nb) > 0 && wire_points_to(nb, dir_opposite(dir)) {
                powered = true;
                break;
            }
        }
    }
    if !powered { return res; }

    world::set_block_dim(w, dim, x, y, z, blocks::AIR);
    let _ = notify_observers_dim(w, dim, x, y, z);
    res.ignited = true;
    res.x = x;
    res.y = y;
    res.z = z;
    res.fuse_ticks = TNT_REDSTONE_FUSE_TICKS;
    res.dim = dim;
    return res;
}

fn check_tnt_redstone_ignition(w: world::World&, x: i32, y: i32, z: i32) -> TntIgnition {
    return check_tnt_redstone_ignition_dim(w, world::DIM_OVERWORLD, x, y, z);
}
