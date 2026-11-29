// Redstone component evaluation & scheduling: torches, repeaters, comparators, and observers.
namespace redstone;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import world.world;
import world.redstone.types;
import world.redstone.power;

// --- Redstone Torch Inversion & Burnout (8 toggles in 60 ticks) --------------------

fn find_or_add_burnout(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in g_torch_burnout.len {
        if g_torch_burnout[i].dim == dim && g_torch_burnout[i].x == x &&
           g_torch_burnout[i].y == y && g_torch_burnout[i].z == z {
            return i;
        }
    }
    if g_torch_burnout.len < 128 {
        let idx = g_torch_burnout.len;
        g_torch_burnout.push(TorchBurnoutEntry { dim: dim, x: x, y: y, z: z });
        return idx;
    }
    g_torch_burnout[0] = TorchBurnoutEntry { dim: dim, x: x, y: y, z: z };
    return 0;
}

fn torch_burnout_remaining(w: world::World&, x: i32, y: i32, z: i32) -> i64 {
    for e in g_torch_burnout {
        if e.dim == world::DIM_OVERWORLD && e.x == x && e.y == y && e.z == z {
            if w.age < e.burned_until { return e.burned_until - w.age; }
            return 0;
        }
    }
    return 0;
}

fn is_torch_burned_out(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return torch_burnout_remaining(w, x, y, z) > 0;
}

// Records a torch toggle at `now_tick` and returns true if the torch just burned out (>= 8 toggles in 60 ticks).
fn record_torch_toggle(dim: i32, x: i32, y: i32, z: i32, now_tick: i64) -> bool {
    let idx = find_or_add_burnout(dim, x, y, z);
    // Prune timestamps older than 60 ticks
    var kept: i64[8] = [0; 8];
    var kc:   u8     = 0;
    for i in g_torch_burnout[idx].count as i64 {
        let t = g_torch_burnout[idx].ticks[i];
        if now_tick - t <= TORCH_BURNOUT_WINDOW {
            if kc < 8 {
                kept[kc] = t;
                kc++;
            }
        }
    }
    if kc < 8 {
        kept[kc] = now_tick;
        kc++;
    } else {
        // Shift left and append newest
        for i in 7 { kept[i] = kept[i + 1]; }
        kept[7] = now_tick;
    }
    g_torch_burnout[idx].ticks = kept;
    g_torch_burnout[idx].count = kc;
    if kc >= TORCH_BURNOUT_LIMIT {
        g_torch_burnout[idx].burned_until = now_tick + TORCH_BURNOUT_COOLDOWN;
        return true;
    }
    return false;
}

fn torch_should_be_unlit(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    let att = mounted_attach_dir(id);
    if att == DIR_NONE { return false; }
    let ax = x + dir_dx(att);
    let ay = y + dir_dy(att);
    let az = z + dir_dz(att);
    let exclude = dir_opposite(att);
    // Attached block is powered iff any direct neighbor (other than the torch itself)
    // emits power into it (never conducts through a second opaque block).
    for d in 6 {
        let dir = d as u8;
        if dir == exclude { continue; }
        let nx = ax + dir_dx(dir);
        let ny = ay + dir_dy(dir);
        let nz = az + dir_dz(dir);
        if emitted_power_in_dir(w, nx, ny, nz, dir_opposite(dir), false, true) > 0 {
            return true;
        }
    }
    return false;
}

fn schedule_torch_check(w: world::World&, x: i32, y: i32, z: i32) {
    let id = world::get_block(w, x, y, z);
    if !is_redstone_torch(id) { return; }
    let cur_lit = get_prop_bool(id, "lit");
    let want_unlit = torch_should_be_unlit(w, x, y, z, id);
    if cur_lit == want_unlit {
        let rem = torch_burnout_remaining(w, x, y, z);
        if !cur_lit && rem > 0 {
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, rem, world::TICK_KIND_REDSTONE, 0);
        } else {
            world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 2, world::TICK_KIND_REDSTONE, 0);
        }
    }
}

// --- Repeater Delays (2/4/6/8 ticks) & Locking -------------------------------------

// Returns true if a powered repeater or comparator points into the side of this repeater.
fn repeater_is_locked(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    let f = get_facing(id);
    let sides: u8[2] = [dir_left(f), dir_right(f)];
    for s in sides {
        if s == DIR_NONE { continue; }
        let sx = x + dir_dx(s);
        let sz = z + dir_dz(s);
        let sb = world::get_block(w, sx, y, sz);
        if is_repeater(sb) || is_comparator(sb) {
            // Side diode outputs into (x,y,z) iff its output dir == dir_opposite(s), i.e., its facing == s
            if get_facing(sb) == s && get_prop_bool(sb, "powered") {
                return true;
            }
        }
    }
    return false;
}

// Reads back-input signal (0..15) for a repeater or comparator facing `f` (back is in direction `f`).
fn diode_back_input_power(w: world::World&, x: i32, y: i32, z: i32, f: u8) -> u8 {
    let bx = x + dir_dx(f);
    let bz = z + dir_dz(f);
    let back = world::get_block(w, bx, y, bz);
    let direct = emitted_power_in_dir(w, bx, y, bz, dir_opposite(f), false, true);
    if direct > 0 { return direct; }
    if is_opaque_conductor(back) {
        return get_opaque_received_power(w, bx, y, bz);
    }
    return 0;
}

fn update_repeater_state(w: world::World&, x: i32, y: i32, z: i32, changed: ChangedBlock[>..]&) -> bool {
    var cur = world::get_block(w, x, y, z);
    if !is_repeater(cur) { return false; }

    if !can_survive(w, x, y, z, cur) {
        world::set_block(w, x, y, z, blocks::AIR);
        changed.push(ChangedBlock { x: x, y: y, z: z, state: blocks::AIR });
        return true;
    }

    let now_locked = repeater_is_locked(w, x, y, z, cur);
    let was_locked = get_prop_bool(cur, "locked");
    if now_locked != was_locked {
        let lnext, lok = set_bool_prop(cur, "locked", now_locked);
        if lok {
            world::set_block(w, x, y, z, lnext);
            changed.push(ChangedBlock { x: x, y: y, z: z, state: lnext });
            cur = lnext;
        }
    }
    if now_locked { return false; }

    let cur_powered = get_prop_bool(cur, "powered");
    let want_powered = diode_back_input_power(w, x, y, z, get_facing(cur)) > 0;
    if cur_powered != want_powered {
        let delay_setting = get_prop_int(cur, "delay", 1);
        let delay_clamped = if delay_setting < 1 { 1 } else if delay_setting > 4 { 4 } else { delay_setting };
        let delay_ticks: i64 = (delay_clamped as i64) * 2;
        world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, delay_ticks, world::TICK_KIND_REDSTONE, 0);
    }
    return false;
}

// --- Comparator: Compare/Subtract Modes & Container Fullness (0..15) ---------------

const COMP_SIG_CACHED: u8 = 0x80;
var g_comp_sig_cache: u8[>..] = [];

// Reads comparator analog signal (0..15) from blockstate-only containers (composter, cauldron,
// cake, beehive, respawn anchor, end portal frame, jukebox). Cached O(1) by block state ID.
fn comparator_blockstate_signal(id: u16) -> u8 {
    let idx = id as i64;
    if idx < g_comp_sig_cache.len && (g_comp_sig_cache[idx] & COMP_SIG_CACHED) != 0 {
        return g_comp_sig_cache[idx] & 0x0F;
    }
    while g_comp_sig_cache.len <= idx { g_comp_sig_cache.push(0); }
    var sig:  u8      = 0;
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:composter" {
        let lvl = get_prop_int(id, "level", 0);
        sig = if lvl < 0 { 0 } else if lvl > 8 { 8 } else { lvl as u8 };
    } else if name == "minecraft:water_cauldron" || name == "minecraft:powder_snow_cauldron" {
        let lvl = get_prop_int(id, "level", 0);
        sig = if lvl < 0 { 0 } else if lvl > 3 { 3 } else { lvl as u8 };
    } else if name == "minecraft:lava_cauldron" {
        sig = 3;
    } else if name == "minecraft:cake" {
        let rem = 7 - get_prop_int(id, "bites", 0);
        sig = if rem <= 0 { 0 } else { (rem * 2) as u8 };
    } else if name == "minecraft:beehive" || name == "minecraft:bee_nest" {
        let honey = get_prop_int(id, "honey_level", 0);
        sig = if honey < 0 { 0 } else if honey > 5 { 5 } else { honey as u8 };
    } else if name == "minecraft:respawn_anchor" {
        sig = match get_prop_int(id, "charges", 0) {
            1 => 3,
            2 => 7,
            3 => 11,
            4 => 15,
            _ => 0,
        };
    } else if name == "minecraft:end_portal_frame" {
        sig = if get_prop_bool(id, "eye") { 15 } else { 0 };
    } else if name == "minecraft:jukebox" {
        sig = if get_prop_bool(id, "has_record") { 15 } else { 0 };
    }
    g_comp_sig_cache[idx] = COMP_SIG_CACHED | (sig & 0x0F);
    return sig;
}

// Vanilla Java 26.3 container fullness formula:
//   empty -> 0; otherwise floor((sum(count / max_stack) / total_slots) * 14) + 1  (1..15).
fn comparator_container_signal(cstore: container::Store&, w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    let cid = container::find_chest(cstore, x, y, z);
    if cid >= 0 {
        let partner = container::find_adjacent_chest(cstore, x, y, z);
        var sum: f64 = 0.0;
        var has_any = false;
        let total_slots: f64 = if partner >= 0 { 54.0 } else { 27.0 };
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
        if !has_any { return 0; }
        let sig = ((sum / total_slots) * 14.0) as i32 + 1;
        return if sig > 15 { 15 } else { sig as u8 };
    }

    let fid = container::find_furnace(cstore, x, y, z);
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
        if !has_any { return 0; }
        let sig = ((sum / 3.0) * 14.0) as i32 + 1;
        return if sig > 15 { 15 } else { sig as u8 };
    }

    let blk = world::get_block(w, x, y, z);
    return comparator_blockstate_signal(blk);
}

fn comparator_side_input(w: world::World&, x: i32, y: i32, z: i32, f: u8) -> u8 {
    var best: u8 = 0;
    let sides: u8[2] = [dir_left(f), dir_right(f)];
    for s in sides {
        if s == DIR_NONE { continue; }
        let sx = x + dir_dx(s);
        let sz = z + dir_dz(s);
        let sb = world::get_block(w, sx, y, sz);
        var p: u8 = 0;
        if is_redstone_wire(sb) {
            p = wire_power_of(sb);
        } else if is_redstone_block_solid(sb) {
            p = 15;
        } else if is_repeater(sb) && get_facing(sb) == s && get_prop_bool(sb, "powered") {
            p = 15;
        } else if is_comparator(sb) && get_facing(sb) == s {
            p = get_comparator_output(world::DIM_OVERWORLD, sx, y, sz);
            if p == 0 && get_prop_bool(sb, "powered") { p = 15; }
        }
        if p > best { best = p; }
    }
    return best;
}

fn compute_comparator_output(w: world::World&, x: i32, y: i32, z: i32, id: u16, container_rear: i32) -> u8 {
    let f = get_facing(id);
    var rear = diode_back_input_power(w, x, y, z, f);
    if container_rear >= 0 {
        let cr: u8 = if container_rear > 15 { 15 } else { container_rear as u8 };
        if cr > rear { rear = cr; }
    } else {
        let bx = x + dir_dx(f);
        let bz = z + dir_dz(f);
        let back = world::get_block(w, bx, y, bz);
        let bs = comparator_blockstate_signal(back);
        if bs > rear { rear = bs; }
        // Vanilla: comparator also reads a container through 1 opaque block behind it
        if is_opaque_conductor(back) && rear < 15 {
            let b2 = world::get_block(w, bx + dir_dx(f), y, bz + dir_dz(f));
            let bs2 = comparator_blockstate_signal(b2);
            if bs2 > rear { rear = bs2; }
        }
    }

    let side = comparator_side_input(w, x, y, z, f);
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var mode_val: u8[>..] = [];
    let is_sub = get_prop_value(st, "mode", mode_val) && mode_val == "subtract";

    if is_sub {
        return if rear > side { rear - side } else { 0 };
    }
    if rear == 0 { return 0; }
    return if rear >= side { rear } else { 0 };
}

fn schedule_comparator_check(w: world::World&, x: i32, y: i32, z: i32) {
    let cur = world::get_block(w, x, y, z);
    if !is_comparator(cur) { return; }
    let want_out = compute_comparator_output(w, x, y, z, cur, -1);
    let cur_out = get_comparator_output(world::DIM_OVERWORLD, x, y, z);
    let cur_powered = get_prop_bool(cur, "powered");
    if want_out != cur_out || (want_out > 0) != cur_powered {
        world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 2, world::TICK_KIND_REDSTONE, 0);
    }
}

// --- Observer Notification ---------------------------------------------------------

// Notifies any adjacent observer whose face looks at (bx, by, bz) to emit a 2-tick pulse.
fn notify_observers(w: world::World&, bx: i32, by: i32, bz: i32) -> i32 {
    var triggered: i32 = 0;
    for d in 6 {
        let dir = d as u8;
        let ox = bx + dir_dx(dir);
        let oy = by + dir_dy(dir);
        let oz = bz + dir_dz(dir);
        let ob = world::get_block(w, ox, oy, oz);
        if is_observer(ob) {
            // Observer at (ox,oy,oz) watches (bx,by,bz) iff observer's facing == dir_opposite(dir)
            if get_facing(ob) == dir_opposite(dir) && !get_prop_bool(ob, "powered") {
                world::schedule_tick(w, world::DIM_OVERWORLD, ox, oy, oz, 2, world::TICK_KIND_REDSTONE, 0);
                triggered++;
            }
        }
    }
    return triggered;
}
