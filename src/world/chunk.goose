// Flat 16x16x384 chunk representation (-64..319, 24 sections) with 3D 4x4x4 biomes
// and WORLD_SURFACE / MOTION_BLOCKING heightmaps. Zero heap allocation.
namespace chunk;

import std;
import gameplay.blocks;

const MIN_Y:          i32 = -64;
const MAX_Y:          i32 = 319;
const HEIGHT:         i32 = 384;
const SECTIONS:       i32 = 24;
const SECTION_VOLUME: i32 = 4096;
const CHUNK_VOLUME:   i32 = 98304; // 16 * 16 * 384
const BIOME_COUNT:    i32 = 1536;  // 24 sections * 4 * 4 * 4
const BIOME_PLAINS:   u8  = 41;

struct Chunk {
    dim:             i32        = 0,
    cx:              i32        = 0,
    cz:              i32        = 0,
    dirty:           bool       = false,
    generated:       bool       = false,
    light_dirty:     bool       = false,
    blocks:          u16[98304] = [0; 98304],
    light:           u8[98304]  = [0xF0; 98304], // packed nibbles: high 4 bits = sky (0..15), low 4 bits = block (0..15)
    heightmap:       i16[256]   = [-64; 256],    // WORLD_SURFACE
    motion_blocking: i16[256]   = [-64; 256],    // MOTION_BLOCKING
    biomes:          u8[1536]   = [41; 1536],    // 24 sections * 4x4x4 (sec*64 + by*16 + bz*4 + bx)
}

fn get_sky_light_idx(c: Chunk&, idx: i64) -> u8 {
    return (c.light[idx] >> 4) & 0x0F;
}

fn set_sky_light_idx(c: Chunk&, idx: i64, lvl: u8) {
    c.light[idx] = (c.light[idx] & 0x0F) | ((lvl & 0x0F) << 4);
}

fn get_block_light_idx(c: Chunk&, idx: i64) -> u8 {
    return c.light[idx] & 0x0F;
}

fn set_block_light_idx(c: Chunk&, idx: i64, lvl: u8) {
    c.light[idx] = (c.light[idx] & 0xF0) | (lvl & 0x0F);
}

fn block_index(lx: i32, y: i32, lz: i32) -> i64 {
    let ry = y - MIN_Y;
    return ((ry * 256) + (lz * 16) + lx);
}

fn biome_index_cell(sec: i32, by: i32, bz: i32, bx: i32) -> i64 {
    return sec * 64 + by * 16 + bz * 4 + bx;
}

fn biome_index(lx: i32, y: i32, lz: i32) -> i64 {
    var clx = lx;
    if clx < 0 { clx = 0; } else if clx > 15 { clx = 15; }
    var clz = lz;
    if clz < 0 { clz = 0; } else if clz > 15 { clz = 15; }
    var ry = y - MIN_Y;
    if ry < 0 { ry = 0; } else if ry >= HEIGHT { ry = HEIGHT - 1; }
    let sec = ry / 16;
    let by = (ry % 16) / 4;
    let bz = clz / 4;
    let bx = clx / 4;
    return biome_index_cell(sec, by, bz, bx);
}

fn in_bounds(lx: i32, y: i32, lz: i32) -> bool {
    return lx >= 0 && lx < 16 && lz >= 0 && lz < 16 && y >= MIN_Y && y <= MAX_Y;
}

fn get_block(c: Chunk&, lx: i32, y: i32, lz: i32) -> u16 {
    if !in_bounds(lx, y, lz) { return blocks::AIR; }
    return c.blocks[block_index(lx, y, lz)];
}

fn is_motion_blocking(state: u16) -> bool {
    return blocks::is_solid(state) || blocks::is_fluid(state);
}

fn set_block(c: Chunk&, lx: i32, y: i32, lz: i32, state: u16) {
    if !in_bounds(lx, y, lz) { return; }
    let idx = block_index(lx, y, lz);
    if c.blocks[idx] == state { return; }
    c.blocks[idx] = state;
    c.dirty = true;
    c.light_dirty = true;

    let hidx = (lz * 16 + lx) as i64;
    // Update WORLD_SURFACE heightmap
    let non_air = !blocks::is_air_like(state);
    if non_air && y > c.heightmap[hidx] {
        c.heightmap[hidx] = y as i16;
    } else if !non_air && y == c.heightmap[hidx] {
        var ny = y - 1;
        while ny >= MIN_Y && blocks::is_air_like(c.blocks[block_index(lx, ny, lz)]) {
            ny--;
        }
        c.heightmap[hidx] = ny as i16;
    }
    // Update MOTION_BLOCKING heightmap
    let mb = is_motion_blocking(state);
    if mb && y > c.motion_blocking[hidx] {
        c.motion_blocking[hidx] = y as i16;
    } else if !mb && y == c.motion_blocking[hidx] {
        var ny = y - 1;
        while ny >= MIN_Y && !is_motion_blocking(c.blocks[block_index(lx, ny, lz)]) {
            ny--;
        }
        c.motion_blocking[hidx] = ny as i16;
    }
}

fn recompute_heightmap(c: Chunk&) {
    for lz in 16 {
        for lx in 16 {
            var top_ws: i32 = MIN_Y;
            var top_mb: i32 = MIN_Y;
            var found_ws = false;
            var found_mb = false;
            var y = MAX_Y;
            while y >= MIN_Y {
                let st = c.blocks[block_index(lx as i32, y, lz as i32)];
                if !found_ws && !blocks::is_air_like(st) {
                    top_ws = y;
                    found_ws = true;
                }
                if !found_mb && is_motion_blocking(st) {
                    top_mb = y;
                    found_mb = true;
                }
                if found_ws && found_mb { break; }
                y--;
            }
            let hidx = lz * 16 + lx;
            c.heightmap[hidx] = top_ws as i16;
            c.motion_blocking[hidx] = top_mb as i16;
        }
    }
}

fn surface_y(c: Chunk&, lx: i32, lz: i32) -> i32 {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return 64; }
    return c.heightmap[(lz * 16 + lx) as i64];
}

fn motion_blocking_y(c: Chunk&, lx: i32, lz: i32) -> i32 {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return 64; }
    return c.motion_blocking[(lz * 16 + lx) as i64];
}

fn get_biome_3d(c: Chunk&, lx: i32, y: i32, lz: i32) -> u8 {
    return c.biomes[biome_index(lx, y, lz)];
}

fn set_biome_3d(c: Chunk&, lx: i32, y: i32, lz: i32, biome_id: u8) {
    c.biomes[biome_index(lx, y, lz)] = biome_id;
}

// Compatibility 2D biome accessor: samples the 3D biome at surface height (or Y=64).
fn get_biome(c: Chunk&, lx: i32, lz: i32) -> u8 {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return BIOME_PLAINS; }
    let sy = c.heightmap[(lz * 16 + lx) as i64] as i32;
    let y = if sy > MIN_Y { sy } else { 64 };
    return get_biome_3d(c, lx, y, lz);
}

fn get_biome_2d(c: Chunk&, lx: i32, lz: i32) -> u8 {
    return get_biome(c, lx, lz);
}

fn fill_biomes(c: Chunk&, biome_id: u8) {
    for i in BIOME_COUNT {
        c.biomes[i] = biome_id;
    }
}

fn fill_biome_column_cell(c: Chunk&, bx: i32, bz: i32, biome_id: u8) {
    if bx < 0 || bx >= 4 || bz < 0 || bz >= 4 { return; }
    for sec in SECTIONS {
        for by in 4 {
            c.biomes[biome_index_cell(sec, by as i32, bz, bx)] = biome_id;
        }
    }
}

fn non_air_count(c: Chunk&) -> i64 {
    var count: i64 = 0;
    for i in CHUNK_VOLUME {
        if !blocks::is_air_like(c.blocks[i]) { count++; }
    }
    return count;
}
