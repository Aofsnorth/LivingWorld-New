// Sparse section-pooled 16x16x384 chunk representation (-64..319, 24 sections) with
// uniform-section compression, 3D 4x4x4 biomes, and WORLD_SURFACE / MOTION_BLOCKING heightmaps.
// Uniform sections (all air, all stone, full sky light, pitch dark) take 0 backing bytes,
// cutting active Overworld chunk RAM by ~3.5-4x compared to dense flat arrays.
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

struct BlockSection {
    data: u16[4096] = [0; 4096],
}

struct LightSection {
    data: u8[4096] = [0xF0; 4096],
}

// Lazily grown global section pools with LIFO freelists (0 bytes when idle).
var g_block_secs: BlockSection[>..] = [];
var g_block_free: i32[>..<]         = [];
var g_light_secs: LightSection[>..] = [];
var g_light_free: i32[>..<]         = [];

// Chunk header (~2.8 KB inline instead of 297.5 KB):
//   block_secs[s] >= 0 : index into g_block_secs
//   block_secs[s] <  0 : uniform section of block state (-val - 1); -1 = all AIR (0)
//   light_secs[s] >= 0 : index into g_light_secs
//   light_secs[s] <  0 : uniform light byte ((-val - 1) ^ 0xF0); -1 = all 0xF0 (sky=15, block=0)
struct Chunk {
    dim:             i32      = 0,
    cx:              i32      = 0,
    cz:              i32      = 0,
    dirty:           bool     = false,
    generated:       bool     = false,
    light_dirty:     bool     = false,
    block_secs:      i32[24]  = [-1; 24],
    light_secs:      i32[24]  = [-1; 24],
    heightmap:       i16[256] = [-64; 256], // WORLD_SURFACE
    motion_blocking: i16[256] = [-64; 256], // MOTION_BLOCKING
    biomes:          u8[1536] = [41; 1536], // 24 sections * 4x4x4 (sec*64 + by*16 + bz*4 + bx)
}

checkfree fn encode_uniform_block(state: u16) -> i32 {
    return -(state as i32) - 1;
}

checkfree fn decode_uniform_block(tag: i32) -> u16 {
    return (-tag - 1) as u16;
}

checkfree fn encode_uniform_light(v: u8) -> i32 {
    return -(((v ^ 0xF0) as i32) + 1);
}

checkfree fn decode_uniform_light(tag: i32) -> u8 {
    return (((-tag - 1) as u8) ^ 0xF0);
}

fn alloc_block_sec_raw() -> i32 {
    if g_block_free.len > 0 {
        return g_block_free.pop();
    }
    let slot = g_block_secs.len as i32;
    g_block_secs.push(BlockSection {});
    return slot;
}

fn alloc_block_sec(fill: u16) -> i32 {
    if g_block_free.len > 0 {
        let slot = g_block_free.pop();
        assert(slot >= 0 && slot < g_block_secs.len);
        for i in 4096 {
            g_block_secs[slot].data[i] = fill;
        }
        return slot;
    }
    let slot = g_block_secs.len;
    g_block_secs.push(BlockSection {});
    if fill != 0 {
        for i in 4096 {
            g_block_secs[slot].data[i] = fill;
        }
    }
    return slot as i32;
}

fn free_block_sec(slot: i32) {
    if slot >= 0 && slot < g_block_secs.len {
        g_block_free.push(slot);
    }
}

fn alloc_light_sec(fill: u8) -> i32 {
    if g_light_free.len > 0 {
        let slot = g_light_free.pop();
        assert(slot >= 0 && slot < g_light_secs.len);
        for i in 4096 {
            g_light_secs[slot].data[i] = fill;
        }
        return slot;
    }
    let slot = g_light_secs.len;
    g_light_secs.push(LightSection {});
    if fill != 0xF0 {
        for i in 4096 {
            g_light_secs[slot].data[i] = fill;
        }
    }
    return slot as i32;
}

fn free_light_sec(slot: i32) {
    if slot >= 0 && slot < g_light_secs.len {
        g_light_free.push(slot);
    }
}

fn pool_active_block_sections() -> i64 {
    return g_block_secs.len - g_block_free.len;
}

fn pool_active_light_sections() -> i64 {
    return g_light_secs.len - g_light_free.len;
}

fn clear_blocks(c: Chunk&) {
    for s in SECTIONS {
        if c.block_secs[s] >= 0 {
            free_block_sec(c.block_secs[s]);
        }
        c.block_secs[s] = -1;
    }
}

fn release_sections(c: Chunk&) {
    for s in SECTIONS {
        if c.block_secs[s] >= 0 {
            free_block_sec(c.block_secs[s]);
            c.block_secs[s] = -1;
        }
        if c.light_secs[s] >= 0 {
            free_light_sec(c.light_secs[s]);
            c.light_secs[s] = -1;
        }
    }
}

fn compact_block_sections(c: Chunk&) {
    for s in SECTIONS {
        let slot = c.block_secs[s];
        if slot < 0 || slot >= g_block_secs.len { continue; }
        let first = g_block_secs[slot].data[0];
        var uniform = true;
        for i in 1..4096 {
            if g_block_secs[slot].data[i] != first {
                uniform = false;
                break;
            }
        }
        if uniform {
            free_block_sec(slot);
            c.block_secs[s] = encode_uniform_block(first);
        }
    }
}

fn compact_light_sections(c: Chunk&) {
    for s in SECTIONS {
        let slot = c.light_secs[s];
        if slot < 0 || slot >= g_light_secs.len { continue; }
        let first = g_light_secs[slot].data[0];
        var uniform = true;
        for i in 1..4096 {
            if g_light_secs[slot].data[i] != first {
                uniform = false;
                break;
            }
        }
        if uniform {
            free_light_sec(slot);
            c.light_secs[s] = encode_uniform_light(first);
        }
    }
}

checkfree fn is_section_uniform_block(c: Chunk&, sec: i32) -> bool, u16 {
    if sec < 0 || sec >= SECTIONS { return true, blocks::AIR; }
    let tag = c.block_secs[sec];
    if tag < 0 { return true, decode_uniform_block(tag); }
    return false, 0;
}

checkfree fn is_section_uniform_light(c: Chunk&, sec: i32) -> bool, u8 {
    if sec < 0 || sec >= SECTIONS { return true, 0xF0; }
    let tag = c.light_secs[sec];
    if tag < 0 { return true, decode_uniform_light(tag); }
    return false, 0xF0;
}

// Loads a flat 98,304-entry block array into sparse pooled sections (uniform sections take 0 bytes).
fn load_from_flat_blocks(c: Chunk&, flat: const u16[:]) {
    clear_blocks(c);
    if flat.len < CHUNK_VOLUME { return; }
    for s in SECTIONS {
        let base = (s as i64) * 4096;
        let first = flat[base];
        var uniform = true;
        for j in 1..4096 {
            if flat[base + j] != first {
                uniform = false;
                break;
            }
        }
        if uniform {
            c.block_secs[s] = encode_uniform_block(first);
        } else {
            let slot = alloc_block_sec_raw();
            assert(slot >= 0 && slot < g_block_secs.len);
            for j in 4096 {
                g_block_secs[slot].data[j] = flat[base + j];
            }
            c.block_secs[s] = slot;
        }
    }
}

checkfree fn get_block_sec_at(slot: i32, off: i64) -> u16 {
    assert(slot >= 0 && slot < g_block_secs.len && off >= 0 && off < 4096);
    return g_block_secs[slot].data[off];
}

checkfree fn get_light_sec_at(slot: i32, off: i64) -> u8 {
    assert(slot >= 0 && slot < g_light_secs.len && off >= 0 && off < 4096);
    return g_light_secs[slot].data[off];
}

checkfree fn get_block_idx(c: Chunk&, idx: i64) -> u16 {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let tag = c.block_secs[sec];
    if tag < 0 { return decode_uniform_block(tag); }
    assert(tag < g_block_secs.len);
    return g_block_secs[tag].data[idx & 4095];
}

fn set_block_idx(c: Chunk&, idx: i64, state: u16) {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    var tag = c.block_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_block(tag);
        if cur == state { return; }
        tag = alloc_block_sec(cur);
        c.block_secs[sec] = tag;
    }
    assert(tag >= 0 && tag < g_block_secs.len);
    g_block_secs[tag].data[idx & 4095] = state;
}

fn try_set_block_idx(c: Chunk&, idx: i64, state: u16) -> bool {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    var tag = c.block_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_block(tag);
        if cur == state { return false; }
        tag = alloc_block_sec(cur);
        c.block_secs[sec] = tag;
        assert(tag >= 0 && tag < g_block_secs.len);
        g_block_secs[tag].data[idx & 4095] = state;
        return true;
    }
    assert(tag < g_block_secs.len);
    let off = idx & 4095;
    if g_block_secs[tag].data[off] == state { return false; }
    g_block_secs[tag].data[off] = state;
    return true;
}

checkfree fn get_light_idx(c: Chunk&, idx: i64) -> u8 {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let tag = c.light_secs[sec];
    if tag < 0 { return decode_uniform_light(tag); }
    assert(tag < g_light_secs.len);
    return g_light_secs[tag].data[idx & 4095];
}

fn set_light_idx(c: Chunk&, idx: i64, v: u8) {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    var tag = c.light_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_light(tag);
        if cur == v { return; }
        tag = alloc_light_sec(cur);
        c.light_secs[sec] = tag;
    }
    assert(tag >= 0 && tag < g_light_secs.len);
    g_light_secs[tag].data[idx & 4095] = v;
}

checkfree fn get_sky_light_idx(c: Chunk&, idx: i64) -> u8 {
    return (get_light_idx(c, idx) >> 4) & 0x0F;
}

fn set_sky_light_idx(c: Chunk&, idx: i64, lvl: u8) {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let hi = (lvl & 0x0F) << 4;
    var tag = c.light_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_light(tag);
        let nxt = (cur & 0x0F) | hi;
        if nxt == cur { return; }
        tag = alloc_light_sec(cur);
        c.light_secs[sec] = tag;
        assert(tag >= 0 && tag < g_light_secs.len);
        g_light_secs[tag].data[idx & 4095] = nxt;
        return;
    }
    assert(tag < g_light_secs.len);
    let off = idx & 4095;
    let cur = g_light_secs[tag].data[off];
    g_light_secs[tag].data[off] = (cur & 0x0F) | hi;
}

fn try_raise_sky_light_idx(c: Chunk&, idx: i64, lvl: u8) -> bool {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    var tag = c.light_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_light(tag);
        if ((cur >> 4) & 0x0F) >= lvl { return false; }
        tag = alloc_light_sec(cur);
        c.light_secs[sec] = tag;
        assert(tag >= 0 && tag < g_light_secs.len);
        g_light_secs[tag].data[idx & 4095] = (cur & 0x0F) | ((lvl & 0x0F) << 4);
        return true;
    }
    assert(tag < g_light_secs.len);
    let off = idx & 4095;
    let cur = g_light_secs[tag].data[off];
    if ((cur >> 4) & 0x0F) >= lvl { return false; }
    g_light_secs[tag].data[off] = (cur & 0x0F) | ((lvl & 0x0F) << 4);
    return true;
}

checkfree fn get_block_light_idx(c: Chunk&, idx: i64) -> u8 {
    return get_light_idx(c, idx) & 0x0F;
}

fn set_block_light_idx(c: Chunk&, idx: i64, lvl: u8) {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let lo = lvl & 0x0F;
    var tag = c.light_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_light(tag);
        let nxt = (cur & 0xF0) | lo;
        if nxt == cur { return; }
        tag = alloc_light_sec(cur);
        c.light_secs[sec] = tag;
        assert(tag >= 0 && tag < g_light_secs.len);
        g_light_secs[tag].data[idx & 4095] = nxt;
        return;
    }
    assert(tag < g_light_secs.len);
    let off = idx & 4095;
    let cur = g_light_secs[tag].data[off];
    g_light_secs[tag].data[off] = (cur & 0xF0) | lo;
}

fn try_raise_block_light_idx(c: Chunk&, idx: i64, lvl: u8) -> bool {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    var tag = c.light_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_light(tag);
        if (cur & 0x0F) >= lvl { return false; }
        tag = alloc_light_sec(cur);
        c.light_secs[sec] = tag;
        assert(tag >= 0 && tag < g_light_secs.len);
        g_light_secs[tag].data[idx & 4095] = (cur & 0xF0) | (lvl & 0x0F);
        return true;
    }
    assert(tag < g_light_secs.len);
    let off = idx & 4095;
    let cur = g_light_secs[tag].data[off];
    if (cur & 0x0F) >= lvl { return false; }
    g_light_secs[tag].data[off] = (cur & 0xF0) | (lvl & 0x0F);
    return true;
}

checkfree fn set_section_sky_light(c: Chunk&, sec: i32, lvl: u8) {
    assert(sec >= 0 && sec < SECTIONS);
    let hi = (lvl & 0x0F) << 4;
    let tag = c.light_secs[sec];
    if tag < 0 {
        let v = (decode_uniform_light(tag) & 0x0F) | hi;
        c.light_secs[sec] = encode_uniform_light(v);
    } else {
        assert(tag < g_light_secs.len);
        for j in 4096 {
            g_light_secs[tag].data[j] = (g_light_secs[tag].data[j] & 0x0F) | hi;
        }
    }
}

checkfree fn clear_sky_light(c: Chunk&) {
    for s in SECTIONS {
        set_section_sky_light(c, s, 0);
    }
}

checkfree fn clear_block_light(c: Chunk&) {
    for s in SECTIONS {
        let tag = c.light_secs[s];
        if tag < 0 {
            let v = decode_uniform_light(tag) & 0xF0;
            c.light_secs[s] = encode_uniform_light(v);
        } else {
            assert(tag < g_light_secs.len);
            for j in 4096 {
                g_light_secs[tag].data[j] = g_light_secs[tag].data[j] & 0xF0;
            }
        }
    }
}

checkfree fn block_index(lx: i32, y: i32, lz: i32) -> i64 {
    return ((y - MIN_Y) << 8) + (lz << 4) + lx;
}

checkfree inline fn biome_index_cell(sec: i32, by: i32, bz: i32, bx: i32) -> i64 {
    return (sec as i64) * 64 + (by as i64) * 16 + (bz as i64) * 4 + bx;
}

checkfree inline fn biome_index(lx: i32, y: i32, lz: i32) -> i64 {
    var clx = lx;
    if clx < 0 { clx = 0; } else if clx > 15 { clx = 15; }
    var clz = lz;
    if clz < 0 { clz = 0; } else if clz > 15 { clz = 15; }
    var ry = y - MIN_Y;
    if ry < 0 { ry = 0; } else if ry >= HEIGHT { ry = HEIGHT - 1; }
    return ((ry / 4) as i64) * 16 + ((clz / 4) as i64) * 4 + (clx / 4);
}

checkfree fn in_bounds(lx: i32, y: i32, lz: i32) -> bool {
    return lx >= 0 && lx < 16 && lz >= 0 && lz < 16 && y >= MIN_Y && y <= MAX_Y;
}

checkfree fn get_block(c: Chunk&, lx: i32, y: i32, lz: i32) -> u16 {
    if !in_bounds(lx, y, lz) { return blocks::AIR; }
    return get_block_idx(c, block_index(lx, y, lz));
}

fn is_motion_blocking(state: u16) -> bool {
    return blocks::is_solid(state) || blocks::is_fluid(state);
}

fn set_block(c: Chunk&, lx: i32, y: i32, lz: i32, state: u16) {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 || y < MIN_Y || y > MAX_Y { return; }
    let idx = block_index(lx, y, lz);
    if !try_set_block_idx(c, idx, state) { return; }
    c.dirty = true;
    c.light_dirty = true;

    let hidx = (lz * 16 + lx) as i64;
    // Update WORLD_SURFACE heightmap
    let non_air = !blocks::is_air_like(state);
    if non_air && y > c.heightmap[hidx] {
        c.heightmap[hidx] = y as i16;
    } else if !non_air && y == c.heightmap[hidx] {
        var ny = y - 1;
        var scan_idx = idx - 256;
        while ny >= MIN_Y && blocks::is_air_like(get_block_idx(c, scan_idx)) {
            ny--;
            scan_idx -= 256;
        }
        c.heightmap[hidx] = ny as i16;
    }
    // Update MOTION_BLOCKING heightmap
    let mb = is_motion_blocking(state);
    if mb && y > c.motion_blocking[hidx] {
        c.motion_blocking[hidx] = y as i16;
    } else if !mb && y == c.motion_blocking[hidx] {
        var ny = y - 1;
        var scan_idx = idx - 256;
        while ny >= MIN_Y && !is_motion_blocking(get_block_idx(c, scan_idx)) {
            ny--;
            scan_idx -= 256;
        }
        c.motion_blocking[hidx] = ny as i16;
    }
}

fn recompute_heightmap(c: Chunk&) {
    // Find highest non-air section to skip empty sky sections immediately
    var highest_sec: i32 = -1;
    var s:           i32 = SECTIONS - 1;
    while s >= 0 {
        let uni, ublk = is_section_uniform_block(c, s);
        if !uni || !blocks::is_air_like(ublk) {
            highest_sec = s;
            break;
        }
        s--;
    }
    let start_y = if highest_sec >= 0 { MIN_Y + highest_sec * 16 + 15 } else { MIN_Y - 1 };

    for lz in 16 {
        for lx in 16 {
            var top_ws: i32 = MIN_Y;
            var top_mb: i32 = MIN_Y;
            var found_ws = false;
            var found_mb = false;
            var y = start_y;
            var idx = block_index(lx as i32, start_y, lz as i32);
            while y >= MIN_Y {
                let st = get_block_idx(c, idx);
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
                idx -= 256;
            }
            let hidx = lz * 16 + lx;
            c.heightmap[hidx] = top_ws as i16;
            c.motion_blocking[hidx] = top_mb as i16;
        }
    }
}

checkfree fn surface_y(c: Chunk&, lx: i32, lz: i32) -> i32 {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return 64; }
    return c.heightmap[(lz * 16 + lx) as i64];
}

checkfree fn motion_blocking_y(c: Chunk&, lx: i32, lz: i32) -> i32 {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return 64; }
    return c.motion_blocking[(lz * 16 + lx) as i64];
}

checkfree fn get_biome_3d(c: Chunk&, lx: i32, y: i32, lz: i32) -> u8 {
    return c.biomes[biome_index(lx, y, lz)];
}

checkfree fn set_biome_3d(c: Chunk&, lx: i32, y: i32, lz: i32, biome_id: u8) {
    c.biomes[biome_index(lx, y, lz)] = biome_id;
}

// Compatibility 2D biome accessor: samples the 3D biome at surface height (or Y=64).
checkfree fn get_biome(c: Chunk&, lx: i32, lz: i32) -> u8 {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return BIOME_PLAINS; }
    let sy = c.heightmap[(lz * 16 + lx) as i64] as i32;
    let y = if sy > MIN_Y { sy } else { 64 };
    return get_biome_3d(c, lx, y, lz);
}

checkfree fn get_biome_2d(c: Chunk&, lx: i32, lz: i32) -> u8 {
    return get_biome(c, lx, lz);
}

checkfree fn fill_biomes(c: Chunk&, biome_id: u8) {
    for i in BIOME_COUNT {
        c.biomes[i] = biome_id;
    }
}

checkfree fn fill_biome_column_cell(c: Chunk&, bx: i32, bz: i32, biome_id: u8) {
    if bx < 0 || bx >= 4 || bz < 0 || bz >= 4 { return; }
    for sec in SECTIONS {
        for by in 4 {
            c.biomes[biome_index_cell(sec, by as i32, bz, bx)] = biome_id;
        }
    }
}

fn non_air_count(c: Chunk&) -> i64 {
    var count: i64 = 0;
    for s in SECTIONS {
        let uni, ublk = is_section_uniform_block(c, s);
        if uni {
            if !blocks::is_air_like(ublk) { count += 4096; }
        } else {
            let slot = c.block_secs[s];
            for j in 4096 {
                if !blocks::is_air_like(g_block_secs[slot].data[j]) { count++; }
            }
        }
    }
    return count;
}
