// Vanilla Java 26.3 redstone device & container I/O helpers (acyclic leaf below propagate/ticks/interact).
//
// Public invariants:
// - Acyclic leaf module below `propagate`, `ticks`, and `interact`; `note_block_instrument_from_below` defaults
//   air/unrecognized blocks to `"harp"`.
namespace redstone;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import gameplay.crafting;
import world.chunk;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;

// Vanilla Java 26.3 redstone device timing & fuse constants
import world.redstone.devices_io;

fn device_y_in_bounds(dim: i32, y: i32) -> bool {
    return y >= chunk::dim_min_y(dim) && y <= chunk::dim_max_y(dim);
}

fn note_block_instrument_from_below(below_id: u16) -> const u8[:] {
    if blocks::is_air_like(below_id) { return "harp"; }
    var bn: u8[>..] = [];
    blocks::append_name(below_id, bn);
    if bn == "minecraft:gold_block" { return "bell"; }
    if bn == "minecraft:clay" || bn == "minecraft:honeycomb_block" || str_has_prefix(bn, "minecraft:infested_") {
        return "flute";
    }
    if bn == "minecraft:packed_ice" { return "chime"; }
    if str_has_suffix(bn, "_wool") { return "guitar"; }
    if bn == "minecraft:bone_block" { return "xylophone"; }
    if bn == "minecraft:iron_block" { return "iron_xylophone"; }
    if bn == "minecraft:soul_sand" { return "cow_bell"; }
    if bn == "minecraft:pumpkin" { return "didgeridoo"; }
    if bn == "minecraft:emerald_block" { return "bit"; }
    if bn == "minecraft:hay_block" { return "banjo"; }
    if bn == "minecraft:glowstone" { return "pling"; }
    if bn == "minecraft:sand" || bn == "minecraft:red_sand" || bn == "minecraft:gravel"
        || str_has_suffix(bn, "_concrete_powder") {
        return "snare";
    }
    if bn == "minecraft:glass"
        || str_has_suffix(bn, "_glass")
        || bn == "minecraft:glass_pane"
        || str_has_suffix(bn, "_glass_pane")
        || bn == "minecraft:sea_lantern"
        || bn == "minecraft:beacon" {
        return "hat";
    }
    if str_has_suffix(bn, "_planks")
        || str_has_suffix(bn, "_log")
        || str_has_suffix(bn, "_wood")
        || str_has_suffix(bn, "_fence")
        || str_has_suffix(bn, "_fence_gate")
        || bn == "minecraft:crafting_table"
        || bn == "minecraft:bookshelf"
        || bn == "minecraft:chiseled_bookshelf"
        || bn == "minecraft:chest"
        || bn == "minecraft:trapped_chest"
        || bn == "minecraft:barrel"
        || bn == "minecraft:jukebox"
        || bn == "minecraft:note_block"
        || bn == "minecraft:campfire"
        || bn == "minecraft:soul_campfire"
        || bn == "minecraft:lectern"
        || bn == "minecraft:composter"
        || bn == "minecraft:beehive"
        || bn == "minecraft:bee_nest" {
        return "bass";
    }
    if bn == "minecraft:stone"
        || bn == "minecraft:cobblestone"
        || bn == "minecraft:deepslate"
        || bn == "minecraft:cobbled_deepslate"
        || bn == "minecraft:granite"
        || bn == "minecraft:diorite"
        || bn == "minecraft:andesite"
        || bn == "minecraft:obsidian"
        || bn == "minecraft:bedrock"
        || bn == "minecraft:netherrack"
        || bn == "minecraft:blackstone"
        || bn == "minecraft:basalt"
        || bn == "minecraft:tuff"
        || bn == "minecraft:calcite"
        || bn == "minecraft:end_stone"
        || bn == "minecraft:furnace"
        || bn == "minecraft:blast_furnace"
        || bn == "minecraft:smoker"
        || bn == "minecraft:dispenser"
        || bn == "minecraft:dropper"
        || bn == "minecraft:observer"
        || str_has_suffix(bn, "_bricks")
        || str_has_suffix(bn, "_ore")
        || str_has_suffix(bn, "_terracotta")
        || str_has_suffix(bn, "_concrete")
        || str_has_suffix(bn, "_sandstone") {
        return "basedrum";
    }
    return "harp";
}

// Updates note block `instrument` (from block below) and `powered` state on redstone/neighbor change.
// Plays on rising edge ONLY when the block directly above (x, y + 1, z) is air-like.
fn update_note_block_redstone_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> NoteBlockTrigger {
    var res = NoteBlockTrigger {};
    if !device_y_in_bounds(dim, y) { return res; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_note_block(cur) { return res; }

    let want_powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
    let was_powered = get_prop_bool(cur, "powered");
    let below_id = if device_y_in_bounds(dim, y - 1) {
        world::get_block_dim(w, dim, x, y - 1, z)
    } else {
        blocks::AIR
    };
    let inst = note_block_instrument_from_below(below_id);

    var updated = cur;
    let s1, ok1 = set_prop_str(updated, "instrument", inst);
    if ok1 { updated = s1; }
    if want_powered != was_powered {
        let s2, ok2 = set_bool_prop(updated, "powered", want_powered);
        if ok2 { updated = s2; }
    }
    if updated != cur {
        world::set_block_dim(w, dim, x, y, z, updated);
        let _ = notify_observers_dim(w, dim, x, y, z);
    }

    res.note = get_prop_int(updated, "note", 0);
    for i in inst.len {
        if i < 32 { res.instrument.push(inst[i]); }
    }
    let above_air = !device_y_in_bounds(dim, y + 1)
        || blocks::is_air_like(world::get_block_dim(w, dim, x, y + 1, z));
    if want_powered && !was_powered && above_air {
        res.played = true;
    }
    return res;
}

fn update_note_block_redstone(w: world::World&, x: i32, y: i32, z: i32) -> NoteBlockTrigger {
    return update_note_block_redstone_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// 6 & 7. Iron door/trapdoor redstone-only opening & wooden/copper door/trapdoor/fence gate toggle.

// Edge-triggered redstone update for doors (both halves synced), trapdoors, and fence gates.
// Preserves manual hand-toggled `open` state on wooden/copper openables when redstone does not change.
fn update_openable_redstone_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !device_y_in_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if is_door(cur) {
        let powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
        var st: u8[>..] = [];
        blocks::append_canonical_state(cur, st);
        let other_y = if has_sub(st, "half=lower") { y + 1 } else { y - 1 };
        let other_in_bounds = device_y_in_bounds(dim, other_y);
        let other = if other_in_bounds { world::get_block_dim(w, dim, x, other_y, z) } else { blocks::AIR };
        let other_powered = other_in_bounds && is_door(other)
            && get_power_into_component_dim(w, dim, x, other_y, z, DIR_NONE) > 0;
        let want_powered = powered || other_powered;
        let cur_powered = get_prop_bool(cur, "powered");
        let other_cur_powered = is_door(other) && get_prop_bool(other, "powered");
        if want_powered == cur_powered && (!is_door(other) || want_powered == other_cur_powered) {
            return false;
        }
        var changed = false;
        var nb = cur;
        let p1, ok1 = set_bool_prop(nb, "powered", want_powered);
        if ok1 { nb = p1; }
        let p2, ok2 = set_bool_prop(nb, "open", want_powered);
        if ok2 { nb = p2; }
        if nb != cur {
            world::set_block_dim(w, dim, x, y, z, nb);
            let _ = notify_observers_dim(w, dim, x, y, z);
            changed = true;
        }
        if is_door(other) {
            var no = other;
            let o1, ook1 = set_bool_prop(no, "powered", want_powered);
            if ook1 { no = o1; }
            let o2, ook2 = set_bool_prop(no, "open", want_powered);
            if ook2 { no = o2; }
            if no != other {
                world::set_block_dim(w, dim, x, other_y, z, no);
                let _ = notify_observers_dim(w, dim, x, other_y, z);
                changed = true;
            }
        }
        return changed;
    }

    if is_trapdoor(cur) || is_fence_gate(cur) {
        let want_powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
        let cur_powered = get_prop_bool(cur, "powered");
        if want_powered == cur_powered { return false; }
        var nb = cur;
        let p1, ok1 = set_bool_prop(nb, "powered", want_powered);
        if ok1 { nb = p1; }
        let p2, ok2 = set_bool_prop(nb, "open", want_powered);
        if ok2 { nb = p2; }
        if nb != cur {
            world::set_block_dim(w, dim, x, y, z, nb);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
    }
    return false;
}

fn update_openable_redstone(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return update_openable_redstone_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// 8. Bell: ring strictly on redstone rising edge (`powered`: false -> true).

// Updates bell `powered` state and returns true ONLY on the rising edge (bell rings).
fn update_bell_redstone_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !device_y_in_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_bell(cur) { return false; }

    let want_powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
    let was_powered = get_prop_bool(cur, "powered");
    if want_powered != was_powered {
        let next, ok = set_bool_prop(cur, "powered", want_powered);
        if ok && next != cur {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
        }
        return want_powered && !was_powered;
    }
    return false;
}

fn update_bell_redstone(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return update_bell_redstone_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// 9. Copper Bulb: toggle `lit` on rising edge (T-flip-flop) + comparator signal 15 when lit.

// Updates a copper bulb (any oxidation/waxed variant) at (x, y, z).
// On rising edge (`powered`: false -> true), toggles `lit`; on falling edge, clears `powered`
// while preserving `lit`. Returns true if blockstate changed.
fn update_copper_bulb_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !device_y_in_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_copper_bulb(cur) { return false; }

    let want_powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
    let was_powered = get_prop_bool(cur, "powered");
    if want_powered == was_powered { return false; }

    var nb = cur;
    let p1, ok1 = set_bool_prop(nb, "powered", want_powered);
    if ok1 { nb = p1; }
    if want_powered && !was_powered {
        let was_lit = get_prop_bool(cur, "lit");
        let p2, ok2 = set_bool_prop(nb, "lit", !was_lit);
        if ok2 { nb = p2; }
    }
    if nb != cur {
        world::set_block_dim(w, dim, x, y, z, nb);
        let _ = notify_observers_dim(w, dim, x, y, z);
        return true;
    }
    return false;
}

fn update_copper_bulb(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return update_copper_bulb_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// 10. Crafter: redstone neighbor update (`triggered` state, 4-tick craft delay, no QC)
//     and automated crafting pulse via `crafting::crafter_pulse`.

const CRAFTER_TRIGGER_DELAY:        i64 = 4; // 4 game ticks (2 redstone ticks) craft delay
const CRAFTER_CRAFTING_RESET_DELAY: i64 = 6; // 6 game ticks to clear `crafting=true`

fn is_crafter(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:crafter";
}

// Updates a crafter block's `triggered` property on redstone neighbor change (direct/conducted
// signal only — vanilla CrafterBlock does not use quasi-connectivity).
// On rising edge (`triggered`: false -> true), schedules a 4-tick TICK_KIND_REDSTONE craft tick.
// Returns true if the blockstate changed.
fn update_crafter_redstone_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !device_y_in_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_crafter(cur) { return false; }

    let powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
    let was_triggered = get_prop_bool(cur, "triggered");
    if powered == was_triggered { return false; }

    let next, ok = set_bool_prop(cur, "triggered", powered);
    if ok && next != cur {
        world::set_block_dim(w, dim, x, y, z, next);
        let _ = notify_observers_dim(w, dim, x, y, z);
    }
    if powered && !was_triggered {
        world::schedule_tick(w, dim, x, y, z, CRAFTER_TRIGGER_DELAY, world::TICK_KIND_REDSTONE, 0);
    }
    return ok && next != cur;
}

fn update_crafter_redstone(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return update_crafter_redstone_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Updates a crafter block's `triggered`/`crafting` properties and invokes `crafting::crafter_pulse`
// on the rising edge of redstone power (rejecting cross-dimension `c.dim != dim`).
// Returns the crafted stack and whether crafting succeeded.
fn pulse_crafter_redstone_dim(
    w:   world::World&,
    dim: i32,
    x:   i32,
    y:   i32,
    z:   i32,
    c:   crafting::CrafterData&,
) -> item::ItemStack, bool {
    if !device_y_in_bounds(dim, y) || c.dim != dim { return item::empty_stack(), false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_crafter(cur) { return item::empty_stack(), false; }

    let powered = get_power_into_component_dim(w, dim, x, y, z, DIR_NONE) > 0;
    let was_triggered = get_prop_bool(cur, "triggered");
    let out, crafted = crafting::crafter_pulse(c, powered);

    var nb = cur;
    if powered != was_triggered {
        let s1, ok1 = set_bool_prop(nb, "triggered", powered);
        if ok1 { nb = s1; }
    }
    if crafted {
        let s2, ok2 = set_bool_prop(nb, "crafting", true);
        if ok2 { nb = s2; }
        world::schedule_tick(
            w, dim, x, y, z, CRAFTER_CRAFTING_RESET_DELAY, world::TICK_KIND_REDSTONE, 0);
    } else if !powered && get_prop_bool(nb, "crafting") {
        let s3, ok3 = set_bool_prop(nb, "crafting", false);
        if ok3 { nb = s3; }
    }
    if nb != cur {
        world::set_block_dim(w, dim, x, y, z, nb);
        let _ = notify_observers_dim(w, dim, x, y, z);
    }
    return out, crafted;
}

fn pulse_crafter_redstone(
    w: world::World&,
    x: i32,
    y: i32,
    z: i32,
    c: crafting::CrafterData&,
) -> item::ItemStack, bool {
    return pulse_crafter_redstone_dim(w, world::DIM_OVERWORLD, x, y, z, c);
}

// Dimension-aware crafter pulse that uses `crafting::crafter_pulse_eject_dim` to reject
// cross-dimension crafter states (`c.dim != dim`), insert/drop the crafted output, and
// surface container remainder drops (`remainder_drops[0..remainder_drop_n]`).
fn pulse_crafter_eject_redstone_dim(
    w:             world::World&,
    dim:           i32,
    x:             i32,
    y:             i32,
    z:             i32,
    c:             crafting::CrafterData&,
    powered:       bool,
    facing:        i32,
    has_container: bool,
    dst:           item::ItemStack[:],
) -> crafting::CrafterEjectResult {
    if !device_y_in_bounds(dim, y) || c.dim != dim { return crafting::CrafterEjectResult { dim: dim }; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_crafter(cur) { return crafting::CrafterEjectResult { dim: dim }; }

    let was_triggered = get_prop_bool(cur, "triggered");
    let res = crafting::crafter_pulse_eject_dim(c, powered, dim, x, y, z, facing, has_container, dst);

    var nb = cur;
    if powered != was_triggered {
        let s1, ok1 = set_bool_prop(nb, "triggered", powered);
        if ok1 { nb = s1; }
    }
    if res.crafted {
        let s2, ok2 = set_bool_prop(nb, "crafting", true);
        if ok2 { nb = s2; }
        world::schedule_tick(
            w, dim, x, y, z, CRAFTER_CRAFTING_RESET_DELAY, world::TICK_KIND_REDSTONE, 0);
    } else if !powered && get_prop_bool(nb, "crafting") {
        let s3, ok3 = set_bool_prop(nb, "crafting", false);
        if ok3 { nb = s3; }
    }
    if nb != cur {
        world::set_block_dim(w, dim, x, y, z, nb);
        let _ = notify_observers_dim(w, dim, x, y, z);
    }
    return res;
}

// Overworld wrapper computing direct redstone power automatically via `get_power_into_component`.
fn pulse_crafter_eject_redstone(
    w:             world::World&,
    x:             i32,
    y:             i32,
    z:             i32,
    c:             crafting::CrafterData&,
    facing:        i32,
    has_container: bool,
    dst:           item::ItemStack[:],
) -> crafting::CrafterEjectResult {
    if !device_y_in_bounds(world::DIM_OVERWORLD, y) {
        return crafting::CrafterEjectResult { dim: world::DIM_OVERWORLD };
    }
    let powered = get_power_into_component_dim(w, world::DIM_OVERWORLD, x, y, z, DIR_NONE) > 0;
    return pulse_crafter_eject_redstone_dim(
        w, world::DIM_OVERWORLD, x, y, z, c, powered, facing, has_container, dst);
}

// Clears `crafting=true` back to `crafting=false` when the 6-tick post-craft scheduled tick fires.
fn tick_crafter_reset_crafting(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !device_y_in_bounds(dim, y) { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_crafter(cur) || !get_prop_bool(cur, "crafting") { return false; }

    let next, ok = set_bool_prop(cur, "crafting", false);
    if ok && next != cur {
        world::set_block_dim(w, dim, x, y, z, next);
        let _ = notify_observers_dim(w, dim, x, y, z);
        return true;
    }
    return false;
}

// 11. Persistent Store-Backed Hopper & Dispenser Drivers (ICR-BP11-04).

// Synchronizes both hopper blockstate `enabled` and persistent `container::Store.hoppers`
// `locked` state at (x, y, z). Falls back to blockstate-only update when no HopperData exists.
fn sync_hopper_store_lock_dim(w: world::World&, dim: i32, cstore: container::Store&, x: i32, y: i32, z: i32) -> bool {
    if !device_y_in_bounds(dim, y) { return false; }
    let idx = container::find_hopper_dim(cstore, dim, x, y, z);
    if idx < 0 || idx >= cstore.hoppers.len {
        return update_hopper_blockstate_lock_dim(w, dim, x, y, z);
    }
    var h = cstore.hoppers[idx];
    let prev_locked = h.locked;
    let changed = update_hopper_redstone_lock_dim(w, dim, x, y, z, h);
    cstore.hoppers[idx] = h;
    if h.locked != prev_locked {
        cstore.dirty = true;
    }
    return changed;
}

fn sync_hopper_store_lock(w: world::World&, cstore: container::Store&, x: i32, y: i32, z: i32) -> bool {
    return sync_hopper_store_lock_dim(w, world::DIM_OVERWORLD, cstore, x, y, z);
}

// Advances all active persistent hoppers in `container::Store` by 1 tick with vanilla's
// redstone lock and 8-tick transfer cooldown. Returns total item transfers performed.
fn tick_all_hoppers_with_redstone_dim(w: world::World&, dim: i32, cstore: container::Store&) -> i32 {
    var total_moved: i32 = 0;
    for i in cstore.hoppers.len {
        if !cstore.hoppers[i].active || cstore.hoppers[i].dim != dim { continue; }
        let hx = cstore.hoppers[i].x;
        let hy = cstore.hoppers[i].y;
        let hz = cstore.hoppers[i].z;
        if !device_y_in_bounds(dim, hy) { continue; }
        if !is_hopper(world::get_block_dim(w, dim, hx, hy, hz)) { continue; }
        var h = cstore.hoppers[i];
        let prev_locked = h.locked;
        let prev_cd = h.cooldown_ticks;
        let moved = tick_hopper_with_redstone_dim(w, dim, cstore, hx, hy, hz, h);
        cstore.hoppers[i] = h;
        if moved > 0 || h.locked != prev_locked || h.cooldown_ticks != prev_cd {
            cstore.dirty = true;
        }
        total_moved += moved;
    }
    return total_moved;
}

fn tick_all_hoppers_with_redstone(w: world::World&, cstore: container::Store&) -> i32 {
    return tick_all_hoppers_with_redstone_dim(w, world::DIM_OVERWORLD, cstore);
}

// Executes a 4-tick delayed dispense/drop tick directly against the persistent `DispenserData`
// entry in `container::Store` at (x, y, z), persisting slot updates and marking `cstore.dirty`.
fn execute_persistent_dispenser_or_dropper_tick_dim(
    w:         world::World&,
    dim:       i32,
    cstore:    container::Store&,
    x:         i32,
    y:         i32,
    z:         i32,
    rng_state: u64&,
) -> DispenseResult {
    if !device_y_in_bounds(dim, y) { return DispenseResult { dim: dim }; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_dispenser_or_dropper(cur) { return DispenseResult { dim: dim }; }
    let idx = container::find_dispenser_dim(cstore, dim, x, y, z);
    if idx < 0 || idx >= cstore.dispensers.len { return DispenseResult { dim: dim }; }

    var inv = DispenserInventory {};
    for i in 9 {
        inv.slots[i] = cstore.dispensers[idx].slots[i];
    }
    let res = execute_dispenser_or_dropper_tick_dim(w, dim, cstore, x, y, z, inv, rng_state);
    if res.fired && idx < cstore.dispensers.len {
        for i in 9 {
            cstore.dispensers[idx].slots[i] = inv.slots[i];
        }
        cstore.dirty = true;
    }
    return res;
}

fn execute_persistent_dispenser_or_dropper_tick(
    w:         world::World&,
    cstore:    container::Store&,
    x:         i32,
    y:         i32,
    z:         i32,
    rng_state: u64&,
) -> DispenseResult {
    return execute_persistent_dispenser_or_dropper_tick_dim(
        w, world::DIM_OVERWORLD, cstore, x, y, z, rng_state);
}

// Comparator analog output (0..15) for a persistent hopper in `container::Store` at (x, y, z).
fn comparator_store_hopper_signal_dim(cstore: container::Store&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    if !device_y_in_bounds(dim, y) { return 0; }
    let idx = container::find_hopper_dim(cstore, dim, x, y, z);
    if idx < 0 || idx >= cstore.hoppers.len { return 0; }
    var h = cstore.hoppers[idx];
    return comparator_hopper_signal(h);
}

fn comparator_store_hopper_signal(cstore: container::Store&, x: i32, y: i32, z: i32) -> u8 {
    return comparator_store_hopper_signal_dim(cstore, world::DIM_OVERWORLD, x, y, z);
}

// Comparator analog output (0..15) for a persistent dispenser/dropper in `container::Store`.
fn comparator_store_dispenser_signal_dim(cstore: container::Store&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    if !device_y_in_bounds(dim, y) { return 0; }
    let idx = container::find_dispenser_dim(cstore, dim, x, y, z);
    if idx < 0 || idx >= cstore.dispensers.len { return 0; }
    var sum: f64 = 0.0;
    var has_any = false;
    for s in 9 {
        let st = cstore.dispensers[idx].slots[s];
        if !item::is_empty(st) {
            has_any = true;
            let max_s = item::props(st.item_id).max_stack;
            let denom: f64 = if max_s > 0 { max_s } else { 64.0 };
            sum += st.count / denom;
        }
    }
    if !has_any { return 0; }
    let sig = ((sum / 9.0) * 14.0) as i32 + 1;
    if sig < 0 { return 0; }
    return if sig > 15 { 15 } else { sig as u8 };
}

fn comparator_store_dispenser_signal(cstore: container::Store&, x: i32, y: i32, z: i32) -> u8 {
    return comparator_store_dispenser_signal_dim(cstore, world::DIM_OVERWORLD, x, y, z);
}
