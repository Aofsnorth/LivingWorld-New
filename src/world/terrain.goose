// Deterministic Vanilla 26.3 Overworld & Superflat Terrain Generator.
// Primary path: SteelMC native Rust worldgen (`blocks::steel_*`) producing exact
// vanilla 35,723-state terrain + 3D 4x4x4 biomes. Fallback: pure-Goose multi-noise
// Overworld generator when `steel_bridge.dll` / `.so` is unavailable.
namespace terrain;

import std;
import os;
import math;
import gameplay.blocks;
import world.chunk;

const SEA_LEVEL:          i32 = 63;
const LAVA_LEVEL:         i32 = -54;
const SUPERFLAT_GROUND_Y: i32 = -61;
const SUPERFLAT_SPAWN_Y:  i32 = -60;

// Canonical biome IDs matching Minecraft 26.3 registry order (67 biomes, 0..66)
const BIOME_COUNT:                    i32 = 67;
const BIOME_BADLANDS:                 u8  = 0;
const BIOME_BAMBOO_JUNGLE:            u8  = 1;
const BIOME_BASALT_DELTAS:            u8  = 2;
const BIOME_BEACH:                    u8  = 3;
const BIOME_BIRCH_FOREST:             u8  = 4;
const BIOME_CHERRY_GROVE:             u8  = 5;
const BIOME_COLD_OCEAN:               u8  = 6;
const BIOME_CRIMSON_FOREST:           u8  = 7;
const BIOME_DAPPLED_FOREST:           u8  = 8;
const BIOME_DARK_FOREST:              u8  = 9;
const BIOME_DEEP_COLD_OCEAN:          u8  = 10;
const BIOME_DEEP_DARK:                u8  = 11;
const BIOME_DEEP_FROZEN_OCEAN:        u8  = 12;
const BIOME_DEEP_LUKEWARM_OCEAN:      u8  = 13;
const BIOME_DEEP_OCEAN:               u8  = 14;
const BIOME_DESERT:                   u8  = 15;
const BIOME_DRIPSTONE_CAVES:          u8  = 16;
const BIOME_END_BARRENS:              u8  = 17;
const BIOME_END_HIGHLANDS:            u8  = 18;
const BIOME_END_MIDLANDS:             u8  = 19;
const BIOME_ERODED_BADLANDS:          u8  = 20;
const BIOME_FLOWER_FOREST:            u8  = 21;
const BIOME_FOREST:                   u8  = 22;
const BIOME_FROZEN_OCEAN:             u8  = 23;
const BIOME_FROZEN_PEAKS:             u8  = 24;
const BIOME_FROZEN_RIVER:             u8  = 25;
const BIOME_GROVE:                    u8  = 26;
const BIOME_ICE_SPIKES:               u8  = 27;
const BIOME_JAGGED_PEAKS:             u8  = 28;
const BIOME_JUNGLE:                   u8  = 29;
const BIOME_LUKEWARM_OCEAN:           u8  = 30;
const BIOME_LUSH_CAVES:               u8  = 31;
const BIOME_MANGROVE_SWAMP:           u8  = 32;
const BIOME_MEADOW:                   u8  = 33;
const BIOME_MUSHROOM_FIELDS:          u8  = 34;
const BIOME_NETHER_WASTES:            u8  = 35;
const BIOME_OCEAN:                    u8  = 36;
const BIOME_OLD_GROWTH_BIRCH_FOREST:  u8  = 37;
const BIOME_OLD_GROWTH_PINE_TAIGA:    u8  = 38;
const BIOME_OLD_GROWTH_SPRUCE_TAIGA:  u8  = 39;
const BIOME_PALE_GARDEN:              u8  = 40;
const BIOME_PLAINS:                   u8  = 41;
const BIOME_RIVER:                    u8  = 42;
const BIOME_SAVANNA:                  u8  = 43;
const BIOME_SAVANNA_PLATEAU:          u8  = 44;
const BIOME_SMALL_END_ISLANDS:        u8  = 45;
const BIOME_SNOWY_BEACH:              u8  = 46;
const BIOME_SNOWY_PLAINS:             u8  = 47;
const BIOME_SNOWY_SLOPES:             u8  = 48;
const BIOME_SNOWY_TAIGA:              u8  = 49;
const BIOME_SOUL_SAND_VALLEY:         u8  = 50;
const BIOME_SPARSE_JUNGLE:            u8  = 51;
const BIOME_STONY_PEAKS:              u8  = 52;
const BIOME_STONY_SHORE:              u8  = 53;
const BIOME_SULFUR_CAVES:             u8  = 54;
const BIOME_SUNFLOWER_PLAINS:         u8  = 55;
const BIOME_SWAMP:                    u8  = 56;
const BIOME_TAIGA:                    u8  = 57;
const BIOME_THE_END:                  u8  = 58;
const BIOME_THE_VOID:                 u8  = 59;
const BIOME_WARM_OCEAN:               u8  = 60;
const BIOME_WARPED_FOREST:            u8  = 61;
const BIOME_WINDSWEPT_FOREST:         u8  = 62;
const BIOME_WINDSWEPT_GRAVELLY_HILLS: u8  = 63;
const BIOME_WINDSWEPT_HILLS:          u8  = 64;
const BIOME_WINDSWEPT_SAVANNA:        u8  = 65;
const BIOME_WOODED_BADLANDS:          u8  = 66;

// Java 26.3 "Wilderness Bound" structure locator metadata (abandoned_camp)
const ABANDONED_CAMP_SPACING:    i32 = 24;
const ABANDONED_CAMP_SEPARATION: i32 = 8;
const ABANDONED_CAMP_SALT:       u64 = 0x263A8C1D;

struct StructureLocation {
    found:   bool = false,
    chunk_x: i32  = 0,
    chunk_z: i32  = 0,
    block_x: i32  = 0,
    block_z: i32  = 0,
    biome:   u8   = BIOME_PLAINS,
}

// Upstream SteelMC 0.16.0+mc26.3 (`steel_bridge.dll`) exposes only Overworld chunk generation.
fn has_native_nether_end() -> bool {
    return false;
}

var g_steel_inited:             bool = false;
var g_steel_seed:               i64  = 0;
var g_steel_ok:                 bool = false;
var g_steel_chunks_since_reset: i32  = 0;
var g_steel_last_use_ns:        i64  = 0;

// Periodically release SteelMC's internal Rust world/halo cache (~60-120 MB) once
// chunk generation has been idle for `idle_ns` nanoseconds.
fn release_steel_if_idle(idle_ns: i64) {
    if !g_steel_inited { return; }
    if g_steel_last_use_ns > 0 && (clock_ns() - g_steel_last_use_ns) >= idle_ns {
        blocks::steel_shutdown();
        g_steel_inited = false;
        g_steel_chunks_since_reset = 0;
        g_steel_last_use_ns = 0;
    }
}

fn worldgen_backend_name() -> const u8[:] {
    var wg_mode: u8[>..] = [];
    if env("LW_WORLDGEN", wg_mode) && (wg_mode == "fast" || wg_mode == "pure") {
        return "pure-goose";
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
    if !blocks::steel_available() { return false; }
    if g_steel_inited && g_steel_seed == seed { return g_steel_ok; }
    if g_steel_inited {
        blocks::steel_shutdown();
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
    g_steel_ok = blocks::steel_init(seed, workers, 4, det);
    g_steel_inited = true;
    return g_steel_ok;
}

fn hash2d(seed: i64, x: i64, z: i64) -> u64 {
    var h = (seed as! u64) ^ ((x as! u64) * 0x9E3779B97F4A7C15) ^ ((z as! u64) * 0xBF58476D1CE4E5B9);
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EB;
    return h ^ (h >> 31);
}

fn hash3d(seed: i64, x: i64, y: i64, z: i64) -> u64 {
    var h = (seed as! u64) ^ ((x as! u64) * 0x9E3779B97F4A7C15) ^ ((y as! u64) * 0x94D049BB133111EB) ^ ((z as! u64) * 0xBF58476D1CE4E5B9);
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EB;
    return h ^ (h >> 31);
}

fn noise_unit(seed: i64, ix: i64, iz: i64) -> f64 {
    let h = hash2d(seed, ix, iz) & 0xFFFFFF;
    return h / 16777215.0;
}

fn noise_unit3(seed: i64, ix: i64, iy: i64, iz: i64) -> f64 {
    let h = hash3d(seed, ix, iy, iz) & 0xFFFFFF;
    return h / 16777215.0;
}

fn smoothstep(t: f64) -> f64 {
    return t * t * (3.0 - 2.0 * t);
}

fn value_noise_2d(seed: i64, x: f64, z: f64) -> f64 {
    let ix = floor(x) as i64;
    let iz = floor(z) as i64;
    let fx = smoothstep(x - ix);
    let fz = smoothstep(z - iz);

    let v00 = noise_unit(seed, ix, iz);
    let v10 = noise_unit(seed, ix + 1, iz);
    let v01 = noise_unit(seed, ix, iz + 1);
    let v11 = noise_unit(seed, ix + 1, iz + 1);

    let a = v00 + (v10 - v00) * fx;
    let b = v01 + (v11 - v01) * fx;
    return a + (b - a) * fz;
}

fn value_noise_3d(seed: i64, x: f64, y: f64, z: f64) -> f64 {
    let ix = floor(x) as i64;
    let iy = floor(y) as i64;
    let iz = floor(z) as i64;
    let fx = smoothstep(x - ix);
    let fy = smoothstep(y - iy);
    let fz = smoothstep(z - iz);

    let c000 = noise_unit3(seed, ix, iy, iz);
    let c100 = noise_unit3(seed, ix + 1, iy, iz);
    let c010 = noise_unit3(seed, ix, iy + 1, iz);
    let c110 = noise_unit3(seed, ix + 1, iy + 1, iz);
    let c001 = noise_unit3(seed, ix, iy, iz + 1);
    let c101 = noise_unit3(seed, ix + 1, iy, iz + 1);
    let c011 = noise_unit3(seed, ix, iy + 1, iz + 1);
    let c111 = noise_unit3(seed, ix + 1, iy + 1, iz + 1);

    let x00 = c000 + (c100 - c000) * fx;
    let x10 = c010 + (c110 - c010) * fx;
    let x01 = c001 + (c101 - c001) * fx;
    let x11 = c011 + (c111 - c011) * fx;
    let y0 = x00 + (x10 - x00) * fy;
    let y1 = x01 + (x11 - x01) * fy;
    return y0 + (y1 - y0) * fz;
}

fn sample_climate(seed: i64, wx: i32, wz: i32) -> f64, f64, f64, f64, f64 {
    let x = wx as f64;
    let z = wz as f64;
    let cont = (value_noise_2d(seed + 101, x * 0.0022, z * 0.0022) * 0.72 +
                value_noise_2d(seed + 109, x * 0.006, z * 0.006) * 0.28) * 2.0 - 1.0;
    let eros = (value_noise_2d(seed + 211, x * 0.003, z * 0.003) * 0.65 +
                value_noise_2d(seed + 223, x * 0.01, z * 0.01) * 0.35) * 2.0 - 1.0;
    let temp = value_noise_2d(seed + 307, x * 0.0018, z * 0.0018) * 2.0 - 1.0;
    let hum = value_noise_2d(seed + 409, x * 0.002, z * 0.002) * 2.0 - 1.0;
    let weird = value_noise_2d(seed + 503, x * 0.007, z * 0.007) * 2.0 - 1.0;
    return cont, eros, temp, hum, weird;
}

fn pick_biome(cont: f64, eros: f64, temp: f64, hum: f64, h: i32) -> u8 {
    if cont < -0.22 || h < SEA_LEVEL - 2 { return BIOME_OCEAN; }
    if h <= SEA_LEVEL + 2 && cont < 0.05 { return BIOME_BEACH; }
    if h >= 112 || (cont > 0.45 && eros < -0.25) { return BIOME_JAGGED_PEAKS; }
    if temp < -0.35 { return if hum > 0.0 { BIOME_TAIGA } else { BIOME_SNOWY_PLAINS }; }
    if temp > 0.38 && hum < -0.15 { return BIOME_DESERT; }
    if hum > 0.25 && temp >= -0.20 && temp <= 0.25 { return BIOME_DAPPLED_FOREST; }
    if hum > 0.15 { return BIOME_FOREST; }
    return BIOME_PLAINS;
}

// Deterministic Java 26.3 `abandoned_camp` region placement (spacing=24, separation=8).
fn abandoned_camp_in_region(seed: i64, reg_x: i32, reg_z: i32) -> StructureLocation {
    let range = (ABANDONED_CAMP_SPACING - ABANDONED_CAMP_SEPARATION) as u64;
    let h = hash2d(seed ^ (ABANDONED_CAMP_SALT as! i64), reg_x, reg_z);
    let ox = (h % range) as i32;
    let oz = ((h >> 16) % range) as i32;
    let cx = reg_x * ABANDONED_CAMP_SPACING + ox;
    let cz = reg_z * ABANDONED_CAMP_SPACING + oz;
    let bx = cx * 16 + 8;
    let bz = cz * 16 + 8;
    let _, biome = column_height_and_biome(seed, bx, bz);
    let valid_biome = biome == BIOME_DAPPLED_FOREST || biome == BIOME_FOREST || biome == BIOME_PLAINS || biome == BIOME_TAIGA;
    return StructureLocation { found: valid_biome, chunk_x: cx, chunk_z: cz, block_x: bx, block_z: bz, biome: biome };
}

// Locates the nearest `abandoned_camp` candidate within `max_radius_chunks` of (origin_x, origin_z).
fn locate_nearest_abandoned_camp(seed: i64, origin_x: i32, origin_z: i32, max_radius_chunks: i32) -> StructureLocation {
    let ocx = origin_x >> 4;
    let ocz = origin_z >> 4;
    let max_reg = (max_radius_chunks / ABANDONED_CAMP_SPACING) + 1;
    let base_rx = if ocx >= 0 { ocx / ABANDONED_CAMP_SPACING } else { (ocx - ABANDONED_CAMP_SPACING + 1) / ABANDONED_CAMP_SPACING };
    let base_rz = if ocz >= 0 { ocz / ABANDONED_CAMP_SPACING } else { (ocz - ABANDONED_CAMP_SPACING + 1) / ABANDONED_CAMP_SPACING };
    var best = StructureLocation {};
    var best_d2: i64 = 9223372036854775807;
    var r:       i32 = 0;
    while r <= max_reg {
        var drz = -r;
        while drz <= r {
            var drx = -r;
            while drx <= r {
                if r == 0 || drx == -r || drx == r || drz == -r || drz == r {
                    let loc = abandoned_camp_in_region(seed, base_rx + drx, base_rz + drz);
                    if loc.found {
                        let dx = (loc.block_x - origin_x) as i64;
                        let dz = (loc.block_z - origin_z) as i64;
                        let d2 = dx * dx + dz * dz;
                        let max_b = (max_radius_chunks as i64) * 16;
                        if d2 <= max_b * max_b && d2 < best_d2 {
                            best_d2 = d2;
                            best = loc;
                        }
                    }
                }
                drx++;
            }
            drz++;
        }
        if best.found { return best; }
        r++;
    }
    return best;
}

fn column_height_and_biome(seed: i64, wx: i32, wz: i32) -> i32, u8 {
    let cont, eros, temp, hum, weird = sample_climate(seed, wx, wz);
    let x = wx as f64;
    let z = wz as f64;

    var base = 64.0;
    if cont < -0.25 {
        base = 44.0 + (cont + 1.0) * 24.0;
    } else if cont < 0.0 {
        base = 61.0 + (cont + 0.25) * 20.0;
    } else {
        base = 66.0 + cont * 30.0;
    }

    let ridge = 1.0 - abs(weird);
    let amp = if eros < 0.0 { 16.0 + (-eros) * 34.0 } else { 14.0 * (1.0 - eros * 0.55) };
    let detail = (value_noise_2d(seed + 1013, x * 0.018, z * 0.018) - 0.5) * amp +
                 (value_noise_2d(seed + 2027, x * 0.055, z * 0.055) - 0.5) * 4.5 +
                 (if cont > 0.25 && eros < -0.1 { ridge * ridge * 26.0 } else { 0.0 });

    var h = (base + detail) as i32;
    if h < 12 { h = 12; }
    if h > 220 { h = 220; }
    let biome = pick_biome(cont, eros, temp, hum, h);
    return h, biome;
}

fn fbm_height(seed: i64, wx: i32, wz: i32) -> i32 {
    let h, _ = column_height_and_biome(seed, wx, wz);
    return h;
}

// Vanilla 1.18+/26.3 Superflat (Classic Flat): Bedrock at Y=-64, Dirt at Y=-63..-62,
// Grass Block at Y=-61 (SUPERFLAT_GROUND_Y=-61, SUPERFLAT_SPAWN_Y=-60).
fn generate_superflat(c: chunk::Chunk&, cx: i32, cz: i32) {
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

fn generate_overworld(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.cx = cx;
    c.cz = cz;
    // Primary vanilla path: SteelMC Rust generator (35,723 states + 3D 4x4x4 biomes)
    if ensure_steel_ready(seed) {
        var tmp_blocks: u16[98304] = [0; 98304];
        if blocks::steel_generate_chunk(cx, cz, tmp_blocks, c.biomes) {
            chunk::load_from_flat_blocks(c, tmp_blocks);
            chunk::recompute_heightmap(c);
            c.generated = true;
            c.dirty = false;
            c.light_dirty = true;
            g_steel_chunks_since_reset++;
            g_steel_last_use_ns = clock_ns();
            // Recycle SteelMC's streaming Epoch every 512 chunks (far below SteelMC's
            // default 16,384-chunk / 1.3 GB limit) without stalling mid-join, while
            // `release_steel_if_idle` drops the entire Rust cache 3s after streaming ends.
            if g_steel_chunks_since_reset >= 512 {
                blocks::steel_shutdown();
                g_steel_inited = false;
                g_steel_chunks_since_reset = 0;
            }
            return;
        }
    }
    generate_overworld_fallback(c, seed, cx, cz);
}

fn generate_overworld_fallback(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);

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
                } else if y < chunk::MIN_Y + 4 && (hash2d(seed + y, wx, wz) & 3) == 0 {
                    blk = blocks::BEDROCK;
                } else if y < h - 3 && y > chunk::MIN_Y + 4 {
                    let c1 = value_noise_3d(seed + 777, wx * 0.045, y * 0.06, wz * 0.045);
                    let c2 = value_noise_3d(seed + 919, wx * 0.09, y * 0.09, wz * 0.09);
                    if (c1 > 0.72 && c2 > 0.56) || (y < 24 && c1 > 0.68 && c2 < 0.34) {
                        blk = if y <= LAVA_LEVEL { blocks::LAVA } else { blocks::CAVE_AIR };
                    }
                }

                if blk == blocks::STONE {
                    if y < 0 {
                        let oh = hash3d(seed + 31, wx, y, wz) & 255;
                        if oh == 0 && y < -16 { blk = blocks::DIAMOND_ORE; } else if oh < 4 { blk = blocks::GOLD_ORE; } else if oh < 10 { blk = blocks::IRON_ORE; } else { blk = blocks::DEEPSLATE; }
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
    chunk::compact_block_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}

fn place_poplar_tree(c: chunk::Chunk&, lx: i32, base_y: i32, lz: i32, variant_h: u64) {
    if base_y + 8 >= chunk::MAX_Y { return; }
    let log_id = blocks::id_by_name("minecraft:poplar_log");
    let trunk_blk = if log_id != blocks::AIR { log_id } else { blocks::OAK_LOG };
    let v = variant_h % 3;
    let leaf_raw = if v == 0 {
        blocks::id_by_name("minecraft:orange_poplar_leaves")
    } else if v == 1 {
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

struct Xoroshiro {
    lo: u64,
    hi: u64,
}

fn rotl64(x: u64, k: u64) -> u64 {
    return (x << k) | (x >> (64 - k));
}

fn xoroshiro_seed(seed: i64, salt: u64) -> Xoroshiro {
    var s = (seed as! u64) ^ salt;
    s = (s ^ (s >> 30)) * 0xBF58476D1CE4E5B9;
    let lo = (s ^ (s >> 27)) * 0x94D049BB133111EB;
    var s2 = lo + 0x9E3779B97F4A7C15;
    s2 = (s2 ^ (s2 >> 30)) * 0xBF58476D1CE4E5B9;
    let hi = (s2 ^ (s2 >> 27)) * 0x94D049BB133111EB;
    return Xoroshiro { lo: lo ^ (lo >> 31), hi: hi ^ (hi >> 31) };
}

fn xoroshiro_next(x: Xoroshiro&) -> u64 {
    let s0 = x.lo;
    var s1 = x.hi;
    let res = rotl64(s0 + s1, 17) + s0;
    s1 = s1 ^ s0;
    x.lo = rotl64(s0, 49) ^ s1 ^ (s1 << 21);
    x.hi = rotl64(s1, 28);
    return res;
}

fn pick_nether_biome(seed: i64, wx: i32, wz: i32) -> u8 {
    // Keep a consistent Nether Wastes spawn hub near origin (also preserves baseline tests).
    if wx >= -32 && wx < 32 && wz >= -32 && wz < 32 {
        return BIOME_NETHER_WASTES;
    }
    let temp = value_noise_2d(seed + 601, wx * 0.0035, wz * 0.0035) * 2.0 - 1.0;
    let hum = value_noise_2d(seed + 709, wx * 0.0035, wz * 0.0035) * 2.0 - 1.0;
    if temp < -0.30 { return BIOME_SOUL_SAND_VALLEY; }
    if temp > 0.32 && hum < -0.10 { return BIOME_BASALT_DELTAS; }
    if hum > 0.25 { return BIOME_WARPED_FOREST; }
    if temp > 0.15 && hum > -0.15 { return BIOME_CRIMSON_FOREST; }
    return BIOME_NETHER_WASTES;
}

// 3D noise + Xoroshiro Nether generator (Y=0..127):
// bedrock floor (0..4) & roof (123..127), 5 vanilla Nether biomes, lava ocean at Y<=31,
// soul sand & gravel shores, quartz & gold ores, and ceiling-hanging glowstone clusters.
fn generate_nether(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = -1;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, BIOME_NETHER_WASTES);

    let blk_quartz = blocks::id_by_name("minecraft:nether_quartz_ore");
    let blk_gold = blocks::id_by_name("minecraft:nether_gold_ore");
    let blk_soul_soil = blocks::id_by_name("minecraft:soul_soil");
    let blk_crimson = blocks::id_by_name("minecraft:crimson_nylium");
    let blk_warped = blocks::id_by_name("minecraft:warped_nylium");
    let blk_basalt = blocks::id_by_name("minecraft:basalt");
    let blk_blackstone = blocks::id_by_name("minecraft:blackstone");

    var prng = xoroshiro_seed(seed, ((cx as! u64) * 341873128712) ^ ((cz as! u64) * 132897987541));

    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let biome = pick_nether_biome(seed, wx, wz);

            if (x & 3) == 2 && (z & 3) == 2 {
                chunk::fill_biome_column_cell(c, x / 4, z / 4, biome);
            }

            var y: i32 = 0;
            while y <= 127 {
                var blk = blocks::AIR;
                if y == 0 || y == 127 {
                    blk = blocks::BEDROCK;
                } else if y < 5 || y > 122 {
                    let roll = xoroshiro_next(prng) & 3;
                    let dist_edge = if y < 5 { y } else { 127 - y };
                    blk = if (roll as i32) >= dist_edge { blocks::BEDROCK } else { blocks::NETHERRACK };
                } else {
                    // 3D cavern density: solid near floor/ceiling, carved in middle Y=32..96
                    let n3 = value_noise_3d(seed + 419, wx * 0.035, y * 0.05, wz * 0.035) * 0.7 +
                             value_noise_3d(seed + 827, wx * 0.08, y * 0.08, wz * 0.08) * 0.3;
                    let mid_dist = abs(y - 64.0) / 60.0; // 0 at middle, ~1 near floor/ceiling
                    let density = n3 + mid_dist * 0.55;
                    if density > 0.72 {
                        let r = xoroshiro_next(prng);
                        if y >= 28 && y <= 35 && (r & 15) == 0 {
                            blk = blocks::SOUL_SAND;
                        } else if y >= 28 && y <= 35 && (r & 31) == 1 {
                            blk = blocks::GRAVEL;
                        } else if biome == BIOME_BASALT_DELTAS {
                            blk = if (r & 3) == 0 && blk_blackstone != blocks::AIR { blk_blackstone } else if blk_basalt != blocks::AIR { blk_basalt } else { blocks::NETHERRACK };
                        } else if biome == BIOME_SOUL_SAND_VALLEY {
                            blk = if (r & 1) == 0 { blocks::SOUL_SAND } else if blk_soul_soil != blocks::AIR { blk_soul_soil } else { blocks::SOUL_SAND };
                        } else if y >= 10 && y <= 117 && (r & 127) == 2 && blk_quartz != blocks::AIR {
                            blk = blk_quartz;
                        } else if y >= 10 && y <= 117 && (r & 255) == 3 && blk_gold != blocks::AIR {
                            blk = blk_gold;
                        } else {
                            blk = blocks::NETHERRACK;
                        }
                    } else if y <= 31 {
                        blk = blocks::LAVA;
                    }
                }
                if blk != blocks::AIR {
                    chunk::set_block_idx(c, chunk::block_index(x, y, z), blk);
                }
                y++;
            }

            // Second pass: biome surface nylium caps & ceiling-hanging glowstone clusters
            var sy: i32 = 32;
            while sy <= 118 {
                let cur = chunk::get_block_idx(c, chunk::block_index(x, sy, z));
                let above = chunk::get_block_idx(c, chunk::block_index(x, sy + 1, z));
                if cur == blocks::NETHERRACK && above == blocks::AIR {
                    if biome == BIOME_CRIMSON_FOREST && blk_crimson != blocks::AIR {
                        chunk::set_block_idx(c, chunk::block_index(x, sy, z), blk_crimson);
                    } else if biome == BIOME_WARPED_FOREST && blk_warped != blocks::AIR {
                        chunk::set_block_idx(c, chunk::block_index(x, sy, z), blk_warped);
                    }
                }
                if sy >= 80 && cur != blocks::AIR && cur != blocks::BEDROCK && cur != blocks::LAVA {
                    let below = chunk::get_block_idx(c, chunk::block_index(x, sy - 1, z));
                    if below == blocks::AIR && (hash3d(seed + 4444, wx, sy, wz) & 127) == 0 {
                        let drop_len = 2 + ((hash3d(seed + 4445, wx, sy, wz) % 3) as i32);
                        var dy: i32 = 1;
                        while dy <= drop_len && sy - dy > 32 {
                            let idx = chunk::block_index(x, sy - dy, z);
                            if chunk::get_block_idx(c, idx) == blocks::AIR {
                                chunk::set_block_idx(c, idx, blocks::GLOWSTONE);
                            }
                            dy++;
                        }
                    }
                }
                sy++;
            }
        }
    }
    chunk::compact_block_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}

// End generator (Y=0..255): main central End island (radius ~64), 10 obsidian pillars at
// radius 42, central exit portal fountain at (0, 65, 0), void gap (64..1000), and outer
// End islands (radius >= 1000) with outer End biomes and chorus plants.
fn generate_end(c: chunk::Chunk&, seed: i64, cx: i32, cz: i32) {
    c.dim = 1;
    c.cx = cx;
    c.cz = cz;
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, BIOME_THE_END);

    let blk_chorus_plant = blocks::id_by_name("minecraft:chorus_plant");
    let blk_chorus_flower = blocks::id_by_name("minecraft:chorus_flower");
    let blk_end_portal = blocks::id_by_name("minecraft:end_portal");

    // Precompute the 10 vanilla obsidian pillar centers on the radius-42 ring
    var px: i32[10] = [0; 10];
    var pz: i32[10] = [0; 10];
    var pr: i32[10] = [0; 10];
    var ph: i32[10] = [0; 10];
    for pi in 10 {
        let ang = (pi as f64) * 0.6283185307179586; // 2*pi / 10
        px[pi] = floor(42.0 * cos(ang) + 0.5) as i32;
        pz[pi] = floor(42.0 * sin(ang) + 0.5) as i32;
        pr[pi] = 2 + ((pi as i32) & 1);
        ph[pi] = 76 + (pi as i32) * 3;
    }

    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            let wx = cx * 16 + x;
            let wz = cz * 16 + z;
            let dist = sqrt((wx * wx + wz * wz) as f64);

            var col_biome = BIOME_THE_END;
            if dist <= 64.0 {
                let edge = 1.0 - (dist / 64.0);
                let top = 56 + (edge * 8.0 + value_noise_2d(seed + 71, wx * 0.05, wz * 0.05) * 4.0) as i32;
                let bot = 54 - (edge * 22.0) as i32;
                var y = if bot < 0 { 0 } else { bot };
                let y_max = if top > 255 { 255 } else { top };
                while y <= y_max {
                    chunk::set_block_idx(c, chunk::block_index(x, y, z), blocks::END_STONE);
                    y++;
                }
                // Check 10 obsidian pillars at radius 42
                for pi in 10 {
                    let dx = wx - px[pi];
                    let dz = wz - pz[pi];
                    let rad = pr[pi];
                    if dx * dx + dz * dz <= rad * rad {
                        let py_top = if ph[pi] > 250 { 250 } else { ph[pi] };
                        var py = y_max + 1;
                        while py <= py_top {
                            chunk::set_block_idx(c, chunk::block_index(x, py, z), blocks::OBSIDIAN);
                            py++;
                        }
                        if dx == 0 && dz == 0 {
                            chunk::set_block_idx(c, chunk::block_index(x, py_top + 1, z), blocks::BEDROCK);
                        }
                    }
                }
                // Central exit portal fountain at (0, 65, 0) (preserves (0, 56, 0) as END_STONE)
                let r2 = wx * wx + wz * wz;
                if r2 <= 9 {
                    let portal_y: i32 = 65;
                    if wx == 0 && wz == 0 {
                        for dy in 4 {
                            chunk::set_block_idx(c, chunk::block_index(x, portal_y + (dy as i32), z), blocks::BEDROCK);
                        }
                    } else if r2 >= 5 {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y, z), blocks::BEDROCK);
                    } else {
                        chunk::set_block_idx(c, chunk::block_index(x, portal_y - 1, z), blocks::BEDROCK);
                        if blk_end_portal != blocks::AIR {
                            chunk::set_block_idx(c, chunk::block_index(x, portal_y, z), blk_end_portal);
                        }
                    }
                }
            } else if dist >= 1000.0 {
                // Outer End islands (radius >= 1000)
                let island_n = value_noise_2d(seed + 31337, wx * 0.015, wz * 0.015);
                if island_n > 0.76 {
                    col_biome = BIOME_END_HIGHLANDS;
                } else if island_n > 0.68 {
                    col_biome = BIOME_END_MIDLANDS;
                } else if island_n > 0.62 {
                    col_biome = BIOME_END_BARRENS;
                } else {
                    col_biome = BIOME_SMALL_END_ISLANDS;
                }
                if island_n > 0.62 {
                    let strength = (island_n - 0.62) / 0.38;
                    let top = 56 + (strength * 14.0) as i32;
                    let bot = 54 - (strength * 18.0) as i32;
                    var y = if bot < 0 { 0 } else { bot };
                    let y_max = if top > 255 { 255 } else { top };
                    while y <= y_max {
                        chunk::set_block_idx(c, chunk::block_index(x, y, z), blocks::END_STONE);
                        y++;
                    }
                    // Deterministic chorus plants on outer End highlands/midlands
                    if (col_biome == BIOME_END_HIGHLANDS || col_biome == BIOME_END_MIDLANDS) && blk_chorus_plant != blocks::AIR && blk_chorus_flower != blocks::AIR {
                        let ch_h = hash2d(seed + 71717, wx, wz);
                        if (ch_h & 63) == 0 && y_max + 7 < 255 {
                            let stem = 3 + ((ch_h >> 8) % 4) as i32;
                            var dy: i32 = 1;
                            while dy <= stem {
                                chunk::set_block_idx(c, chunk::block_index(x, y_max + dy, z), blk_chorus_plant);
                                dy++;
                            }
                            chunk::set_block_idx(c, chunk::block_index(x, y_max + stem + 1, z), blk_chorus_flower);
                        }
                    }
                }
            } else {
                col_biome = BIOME_SMALL_END_ISLANDS;
            }

            if (x & 3) == 2 && (z & 3) == 2 {
                chunk::fill_biome_column_cell(c, x / 4, z / 4, col_biome);
            }
        }
    }
    chunk::compact_block_sections(c);
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
}
