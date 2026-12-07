// World Manager core types, constants, initialization, and chunk index helpers.
//
// Public invariants:
// - `World` is a `root struct` owning all reusable per-tick queues (`scheduled` min-heap, `due_*`, `block_changes`,
//   `pending_light_edits`, `dirty_light`) cleared each tick to keep 20 Hz simulation allocation-free.
// - Dimension IDs are fixed (`DIM_OVERWORLD = 0`, `DIM_NETHER = -1`, `DIM_END = 1`); `last_chunk_idx == -1` invalidates the 4-entry chunk lookup cache.
namespace world;

import std;
import dictionary;
import core.config;
import core.java_rng;
import gameplay.blocks;
import world.chunk;
import world.weather;

const DIM_OVERWORLD:    i32 = 0;
const DIM_NETHER:       i32 = -1;
const DIM_END:          i32 = 1;
const DAY_LENGTH_TICKS: i64 = 24000;

const TICK_KIND_GRAVITY:  u8 = 1;
const TICK_KIND_REDSTONE: u8 = 2;
const TICK_KIND_FLUID:    u8 = 3;

struct ScheduledTick {
    dim:      i32 = 0,
    x:        i32 = 0,
    y:        i32 = 0,
    z:        i32 = 0,
    due_tick: i64 = 0,
    kind:     u8  = TICK_KIND_GRAVITY,
    priority: i8  = 0,
}

struct BlockChange {
    dim:       i32 = 0,
    x:         i32 = 0,
    y:         i32 = 0,
    z:         i32 = 0,
    old_state: u16 = 0,
    new_state: u16 = 0,
}

struct DirtyChunk {
    dim: i32 = 0,
    cx:  i32 = 0,
    cz:  i32 = 0,
}

root struct World {
    seed:                        i64                   = 0,
    is_superflat:                bool                  = false,
    age:                         i64                   = 0,
    daytime:                     i64                   = 1000,
    day_night_cycle:             bool                  = true,
    natural_health_regeneration: bool                  = true,
    fall_damage:                 bool                  = true,
    fire_damage:                 bool                  = true,
    drowning_damage:             bool                  = true,
    random_tick_speed:           i32                   = 3,
    always_day:                  bool                  = false,
    difficulty:                  i32                   = 2, // 0=peaceful, 1=easy, 2=normal, 3=hard
    spawn_mode:                  u8[..16]              = "java",
    persistence_on:              bool                  = false,
    save_dir:                    u8[..64]              = "worlds",
    weather_state:               weather::WeatherState = weather::WeatherState {},
    weather_changed:             bool                  = false,
    rng_state:                   rng                   = rng { 1337 },
    java_rng:                    java_rng::JavaRng     = java_rng::from_seed(1337),
    chunks:                      chunk::Chunk[>..]     = [],
    chunk_index:                 dictionary<i64, i64>  = dictionary<i64, i64> {},
    autosave_chunk_cursor:       i64                   = 0,
    eviction_chunk_cursor:       i64                   = 0,
    last_chunk_dim:              i32                   = 0,
    last_chunk_cx:               i32                   = 0,
    last_chunk_cz:               i32                   = 0,
    last_chunk_idx:              i64                   = -1,
    chunk_cache_dim:             i32[4]                = [0; 4],
    chunk_cache_cx:              i32[4]                = [0; 4],
    chunk_cache_cz:              i32[4]                = [0; 4],
    chunk_cache_idx:             i64[4]                = [-1; 4],
    scheduled:                   ScheduledTick[>..<]   = [], // binary min-heap by due_tick
    due_gravity:                 ScheduledTick[>..<]   = [],
    due_redstone:                ScheduledTick[>..<]   = [],
    due_fluids:                  ScheduledTick[>..<]   = [],
    falling_entities_enabled:    bool                  = false,
    block_changes:               BlockChange[>..<]     = [],
    pending_light_edits:         BlockChange[>..<]     = [],
    dirty_light:                 DirtyChunk[>..<]      = [],
    relit_chunks:                DirtyChunk[>..<]      = [],
    spawn_computed:              bool                  = false,
    spawn_x:                     i32                   = 0,
    spawn_y:                     f64                   = 64.0,
    spawn_z:                     i32                   = 0,
    tick_rate:                   f32                   = 20.0,
    tick_frozen:                 bool                  = false,
    tick_step_remaining:         i32                   = 0,
    tick_sprint_remaining:       i32                   = 0,
    tick_state_dirty:            bool                  = false,
}

checkfree inline fn pack_chunk_key(dim: i32, cx: i32, cz: i32) -> i64 {
    let d = ((dim + 2) as u64) & 0xF;
    let ux = (cx as! u64) & 0x3FFFFFFF;
    let uz = (cz as! u64) & 0x3FFFFFFF;
    return ((d << 60) | (ux << 30) | uz) as! i64;
}

fn difficulty_from_name(name: const u8[:]) -> i32 {
    if name == "peaceful" { return 0; }
    if name == "easy" { return 1; }
    if name == "normal" { return 2; }
    if name == "hard" { return 3; }
    return 2;
}

fn init(w: World&, cfg: config::WorldConfig, seed_override: i64) {
    for i in w.chunks.len {
        chunk::release_sections(w.chunks[i]);
    }
    w.chunks.clear();
    w.chunk_index.clear();
    w.scheduled.clear();
    w.due_gravity.clear();
    w.due_redstone.clear();
    w.due_fluids.clear();
    w.block_changes.clear();
    w.pending_light_edits.clear();
    w.dirty_light.clear();
    w.relit_chunks.clear();
    w.seed = if seed_override != 0 { seed_override } else if cfg.seed != 0 { cfg.seed } else { 424242 };
    w.is_superflat = cfg.world_type == "superflat";
    w.day_night_cycle = cfg.day_night_cycle;
    w.random_tick_speed = 3;
    w.always_day = cfg.always_day;
    w.difficulty = difficulty_from_name(cfg.difficulty);
    w.persistence_on = cfg.persistence;
    w.save_dir.clear();
    for i in cfg.directory.len {
        if i < 64 { w.save_dir.push(cfg.directory[i]); }
    }
    w.spawn_mode.clear();
    for i in cfg.spawn_mode.len {
        if i < 16 { w.spawn_mode.push(cfg.spawn_mode[i]); }
    }
    w.weather_state.cycle_enabled = cfg.weather_cycle;
    w.weather_state.durations = cfg.weather_durations;
    w.rng_state = rng { w.seed as! u64 };
    w.java_rng = java_rng::from_seed(w.seed);
    w.spawn_computed = false;
    w.weather_changed = false;
    w.tick_rate = 20.0;
    w.tick_frozen = false;
    w.tick_step_remaining = 0;
    w.tick_sprint_remaining = 0;
    w.tick_state_dirty = false;
    w.autosave_chunk_cursor = 0;
    w.eviction_chunk_cursor = 0;
    w.last_chunk_idx = -1;
    w.chunk_cache_idx = [-1; 4];
}

fn set_java_rng_seed(w: World&, seed: i64) {
    w.java_rng = java_rng::from_seed(seed);
}

checkfree inline fn floor_div16(v: i32) -> i32 {
    return if v >= 0 { v / 16 } else { (((v as i64) - 15) / 16) as i32 };
}

checkfree inline fn abs_i32(v: i32) -> i32 {
    if v == -2147483648 { return 2147483647; }
    return if v < 0 { -v } else { v };
}

fn find_chunk_dim(w: World&, dim: i32, cx: i32, cz: i32) -> i64 {
    // 4-entry direct-mapped cache indexed by 2x2 chunk parity XOR dim so 2x2 chunk-corner
    // neighborhoods never thrash. Setting `w.last_chunk_idx = -1` (used by chunks.goose on
    // load/unload) invalidates all 4 entries safely.
    let cache_slot: i64 = (((cx & 1) << 1) | (cz & 1)) ^ (dim & 3);
    if w.last_chunk_idx >= 0 {
        let cached = w.chunk_cache_idx[cache_slot];
        if cached >= 0
            && cached < w.chunks.len
            && w.chunk_cache_dim[cache_slot] == dim
            && w.chunk_cache_cx[cache_slot] == cx
            && w.chunk_cache_cz[cache_slot] == cz
            && w.chunks[cached].dim == dim
            && w.chunks[cached].cx == cx
            && w.chunks[cached].cz == cz {
            return cached;
        }
    } else {
        w.chunk_cache_idx = [-1; 4];
    }
    let key = pack_chunk_key(dim, cx, cz);
    let slot = dict_probe(w.chunk_index, key);
    if slot >= 0 && slot < w.chunk_index.slots.len {
        let idx = w.chunk_index.slots[slot].val;
        if idx >= 0 && idx < w.chunks.len && w.chunks[idx].dim == dim && w.chunks[idx].cx == cx && w.chunks[idx].cz == cz {
            w.chunk_cache_dim[cache_slot] = dim;
            w.chunk_cache_cx[cache_slot] = cx;
            w.chunk_cache_cz[cache_slot] = cz;
            w.chunk_cache_idx[cache_slot] = idx;
            w.last_chunk_dim = dim;
            w.last_chunk_cx = cx;
            w.last_chunk_cz = cz;
            w.last_chunk_idx = idx;
            return idx;
        }
    }
    return -1;
}

fn find_chunk(w: World&, cx: i32, cz: i32) -> i64 {
    return find_chunk_dim(w, DIM_OVERWORLD, cx, cz);
}

fn is_chunk_loaded_dim(w: World&, dim: i32, cx: i32, cz: i32) -> bool {
    return find_chunk_dim(w, dim, cx, cz) >= 0;
}

fn is_chunk_loaded(w: World&, cx: i32, cz: i32) -> bool {
    return is_chunk_loaded_dim(w, DIM_OVERWORLD, cx, cz);
}

// Resolves LivingWorld dimension storage directory:
//   Overworld -> <save_dir>/dimensions
//   Nether    -> <save_dir>/nether
//   End       -> <save_dir>/end
fn dimension_dir(w: World&, dim: i32, out: u8[>..]&) {
    if dim == DIM_OVERWORLD {
        format(out, w.save_dir, "/dimensions");
    } else if dim == DIM_NETHER {
        format(out, w.save_dir, "/nether");
    } else {
        format(out, w.save_dir, "/end");
    }
}

fn is_water_state(id: u16) -> bool {
    return (id >= blocks::WATER && id <= blocks::WATER + 15) || blocks::is_waterlogged(id);
}

fn is_lava_state(id: u16) -> bool {
    return id >= blocks::LAVA && id <= blocks::LAVA + 15;
}

fn fluid_tick_delay(dim: i32, state: u16) -> i64 {
    if (state >= blocks::WATER && state <= blocks::WATER + 15) || blocks::is_waterlogged(state) {
        return 5;
    }
    if state >= blocks::LAVA && state <= blocks::LAVA + 15 {
        return if dim == DIM_NETHER { 10 } else { 30 };
    }
    return 0;
}
