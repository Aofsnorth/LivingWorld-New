// Vanilla Java 26.3 redstone device & container I/O helpers (acyclic leaf below propagate/ticks/interact).
namespace redstone;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;

// Vanilla Java 26.3 redstone device timing & fuse constants
import world.redstone.devices_io;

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
fn update_note_block_redstone(w: world::World&, x: i32, y: i32, z: i32) -> NoteBlockTrigger {
    var res = NoteBlockTrigger {};
    let cur = world::get_block(w, x, y, z);
    if !is_note_block(cur) { return res; }

    let want_powered = get_power_into_component(w, x, y, z, DIR_NONE) > 0;
    let was_powered = get_prop_bool(cur, "powered");
    let inst = note_block_instrument_from_below(world::get_block(w, x, y - 1, z));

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
