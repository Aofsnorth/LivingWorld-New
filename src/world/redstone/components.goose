// Redstone component evaluation & scheduling: torches, repeaters, comparators, observers,
// daylight detectors, target blocks, buttons, and pressure plates.
//
// Public invariants:
// - `comparator_blockstate_signal` lazily caches results per `u16` state ID in `g_comp_sig_cache` (`0..15`).
// - `comparator_fullness_signal` returns `0` when empty or `total_slots <= 0`, otherwise clamped `[1..15]`.
namespace redstone;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import gameplay.crafting;
import world.world;
import world.redstone.types;
import world.redstone.power;

// Vanilla Java 26.3 TickPriority ordering (lower value executes earlier on the same tick)
import world.redstone.components_diodes;

// Module-level reusable scratch buffers for zero-allocation component queries (VP-PF03).
var _rscomp_name_buf: u8[>..] = [];
var _rscomp_st_buf:   u8[>..] = [];
var _rscomp_val_buf:  u8[>..] = [];

// Comparator-readable Brewing Stand & Crafter block-entity registries (BH-R1-041).
struct ComparatorCrafterEntry {
    dim:    i32                   = 0,
    x:      i32                   = 0,
    y:      i32                   = 0,
    z:      i32                   = 0,
    active: bool                  = true,
    data:   crafting::CrafterData = crafting::CrafterData {},
}

const COMP_WORKSTATION_CAP: i64 = 1024;
var g_comp_brewing_stands: container::BrewingStandData[>..] = [];
var g_comp_crafters:       ComparatorCrafterEntry[>..]      = [];

fn find_comparator_brewing_stand_dim(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in g_comp_brewing_stands.len {
        if g_comp_brewing_stands[i].active && g_comp_brewing_stands[i].dim == dim
            && g_comp_brewing_stands[i].x == x && g_comp_brewing_stands[i].y == y
            && g_comp_brewing_stands[i].z == z {
            return i;
        }
    }
    return -1;
}

fn set_comparator_brewing_stand_dim(dim: i32, x: i32, y: i32, z: i32, b: container::BrewingStandData) {
    var entry = b;
    entry.dim = dim;
    entry.x = x;
    entry.y = y;
    entry.z = z;
    entry.active = true;
    let idx = find_comparator_brewing_stand_dim(dim, x, y, z);
    if idx >= 0 {
        g_comp_brewing_stands[idx] = entry;
        return;
    }
    for i in g_comp_brewing_stands.len {
        if !g_comp_brewing_stands[i].active {
            g_comp_brewing_stands[i] = entry;
            return;
        }
    }
    if g_comp_brewing_stands.len < COMP_WORKSTATION_CAP {
        g_comp_brewing_stands.push(entry);
    }
}

fn remove_comparator_brewing_stand_dim(dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_comparator_brewing_stand_dim(dim, x, y, z);
    if idx < 0 { return false; }
    g_comp_brewing_stands[idx].active = false;
    return true;
}

fn find_comparator_crafter_dim(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in g_comp_crafters.len {
        if g_comp_crafters[i].active && g_comp_crafters[i].dim == dim
            && g_comp_crafters[i].x == x && g_comp_crafters[i].y == y
            && g_comp_crafters[i].z == z {
            return i;
        }
    }
    return -1;
}

fn set_comparator_crafter_dim(dim: i32, x: i32, y: i32, z: i32, c: crafting::CrafterData) {
    var data_copy = c;
    data_copy.dim = dim;
    let entry = ComparatorCrafterEntry {
        dim:    dim,
        x:      x,
        y:      y,
        z:      z,
        active: true,
        data:   data_copy,
    };
    let idx = find_comparator_crafter_dim(dim, x, y, z);
    if idx >= 0 {
        g_comp_crafters[idx] = entry;
        return;
    }
    for i in g_comp_crafters.len {
        if !g_comp_crafters[i].active {
            g_comp_crafters[i] = entry;
            return;
        }
    }
    if g_comp_crafters.len < COMP_WORKSTATION_CAP {
        g_comp_crafters.push(entry);
    }
}

fn remove_comparator_crafter_dim(dim: i32, x: i32, y: i32, z: i32) -> bool {
    let idx = find_comparator_crafter_dim(dim, x, y, z);
    if idx < 0 { return false; }
    g_comp_crafters[idx].active = false;
    return true;
}

fn clear_comparator_workstations() {
    g_comp_brewing_stands.clear();
    g_comp_crafters.clear();
}

// Vanilla Java 26.3 comparator output (0..15) for a Brewing Stand via container::brewing_comparator_signal.
fn comparator_brewing_stand_signal(b: container::BrewingStandData&) -> u8 {
    let sig = container::brewing_comparator_signal(b);
    return if sig <= 0 { 0 } else if sig > 15 { 15 } else { sig as u8 };
}

// Vanilla Java 26.3 comparator output (0..9) for a Crafter (occupied + disabled slots).
fn comparator_crafter_signal(c: crafting::CrafterData&) -> u8 {
    let sig = crafting::crafter_comparator_signal(c);
    return if sig <= 0 { 0 } else if sig > 9 { 9 } else { sig as u8 };
}

fn comparator_blockstate_signal_checked(id: u16) -> u8, bool {
    let idx = id as i64;
    if idx < g_comp_sig_cache.len && (g_comp_sig_cache[idx] & COMP_SIG_CACHED) != 0 {
        let entry = g_comp_sig_cache[idx];
        return entry & 0x0F, (entry & COMP_SIG_HAS_ANALOG) != 0;
    }
    var sig: u8 = 0;
    var has_analog = false;
    _rscomp_name_buf.clear();
    blocks::append_name(id, _rscomp_name_buf);
    if _rscomp_name_buf == "minecraft:composter" {
        has_analog = true;
        let lvl = get_prop_int(id, "level", 0);
        sig = if lvl < 0 { 0 } else if lvl > 8 { 8 } else { lvl as u8 };
    } else if _rscomp_name_buf == "minecraft:cauldron" {
        has_analog = true;
        sig = 0;
    } else if _rscomp_name_buf == "minecraft:water_cauldron" || _rscomp_name_buf == "minecraft:powder_snow_cauldron" {
        has_analog = true;
        let lvl = get_prop_int(id, "level", 0);
        sig = if lvl < 0 { 0 } else if lvl > 3 { 3 } else { lvl as u8 };
    } else if _rscomp_name_buf == "minecraft:lava_cauldron" {
        has_analog = true;
        sig = 3;
    } else if _rscomp_name_buf == "minecraft:cake" {
        has_analog = true;
        let rem = 7 - get_prop_int(id, "bites", 0);
        sig = if rem <= 0 { 0 } else { (rem * 2) as u8 };
    } else if has_sub(_rscomp_name_buf, "candle_cake") {
        has_analog = true;
        sig = 14;
    } else if _rscomp_name_buf == "minecraft:beehive" || _rscomp_name_buf == "minecraft:bee_nest" {
        has_analog = true;
        let honey = get_prop_int(id, "honey_level", 0);
        sig = if honey < 0 { 0 } else if honey > 5 { 5 } else { honey as u8 };
    } else if _rscomp_name_buf == "minecraft:respawn_anchor" {
        has_analog = true;
        sig = match get_prop_int(id, "charges", 0) {
            1 => 3,
            2 => 7,
            3 => 11,
            4 => 15,
            _ => 0,
        };
    } else if _rscomp_name_buf == "minecraft:end_portal_frame" {
        has_analog = true;
        sig = if get_prop_bool(id, "eye") { 15 } else { 0 };
    } else if _rscomp_name_buf == "minecraft:jukebox" {
        has_analog = true;
        sig = if get_prop_bool(id, "has_record") { 15 } else { 0 };
    } else if has_sub(_rscomp_name_buf, "copper_bulb") {
        has_analog = true;
        sig = if get_prop_bool(id, "lit") { 15 } else { 0 };
    } else if _rscomp_name_buf == "minecraft:sculk_sensor" || _rscomp_name_buf == "minecraft:calibrated_sculk_sensor" {
        has_analog = true;
        let p = get_prop_int(id, "power", 0);
        sig = if p < 0 { 0 } else if p > 15 { 15 } else { p as u8 };
    }
    while g_comp_sig_cache.len <= idx { g_comp_sig_cache.push(0); }
    if idx < g_comp_sig_cache.len {
        var flags: u8 = COMP_SIG_CACHED;
        if has_analog { flags = flags | COMP_SIG_HAS_ANALOG; }
        g_comp_sig_cache[idx] = flags | (sig & 0x0F);
    }
    return sig, has_analog;
}

fn comparator_blockstate_signal(id: u16) -> u8 {
    let sig, _ = comparator_blockstate_signal_checked(id);
    return sig;
}

// Vanilla Java 26.3 BlockBehaviour.hasAnalogOutputSignal (blockstate + block-entity analog blocks).
fn block_has_analog_signal(id: u16) -> bool {
    let _, has_bs = comparator_blockstate_signal_checked(id);
    if has_bs { return true; }
    _rscomp_name_buf.clear();
    blocks::append_name(id, _rscomp_name_buf);
    return _rscomp_name_buf == "minecraft:chest" || _rscomp_name_buf == "minecraft:trapped_chest" ||
           _rscomp_name_buf == "minecraft:barrel" || _rscomp_name_buf == "minecraft:hopper" ||
           _rscomp_name_buf == "minecraft:dispenser" || _rscomp_name_buf == "minecraft:dropper" ||
           _rscomp_name_buf == "minecraft:furnace" || _rscomp_name_buf == "minecraft:blast_furnace" ||
           _rscomp_name_buf == "minecraft:smoker" || _rscomp_name_buf == "minecraft:brewing_stand" ||
           _rscomp_name_buf == "minecraft:crafter" || _rscomp_name_buf == "minecraft:lectern" ||
           _rscomp_name_buf == "minecraft:chiseled_bookshelf" || _rscomp_name_buf == "minecraft:decorated_pot" ||
           has_sub(_rscomp_name_buf, "copper_chest") || has_sub(_rscomp_name_buf, "shulker_box") ||
           has_sub(_rscomp_name_buf, "command_block");
}

// Vanilla Java 26.3 container fullness formula:
//   empty -> 0; otherwise floor(1 + 14 * (fill_sum / total_slots)) clamped to 1..15.
fn comparator_fullness_signal(fill_sum: f64, total_slots: i32, has_any: bool) -> u8 {
    if !has_any || total_slots <= 0 || !is_finite(fill_sum) || fill_sum < 0.0 { return 0; }
    let ratio = fill_sum / total_slots;
    if !is_finite(ratio) || ratio < 0.0 { return 0; }
    let scaled = if ratio >= 1.0 { 14.0 } else { floor(ratio * 14.0) };
    let sig = (scaled as i32) + 1;
    if sig < 1 { return 1; }
    if sig > 15 { return 15; }
    return sig as u8;
}

// Vanilla Java 26.3 container fullness formula returning `0..15` when a readable container or
// analog-output block exists at `(dim, x, y, z)`, or `-1` when no analog source is present.
// Preserves `0` for empty containers so MC-64394 weak-signal (<15) overrides work (BH-R1-040).
fn comparator_container_signal_opt_dim(cstore: container::Store&, w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> i32 {
    let cid = container::find_chest_dim(cstore, dim, x, y, z);
    if cid >= 0 {
        let partner = container::find_adjacent_chest_dim(cstore, dim, x, y, z);
        var sum: f64 = 0.0;
        var has_any = false;
        let total_slots: i32 = if partner >= 0 { 54 } else { 27 };
        for s in 27 {
            let st = cstore.chests[cid].slots[s];
            if !item::is_empty(st) {
                has_any = true;
                let max_s = item::props(st.item_id).max_stack;
                let denom: f64 = if max_s > 0 { max_s } else { 64.0 };
                sum += st.count / denom;
            }
        }
        if partner >= 0 {
            for s in 27 {
                let st = cstore.chests[partner].slots[s];
                if !item::is_empty(st) {
                    has_any = true;
                    let max_s = item::props(st.item_id).max_stack;
                    let denom: f64 = if max_s > 0 { max_s } else { 64.0 };
                    sum += st.count / denom;
                }
            }
        }
        let out: i32 = comparator_fullness_signal(sum, total_slots, has_any);
        return out;
    }

    let fid = container::find_furnace_dim(cstore, dim, x, y, z);
    if fid >= 0 {
        var sum: f64 = 0.0;
        var has_any = false;
        let slots: item::ItemStack[3] = [
            cstore.furnaces[fid].input,
            cstore.furnaces[fid].fuel,
            cstore.furnaces[fid].output,
        ];
        for st in slots {
            if !item::is_empty(st) {
                has_any = true;
                let max_s = item::props(st.item_id).max_stack;
                let denom: f64 = if max_s > 0 { max_s } else { 64.0 };
                sum += st.count / denom;
            }
        }
        let out: i32 = comparator_fullness_signal(sum, 3, has_any);
        return out;
    }

    let hid = container::find_hopper_dim(cstore, dim, x, y, z);
    if hid >= 0 {
        let sig = container::container_comparator_signal(cstore.hoppers[hid].slots);
        return if sig < 0 { 0 } else if sig > 15 { 15 } else { sig };
    }

    let did = container::find_dispenser_dim(cstore, dim, x, y, z);
    if did >= 0 {
        let sig = container::container_comparator_signal(cstore.dispensers[did].slots);
        return if sig < 0 { 0 } else if sig > 15 { 15 } else { sig };
    }

    let sid = container::find_shulker_box_dim(cstore, dim, x, y, z);
    if sid >= 0 {
        let sig = container::container_comparator_signal(cstore.shulker_boxes[sid].slots);
        return if sig < 0 { 0 } else if sig > 15 { 15 } else { sig };
    }

    let jid = container::find_jukebox_dim(cstore, dim, x, y, z);
    if jid >= 0 {
        let sig = container::jukebox_disc_comparator_signal(cstore.jukeboxes[jid].disc_item_id);
        return if sig < 0 { 0 } else if sig > 15 { 15 } else { sig };
    }

    let lid = container::find_lectern_dim(cstore, dim, x, y, z);
    if lid >= 0 {
        let lt = cstore.lecterns[lid];
        let sig = container::lectern_comparator_signal(lt.has_book, lt.page, lt.total_pages);
        return if sig < 0 { 0 } else if sig > 15 { 15 } else { sig };
    }

    let bid = container::find_bookshelf_dim(cstore, dim, x, y, z);
    if bid >= 0 {
        let sig = container::chiseled_bookshelf_comparator(cstore.bookshelves[bid].last_interacted_slot);
        return if sig < 0 { 0 } else if sig > 15 { 15 } else { sig };
    }

    let pid = container::find_decorated_pot_dim(cstore, dim, x, y, z);
    if pid >= 0 {
        let sig = container::decorated_pot_comparator_signal(cstore.pots[pid].item);
        return if sig < 0 { 0 } else if sig > 15 { 15 } else { sig };
    }

    let bsid = find_comparator_brewing_stand_dim(dim, x, y, z);
    if bsid >= 0 {
        let sig = container::brewing_comparator_signal(g_comp_brewing_stands[bsid]);
        return if sig < 0 { 0 } else if sig > 15 { 15 } else { sig };
    }

    let crid = find_comparator_crafter_dim(dim, x, y, z);
    if crid >= 0 {
        let sig = crafting::crafter_comparator_signal(g_comp_crafters[crid].data);
        return if sig < 0 { 0 } else if sig > 9 { 9 } else { sig };
    }

    let blk = world::get_block_dim(w, dim, x, y, z);
    _rscomp_name_buf.clear();
    blocks::append_name(blk, _rscomp_name_buf);
    if _rscomp_name_buf == "minecraft:brewing_stand" {
        var bottles: f64 = 0.0;
        if get_prop_bool(blk, "has_bottle_0") { bottles += 1.0; }
        if get_prop_bool(blk, "has_bottle_1") { bottles += 1.0; }
        if get_prop_bool(blk, "has_bottle_2") { bottles += 1.0; }
        let out: i32 = comparator_fullness_signal(bottles, 5, bottles > 0.0);
        return out;
    }
    let bs, has_bs = comparator_blockstate_signal_checked(blk);
    if has_bs {
        let out: i32 = bs;
        return out;
    }
    if block_has_analog_signal(blk) { return 0; }
    return -1;
}

// Vanilla Java 26.3 container fullness formula:
//   empty -> 0; otherwise floor((sum(count / max_stack) / total_slots) * 14) + 1  (1..15).
fn comparator_container_signal_dim(cstore: container::Store&, w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    let sig = comparator_container_signal_opt_dim(cstore, w, dim, x, y, z);
    return if sig <= 0 { 0 } else if sig > 15 { 15 } else { sig as u8 };
}

fn comparator_container_signal(cstore: container::Store&, w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    return comparator_container_signal_dim(cstore, w, world::DIM_OVERWORLD, x, y, z);
}

fn comparator_side_input_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, f: u8) -> u8 {
    var best: u8 = 0;
    let sides: u8[2] = [dir_left(f), dir_right(f)];
    for s in sides {
        if s == DIR_NONE { continue; }
        let sx = x + dir_dx(s);
        let sz = z + dir_dz(s);
        let sb = world::get_block_dim(w, dim, sx, y, sz);
        var p: u8 = 0;
        if is_redstone_wire(sb) {
            p = wire_power_of(sb);
        } else if is_redstone_block_solid(sb) {
            p = 15;
        } else if is_repeater(sb) && get_facing(sb) == s && get_prop_bool(sb, "powered") {
            p = 15;
        } else if is_comparator(sb) && get_facing(sb) == s {
            p = get_comparator_output(dim, sx, y, sz);
            if p == 0 && get_prop_bool(sb, "powered") { p = 15; }
        }
        if p > best { best = p; }
    }
    return best;
}

fn comparator_side_input(w: world::World&, x: i32, y: i32, z: i32, f: u8) -> u8 {
    return comparator_side_input_dim(w, world::DIM_OVERWORLD, x, y, z, f);
}

fn compute_comparator_output_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, id: u16, container_rear: i32) -> u8 {
    let f = get_facing(id);
    var rear = diode_back_input_power_dim(w, dim, x, y, z, f);
    // Vanilla Java 26.3 ComparatorBlock.getInputSignal: analog output directly behind overrides
    // redstone signal; through 1 opaque conductor, overrides only when rear < 15 (MC-64394).
    let bx = x + dir_dx(f);
    let bz = z + dir_dz(f);
    let back = world::get_block_dim(w, dim, bx, y, bz);
    if container_rear >= 0 {
        let cr: u8 = if container_rear > 15 { 15 } else { container_rear as u8 };
        if block_has_analog_signal(back) {
            rear = cr;
        } else if is_opaque_conductor(back) {
            let b2 = world::get_block_dim(w, dim, bx + dir_dx(f), y, bz + dir_dz(f));
            if block_has_analog_signal(b2) {
                if rear < 15 { rear = cr; }
            } else if cr > rear {
                rear = cr;
            }
        } else if cr > rear {
            rear = cr;
        }
    } else {
        let bs, has_bs = comparator_blockstate_signal_checked(back);
        if has_bs {
            rear = bs;
        } else if rear < 15 && is_opaque_conductor(back) {
            let b2 = world::get_block_dim(w, dim, bx + dir_dx(f), y, bz + dir_dz(f));
            let bs2, has_bs2 = comparator_blockstate_signal_checked(b2);
            if has_bs2 { rear = bs2; }
        }
    }

    let side = comparator_side_input_dim(w, dim, x, y, z, f);
    _rscomp_st_buf.clear();
    blocks::append_canonical_state(id, _rscomp_st_buf);
    _rscomp_val_buf.clear();
    let is_sub = get_prop_value(_rscomp_st_buf, "mode", _rscomp_val_buf) && _rscomp_val_buf == "subtract";

    if is_sub {
        return if rear > side { rear - side } else { 0 };
    }
    if rear == 0 { return 0; }
    return if rear >= side { rear } else { 0 };
}

fn compute_comparator_output(w: world::World&, x: i32, y: i32, z: i32, id: u16, container_rear: i32) -> u8 {
    return compute_comparator_output_dim(w, world::DIM_OVERWORLD, x, y, z, id, container_rear);
}

// Returns true when `id` is a block-entity analog container without a self-sufficient blockstate
// analog signal (so its comparator output lives in `container::Store`).
fn block_is_entity_analog_container(id: u16) -> bool {
    let _, has_bs = comparator_blockstate_signal_checked(id);
    if has_bs { return false; }
    return block_has_analog_signal(id);
}

// Returns true when a comparator at `(dim, x, y, z)` facing `f` reads a block-entity analog
// container directly behind it or behind 1 opaque conductor (unless `back` itself has a
// blockstate analog signal, which takes precedence in Vanilla getInputSignal).
fn comparator_has_entity_container_rear_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, f: u8) -> bool {
    if f == DIR_NONE { return false; }
    let bx = x + dir_dx(f);
    let bz = z + dir_dz(f);
    let back = world::get_block_dim(w, dim, bx, y, bz);
    let _, back_has_bs = comparator_blockstate_signal_checked(back);
    if back_has_bs { return false; }
    if block_has_analog_signal(back) { return true; }
    if is_opaque_conductor(back) {
        let b2 = world::get_block_dim(w, dim, bx + dir_dx(f), y, bz + dir_dz(f));
        return block_is_entity_analog_container(b2);
    }
    return false;
}

fn schedule_comparator_check_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_comparator(cur) { return; }
    let f = get_facing(cur);
    let want_out = compute_comparator_output_dim(w, dim, x, y, z, cur, -1);
    let cur_out = get_comparator_output(dim, x, y, z);
    let cur_powered = get_prop_bool(cur, "powered");
    // BH-R1-039: Without container::Store here, `want_out` reads 0 for block-entity analog
    // containers. Always schedule a 2-tick refresh on neighbor update so
    // `tick_comparator_with_containers` evaluates real fullness; `tick_comparator_core`
    // exits without propagating when unchanged, preventing any infinite tick loop.
    let needs_container_refresh = comparator_has_entity_container_rear_dim(w, dim, x, y, z, f);
    if want_out != cur_out || (want_out > 0) != cur_powered || needs_container_refresh {
        // Vanilla Java 26.3 ComparatorBlock.checkTickOnNeighbor: HIGH (-1) into diode, else NORMAL (0).
        let prio: i8 = if diode_should_prioritize_dim(w, dim, x, y, z, cur) {
            TICK_PRIORITY_HIGH
        } else {
            TICK_PRIORITY_NORMAL
        };
        world::schedule_tick(w, dim, x, y, z, 2, world::TICK_KIND_REDSTONE, prio);
    }
}

fn schedule_comparator_check(w: world::World&, x: i32, y: i32, z: i32) {
    schedule_comparator_check_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// --- Observer Notification ---------------------------------------------------------

// Notifies any adjacent observer in `dim` whose face looks at (bx, by, bz) to emit a 2-tick pulse.
fn notify_observers_dim(w: world::World&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    var triggered: i32 = 0;
    for d in 6 {
        let dir = d as u8;
        let ox = bx + dir_dx(dir);
        let oy = by + dir_dy(dir);
        let oz = bz + dir_dz(dir);
        let ob = world::get_block_dim(w, dim, ox, oy, oz);
        if is_observer(ob) {
            // Observer at (ox,oy,oz) watches (bx,by,bz) iff observer's facing == dir_opposite(dir)
            if get_facing(ob) == dir_opposite(dir) && !get_prop_bool(ob, "powered") {
                world::schedule_tick(w, dim, ox, oy, oz, 2, world::TICK_KIND_REDSTONE, TICK_PRIORITY_NORMAL);
                triggered++;
            }
        }
    }
    return triggered;
}

fn notify_observers(w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    return notify_observers_dim(w, world::DIM_OVERWORLD, bx, by, bz);
}

// --- Button Pulse Durations & Pressure Plate Signal Formulas (Vanilla Java 26.3) ---

// Vanilla Java 26.3 button pulse durations: 20 ticks for stone/polished blackstone, 30 ticks for wood.
fn button_pulse_ticks(id: u16) -> i64 {
    _rscomp_name_buf.clear();
    blocks::append_name(id, _rscomp_name_buf);
    if has_sub(_rscomp_name_buf, "stone_button") || has_sub(_rscomp_name_buf, "blackstone_button") {
        return 20;
    }
    return 30;
}

// Vanilla Java 26.3 pressure plate signal strength (0..15):
// - light_weighted_pressure_plate (gold): clamp(entity_count, 0, 15)
// - heavy_weighted_pressure_plate (iron): entity_count == 0 ? 0 : min(15, ceil(entity_count / 10))
// - stone / polished blackstone: 15 iff entity_count > 0 && has_living
// - wooden plates: 15 iff entity_count > 0
fn pressure_plate_signal(id: u16, entity_count: i32, has_living: bool) -> u8 {
    if !is_pressure_plate(id) || entity_count <= 0 { return 0; }
    _rscomp_name_buf.clear();
    blocks::append_name(id, _rscomp_name_buf);
    if _rscomp_name_buf == "minecraft:light_weighted_pressure_plate" {
        return if entity_count > 15 { 15 } else { entity_count as u8 };
    }
    if _rscomp_name_buf == "minecraft:heavy_weighted_pressure_plate" {
        if entity_count >= 150 { return 15; }
        let p = (entity_count + 9) / 10;
        return if p > 15 { 15 } else { p as u8 };
    }
    if _rscomp_name_buf == "minecraft:stone_pressure_plate" || _rscomp_name_buf == "minecraft:polished_blackstone_pressure_plate" {
        return if has_living { 15 } else { 0 };
    }
    return 15;
}

// Vanilla Java 26.3 pressure plate release delay: 10 ticks for weighted plates, 20 ticks for wood/stone.
fn pressure_plate_release_delay(id: u16) -> i64 {
    _rscomp_name_buf.clear();
    blocks::append_name(id, _rscomp_name_buf);
    if has_sub(_rscomp_name_buf, "weighted_pressure_plate") { return 10; }
    return 20;
}

// --- Daylight Detector (Normal & Inverted, Vanilla Java 26.3) ----------------------

const PI_F64:                          f64 = 3.141592653589793;
const TWO_PI_F64:                      f64 = 6.283185307179586;
const DAYLIGHT_DETECTOR_TICK_INTERVAL: i64 = 20;

// Vanilla Java 26.3 DaylightDetectorBlock.updateSignalStrength formula:
// - raw = sky_light - sky_darken
// - inverted: clamp(15 - raw, 0, 15)  (no sun-angle cosine)
// - normal:   if raw > 0 -> clamp(round(raw * cos(adj_sun_angle)), 0, 15) else 0
fn compute_daylight_detector_power(sky_light: u8, sky_darken: i32, daytime: i64, inverted: bool) -> u8 {
    var sig: i32 = sky_light - sky_darken;
    if inverted {
        sig = 15 - sig;
    } else if sig > 0 {
        let tod = daytime % world::DAY_LENGTH_TICKS;
        let tod_norm: f64 = if tod < 0 { tod + world::DAY_LENGTH_TICKS } else { tod };
        let raw_frac = tod_norm / 24000.0 - 0.25;
        let d = raw_frac - floor(raw_frac);
        let e = 0.5 - cos(d * PI_F64) / 2.0;
        let time_of_day = (d * 2.0 + e) / 3.0;
        let sun_angle = time_of_day * TWO_PI_F64;
        let target_rad = if sun_angle < PI_F64 { 0.0 } else { TWO_PI_F64 };
        let adj_angle = sun_angle + (target_rad - sun_angle) * 0.2;
        let scaled = sig * cos(adj_angle);
        sig = if scaled >= 0.0 { floor(scaled + 0.5) as i32 } else { 0 };
    } else {
        sig = 0;
    }
    if sig < 0 { return 0; }
    if sig > 15 { return 15; }
    return sig as u8;
}

// Recomputes and updates a daylight detector's `power` state in-place.
// Returns true if the blockstate changed (only active in Overworld with skylight).
fn update_daylight_detector(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if dim != world::DIM_OVERWORLD { return false; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_daylight_detector(cur) { return false; }
    let inv = get_prop_bool(cur, "inverted");
    let sky = world::get_sky_light_if_loaded_dim(w, dim, x, y, z);
    let darken = world::sky_darkness(w);
    let want_p = compute_daylight_detector_power(sky, darken, w.daytime, inv);
    let cur_p = get_prop_int(cur, "power", 0);
    if cur_p == want_p { return false; }
    let next, ok = set_prop_int(cur, "power", want_p);
    if ok {
        world::set_block_dim(w, dim, x, y, z, next);
        return true;
    }
    return false;
}

// Schedules the next periodic skylight/daytime poll for an Overworld daylight detector.
fn schedule_daylight_detector_tick(w: world::World&, dim: i32, x: i32, y: i32, z: i32) {
    if dim != world::DIM_OVERWORLD { return; }
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_daylight_detector(cur) { return; }
    world::schedule_tick(w, dim, x, y, z, DAYLIGHT_DETECTOR_TICK_INTERVAL, world::TICK_KIND_REDSTONE, TICK_PRIORITY_NORMAL);
}

// --- Target Block (Vanilla Java 26.3) ----------------------------------------------

// Vanilla Java 26.3 TargetBlock.getRedstoneStrength:
// `offset_u` and `offset_v` are hit offsets from the block face center in [-0.5, 0.5].
// Bullseye (0, 0) -> 15; edge (0.5, *) -> 1.
fn target_hit_power(offset_u: f64, offset_v: f64) -> u8 {
    let au = if offset_u < 0.0 { -offset_u } else { offset_u };
    let av = if offset_v < 0.0 { -offset_v } else { offset_v };
    let max_off = if au > av { au } else { av };
    var norm = (0.5 - max_off) / 0.5;
    if norm < 0.0 { norm = 0.0; }
    if norm > 1.0 { norm = 1.0; }
    let raw = ceil(15.0 * norm) as i32;
    if raw < 1 { return 1; }
    if raw > 15 { return 15; }
    return raw as u8;
}

// Vanilla Java 26.3 target block pulse duration: 20 ticks for arrows/tridents, 8 ticks for other projectiles.
fn target_pulse_duration(is_arrow: bool) -> i64 {
    return if is_arrow { 20 } else { 8 };
}

// Activates a target block at (dim, x, y, z) with power 1..15 and schedules its reset tick.
fn trigger_target_block(w: world::World&, dim: i32, x: i32, y: i32, z: i32, power: u8, is_arrow: bool) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_target_block(cur) { return false; }
    let p_clamped: i32 = if power < 1 { 1 } else if power > 15 { 15 } else { power };
    let dur = target_pulse_duration(is_arrow);
    world::schedule_tick(w, dim, x, y, z, dur, world::TICK_KIND_REDSTONE, TICK_PRIORITY_NORMAL);
    let next, ok = set_prop_int(cur, "power", p_clamped);
    if ok {
        world::set_block_dim(w, dim, x, y, z, next);
        return true;
    }
    return false;
}

// Resets a target block's `power` back to 0 when its scheduled redstone tick expires.
fn reset_target_block(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_target_block(cur) { return false; }
    if get_prop_int(cur, "power", 0) == 0 { return false; }
    let next, ok = set_prop_int(cur, "power", 0);
    if ok {
        world::set_block_dim(w, dim, x, y, z, next);
        return true;
    }
    return false;
}
