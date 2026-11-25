// Block mining crack-stage manager (0..9) and BFS block support cascade rules.
namespace crack;

import std;
import gameplay.blocks;
import world.world;

struct CrackEntry {
    breaker_id:    i32,
    x:             i32,
    y:             i32,
    z:             i32,
    stage:         i8,      // 0..9, -1 = cleared
    total_seconds: f64,     // total break time in seconds
    elapsed_sec:   f64,     // accumulated mining seconds
    ticks_left:    i32,
}

root struct Tracker {
    entries: CrackEntry[>..<] = [],
}

fn find_breaker(t: Tracker&, breaker_id: i32) -> i64 {
    for i in t.entries.len {
        if t.entries[i].breaker_id == breaker_id { return i; }
    }
    return -1;
}

fn update_stage(t: Tracker&, breaker_id: i32, x: i32, y: i32, z: i32, stage: i8) {
    let clamped: i8 = if stage < 0 { -1 } else if stage > 9 { 9 } else { stage };
    let idx = find_breaker(t, breaker_id);
    if idx >= 0 {
        t.entries[idx].x = x;
        t.entries[idx].y = y;
        t.entries[idx].z = z;
        t.entries[idx].stage = clamped;
        t.entries[idx].ticks_left = if clamped < 0 { 0 } else { 40 };
        return;
    }
    if clamped >= 0 {
        t.entries.push(CrackEntry {
            breaker_id:    breaker_id,
            x:             x,
            y:             y,
            z:             z,
            stage:         clamped,
            total_seconds: 1.0,
            elapsed_sec:   0.0,
            ticks_left:    40,
        });
    }
}

// Continue mining the same block or switch to a new block with computed break duration.
fn continue_or_switch(t: Tracker&, breaker_id: i32, x: i32, y: i32, z: i32, total_seconds: f64) -> i8 {
    let dur = if total_seconds > 0.05 { total_seconds } else { 0.05 };
    let idx = find_breaker(t, breaker_id);
    if idx >= 0 {
        if t.entries[idx].x == x && t.entries[idx].y == y && t.entries[idx].z == z && t.entries[idx].stage >= 0 {
            t.entries[idx].total_seconds = dur;
            t.entries[idx].ticks_left = 40;
            return t.entries[idx].stage;
        }
        t.entries[idx].x = x;
        t.entries[idx].y = y;
        t.entries[idx].z = z;
        t.entries[idx].stage = 0;
        t.entries[idx].total_seconds = dur;
        t.entries[idx].elapsed_sec = 0.0;
        t.entries[idx].ticks_left = 40;
        return 0;
    }
    t.entries.push(CrackEntry {
        breaker_id:    breaker_id,
        x:             x,
        y:             y,
        z:             z,
        stage:         0,
        total_seconds: dur,
        elapsed_sec:   0.0,
        ticks_left:    40,
    });
    return 0;
}

// Advance mining progress by dt_sec; returns (new_stage, stage_changed, finished).
fn advance_stage(t: Tracker&, breaker_id: i32, dt_sec: f64) -> i8, bool, bool {
    let idx = find_breaker(t, breaker_id);
    if idx < 0 || t.entries[idx].stage < 0 { return -1, false, false; }
    t.entries[idx].elapsed_sec += dt_sec;
    t.entries[idx].ticks_left = 40;
    let frac = t.entries[idx].elapsed_sec / t.entries[idx].total_seconds;
    if frac >= 1.0 {
        t.entries[idx].stage = 9;
        return 9, true, true;
    }
    var st = (frac * 10.0) as i32;
    if st < 0 { st = 0; }
    if st > 9 { st = 9; }
    let changed = (st as i8) != t.entries[idx].stage;
    t.entries[idx].stage = st as i8;
    return t.entries[idx].stage, changed, false;
}

fn clear_breaker(t: Tracker&, breaker_id: i32) {
    let idx = find_breaker(t, breaker_id);
    if idx >= 0 {
        t.entries[idx].stage = -1;
        t.entries[idx].ticks_left = 0;
        t.entries[idx].elapsed_sec = 0.0;
    }
}

fn tick(t: Tracker&) {
    for &e in t.entries {
        if e.ticks_left > 0 {
            e.ticks_left--;
            if e.ticks_left == 0 { e.stage = -1; }
        }
    }
}

fn has_substring(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn requires_solid_below(id: u16) -> bool {
    if id == blocks::AIR || blocks::is_air_like(id) { return false; }
    if id == blocks::TORCH || id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE ||
       id == blocks::SHORT_GRASS || id == blocks::WHEAT || id == blocks::SUGAR_CANE ||
       id == blocks::CACTUS || id == blocks::SNOW {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if has_substring(name, "_carpet") || has_substring(name, "pressure_plate") ||
       has_substring(name, "rail") || has_substring(name, "_sapling") ||
       has_substring(name, "repeater") || has_substring(name, "comparator") ||
       has_substring(name, "_door") || has_substring(name, "flower") ||
       has_substring(name, "poppy") || has_substring(name, "dandelion") ||
       has_substring(name, "fern") || has_substring(name, "mushroom") {
        return true;
    }
    return false;
}

fn is_wall_attached(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_substring(name, "wall_torch") || has_substring(name, "wall_sign") ||
           has_substring(name, "ladder") || has_substring(name, "vine");
}

struct SupportPos {
    x: i32,
    y: i32,
    z: i32,
}

fn has_any_solid_neighbor(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return blocks::is_solid(world::get_block(w, x + 1, y, z)) ||
           blocks::is_solid(world::get_block(w, x - 1, y, z)) ||
           blocks::is_solid(world::get_block(w, x, y, z + 1)) ||
           blocks::is_solid(world::get_block(w, x, y, z - 1));
}

// 6-directional BFS support cascade from broken block (x, y, z). Returns count of popped blocks.
fn cascade_support_break(w: world::World&, x: i32, y: i32, z: i32) -> i32 {
    var queue: SupportPos[>..] = [];
    queue.push(SupportPos { x: x, y: y, z: z });

    let dx6: i32[6] = [0, 1, -1, 0, 0, 0];
    let dy6: i32[6] = [1, 0, 0, 0, 0, -1];
    let dz6: i32[6] = [0, 0, 0, 1, -1, 0];

    var popped: i32 = 0;
    var head:   i64 = 0;
    while head < queue.len && popped < 128 {
        let cur = queue[head];
        head++;
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            if ny < -64 || ny > 319 { continue; }
            let nb = world::get_block(w, nx, ny, nz);
            if blocks::is_air_like(nb) { continue; }

            var unsupported = false;
            if requires_solid_below(nb) {
                let below = world::get_block(w, nx, ny - 1, nz);
                if !blocks::is_solid(below) && below != nb {
                    unsupported = true;
                }
            } else if is_wall_attached(nb) {
                if !has_any_solid_neighbor(w, nx, ny, nz) {
                    unsupported = true;
                }
            }
            if unsupported {
                world::set_block(w, nx, ny, nz, blocks::AIR);
                popped++;
                queue.push(SupportPos { x: nx, y: ny, z: nz });
            }
        }
    }
    return popped;
}
