// Redstone player interaction, pressure plates, container comparator updates, and block change hooks.
//
// Public invariants:
// - `update_comparator_with_containers` returns `0` for non-comparators, checks through at most 1 opaque conductor,
//   and propagates power updates along the comparator output axis.
// - `on_block_changed` notifies adjacent observers before running `propagate_from`; weighted plates clamp output to `[0..15]`.
namespace redstone;

import std;
import gameplay.blocks;
import gameplay.container;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;
import world.redstone.devices;
import world.redstone.propagate;
import world.redstone.ticks;

// Module-level reusable scratch buffers for player interaction & plate handling (VP-PF03).
var _rsint_name_buf: u8[>..] = [];
var _rsint_st_buf:   u8[>..] = [];

// Evaluates comparator at (x, y, z) in `dim` using dimension-scoped `container::Store`
// lookups (falling back to blockstate-based comparator signals when no block entity is
// present), updating its analog output and propagating.
fn update_comparator_with_containers_dim(
    w:      world::World&,
    dim:    i32,
    cstore: container::Store&,
    x:      i32,
    y:      i32,
    z:      i32,
) -> u8 {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_comparator(cur) { return 0; }
    let f = get_facing(cur);
    if f == DIR_NONE { return 0; }
    let bx = x + dir_dx(f);
    let bz = z + dir_dz(f);
    // Preserve 0 for empty/unlit analog blocks vs -1 for absent analog sources so
    // an empty furnace/dispenser/unlit copper bulb does not leak through to (bx2, bz2).
    var csig = comparator_container_signal_opt_dim(cstore, w, dim, bx, y, bz);
    if csig < 0 {
        let back = world::get_block_dim(w, dim, bx, y, bz);
        if is_opaque_conductor(back) {
            let bx2 = bx + dir_dx(f);
            let bz2 = bz + dir_dz(f);
            csig = comparator_container_signal_opt_dim(cstore, w, dim, bx2, y, bz2);
        }
    }
    let out_p = compute_comparator_output_dim(w, dim, x, y, z, cur, csig);
    set_comparator_output(dim, x, y, z, out_p);
    let want_powered = out_p > 0;
    if want_powered != get_prop_bool(cur, "powered") {
        let next, ok = set_bool_prop(cur, "powered", want_powered);
        if ok { world::set_block_dim(w, dim, x, y, z, next); }
    }
    let out_dir = dir_opposite(f);
    let _ = propagate_from_dim(w, dim, x, y, z);
    let _ = propagate_from_dim(w, dim, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
    return out_p;
}

fn update_comparator_with_containers(
    w:      world::World&,
    cstore: container::Store&,
    x:      i32,
    y:      i32,
    z:      i32,
) -> u8 {
    return update_comparator_with_containers_dim(w, world::DIM_OVERWORLD, cstore, x, y, z);
}

// Entry point when a block at (bx, by, bz) in `dim` changes state: alerts facing observers and updates redstone.
fn on_block_changed_dim(w: world::World&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    let obs = notify_observers_dim(w, dim, bx, by, bz);
    let _ = propagate_from_dim(w, dim, bx, by, bz);
    return obs;
}

fn on_block_changed(w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    return on_block_changed_dim(w, world::DIM_OVERWORLD, bx, by, bz);
}

// --- Pressure Plates ---------------------------------------------------------------

// Activates or updates a pressure plate at (x, y, z) given overlapping entity count.
// - Stone / polished blackstone plates react only to players/mobs (`is_mob_or_player`).
// - Wooden plates react to all entities (including dropped items).
// - Light weighted (gold) plate emits power = clamp(entity_count, 0, 15).
// - Heavy weighted (iron) plate emits power = ceil(entity_count / 10) clamped to 0..15.
fn step_pressure_plate_dim(
    w:                world::World&,
    dim:              i32,
    x:                i32,
    y:                i32,
    z:                i32,
    entity_count:     i32,
    is_mob_or_player: bool,
) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_pressure_plate(cur) { return false; }

    _rsint_name_buf.clear();
    blocks::append_name(cur, _rsint_name_buf);

    if _rsint_name_buf == "minecraft:light_weighted_pressure_plate" {
        let target_p = if entity_count <= 0 { 0 } else if entity_count > 15 { 15 } else { entity_count };
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if target_p > 0 {
                world::schedule_tick(w, dim, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            }
            let _ = propagate_from_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }

    if _rsint_name_buf == "minecraft:heavy_weighted_pressure_plate" {
        var target_p: i32 = 0;
        if entity_count >= 150 {
            target_p = 15;
        } else if entity_count > 0 {
            target_p = (entity_count + 9) / 10;
        }
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            if target_p > 0 {
                world::schedule_tick(w, dim, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            }
            let _ = propagate_from_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }

    let stone_only = _rsint_name_buf == "minecraft:stone_pressure_plate" || _rsint_name_buf == "minecraft:polished_blackstone_pressure_plate";
    let active = entity_count > 0 && (!stone_only || is_mob_or_player);
    let next, ok = set_bool_prop(cur, "powered", active);
    if ok {
        world::set_block_dim(w, dim, x, y, z, next);
        if active {
            world::schedule_tick(w, dim, x, y, z, 20, world::TICK_KIND_REDSTONE, 0);
        }
        let _ = propagate_from_dim(w, dim, x, y, z);
        return true;
    }
    return false;
}

fn step_pressure_plate(
    w:                world::World&,
    x:                i32,
    y:                i32,
    z:                i32,
    entity_count:     i32,
    is_mob_or_player: bool,
) -> bool {
    return step_pressure_plate_dim(w, world::DIM_OVERWORLD, x, y, z, entity_count, is_mob_or_player);
}

// Player/mob step-on helper for live protocol handlers (Java & Bedrock).
// Marks the plate occupied so scheduled ticks keep it pressed while stood on, updates the
// block state, notifies observers, and schedules the vanilla check/release tick.
// Returns true ONLY when the plate's block state actually changed so the caller can broadcast
// the block update, play the click-on sound, and run `trigger_redstone_and_tnt` (which calls
// `propagate_collect` and ignites TNT, including Desert Temple TNT beneath sandstone).
fn press_pressure_plate_dim(
    w:                world::World&,
    dim:              i32,
    x:                i32,
    y:                i32,
    z:                i32,
    entity_count:     i32,
    is_mob_or_player: bool,
) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_pressure_plate(cur) || entity_count <= 0 { return false; }

    _rsint_name_buf.clear();
    blocks::append_name(cur, _rsint_name_buf);

    if _rsint_name_buf == "minecraft:light_weighted_pressure_plate" {
        let target_p = if entity_count > 15 { 15 } else { entity_count };
        set_plate_occupied(dim, x, y, z, true);
        world::schedule_tick(w, dim, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }

    if _rsint_name_buf == "minecraft:heavy_weighted_pressure_plate" {
        let target_p = if entity_count >= 150 { 15 } else { (entity_count + 9) / 10 };
        set_plate_occupied(dim, x, y, z, true);
        world::schedule_tick(w, dim, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }

    let stone_only = _rsint_name_buf == "minecraft:stone_pressure_plate" || _rsint_name_buf == "minecraft:polished_blackstone_pressure_plate";
    let active = entity_count > 0 && (!stone_only || is_mob_or_player);
    if !active { return false; }

    set_plate_occupied(dim, x, y, z, true);
    world::schedule_tick(w, dim, x, y, z, 20, world::TICK_KIND_REDSTONE, 0);
    let next, ok = set_bool_prop(cur, "powered", true);
    if ok {
        world::set_block_dim(w, dim, x, y, z, next);
        let _ = notify_observers_dim(w, dim, x, y, z);
        return true;
    }
    return false;
}

fn press_pressure_plate(
    w:                world::World&,
    x:                i32,
    y:                i32,
    z:                i32,
    entity_count:     i32,
    is_mob_or_player: bool,
) -> bool {
    return press_pressure_plate_dim(w, world::DIM_OVERWORLD, x, y, z, entity_count, is_mob_or_player);
}

// Player/mob step-off helper for live protocol handlers (Java & Bedrock).
// When no qualifying entities remain, clears occupancy and ensures the vanilla release tick
// (10 ticks for weighted plates, 20 ticks for wooden/stone/blackstone plates) is scheduled.
// Returns true only if a weighted plate's power level changed immediately while still occupied.
fn release_pressure_plate_dim(
    w:                world::World&,
    dim:              i32,
    x:                i32,
    y:                i32,
    z:                i32,
    remaining_count:  i32,
    is_mob_or_player: bool,
) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_pressure_plate(cur) {
        set_plate_occupied(dim, x, y, z, false);
        return false;
    }

    _rsint_name_buf.clear();
    blocks::append_name(cur, _rsint_name_buf);
    let is_light = _rsint_name_buf == "minecraft:light_weighted_pressure_plate";
    let is_heavy = _rsint_name_buf == "minecraft:heavy_weighted_pressure_plate";
    let stone_only = _rsint_name_buf == "minecraft:stone_pressure_plate" || _rsint_name_buf == "minecraft:polished_blackstone_pressure_plate";

    let still_active = remaining_count > 0 && (!stone_only || is_mob_or_player);
    if !still_active {
        set_plate_occupied(dim, x, y, z, false);
        if is_power_source(cur) {
            let delay: i64 = if is_light || is_heavy { 10 } else { 20 };
            world::schedule_tick(w, dim, x, y, z, delay, world::TICK_KIND_REDSTONE, 0);
        }
        return false;
    }

    if is_light {
        let target_p = if remaining_count > 15 { 15 } else { remaining_count };
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            world::schedule_tick(w, dim, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }

    if is_heavy {
        let target_p = if remaining_count >= 150 { 15 } else { (remaining_count + 9) / 10 };
        let next, ok = set_prop_int(cur, "power", target_p);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            world::schedule_tick(w, dim, x, y, z, 10, world::TICK_KIND_REDSTONE, 0);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }

    return false;
}

fn release_pressure_plate(
    w:                world::World&,
    x:                i32,
    y:                i32,
    z:                i32,
    remaining_count:  i32,
    is_mob_or_player: bool,
) -> bool {
    return release_pressure_plate_dim(w, world::DIM_OVERWORLD, x, y, z, remaining_count, is_mob_or_player);
}

// --- Player Right-Click Interaction ------------------------------------------------

// Vanilla Java 26.3 ComparatorBlock.useWithoutItem -> refreshOutputState:
// Immediately updates comparator output & powered state on mode toggle when rear input
// does not depend on a block-entity container::Store; otherwise schedules a container refresh.
fn wrsn_refresh_comparator_output_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, next_state: u16) {
    let f = get_facing(next_state);
    if f == DIR_NONE { return; }
    if comparator_has_entity_container_rear_dim(w, dim, x, y, z, f) {
        schedule_comparator_check_dim(w, dim, x, y, z);
        return;
    }
    let want_out = compute_comparator_output_dim(w, dim, x, y, z, next_state, -1);
    let cur_out = get_comparator_output(dim, x, y, z);
    let want_powered = want_out > 0;
    let cur_powered = get_prop_bool(next_state, "powered");
    set_comparator_output(dim, x, y, z, want_out);
    if want_powered != cur_powered {
        let updated, uok = set_bool_prop(next_state, "powered", want_powered);
        if uok { world::set_block_dim(w, dim, x, y, z, updated); }
    }
    if want_out != cur_out || want_powered != cur_powered {
        let out_dir = dir_opposite(f);
        let _ = propagate_from_dim(w, dim, x, y, z);
        let _ = propagate_from_dim(w, dim, x + dir_dx(out_dir), y, z + dir_dz(out_dir));
    }
}

// Player right-click interaction on redstone/interactive blocks (levers, buttons, doors,
// trapdoors, fence gates, repeaters, comparators, daylight detectors, note blocks).
// Returns true if the block state changed.
fn interact_block_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if blocks::is_air_like(cur) { return false; }

    // Vanilla Java 26.3 RedStoneWireBlock.useWithoutItem():
    // Right-clicking an isolated redstone wire toggles between dot (all 4 sides = none)
    // and 4-way cross (all 4 sides = side), preserving power and updating adjacent mechanisms.
    if is_redstone_wire(cur) {
        let was_dot = is_wire_dot(cur);
        let is_cross = wire_side_prop(cur, DIR_NORTH) == WIRE_SIDE &&
                       wire_side_prop(cur, DIR_EAST) == WIRE_SIDE &&
                       wire_side_prop(cur, DIR_SOUTH) == WIRE_SIDE &&
                       wire_side_prop(cur, DIR_WEST) == WIRE_SIDE;
        if !was_dot && !is_cross { return false; }

        let above_opaque = is_opaque_conductor(world::get_block_dim(w, dim, x, y + 1, z));
        let hdirs: u8[4] = [DIR_NORTH, DIR_EAST, DIR_SOUTH, DIR_WEST];
        for i in 4 {
            let d = hdirs[i];
            let nx = x + dir_dx(d);
            let nz = z + dir_dz(d);
            let nb = world::get_block_dim(w, dim, nx, y, nz);
            let nb_up = world::get_block_dim(w, dim, nx, y + 1, nz);
            let nb_dn = world::get_block_dim(w, dim, nx, y - 1, nz);
            if (!above_opaque && is_redstone_wire(nb_up) && has_sturdy_top_face(nb)) ||
               wire_connects_to_neighbor(nb, d) ||
               (!is_opaque_conductor(nb) && is_redstone_wire(nb_dn)) {
                return false;
            }
        }
        let target_side = if was_dot { WIRE_SIDE } else { WIRE_NONE };
        let cur_p = wire_power_of(cur);
        let next, ok = build_wire_state(target_side, target_side, target_side, target_side, cur_p);
        if ok && next != cur {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
            let _ = propagate_from_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }

    _rsint_name_buf.clear();
    blocks::append_name(cur, _rsint_name_buf);

    if has_sub(_rsint_name_buf, "lever") {
        let next, ok = toggle_bool_prop(cur, "powered");
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
            let _ = propagate_from_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(_rsint_name_buf, "_button") {
        let next, ok = swap_state_prop(cur, "powered=false", "powered=true");
        if ok {
            let is_stone = has_sub(_rsint_name_buf, "stone_button") || has_sub(_rsint_name_buf, "blackstone_button");
            let pulse_ticks: i64 = if is_stone { 20 } else { 30 };
            world::set_block_dim(w, dim, x, y, z, next);
            world::schedule_tick(w, dim, x, y, z, pulse_ticks, world::TICK_KIND_REDSTONE, 0);
            let _ = notify_observers_dim(w, dim, x, y, z);
            let _ = propagate_from_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(_rsint_name_buf, "_door") && !has_sub(_rsint_name_buf, "trapdoor") && !has_sub(_rsint_name_buf, "iron_door") {
        let next, ok = toggle_bool_prop(cur, "open");
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            // Sync the complementary half of a 2-block door to the exact same `open` state
            let now_open = get_prop_bool(next, "open");
            _rsint_st_buf.clear();
            blocks::append_canonical_state(cur, _rsint_st_buf);
            let is_lower = has_sub(_rsint_st_buf, "half=lower");
            let other_y = if is_lower { y + 1 } else { y - 1 };
            let other = world::get_block_dim(w, dim, x, other_y, z);
            if is_door(other) {
                _rsint_st_buf.clear();
                blocks::append_canonical_state(other, _rsint_st_buf);
                let expected_half = if is_lower { "half=upper" } else { "half=lower" };
                if has_sub(_rsint_st_buf, expected_half) {
                    let onext, ook = set_bool_prop(other, "open", now_open);
                    if ook {
                        world::set_block_dim(w, dim, x, other_y, z, onext);
                        let _ = notify_observers_dim(w, dim, x, other_y, z);
                    }
                }
            }
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(_rsint_name_buf, "trapdoor") || has_sub(_rsint_name_buf, "fence_gate") {
        if has_sub(_rsint_name_buf, "iron_trapdoor") { return false; }
        let next, ok = toggle_bool_prop(cur, "open");
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(_rsint_name_buf, "repeater") {
        if !can_survive_dim(w, dim, x, y, z, cur) {
            world::set_block_dim(w, dim, x, y, z, blocks::AIR);
            queue_popped_drop_dim(dim, x, y, z, cur);
            let _ = notify_observers_dim(w, dim, x, y, z);
            let _ = propagate_from_dim(w, dim, x, y, z);
            return true;
        }
        let s1, ok1 = swap_state_prop(cur, "delay=1", "delay=2");
        if ok1 { world::set_block_dim(w, dim, x, y, z, s1); let _ = notify_observers_dim(w, dim, x, y, z); return true; }
        let s2, ok2 = swap_state_prop(cur, "delay=2", "delay=3");
        if ok2 { world::set_block_dim(w, dim, x, y, z, s2); let _ = notify_observers_dim(w, dim, x, y, z); return true; }
        let s3, ok3 = swap_state_prop(cur, "delay=3", "delay=4");
        if ok3 { world::set_block_dim(w, dim, x, y, z, s3); let _ = notify_observers_dim(w, dim, x, y, z); return true; }
        let s4, ok4 = swap_state_prop(cur, "delay=4", "delay=1");
        if ok4 { world::set_block_dim(w, dim, x, y, z, s4); let _ = notify_observers_dim(w, dim, x, y, z); return true; }
        return false;
    }
    if has_sub(_rsint_name_buf, "comparator") {
        let s1, ok1 = swap_state_prop(cur, "mode=compare", "mode=subtract");
        if ok1 {
            world::set_block_dim(w, dim, x, y, z, s1);
            wrsn_refresh_comparator_output_dim(w, dim, x, y, z, s1);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
        let s2, ok2 = swap_state_prop(cur, "mode=subtract", "mode=compare");
        if ok2 {
            world::set_block_dim(w, dim, x, y, z, s2);
            wrsn_refresh_comparator_output_dim(w, dim, x, y, z, s2);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(_rsint_name_buf, "daylight_detector") {
        let next, ok = toggle_bool_prop(cur, "inverted");
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let _ = update_daylight_detector(w, dim, x, y, z);
            let _ = notify_observers_dim(w, dim, x, y, z);
            let _ = propagate_from_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }
    if has_sub(_rsint_name_buf, "note_block") {
        let cur_note = get_prop_int(cur, "note", 0);
        let next_note = (cur_note + 1) % NOTE_BLOCK_PITCH_COUNT;
        let below = world::get_block_dim(w, dim, x, y - 1, z);
        let inst = note_block_instrument_from_below(below);
        var updated = cur;
        let s1, ok1 = set_prop_int(updated, "note", next_note);
        if ok1 { updated = s1; }
        let s2, ok2 = set_prop_str(updated, "instrument", inst);
        if ok2 { updated = s2; }
        if updated != cur {
            world::set_block_dim(w, dim, x, y, z, updated);
            let _ = notify_observers_dim(w, dim, x, y, z);
            return true;
        }
        return false;
    }
    return false;
}

fn interact_block(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return interact_block_dim(w, world::DIM_OVERWORLD, x, y, z);
}
