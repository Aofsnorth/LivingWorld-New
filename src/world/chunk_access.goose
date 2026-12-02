// Chunk block/light accessors and heightmap recomputation.
namespace chunk;

import std;
import gameplay.blocks;
import world.chunk_sections;

fn set_block_idx(c: Chunk&, idx: i64, state: u16) {
    let sec = (idx >> 12) as i32;
    assert(sec >= 0 && sec < SECTIONS);
    var tag = c.block_secs[sec];
    if tag < 0 {
        let cur = decode_uniform_block(tag);
        if cur == state { return; }
        tag = alloc_block_sec(cur);
        c.block_secs[sec] = tag;
        assert(tag >= 0 && tag < g_block_secs.len);
        g_block_secs[tag].data[idx & 4095] = state;
        mark_heightmap_col_dirty(c, idx & 255);
        return;
    }
    assert(tag >= 0 && tag < g_block_secs.len);
    let off = idx & 4095;
    if g_block_secs[tag].data[off] == state { return; }
    g_block_secs[tag].data[off] = state;
    mark_heightmap_col_dirty(c, idx & 255);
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
        mark_heightmap_col_dirty(c, idx & 255);
        return true;
    }
    assert(tag < g_block_secs.len);
    let off = idx & 4095;
    if g_block_secs[tag].data[off] == state { return false; }
    g_block_secs[tag].data[off] = state;
    mark_heightmap_col_dirty(c, idx & 255);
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

fn find_highest_non_air_section(c: Chunk&) -> i32 {
    var s: i32 = SECTIONS - 1;
    while s >= 0 {
        let uni, ublk = is_section_uniform_block(c, s);
        if !uni || !blocks::is_air_like(ublk) {
            return s;
        }
        s--;
    }
    return -1;
}

fn scan_down_world_surface(c: Chunk&, lx: i32, lz: i32, start_y: i32) -> i32, i64 {
    if start_y < MIN_Y { return MIN_Y - 1, 0; }
    var reads: i64 = 0;
    let col_off = ((lz << 4) + lx) as i64;
    var sec = (start_y - MIN_Y) >> 4;
    if sec >= SECTIONS { sec = SECTIONS - 1; }
    var top_dy = (start_y - MIN_Y) & 15;
    while sec >= 0 {
        let tag = c.block_secs[sec];
        if tag < 0 {
            let ublk = decode_uniform_block(tag);
            if !blocks::is_air_like(ublk) {
                return MIN_Y + sec * 16 + top_dy, reads;
            }
        } else {
            assert(tag < g_block_secs.len);
            var dy = top_dy;
            var off = ((dy as i64) << 8) + col_off;
            while dy >= 0 {
                reads++;
                if !blocks::is_air_like(g_block_secs[tag].data[off]) {
                    return MIN_Y + sec * 16 + dy, reads;
                }
                dy--;
                off -= 256;
            }
        }
        sec--;
        top_dy = 15;
    }
    return MIN_Y - 1, reads;
}

fn scan_down_motion_blocking(c: Chunk&, lx: i32, lz: i32, start_y: i32) -> i32, i64 {
    if start_y < MIN_Y { return MIN_Y - 1, 0; }
    var reads: i64 = 0;
    let col_off = ((lz << 4) + lx) as i64;
    var sec = (start_y - MIN_Y) >> 4;
    if sec >= SECTIONS { sec = SECTIONS - 1; }
    var top_dy = (start_y - MIN_Y) & 15;
    while sec >= 0 {
        let tag = c.block_secs[sec];
        if tag < 0 {
            let ublk = decode_uniform_block(tag);
            if is_motion_blocking(ublk) {
                return MIN_Y + sec * 16 + top_dy, reads;
            }
        } else {
            assert(tag < g_block_secs.len);
            var dy = top_dy;
            var off = ((dy as i64) << 8) + col_off;
            while dy >= 0 {
                reads++;
                if is_motion_blocking(g_block_secs[tag].data[off]) {
                    return MIN_Y + sec * 16 + dy, reads;
                }
                dy--;
                off -= 256;
            }
        }
        sec--;
        top_dy = 15;
    }
    return MIN_Y - 1, reads;
}

fn recompute_column_from_sec(c: Chunk&, lx: i32, lz: i32, highest_sec: i32) -> i64 {
    let hidx = (lz * 16 + lx) as i64;
    if highest_sec < 0 {
        c.heightmap[hidx] = MIN_Y as i16;
        c.motion_blocking[hidx] = MIN_Y as i16;
        return 0;
    }
    var top_ws: i32 = MIN_Y;
    var top_mb: i32 = MIN_Y;
    var found_ws = false;
    var found_mb = false;
    var reads: i64 = 0;
    var sec = highest_sec;
    while sec >= 0 {
        let tag = c.block_secs[sec];
        if tag < 0 {
            let ublk = decode_uniform_block(tag);
            if !found_ws && !blocks::is_air_like(ublk) {
                top_ws = MIN_Y + sec * 16 + 15;
                found_ws = true;
            }
            if !found_mb && is_motion_blocking(ublk) {
                top_mb = MIN_Y + sec * 16 + 15;
                found_mb = true;
            }
            if found_ws && found_mb { break; }
        } else {
            assert(tag < g_block_secs.len);
            var dy: i32 = 15;
            var off = (15 << 8) + hidx;
            let base_y = MIN_Y + sec * 16;
            while dy >= 0 {
                reads++;
                let st = g_block_secs[tag].data[off];
                if !found_ws && !blocks::is_air_like(st) {
                    top_ws = base_y + dy;
                    found_ws = true;
                }
                if !found_mb && is_motion_blocking(st) {
                    top_mb = base_y + dy;
                    found_mb = true;
                }
                if found_ws && found_mb { break; }
                dy--;
                off -= 256;
            }
            if found_ws && found_mb { break; }
        }
        sec--;
    }
    c.heightmap[hidx] = top_ws as i16;
    c.motion_blocking[hidx] = top_mb as i16;
    return reads;
}

fn set_block(c: Chunk&, lx: i32, y: i32, lz: i32, state: u16) {
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 || y < MIN_Y || y > MAX_Y { return; }
    let hidx = (lz * 16 + lx) as i64;
    let was_dirty = is_heightmap_col_dirty_idx(c, hidx);
    let idx = block_index(lx, y, lz);
    if !try_set_block_idx(c, idx, state) { return; }
    c.dirty = true;
    c.light_dirty = true;

    if was_dirty {
        let highest_sec = find_highest_non_air_section(c);
        let _ = recompute_column_from_sec(c, lx, lz, highest_sec);
        clear_heightmap_col_dirty(c, hidx);
        return;
    }

    // Incremental WORLD_SURFACE heightmap update (with O(1) uniform-section skipping)
    let non_air = !blocks::is_air_like(state);
    if non_air && y > c.heightmap[hidx] {
        c.heightmap[hidx] = y as i16;
    } else if !non_air && y == c.heightmap[hidx] {
        let ny, _ = scan_down_world_surface(c, lx, lz, y - 1);
        c.heightmap[hidx] = ny as i16;
    }
    // Incremental MOTION_BLOCKING heightmap update (with O(1) uniform-section skipping)
    let mb = is_motion_blocking(state);
    if mb && y > c.motion_blocking[hidx] {
        c.motion_blocking[hidx] = y as i16;
    } else if !mb && y == c.motion_blocking[hidx] {
        let ny, _ = scan_down_motion_blocking(c, lx, lz, y - 1);
        c.motion_blocking[hidx] = ny as i16;
    }
    clear_heightmap_col_dirty(c, hidx);
}

// Recomputes only dirty columns in WORLD_SURFACE and MOTION_BLOCKING heightmaps.
// Returns (columns_scanned, block_reads) for deterministic performance instrumentation.
fn recompute_heightmap_counted(c: Chunk&) -> i64, i64 {
    if !c.hm_dirty_any { return 0, 0; }
    let highest_sec = find_highest_non_air_section(c);
    var cols_scanned: i64 = 0;
    var block_reads:  i64 = 0;
    for w in 4 {
        var mask = c.hm_dirty_cols[w];
        if mask == 0 { continue; }
        let base_col = (w as i32) * 64;
        var b: i32 = 0;
        while mask != 0 {
            if (mask & 1) != 0 {
                let hidx = base_col + b;
                let lz = hidx >> 4;
                let lx = hidx & 15;
                block_reads += recompute_column_from_sec(c, lx, lz, highest_sec);
                cols_scanned++;
            }
            mask = mask >> 1;
            b++;
        }
        c.hm_dirty_cols[w] = 0;
    }
    c.hm_dirty_any = false;
    return cols_scanned, block_reads;
}

fn recompute_heightmap(c: Chunk&) {
    let _, _ = recompute_heightmap_counted(c);
}

fn force_recompute_heightmap(c: Chunk&) {
    mark_all_heightmap_dirty(c);
    let _, _ = recompute_heightmap_counted(c);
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
    let idx = biome_index(lx, y, lz);
    if idx < 0 || idx >= c.biomes.len { return BIOME_PLAINS; }
    return c.biomes[idx];
}

checkfree fn set_biome_3d(c: Chunk&, lx: i32, y: i32, lz: i32, biome_id: u8) {
    let idx = biome_index(lx, y, lz);
    if idx < 0 || idx >= c.biomes.len { return; }
    c.biomes[idx] = biome_id;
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
