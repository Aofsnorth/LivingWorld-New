// Sparse 3-tier paletted 16x16x384 chunk representation (-64..319, 24 sections) with
// uniform-section compression, split 4-bit sky/block light nibble pools, pooled 3D 4x4x4 biomes,
// per-section block counters/masks, and WORLD_SURFACE / MOTION_BLOCKING heightmaps.
//
// Public invariants:
// - Fixed vertical bounds `MIN_Y = -64`..`MAX_Y = 319` (`SECTIONS = 24`, `SECTION_VOLUME = 4096`, `BIOME_COUNT = 1536`).
// - Negative section tags encode uniform sections with 0 backing bytes; non-negative tags index tiered pools
//   (`g_block_sec4`/`g_block_sec8`/`g_block_sec16`, `g_sky_secs`/`g_blk_secs`, `g_biome_secs`) and are recycled
//   via LIFO freelists on release.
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

const BLOCK_TIER_SHIFT: i32 = 29;
const BLOCK_TIER_4:     i32 = 0; // <= 16 distinct states (BlockSec4, 2,081 B)
const BLOCK_TIER_8:     i32 = 1; // 17..256 distinct states (BlockSec8, 4,609 B)
const BLOCK_TIER_16:    i32 = 2; // > 256 distinct states (BlockSec16, 8,192 B)
const BLOCK_SLOT_MASK:  i32 = 0x1FFFFFFF;

// Exact packed struct byte sizes (Goose structs have zero inter-field padding).
const CHUNK_HEADER_BYTES: i64 = 2125;
const BLOCK_SEC4_BYTES:   i64 = 2081;
const BLOCK_SEC8_BYTES:   i64 = 4609;
const BLOCK_SEC16_BYTES:  i64 = 8192;
const LIGHT_NIBBLE_BYTES: i64 = 2048;
const BIOME_SEC_BYTES:    i64 = 64;

struct BlockSec4 {
    pal_len: u8       = 0,
    pal:     u16[16]  = [0; 16],
    data:    u64[256] = [0; 256], // 16 x 4-bit palette indices per u64
}

struct BlockSec8 {
    pal_len_m1: u8       = 0, // palette length - 1 (0..255 => 1..256 entries)
    pal:        u16[256] = [0; 256],
    data:       u8[4096] = [0; 4096],
}

struct BlockSec16 {
    data: u16[4096] = [0; 4096],
}

struct LightNibbleSec {
    data: u8[2048] = [0; 2048], // even off -> low nibble [3:0], odd off -> high nibble [7:4]
}

struct BiomeSec {
    data: u8[64] = [41; 64],
}

// Lazily grown global section pools with LIFO freelists (0 bytes when idle).
var g_block_sec4:   BlockSec4[>..]  = [];
var g_block4_free:  i32[>..<]       = [];
var g_block_sec8:   BlockSec8[>..]  = [];
var g_block8_free:  i32[>..<]       = [];
var g_block_sec16:  BlockSec16[>..] = [];
var g_block16_free: i32[>..<]       = [];

var g_sky_secs: LightNibbleSec[>..] = [];
var g_sky_free: i32[>..<]           = [];
var g_blk_secs: LightNibbleSec[>..] = [];
var g_blk_free: i32[>..<]           = [];

var g_biome_secs: BiomeSec[>..] = [];
var g_biome_free: i32[>..<]     = [];

// Chunk header (2,125 B packed inline, incl. heightmap dirty mask & skylight cache):
//   block_secs[s] <  0 : uniform section of block state (-tag - 1); -1 = all AIR (0)
//   block_secs[s] >= 0 : bits [30:29] tier (0=4b, 1=8b, 2=16b), bits [28:0] pool slot
//   sky_secs[s]   <  0 : uniform sky nibble ((-tag - 1) ^ 0x0F); -1 = all 15
//   sky_secs[s]   >= 0 : slot in g_sky_secs (LightNibbleSec, 2,048 B)
//   blk_secs[s]   <  0 : uniform block light nibble (-tag - 1); -1 = all 0
//   blk_secs[s]   >= 0 : slot in g_blk_secs (LightNibbleSec, 2,048 B)
//   biome_secs[s] <  0 : uniform biome ((-tag - 1) ^ 41); -1 = all BIOME_PLAINS (41)
//   biome_secs[s] >= 0 : slot in g_biome_secs (BiomeSec, 64 B)
struct Chunk {
    dim:               i32      = 0,
    cx:                i32      = 0,
    cz:                i32      = 0,
    dirty:             bool     = false,
    generated:         bool     = false,
    light_dirty:       bool     = false,
    block_secs:        i32[24]  = [-1; 24],
    sky_secs:          i32[24]  = [-1; 24],
    blk_secs:          i32[24]  = [-1; 24],
    biome_secs:        i32[24]  = [-1; 24],
    non_air_cnt:       u16[24]  = [0; 24],
    fluid_cnt:         u16[24]  = [0; 24],
    tickable_cnt:      u16[24]  = [0; 24],
    non_empty_mask:    u32      = 0,
    tickable_mask:     u32      = 0,
    heightmap:         i16[256] = [-64; 256], // WORLD_SURFACE
    motion_blocking:   i16[256] = [-64; 256], // MOTION_BLOCKING
    skylight_hm:       i16[256] = [-64; 256], // Cached skylight heightmap (populated lazily by callers)
    hm_dirty_cols:     u64[4]   = [0; 4],     // 256-bit per-column dirty mask for heightmap / motion_blocking
    hm_dirty_any:      bool     = false,      // true when any column in hm_dirty_cols needs recomputation
    skylight_hm_dirty: bool     = true,       // true until skylight_hm is refreshed after block edits
    hm_version:        u32      = 0,          // monotonic mutation counter for external heightmap caches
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

checkfree inline fn encode_block_tag(tier: i32, slot: i32) -> i32 {
    return (tier << BLOCK_TIER_SHIFT) | (slot & BLOCK_SLOT_MASK);
}

checkfree inline fn block_tag_tier(tag: i32) -> i32 {
    return (tag >> BLOCK_TIER_SHIFT) & 3;
}

checkfree inline fn block_tag_slot(tag: i32) -> i32 {
    return tag & BLOCK_SLOT_MASK;
}

checkfree fn encode_uniform_block(state: u16) -> i32 {
    return -(state as i32) - 1;
}

checkfree fn decode_uniform_block(tag: i32) -> u16 {
    return (-tag - 1) as u16;
}

checkfree fn encode_uniform_sky(lvl: u8) -> i32 {
    return -((((lvl & 0x0F) ^ 0x0F) as i32) + 1);
}

checkfree fn decode_uniform_sky(tag: i32) -> u8 {
    return (((-tag - 1) as u8) ^ 0x0F) & 0x0F;
}

checkfree fn encode_uniform_blk(lvl: u8) -> i32 {
    return -(((lvl & 0x0F) as i32) + 1);
}

checkfree fn decode_uniform_blk(tag: i32) -> u8 {
    return ((-tag - 1) as u8) & 0x0F;
}

checkfree fn encode_uniform_biome(biome_id: u8) -> i32 {
    return -(((biome_id ^ BIOME_PLAINS) as i32) + 1);
}

checkfree fn decode_uniform_biome(tag: i32) -> u8 {
    return (((-tag - 1) as u8) ^ BIOME_PLAINS);
}

fn is_block_tickable(state: u16) -> bool {
    if blocks::is_air_like(state) { return false; }
    if state == blocks::STONE || state == blocks::DEEPSLATE || state == blocks::BEDROCK { return false; }
    if state == blocks::NETHERRACK || state == blocks::END_STONE { return false; }
    if state == blocks::GRANITE || state == blocks::DIORITE || state == blocks::ANDESITE { return false; }
    if state == blocks::GRAVEL || state == blocks::SAND { return false; }
    return true;
}

fn set_section_counters(c: Chunk&, sec: i32, na: u16, fl: u16, tk: u16) {
    assert(sec >= 0 && sec < SECTIONS);
    c.non_air_cnt[sec] = na;
    c.fluid_cnt[sec] = fl;
    c.tickable_cnt[sec] = tk;
    let bit = (1 as u32) << (sec as u32);
    if na > 0 { c.non_empty_mask |= bit; } else { c.non_empty_mask &= ~bit; }
    if tk > 0 { c.tickable_mask |= bit; } else { c.tickable_mask &= ~bit; }
}

fn set_section_counters_uniform(c: Chunk&, sec: i32, state: u16) {
    let na: u16 = if !blocks::is_air_like(state) { 4096 } else { 0 };
    let fl: u16 = if blocks::is_fluid(state) { 4096 } else { 0 };
    let tk: u16 = if is_block_tickable(state) { 4096 } else { 0 };
    set_section_counters(c, sec, na, fl, tk);
}

fn update_section_counters_delta(c: Chunk&, sec: i32, old_st: u16, new_st: u16) {
    assert(sec >= 0 && sec < SECTIONS);
    let bit = (1 as u32) << (sec as u32);
    let old_na = !blocks::is_air_like(old_st);
    let new_na = !blocks::is_air_like(new_st);
    if old_na != new_na {
        if new_na {
            if c.non_air_cnt[sec] < 4096 { c.non_air_cnt[sec]++; }
            c.non_empty_mask |= bit;
        } else {
            if c.non_air_cnt[sec] > 0 { c.non_air_cnt[sec]--; }
            if c.non_air_cnt[sec] == 0 { c.non_empty_mask &= ~bit; }
        }
    }
    let old_fl = blocks::is_fluid(old_st);
    let new_fl = blocks::is_fluid(new_st);
    if old_fl != new_fl {
        if new_fl {
            if c.fluid_cnt[sec] < 4096 { c.fluid_cnt[sec]++; }
        } else {
            if c.fluid_cnt[sec] > 0 { c.fluid_cnt[sec]--; }
        }
    }
    let old_tk = is_block_tickable(old_st);
    let new_tk = is_block_tickable(new_st);
    if old_tk != new_tk {
        if new_tk {
            if c.tickable_cnt[sec] < 4096 { c.tickable_cnt[sec]++; }
            c.tickable_mask |= bit;
        } else {
            if c.tickable_cnt[sec] > 0 { c.tickable_cnt[sec]--; }
            if c.tickable_cnt[sec] == 0 { c.tickable_mask &= ~bit; }
        }
    }
}

fn alloc_block_sec4_raw() -> i32 {
    if g_block4_free.len > 0 {
        return g_block4_free.pop();
    }
    let slot = g_block_sec4.len as i32;
    g_block_sec4.push(BlockSec4 {});
    return slot;
}

fn alloc_block_sec4_from_uniform(cur: u16, off: i64, state: u16) -> i32 {
    var slot: i32 = 0;
    if g_block4_free.len > 0 {
        slot = g_block4_free.pop();
        assert(slot >= 0 && slot < g_block_sec4.len);
        for w in 256 { g_block_sec4[slot].data[w] = 0; }
    } else {
        slot = g_block_sec4.len as i32;
        g_block_sec4.push(BlockSec4 {});
        assert(slot >= 0 && slot < g_block_sec4.len);
    }
    g_block_sec4[slot].pal_len = 2;
    g_block_sec4[slot].pal[0] = cur;
    g_block_sec4[slot].pal[1] = state;
    let w = (off >> 4) & 255;
    let sh = ((off & 15) << 2) as u64;
    g_block_sec4[slot].data[w] = (1 as u64) << sh;
    return slot;
}

fn free_block_sec4(slot: i32) {
    if slot >= 0 && slot < g_block_sec4.len {
        g_block4_free.push(slot);
    }
}

fn alloc_block_sec8_raw() -> i32 {
    if g_block8_free.len > 0 {
        return g_block8_free.pop();
    }
    let slot = g_block_sec8.len as i32;
    g_block_sec8.push(BlockSec8 {});
    return slot;
}

fn free_block_sec8(slot: i32) {
    if slot >= 0 && slot < g_block_sec8.len {
        g_block8_free.push(slot);
    }
}

fn alloc_block_sec16_raw() -> i32 {
    if g_block16_free.len > 0 {
        return g_block16_free.pop();
    }
    let slot = g_block_sec16.len as i32;
    g_block_sec16.push(BlockSec16 {});
    return slot;
}

fn free_block_sec16(slot: i32) {
    if slot >= 0 && slot < g_block_sec16.len {
        g_block16_free.push(slot);
    }
}

fn free_block_tag(tag: i32) {
    if tag < 0 { return; }
    let tier = block_tag_tier(tag);
    let slot = block_tag_slot(tag);
    if tier == BLOCK_TIER_4 {
        free_block_sec4(slot);
    } else if tier == BLOCK_TIER_8 {
        free_block_sec8(slot);
    } else {
        free_block_sec16(slot);
    }
}

fn alloc_sky_sec(fill: u8) -> i32 {
    let f = fill & 0x0F;
    let packed: u8 = (f << 4) | f;
    if g_sky_free.len > 0 {
        let slot = g_sky_free.pop();
        assert(slot >= 0 && slot < g_sky_secs.len);
        for i in 2048 { g_sky_secs[slot].data[i] = packed; }
        return slot;
    }
    let slot = g_sky_secs.len;
    g_sky_secs.push(LightNibbleSec {});
    if packed != 0 {
        for i in 2048 { g_sky_secs[slot].data[i] = packed; }
    }
    return slot as i32;
}

fn free_sky_sec(slot: i32) {
    if slot >= 0 && slot < g_sky_secs.len {
        g_sky_free.push(slot);
    }
}

fn alloc_blk_sec(fill: u8) -> i32 {
    let f = fill & 0x0F;
    let packed: u8 = (f << 4) | f;
    if g_blk_free.len > 0 {
        let slot = g_blk_free.pop();
        assert(slot >= 0 && slot < g_blk_secs.len);
        for i in 2048 { g_blk_secs[slot].data[i] = packed; }
        return slot;
    }
    let slot = g_blk_secs.len;
    g_blk_secs.push(LightNibbleSec {});
    if packed != 0 {
        for i in 2048 { g_blk_secs[slot].data[i] = packed; }
    }
    return slot as i32;
}

fn free_blk_sec(slot: i32) {
    if slot >= 0 && slot < g_blk_secs.len {
        g_blk_free.push(slot);
    }
}

fn alloc_biome_sec(fill: u8) -> i32 {
    if g_biome_free.len > 0 {
        let slot = g_biome_free.pop();
        assert(slot >= 0 && slot < g_biome_secs.len);
        for i in 64 { g_biome_secs[slot].data[i] = fill; }
        return slot;
    }
    let slot = g_biome_secs.len;
    g_biome_secs.push(BiomeSec {});
    if fill != BIOME_PLAINS {
        for i in 64 { g_biome_secs[slot].data[i] = fill; }
    }
    return slot as i32;
}

fn free_biome_sec(slot: i32) {
    if slot >= 0 && slot < g_biome_secs.len {
        g_biome_free.push(slot);
    }
}

fn pool_active_block4_sections() -> i64 {
    return g_block_sec4.len - g_block4_free.len;
}

fn pool_active_block8_sections() -> i64 {
    return g_block_sec8.len - g_block8_free.len;
}

fn pool_active_block16_sections() -> i64 {
    return g_block_sec16.len - g_block16_free.len;
}

fn pool_active_block_sections() -> i64 {
    return pool_active_block4_sections() + pool_active_block8_sections() + pool_active_block16_sections();
}

fn pool_active_sky_sections() -> i64 {
    return g_sky_secs.len - g_sky_free.len;
}

fn pool_active_blk_sections() -> i64 {
    return g_blk_secs.len - g_blk_free.len;
}

fn pool_active_light_sections() -> i64 {
    return pool_active_sky_sections() + pool_active_blk_sections();
}

fn pool_active_biome_sections() -> i64 {
    return g_biome_secs.len - g_biome_free.len;
}

fn chunk_memory_bytes(c: Chunk&) -> i64 {
    var total = CHUNK_HEADER_BYTES;
    for s in SECTIONS {
        let btag = c.block_secs[s];
        if btag >= 0 {
            let tier = block_tag_tier(btag);
            if tier == BLOCK_TIER_4 {
                total += BLOCK_SEC4_BYTES;
            } else if tier == BLOCK_TIER_8 {
                total += BLOCK_SEC8_BYTES;
            } else {
                total += BLOCK_SEC16_BYTES;
            }
        }
        if c.sky_secs[s] >= 0 { total += LIGHT_NIBBLE_BYTES; }
        if c.blk_secs[s] >= 0 { total += LIGHT_NIBBLE_BYTES; }
        if c.biome_secs[s] >= 0 { total += BIOME_SEC_BYTES; }
    }
    return total;
}

fn clear_blocks(c: Chunk&) {
    for s in SECTIONS {
        if c.block_secs[s] >= 0 {
            free_block_tag(c.block_secs[s]);
        }
        c.block_secs[s] = -1;
        c.non_air_cnt[s] = 0;
        c.fluid_cnt[s] = 0;
        c.tickable_cnt[s] = 0;
    }
    c.non_empty_mask = 0;
    c.tickable_mask = 0;
    mark_all_heightmap_dirty(c);
}

fn release_sections(c: Chunk&) {
    for s in SECTIONS {
        if c.block_secs[s] >= 0 {
            free_block_tag(c.block_secs[s]);
            c.block_secs[s] = -1;
        }
        if c.sky_secs[s] >= 0 {
            free_sky_sec(c.sky_secs[s]);
            c.sky_secs[s] = -1;
        }
        if c.blk_secs[s] >= 0 {
            free_blk_sec(c.blk_secs[s]);
            c.blk_secs[s] = -1;
        }
        if c.biome_secs[s] >= 0 {
            free_biome_sec(c.biome_secs[s]);
            c.biome_secs[s] = -1;
        }
        c.non_air_cnt[s] = 0;
        c.fluid_cnt[s] = 0;
        c.tickable_cnt[s] = 0;
    }
    c.non_empty_mask = 0;
    c.tickable_mask = 0;
    mark_all_heightmap_dirty(c);
}

fn set_section_uniform_block(c: Chunk&, sec: i32, state: u16) {
    if sec < 0 || sec >= SECTIONS { return; }
    if c.block_secs[sec] >= 0 {
        free_block_tag(c.block_secs[sec]);
    }
    c.block_secs[sec] = encode_uniform_block(state);
    set_section_counters_uniform(c, sec, state);
    mark_all_heightmap_dirty(c);
}

fn set_section_uniform_biome(c: Chunk&, sec: i32, biome_id: u8) {
    if sec < 0 || sec >= SECTIONS { return; }
    if c.biome_secs[sec] >= 0 {
        free_biome_sec(c.biome_secs[sec]);
    }
    c.biome_secs[sec] = encode_uniform_biome(biome_id);
}

fn pack_idxs_into_sec4(slot: i32, pal: u16[256], pal_len: i32, idxs: u8[4096]) {
    assert(slot >= 0 && slot < g_block_sec4.len);
    g_block_sec4[slot].pal_len = pal_len as u8;
    for p in pal_len { g_block_sec4[slot].pal[p] = pal[p]; }
    for w in 256 {
        let base = w << 4;
        var word: u64 = 0;
        for k in 16 {
            word |= ((idxs[base + k] & 0x0F) as u64) << ((k << 2) as u64);
        }
        g_block_sec4[slot].data[w] = word;
    }
}

fn pack_idxs_into_sec8(slot: i32, pal: u16[256], pal_len: i32, idxs: u8[4096]) {
    assert(slot >= 0 && slot < g_block_sec8.len);
    g_block_sec8[slot].pal_len_m1 = (pal_len - 1) as u8;
    for p in pal_len { g_block_sec8[slot].pal[p] = pal[p]; }
    for j in 4096 { g_block_sec8[slot].data[j] = idxs[j]; }
}

fn compact_block_sections(c: Chunk&) {
    var pal:    u16[256] = [0; 256];
    var ht_idx: i16[512] = [-1; 512];
    var idxs:   u8[4096] = [0; 4096];

    for s in SECTIONS {
        let tag = c.block_secs[s];
        if tag < 0 { continue; }

        for h in 512 { ht_idx[h] = -1; }
        var pal_len:  i32  = 0;
        var direct:   bool = false;
        var last_blk: u16  = 0;
        var last_idx: u8   = 0;
        var na_cnt:   u16  = 0;
        var fl_cnt:   u16  = 0;
        var tk_cnt:   u16  = 0;

        for j in 4096 {
            let blk = get_section_block_at(c, s, j);
            if !blocks::is_air_like(blk) { na_cnt++; }
            if blocks::is_fluid(blk) { fl_cnt++; }
            if is_block_tickable(blk) { tk_cnt++; }
            if direct { continue; }
            if j > 0 && blk == last_blk {
                idxs[j] = last_idx;
                continue;
            }
            var h:     i64 = ((blk as i64) * 40503) & 511;
            var found: i32 = -1;
            while true {
                let e = ht_idx[h];
                if e < 0 { break; }
                if pal[e] == blk {
                    found = e;
                    break;
                }
                h = (h + 1) & 511;
            }
            if found >= 0 {
                last_blk = blk;
                last_idx = found as u8;
                idxs[j] = last_idx;
            } else if pal_len < 256 {
                let pi = pal_len;
                pal[pi] = blk;
                ht_idx[h] = pi as i16;
                pal_len++;
                last_blk = blk;
                last_idx = pi as u8;
                idxs[j] = last_idx;
            } else {
                direct = true;
            }
        }

        set_section_counters(c, s, na_cnt, fl_cnt, tk_cnt);
        let cur_tier = block_tag_tier(tag);
        let cur_slot = block_tag_slot(tag);

        if !direct && pal_len == 1 {
            free_block_tag(tag);
            c.block_secs[s] = encode_uniform_block(pal[0]);
        } else if !direct && pal_len <= 16 {
            if cur_tier == BLOCK_TIER_4 {
                pack_idxs_into_sec4(cur_slot, pal, pal_len, idxs);
            } else {
                let slot4 = alloc_block_sec4_raw();
                pack_idxs_into_sec4(slot4, pal, pal_len, idxs);
                free_block_tag(tag);
                c.block_secs[s] = encode_block_tag(BLOCK_TIER_4, slot4);
            }
        } else if !direct {
            if cur_tier == BLOCK_TIER_8 {
                pack_idxs_into_sec8(cur_slot, pal, pal_len, idxs);
            } else {
                let slot8 = alloc_block_sec8_raw();
                pack_idxs_into_sec8(slot8, pal, pal_len, idxs);
                free_block_tag(tag);
                c.block_secs[s] = encode_block_tag(BLOCK_TIER_8, slot8);
            }
        }
    }
}

fn compact_light_sections(c: Chunk&) {
    for s in SECTIONS {
        let stag = c.sky_secs[s];
        if stag >= 0 && stag < g_sky_secs.len {
            let first = g_sky_secs[stag].data[0];
            if (first & 0x0F) == ((first >> 4) & 0x0F) {
                var uniform = true;
                for i in 1..2048 {
                    if g_sky_secs[stag].data[i] != first {
                        uniform = false;
                        break;
                    }
                }
                if uniform {
                    free_sky_sec(stag);
                    c.sky_secs[s] = encode_uniform_sky(first & 0x0F);
                }
            }
        }
        let btag = c.blk_secs[s];
        if btag >= 0 && btag < g_blk_secs.len {
            let first = g_blk_secs[btag].data[0];
            if (first & 0x0F) == ((first >> 4) & 0x0F) {
                var uniform = true;
                for i in 1..2048 {
                    if g_blk_secs[btag].data[i] != first {
                        uniform = false;
                        break;
                    }
                }
                if uniform {
                    free_blk_sec(btag);
                    c.blk_secs[s] = encode_uniform_blk(first & 0x0F);
                }
            }
        }
    }
}

fn compact_biome_sections(c: Chunk&) {
    for s in SECTIONS {
        let tag = c.biome_secs[s];
        if tag < 0 || tag >= g_biome_secs.len { continue; }
        let first = g_biome_secs[tag].data[0];
        var uniform = true;
        for i in 1..64 {
            if g_biome_secs[tag].data[i] != first {
                uniform = false;
                break;
            }
        }
        if uniform {
            free_biome_sec(tag);
            c.biome_secs[s] = encode_uniform_biome(first);
        }
    }
}

checkfree fn is_section_uniform_block(c: Chunk&, sec: i32) -> bool, u16 {
    if sec < 0 || sec >= SECTIONS { return true, blocks::AIR; }
    let tag = c.block_secs[sec];
    if tag < 0 { return true, decode_uniform_block(tag); }
    return false, 0;
}

checkfree fn is_section_uniform_sky(c: Chunk&, sec: i32) -> bool, u8 {
    if sec < 0 || sec >= SECTIONS { return true, 15; }
    let tag = c.sky_secs[sec];
    if tag < 0 { return true, decode_uniform_sky(tag); }
    return false, 15;
}

checkfree fn is_section_uniform_blk(c: Chunk&, sec: i32) -> bool, u8 {
    if sec < 0 || sec >= SECTIONS { return true, 0; }
    let tag = c.blk_secs[sec];
    if tag < 0 { return true, decode_uniform_blk(tag); }
    return false, 0;
}

checkfree fn is_section_uniform_light(c: Chunk&, sec: i32) -> bool, u8 {
    if sec < 0 || sec >= SECTIONS { return true, 0xF0; }
    let stag = c.sky_secs[sec];
    let btag = c.blk_secs[sec];
    if stag < 0 && btag < 0 {
        return true, ((decode_uniform_sky(stag) << 4) | decode_uniform_blk(btag));
    }
    return false, 0xF0;
}

checkfree fn is_section_uniform_biome(c: Chunk&, sec: i32) -> bool, u8 {
    if sec < 0 || sec >= SECTIONS { return true, BIOME_PLAINS; }
    let tag = c.biome_secs[sec];
    if tag < 0 { return true, decode_uniform_biome(tag); }
    return false, BIOME_PLAINS;
}

checkfree fn section_non_air(c: Chunk&, sec: i32) -> u16 {
    if sec < 0 || sec >= SECTIONS { return 0; }
    return c.non_air_cnt[sec];
}

checkfree fn section_fluid_count(c: Chunk&, sec: i32) -> u16 {
    if sec < 0 || sec >= SECTIONS { return 0; }
    return c.fluid_cnt[sec];
}

checkfree fn section_tickable_count(c: Chunk&, sec: i32) -> u16 {
    if sec < 0 || sec >= SECTIONS { return 0; }
    return c.tickable_cnt[sec];
}

checkfree fn section_has_block_light(c: Chunk&, sec: i32) -> bool {
    if sec < 0 || sec >= SECTIONS { return false; }
    let tag = c.blk_secs[sec];
    if tag >= 0 { return true; }
    return decode_uniform_blk(tag) > 0;
}

checkfree fn section_block_tier(c: Chunk&, sec: i32) -> i32 {
    if sec < 0 || sec >= SECTIONS { return -1; }
    let tag = c.block_secs[sec];
    if tag < 0 { return -1; }
    return block_tag_tier(tag);
}

// Loads a flat 98,304-entry block array directly into optimal uniform/4-bit/8-bit/16-bit pooled sections.
fn load_from_flat_blocks(c: Chunk&, flat: const u16[:]) {
    clear_blocks(c);
    if flat.len < CHUNK_VOLUME { return; }

    var pal:    u16[256] = [0; 256];
    var ht_idx: i16[512] = [-1; 512];
    var idxs:   u8[4096] = [0; 4096];

    for s in SECTIONS {
        let base = (s as i64) * 4096;
        for h in 512 { ht_idx[h] = -1; }
        var pal_len:  i32  = 0;
        var direct:   bool = false;
        var last_blk: u16  = 0;
        var last_idx: u8   = 0;
        var na_cnt:   u16  = 0;
        var fl_cnt:   u16  = 0;
        var tk_cnt:   u16  = 0;

        for j in 4096 {
            let blk = flat[base + j];
            if !blocks::is_air_like(blk) { na_cnt++; }
            if blocks::is_fluid(blk) { fl_cnt++; }
            if is_block_tickable(blk) { tk_cnt++; }
            if direct { continue; }
            if j > 0 && blk == last_blk {
                idxs[j] = last_idx;
                continue;
            }
            var h:     i64 = ((blk as i64) * 40503) & 511;
            var found: i32 = -1;
            while true {
                let e = ht_idx[h];
                if e < 0 { break; }
                if pal[e] == blk {
                    found = e;
                    break;
                }
                h = (h + 1) & 511;
            }
            if found >= 0 {
                last_blk = blk;
                last_idx = found as u8;
                idxs[j] = last_idx;
            } else if pal_len < 256 {
                let pi = pal_len;
                pal[pi] = blk;
                ht_idx[h] = pi as i16;
                pal_len++;
                last_blk = blk;
                last_idx = pi as u8;
                idxs[j] = last_idx;
            } else {
                direct = true;
            }
        }

        set_section_counters(c, s, na_cnt, fl_cnt, tk_cnt);
        if !direct && pal_len == 1 {
            c.block_secs[s] = encode_uniform_block(pal[0]);
        } else if !direct && pal_len <= 16 {
            let slot4 = alloc_block_sec4_raw();
            pack_idxs_into_sec4(slot4, pal, pal_len, idxs);
            c.block_secs[s] = encode_block_tag(BLOCK_TIER_4, slot4);
        } else if !direct {
            let slot8 = alloc_block_sec8_raw();
            pack_idxs_into_sec8(slot8, pal, pal_len, idxs);
            c.block_secs[s] = encode_block_tag(BLOCK_TIER_8, slot8);
        } else {
            let slot16 = alloc_block_sec16_raw();
            assert(slot16 >= 0 && slot16 < g_block_sec16.len);
            for j in 4096 { g_block_sec16[slot16].data[j] = flat[base + j]; }
            c.block_secs[s] = encode_block_tag(BLOCK_TIER_16, slot16);
        }
    }
}

// Loads a flat 1,536-entry biome array into pooled biome sections (uniform sections take 0 bytes).
fn load_from_flat_biomes(c: Chunk&, flat: const u8[:]) {
    if flat.len < BIOME_COUNT { return; }
    for s in SECTIONS {
        let base = (s as i64) * 64;
        let first = flat[base];
        var uniform = true;
        for j in 1..64 {
            if flat[base + j] != first {
                uniform = false;
                break;
            }
        }
        if uniform {
            set_section_uniform_biome(c, s, first);
        } else {
            if c.biome_secs[s] >= 0 {
                let slot = c.biome_secs[s];
                assert(slot >= 0 && slot < g_biome_secs.len);
                for j in 64 { g_biome_secs[slot].data[j] = flat[base + j]; }
            } else {
                let slot = alloc_biome_sec(first);
                assert(slot >= 0 && slot < g_biome_secs.len);
                for j in 64 { g_biome_secs[slot].data[j] = flat[base + j]; }
                c.biome_secs[s] = slot;
            }
        }
    }
}

checkfree fn get_section_block_at(c: Chunk&, sec: i32, off: i64) -> u16 {
    assert(sec >= 0 && sec < SECTIONS);
    let o = off & 4095;
    let tag = c.block_secs[sec];
    if tag < 0 { return decode_uniform_block(tag); }
    let tier = block_tag_tier(tag);
    let slot = block_tag_slot(tag);
    if tier == BLOCK_TIER_4 {
        assert(slot >= 0 && slot < g_block_sec4.len);
        let w = (o >> 4) & 255;
        let sh = ((o & 15) << 2) as u64;
        let pi = ((g_block_sec4[slot].data[w] >> sh) & 0x0F) as i64;
        return g_block_sec4[slot].pal[pi];
    } else if tier == BLOCK_TIER_8 {
        assert(slot >= 0 && slot < g_block_sec8.len);
        let pi = g_block_sec8[slot].data[o] as i64;
        return g_block_sec8[slot].pal[pi];
    }
    assert(slot >= 0 && slot < g_block_sec16.len);
    return g_block_sec16[slot].data[o];
}

checkfree fn get_block_idx(c: Chunk&, idx: i64) -> u16 {
    let sec = (idx >> 12) as i32;
    return get_section_block_at(c, sec, idx & 4095);
}
