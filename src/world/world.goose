// Edition-agnostic World Manager: O(1) dictionary-indexed multi-dimension chunk store,
// unified block-change & dirty-light queues, min-heap ScheduledTickSystem, 3x3 cross-chunk
// lighting, chunk eviction, safe spawn caching, and LWR2 region persistence.
namespace world;

import std;
import os;
import dictionary;
import core.config;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.light;
import world.weather;
import world.persistence;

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
    seed:                     i64                   = 0,
    is_superflat:             bool                  = false,
    age:                      i64                   = 0,
    daytime:                  i64                   = 1000,
    day_night_cycle:          bool                  = true,
    always_day:               bool                  = false,
    difficulty:               i32                   = 2, // 0=peaceful, 1=easy, 2=normal, 3=hard
    spawn_mode:               u8[..16]              = "java",
    persistence_on:           bool                  = false,
    save_dir:                 u8[..64]              = "worlds",
    weather_state:            weather::WeatherState = weather::WeatherState {},
    weather_changed:          bool                  = false,
    rng_state:                rng                   = rng { 1337 },
    chunks:                   chunk::Chunk[>..]     = [],
    chunk_index:              dictionary<i64, i64>  = dictionary<i64, i64> {},
    scheduled:                ScheduledTick[>..<]   = [], // binary min-heap by due_tick
    due_gravity:              ScheduledTick[>..<]   = [],
    due_redstone:             ScheduledTick[>..<]   = [],
    due_fluids:               ScheduledTick[>..<]   = [],
    falling_entities_enabled: bool                  = false,
    block_changes:            BlockChange[>..<]     = [],
    pending_light_edits:      BlockChange[>..<]     = [],
    dirty_light:              DirtyChunk[>..<]      = [],
    relit_chunks:             DirtyChunk[>..<]      = [],
    spawn_computed:           bool                  = false,
    spawn_x:                  i32                   = 0,
    spawn_y:                  f64                   = 64.0,
    spawn_z:                  i32                   = 0,
    tick_rate:                f32                   = 20.0,
    tick_frozen:              bool                  = false,
    tick_step_remaining:      i32                   = 0,
    tick_sprint_remaining:    i32                   = 0,
    tick_state_dirty:         bool                  = false,
}

fn pack_chunk_key(dim: i32, cx: i32, cz: i32) -> i64 {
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
    w.spawn_mode.clear();
    for i in cfg.spawn_mode.len {
        if i < 16 { w.spawn_mode.push(cfg.spawn_mode[i]); }
    }
    w.weather_state.cycle_enabled = cfg.weather_cycle;
    w.weather_state.durations = cfg.weather_durations;
    w.rng_state = rng { w.seed as! u64 };
    w.spawn_computed = false;
    w.weather_changed = false;
    w.tick_rate = 20.0;
    w.tick_frozen = false;
    w.tick_step_remaining = 0;
    w.tick_sprint_remaining = 0;
    w.tick_state_dirty = false;
}

fn floor_div16(v: i32) -> i32 {
    return if v >= 0 { v / 16 } else { (v - 15) / 16 };
}

fn find_chunk_dim(w: World&, dim: i32, cx: i32, cz: i32) -> i64 {
    let key = pack_chunk_key(dim, cx, cz);
    let slot = dict_probe(w.chunk_index, key);
    if slot >= 0 {
        let idx = w.chunk_index.slots[slot].val;
        if idx >= 0 && idx < w.chunks.len && w.chunks[idx].dim == dim && w.chunks[idx].cx == cx && w.chunks[idx].cz == cz {
            return idx;
        }
    }
    return -1;
}

fn find_chunk(w: World&, cx: i32, cz: i32) -> i64 {
    return find_chunk_dim(w, DIM_OVERWORLD, cx, cz);
}

fn is_chunk_loaded(w: World&, cx: i32, cz: i32) -> bool {
    return find_chunk(w, cx, cz) >= 0;
}

fn queue_dirty_light(w: World&, dim: i32, cx: i32, cz: i32) {
    for d in w.dirty_light {
        if d.dim == dim && d.cx == cx && d.cz == cz { return; }
    }
    w.dirty_light.push(DirtyChunk { dim: dim, cx: cx, cz: cz });
}

fn relight_chunk_3x3(w: World&, dim: i32, cx: i32, cz: i32) -> bool {
    var grid: i64[9] = [-1; 9];
    var dx:   i32    = -1;
    while dx <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            grid[(dx + 1) * 3 + (dz + 1)] = find_chunk_dim(w, dim, cx + dx, cz + dz);
            dz++;
        }
        dx++;
    }
    if grid[4] < 0 { return false; }
    let has_sky = dim == DIM_OVERWORLD;
    return light::recompute_3x3(w.chunks, grid, has_sky);
}

fn push_relit_unique(w: World&, dim: i32, cx: i32, cz: i32) {
    for r in w.relit_chunks {
        if r.dim == dim && r.cx == cx && r.cz == cz { return; }
    }
    w.relit_chunks.push(DirtyChunk { dim: dim, cx: cx, cz: cz });
}

fn relight_block_edit_3x3(w: World&, bc: BlockChange) -> bool {
    let cx = floor_div16(bc.x);
    let cz = floor_div16(bc.z);
    var grid: i64[9] = [-1; 9];
    var dx:   i32    = -1;
    while dx <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            grid[(dx + 1) * 3 + (dz + 1)] = find_chunk_dim(w, bc.dim, cx + dx, cz + dz);
            dz++;
        }
        dx++;
    }
    if grid[4] < 0 { return false; }
    let has_sky = bc.dim == DIM_OVERWORLD;
    let lx = bc.x - cx * 16;
    let lz = bc.z - cz * 16;
    var touched: u16 = 0;
    let changed = light::relight_block_change_3x3(w.chunks, grid, lx, bc.y, lz, bc.old_state, bc.new_state, has_sky, touched);
    if changed {
        var gdx: i32 = -1;
        while gdx <= 1 {
            var gdz: i32 = -1;
            while gdz <= 1 {
                let slot = (gdx + 1) * 3 + (gdz + 1);
                if (touched & ((1 as u16) << (slot as u16))) != 0 {
                    push_relit_unique(w, bc.dim, cx + gdx, cz + gdz);
                }
                gdz++;
            }
            gdx++;
        }
    }
    return changed;
}

fn process_dirty_light(w: World&, max_chunks: i32) -> i32 {
    var processed: i32 = 0;
    // 1. Process incremental block-change light edits in FIFO order (accurate cross-chunk removal & relight)
    if w.pending_light_edits.len > 0 {
        let edit_budget: i64 = (if max_chunks > 0 { max_chunks } else { 4 }) * 32;
        var consumed: i64 = 0;
        while consumed < w.pending_light_edits.len && consumed < edit_budget {
            if relight_block_edit_3x3(w, w.pending_light_edits[consumed]) {
                processed++;
            }
            consumed++;
        }
        if consumed >= w.pending_light_edits.len {
            w.pending_light_edits.clear();
        } else {
            // Compact remaining tail in-place without heap allocation
            let rem = w.pending_light_edits.len - consumed;
            for i in rem {
                w.pending_light_edits[i] = w.pending_light_edits[consumed + i];
            }
            for _ in consumed {
                let _ = w.pending_light_edits.pop();
            }
        }
    }
    // 2. Process any full-chunk dirty light requests
    var chunk_done: i32 = 0;
    while w.dirty_light.len > 0 && chunk_done < max_chunks {
        let item = w.dirty_light.pop();
        if relight_chunk_3x3(w, item.dim, item.cx, item.cz) {
            push_relit_unique(w, item.dim, item.cx, item.cz);
        }
        chunk_done++;
        processed++;
    }
    return processed;
}

fn drain_relit_chunks(w: World&, out: DirtyChunk[>..]&) {
    for r in w.relit_chunks { out.push(r); }
    w.relit_chunks.clear();
}

fn drain_block_changes(w: World&, out: BlockChange[>..]&) {
    for bc in w.block_changes { out.push(bc); }
    w.block_changes.clear();
}

fn drain_due_gravity(w: World&, out: ScheduledTick[>..]&) {
    for st in w.due_gravity { out.push(st); }
    w.due_gravity.clear();
}

fn drain_due_redstone(w: World&, out: ScheduledTick[>..]&) {
    for st in w.due_redstone { out.push(st); }
    w.due_redstone.clear();
}

fn drain_due_fluids(w: World&, out: ScheduledTick[>..]&) {
    for st in w.due_fluids { out.push(st); }
    w.due_fluids.clear();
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

fn ensure_chunk_dim(w: World&, dim: i32, cx: i32, cz: i32) -> i64 {
    let existing = find_chunk_dim(w, dim, cx, cz);
    if existing >= 0 { return existing; }

    let idx = w.chunks.len;
    w.chunks.push(chunk::Chunk { dim: dim, cx: cx, cz: cz });
    let _ = insert(w.chunk_index, pack_chunk_key(dim, cx, cz), idx);

    var dim_dir: u8[>..] = [];
    dimension_dir(w, dim, dim_dir);

    if w.persistence_on && persistence::load_chunk_file(dim_dir, cx, cz, w.chunks[idx]) {
        w.chunks[idx].dim = dim;
        let _ = relight_chunk_3x3(w, dim, cx, cz);
        return idx;
    }

    if dim == DIM_NETHER {
        terrain::generate_nether(w.chunks[idx], w.seed, cx, cz);
    } else if dim == DIM_END {
        terrain::generate_end(w.chunks[idx], w.seed, cx, cz);
    } else if w.is_superflat {
        terrain::generate_superflat(w.chunks[idx], cx, cz);
    } else {
        terrain::generate_overworld(w.chunks[idx], w.seed, cx, cz);
    }
    w.chunks[idx].dim = dim;
    let _ = relight_chunk_3x3(w, dim, cx, cz);
    if !w.is_superflat && dim != DIM_END {
        schedule_initial_chunk_springs(w, dim, idx, cx, cz);
    }
    return idx;
}

// Non-loading multi-dimension block read: never triggers chunk generation.
fn get_block_if_loaded_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u16, bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR, false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return blocks::AIR, false; }
    return chunk::get_block(w.chunks[idx], x - cx * 16, y, z - cz * 16), true;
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

// Schedule fluid ticks for exposed natural water/lava springs in freshly generated chunks.
fn schedule_initial_chunk_springs(w: World&, dim: i32, idx: i64, cx: i32, cz: i32) {
    var queued: i32 = 0;
    for sec in chunk::SECTIONS {
        if queued >= 64 { return; }
        let is_uni, _ = chunk::is_section_uniform_block(w.chunks[idx], sec);
        if is_uni { continue; }
        let base_y = chunk::MIN_Y + sec * 16;
        for dy in 16 {
            let wy = base_y + (dy as i32);
            for lz in 16 {
                for lx in 16 {
                    let b = chunk::get_block(w.chunks[idx], lx as i32, wy, lz as i32);
                    let is_w = b == blocks::WATER;
                    let is_l = b == blocks::LAVA;
                    if !is_w && !is_l { continue; }
                    var exposed = false;
                    if wy > chunk::MIN_Y {
                        let below = chunk::get_block(w.chunks[idx], lx as i32, wy - 1, lz as i32);
                        if blocks::is_air_like(below) { exposed = true; }
                    }
                    if !exposed && (wy > terrain::SEA_LEVEL || is_l) {
                        if lx > 0 && blocks::is_air_like(chunk::get_block(w.chunks[idx], (lx as i32) - 1, wy, lz as i32)) { exposed = true; }
                        else if lx < 15 && blocks::is_air_like(chunk::get_block(w.chunks[idx], (lx as i32) + 1, wy, lz as i32)) { exposed = true; }
                        else if lz > 0 && blocks::is_air_like(chunk::get_block(w.chunks[idx], lx as i32, wy, (lz as i32) - 1)) { exposed = true; }
                        else if lz < 15 && blocks::is_air_like(chunk::get_block(w.chunks[idx], lx as i32, wy, (lz as i32) + 1)) { exposed = true; }
                    }
                    if exposed {
                        let delay: i64 = if is_w { 5 } else if dim == DIM_NETHER { 10 } else { 30 };
                        schedule_tick(w, dim, cx * 16 + (lx as i32), wy, cz * 16 + (lz as i32), delay, TICK_KIND_FLUID, 0);
                        queued++;
                        if queued >= 64 { return; }
                    }
                }
            }
        }
    }
}

fn ensure_chunk(w: World&, cx: i32, cz: i32) -> i64 {
    return ensure_chunk_dim(w, DIM_OVERWORLD, cx, cz);
}

fn get_block_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u16 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    return chunk::get_block(w.chunks[idx], lx, y, lz);
}

fn get_block(w: World&, x: i32, y: i32, z: i32) -> u16 {
    return get_block_dim(w, DIM_OVERWORLD, x, y, z);
}

// Non-loading block read: returns (state, loaded). Used by randomticks/mobspawn so they never trigger chunkgen.
fn get_block_if_loaded(w: World&, x: i32, y: i32, z: i32) -> u16, bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR, false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk(w, cx, cz);
    if idx < 0 { return blocks::AIR, false; }
    return chunk::get_block(w.chunks[idx], x - cx * 16, y, z - cz * 16), true;
}

fn get_sky_light_if_loaded(w: World&, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return 15; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk(w, cx, cz);
    if idx < 0 { return 15; }
    return chunk::get_sky_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

fn get_block_light_if_loaded(w: World&, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return 0; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk(w, cx, cz);
    if idx < 0 { return 0; }
    return chunk::get_block_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

// Min-heap ScheduledTickSystem helpers
fn sched_less(a: ScheduledTick, b: ScheduledTick) -> bool {
    if a.due_tick != b.due_tick { return a.due_tick < b.due_tick; }
    return a.priority < b.priority;
}

fn sched_sift_up(w: World&, start: i64) {
    var i = start;
    while i > 0 {
        let p = (i - 1) / 2;
        if sched_less(w.scheduled[i], w.scheduled[p]) {
            let tmp = w.scheduled[i];
            w.scheduled[i] = w.scheduled[p];
            w.scheduled[p] = tmp;
            i = p;
        } else {
            break;
        }
    }
}

fn schedule_tick(w: World&, dim: i32, x: i32, y: i32, z: i32, delay_ticks: i64, kind: u8, priority: i8) {
    let due = w.age + (if delay_ticks > 0 { delay_ticks } else { 1 });
    // Deduplicate identical (dim, x, y, z, kind)
    for idx in w.scheduled.len {
        if w.scheduled[idx].dim == dim
            && w.scheduled[idx].x == x
            && w.scheduled[idx].y == y
            && w.scheduled[idx].z == z
            && w.scheduled[idx].kind == kind {
            if due < w.scheduled[idx].due_tick {
                w.scheduled[idx].due_tick = due;
                sched_sift_up(w, idx);
            }
            return;
        }
    }
    if w.scheduled.len >= 4096 { return; }
    w.scheduled.push(ScheduledTick { dim: dim, x: x, y: y, z: z, due_tick: due, kind: kind, priority: priority });
    sched_sift_up(w, w.scheduled.len - 1);
}

fn pop_scheduled_tick(w: World&) -> ScheduledTick, bool {
    if w.scheduled.len == 0 { return ScheduledTick {}, false; }
    let top = w.scheduled[0];
    let last = w.scheduled.pop();
    if w.scheduled.len > 0 {
        w.scheduled[0] = last;
        var i: i64 = 0;
        while true {
            let l = i * 2 + 1;
            let r = i * 2 + 2;
            var smallest = i;
            if l < w.scheduled.len && sched_less(w.scheduled[l], w.scheduled[smallest]) { smallest = l; }
            if r < w.scheduled.len && sched_less(w.scheduled[r], w.scheduled[smallest]) { smallest = r; }
            if smallest == i { break; }
            let tmp = w.scheduled[i];
            w.scheduled[i] = w.scheduled[smallest];
            w.scheduled[smallest] = tmp;
            i = smallest;
        }
    }
    return top, true;
}

fn is_water_state(id: u16) -> bool {
    return (id >= blocks::WATER && id <= blocks::WATER + 15) || blocks::is_waterlogged(id);
}

fn is_lava_state(id: u16) -> bool {
    return id >= blocks::LAVA && id <= blocks::LAVA + 15;
}

fn set_block_dim_raw(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) -> bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    let old_state = chunk::get_block(w.chunks[idx], lx, y, lz);
    if old_state == state { return false; }

    chunk::set_block(w.chunks[idx], lx, y, lz, state);
    let bc = BlockChange { dim: dim, x: x, y: y, z: z, old_state: old_state, new_state: state };
    w.block_changes.push(bc);

    // Queue incremental cross-chunk darkness-BFS + propagation-BFS light edit
    if blocks::light_opacity(old_state) != blocks::light_opacity(state)
        || blocks::light_emission(old_state) != blocks::light_emission(state) {
        w.pending_light_edits.push(bc);
    }

    if blocks::has_gravity(state) {
        schedule_tick(w, dim, x, y, z, 2, TICK_KIND_GRAVITY, 0);
    } else if (blocks::is_air_like(state) || blocks::is_fluid(state) || blocks::is_replaceable(state) || !blocks::is_solid(state))
        && y + 1 <= chunk::MAX_Y {
        let above = get_block_dim(w, dim, x, y + 1, z);
        if blocks::has_gravity(above) {
            schedule_tick(w, dim, x, y + 1, z, 2, TICK_KIND_GRAVITY, 0);
        }
    }

    // Schedule fluid ticks for this cell and any loaded adjacent water/lava cells.
    let self_fdelay = fluid_tick_delay(dim, state);
    if self_fdelay > 0 {
        schedule_tick(w, dim, x, y, z, self_fdelay, TICK_KIND_FLUID, 0);
    }
    let fdx: i32[6] = [1, -1, 0, 0, 0, 0];
    let fdy: i32[6] = [0, 0, 1, -1, 0, 0];
    let fdz: i32[6] = [0, 0, 0, 0, 1, -1];
    for d in 6 {
        let nx = x + fdx[d];
        let ny = y + fdy[d];
        let nz = z + fdz[d];
        let nb, ok_nb = get_block_if_loaded_dim(w, dim, nx, ny, nz);
        if ok_nb {
            let ndelay = fluid_tick_delay(dim, nb);
            if ndelay > 0 {
                schedule_tick(w, dim, nx, ny, nz, ndelay, TICK_KIND_FLUID, 0);
            }
        }
    }
    return true;
}

// Vanilla LiquidBlock.shouldSpreadLiquid: immediate lava reaction on placement or neighbor change.
// Checks the 5 non-DOWN neighbors (UP, +X, -X, +Z, -Z):
// - Adjacent/above water (or waterlogged block): lava source -> OBSIDIAN, flowing lava -> COBBLESTONE.
// - Below is soul_soil + adjacent/above blue_ice: lava -> BASALT.
fn try_react_lava_at(w: World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur, ok = get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || !is_lava_state(cur) { return false; }

    let dx5: i32[5] = [0, 1, -1, 0, 0];
    let dy5: i32[5] = [1, 0, 0, 0, 0];
    let dz5: i32[5] = [0, 0, 0, 1, -1];
    for d in 5 {
        let nb, nok = get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
        if nok && is_water_state(nb) {
            let result = if cur == blocks::LAVA { blocks::OBSIDIAN } else { blocks::COBBLESTONE };
            let _ = set_block_dim_raw(w, dim, x, y, z, result);
            return true;
        }
    }

    if y > chunk::MIN_Y {
        let below, bok = get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if bok && below != blocks::AIR {
            let soul_soil = blocks::id_by_name("minecraft:soul_soil");
            if soul_soil != blocks::AIR && below == soul_soil {
                let blue_ice = blocks::id_by_name("minecraft:blue_ice");
                if blue_ice != blocks::AIR {
                    for d in 5 {
                        let nb, nok = get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
                        if nok && nb == blue_ice {
                            let basalt = blocks::id_by_name("minecraft:basalt");
                            if basalt != blocks::AIR {
                                let _ = set_block_dim_raw(w, dim, x, y, z, basalt);
                                return true;
                            }
                        }
                    }
                }
            }
        }
    }
    return false;
}

fn set_block_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) {
    if !set_block_dim_raw(w, dim, x, y, z, state) { return; }

    // Immediate Vanilla LiquidBlock.onPlace / neighborChanged lava reactions.
    if is_lava_state(state) {
        let _ = try_react_lava_at(w, dim, x, y, z);
    } else if is_water_state(state) {
        // Water placed at (x, y, z) is UP/+X/-X/+Z/-Z relative to lava at (DOWN, -X, +X, -Z, +Z).
        let rdx: i32[5] = [0, 1, -1, 0, 0];
        let rdy: i32[5] = [-1, 0, 0, 0, 0];
        let rdz: i32[5] = [0, 0, 0, 1, -1];
        for d in 5 {
            let _ = try_react_lava_at(w, dim, x + rdx[d], y + rdy[d], z + rdz[d]);
        }
    } else if state != blocks::AIR {
        // Only check basalt reactions when an adjacent loaded cell is actually lava.
        let adx: i32[6] = [1, -1, 0, 0, 0, 0];
        let ady: i32[6] = [0, 0, 1, -1, 0, 0];
        let adz: i32[6] = [0, 0, 0, 0, 1, -1];
        for d in 6 {
            let nx = x + adx[d];
            let ny = y + ady[d];
            let nz = z + adz[d];
            let nb, ok_nb = get_block_if_loaded_dim(w, dim, nx, ny, nz);
            if ok_nb && is_lava_state(nb) {
                let _ = try_react_lava_at(w, dim, nx, ny, nz);
            }
        }
    }
}

fn set_block(w: World&, x: i32, y: i32, z: i32, state: u16) {
    set_block_dim(w, DIM_OVERWORLD, x, y, z, state);
}

fn surface_y_dim(w: World&, dim: i32, x: i32, z: i32) -> i32 {
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    return chunk::surface_y(w.chunks[idx], x - cx * 16, z - cz * 16);
}

fn surface_y(w: World&, x: i32, z: i32) -> i32 {
    return surface_y_dim(w, DIM_OVERWORLD, x, z);
}

fn is_valid_spawn_surface(top: u16) -> bool {
    if blocks::is_air_like(top) || blocks::is_fluid(top) { return false; }
    if top == blocks::ICE || top == blocks::CACTUS || top == blocks::LAVA || top == blocks::WATER { return false; }
    return blocks::is_solid(top);
}

// Compute safe dry spawn once and cache it. Accepts any valid non-water/non-ice solid surface > SEA_LEVEL.
fn find_safe_spawn(w: World&) -> i32, f64, i32 {
    if w.spawn_computed {
        return w.spawn_x, w.spawn_y, w.spawn_z;
    }
    if w.is_superflat {
        w.spawn_x = 0;
        w.spawn_y = terrain::SUPERFLAT_SPAWN_Y;
        w.spawn_z = 0;
        w.spawn_computed = true;
        return w.spawn_x, w.spawn_y, w.spawn_z;
    }
    var r: i32 = 0;
    while r <= 256 {
        var dz = -r;
        while dz <= r {
            var dx = -r;
            while dx <= r {
                if abs_i32(dx) == r || abs_i32(dz) == r {
                    let sy = surface_y(w, dx, dz);
                    let top = get_block(w, dx, sy, dz);
                    if sy > terrain::SEA_LEVEL && is_valid_spawn_surface(top) {
                        let feet = get_block(w, dx, sy + 1, dz);
                        let head = get_block(w, dx, sy + 2, dz);
                        if !blocks::is_solid(feet) && !blocks::is_solid(head) {
                            w.spawn_x = dx;
                            w.spawn_y = sy + 1;
                            w.spawn_z = dz;
                            w.spawn_computed = true;
                            return w.spawn_x, w.spawn_y, w.spawn_z;
                        }
                    }
                }
                dx += 8;
            }
            dz += 8;
        }
        r += 8;
    }
    let sy0 = surface_y(w, 0, 0);
    w.spawn_x = 0;
    w.spawn_y = sy0 + 1;
    w.spawn_z = 0;
    w.spawn_computed = true;
    return w.spawn_x, w.spawn_y, w.spawn_z;
}

fn abs_i32(v: i32) -> i32 {
    return if v < 0 { -v } else { v };
}

fn set_daytime(w: World&, t: i64) {
    let m = t % DAY_LENGTH_TICKS;
    w.daytime = if m < 0 { m + DAY_LENGTH_TICKS } else { m };
}

fn set_do_daylight_cycle(w: World&, enabled: bool) {
    w.day_night_cycle = enabled;
}

fn set_do_weather_cycle(w: World&, enabled: bool) {
    w.weather_state.cycle_enabled = enabled;
}

// Vanilla Java Edition bed sleep window:
// - Thunderstorm: always sleepable
// - Rain: ticks 12010..23991
// - Clear: ticks 12542..23459
fn can_sleep(w: World&) -> bool {
    if w.weather_state.phase == weather::Phase.Thunder { return true; }
    let tod = w.daytime % DAY_LENGTH_TICKS;
    if w.weather_state.phase == weather::Phase.Rain {
        return tod >= 12010 && tod <= 23991;
    }
    return tod >= 12542 && tod <= 23459;
}

// Vanilla night-skip on sleep: advances daytime to morning (0) when doDaylightCycle is true
// and clears rain/thunder when doWeatherCycle is true.
fn skip_night_sleep(w: World&) -> bool {
    if !can_sleep(w) { return false; }
    if w.day_night_cycle && !w.always_day {
        w.daytime = 0;
    }
    if weather::reset_on_sleep(w.weather_state, w.rng_state) {
        w.weather_changed = true;
    }
    return true;
}

// Combined vanilla sky darkness (0 = bright noon, up to 11 = midnight / heavy storm).
fn sky_darkness(w: World&) -> i32 {
    let tod = w.daytime % DAY_LENGTH_TICKS;
    // Approximate vanilla solar daylight curve in [0.0, 1.0]:
    // Day [0..12000]: 1.0, Dusk [12000..13500]: 1.0 -> 0.0, Night [13500..22500]: 0.0, Dawn [22500..24000]: 0.0 -> 1.0.
    var sun: f32 = 1.0;
    if tod >= 13500 && tod <= 22500 {
        sun = 0.0;
    } else if tod > 12000 && tod < 13500 {
        sun = (13500 - tod) / 1500.0;
    } else if tod > 22500 {
        sun = (tod - 22500) / 1500.0;
    }
    let wf = weather::sky_brightness_factor(w.weather_state);
    let d = ((1.0 - sun * wf) * 11.0) as i32;
    return if d < 0 { 0 } else if d > 11 { 11 } else { d };
}

fn consume_lightning(w: World&) -> bool {
    return weather::consume_lightning_pending(w.weather_state);
}

fn is_simulation_paused(w: World&) -> bool {
    return w.tick_frozen && w.tick_step_remaining <= 0;
}

fn tick_interval_ns(w: World&) -> i64 {
    if !w.tick_frozen && w.tick_sprint_remaining > 0 {
        return 0;
    }
    var rate: f64 = w.tick_rate;
    if rate < 1.0 { rate = 1.0; }
    if rate > 10000.0 { rate = 10000.0; }
    return (1000000000.0 / rate) as i64;
}

fn tick(w: World&) {
    if w.tick_frozen {
        if w.tick_step_remaining <= 0 {
            return;
        }
        w.tick_step_remaining--;
    } else if w.tick_sprint_remaining > 0 {
        w.tick_sprint_remaining--;
    }
    w.age++;
    if w.day_night_cycle && !w.always_day {
        w.daytime = (w.daytime + 1) % DAY_LENGTH_TICKS;
    } else if w.always_day {
        w.daytime = 6000;
    }
    w.weather_changed = weather::tick(w.weather_state, w.rng_state);

    // Process due scheduled ticks from min-heap
    var budget: i32 = 256;
    while w.scheduled.len > 0 && w.scheduled[0].due_tick <= w.age && budget > 0 {
        let st, ok = pop_scheduled_tick(w);
        if !ok { break; }
        budget--;
        if st.kind == TICK_KIND_GRAVITY {
            if w.falling_entities_enabled {
                w.due_gravity.push(st);
            } else {
                let cur = get_block_dim(w, st.dim, st.x, st.y, st.z);
                if blocks::has_gravity(cur) && st.y > chunk::MIN_Y {
                    let below = get_block_dim(w, st.dim, st.x, st.y - 1, st.z);
                    if blocks::is_air_like(below) || blocks::is_fluid(below) {
                        set_block_dim(w, st.dim, st.x, st.y, st.z, blocks::AIR);
                        set_block_dim(w, st.dim, st.x, st.y - 1, st.z, cur);
                    }
                }
            }
        } else if st.kind == TICK_KIND_REDSTONE {
            w.due_redstone.push(st);
        } else if st.kind == TICK_KIND_FLUID {
            w.due_fluids.push(st);
        }
    }

    // Relight up to 4 dirty chunks per tick
    let _ = process_dirty_light(w, 4);
}

fn save_dirty_chunks(w: World&) -> i64 {
    if !w.persistence_on { return 0; }
    let _ = make_dir(w.save_dir);
    var saved:   i64     = 0;
    var dim_dir: u8[>..] = [];
    for &c in w.chunks {
        if c.dirty {
            dim_dir.clear();
            dimension_dir(w, c.dim, dim_dir);
            if persistence::save_chunk_file(dim_dir, c) {
                saved++;
            }
        }
    }
    return saved;
}

// Saves (if dirty & persistence_on), releases pooled sections, and unloads a specific chunk.
fn unload_chunk_dim(w: World&, dim: i32, cx: i32, cz: i32) -> bool {
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return false; }
    if w.persistence_on && w.chunks[idx].dirty {
        let _ = make_dir(w.save_dir);
        var dim_dir: u8[>..] = [];
        dimension_dir(w, dim, dim_dir);
        let _ = persistence::save_chunk_file(dim_dir, w.chunks[idx]);
    }
    chunk::release_sections(w.chunks[idx]);
    let key = pack_chunk_key(dim, cx, cz);
    let _ = remove(w.chunk_index, key);
    let last_idx = w.chunks.len - 1;
    if idx != last_idx {
        w.chunks[idx] = w.chunks[last_idx];
        let moved_key = pack_chunk_key(w.chunks[idx].dim, w.chunks[idx].cx, w.chunks[idx].cz);
        let _ = insert(w.chunk_index, moved_key, idx);
    }
    let _ = w.chunks.pop();
    return true;
}

// Saves & evicts chunks farther than `max_dist` from (center_cx, center_cz).
fn evict_far_chunks(w: World&, center_cx: i32, center_cz: i32, max_dist: i32) -> i64 {
    var evicted: i64     = 0;
    var dim_dir: u8[>..] = [];
    var i:       i64     = 0;
    while i < w.chunks.len {
        let dx = abs_i32(w.chunks[i].cx - center_cx);
        let dz = abs_i32(w.chunks[i].cz - center_cz);
        if dx > max_dist || dz > max_dist {
            if w.persistence_on && w.chunks[i].dirty {
                let _ = make_dir(w.save_dir);
                dim_dir.clear();
                dimension_dir(w, w.chunks[i].dim, dim_dir);
                let _ = persistence::save_chunk_file(dim_dir, w.chunks[i]);
            }
            chunk::release_sections(w.chunks[i]);
            let key = pack_chunk_key(w.chunks[i].dim, w.chunks[i].cx, w.chunks[i].cz);
            let _ = remove(w.chunk_index, key);
            let last_idx = w.chunks.len - 1;
            if i != last_idx {
                w.chunks[i] = w.chunks[last_idx];
                let moved_key = pack_chunk_key(w.chunks[i].dim, w.chunks[i].cx, w.chunks[i].cz);
                let _ = insert(w.chunk_index, moved_key, i);
            }
            let _ = w.chunks.pop();
            evicted++;
        } else {
            i++;
        }
    }
    return evicted;
}
