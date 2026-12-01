// Redstone component evaluation & scheduling: torches, repeaters, comparators, observers,
// daylight detectors, target blocks, buttons, and pressure plates.
namespace redstone;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import gameplay.container;
import world.world;
import world.redstone.types;
import world.redstone.power;

// Vanilla Java 26.3 TickPriority ordering (lower value executes earlier on the same tick)
const TICK_PRIORITY_EXTREMELY_HIGH: i8 = -3;
const TICK_PRIORITY_VERY_HIGH:      i8 = -2;
const TICK_PRIORITY_HIGH:           i8 = -1;
const TICK_PRIORITY_NORMAL:         i8 = 0;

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

fn torch_burnout_remaining_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for e in g_torch_burnout {
        if e.dim == dim && e.x == x && e.y == y && e.z == z {
            if w.age < e.burned_until { return e.burned_until - w.age; }
            return 0;
        }
    }
    return 0;
}

fn torch_burnout_remaining(w: world::World&, x: i32, y: i32, z: i32) -> i64 {
    return torch_burnout_remaining_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_torch_burned_out(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return torch_burnout_remaining(w, x, y, z) > 0;
}

// Records a torch toggle at `now_tick` and returns true if the torch just burned out (>= 8 toggles in 60 ticks).
fn record_torch_toggle(dim: i32, x: i32, y: i32, z: i32, now_tick: i64) -> bool {
    let idx = find_or_add_burnout(dim, x, y, z);
    if idx < 0 || idx >= g_torch_burnout.len { return false; }
    // Prune timestamps older than 60 ticks
    var kept: i64[8] = [0; 8];
    var kc:   u8     = 0;
    let raw_cnt = g_torch_burnout[idx].count as i64;
    let cnt = if raw_cnt > 8 { 8 } else { raw_cnt };
    for i in cnt {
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
    // 1. Attached block itself emits power toward the torch (e.g. torch mounted on a redstone block or active target).
    if emitted_power_in_dir(w, ax, ay, az, exclude, false, true) > 0 {
        return true;
    }
    // 2. If attached block is an opaque redstone conductor, check whether any of its 5 other
    //    neighbors provides strong power or wire signal into it (Vanilla Java SignalGetter.getSignal).
    let attached = world::get_block(w, ax, ay, az);
    if !is_opaque_conductor(attached) { return false; }
    for d in 6 {
        let dir = d as u8;
        if dir == exclude { continue; }
        let nx = ax + dir_dx(dir);
        let ny = ay + dir_dy(dir);
        let nz = az + dir_dz(dir);
        if emitted_power_in_dir(w, nx, ny, nz, dir_opposite(dir), true, true) > 0 {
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

// --- Repeater Delays (2/4/6/8 ticks), Locking & Diode Priority ---------------------

// Vanilla Java 26.3 DiodeBlock.shouldPrioritize: returns true when this diode outputs directly
// into another diode (repeater or comparator) that is not facing the same direction.
fn diode_should_prioritize(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    let f = get_facing(id);
    let out_dir = dir_opposite(f);
    if out_dir == DIR_NONE { return false; }
    let fx = x + dir_dx(out_dir);
    let fz = z + dir_dz(out_dir);
    let front = world::get_block(w, fx, y, fz);
    if is_repeater(front) || is_comparator(front) {
        return get_facing(front) != f;
    }
    return false;
}

// Vanilla Java 26.3 DiodeBlock.checkTickOnNeighbor tick priority:
//   EXTREMELY_HIGH (-3) when facing into another diode,
//   VERY_HIGH (-2) when currently powered (turning OFF),
//   HIGH (-1) when currently unpowered (turning ON).
fn diode_tick_priority(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> i8 {
    if diode_should_prioritize(w, x, y, z, id) {
        return TICK_PRIORITY_EXTREMELY_HIGH;
    }
    if get_prop_bool(id, "powered") {
        return TICK_PRIORITY_VERY_HIGH;
    }
    return TICK_PRIORITY_HIGH;
}

// Returns true if a powered repeater or comparator points into the side of this repeater.
fn repeater_is_locked(w: world::World&, x: i32, y: i32, z: i32, id: u16) -> bool {
    let f = get_facing(id);
    let sides: u8[2] = [dir_left(f), dir_right(f)];
    for s in sides {
        if s == DIR_NONE { continue; }
        let sx = x + dir_dx(s);
        let sz = z + dir_dz(s);
        let sb = world::get_block(w, sx, y, sz);
        if is_repeater(sb) {
            // Side repeater outputs into (x,y,z) iff its output dir == dir_opposite(s), i.e., its facing == s
            if get_facing(sb) == s && get_prop_bool(sb, "powered") {
                return true;
            }
        } else if is_comparator(sb) {
            if get_facing(sb) == s && (get_prop_bool(sb, "powered") || get_comparator_output(world::DIM_OVERWORLD, sx, y, sz) > 0) {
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
        let prio = diode_tick_priority(w, x, y, z, cur);
        world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, delay_ticks, world::TICK_KIND_REDSTONE, prio);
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
    } else if has_sub(name, "copper_bulb") {
        sig = if get_prop_bool(id, "lit") { 15 } else { 0 };
    }
    while g_comp_sig_cache.len <= idx { g_comp_sig_cache.push(0); }
    if idx < g_comp_sig_cache.len {
        g_comp_sig_cache[idx] = COMP_SIG_CACHED | (sig & 0x0F);
    }
    return sig;
}

// Vanilla Java 26.3 container fullness formula:
//   empty -> 0; otherwise floor(1 + 14 * (fill_sum / total_slots)) clamped to 1..15.
fn comparator_fullness_signal(fill_sum: f64, total_slots: i32, has_any: bool) -> u8 {
    if !has_any || total_slots <= 0 { return 0; }
    let sig = (floor((fill_sum / total_slots) * 14.0) as i32) + 1;
    if sig < 1 { return 1; }
    if sig > 15 { return 15; }
    return sig as u8;
}

// Vanilla Java 26.3 container fullness formula:
//   empty -> 0; otherwise floor((sum(count / max_stack) / total_slots) * 14) + 1  (1..15).
fn comparator_container_signal(cstore: container::Store&, w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    let cid = container::find_chest(cstore, x, y, z);
    if cid >= 0 {
        let partner = container::find_adjacent_chest(cstore, x, y, z);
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
        return comparator_fullness_signal(sum, total_slots, has_any);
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
        return comparator_fullness_signal(sum, 3, has_any);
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
        let prio = diode_tick_priority(w, x, y, z, cur);
        world::schedule_tick(w, world::DIM_OVERWORLD, x, y, z, 2, world::TICK_KIND_REDSTONE, prio);
    }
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
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if has_sub(name, "stone_button") || has_sub(name, "blackstone_button") {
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
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:light_weighted_pressure_plate" {
        return if entity_count > 15 { 15 } else { entity_count as u8 };
    }
    if name == "minecraft:heavy_weighted_pressure_plate" {
        let p = (entity_count + 9) / 10;
        return if p > 15 { 15 } else { p as u8 };
    }
    if name == "minecraft:stone_pressure_plate" || name == "minecraft:polished_blackstone_pressure_plate" {
        return if has_living { 15 } else { 0 };
    }
    return 15;
}

// Vanilla Java 26.3 pressure plate release delay: 10 ticks for weighted plates, 20 ticks for wood/stone.
fn pressure_plate_release_delay(id: u16) -> i64 {
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if has_sub(name, "weighted_pressure_plate") { return 10; }
    return 20;
}

// --- Daylight Detector (Normal & Inverted, Vanilla Java 26.3) ----------------------

const PI_F64:                          f64 = 3.141592653589793;
const TWO_PI_F64:                      f64 = 6.283185307179586;
const DAYLIGHT_DETECTOR_TICK_INTERVAL: i64 = 10;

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
