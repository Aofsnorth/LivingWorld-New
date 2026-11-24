// Flat 16x16x384 chunk representation (-64..319, 24 sections) with zero heap allocation.
namespace chunk;

import std;
import gameplay.blocks;

const MIN_Y:          i32 = -64;
const MAX_Y:          i32 = 319;
const HEIGHT:         i32 = 384;
const SECTIONS:       i32 = 24;
const SECTION_VOLUME: i32 = 4096;
const CHUNK_VOLUME:   i32 = 98304; // 16 * 16 * 384

struct Chunk {
    cx:          i32        = 0,
    cz:          i32        = 0,
    dirty:       bool       = false,
    generated:   bool       = false,
    blocks:      u16[98304] = [0; 98304],
    sky_light:   u8[98304]  = [15; 98304],
    block_light: u8[98304]  = [0; 98304],
    heightmap:   i16[256]   = [-64; 256],
    biomes:      u8[256]    = [41; 256],
}

fn block_index(lx: i32, y: i32, lz: i32) -> i64 {
    let ry = y - MIN_Y;
    return ((ry * 256) + (lz * 16) + lx);
}

fn in_bounds(lx: i32, y: i32, lz: i32) -> bool {
    return lx >= 0 && lx < 16 && lz >= 0 && lz < 16 && y >= MIN_Y && y <= MAX_Y;
}

fn get_block(c: Chunk&, lx: i32, y: i32, lz: i32) -> u16 {
    if !in_bounds(lx, y, lz) { return blocks::AIR; }
    return c.blocks[block_index(lx, y, lz)];
}

fn set_block(c: Chunk&, lx: i32, y: i32, lz: i32, state: u16) {
    if !in_bounds(lx, y, lz) { return; }
    let idx = block_index(lx, y, lz);
    if c.blocks[idx] == state { return; }
    c.blocks[idx] = state;
    c.dirty = true;
    // Update heightmap column
    let hidx = (lz * 16 + lx) as i64;
    if state != blocks::AIR && y > c.heightmap[hidx] {
        c.heightmap[hidx] = y as i16;
    } else if state == blocks::AIR && y == c.heightmap[hidx] {
        var ny = y - 1;
        while ny >= MIN_Y && c.blocks[block_index(lx, ny, lz)] == blocks::AIR {
            ny--;
        }
        c.heightmap[hidx] = ny as i16;
    }
}

fn recompute_heightmap(c: Chunk&) {
    for lz in 16 {
        for lx in 16 {
            var top: i32 = MIN_Y;
            var y = MAX_Y;
            while y >= MIN_Y {
                if c.blocks[block_index(lx as i32, y, lz as i32)] != blocks::AIR {
                    top = y;
                    break;
                }
                y--;
            }
            c.heightmap[lz * 16 + lx] = top as i16;
        }
    }
}

fn surface_y(c: Chunk&, lx: i32, lz: i32) -> i32 {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return 64; }
    return c.heightmap[(lz * 16 + lx) as i64];
}

fn get_biome(c: Chunk&, lx: i32, lz: i32) -> u8 {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return 41; }
    return c.biomes[(lz * 16 + lx) as i64];
}

fn non_air_count(c: Chunk&) -> i64 {
    var count: i64 = 0;
    for i in CHUNK_VOLUME {
        if c.blocks[i] != blocks::AIR { count++; }
    }
    return count;
}
