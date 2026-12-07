// Atomic level.json metadata persistence and 32x32 LWR2 zlib region storage
// (100% binary & JSON compatible with LivingWorld internal/world/region_loader.go,
// chunk_encoding.go v5, and weather.go level.json).
//
// Public invariants:
// - Sections serialize in ascending order (`0..23`); decoders validate header version and byte lengths before mutating `c`
//   and populate `err_out` on failure without panicking.
namespace persistence;

import std;
import os;
import binary;
import core.net;
import world.chunk;

import world.persistence.meta;

// Tight per-chunk decompression cap against zlib-bomb OOM:
// max valid v5 chunk is 396,297 B (5 + 24*16384 + 4 + 24*128); max valid v6 chunk is 199,737 B.
const LWR2_MAX_CHUNK_DECOMPRESS_BYTES: i64 = 524288; // 512 KiB
const LWR2_BLOCK_STATE_COUNT:          u32 = 35723; // Java 26.3 LW_BLOCK_STATE_COUNT

// Fast zlib compression level for LWR2 chunk saves (1 = greedy max_chain=4, ~10x faster than
// default level 6 lazy deflate while emitting standard zlib 0x78 0x5E frames).
const LWR2_COMPRESS_LEVEL: i32 = 1;

// Module-level reusable non-aliasing scratch buffers for chunk serialization,
// zlib compression/decompression, and LWR2 region I/O (zero per-chunk heap churn).
var g_pchk_err:         u8[>..]  = [];
var g_pchk_enc_raw:     u8[>..]  = [];
var g_pchk_enc_comp:    u8[>..]  = [];
var g_pchk_dec_raw:     u8[>..]  = [];
var g_pchk_q_rdir:      u8[>..]  = [];
var g_pchk_q_orig:      u8[>..]  = [];
var g_pchk_q_dir:       u8[>..]  = [];
var g_pchk_q_path:      u8[>..]  = [];
var g_pchk_rdir:        u8[>..]  = [];
var g_pchk_path:        u8[>..]  = [];
var g_pchk_existing:    u8[>..]  = [];
var g_pchk_new_blob:    u8[>..]  = [];
var g_pchk_batch_blobs: u8[>..]  = [];
var g_pchk_batch_lis:   u16[>..] = [];
var g_pchk_batch_offs:  i64[>..] = [];
var g_pchk_batch_lens:  i64[>..] = [];
var g_pchk_out_lis:     u16[>..] = [];
var g_pchk_out_refs:    i64[>..] = [];
var g_pchk_reg_out:     u8[>..]  = [];
var g_pchk_reg_raw:     u8[>..]  = [];

fn is_zlib_blob(blob: const u8[:]) -> bool {
    if blob.len < 6 { return false; }
    let cmf = blob[0];
    let flg = blob[1];
    if (cmf & 0x0F) != 8 || (cmf >> 4) > 7 { return false; }
    if (flg & 0x20) != 0 { return false; }
    let hdr: u32 = ((cmf as u32) << 8) | flg;
    return (hdr % 31) == 0;
}

// LivingWorld Chunk v5 binary format (internal/world/chunk_encoding.go):
//   byte     version (5)
//   uint32le section bitmask (bit s set => section s is non-empty and follows)
//   []int32le 4096 block state IDs per non-empty section (ascending section order)
//   uint32le biome bitmask (bit s set => section s has 64 uint16le biome IDs following)
//   []uint16le 64 biome IDs per present biome section (ascending section order)
fn encode_chunk_v5(c: chunk::Chunk&, out: u8[>..]&) {
    var sec_mask: u32 = 0;
    for s in chunk::SECTIONS {
        let uni, ublk = chunk::is_section_uniform_block(c, s);
        if uni {
            if ublk != 0 { sec_mask |= (1 as u32) << (s as u32); }
            continue;
        }
        let base = (s as i64) * 4096;
        var non_empty = false;
        for j in 4096 {
            if chunk::get_block_idx(c, base + j) != 0 {
                non_empty = true;
                break;
            }
        }
        if non_empty {
            sec_mask |= (1 as u32) << (s as u32);
        }
    }

    out.push(CHUNK_FORMAT_VER_V5);
    binary::write_u32le(out, sec_mask);

    for s in chunk::SECTIONS {
        if (sec_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
        let base = (s as i64) * 4096;
        for j in 4096 {
            binary::write_u32le(out, chunk::get_block_idx(c, base + j));
        }
    }

    let biome_mask: u32 = 0x00FFFFFF; // all 24 sections
    binary::write_u32le(out, biome_mask);
    for s in chunk::SECTIONS {
        for j in 64 {
            binary::write_u16le(out, chunk::get_biome_sec_cell(c, s, j));
        }
    }
}

fn decode_chunk_v5_checked(raw: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    if raw.len < 5 {
        err_out.append("truncated chunk payload (< 5 bytes)");
        return false;
    }
    if raw.len > LWR2_MAX_CHUNK_DECOMPRESS_BYTES {
        err_out.append("chunk v5 payload exceeds max size");
        return false;
    }
    if raw[0] != CHUNK_FORMAT_VER_V5 {
        format(err_out, "unknown chunk format version ", raw[0], " (expected v5)");
        return false;
    }
    let sec_mask, ok_m = binary::read_u32le(raw, 1);
    if !ok_m {
        err_out.append("corrupt chunk v5 section bitmask");
        return false;
    }
    if (sec_mask >> 24) != 0 {
        err_out.append("invalid chunk v5 section bitmask (reserved bits 24..31 set)");
        return false;
    }
    var vpos: i64 = 5;
    for s in chunk::SECTIONS {
        if (sec_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
        if vpos + 4096 * 4 > raw.len {
            err_out.append("truncated chunk v5 block section");
            return false;
        }
        for j in 4096 {
            let id, _ = binary::read_u32le(raw, vpos + j * 4);
            if id >= LWR2_BLOCK_STATE_COUNT {
                err_out.append("chunk v5 block state ID out of range");
                return false;
            }
        }
        vpos += 4096 * 4;
    }
    if vpos != raw.len {
        if vpos + 4 > raw.len {
            err_out.append("truncated chunk v5 biome bitmask");
            return false;
        }
        let vbiome_mask, _ = binary::read_u32le(raw, vpos);
        if (vbiome_mask >> 24) != 0 {
            err_out.append("invalid chunk v5 biome bitmask (reserved bits 24..31 set)");
            return false;
        }
        vpos += 4;
        for s in chunk::SECTIONS {
            if (vbiome_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
            if vpos + 64 * 2 > raw.len {
                err_out.append("truncated chunk v5 biome section");
                return false;
            }
            for j in 64 {
                let bid, _ = binary::read_u16le(raw, vpos + j * 2);
                if bid > 0xFF {
                    err_out.append("chunk v5 biome ID out of range");
                    return false;
                }
            }
            vpos += 64 * 2;
        }
        if vpos != raw.len {
            err_out.append("trailing bytes after chunk v5 payload");
            return false;
        }
    }

    var pos: i64 = 5;

    chunk::clear_blocks(c);
    for s in chunk::SECTIONS {
        if (sec_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
        if pos + 4096 * 4 > raw.len {
            err_out.append("truncated chunk v5 block section");
            return false;
        }
        let base = (s as i64) * 4096;
        for j in 4096 {
            let id, _ = binary::read_u32le(raw, pos);
            pos += 4;
            let st = id as u16;
            if st != 0 { chunk::set_block_idx(c, base + j, st); }
        }
    }
    chunk::compact_block_sections(c);

    chunk::fill_biomes(c, chunk::BIOME_PLAINS);
    if pos + 4 <= raw.len {
        let biome_mask, _ = binary::read_u32le(raw, pos);
        pos += 4;
        for s in chunk::SECTIONS {
            if (biome_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
            if pos + 64 * 2 > raw.len {
                err_out.append("truncated chunk v5 biome section");
                return false;
            }
            for j in 64 {
                let bid, _ = binary::read_u16le(raw, pos);
                pos += 2;
                chunk::set_biome_sec_cell(c, s, j, bid as u8);
            }
        }
        chunk::compact_biome_sections(c);
    }

    c.cx = cx;
    c.cz = cz;
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
    return true;
}

fn decode_chunk_v5(raw: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    g_pchk_err.clear();
    return decode_chunk_v5_checked(raw, cx, cz, c, g_pchk_err);
}

// LivingWorld Chunk v6 binary format (paletted & uniform sections):
//   byte     version (6)
//   uint32le section bitmask (bit s set => section s is non-empty and follows)
//   Per non-empty section (ascending section order):
//     mode 0 (uniform):  u8(0) + u16le block_id (3 bytes)
//     mode 1 (paletted): u8(1) + u8(palette_len - 1) + palette_len * u16le + 4096 * u8 indices
//     mode 2 (direct):   u8(2) + 4096 * u16le block_ids
//   uint32le biome bitmask (bit s set => section s biome data follows)
//   Per present biome section (ascending section order):
//     mode 0 (uniform): u8(0) + u16le biome_id (3 bytes)
//     mode 1 (mixed):   u8(1) + 64 * u16le biome_ids
fn encode_chunk_v6(c: chunk::Chunk&, out: u8[>..]&) {
    out.push(CHUNK_FORMAT_VER_V6);
    let mask_pos = out.len;
    binary::write_u32le(out, 0);

    var sec_mask: u32      = 0;
    var pal:      u16[256] = [0; 256];
    var idxs:     u8[4096] = [0; 4096];
    var ht_idx:   i16[512] = [-1; 512];

    for s in chunk::SECTIONS {
        let uni, ublk = chunk::is_section_uniform_block(c, s);
        if uni {
            if ublk == 0 { continue; }
            sec_mask |= (1 as u32) << (s as u32);
            out.push(CHUNK_SEC_MODE_UNIFORM);
            binary::write_u16le(out, ublk);
            continue;
        }

        for h in 512 { ht_idx[h] = -1; }
        var pal_len:  i32  = 0;
        var direct:   bool = false;
        var last_blk: u16  = 0;
        var last_idx: u8   = 0;

        for j in 4096 {
            let blk = chunk::get_section_block_at(c, s, j);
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
                break;
            }
        }

        if !direct && pal_len == 1 {
            if pal[0] == 0 { continue; }
            sec_mask |= (1 as u32) << (s as u32);
            out.push(CHUNK_SEC_MODE_UNIFORM);
            binary::write_u16le(out, pal[0]);
        } else if !direct {
            sec_mask |= (1 as u32) << (s as u32);
            out.push(CHUNK_SEC_MODE_PALETTED);
            out.push((pal_len - 1) as u8);
            for p in pal_len {
                binary::write_u16le(out, pal[p]);
            }
            out.append(idxs);
        } else {
            sec_mask |= (1 as u32) << (s as u32);
            out.push(CHUNK_SEC_MODE_DIRECT);
            for j in 4096 {
                binary::write_u16le(out, chunk::get_section_block_at(c, s, j));
            }
        }
    }

    out[mask_pos] = (sec_mask & 0xFF) as u8;
    out[mask_pos + 1] = ((sec_mask >> 8) & 0xFF) as u8;
    out[mask_pos + 2] = ((sec_mask >> 16) & 0xFF) as u8;
    out[mask_pos + 3] = ((sec_mask >> 24) & 0xFF) as u8;

    let biome_mask: u32 = 0x00FFFFFF; // all 24 sections
    binary::write_u32le(out, biome_mask);
    for s in chunk::SECTIONS {
        let b_uni, b_uval = chunk::is_section_uniform_biome(c, s);
        if b_uni {
            out.push(CHUNK_BIOME_MODE_UNIFORM);
            binary::write_u16le(out, b_uval);
        } else {
            let first = chunk::get_biome_sec_cell(c, s, 0);
            var all_eq = true;
            for j in 1..64 {
                if chunk::get_biome_sec_cell(c, s, j) != first {
                    all_eq = false;
                    break;
                }
            }
            if all_eq {
                out.push(CHUNK_BIOME_MODE_UNIFORM);
                binary::write_u16le(out, first);
            } else {
                out.push(CHUNK_BIOME_MODE_MIXED);
                for j in 64 {
                    binary::write_u16le(out, chunk::get_biome_sec_cell(c, s, j));
                }
            }
        }
    }
}

fn decode_chunk_v6_checked(raw: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    if raw.len < 5 {
        err_out.append("truncated chunk payload (< 5 bytes)");
        return false;
    }
    if raw.len > LWR2_MAX_CHUNK_DECOMPRESS_BYTES {
        err_out.append("chunk v6 payload exceeds max size");
        return false;
    }
    if raw[0] != CHUNK_FORMAT_VER_V6 {
        format(err_out, "unknown chunk format version ", raw[0], " (expected v6)");
        return false;
    }
    let sec_mask, ok_m = binary::read_u32le(raw, 1);
    if !ok_m {
        err_out.append("corrupt chunk v6 section bitmask");
        return false;
    }
    if (sec_mask >> 24) != 0 {
        err_out.append("invalid chunk v6 section bitmask (reserved bits 24..31 set)");
        return false;
    }
    var vpos: i64 = 5;
    for s in chunk::SECTIONS {
        if (sec_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
        if vpos >= raw.len {
            err_out.append("truncated chunk v6 block section mode");
            return false;
        }
        let vmode = raw[vpos];
        vpos += 1;
        if vmode == CHUNK_SEC_MODE_UNIFORM {
            if vpos + 2 > raw.len {
                err_out.append("truncated chunk v6 uniform block section");
                return false;
            }
            let vblk, _ = binary::read_u16le(raw, vpos);
            if vblk >= LWR2_BLOCK_STATE_COUNT {
                err_out.append("chunk v6 uniform block state ID out of range");
                return false;
            }
            vpos += 2;
        } else if vmode == CHUNK_SEC_MODE_PALETTED {
            if vpos >= raw.len {
                err_out.append("truncated chunk v6 paletted header");
                return false;
            }
            let vpal_len: i64 = (raw[vpos] as i64) + 1;
            vpos += 1;
            if vpos + vpal_len * 2 + 4096 > raw.len {
                err_out.append("truncated chunk v6 paletted block section");
                return false;
            }
            for p in vpal_len {
                let vbid, _ = binary::read_u16le(raw, vpos + p * 2);
                if vbid >= LWR2_BLOCK_STATE_COUNT {
                    err_out.append("chunk v6 palette block state ID out of range");
                    return false;
                }
            }
            vpos += vpal_len * 2;
            for j in 4096 {
                if raw[vpos + j] >= vpal_len {
                    err_out.append("chunk v6 palette index out of bounds");
                    return false;
                }
            }
            vpos += 4096;
        } else if vmode == CHUNK_SEC_MODE_DIRECT {
            if vpos + 4096 * 2 > raw.len {
                err_out.append("truncated chunk v6 direct block section");
                return false;
            }
            for j in 4096 {
                let vst, _ = binary::read_u16le(raw, vpos + j * 2);
                if vst >= LWR2_BLOCK_STATE_COUNT {
                    err_out.append("chunk v6 direct block state ID out of range");
                    return false;
                }
            }
            vpos += 4096 * 2;
        } else {
            format(err_out, "unknown chunk v6 section mode ", vmode);
            return false;
        }
    }
    if vpos != raw.len {
        if vpos + 4 > raw.len {
            err_out.append("truncated chunk v6 biome bitmask");
            return false;
        }
        let vbiome_mask, _ = binary::read_u32le(raw, vpos);
        if (vbiome_mask >> 24) != 0 {
            err_out.append("invalid chunk v6 biome bitmask (reserved bits 24..31 set)");
            return false;
        }
        vpos += 4;
        for s in chunk::SECTIONS {
            if (vbiome_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
            if vpos >= raw.len {
                err_out.append("truncated chunk v6 biome mode");
                return false;
            }
            let vbmode = raw[vpos];
            vpos += 1;
            if vbmode == CHUNK_BIOME_MODE_UNIFORM {
                if vpos + 2 > raw.len {
                    err_out.append("truncated chunk v6 uniform biome section");
                    return false;
                }
                let vbid, _ = binary::read_u16le(raw, vpos);
                if vbid > 0xFF {
                    err_out.append("chunk v6 uniform biome ID out of range");
                    return false;
                }
                vpos += 2;
            } else if vbmode == CHUNK_BIOME_MODE_MIXED {
                if vpos + 64 * 2 > raw.len {
                    err_out.append("truncated chunk v6 mixed biome section");
                    return false;
                }
                for j in 64 {
                    let vbid, _ = binary::read_u16le(raw, vpos + j * 2);
                    if vbid > 0xFF {
                        err_out.append("chunk v6 mixed biome ID out of range");
                        return false;
                    }
                }
                vpos += 64 * 2;
            } else {
                format(err_out, "unknown chunk v6 biome mode ", vbmode);
                return false;
            }
        }
        if vpos != raw.len {
            err_out.append("trailing bytes after chunk v6 payload");
            return false;
        }
    }

    var pos: i64      = 5;
    var pal: u16[256] = [0; 256];

    chunk::clear_blocks(c);
    for s in chunk::SECTIONS {
        if (sec_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
        if pos >= raw.len {
            err_out.append("truncated chunk v6 block section mode");
            return false;
        }
        let mode = raw[pos];
        pos += 1;
        if mode == CHUNK_SEC_MODE_UNIFORM {
            if pos + 2 > raw.len {
                err_out.append("truncated chunk v6 uniform block section");
                return false;
            }
            let blk, _ = binary::read_u16le(raw, pos);
            pos += 2;
            chunk::set_section_uniform_block(c, s, blk);
        } else if mode == CHUNK_SEC_MODE_PALETTED {
            if pos >= raw.len {
                err_out.append("truncated chunk v6 paletted header");
                return false;
            }
            let pal_len: i64 = (raw[pos] as i64) + 1;
            pos += 1;
            if pos + pal_len * 2 + 4096 > raw.len {
                err_out.append("truncated chunk v6 paletted block section");
                return false;
            }
            for p in pal_len {
                let bid, _ = binary::read_u16le(raw, pos);
                pos += 2;
                pal[p] = bid;
            }
            let base = (s as i64) * 4096;
            for j in 4096 {
                let pi = raw[pos + j] as i64;
                if pi >= pal_len {
                    err_out.append("chunk v6 palette index out of bounds");
                    return false;
                }
                let st = pal[pi];
                if st != 0 { chunk::set_block_idx(c, base + j, st); }
            }
            pos += 4096;
        } else if mode == CHUNK_SEC_MODE_DIRECT {
            if pos + 4096 * 2 > raw.len {
                err_out.append("truncated chunk v6 direct block section");
                return false;
            }
            let base = (s as i64) * 4096;
            for j in 4096 {
                let st, _ = binary::read_u16le(raw, pos);
                pos += 2;
                if st != 0 { chunk::set_block_idx(c, base + j, st); }
            }
        } else {
            format(err_out, "unknown chunk v6 section mode ", mode);
            return false;
        }
    }
    chunk::compact_block_sections(c);

    chunk::fill_biomes(c, chunk::BIOME_PLAINS);
    if pos + 4 <= raw.len {
        let biome_mask, _ = binary::read_u32le(raw, pos);
        pos += 4;
        for s in chunk::SECTIONS {
            if (biome_mask & ((1 as u32) << (s as u32))) == 0 { continue; }
            if pos >= raw.len {
                err_out.append("truncated chunk v6 biome mode");
                return false;
            }
            let bmode = raw[pos];
            pos += 1;
            if bmode == CHUNK_BIOME_MODE_UNIFORM {
                if pos + 2 > raw.len {
                    err_out.append("truncated chunk v6 uniform biome section");
                    return false;
                }
                let bid, _ = binary::read_u16le(raw, pos);
                pos += 2;
                chunk::set_section_uniform_biome(c, s, bid as u8);
            } else if bmode == CHUNK_BIOME_MODE_MIXED {
                if pos + 64 * 2 > raw.len {
                    err_out.append("truncated chunk v6 mixed biome section");
                    return false;
                }
                for j in 64 {
                    let bid, _ = binary::read_u16le(raw, pos);
                    pos += 2;
                    chunk::set_biome_sec_cell(c, s, j, bid as u8);
                }
            } else {
                format(err_out, "unknown chunk v6 biome mode ", bmode);
                return false;
            }
        }
        chunk::compact_biome_sections(c);
    }

    c.cx = cx;
    c.cz = cz;
    chunk::recompute_heightmap(c);
    c.generated = true;
    c.dirty = false;
    c.light_dirty = true;
    return true;
}

fn decode_chunk_v6(raw: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    g_pchk_err.clear();
    return decode_chunk_v6_checked(raw, cx, cz, c, g_pchk_err);
}

// Default chunk encoder (writes compact paletted/uniform v6 format).
fn encode_chunk(c: chunk::Chunk&, out: u8[>..]&) {
    encode_chunk_v6(c, out);
}

// Transparently decodes both Chunk v6 (paletted/uniform) and legacy Chunk v5 payloads.
fn decode_chunk_checked(raw: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    if raw.len < 5 {
        err_out.append("truncated chunk payload (< 5 bytes)");
        return false;
    }
    if raw[0] == CHUNK_FORMAT_VER_V6 {
        return decode_chunk_v6_checked(raw, cx, cz, c, err_out);
    }
    if raw[0] == CHUNK_FORMAT_VER_V5 {
        return decode_chunk_v5_checked(raw, cx, cz, c, err_out);
    }
    format(err_out, "unknown chunk format version ", raw[0], " (expected v5 or v6)");
    return false;
}

fn decode_chunk(raw: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    g_pchk_err.clear();
    return decode_chunk_checked(raw, cx, cz, c, g_pchk_err);
}

// Encodes a single chunk as a zlib-compressed v6 blob (backward-compatible reader accepts v5 & v6).
fn encode_chunk_lwr2(c: chunk::Chunk&, out: u8[>..]&) {
    g_pchk_enc_raw.clear();
    encode_chunk(c, g_pchk_enc_raw);
    g_pchk_enc_comp.clear();
    if net::zlib_compress_level(g_pchk_enc_raw, LWR2_COMPRESS_LEVEL, g_pchk_enc_comp) && g_pchk_enc_comp.len > 0 {
        out.append(g_pchk_enc_comp);
    } else {
        out.append(g_pchk_enc_raw);
    }
}

fn decode_chunk_lwr2_checked(blob: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    if blob.len > LWR2_MAX_CHUNK_DECOMPRESS_BYTES {
        err_out.append("LWR2 chunk blob exceeds max size");
        return false;
    }
    if is_zlib_blob(blob) {
        g_pchk_dec_raw.clear();
        if !net::zlib_decompress_limit(blob, LWR2_MAX_CHUNK_DECOMPRESS_BYTES, g_pchk_dec_raw) {
            err_out.append("failed to decompress LWR2 zlib chunk blob");
            return false;
        }
        return decode_chunk_checked(g_pchk_dec_raw, cx, cz, c, err_out);
    }
    return decode_chunk_checked(blob, cx, cz, c, err_out);
}

fn decode_chunk_lwr2_at(blob: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    g_pchk_err.clear();
    return decode_chunk_lwr2_checked(blob, cx, cz, c, g_pchk_err);
}

fn decode_chunk_lwr2(blob: const u8[:], c: chunk::Chunk&) -> bool {
    return decode_chunk_lwr2_at(blob, c.cx, c.cz, c);
}

fn region_dir_path(dim_dir: const u8[:], out: u8[>..]&) {
    format(out, dim_dir, "/region");
}

fn region_file_path(dim_dir: const u8[:], rx: i32, rz: i32, out: u8[>..]&) {
    format(out, dim_dir, "/region/r.", rx, ".", rz, ".lwr");
}

var g_region_quarantine_seq: u64 = 0;

fn quarantine_region(dim_dir: const u8[:], rx: i32, rz: i32) -> bool {
    g_pchk_q_rdir.clear();
    region_dir_path(dim_dir, g_pchk_q_rdir);
    g_pchk_q_orig.clear();
    region_file_path(dim_dir, rx, rz, g_pchk_q_orig);
    if !file_exists(g_pchk_q_orig) { return true; }
    g_pchk_q_dir.clear();
    format(g_pchk_q_dir, g_pchk_q_rdir, "/quarantine");
    if !is_dir(g_pchk_q_dir) && !make_dir(g_pchk_q_dir) && !is_dir(g_pchk_q_dir) {
        return false;
    }
    g_region_quarantine_seq++;
    let stamp = time_ns();
    g_pchk_q_path.clear();
    format(g_pchk_q_path, g_pchk_q_dir, "/", stamp, ".", g_region_quarantine_seq, ".r.", rx, ".", rz, ".lwr.bad");
    return rename_file(g_pchk_q_orig, g_pchk_q_path);
}

struct RegionEntry {
    li:  u16 = 0,
    off: i64 = 0,
    len: i64 = 0,
}

var g_pchk_entries: RegionEntry[>..] = [];

// Parses LivingWorld LWR2 region index table:
//   "LWR2" (4) | count: u32le | count * (li: u16le, len: u32le) | count * blob
fn parse_lwr2_index(raw: const u8[:], entries: RegionEntry[>..]&) -> bool {
    entries.clear();
    if raw.len < 8 || raw[0..4] != REGION_MAGIC { return false; }
    let count, ok_c = binary::read_u32le(raw, 4);
    if !ok_c || count > REGION_SLOTS { return false; }
    let idx_end = 8 + (count as i64) * 6;
    if idx_end > raw.len { return false; }

    var data_pos = idx_end;
    var prev_li: i32 = -1;
    for i in count {
        let ipos = 8 + (i as i64) * 6;
        let li, ok1 = binary::read_u16le(raw, ipos);
        let blen, ok2 = binary::read_u32le(raw, ipos + 2);
        if !ok1 || !ok2 || li >= REGION_SLOTS {
            entries.clear();
            return false;
        }
        let li32 = li as i32;
        if li32 <= prev_li {
            entries.clear();
            return false;
        }
        prev_li = li32;
        let bl = blen as i64;
        if bl == 0 || bl > LWR2_MAX_CHUNK_DECOMPRESS_BYTES || bl > raw.len - data_pos {
            entries.clear();
            return false;
        }
        entries.push(RegionEntry { li: li, off: data_pos, len: bl });
        data_pos += bl;
    }
    if data_pos != raw.len {
        entries.clear();
        return false;
    }
    return true;
}

// Saves a chunk into `<dim_dir>/region/r.<rx>.<rz>.lwr` using exact LivingWorld LWR2 layout.
// Untouched chunks in the same region are copied verbatim without decompressing/recompressing.
fn save_region_chunk(dim_dir: const u8[:], c: chunk::Chunk&) -> bool {
    let _ = make_dir(dim_dir);
    g_pchk_rdir.clear();
    region_dir_path(dim_dir, g_pchk_rdir);
    let _ = make_dir(g_pchk_rdir);

    let rx = floor_div32(c.cx);
    let rz = floor_div32(c.cz);
    let target_li = region_slot(c.cx, c.cz);

    g_pchk_path.clear();
    region_file_path(dim_dir, rx, rz, g_pchk_path);

    g_pchk_existing.clear();
    g_pchk_entries.clear();
    let had_existing = file_exists(g_pchk_path);
    if read_file(g_pchk_path, g_pchk_existing) {
        if !parse_lwr2_index(g_pchk_existing, g_pchk_entries) {
            g_pchk_entries.clear();
            if !quarantine_region(dim_dir, rx, rz) { return false; }
        }
    } else if had_existing || file_exists(g_pchk_path) {
        // Fail closed on transient I/O errors reading an existing region file so up to 1,023 chunks are never wiped.
        return false;
    }

    g_pchk_new_blob.clear();
    encode_chunk_lwr2(c, g_pchk_new_blob);
    if g_pchk_new_blob.len == 0 || g_pchk_new_blob.len > LWR2_MAX_CHUNK_DECOMPRESS_BYTES {
        return false;
    }

    // Build sorted merged list (ascending by local index `li`, exact LivingWorld order)
    g_pchk_out_lis.clear();
    g_pchk_out_refs.clear(); // -1 = g_pchk_new_blob, >= 0 = index into g_pchk_entries
    var inserted = false;
    for i in g_pchk_entries.len {
        let e = g_pchk_entries[i];
        if e.li == target_li {
            if !inserted {
                g_pchk_out_lis.push(target_li);
                g_pchk_out_refs.push(-1);
                inserted = true;
            }
        } else {
            if !inserted && target_li < e.li {
                g_pchk_out_lis.push(target_li);
                g_pchk_out_refs.push(-1);
                inserted = true;
            }
            g_pchk_out_lis.push(e.li);
            g_pchk_out_refs.push(i);
        }
    }
    if !inserted {
        g_pchk_out_lis.push(target_li);
        g_pchk_out_refs.push(-1);
    }
    if g_pchk_out_lis.len > REGION_SLOTS {
        return false;
    }

    g_pchk_reg_out.clear();
    g_pchk_reg_out.append(REGION_MAGIC);
    binary::write_u32le(g_pchk_reg_out, g_pchk_out_lis.len as u32);
    for i in g_pchk_out_lis.len {
        binary::write_u16le(g_pchk_reg_out, g_pchk_out_lis[i]);
        let r = g_pchk_out_refs[i];
        let blen: u32 = if r < 0 { g_pchk_new_blob.len as u32 } else { g_pchk_entries[r].len as u32 };
        binary::write_u32le(g_pchk_reg_out, blen);
    }
    for i in g_pchk_out_lis.len {
        let r = g_pchk_out_refs[i];
        if r < 0 {
            g_pchk_reg_out.append(g_pchk_new_blob);
        } else {
            let e = g_pchk_entries[r];
            g_pchk_reg_out.append(g_pchk_existing[e.off..e.off + e.len]);
        }
    }

    let ok = write_file_atomic(g_pchk_path, g_pchk_reg_out);
    if ok { c.dirty = false; }
    return ok;
}

// Saves a batch of dirty chunks sharing the same `(rx, rz)` region in ONE read + ONE atomic write,
// eliminating O(N^2) region rewrite amplification during autosave and shutdown.
// All `indices` must be valid indices into `chunks` belonging to the same 32x32 region.
fn save_region_chunks_batch(dim_dir: const u8[:], chunks: chunk::Chunk[>..]&, indices: const i64[:]) -> i64 {
    if indices.len == 0 { return 0; }
    if indices.len == 1 {
        let idx0 = indices[0];
        if idx0 < 0 || idx0 >= chunks.len { return 0; }
        return if save_region_chunk(dim_dir, chunks[idx0]) { 1 } else { 0 };
    }
    let first = indices[0];
    if first < 0 || first >= chunks.len { return 0; }
    let rx = floor_div32(chunks[first].cx);
    let rz = floor_div32(chunks[first].cz);

    let _ = make_dir(dim_dir);
    g_pchk_rdir.clear();
    region_dir_path(dim_dir, g_pchk_rdir);
    let _ = make_dir(g_pchk_rdir);

    g_pchk_path.clear();
    region_file_path(dim_dir, rx, rz, g_pchk_path);

    g_pchk_existing.clear();
    g_pchk_entries.clear();
    let had_existing = file_exists(g_pchk_path);
    if read_file(g_pchk_path, g_pchk_existing) {
        if !parse_lwr2_index(g_pchk_existing, g_pchk_entries) {
            g_pchk_entries.clear();
            if !quarantine_region(dim_dir, rx, rz) { return 0; }
        }
    } else if had_existing || file_exists(g_pchk_path) {
        return 0;
    }

    g_pchk_batch_blobs.clear();
    g_pchk_batch_lis.clear();
    g_pchk_batch_offs.clear();
    g_pchk_batch_lens.clear();
    for k in indices.len {
        let ci = indices[k];
        if ci < 0 || ci >= chunks.len { continue; }
        if floor_div32(chunks[ci].cx) != rx || floor_div32(chunks[ci].cz) != rz { continue; }
        let li = region_slot(chunks[ci].cx, chunks[ci].cz);
        let boff = g_pchk_batch_blobs.len;
        encode_chunk_lwr2(chunks[ci], g_pchk_batch_blobs);
        let blen = g_pchk_batch_blobs.len - boff;
        if blen <= 0 || blen > LWR2_MAX_CHUNK_DECOMPRESS_BYTES { return 0; }
        // Overwrite if duplicate local slot already present in batch; else insert sorted by `li`.
        var dup: i64 = -1;
        for bi in g_pchk_batch_lis.len {
            if g_pchk_batch_lis[bi] == li { dup = bi; break; }
        }
        if dup >= 0 {
            g_pchk_batch_offs[dup] = boff;
            g_pchk_batch_lens[dup] = blen;
        } else {
            g_pchk_batch_lis.push(li);
            g_pchk_batch_offs.push(boff);
            g_pchk_batch_lens.push(blen);
            var j = g_pchk_batch_lis.len - 1;
            while j > 0 && g_pchk_batch_lis[j - 1] > g_pchk_batch_lis[j] {
                let t_li = g_pchk_batch_lis[j - 1];
                let t_off = g_pchk_batch_offs[j - 1];
                let t_len = g_pchk_batch_lens[j - 1];
                g_pchk_batch_lis[j - 1] = g_pchk_batch_lis[j];
                g_pchk_batch_offs[j - 1] = g_pchk_batch_offs[j];
                g_pchk_batch_lens[j - 1] = g_pchk_batch_lens[j];
                g_pchk_batch_lis[j] = t_li;
                g_pchk_batch_offs[j] = t_off;
                g_pchk_batch_lens[j] = t_len;
                j--;
            }
        }
    }
    if g_pchk_batch_lis.len == 0 { return 0; }

    // Two-pointer sorted merge: refs >= 0 index g_pchk_entries, refs < 0 encode -(batch_idx + 1).
    g_pchk_out_lis.clear();
    g_pchk_out_refs.clear();
    var ei: i64 = 0;
    var bi: i64 = 0;
    while ei < g_pchk_entries.len && bi < g_pchk_batch_lis.len {
        let eli = g_pchk_entries[ei].li;
        let bli = g_pchk_batch_lis[bi];
        if eli < bli {
            g_pchk_out_lis.push(eli);
            g_pchk_out_refs.push(ei);
            ei++;
        } else if bli < eli {
            g_pchk_out_lis.push(bli);
            g_pchk_out_refs.push(-(bi + 1));
            bi++;
        } else {
            g_pchk_out_lis.push(bli);
            g_pchk_out_refs.push(-(bi + 1));
            ei++;
            bi++;
        }
    }
    while ei < g_pchk_entries.len {
        g_pchk_out_lis.push(g_pchk_entries[ei].li);
        g_pchk_out_refs.push(ei);
        ei++;
    }
    while bi < g_pchk_batch_lis.len {
        g_pchk_out_lis.push(g_pchk_batch_lis[bi]);
        g_pchk_out_refs.push(-(bi + 1));
        bi++;
    }
    if g_pchk_out_lis.len > REGION_SLOTS {
        return 0;
    }

    g_pchk_reg_out.clear();
    g_pchk_reg_out.append(REGION_MAGIC);
    binary::write_u32le(g_pchk_reg_out, g_pchk_out_lis.len as u32);
    for i in g_pchk_out_lis.len {
        binary::write_u16le(g_pchk_reg_out, g_pchk_out_lis[i]);
        let r = g_pchk_out_refs[i];
        let blen: u32 = if r < 0 {
            g_pchk_batch_lens[(-r) - 1] as u32
        } else {
            g_pchk_entries[r].len as u32
        };
        binary::write_u32le(g_pchk_reg_out, blen);
    }
    for i in g_pchk_out_lis.len {
        let r = g_pchk_out_refs[i];
        if r < 0 {
            let bidx = (-r) - 1;
            let boff = g_pchk_batch_offs[bidx];
            let blen = g_pchk_batch_lens[bidx];
            g_pchk_reg_out.append(g_pchk_batch_blobs[boff..boff + blen]);
        } else {
            let e = g_pchk_entries[r];
            g_pchk_reg_out.append(g_pchk_existing[e.off..e.off + e.len]);
        }
    }

    if !write_file_atomic(g_pchk_path, g_pchk_reg_out) {
        return 0;
    }
    var saved: i64 = 0;
    for k in indices.len {
        let ci = indices[k];
        if ci >= 0 && ci < chunks.len && floor_div32(chunks[ci].cx) == rx && floor_div32(chunks[ci].cz) == rz {
            chunks[ci].dirty = false;
            saved++;
        }
    }
    return saved;
}

fn find_region_entry_binary(entries: const RegionEntry[:], target_li: u16) -> i64 {
    var lo: i64 = 0;
    var hi: i64 = entries.len - 1;
    while lo <= hi {
        let mid = lo + ((hi - lo) / 2);
        let mli = entries[mid].li;
        if mli == target_li { return mid; }
        if mli < target_li {
            lo = mid + 1;
        } else {
            hi = mid - 1;
        }
    }
    return -1;
}

fn load_region_chunk_checked(dim_dir: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&, err_out: u8[>..]&) -> bool {
    let rx = floor_div32(cx);
    let rz = floor_div32(cz);
    let target_li = region_slot(cx, cz);

    g_pchk_path.clear();
    region_file_path(dim_dir, rx, rz, g_pchk_path);

    g_pchk_reg_raw.clear();
    if !read_file(g_pchk_path, g_pchk_reg_raw) {
        if file_exists(g_pchk_path) {
            err_out.append("failed to read region file");
        } else {
            err_out.append("region file not found");
        }
        return false;
    }

    g_pchk_entries.clear();
    if !parse_lwr2_index(g_pchk_reg_raw, g_pchk_entries) {
        if quarantine_region(dim_dir, rx, rz) {
            err_out.append("corrupt LWR2 region index (quarantined)");
        } else {
            err_out.append("corrupt LWR2 region index (quarantine failed)");
        }
        return false;
    }

    let found = find_region_entry_binary(g_pchk_entries, target_li);
    if found >= 0 {
        let e = g_pchk_entries[found];
        return decode_chunk_lwr2_checked(g_pchk_reg_raw[e.off..e.off + e.len], cx, cz, c, err_out);
    }
    err_out.append("chunk not present in region");
    return false;
}

fn load_region_chunk(dim_dir: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    g_pchk_err.clear();
    return load_region_chunk_checked(dim_dir, cx, cz, c, g_pchk_err);
}

fn save_chunk_file(dim_dir: const u8[:], c: chunk::Chunk&) -> bool {
    return save_region_chunk(dim_dir, c);
}

fn load_chunk_file(dim_dir: const u8[:], cx: i32, cz: i32, c: chunk::Chunk&) -> bool {
    return load_region_chunk(dim_dir, cx, cz, c);
}
