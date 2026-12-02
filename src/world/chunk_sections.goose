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
const HM_WORD_ALL:    u64 = 0xFFFFFFFFFFFFFFFF;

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
    dim:               i32      = 0,
    cx:                i32      = 0,
    cz:                i32      = 0,
    dirty:             bool     = false,
    generated:         bool     = false,
    light_dirty:       bool     = false,
    block_secs:        i32[24]  = [-1; 24],
    light_secs:        i32[24]  = [-1; 24],
    heightmap:         i16[256] = [-64; 256], // WORLD_SURFACE
    motion_blocking:   i16[256] = [-64; 256], // MOTION_BLOCKING
    skylight_hm:       i16[256] = [-64; 256], // Cached skylight heightmap (populated lazily by callers)
    hm_dirty_cols:     u64[4]   = [0; 4],     // 256-bit per-column dirty mask for heightmap / motion_blocking
    hm_dirty_any:      bool     = false,      // true when any column in hm_dirty_cols needs recomputation
    skylight_hm_dirty: bool     = true,       // true until skylight_hm is refreshed after block edits
    hm_version:        u32      = 0,          // monotonic mutation counter for external heightmap caches
    biomes:            u8[1536] = [41; 1536], // 24 sections * 4x4x4 (sec*64 + by*16 + bz*4 + bx)
}

checkfree fn mark_all_heightmap_dirty(c: Chunk&) {
    c.hm_dirty_cols[0] = HM_WORD_ALL;
    c.hm_dirty_cols[1] = HM_WORD_ALL;
    c.hm_dirty_cols[2] = HM_WORD_ALL;
    c.hm_dirty_cols[3] = HM_WORD_ALL;
    c.hm_dirty_any = true;
    c.skylight_hm_dirty = true;
    c.hm_version += 1;
}

checkfree fn mark_heightmap_col_dirty(c: Chunk&, hidx: i64) {
    if hidx < 0 || hidx >= 256 { return; }
    let word = hidx >> 6;
    if word < 0 || word >= 4 { return; }
    let bit = (hidx & 63) as u64;
    c.hm_dirty_cols[word] = c.hm_dirty_cols[word] | ((1 as u64) << bit);
    c.hm_dirty_any = true;
    c.skylight_hm_dirty = true;
    c.hm_version += 1;
}

checkfree fn clear_heightmap_col_dirty(c: Chunk&, hidx: i64) {
    if hidx < 0 || hidx >= 256 { return; }
    let word = hidx >> 6;
    if word < 0 || word >= 4 { return; }
    let bit = (hidx & 63) as u64;
    c.hm_dirty_cols[word] = c.hm_dirty_cols[word] & (HM_WORD_ALL ^ ((1 as u64) << bit));
    if c.hm_dirty_cols[0] == 0 && c.hm_dirty_cols[1] == 0 && c.hm_dirty_cols[2] == 0 && c.hm_dirty_cols[3] == 0 {
        c.hm_dirty_any = false;
    }
}

checkfree fn is_heightmap_col_dirty_idx(c: Chunk&, hidx: i64) -> bool {
    if hidx < 0 || hidx >= 256 { return false; }
    let word = hidx >> 6;
    if word < 0 || word >= 4 { return false; }
    let bit = (hidx & 63) as u64;
    return (c.hm_dirty_cols[word] & ((1 as u64) << bit)) != 0;
}

checkfree fn is_heightmap_dirty(c: Chunk&) -> bool {
    return c.hm_dirty_any;
}

checkfree fn is_heightmap_col_dirty(c: Chunk&, lx: i32, lz: i32) -> bool {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return false; }
    return is_heightmap_col_dirty_idx(c, lz * 16 + lx);
}

checkfree fn is_skylight_hm_dirty(c: Chunk&) -> bool {
    return c.skylight_hm_dirty;
}

checkfree fn mark_skylight_hm_clean(c: Chunk&) {
    c.skylight_hm_dirty = false;
}

checkfree fn heightmap_version(c: Chunk&) -> u32 {
    return c.hm_version;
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
    mark_all_heightmap_dirty(c);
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
    mark_all_heightmap_dirty(c);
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
