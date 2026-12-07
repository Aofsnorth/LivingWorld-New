// Cold-path chunk section compaction, bulk loaders, and persistence helpers.
namespace chunk;

import std;
import gameplay.blocks;
import world.chunk_sections;

fn compact_block_sections(c: Chunk&) {
    var pal:    u16[256] = [0; 256];
    var ht_idx: i16[512] = [-1; 512];
    var idxs:   u8[4096] = [0; 4096];

    for s in SECTIONS {
        let tag = c.block_secs[s];
        if tag < 0 {
            set_section_counters_uniform(c, s, decode_uniform_block(tag));
            continue;
        }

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
    if sec < 0 || sec >= SECTIONS {
        if c.dim != 0 || sec < 0 { return true, 0; }
        return true, 15;
    }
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
    if sec < 0 || sec >= SECTIONS {
        if c.dim != 0 || sec < 0 { return true, 0; }
        return true, 0xF0;
    }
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
    if flat.len < CHUNK_VOLUME { return; }
    clear_blocks(c);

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
    assert(tier == BLOCK_TIER_16);
    assert(slot >= 0 && slot < g_block_sec16.len);
    return g_block_sec16[slot].data[o];
}

checkfree fn get_block_idx(c: Chunk&, idx: i64) -> u16 {
    assert(idx >= 0 && idx < CHUNK_VOLUME);
    let sec = (idx >> 12) as i32;
    return get_section_block_at(c, sec, idx & 4095);
}
