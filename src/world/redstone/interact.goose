// Redstone player interaction, pressure plates, container comparator updates, and block change hooks.
namespace redstone;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;
import world.redstone.propagate;
import world.redstone.ticks;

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
}

struct TntIgnition {
    ignited:    bool = false,
    x:          i32  = 0,
    y:          i32  = 0,
    z:          i32  = 0,
    fuse_ticks: i32  = 0,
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

fn str_has_suffix(s: const u8[:], suf: const u8[:]) -> bool {
    if s.len < suf.len { return false; }
    return s[s.len - suf.len..] == suf;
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

// Evaluates comparator at (x, y, z) using `container::Store` (supports chests, double chests,
// furnaces, copper bulbs, and reading through 1 opaque block), updating its analog output and propagating.
fn update_comparator_with_containers(
    w:      world::World&,
    cstore: container::Store&,
    x:      i32,
    y:      i32,
    z:      i32,
) -> u8 {
    let cur = world::get_block(w, x, y, z);
    if !is_comparator(cur) { return 0; }
    let f = get_facing(cur);
    let bx = x + dir_dx(f);
    let bz = z + dir_dz(f);
    var csig = comparator_container_signal(cstore, w, bx, y, bz);
    let back = world::get_block(w, bx, y, bz);
    let bsig = copper_bulb_comparator_signal(back);
    if bsig > csig { csig = bsig; }
    if csig == 0 && is_opaque_conductor(back) {
        let bx2 = bx + dir_dx(f);
        let bz2 = bz + dir_dz(f);
        csig = comparator_container_signal(cstore, w, bx2, y, bz2);
        let bsig2 = copper_bulb_comparator_signal(world::get_block(w, bx2, y, bz2));
        if bsig2 > csig { csig = bsig2; }
    }
    let out_p = compute_comparator_output(w, x, y, z, cur, csig);
    set_comparator_output(world::DIM_OVERWORLD, x, y, z, out_p);
    let want_powered = out_p > 0;
    if want_powered != get_prop_bool(cur, "powered") {
        let next, ok = set_bool_prop(cur, "powered", want_powered);
        if ok { world::set_block(w, x, y, z, next); }
    }
    let out_dir = dir_opposite(f);
    let _ = propagate_from(w, x, y, z);
    let _ = propagate_from(w, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
    return out_p;
}

// Entry point when a block at (bx, by, bz) changes state: alerts facing observers and updates redstone.
fn on_block_changed(w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    let obs = notify_observers(w, bx, by, bz);
    let _ = propagate_from(w, bx, by, bz);
    return obs;
}

// --- Pressure Plates ---------------------------------------------------------------

// Activates or updates a pressure plate at (x, y, z) given overlapping entity count.
// - Stone / polished blackstone plates react only to players/mobs (`is_mob_or_player`).
// - Wooden plates react to all entities (including dropped items).
// - Light weighted (gold) plate emits power = clamp(entity_count, 0, 15).
// - Heavy weighted (iron) plate emits power = ceil(entity_count / 10) clamped to 0..15.
fn step_pressure_plate(
    w:                world::World&,
    x:                i32,
    y:                i32,
    z:                i32,
    entity_count:     i32,
    is_mob_or_player: bool,
) -> bool {
    let cur = world::get_block(w, x, y, z);
    if !is_pressure_plate(cur) { return false; }

    var name: u8[>..] = [];
    blocks::append_name(cur, name);

    if name == "minecraft:light_weighted_pressure_plate" {
        let target_p = if entity_count <= 0 { 0 } else if entity_count > 15 { 15 } else { entity_count };
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block(w, x, y, z, next);
            if target_p > 0 {
                world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            }
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }

    if name == "minecraft:heavy_weighted_pressure_plate" {
        var target_p: i32 = 0;
        if entity_count > 0 {
            target_p = (entity_count + 9) / 10;
            if target_p > 15 { target_p = 15; }
        }
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block(w, x, y, z, next);
            if target_p > 0 {
                world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            }
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }

    let stone_only = name == "minecraft:stone_pressure_plate" || name == "minecraft:polished_blackstone_pressure_plate";
    let active = entity_count > 0 && (!stone_only || is_mob_or_player);
    let next, ok = set_bool_prop(cur, "powered", active);
    if ok {
        world::set_block(w, x, y, z, next);
        if active {
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 20, world::TICK_KIND_REDSTONE, 0);
        }
        let _ = propagate_from(w, x, y, z);
        return true;
    }
    return false;
}

// Player/mob step-on helper for live protocol handlers (Java & Bedrock).
// Marks the plate occupied so scheduled ticks keep it pressed while stood on, updates the
// block state, notifies observers, and schedules the vanilla check/release tick.
// Returns true ONLY when the plate's block state actually changed so the caller can broadcast
// the block update, play the click-on sound, and run `trigger_redstone_and_tnt` (which calls
// `propagate_collect` and ignites TNT, including Desert Temple TNT beneath sandstone).
fn press_pressure_plate(
    w:                world::World&,
    x:                i32,
    y:                i32,
    z:                i32,
    entity_count:     i32,
    is_mob_or_player: bool,
) -> bool {
    let cur = world::get_block(w, x, y, z);
    if !is_pressure_plate(cur) { return false; }

    var name: u8[>..] = [];
    blocks::append_name(cur, name);

    if name == "minecraft:light_weighted_pressure_plate" {
        let target_p = if entity_count <= 0 { 0 } else if entity_count > 15 { 15 } else { entity_count };
        if target_p > 0 {
            set_plate_occupied(world::DIM_OVERWORLD, x, y, z, true);
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
        }
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }

    if name == "minecraft:heavy_weighted_pressure_plate" {
        var target_p: i32 = 0;
        if entity_count > 0 {
            target_p = (entity_count + 9) / 10;
            if target_p > 15 { target_p = 15; }
        }
        if target_p > 0 {
            set_plate_occupied(world::DIM_OVERWORLD, x, y, z, true);
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
        }
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }

    let stone_only = name == "minecraft:stone_pressure_plate" || name == "minecraft:polished_blackstone_pressure_plate";
    let active = entity_count > 0 && (!stone_only || is_mob_or_player);
    if !active { return false; }

    set_plate_occupied(world::DIM_OVERWORLD, x, y, z, true);
    world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 20, world::TICK_KIND_REDSTONE, 0);
    let next, ok = set_bool_prop(cur, "powered", true);
    if ok {
        world::set_block(w, x, y, z, next);
        let _ = notify_observers(w, x, y, z);
        return true;
    }
    return false;
}

// Player/mob step-off helper for live protocol handlers (Java & Bedrock).
// When no qualifying entities remain, clears occupancy and ensures the vanilla release tick
// (10 ticks for weighted plates, 20 ticks for wooden/stone/blackstone plates) is scheduled.
// Returns true only if a weighted plate's power level changed immediately while still occupied.
fn release_pressure_plate(
    w:                world::World&,
    x:                i32,
    y:                i32,
    z:                i32,
    remaining_count:  i32,
    is_mob_or_player: bool,
) -> bool {
    let cur = world::get_block(w, x, y, z);
    if !is_pressure_plate(cur) {
        set_plate_occupied(world::DIM_OVERWORLD, x, y, z, false);
        return false;
    }

    var name: u8[>..] = [];
    blocks::append_name(cur, name);
    let is_light = name == "minecraft:light_weighted_pressure_plate";
    let is_heavy = name == "minecraft:heavy_weighted_pressure_plate";
    let stone_only = name == "minecraft:stone_pressure_plate" || name == "minecraft:polished_blackstone_pressure_plate";

    let still_active = remaining_count > 0 && (!stone_only || is_mob_or_player);
    if !still_active {
        set_plate_occupied(world::DIM_OVERWORLD, x, y, z, false);
        if is_power_source(cur) {
            let delay: i64 = if is_light || is_heavy { 10 } else { 20 };
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, delay, world::TICK_KIND_REDSTONE, 0);
        }
        return false;
    }

    if is_light {
        let target_p = if remaining_count > 15 { 15 } else { remaining_count };
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block(w, x, y, z, next);
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }

    if is_heavy {
        var target_p = (remaining_count + 9) / 10;
        if target_p > 15 { target_p = 15; }
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block(w, x, y, z, next);
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }

    return false;
}

// --- Player Right-Click Interaction ------------------------------------------------

// Player right-click interaction on redstone/interactive blocks (levers, buttons, doors,
// trapdoors, fence gates, repeaters, comparators, daylight detectors, note blocks).
// Returns true if the block state changed.
fn interact_block(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block(w, x, y, z);
    if blocks::is_air_like(cur) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(cur, name);

    if has_sub(name, "lever") {
        let next, ok = toggle_bool_prop(cur, "powered");
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "_button") {
        let next, ok = swap_state_prop(cur, "powered=false", "powered=true");
        if ok {
            let is_stone = has_sub(name, "stone_button") || has_sub(name, "blackstone_button");
            let pulse_ticks: i64 = if is_stone { 20 } else { 30 };
            world::set_block(w, x, y, z, next);
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, pulse_ticks, world::TICK_KIND_REDSTONE, 0);
            let _ = notify_observers(w, x, y, z);
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "_door") && !has_sub(name, "trapdoor") && !has_sub(name, "iron_door") {
        let next, ok = toggle_bool_prop(cur, "open");
        if ok {
            world::set_block(w, x, y, z, next);
            // Sync the other half of a 2-block door to the exact same `open` state
            let now_open = get_prop_bool(next, "open");
            var st: u8[>..] = [];
            blocks::append_canonical_state(cur, st);
            let other_y = if has_sub(st, "half=lower") { y + 1 } else { y - 1 };
            let other = world::get_block(w, x, other_y, z);
            if is_door(other) {
                let onext, ook = set_bool_prop(other, "open", now_open);
                if ook { world::set_block(w, x, other_y, z, onext); }
                let _ = notify_observers(w, x, other_y, z);
            }
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "trapdoor") || has_sub(name, "fence_gate") {
        if has_sub(name, "iron_trapdoor") { return false; }
        let next, ok = toggle_bool_prop(cur, "open");
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "repeater") {
        if !can_survive(w, x, y, z, cur) {
            world::set_block(w, x, y, z, blocks::AIR);
            let _ = notify_observers(w, x, y, z);
            let _ = propagate_from(w, x, y, z);
            return true;
        }
        let s1, ok1 = swap_state_prop(cur, "delay=1", "delay=2");
        if ok1 { world::set_block(w, x, y, z, s1); let _ = notify_observers(w, x, y, z); return true; }
        let s2, ok2 = swap_state_prop(cur, "delay=2", "delay=3");
        if ok2 { world::set_block(w, x, y, z, s2); let _ = notify_observers(w, x, y, z); return true; }
        let s3, ok3 = swap_state_prop(cur, "delay=3", "delay=4");
        if ok3 { world::set_block(w, x, y, z, s3); let _ = notify_observers(w, x, y, z); return true; }
        let s4, ok4 = swap_state_prop(cur, "delay=4", "delay=1");
        if ok4 { world::set_block(w, x, y, z, s4); let _ = notify_observers(w, x, y, z); return true; }
        return false;
    }
    if has_sub(name, "comparator") {
        let s1, ok1 = swap_state_prop(cur, "mode=compare", "mode=subtract");
        if ok1 {
            world::set_block(w, x, y, z, s1);
            schedule_comparator_check(w, x, y, z);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        let s2, ok2 = swap_state_prop(cur, "mode=subtract", "mode=compare");
        if ok2 {
            world::set_block(w, x, y, z, s2);
            schedule_comparator_check(w, x, y, z);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(name, "daylight_detector") {
        let next, ok = toggle_bool_prop(cur, "inverted");
        if ok { world::set_block(w, x, y, z, next); return true; }
        return false;
    }
    if has_sub(name, "note_block") {
        let cur_note = get_prop_int(cur, "note", 0);
        let next_note = (cur_note + 1) % NOTE_BLOCK_PITCH_COUNT;
        let below = world::get_block(w, x, y - 1, z);
        let inst = note_block_instrument_from_below(below);
        var updated = cur;
        let s1, ok1 = set_prop_int(updated, "note", next_note);
        if ok1 { updated = s1; }
        let s2, ok2 = set_prop_str(updated, "instrument", inst);
        if ok2 { updated = s2; }
        if updated != cur {
            world::set_block(w, x, y, z, updated);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
        return false;
    }
    return false;
}

// --- Java 26.3 Redstone Device & Container I/O Semantics ---------------------------

// 1. Dispenser / Dropper: rising-edge trigger (4-tick delay), quasi-connectivity,
//    and uniform random non-empty slot selection (reservoir sampling over 9 slots).

// Returns true if (x, y, z) receives direct/conducted power OR quasi-connectivity power
// at (x, y + 1, z), matching Java 26.3 DispenserBlock/DropperBlock hasNeighborSignal.
fn is_qc_powered(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    if get_power_into_component(w, x, y, z, DIR_NONE) > 0 { return true; }
    return get_power_into_component(w, x, y + 1, z, DIR_NONE) > 0;
}

// Updates dispenser/dropper `triggered` state on rising/falling redstone edge (with QC).
// On rising edge, schedules a 4-tick delayed TICK_KIND_REDSTONE execution and returns true.
fn update_dispenser_or_dropper(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block(w, x, y, z);
    if !is_dispenser_or_dropper(cur) { return false; }

    let powered = is_qc_powered(w, x, y, z);
    let was_triggered = get_prop_bool(cur, "triggered");
    if powered && !was_triggered {
        let next, ok = set_bool_prop(cur, "triggered", true);
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
        }
        world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, DISPENSER_TRIGGER_DELAY, world::TICK_KIND_REDSTONE, 0);
        return true;
    }
    if !powered && was_triggered {
        let next, ok = set_bool_prop(cur, "triggered", false);
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
        }
    }
    return false;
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
// Dropper facing a chest inserts 1 item into the chest (without consuming if full);
// dispenser (or dropper facing non-container) ejects 1 item toward its facing target.
fn execute_dispenser_or_dropper_tick(
    w:         world::World&,
    cstore:    container::Store&,
    x:         i32,
    y:         i32,
    z:         i32,
    inv:       DispenserInventory&,
    rng_state: u64&,
) -> DispenseResult {
    var res = DispenseResult {};
    let cur = world::get_block(w, x, y, z);
    if !is_dispenser_or_dropper(cur) { return res; }

    let is_drop = is_dropper(cur);
    res.is_dropper = is_drop;

    let slot = select_random_non_empty_slot(inv, rng_state);
    if slot < 0 { return res; }

    let st = inv.slots[slot];
    let f = get_facing(cur);
    let tx = x + dir_dx(f);
    let ty = y + dir_dy(f);
    let tz = z + dir_dz(f);
    res.slot = slot;
    res.item_id = st.item_id;
    res.durability = st.durability;
    res.target_x = tx;
    res.target_y = ty;
    res.target_z = tz;

    if is_drop {
        let cid = container::find_chest(cstore, tx, ty, tz);
        if cid >= 0 {
            let rem = container::chest_insert_stack(cstore, cid, item::ItemStack {
                item_id:    st.item_id,
                count:      1,
                durability: st.durability,
            });
            if rem > 0 {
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
    }

    if st.count <= 1 {
        inv.slots[slot] = item::empty_stack();
    } else {
        inv.slots[slot].count--;
    }
    res.fired = true;
    return res;
}

// 2. Hopper: redstone-lock when powered (`enabled=false` + `h.locked=true`) & 8-tick transfer cooldown.

// Synchronizes hopper `enabled` blockstate and `h.locked` against redstone power at (x, y, z).
// Returns true if the hopper blockstate changed.
fn update_hopper_redstone_lock(
    w: world::World&,
    x: i32,
    y: i32,
    z: i32,
    h: container::HopperData&,
) -> bool {
    let cur = world::get_block(w, x, y, z);
    if !is_hopper(cur) { return false; }

    let powered = get_power_into_component(w, x, y, z, DIR_NONE) > 0;
    h.locked = powered;
    let want_enabled = !powered;
    if want_enabled != get_prop_bool(cur, "enabled") {
        let next, ok = set_bool_prop(cur, "enabled", want_enabled);
        if ok {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
    }
    return false;
}

// Advances a hopper by 1 tick: updates redstone lock, resolves chest above & chest in
// facing direction, and runs vanilla's 8-tick transfer cooldown engine.
fn tick_hopper_with_redstone(
    w:      world::World&,
    cstore: container::Store&,
    x:      i32,
    y:      i32,
    z:      i32,
    h:      container::HopperData&,
) -> i32 {
    let cur = world::get_block(w, x, y, z);
    if !is_hopper(cur) { return 0; }

    let _ = update_hopper_redstone_lock(w, x, y, z, h);
    let src_chest = container::find_chest(cstore, x, y + 1, z);
    let f = get_facing(cur);
    let dst_chest = container::find_chest(cstore, x + dir_dx(f), y + dir_dy(f), z + dir_dz(f));
    return container::tick_hopper_chests(cstore, h, src_chest, dst_chest);
}

// 3. Redstone Lamp: instant turn-on (0t), 4-tick turn-off delay.

// Evaluates a redstone lamp at (x, y, z).
// Turns ON immediately when powered; schedules a 4-tick delayed turn-off when unpowered.
// Returns true if the lamp changed state immediately (i.e. turned ON).
fn update_redstone_lamp(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block(w, x, y, z);
    if !is_redstone_lamp(cur) { return false; }

    let powered = get_power_into_component(w, x, y, z, DIR_NONE) > 0;
    if cur == blocks::REDSTONE_LAMP && powered {
        world::set_block(w, x, y, z, blocks::REDSTONE_LAMP_LIT);
        let _ = notify_observers(w, x, y, z);
        return true;
    }
    if cur == blocks::REDSTONE_LAMP_LIT && !powered {
        world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, LAMP_TURNOFF_DELAY, world::TICK_KIND_REDSTONE, 0);
    }
    return false;
}

// Scheduled 4-tick turn-off handler for a redstone lamp.
// Turns OFF only if still unpowered; stays LIT if power returned within the 4-tick window.
fn tick_redstone_lamp(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if cur != blocks::REDSTONE_LAMP_LIT { return false; }
    if get_power_into_component(w, x, y, z, DIR_NONE) > 0 { return false; }

    world::set_block_dim(w, dim, x, y, z, blocks::REDSTONE_LAMP);
    if dim == world::DIM_OVERWORLD {
        let _ = notify_observers(w, x, y, z);
    }
    return true;
}

// 4. TNT ignition via redstone (80-tick fuse).

// Checks if TNT at (x, y, z) is powered by redstone. If so, clears the TNT block to air,
// notifies observers, and returns a TntIgnition record with Java 26.3's 80-tick fuse.
fn check_tnt_redstone_ignition(w: world::World&, x: i32, y: i32, z: i32) -> TntIgnition {
    var res = TntIgnition {};
    let cur = world::get_block(w, x, y, z);
    if cur != blocks::TNT { return res; }

    var powered = get_power_into_component(w, x, y, z, DIR_NONE) > 0;
    if !powered {
        for d in 6 {
            let dir = d as u8;
            let nb = world::get_block(w, x + dir_dx(dir), y + dir_dy(dir), z + dir_dz(dir));
            if is_redstone_wire(nb) && wire_power_of(nb) > 0 {
                powered = true;
                break;
            }
        }
    }
    if !powered { return res; }

    world::set_block(w, x, y, z, blocks::AIR);
    let _ = notify_observers(w, x, y, z);
    res.ignited = true;
    res.x = x;
    res.y = y;
    res.z = z;
    res.fuse_ticks = TNT_REDSTONE_FUSE_TICKS;
    return res;
}

// 5. Note Block: instrument lookup from block below + 25-pitch cycle (0..24) + redstone edge.

// Resolves the Java 26.3 note block instrument name from the block directly below.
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

// Updates note block `instrument` (from block below) and `powered` state on redstone change.
// Plays on rising edge ONLY when the block directly above (x, y + 1, z) is air-like.
fn update_note_block_redstone(w: world::World&, x: i32, y: i32, z: i32) -> NoteBlockTrigger {
    var res = NoteBlockTrigger {};
    let cur = world::get_block(w, x, y, z);
    if !is_note_block(cur) { return res; }

    let below = world::get_block(w, x, y - 1, z);
    let inst = note_block_instrument_from_below(below);
    let want_powered = get_power_into_component(w, x, y, z, DIR_NONE) > 0;
    let was_powered = get_prop_bool(cur, "powered");

    var updated = cur;
    let s1, ok1 = set_prop_str(updated, "instrument", inst);
    if ok1 { updated = s1; }
    if want_powered != was_powered {
        let s2, ok2 = set_bool_prop(updated, "powered", want_powered);
        if ok2 { updated = s2; }
    }
    if updated != cur {
        world::set_block(w, x, y, z, updated);
        let _ = notify_observers(w, x, y, z);
    }

    res.note = get_prop_int(updated, "note", 0);
    for i in inst.len {
        if i < 32 { res.instrument.push(inst[i]); }
    }
    if want_powered && !was_powered && blocks::is_air_like(world::get_block(w, x, y + 1, z)) {
        res.played = true;
    }
    return res;
}

// 6 & 7. Iron door/trapdoor redstone-only opening & wooden/copper door/trapdoor/fence gate toggle.

// Edge-triggered redstone update for doors (both halves synced), trapdoors, and fence gates.
// Preserves manual hand-toggled `open` state on wooden/copper openables when redstone does not change.
fn update_openable_redstone(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block(w, x, y, z);
    if is_door(cur) {
        let powered = get_power_into_component(w, x, y, z, DIR_NONE) > 0;
        var st: u8[>..] = [];
        blocks::append_canonical_state(cur, st);
        let other_y = if has_sub(st, "half=lower") { y + 1 } else { y - 1 };
        let other = world::get_block(w, x, other_y, z);
        let other_powered = is_door(other) && get_power_into_component(w, x, other_y, z, DIR_NONE) > 0;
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
            world::set_block(w, x, y, z, nb);
            let _ = notify_observers(w, x, y, z);
            changed = true;
        }
        if is_door(other) {
            var no = other;
            let o1, ook1 = set_bool_prop(no, "powered", want_powered);
            if ook1 { no = o1; }
            let o2, ook2 = set_bool_prop(no, "open", want_powered);
            if ook2 { no = o2; }
            if no != other {
                world::set_block(w, x, other_y, z, no);
                let _ = notify_observers(w, x, other_y, z);
                changed = true;
            }
        }
        return changed;
    }

    if is_trapdoor(cur) || is_fence_gate(cur) {
        let want_powered = get_power_into_component(w, x, y, z, DIR_NONE) > 0;
        let cur_powered = get_prop_bool(cur, "powered");
        if want_powered == cur_powered { return false; }
        var nb = cur;
        let p1, ok1 = set_bool_prop(nb, "powered", want_powered);
        if ok1 { nb = p1; }
        let p2, ok2 = set_bool_prop(nb, "open", want_powered);
        if ok2 { nb = p2; }
        if nb != cur {
            world::set_block(w, x, y, z, nb);
            let _ = notify_observers(w, x, y, z);
            return true;
        }
    }
    return false;
}

// 8. Bell: ring strictly on redstone rising edge (`powered`: false -> true).

// Updates bell `powered` state and returns true ONLY on the rising edge (bell rings).
fn update_bell_redstone(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block(w, x, y, z);
    if !is_bell(cur) { return false; }

    let want_powered = get_power_into_component(w, x, y, z, DIR_NONE) > 0;
    let was_powered = get_prop_bool(cur, "powered");
    if want_powered != was_powered {
        let next, ok = set_bool_prop(cur, "powered", want_powered);
        if ok && next != cur {
            world::set_block(w, x, y, z, next);
            let _ = notify_observers(w, x, y, z);
        }
        return want_powered && !was_powered;
    }
    return false;
}

// 9. Copper Bulb: toggle `lit` on rising edge (T-flip-flop) + comparator signal 15 when lit.

// Updates a copper bulb (any oxidation/waxed variant) at (x, y, z).
// On rising edge (`powered`: false -> true), toggles `lit`; on falling edge, clears `powered`
// while preserving `lit`. Returns true if blockstate changed.
fn update_copper_bulb(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block(w, x, y, z);
    if !is_copper_bulb(cur) { return false; }

    let want_powered = get_power_into_component(w, x, y, z, DIR_NONE) > 0;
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
        world::set_block(w, x, y, z, nb);
        let _ = notify_observers(w, x, y, z);
        return true;
    }
    return false;
}
