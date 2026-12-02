// Chunk block/light/biome accessors and heightmap recomputation.
//
// Public invariants:
// - Flat block/light index `idx` must lie within `[0..CHUNK_VOLUME - 1]` (`0 <= (idx >> 12) < SECTIONS`).
// - Uniform sections remain 0-byte tagged until a write differs from the uniform value, at which point a
//   tier-4 paletted block slot, 4-bit nibble light slot, or 64-byte biome slot is materialized.
// - Block sections auto-promote 4-bit -> 8-bit -> 16-bit on palette overflow and maintain O(1) section counters.
namespace chunk;

import std;
import gameplay.blocks;
import world.chunk_sections;

fn promote_sec4_to_sec8(c: Chunk&, sec: i32, slot4: i32, off: i64, state: u16) {
    assert(slot4 >= 0 && slot4 < g_block_sec4.len);
    let slot8 = alloc_block_sec8_raw();
    assert(slot8 >= 0 && slot8 < g_block_sec8.len);
    for p in 16 {
        g_block_sec8[slot8].pal[p] = g_block_sec4[slot4].pal[p];
    }
    g_block_sec8[slot8].pal[16] = state;
    g_block_sec8[slot8].pal_len_m1 = 16; // 17 entries
    for w in 256 {
        let word = g_block_sec4[slot4].data[w];
        let base = w << 4;
        for k in 16 {
            g_block_sec8[slot8].data[base + k] = ((word >> ((k << 2) as u64)) & 0x0F) as u8;
        }
    }
    g_block_sec8[slot8].data[off & 4095] = 16;
    free_block_sec4(slot4);
    c.block_secs[sec] = encode_block_tag(BLOCK_TIER_8, slot8);
}

fn promote_sec8_to_sec16(c: Chunk&, sec: i32, slot8: i32, off: i64, state: u16) {
    assert(slot8 >= 0 && slot8 < g_block_sec8.len);
    let slot16 = alloc_block_sec16_raw();
    assert(slot16 >= 0 && slot16 < g_block_sec16.len);
    for j in 4096 {
        let pi = g_block_sec8[slot8].data[j] as i64;
        g_block_sec16[slot16].data[j] = g_block_sec8[slot8].pal[pi];
    }
    g_block_sec16[slot16].data[off & 4095] = state;
    free_block_sec8(slot8);
    c.block_secs[sec] = encode_block_tag(BLOCK_TIER_16, slot16);
}

fn try_set_block_idx(c: Chunk&, idx: i64, state: u16) -> bool {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let off = idx & 4095;
    let tag = c.block_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_block(tag);
        if cur == state { return false; }
        let slot4 = alloc_block_sec4_from_uniform(cur, off, state);
        c.block_secs[sec] = encode_block_tag(BLOCK_TIER_4, slot4);
        update_section_counters_delta(c, sec, cur, state);
        return true;
    }

    let tier = block_tag_tier(tag);
    let slot = block_tag_slot(tag);
    if tier == BLOCK_TIER_4 {
        assert(slot >= 0 && slot < g_block_sec4.len);
        let w = (off >> 4) & 255;
        let sh = ((off & 15) << 2) as u64;
        let old_pi = ((g_block_sec4[slot].data[w] >> sh) & 0x0F) as i64;
        let old_st = g_block_sec4[slot].pal[old_pi];
        if old_st == state { return false; }

        let plen = g_block_sec4[slot].pal_len as i32;
        var found: i32 = -1;
        for p in plen {
            if g_block_sec4[slot].pal[p] == state {
                found = p;
                break;
            }
        }
        if found >= 0 {
            let mask: u64 = (0x0F as u64) << sh;
            g_block_sec4[slot].data[w] = (g_block_sec4[slot].data[w] & (~mask)) | (((found as u64) & 0x0F) << sh);
        } else if plen < 16 {
            g_block_sec4[slot].pal[plen] = state;
            g_block_sec4[slot].pal_len = (plen + 1) as u8;
            let mask: u64 = (0x0F as u64) << sh;
            g_block_sec4[slot].data[w] = (g_block_sec4[slot].data[w] & (~mask)) | (((plen as u64) & 0x0F) << sh);
        } else {
            promote_sec4_to_sec8(c, sec, slot, off, state);
        }
        update_section_counters_delta(c, sec, old_st, state);
        return true;
    } else if tier == BLOCK_TIER_8 {
        assert(slot >= 0 && slot < g_block_sec8.len);
        let old_pi = g_block_sec8[slot].data[off] as i64;
        let old_st = g_block_sec8[slot].pal[old_pi];
        if old_st == state { return false; }

        let plen: i32 = (g_block_sec8[slot].pal_len_m1 as i32) + 1;
        var found: i32 = -1;
        for p in plen {
            if g_block_sec8[slot].pal[p] == state {
                found = p;
                break;
            }
        }
        if found >= 0 {
            g_block_sec8[slot].data[off] = found as u8;
        } else if plen < 256 {
            g_block_sec8[slot].pal[plen] = state;
            g_block_sec8[slot].pal_len_m1 = plen as u8;
            g_block_sec8[slot].data[off] = plen as u8;
        } else {
            promote_sec8_to_sec16(c, sec, slot, off, state);
        }
        update_section_counters_delta(c, sec, old_st, state);
        return true;
    }

    assert(slot >= 0 && slot < g_block_sec16.len);
    let old_st = g_block_sec16[slot].data[off];
    if old_st == state { return false; }
    g_block_sec16[slot].data[off] = state;
    update_section_counters_delta(c, sec, old_st, state);
    return true;
}

fn set_block_idx(c: Chunk&, idx: i64, state: u16) {
    let _ = try_set_block_idx(c, idx, state);
}

checkfree fn get_sky_light_idx(c: Chunk&, idx: i64) -> u8 {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let tag = c.sky_secs[sec];
    if tag < 0 { return decode_uniform_sky(tag); }
    assert(tag < g_sky_secs.len);
    let off = idx & 4095;
    let b = g_sky_secs[tag].data[(off >> 1) & 2047];
    if (off & 1) == 0 { return b & 0x0F; }
    return (b >> 4) & 0x0F;
}

checkfree fn get_block_light_idx(c: Chunk&, idx: i64) -> u8 {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let tag = c.blk_secs[sec];
    if tag < 0 { return decode_uniform_blk(tag); }
    assert(tag < g_blk_secs.len);
    let off = idx & 4095;
    let b = g_blk_secs[tag].data[(off >> 1) & 2047];
    if (off & 1) == 0 { return b & 0x0F; }
    return (b >> 4) & 0x0F;
}

checkfree fn get_light_idx(c: Chunk&, idx: i64) -> u8 {
    return (get_sky_light_idx(c, idx) << 4) | get_block_light_idx(c, idx);
}

fn set_sky_light_idx(c: Chunk&, idx: i64, lvl: u8) {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let v = lvl & 0x0F;
    var tag = c.sky_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_sky(tag);
        if cur == v { return; }
        tag = alloc_sky_sec(cur);
        c.sky_secs[sec] = tag;
    }
    assert(tag >= 0 && tag < g_sky_secs.len);
    let off = idx & 4095;
    let bi = (off >> 1) & 2047;
    let b = g_sky_secs[tag].data[bi];
    if (off & 1) == 0 {
        g_sky_secs[tag].data[bi] = (b & 0xF0) | v;
    } else {
        g_sky_secs[tag].data[bi] = (b & 0x0F) | (v << 4);
    }
}

fn try_raise_sky_light_idx(c: Chunk&, idx: i64, lvl: u8) -> bool {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let v = lvl & 0x0F;
    var tag = c.sky_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_sky(tag);
        if cur >= v { return false; }
        tag = alloc_sky_sec(cur);
        c.sky_secs[sec] = tag;
        assert(tag >= 0 && tag < g_sky_secs.len);
        let off = idx & 4095;
        let bi = (off >> 1) & 2047;
        let b = g_sky_secs[tag].data[bi];
        if (off & 1) == 0 {
            g_sky_secs[tag].data[bi] = (b & 0xF0) | v;
        } else {
            g_sky_secs[tag].data[bi] = (b & 0x0F) | (v << 4);
        }
        return true;
    }
    assert(tag < g_sky_secs.len);
    let off = idx & 4095;
    let bi = (off >> 1) & 2047;
    let b = g_sky_secs[tag].data[bi];
    if (off & 1) == 0 {
        if (b & 0x0F) >= v { return false; }
        g_sky_secs[tag].data[bi] = (b & 0xF0) | v;
    } else {
        if ((b >> 4) & 0x0F) >= v { return false; }
        g_sky_secs[tag].data[bi] = (b & 0x0F) | (v << 4);
    }
    return true;
}

fn set_block_light_idx(c: Chunk&, idx: i64, lvl: u8) {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let v = lvl & 0x0F;
    var tag = c.blk_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_blk(tag);
        if cur == v { return; }
        tag = alloc_blk_sec(cur);
        c.blk_secs[sec] = tag;
    }
    assert(tag >= 0 && tag < g_blk_secs.len);
    let off = idx & 4095;
    let bi = (off >> 1) & 2047;
    let b = g_blk_secs[tag].data[bi];
    if (off & 1) == 0 {
        g_blk_secs[tag].data[bi] = (b & 0xF0) | v;
    } else {
        g_blk_secs[tag].data[bi] = (b & 0x0F) | (v << 4);
    }
}

fn try_raise_block_light_idx(c: Chunk&, idx: i64, lvl: u8) -> bool {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    let v = lvl & 0x0F;
    var tag = c.blk_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_blk(tag);
        if cur >= v { return false; }
        tag = alloc_blk_sec(cur);
        c.blk_secs[sec] = tag;
        assert(tag >= 0 && tag < g_blk_secs.len);
        let off = idx & 4095;
        let bi = (off >> 1) & 2047;
        let b = g_blk_secs[tag].data[bi];
        if (off & 1) == 0 {
            g_blk_secs[tag].data[bi] = (b & 0xF0) | v;
        } else {
            g_blk_secs[tag].data[bi] = (b & 0x0F) | (v << 4);
        }
        return true;
    }
    assert(tag < g_blk_secs.len);
    let off = idx & 4095;
    let bi = (off >> 1) & 2047;
    let b = g_blk_secs[tag].data[bi];
    if (off & 1) == 0 {
        if (b & 0x0F) >= v { return false; }
        g_blk_secs[tag].data[bi] = (b & 0xF0) | v;
    } else {
        if ((b >> 4) & 0x0F) >= v { return false; }
        g_blk_secs[tag].data[bi] = (b & 0x0F) | (v << 4);
    }
    return true;
}

fn set_light_idx(c: Chunk&, idx: i64, v: u8) {
    set_sky_light_idx(c, idx, (v >> 4) & 0x0F);
    set_block_light_idx(c, idx, v & 0x0F);
}

fn set_section_sky_light(c: Chunk&, sec: i32, lvl: u8) {
    assert(sec >= 0 && sec < SECTIONS);
    if c.sky_secs[sec] >= 0 {
        free_sky_sec(c.sky_secs[sec]);
    }
    c.sky_secs[sec] = encode_uniform_sky(lvl);
}

fn clear_sky_light(c: Chunk&) {
    for s in SECTIONS {
        set_section_sky_light(c, s, 0);
    }
}

fn clear_block_light(c: Chunk&) {
    for s in SECTIONS {
        if c.blk_secs[s] >= 0 {
            free_blk_sec(c.blk_secs[s]);
        }
        c.blk_secs[s] = encode_uniform_blk(0);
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

checkfree fn get_biome_sec_cell(c: Chunk&, sec: i32, off: i64) -> u8 {
    if sec < 0 || sec >= SECTIONS { return BIOME_PLAINS; }
    let tag = c.biome_secs[sec];
    if tag < 0 { return decode_uniform_biome(tag); }
    assert(tag < g_biome_secs.len);
    return g_biome_secs[tag].data[off & 63];
}

fn set_biome_sec_cell(c: Chunk&, sec: i32, off: i64, biome_id: u8) {
    if sec < 0 || sec >= SECTIONS { return; }
    var tag = c.biome_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_biome(tag);
        if cur == biome_id { return; }
        tag = alloc_biome_sec(cur);
        c.biome_secs[sec] = tag;
    }
    assert(tag >= 0 && tag < g_biome_secs.len);
    g_biome_secs[tag].data[off & 63] = biome_id;
}

checkfree fn get_biome_cell(c: Chunk&, idx: i64) -> u8 {
    if idx < 0 || idx >= BIOME_COUNT { return BIOME_PLAINS; }
    return get_biome_sec_cell(c, (idx >> 6) as i32, idx & 63);
}

fn set_biome_cell(c: Chunk&, idx: i64, biome_id: u8) {
    if idx < 0 || idx >= BIOME_COUNT { return; }
    set_biome_sec_cell(c, (idx >> 6) as i32, idx & 63, biome_id);
}

checkfree fn get_biome_3d(c: Chunk&, lx: i32, y: i32, lz: i32) -> u8 {
    let idx = biome_index(lx, y, lz);
    return get_biome_cell(c, idx);
}

fn set_biome_3d(c: Chunk&, lx: i32, y: i32, lz: i32, biome_id: u8) {
    let idx = biome_index(lx, y, lz);
    set_biome_cell(c, idx, biome_id);
}

// Compatibility 2D biome accessor: samples the 3D biome at surface height (or Y=64).
checkfree fn get_biome(c: Chunk&, lx: i32, lz: i32) -> u8 {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 { return BIOME_PLAINS; }
    let hi = (lz * 16 + lx) as i64;
    if hi < 0 || hi >= c.heightmap.len { return BIOME_PLAINS; }
    let sy = c.heightmap[hi] as i32;
    let y = if sy > MIN_Y { sy } else { 64 };
    return get_biome_3d(c, lx, y, lz);
}

checkfree fn get_biome_2d(c: Chunk&, lx: i32, lz: i32) -> u8 {
    return get_biome(c, lx, lz);
}

fn fill_biomes(c: Chunk&, biome_id: u8) {
    for s in SECTIONS {
        set_section_uniform_biome(c, s, biome_id);
    }
}

fn fill_biome_column_cell(c: Chunk&, bx: i32, bz: i32, biome_id: u8) {
    if bx < 0 || bx >= 4 || bz < 0 || bz >= 4 { return; }
    for sec in SECTIONS {
        for by in 4 {
            let off = by * 16 + (bz as i64) * 4 + bx;
            set_biome_sec_cell(c, sec, off, biome_id);
        }
    }
}

checkfree fn non_air_count(c: Chunk&) -> i64 {
    var count: i64 = 0;
    for s in SECTIONS {
        count += c.non_air_cnt[s];
    }
    return count;
}
