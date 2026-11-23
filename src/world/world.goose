// Edition-agnostic World Manager: 20 Hz tick engine, chunk cache, scheduled gravity ticks, and persistence.
namespace world;

import std;
import core.config;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.light;
import world.weather;
import world.persistence;

struct ScheduledTick {
    x:        i32,
    y:        i32,
    z:        i32,
    due_tick: i64,
    active:   bool = true,
}

root struct World {
    seed:            i64                   = 0,
    is_superflat:    bool                  = false,
    age:             i64                   = 0,
    daytime:         i64                   = 1000,
    day_night_cycle: bool                  = true,
    always_day:      bool                  = false,
    difficulty:      i32                   = 2, // 0=peaceful, 1=easy, 2=normal, 3=hard
    persistence_on:  bool                  = false,
    save_dir:        u8[..64]              = "worlds",
    weather_state:   weather::WeatherState = weather::WeatherState {},
    rng_state:       rng                   = rng { 1337 },
    chunks:          chunk::Chunk[>..]     = [],
    scheduled:       ScheduledTick[>..<]   = [],
}

fn difficulty_from_name(name: const u8[:]) -> i32 {
    if name == "peaceful" { return 0; }
    if name == "easy" { return 1; }
    if name == "normal" { return 2; }
    if name == "hard" { return 3; }
    return 2;
}

fn init(w: World&, cfg: config::WorldConfig, seed_override: i64) {
    w.seed = if seed_override != 0 { seed_override } else if cfg.seed != 0 { cfg.seed } else { 424242 };
    w.is_superflat = cfg.world_type == "superflat";
    w.day_night_cycle = cfg.day_night_cycle;
    w.always_day = cfg.always_day;
    w.difficulty = difficulty_from_name(cfg.difficulty);
    w.persistence_on = cfg.persistence;
    w.save_dir.clear();
    for i in cfg.directory.len {
        if i < 64 { w.save_dir.push(cfg.directory[i]); }
    }
    w.weather_state.cycle_enabled = cfg.weather_cycle;
    w.weather_state.durations = cfg.weather_durations;
    w.rng_state = rng { w.seed as! u64 };
}

fn floor_div16(v: i32) -> i32 {
    return if v >= 0 { v / 16 } else { (v - 15) / 16 };
}

fn find_chunk(w: World&, cx: i32, cz: i32) -> i64 {
    for i in w.chunks.len {
        if w.chunks[i].cx == cx && w.chunks[i].cz == cz {
            return i;
        }
    }
    return -1;
}

fn ensure_chunk(w: World&, cx: i32, cz: i32) -> i64 {
    let existing = find_chunk(w, cx, cz);
    if existing >= 0 { return existing; }

    let idx = w.chunks.len;
    w.chunks.push(chunk::Chunk { cx: cx, cz: cz });
    if w.persistence_on && persistence::load_chunk_file(w.save_dir, cx, cz, w.chunks[idx]) {
        light::recompute_all(w.chunks[idx]);
        return idx;
    }
    if w.is_superflat {
        terrain::generate_superflat(w.chunks[idx], cx, cz);
    } else {
        terrain::generate_overworld(w.chunks[idx], w.seed, cx, cz);
    }
    light::recompute_all(w.chunks[idx]);
    return idx;
}

fn get_block(w: World&, x: i32, y: i32, z: i32) -> u16 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk(w, cx, cz);
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    return chunk::get_block(w.chunks[idx], lx, y, lz);
}

fn set_block(w: World&, x: i32, y: i32, z: i32, state: u16) {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk(w, cx, cz);
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    chunk::set_block(w.chunks[idx], lx, y, lz, state);
    if blocks::has_gravity(state) {
        w.scheduled.push(ScheduledTick { x: x, y: y, z: z, due_tick: w.age + 2 });
    }
}

fn surface_y(w: World&, x: i32, z: i32) -> i32 {
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk(w, cx, cz);
    return chunk::surface_y(w.chunks[idx], x - cx * 16, z - cz * 16);
}

// Find a dry, solid spawn column (preferring grass land above sea level).
fn find_safe_spawn(w: World&) -> i32, f64, i32 {
    if w.is_superflat {
        return 0, surface_y(w, 0, 0) + 1.0, 0;
    }
    var r: i32 = 0;
    while r <= 128 {
        var dz = -r;
        while dz <= r {
            var dx = -r;
            while dx <= r {
                if abs_i32(dx) == r || abs_i32(dz) == r {
                    let sy = surface_y(w, dx, dz);
                    let top = get_block(w, dx, sy, dz);
                    if sy > terrain::SEA_LEVEL + 1 && (top == blocks::GRASS_BLOCK || top == blocks::SHORT_GRASS || top == blocks::SNOW_BLOCK) {
                        let stand_y = if top == blocks::SHORT_GRASS { sy as f64 } else { sy + 1.0 };
                        return dx, stand_y, dz;
                    }
                }
                dx += 16;
            }
            dz += 16;
        }
        r += 16;
    }
    return 0, surface_y(w, 0, 0) + 1.0, 0;
}

fn abs_i32(v: i32) -> i32 {
    return if v < 0 { -v } else { v };
}

fn tick(w: World&) {
    w.age++;
    if w.day_night_cycle && !w.always_day {
        w.daytime = (w.daytime + 1) % 24000;
    } else if w.always_day {
        w.daytime = 6000;
    }
    weather::tick(w.weather_state, w.rng_state);

    // Process due gravity scheduled ticks
    for &st in w.scheduled {
        if !st.active || st.due_tick > w.age { continue; }
        st.active = false;
        let cur = get_block(w, st.x, st.y, st.z);
        if blocks::has_gravity(cur) && st.y > chunk::MIN_Y {
            let below = get_block(w, st.x, st.y - 1, st.z);
            if below == blocks::AIR || blocks::is_liquid(below) {
                set_block(w, st.x, st.y, st.z, blocks::AIR);
                set_block(w, st.x, st.y - 1, st.z, cur);
            }
        }
    }
}

fn save_dirty_chunks(w: World&) -> i64 {
    if !w.persistence_on { return 0; }
    var saved: i64 = 0;
    for &c in w.chunks {
        if c.dirty {
            if persistence::save_chunk_file(w.save_dir, c) {
                saved++;
            }
        }
    }
    return saved;
}
