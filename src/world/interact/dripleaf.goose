// Big Dripleaf (minecraft:big_dripleaf) tilt state machine (Java 26.3 & Bedrock 1.26.66 parity).
// Vanilla timing:
//   - Standing on unpowered big_dripleaf:
//       tilt=none -> immediately tilt=unstable (10 ticks) -> tilt=partial (10 ticks) -> tilt=full (100 ticks) -> tilt=none
//   - Stepping off while unstable or partial resets immediately to tilt=none.
//   - While tilt=full, the leaf has no top collision (player falls through) and resets after 100 ticks (5s).
//   - Any redstone power locks the leaf at tilt=none (and immediately resets a tilted leaf).
//
// Public invariants:
// - Active tilted leaves are tracked in a bounded inline table `g_dripleafs: DripleafEntry[..128]` (zero heap growth).
// - `reset_dripleaf_state()` clears all active entries for deterministic world/test resets.
namespace interact;

import std;
import gameplay.blocks;
import world.world;
import world.redstone;

const DRIPLEAF_NONE:     u8 = 0;
const DRIPLEAF_UNSTABLE: u8 = 1;
const DRIPLEAF_PARTIAL:  u8 = 2;
const DRIPLEAF_FULL:     u8 = 3;

const DRIPLEAF_UNSTABLE_TICKS: i64 = 10;
const DRIPLEAF_PARTIAL_TICKS:  i64 = 10;
const DRIPLEAF_FULL_TICKS:     i64 = 100;
const DRIPLEAF_MAX_ACTIVE:     i64 = 128;
const widr_i64_max:            i64 = 9223372036854775807;

fn widr_add_ticks(base: i64, delta: i64) -> i64 {
    if delta > 0 && base > widr_i64_max - delta {
        return widr_i64_max;
    }
    return base + delta;
}

struct DripleafEvent {
    x:             i32      = 0,
    y:             i32      = 0,
    z:             i32      = 0,
    new_state:     u16      = 0,
    has_sound:     bool     = false,
    java_sound:    u8[..48] = "",
    bedrock_sound: u8[..48] = "",
    volume:        f32      = 1.0,
    pitch:         f32      = 1.0,
    dim:           i32      = 0,
}

struct DripleafEntry {
    dim:       i32  = 0,
    x:         i32  = 0,
    y:         i32  = 0,
    z:         i32  = 0,
    stage:     u8   = DRIPLEAF_NONE,
    next_tick: i64  = 0,
    occupied:  bool = false,
}

var g_dripleafs:               DripleafEntry[..128] = [];
var g_big_dripleaf_default_id: u16                  = 0;

fn reset_dripleaf_state() {
    g_dripleafs.clear();
}

fn dripleaf_active_count() -> i64 {
    return g_dripleafs.len;
}

fn is_big_dripleaf(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    if g_big_dripleaf_default_id == 0 {
        g_big_dripleaf_default_id = blocks::default_state_id(blocks::id_by_name("minecraft:big_dripleaf"));
    }
    return g_big_dripleaf_default_id != 0 && blocks::default_state_id(id) == g_big_dripleaf_default_id;
}

fn get_dripleaf_tilt_stage(id: u16) -> u8 {
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    var val: u8[>..] = [];
    if !redstone::get_prop_value(st, "tilt", val) { return DRIPLEAF_NONE; }
    if val == "unstable" { return DRIPLEAF_UNSTABLE; }
    if val == "partial" { return DRIPLEAF_PARTIAL; }
    if val == "full" { return DRIPLEAF_FULL; }
    return DRIPLEAF_NONE;
}

fn is_big_dripleaf_full_tilt(id: u16) -> bool {
    if !is_big_dripleaf(id) { return false; }
    return get_dripleaf_tilt_stage(id) == DRIPLEAF_FULL;
}

fn big_dripleaf_has_collision(id: u16) -> bool {
    if !is_big_dripleaf(id) { return false; }
    return get_dripleaf_tilt_stage(id) != DRIPLEAF_FULL;
}

fn is_dripleaf_powered_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return redstone::get_power_into_component_dim(w, dim, x, y, z, redstone::DIR_NONE) > 0;
}

fn is_dripleaf_powered(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_dripleaf_powered_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn find_dripleaf_entry(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in g_dripleafs.len {
        let e = g_dripleafs[i];
        if e.dim == dim && e.x == x && e.y == y && e.z == z {
            return i;
        }
    }
    return -1;
}

fn remove_dripleaf_entry(idx: i64) {
    if idx < 0 || idx >= g_dripleafs.len { return; }
    let last = g_dripleafs.len - 1;
    if idx != last {
        g_dripleafs[idx] = g_dripleafs[last];
    }
    let _ = g_dripleafs.pop();
}

fn upsert_dripleaf_entry(idx: i64, entry: DripleafEntry) {
    if idx >= 0 && idx < g_dripleafs.len {
        g_dripleafs[idx] = entry;
        return;
    }
    if g_dripleafs.len < DRIPLEAF_MAX_ACTIVE {
        g_dripleafs.push(entry);
        return;
    }
    // Table is full: evict the earliest-expiring entry to avoid thrashing slot 0.
    var evict_idx: i64 = 0;
    var min_tick:  i64 = g_dripleafs[0].next_tick;
    for i in g_dripleafs.len {
        if g_dripleafs[i].next_tick < min_tick {
            min_tick = g_dripleafs[i].next_tick;
            evict_idx = i;
        }
    }
    g_dripleafs[evict_idx] = entry;
}

fn copy_sound_str48(src: const u8[:]) -> u8[..48] {
    var out: u8[..48] = "";
    for i in src.len {
        if i >= 48 { break; }
        out.push(src[i]);
    }
    return out;
}

fn push_dripleaf_event(
    out_events: DripleafEvent[>..]&,
    dim:        i32,
    x:          i32,
    y:          i32,
    z:          i32,
    new_state:  u16,
    tilt_down:  bool,
) {
    let jsnd: const u8[:] = if tilt_down { "minecraft:block.big_dripleaf.tilt_down" } else { "minecraft:block.big_dripleaf.tilt_up" };
    let bsnd: const u8[:] = if tilt_down { "tilt_down.big_dripleaf" } else { "tilt_up.big_dripleaf" };
    out_events.push(DripleafEvent {
        x:             x,
        y:             y,
        z:             z,
        new_state:     new_state,
        has_sound:     true,
        java_sound:    copy_sound_str48(jsnd),
        bedrock_sound: copy_sound_str48(bsnd),
        volume:        1.0,
        pitch:         1.0,
        dim:           dim,
    });
}

// Updates Big Dripleaf state when redstone neighbor power changes at `(x, y, z)`.
// If powered while tilted, immediately resets to tilt=none and emits a tilt_up event.
fn on_dripleaf_redstone_change(
    w:          world::World&,
    dim:        i32,
    x:          i32,
    y:          i32,
    z:          i32,
    out_events: DripleafEvent[>..]&,
) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    let idx = find_dripleaf_entry(dim, x, y, z);
    if !is_big_dripleaf(cur) {
        if idx >= 0 { remove_dripleaf_entry(idx); }
        return false;
    }
    if !is_dripleaf_powered_dim(w, dim, x, y, z) {
        return false;
    }
    if idx >= 0 { remove_dripleaf_entry(idx); }
    if get_dripleaf_tilt_stage(cur) != DRIPLEAF_NONE {
        let next, ok = redstone::set_prop_str(cur, "tilt", "none");
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            push_dripleaf_event(out_events, dim, x, y, z, next, false);
            return true;
        }
    }
    return false;
}

// Dimension-aware Big Dripleaf step handler (`standing == true` on, `false` off).
// Appends any block-state change + sound to `out_events` and returns true if the block changed.
fn step_big_dripleaf_dim(
    w:          world::World&,
    dim:        i32,
    x:          i32,
    y:          i32,
    z:          i32,
    standing:   bool,
    out_events: DripleafEvent[>..]&,
) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    let idx = find_dripleaf_entry(dim, x, y, z);
    if !is_big_dripleaf(cur) {
        if idx >= 0 { remove_dripleaf_entry(idx); }
        return false;
    }

    let cur_stage = get_dripleaf_tilt_stage(cur);

    // Redstone power locks big_dripleaf upright (tilt=none).
    if is_dripleaf_powered_dim(w, dim, x, y, z) {
        if idx >= 0 { remove_dripleaf_entry(idx); }
        if cur_stage != DRIPLEAF_NONE {
            let next, ok = redstone::set_prop_str(cur, "tilt", "none");
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                push_dripleaf_event(out_events, dim, x, y, z, next, false);
                return true;
            }
        }
        return false;
    }

    if standing {
        if cur_stage == DRIPLEAF_NONE {
            let next, ok = redstone::set_prop_str(cur, "tilt", "unstable");
            if !ok { return false; }
            world::set_block_dim(w, dim, x, y, z, next);
            let entry = DripleafEntry {
                dim:       dim,
                x:         x,
                y:         y,
                z:         z,
                stage:     DRIPLEAF_UNSTABLE,
                next_tick: widr_add_ticks(w.age, DRIPLEAF_UNSTABLE_TICKS),
                occupied:  true,
            };
            upsert_dripleaf_entry(idx, entry);
            push_dripleaf_event(out_events, dim, x, y, z, next, true);
            return true;
        }
        if idx >= 0 {
            g_dripleafs[idx].stage = cur_stage;
            g_dripleafs[idx].occupied = cur_stage != DRIPLEAF_FULL;
        } else if cur_stage == DRIPLEAF_UNSTABLE || cur_stage == DRIPLEAF_PARTIAL {
            let delay = if cur_stage == DRIPLEAF_UNSTABLE { DRIPLEAF_UNSTABLE_TICKS } else { DRIPLEAF_PARTIAL_TICKS };
            let entry = DripleafEntry {
                dim:       dim,
                x:         x,
                y:         y,
                z:         z,
                stage:     cur_stage,
                next_tick: widr_add_ticks(w.age, delay),
                occupied:  true,
            };
            upsert_dripleaf_entry(-1, entry);
        } else if cur_stage == DRIPLEAF_FULL {
            let entry = DripleafEntry {
                dim:       dim,
                x:         x,
                y:         y,
                z:         z,
                stage:     DRIPLEAF_FULL,
                next_tick: widr_add_ticks(w.age, DRIPLEAF_FULL_TICKS),
                occupied:  false,
            };
            upsert_dripleaf_entry(-1, entry);
        }
        return false;
    }

    // Player stepped off: reset immediately if unstable or partial; full tilt stays until 100-tick timer.
    if cur_stage == DRIPLEAF_NONE {
        if idx >= 0 { remove_dripleaf_entry(idx); }
        return false;
    }
    if idx >= 0 {
        g_dripleafs[idx].stage = cur_stage;
        g_dripleafs[idx].occupied = false;
    } else if cur_stage == DRIPLEAF_FULL {
        let entry = DripleafEntry {
            dim:       dim,
            x:         x,
            y:         y,
            z:         z,
            stage:     DRIPLEAF_FULL,
            next_tick: widr_add_ticks(w.age, DRIPLEAF_FULL_TICKS),
            occupied:  false,
        };
        upsert_dripleaf_entry(-1, entry);
    }
    if cur_stage == DRIPLEAF_UNSTABLE || cur_stage == DRIPLEAF_PARTIAL {
        if idx >= 0 { remove_dripleaf_entry(idx); }
        let next, ok = redstone::set_prop_str(cur, "tilt", "none");
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            push_dripleaf_event(out_events, dim, x, y, z, next, false);
            return true;
        }
    }
    return false;
}

// Updates Big Dripleaf state when a player steps onto (`standing == true`) or off (`standing == false`) `(x, y, z)`.
// Appends any block-state change + sound to `out_events` and returns true if the block changed.
fn step_big_dripleaf(
    w:          world::World&,
    x:          i32,
    y:          i32,
    z:          i32,
    standing:   bool,
    out_events: DripleafEvent[>..]&,
) -> bool {
    return step_big_dripleaf_dim(w, world::DIM_OVERWORLD, x, y, z, standing, out_events);
}

// Advances all active Big Dripleaf tilt timers on each world tick.
// Returns the number of block transitions pushed to `out_events`.
fn tick_big_dripleaf(w: world::World&, out_events: DripleafEvent[>..]&) -> i32 {
    if g_dripleafs.len == 0 { return 0; }
    var count: i32 = 0;
    var i:     i64 = g_dripleafs.len - 1;
    while i >= 0 {
        let e = g_dripleafs[i];
        let cur = world::get_block_dim(w, e.dim, e.x, e.y, e.z);
        if !is_big_dripleaf(cur) {
            remove_dripleaf_entry(i);
            i--;
            continue;
        }
        let cur_stage = get_dripleaf_tilt_stage(cur);
        if is_dripleaf_powered_dim(w, e.dim, e.x, e.y, e.z) {
            if cur_stage != DRIPLEAF_NONE {
                let next, ok = redstone::set_prop_str(cur, "tilt", "none");
                if ok {
                    world::set_block_dim(w, e.dim, e.x, e.y, e.z, next);
                    push_dripleaf_event(out_events, e.dim, e.x, e.y, e.z, next, false);
                    count++;
                }
            }
            remove_dripleaf_entry(i);
            i--;
            continue;
        }
        if cur_stage == DRIPLEAF_NONE {
            remove_dripleaf_entry(i);
            i--;
            continue;
        }
        if w.age < e.next_tick {
            i--;
            continue;
        }
        if cur_stage == DRIPLEAF_UNSTABLE {
            if !e.occupied {
                let next, ok = redstone::set_prop_str(cur, "tilt", "none");
                if ok {
                    world::set_block_dim(w, e.dim, e.x, e.y, e.z, next);
                    push_dripleaf_event(out_events, e.dim, e.x, e.y, e.z, next, false);
                    count++;
                }
                remove_dripleaf_entry(i);
            } else {
                let next, ok = redstone::set_prop_str(cur, "tilt", "partial");
                if ok {
                    world::set_block_dim(w, e.dim, e.x, e.y, e.z, next);
                    g_dripleafs[i].stage = DRIPLEAF_PARTIAL;
                    g_dripleafs[i].next_tick = widr_add_ticks(w.age, DRIPLEAF_PARTIAL_TICKS);
                    push_dripleaf_event(out_events, e.dim, e.x, e.y, e.z, next, true);
                    count++;
                } else {
                    remove_dripleaf_entry(i);
                }
            }
        } else if cur_stage == DRIPLEAF_PARTIAL {
            if !e.occupied {
                let next, ok = redstone::set_prop_str(cur, "tilt", "none");
                if ok {
                    world::set_block_dim(w, e.dim, e.x, e.y, e.z, next);
                    push_dripleaf_event(out_events, e.dim, e.x, e.y, e.z, next, false);
                    count++;
                }
                remove_dripleaf_entry(i);
            } else {
                let next, ok = redstone::set_prop_str(cur, "tilt", "full");
                if ok {
                    world::set_block_dim(w, e.dim, e.x, e.y, e.z, next);
                    g_dripleafs[i].stage = DRIPLEAF_FULL;
                    g_dripleafs[i].next_tick = widr_add_ticks(w.age, DRIPLEAF_FULL_TICKS);
                    g_dripleafs[i].occupied = false;
                    push_dripleaf_event(out_events, e.dim, e.x, e.y, e.z, next, true);
                    count++;
                } else {
                    remove_dripleaf_entry(i);
                }
            }
        } else if cur_stage == DRIPLEAF_FULL {
            let next, ok = redstone::set_prop_str(cur, "tilt", "none");
            if ok {
                world::set_block_dim(w, e.dim, e.x, e.y, e.z, next);
                push_dripleaf_event(out_events, e.dim, e.x, e.y, e.z, next, false);
                count++;
            }
            remove_dripleaf_entry(i);
        } else {
            remove_dripleaf_entry(i);
        }
        i--;
    }
    return count;
}
