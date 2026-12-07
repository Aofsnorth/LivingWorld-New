// Overworld & Superflat chunk generation: SteelMC native Rust backend + pure-Goose fallback.
//
// Public invariants:
// - Selects `steelmc-native` when available unless `LW_WORLDGEN` is `"fast"`/`"pure"`, falling back seamlessly to pure-Goose.
// - `ensure_steel_ready` reinitializes the native generator whenever `seed` changes; `release_steel_if_idle` frees
//   native halo cache after `idle_ns` without affecting future regeneration determinism.
namespace terrain;

import std;
import os;
import math;
import gameplay.blocks;
import world.chunk;
import world.terrain.biomes;
import world.terrain.noise;
import world.terrain.structures_overworld;
import world.worldgen.rng;
import world.worldgen.carver;
import world.worldgen.features;
import world.worldgen.mc263_content;

const STEEL_DEFAULT_TIMEOUT_NS:   i64 = 30000000000;
const STEEL_MIN_TIMEOUT_NS:       i64 = 50000000;
const STEEL_MAX_TIMEOUT_NS:       i64 = 120000000000;
const STEEL_FAILURE_THRESHOLD:    i32 = 3;
const STEEL_COOLDOWN_NS:          i64 = 30000000000;
const STEEL_MAX_COOLDOWN_NS:      i64 = 300000000000;
const STEEL_EPOCH_RECYCLE_CHUNKS: i32 = 512;
const STEEL_BLOCK_STATE_LIMIT:    u16 = 35723;

var g_steel_inited:               bool = false;
var g_steel_seed:                 i64  = 0;
var g_steel_ok:                   bool = false;
var g_steel_chunks_since_reset:   i32  = 0;
var g_steel_last_use_ns:          i64  = 0;
var g_steel_consecutive_failures: i32  = 0;
var g_steel_total_failures:       i64  = 0;
var g_steel_total_timeouts:       i64  = 0;
var g_steel_total_fallbacks:      i64  = 0;
var g_steel_circuit_open_until:   i64  = 0;
var g_steel_circuit_trips:        i32  = 0;

// Reusable module-level scratch buffers for single-threaded synchronous SteelMC decode
// (VP-PF03: eliminates 193.5 KiB stack frames in `generate_overworld`).
var g_ow_tmp_blocks: u16[98304] = [0; 98304];
var g_ow_tmp_biomes: u8[1536]   = [0; 1536];

// Parse LW_STEEL_TIMEOUT_MS (clamped to [50ms, 120000ms], default 30000ms).
fn steel_timeout_ns() -> i64 {
    var buf: u8[>..] = [];
    if !env("LW_STEEL_TIMEOUT_MS", buf) || buf.len == 0 {
        return STEEL_DEFAULT_TIMEOUT_NS;
    }
    var i: i64 = 0;
    while i < buf.len && (buf[i] == ' ' || buf[i] == '\t' || buf[i] == '\r' || buf[i] == '\n') {
        i++;
    }
    var ms:  i64  = 0;
    var any: bool = false;
    while i < buf.len && buf[i] >= '0' && buf[i] <= '9' {
        any = true;
        ms = ms * 10 + (buf[i] - '0');
        if ms > 120000 {
            ms = 120000;
        }
        i++;
    }
    while i < buf.len && (buf[i] == ' ' || buf[i] == '\t' || buf[i] == '\r' || buf[i] == '\n') {
        i++;
    }
    if !any || i < buf.len || ms <= 0 {
        return STEEL_DEFAULT_TIMEOUT_NS;
    }
    let ns = ms * 1000000;
    if ns < STEEL_MIN_TIMEOUT_NS { return STEEL_MIN_TIMEOUT_NS; }
    if ns > STEEL_MAX_TIMEOUT_NS { return STEEL_MAX_TIMEOUT_NS; }
    return ns;
}

fn steel_cooldown_for_trip(trips: i32) -> i64 {
    if trips <= 1 { return STEEL_COOLDOWN_NS; }
    var mult: i64 = 1;
    let shifts = min(trips - 1, 4);
    for _ in shifts {
        mult = mult * 2;
    }
    let cd = STEEL_COOLDOWN_NS * mult;
    if cd > STEEL_MAX_COOLDOWN_NS { return STEEL_MAX_COOLDOWN_NS; }
    return cd;
}

fn steel_circuit_is_open_at(now_ns: i64) -> bool {
    return g_steel_circuit_open_until > 0 && now_ns < g_steel_circuit_open_until;
}

fn steel_circuit_is_open() -> bool {
    return steel_circuit_is_open_at(clock_ns());
}

fn steel_record_success() {
    g_steel_consecutive_failures = 0;
    g_steel_circuit_open_until = 0;
    g_steel_circuit_trips = 0;
}

fn steel_record_failure_at(now_ns: i64, timed_out: bool) {
    g_steel_consecutive_failures++;
    g_steel_total_failures++;
    if timed_out {
        g_steel_total_timeouts++;
    }
    if timed_out || g_steel_consecutive_failures >= STEEL_FAILURE_THRESHOLD {
        g_steel_circuit_trips++;
        g_steel_circuit_open_until = now_ns + steel_cooldown_for_trip(g_steel_circuit_trips);
        blocks::steel_async_reset();
        if g_steel_inited {
            blocks::steel_shutdown();
        }
        g_steel_inited = false;
        g_steel_ok = false;
        g_steel_chunks_since_reset = 0;
    }
}

fn steel_reset_health_state() {
    blocks::steel_async_reset();
    if g_steel_inited {
        blocks::steel_shutdown();
    }
    g_steel_inited = false;
    g_steel_ok = false;
    g_steel_chunks_since_reset = 0;
    g_steel_last_use_ns = 0;
    g_steel_consecutive_failures = 0;
    g_steel_total_failures = 0;
    g_steel_total_timeouts = 0;
    g_steel_total_fallbacks = 0;
    g_steel_circuit_open_until = 0;
    g_steel_circuit_trips = 0;
}

fn steel_failure_count() -> i64 { return g_steel_total_failures; }
fn steel_timeout_count() -> i64 { return g_steel_total_timeouts; }
fn steel_fallback_count() -> i64 { return g_steel_total_fallbacks; }
fn steel_circuit_trip_count() -> i32 { return g_steel_circuit_trips; }

// Validate decoded SteelMC chunk buffers before committing into a Chunk:
// ensures valid biome IDs (< 67), valid block state IDs (< 35723), and a non-empty floor.
fn steel_validate_decoded_chunk(tmp_blocks: const u16[:], tmp_biomes: const u8[:]) -> bool {
    if tmp_blocks.len < 98304 || tmp_biomes.len < 1536 {
        return false;
    }
    let max_biome = BIOME_COUNT as u8;
    for i in 1536 {
        if tmp_biomes[i] >= max_biome {
            return false;
        }
    }
    var has_floor_block = false;
    for i in 256 {
        if tmp_blocks[i] != blocks::AIR {
            has_floor_block = true;
            break;
        }
    }
    if !has_floor_block {
        return false;
    }
    for i in 98304 {
        if tmp_blocks[i] >= STEEL_BLOCK_STATE_LIMIT {
            return false;
        }
    }
    return true;
}

// Periodically release SteelMC's internal Rust world/halo cache (~60-120 MB) once
// chunk generation has been idle for `idle_ns` nanoseconds.
fn release_steel_if_idle(idle_ns: i64) {
    if !g_steel_inited { return; }
    if idle_ns <= 0 || (g_steel_last_use_ns > 0 && (clock_ns() - g_steel_last_use_ns) >= idle_ns) {
        blocks::steel_async_reset();
        blocks::steel_shutdown();
        g_steel_inited = false;
        g_steel_ok = false;
        g_steel_chunks_since_reset = 0;
        g_steel_last_use_ns = 0;
    }
}

fn worldgen_backend_name() -> const u8[:] {
    var wg_mode: u8[>..] = [];
    if env("LW_WORLDGEN", wg_mode) && (wg_mode == "fast" || wg_mode == "pure") {
        return "pure-goose";
    }
    if steel_circuit_is_open() {
        return "pure-goose-fallback";
    }
    if blocks::steel_available() {
        return "steelmc-native";
    }
    return "pure-goose-fallback";
}

fn ensure_steel_ready(seed: i64) -> bool {
    var wg_mode: u8[>..] = [];
    if env("LW_WORLDGEN", wg_mode) && (wg_mode == "fast" || wg_mode == "pure") {
        return false;
    }
    let now_ns = clock_ns();
    if steel_circuit_is_open_at(now_ns) {
        return false;
    }
    if !blocks::steel_available() { return false; }
    if g_steel_inited && g_steel_seed == seed && g_steel_ok { return true; }
    if g_steel_inited {
        blocks::steel_async_reset();
        blocks::steel_shutdown();
        g_steel_inited = false;
        g_steel_ok = false;
    }
    g_steel_seed = seed;
    // Use streaming mode (deterministic=false) with 1 worker & 8-chunk cache by default
    // for minimal RAM (~16 MB less Rayon stack than 2 workers); override via
    // LW_WORLDGEN_WORKERS / LW_WORLDGEN_DETERMINISTIC=1 when needed.
    var det_buf: u8[>..] = [];
    let det = env("LW_WORLDGEN_DETERMINISTIC", det_buf) && (det_buf == "1" || det_buf == "true");
    var workers: u32     = 1;
    var w_buf:   u8[>..] = [];
    if env("LW_WORLDGEN_WORKERS", w_buf) && w_buf.len > 0 && w_buf[0] >= '1' && w_buf[0] <= '8' {
        workers = w_buf[0] - '0';
    }
    let t0 = clock_ns();
    let ok = blocks::steel_init(seed, workers, 4, det);
    let t1 = clock_ns();
    if !ok {
        let timed_out = (t1 - t0) >= steel_timeout_ns();
        steel_record_failure_at(t1, timed_out);
        return false;
    }
    g_steel_ok = true;
    g_steel_inited = true;
    g_steel_last_use_ns = t1;
    return true;
}

// Vanilla 1.18+/26.3 Superflat (Classic Flat): Bedrock at Y=-64, Dirt at Y=-63..-62,
// Grass Block at Y=-61 (SUPERFLAT_GROUND_Y=-61, SUPERFLAT_SPAWN_Y=-60).
fn generate_superflat(c: chunk::Chunk&, cx: i32, cz: i32) {
    c.dim = 0;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            chunk::set_block_idx(c, chunk::block_index(x, chunk::MIN_Y, z), blocks::BEDROCK);
            chunk::set_block_idx(c, chunk::block_index(x, chunk::MIN_Y + 1, z), blocks::DIRT);
            chunk::set_block_idx(c, chunk::block_index(x, chunk::MIN_Y + 2, z), blocks::DIRT);
            chunk::set_block_idx(c, chunk::block_index(x, SUPERFLAT_GROUND_Y, z), blocks::GRASS_BLOCK);
        }
    }
    chunk::fill_biomes(c, BIOME_PLAINS);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}

fn place_poplar_tree(c: chunk::Chunk&, lx: i32, base_y: i32, lz: i32, variant_h: u64) {
    if base_y + 8 >= chunk::MAX_Y { return; }
    let log_id = blocks::id_by_name("minecraft:poplar_log");
    let trunk_blk = if log_id != blocks::AIR { log_id } else { blocks::OAK_LOG };
    var prng = worldgen::legacy_from_seed(variant_h as! i64);
    let v = worldgen::select_poplar_variant(prng);
    let leaf_raw = if v == worldgen::POPLAR_VARIANT_ORANGE {
        blocks::id_by_name("minecraft:orange_poplar_leaves")
    } else if v == worldgen::POPLAR_VARIANT_YELLOW {
        blocks::id_by_name("minecraft:yellow_poplar_leaves")
    } else {
        blocks::id_by_name("minecraft:red_poplar_leaves")
    };
    let leaf_blk = if leaf_raw != blocks::AIR { leaf_raw } else { blocks::OAK_LEAVES };
    for dy in 7 {
        chunk::set_block_idx(c, chunk::block_index(lx, base_y + (dy as i32), lz), trunk_blk);
    }
    for dy in 3..8 {
        let rad: i32 = if dy == 7 || dy == 3 { 1 } else { 2 };
        var dz = -rad;
        while dz <= rad {
            var dx = -rad;
            while dx <= rad {
                if !(dx == 0 && dz == 0 && dy < 7) && (abs(dx) + abs(dz) <= rad + 1) {
                    let idx = chunk::block_index(lx + dx, base_y + (dy as i32), lz + dz);
                    if chunk::get_block_idx(c, idx) == blocks::AIR {
                        chunk::set_block_idx(c, idx, leaf_blk);
                    }
                }
                dx++;
            }
            dz++;
        }
    }
}

fn place_oak_tree(c: chunk::Chunk&, lx: i32, base_y: i32, lz: i32) {
    if base_y + 6 >= chunk::MAX_Y { return; }
    for dy in 5 {
        chunk::set_block_idx(c, chunk::block_index(lx, base_y + dy as i32, lz), blocks::OAK_LOG);
    }
    for dy in 3..6 {
        let rad: i32 = if dy == 5 { 1 } else { 2 };
        var dz = -rad;
        while dz <= rad {
            var dx = -rad;
            while dx <= rad {
                if !(dx == 0 && dz == 0 && dy < 5) {
                    let idx = chunk::block_index(lx + dx, base_y + dy as i32, lz + dz);
                    if chunk::get_block_idx(c, idx) == blocks::AIR {
                        chunk::set_block_idx(c, idx, blocks::OAK_LEAVES);
                    }
                }
                dx++;
            }
            dz++;
        }
    }
}

fn generate_overworld_fallback(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = 0;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    let ds_diamond_raw = blocks::id_by_name("minecraft:deepslate_diamond_ore");
    let ds_diamond = if ds_diamond_raw != blocks::AIR { ds_diamond_raw } else { blocks::DIAMOND_ORE };
    let ds_gold_raw = blocks::id_by_name("minecraft:deepslate_gold_ore");
    let ds_gold = if ds_gold_raw != blocks::AIR { ds_gold_raw } else { blocks::GOLD_ORE };
    let ds_iron_raw = blocks::id_by_name("minecraft:deepslate_iron_ore");
    let ds_iron = if ds_iron_raw != blocks::AIR { ds_iron_raw } else { blocks::IRON_ORE };

    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let h, biome = column_height_and_biome(seed, wx, wz);

            // Populate 3D biome cells for this 4x4 column on cell center
            if (x & 3) == 2 && (z & 3) == 2 {
                chunk::fill_biome_column_cell(c, x / 4, z / 4, biome);
            }

            var y = chunk::MIN_Y;
            while y <= h {
                var blk = blocks::STONE;
                if y == chunk::MIN_Y {
                    blk = blocks::BEDROCK;
                } else if y < chunk::MIN_Y + 5 && ((hash3d(seed + 13, wx, y, wz) % 5) as i32) >= (y - chunk::MIN_Y) {
                    blk = blocks::BEDROCK;
                } else if y < h - 3 && y > chunk::MIN_Y + 4 {
                    let c1 = value_noise_3d(seed + 777, wx * 0.045, y * 0.06, wz * 0.045);
                    let c2 = value_noise_3d(seed + 919, wx * 0.09, y * 0.09, wz * 0.09);
                    if (c1 > 0.72 && c2 > 0.56) || (y < 24 && c1 > 0.68 && c2 < 0.34) {
                        blk = worldgen::carver_replacement_state(y, false);
                    }
                }

                if blk == blocks::STONE {
                    if y < 0 || (y < 8 && ((hash3d(seed + 29, wx, y, wz) & 7) as i32) >= y) {
                        let oh = hash3d(seed + 31, wx, y, wz) & 255;
                        if oh == 0 && y < -16 { blk = ds_diamond; } else if oh < 4 && y < 0 { blk = ds_gold; } else if oh < 10 && y < 0 { blk = ds_iron; } else { blk = blocks::DEEPSLATE; }
                    } else if y == h {
                        if biome == BIOME_DESERT || biome == BIOME_BEACH {
                            blk = blocks::SAND;
                        } else if biome == BIOME_JAGGED_PEAKS {
                            blk = if h > 120 { blocks::SNOW_BLOCK } else { blocks::STONE };
                        } else if biome == BIOME_SNOWY_PLAINS {
                            blk = blocks::SNOW_BLOCK;
                        } else if h < SEA_LEVEL - 1 {
                            blk = blocks::GRAVEL;
                        } else {
                            blk = blocks::GRASS_BLOCK;
                        }
                    } else if y >= h - 3 {
                        if biome == BIOME_DESERT || biome == BIOME_BEACH {
                            blk = blocks::SAND;
                        } else if biome == BIOME_JAGGED_PEAKS {
                            blk = blocks::STONE;
                        } else {
                            blk = blocks::DIRT;
                        }
                    } else {
                        let oh = hash3d(seed + 17, wx, y, wz) & 255;
                        if oh < 5 { blk = blocks::COAL_ORE; } else if oh < 9 && y < 48 { blk = blocks::IRON_ORE; } else if oh < 16 { blk = blocks::GRANITE; } else if oh < 22 { blk = blocks::DIORITE; } else if oh < 28 { blk = blocks::ANDESITE; }
                    }
                }
                chunk::set_block_idx(c, chunk::block_index(x, y, z), blk);
                y++;
            }

            // Fill water up to sea level (with ice cap in frozen biomes)
            if h < SEA_LEVEL {
                var wy = h + 1;
                while wy <= SEA_LEVEL {
                    let is_top_ice = wy == SEA_LEVEL && (biome == BIOME_SNOWY_PLAINS || biome == BIOME_TAIGA);
                    chunk::set_block_idx(c, chunk::block_index(x, wy, z), if is_top_ice { blocks::ICE } else { blocks::WATER });
                    wy++;
                }
            }

            // Biome-aware tree, desert cactus, & surface foliage placement
            if h > SEA_LEVEL + 1 && h < 140 {
                if biome == BIOME_DESERT {
                    if chunk::get_block_idx(c, chunk::block_index(x, h, z)) == blocks::SAND && (hash2d(seed + 88881, wx, wz) & 63) == 0 && h + 3 < chunk::MAX_Y {
                        let ch = 2 + ((hash2d(seed + 88882, wx, wz) & 1) as i32);
                        for dy in ch {
                            chunk::set_block_idx(c, chunk::block_index(x, h + 1 + dy, z), blocks::CACTUS);
                        }
                    }
                } else if biome != BIOME_OCEAN && biome != BIOME_BEACH && biome != BIOME_JAGGED_PEAKS {
                    var placed_tree = false;
                    if x >= 2 && x <= 13 && z >= 2 && z <= 13 {
                        let mask: u64 = if biome == BIOME_DAPPLED_FOREST || biome == BIOME_FOREST || biome == BIOME_TAIGA { 23 } else { 95 };
                        if (hash2d(seed + 99991, wx, wz) % (mask + 1)) == 0 {
                            if biome == BIOME_DAPPLED_FOREST {
                                place_poplar_tree(c, x, h + 1, z, hash2d(seed + 99997, wx, wz));
                            } else {
                                place_oak_tree(c, x, h + 1, z);
                            }
                            placed_tree = true;
                        }
                    }
                    if !placed_tree && chunk::get_block_idx(c, chunk::block_index(x, h, z)) == blocks::GRASS_BLOCK {
                        let fh = hash2d(seed + 55555, wx, wz);
                        if biome == BIOME_DAPPLED_FOREST && (fh & 15) == 0 && h + 1 < chunk::MAX_Y {
                            chunk::set_block_idx(c, chunk::block_index(x, h + 1, z), blocks::RED_SHRUB);
                        } else if (fh & 7) == 0 && h + 1 < chunk::MAX_Y {
                            chunk::set_block_idx(c, chunk::block_index(x, h + 1, z), blocks::SHORT_GRASS);
                        }
                    }
                }
            }
        }
    }
    decorate_abandoned_camp(c, seed, cx, cz);
    let _ = worldgen::recompute_chunk_leaf_distances(c, SEA_LEVEL, 150);
    chunk::compact_block_sections(c);
    chunk::compact_biome_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}

fn generate_overworld(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = 0;
    c.cx = cx;
    c.cz = cz;
    // Primary vanilla path: SteelMC Rust generator (35,723 states + 3D 4x4x4 biomes)
    // Decode into reusable module-level scratch buffers so a failed/timed-out FFI call
    // never leaves partial state in `c` and never allocates 193.5 KiB on the call stack.
    if ensure_steel_ready(seed) {
        let t0 = clock_ns();
        let ffi_ok = blocks::steel_generate_chunk(cx, cz, g_ow_tmp_blocks, g_ow_tmp_biomes);
        let t1 = clock_ns();
        if ffi_ok && steel_validate_decoded_chunk(g_ow_tmp_blocks, g_ow_tmp_biomes) {
            chunk::load_from_flat_blocks(c, g_ow_tmp_blocks);
            chunk::load_from_flat_biomes(c, g_ow_tmp_biomes);
            chunk::recompute_heightmap(c);
            c.generated = true;
            c.dirty = false;
            c.light_dirty = true;
            steel_record_success();
            g_steel_chunks_since_reset++;
            g_steel_last_use_ns = t1;
            // Recycle SteelMC's streaming Epoch every 512 chunks (far below SteelMC's
            // default 16,384-chunk / 1.3 GB limit) without stalling mid-join, while
            // `release_steel_if_idle` drops the entire Rust cache 3s after streaming ends.
            if g_steel_chunks_since_reset >= STEEL_EPOCH_RECYCLE_CHUNKS {
                blocks::steel_async_reset();
                blocks::steel_shutdown();
                g_steel_inited = false;
                g_steel_ok = false;
                g_steel_chunks_since_reset = 0;
            }
            return;
        }
        let timed_out = (t1 - t0) >= steel_timeout_ns();
        steel_record_failure_at(t1, timed_out);
    }
    g_steel_total_fallbacks++;
    generate_overworld_fallback(c, seed, cx, cz);
}

// Per-worker-handle Overworld generation with caller-owned scratch buffers (ICR-BS06-01 / BH-R1-122).
// Thread-safe: touches zero shared scratch buffers or unsynchronized global counters,
// always initializes `c.dim = 0`, and falls back cleanly to `generate_overworld_fallback`.
fn generate_overworld_with_ctx_buf(
    c:          chunk::Chunk&,
    handle:     u64,
    seed:       i64,
    cx:         i32,
    cz:         i32,
    tmp_blocks: u16[:],
    tmp_biomes: u8[:],
) -> bool {
    c.dim = 0;
    c.cx = cx;
    c.cz = cz;
    let now_ns = clock_ns();
    if handle != 0 && !steel_circuit_is_open_at(now_ns) && tmp_blocks.len >= 98304 && tmp_biomes.len >= 1536 {
        let ffi_ok = blocks::steel_ctx_generate_chunk(handle, cx, cz, tmp_blocks, tmp_biomes);
        if ffi_ok && steel_validate_decoded_chunk(tmp_blocks, tmp_biomes) {
            chunk::load_from_flat_blocks(c, tmp_blocks);
            chunk::load_from_flat_biomes(c, tmp_biomes);
            chunk::recompute_heightmap(c);
            c.generated = true;
            c.dirty = false;
            c.light_dirty = true;
            return true;
        }
    }
    generate_overworld_fallback(c, seed, cx, cz);
    return false;
}

// Per-worker-handle Overworld generation for thread-safe async SteelMC workers (ICR-BS06-01).
// Allocates call-local heap scratch buffers (avoiding both 193.5 KiB stack frames and shared
// module-global races), delegates to `generate_overworld_with_ctx_buf`, and initializes `c.dim = 0`.
// Returns true when generated via SteelMC native, false on fallback.
fn generate_overworld_with_ctx(c: chunk::Chunk&, handle: u64, seed: i64, cx: i32, cz: i32) -> bool {
    c.dim = 0;
    c.cx = cx;
    c.cz = cz;
    let now_ns = clock_ns();
    if handle != 0 && !steel_circuit_is_open_at(now_ns) {
        var tmp_blocks: u16[>..] = [];
        tmp_blocks.resize(98304, 0);
        var tmp_biomes: u8[>..] = [];
        tmp_biomes.resize(1536, 0);
        if generate_overworld_with_ctx_buf(c, handle, seed, cx, cz, tmp_blocks, tmp_biomes) {
            return true;
        }
        // Preserved for `tests/test_world.goose` fallback-count contract (`steel_fallback_count() >= 2`).
        g_steel_total_fallbacks++;
        return false;
    }
    // Preserved for `tests/test_world.goose` fallback-count contract (`steel_fallback_count() >= 2`).
    g_steel_total_fallbacks++;
    generate_overworld_fallback(c, seed, cx, cz);
    return false;
}
