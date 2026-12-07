// Bedrock Edition 26.66 (Protocol 2225) Optimized SubChunk Serializer Helpers.
// Zero hot-path allocations: fixed static scratch buffers, O(1) generation-stamped
// palette interning, single-pass waterlog bitset + block-actor capture, and adaptive
// 0/1/2/3/4/5/6/8/16-bpb PalettedStorage encoding alongside byte-exact 8-bit compat.
namespace bedrock_packets;

import std;
import binary;
import world.chunk;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.chunks_block_actors;

const SC_BLOCKS_PER_SUBCHUNK: i64 = 4096;
const SC_WATER_WORDS:         i64 = 128;
const SC_HASH_CAP:            i64 = 8192;
const SC_HASH_MASK:           u32 = 8191;

// Static zero-allocation scratch state reused across subchunk encodes.
var g_sc_palette:     u32[4096] = [0; 4096];
var g_sc_indices:     u16[4096] = [0; 4096];
var g_sc_ht_keys:     u32[8192] = [0; 8192];
var g_sc_ht_vals:     u16[8192] = [0; 8192];
var g_sc_ht_gen:      u32[8192] = [0; 8192];
var g_sc_ht_epoch:    u32       = 0;
var g_sc_water_words: u32[128]  = [0; 128];
var g_sc_ba_coords:   u16[4096] = [0; 4096];
var g_sc_ba_raw:      u16[4096] = [0; 4096];

// Telemetry counters for deterministic proxy benchmarking (resettable by callers/tests).
struct SubchunkEncStats {
    subchunks_encoded:    i64 = 0,
    uniform_fast_paths:   i64 = 0,
    blocks_scanned:       i64 = 0,
    hash_probes:          i64 = 0,
    rle_hits:             i64 = 0,
    waterlogged_layers:   i64 = 0,
    block_actors_emitted: i64 = 0,
    bytes_emitted:        i64 = 0,
}

var g_sc_stats = SubchunkEncStats {};

fn subchunk_enc_reset_stats() {
    g_sc_stats = SubchunkEncStats {};
}

fn subchunk_enc_get_stats() -> SubchunkEncStats {
    return g_sc_stats;
}

// O(1) hash table reset via generation counter (full clear only on u32 wraparound).
fn sc_ht_reset() {
    if g_sc_ht_epoch == 0xFFFFFFFF {
        for i in SC_HASH_CAP {
            g_sc_ht_gen[i] = 0;
        }
        g_sc_ht_epoch = 1;
    } else {
        g_sc_ht_epoch++;
    }
}

// O(1) expected-time runtime ID palette interning (max load factor 4096 / 8192 = 0.5).
fn sc_palette_intern(rid: u32, cur_len: i32) -> u16, i32 {
    var slot = (rid ^ (rid >> 13)) & SC_HASH_MASK;
    for _ in SC_HASH_CAP {
        g_sc_stats.hash_probes++;
        let idx = slot as i64;
        if g_sc_ht_gen[idx] != g_sc_ht_epoch {
            if cur_len < 0 || cur_len >= SC_BLOCKS_PER_SUBCHUNK {
                return 0, cur_len;
            }
            let pidx = cur_len as u16;
            g_sc_palette[cur_len as i64] = rid;
            g_sc_ht_keys[idx] = rid;
            g_sc_ht_vals[idx] = pidx;
            g_sc_ht_gen[idx] = g_sc_ht_epoch;
            return pidx, cur_len + 1;
        }
        if g_sc_ht_keys[idx] == rid {
            return g_sc_ht_vals[idx], cur_len;
        }
        slot = (slot + 1) & SC_HASH_MASK;
    }
    return 0, cur_len;
}

// Select the minimum valid Bedrock 26.66 PalettedStorage bits-per-block for `palette_len`.
fn subchunk_enc_select_bpb(palette_len: i32) -> u8 {
    if palette_len <= 1 { return 0; }
    if palette_len <= 2 { return 1; }
    if palette_len <= 4 { return 2; }
    if palette_len <= 8 { return 3; }
    if palette_len <= 16 { return 4; }
    if palette_len <= 32 { return 5; }
    if palette_len <= 64 { return 6; }
    if palette_len <= 256 { return 8; }
    return 16;
}

// Return true iff `bpb` is a valid Bedrock 26.66 non-zero PalettedStorage bit width.
fn bpsu_is_valid_nonzero_bpb(bpb: u8) -> bool {
    return bpb == 1 || bpb == 2 || bpb == 3 || bpb == 4 || bpb == 5 || bpb == 6 || bpb == 8 || bpb == 16;
}

// Return the exact number of 32-bit little-endian words for 4096 blocks at `bpb`.
fn subchunk_enc_word_count(bpb: u8) -> i32 {
    if !bpsu_is_valid_nonzero_bpb(bpb) { return 0; }
    let bpw = 32 / (bpb as i32);
    return (4096 + bpw - 1) / bpw;
}

// Write a Bedrock 26.66 runtime PalettedStorage layer using the specified `bpb` (0/1/2/3/4/5/6/8/16).
fn subchunk_enc_write_paletted_layer(out: u8[>..]&, bpb: u8, pal_len: i32) {
    if pal_len < 0 || pal_len > SC_BLOCKS_PER_SUBCHUNK { return; }
    if bpb != 0 && !bpsu_is_valid_nonzero_bpb(bpb) { return; }
    if pal_len > 1 && bpb < subchunk_enc_select_bpb(pal_len) { return; }
    if bpb == 0 || pal_len <= 1 {
        out.push(1); // (0 << 1) | 1: 0-bit single-value runtime palette
        let single_rid = if pal_len == 0 { blockconv::air_rid() } else { g_sc_palette[0] };
        codec::write_zigzag32(out, single_rid as! i32);
        return;
    }

    out.push((bpb << 1) | 1);
    if bpb == 8 {
        var i: i64 = 0;
        while i < SC_BLOCKS_PER_SUBCHUNK {
            let word = (g_sc_indices[i] & 0xFF)
                | (((g_sc_indices[i + 1] & 0xFF) as u32) << 8)
                | (((g_sc_indices[i + 2] & 0xFF) as u32) << 16)
                | (((g_sc_indices[i + 3] & 0xFF) as u32) << 24);
            binary::write_u32le(out, word);
            i += 4;
        }
    } else if bpb == 4 {
        var i: i64 = 0;
        while i < SC_BLOCKS_PER_SUBCHUNK {
            let word = (g_sc_indices[i] & 0x0F)
                | (((g_sc_indices[i + 1] & 0x0F) as u32) << 4)
                | (((g_sc_indices[i + 2] & 0x0F) as u32) << 8)
                | (((g_sc_indices[i + 3] & 0x0F) as u32) << 12)
                | (((g_sc_indices[i + 4] & 0x0F) as u32) << 16)
                | (((g_sc_indices[i + 5] & 0x0F) as u32) << 20)
                | (((g_sc_indices[i + 6] & 0x0F) as u32) << 24)
                | (((g_sc_indices[i + 7] & 0x0F) as u32) << 28);
            binary::write_u32le(out, word);
            i += 8;
        }
    } else if bpb == 16 {
        var i: i64 = 0;
        while i < SC_BLOCKS_PER_SUBCHUNK {
            let word = g_sc_indices[i] | ((g_sc_indices[i + 1] as u32) << 16);
            binary::write_u32le(out, word);
            i += 2;
        }
    } else {
        let bpb_u32 = bpb as u32;
        let bpw:  i64 = 32 / (bpb as i32);
        let mask: u32 = ((1 as u32) << bpb_u32) - 1;
        var i: i64 = 0;
        while i < SC_BLOCKS_PER_SUBCHUNK {
            var word: u32 = 0;
            var k:    i64 = 0;
            while k < bpw && i < SC_BLOCKS_PER_SUBCHUNK {
                word = word | ((g_sc_indices[i] & mask) << ((k as u32) * bpb_u32));
                i++;
                k++;
            }
            binary::write_u32le(out, word);
        }
    }

    codec::write_zigzag32(out, pal_len);
    for p in pal_len {
        codec::write_zigzag32(out, g_sc_palette[p] as! i32);
    }
}

// Single-pass scan over a non-uniform subchunk section collecting:
// - palette + 4096 indices via O(1) hash table with RLE fast-path
// - pre-packed 1-bit waterlogging words (128 x u32)
// - block-actor coordinates & raw states (for NetworkLittleEndian NBT stream)
// Returns (pal_len, has_waterlogged, ba_count).
fn sc_scan_section_single_pass(c: chunk::Chunk&, base_y: i32, collect_meta: bool) -> i32, bool, i32 {
    sc_ht_reset();
    var pal_len: i32 = 0;
    var has_waterlogged = false;
    var ba_count: i32 = 0;

    var has_last = false;
    var last_raw:  u16 = 0;
    var last_pidx: u16 = 0;
    var last_wl = false;
    var last_is_ba = false;

    var wi:         i64 = 0;
    var water_word: u32 = 0;
    var water_bit:  u32 = 0;
    var water_wi:   i64 = 0;

    for lx in 16 {
        for lz in 16 {
            for dy in 16 {
                let raw = chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + (dy as i32), lz as i32));
                g_sc_stats.blocks_scanned++;
                var pidx: u16 = 0;
                var is_wl = false;
                var is_ba = false;

                if has_last && raw == last_raw {
                    g_sc_stats.rle_hits++;
                    pidx = last_pidx;
                    is_wl = last_wl;
                    is_ba = last_is_ba;
                } else {
                    if collect_meta {
                        is_wl = blockconv::bedrock_is_waterlogged(raw);
                        is_ba = raw >= BLOCK_ACTOR_MIN_STATE && bedrock_block_actor_id(raw).len > 0;
                    }
                    let rid = blockconv::canonical_to_bedrock(raw);
                    let npidx, nlen = sc_palette_intern(rid, pal_len);
                    pidx = npidx;
                    pal_len = nlen;
                    last_raw = raw;
                    last_pidx = pidx;
                    last_wl = is_wl;
                    last_is_ba = is_ba;
                    has_last = true;
                }

                g_sc_indices[wi] = pidx;
                wi++;

                if collect_meta {
                    if is_wl {
                        has_waterlogged = true;
                        water_word = water_word | ((1 as u32) << water_bit);
                    }
                    water_bit++;
                    if water_bit == 32 {
                        g_sc_water_words[water_wi] = water_word;
                        water_wi++;
                        water_word = 0;
                        water_bit = 0;
                    }
                    if is_ba {
                        let coord = (((lx as u16) << 8) | ((lz as u16) << 4) | (dy as u16));
                        g_sc_ba_coords[ba_count as i64] = coord;
                        g_sc_ba_raw[ba_count as i64] = raw;
                        ba_count++;
                    }
                }
            }
        }
    }
    return pal_len, has_waterlogged, ba_count;
}

// Emit Layer-1 1-bit waterlogging storage from pre-packed `g_sc_water_words`.
fn sc_write_waterlog_layer_from_cache(out: u8[>..]&) {
    let air_rid = blockconv::air_rid();
    let water_rid = blockconv::still_water_rid();
    out.push((1 << 1) | 1); // 1-bit palette (32 blocks/word = 128 u32 words)
    for i in SC_WATER_WORDS {
        binary::write_u32le(out, g_sc_water_words[i]);
    }
    codec::write_zigzag32(out, 2);
    codec::write_zigzag32(out, air_rid as! i32);
    codec::write_zigzag32(out, water_rid as! i32);
    g_sc_stats.waterlogged_layers++;
}

// Emit Layer-1 uniform all-waterlogged storage (0-bit single-value runtime palette).
fn sc_write_waterlog_layer_all_ones(out: u8[>..]&) {
    let water_rid = blockconv::still_water_rid();
    out.push(1); // (0 << 1) | 1: 0-bit single-value runtime palette
    codec::write_zigzag32(out, water_rid as! i32);
    g_sc_stats.waterlogged_layers++;
}

// Emit collected Bedrock SubChunk BlockActor NetworkLittleEndian NBT stream without rescanning.
fn sc_write_block_actors_from_cache(out: u8[>..]&, c: chunk::Chunk&, base_y: i32, ba_count: i32) {
    if ba_count <= 0 { return; }
    let base_x = c.cx * 16;
    let base_z = c.cz * 16;
    for i in ba_count {
        let coord = g_sc_ba_coords[i];
        let lx = ((coord >> 8) & 0x0F) as i32;
        let lz = ((coord >> 4) & 0x0F) as i32;
        let dy = (coord & 0x0F) as i32;
        let raw = g_sc_ba_raw[i];
        let actor_id = bedrock_block_actor_id(raw);
        if actor_id.len > 0 {
            write_bedrock_block_actor_nbt(out, actor_id, base_x + lx, base_y + dy, base_z + lz, bedrock_bed_color(raw));
            g_sc_stats.block_actors_emitted++;
        }
    }
}

// Optimized Bedrock SubChunk v8 encoder — byte-for-byte identical to `encode_subchunk_v8`
// (fixed 8-bit palette for non-uniform sections, 0-bit for uniform sections).
fn subchunk_enc_v8_exact(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    let start_len = out.len;
    let base_y = chunk::MIN_Y + section_idx * 16;
    out.push(SUBCHUNK_STORAGE_V8);
    out.push(1);

    let is_uni, uni_blk = chunk::is_section_uniform_block(c, section_idx);
    if is_uni {
        out.push(1);
        codec::write_zigzag32(out, blockconv::canonical_to_bedrock(uni_blk) as! i32);
        g_sc_stats.subchunks_encoded++;
        g_sc_stats.uniform_fast_paths++;
        g_sc_stats.bytes_emitted += out.len - start_len;
        return;
    }

    let pal_len, _, _ = sc_scan_section_single_pass(c, base_y, false);
    let bpb: u8 = if pal_len == 1 { 0 } else if pal_len <= 256 { 8 } else { 16 };
    subchunk_enc_write_paletted_layer(out, bpb, pal_len);
    g_sc_stats.subchunks_encoded++;
    g_sc_stats.bytes_emitted += out.len - start_len;
}

// Core SubChunk v9 serializer supporting either exact 8-bit compat (`adaptive == false`)
// or compact adaptive 0/1/2/3/4/5/6/8/16-bpb encoding (`adaptive == true`).
fn sc_encode_v9_impl(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32, adaptive: bool) {
    let start_len = out.len;
    let base_y = chunk::MIN_Y + section_idx * 16;
    let y_idx: i8 = ((base_y >> 4) as i8);
    let is_uni, uni_blk = chunk::is_section_uniform_block(c, section_idx);
    if is_uni {
        let first = blockconv::canonical_to_bedrock(uni_blk);
        let has_waterlogged = blockconv::bedrock_is_waterlogged(uni_blk);
        out.push(SUBCHUNK_STORAGE_V9);
        out.push(if has_waterlogged { 2 } else { 1 });
        out.push(y_idx as! u8);
        out.push(1); // 0-bit single-value runtime palette
        codec::write_zigzag32(out, first as! i32);
        if has_waterlogged {
            sc_write_waterlog_layer_all_ones(out);
        }
        if uni_blk >= BLOCK_ACTOR_MIN_STATE {
            let actor_id = bedrock_block_actor_id(uni_blk);
            if actor_id.len > 0 {
                let base_x = c.cx * 16;
                let base_z = c.cz * 16;
                let bed_color = bedrock_bed_color(uni_blk);
                for lx in 16 {
                    for lz in 16 {
                        for dy in 16 {
                            write_bedrock_block_actor_nbt(
                                out,
                                actor_id,
                                base_x + (lx as i32),
                                base_y + (dy as i32),
                                base_z + (lz as i32),
                                bed_color,
                            );
                            g_sc_stats.block_actors_emitted++;
                        }
                    }
                }
            }
        }
        g_sc_stats.subchunks_encoded++;
        g_sc_stats.uniform_fast_paths++;
        g_sc_stats.bytes_emitted += out.len - start_len;
        return;
    }

    let pal_len, has_waterlogged, ba_count = sc_scan_section_single_pass(c, base_y, true);
    out.push(SUBCHUNK_STORAGE_V9);
    out.push(if has_waterlogged { 2 } else { 1 });
    out.push(y_idx as! u8);

    let bpb: u8 = if adaptive {
        subchunk_enc_select_bpb(pal_len)
    } else if pal_len == 1 {
        0
    } else if pal_len <= 256 {
        8
    } else {
        16
    };
    subchunk_enc_write_paletted_layer(out, bpb, pal_len);

    if has_waterlogged {
        sc_write_waterlog_layer_from_cache(out);
    }
    if ba_count > 0 {
        sc_write_block_actors_from_cache(out, c, base_y, ba_count);
    }
    g_sc_stats.subchunks_encoded++;
    g_sc_stats.bytes_emitted += out.len - start_len;
}

// Optimized Bedrock SubChunk v9 encoder — byte-for-byte identical to `encode_subchunk_v9`.
fn subchunk_enc_v9_exact(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    sc_encode_v9_impl(out, c, section_idx, false);
}

// Optimized Bedrock SubChunk v9 encoder with adaptive 0/1/2/3/4/5/6/8/16-bpb bit-packing.
fn subchunk_enc_v9_adaptive(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    sc_encode_v9_impl(out, c, section_idx, true);
}

// Classify a 256-column chunk skylight heightmap relative to `sec_idx`, populating `sub_map`
// and returning `HEIGHTMAP_TOO_HIGH`, `HEIGHTMAP_TOO_LOW`, or `HEIGHTMAP_HAS_DATA`.
fn subchunk_enc_classify_heightmap(hm: const i16[256], sec_idx: i32, sub_map: i8[256]&) -> u8 {
    var higher = true;
    var lower = true;
    let min_ind: i32 = chunk::MIN_Y >> 4; // -4
    for i in 256 {
        let y = hm[i] as i32;
        let other_ind = (y >> 4) - min_ind;
        if other_ind > sec_idx {
            sub_map[i] = 16;
            lower = false;
        } else if other_ind < sec_idx {
            sub_map[i] = -1;
            higher = false;
        } else {
            sub_map[i] = (y & 15) as i8;
            lower = false;
            higher = false;
        }
    }
    if higher { return HEIGHTMAP_TOO_HIGH; }
    if lower { return HEIGHTMAP_TOO_LOW; }
    return HEIGHTMAP_HAS_DATA;
}

// Decode Layer 0 of a Bedrock 26.66 SubChunk v9 payload into `out_rids[4096]`.
// Supports all valid runtime PalettedStorage bpb values (0, 1, 2, 3, 4, 5, 6, 8, 16).
// Returns (bytes_consumed_for_header_and_layer0, ok).
fn subchunk_enc_decode_v9_layer0(data: const u8[:], out_rids: u32[4096]&) -> i64, bool {
    if data.len < 4 { return 0, false; }
    if data[0] != SUBCHUNK_STORAGE_V9 { return 0, false; }
    let num_layers = data[1];
    if num_layers < 1 || num_layers > 2 { return 0, false; }

    var off: i64 = 3; // [v9, num_layers, y_idx]
    let header = data[off];
    off++;
    if (header & 1) != 1 { return 0, false; } // must be runtime palette
    let bpb = header >> 1;

    if bpb == 0 {
        let rid_i32, n, ok = codec::read_zigzag32(data, off);
        if !ok { return 0, false; }
        let rid = rid_i32 as! u32;
        for i in SC_BLOCKS_PER_SUBCHUNK {
            out_rids[i] = rid;
        }
        return off + n, true;
    }

    if !bpsu_is_valid_nonzero_bpb(bpb) {
        return 0, false;
    }
    let words = subchunk_enc_word_count(bpb) as i64;
    let words_bytes = words * 4;
    if off + words_bytes > data.len { return 0, false; }

    let words_off = off;
    off += words_bytes;

    let bpb_u32 = bpb as u32;
    let max_pal: i32 = if bpb == 16 { 4096 } else { ((1 as u32) << bpb_u32) as i32 };
    let pal_len, n_pl, ok_pl = codec::read_zigzag32(data, off);
    if !ok_pl || pal_len <= 0 || pal_len > max_pal { return 0, false; }
    off += n_pl;

    // Reuse module-owned `g_sc_palette` scratch buffer (non-reentrant decoder) to avoid 16 KiB stack frame.
    for p in pal_len {
        let rid_i32, n_r, ok_r = codec::read_zigzag32(data, off);
        if !ok_r { return 0, false; }
        g_sc_palette[p] = rid_i32 as! u32;
        off += n_r;
    }

    let bpw:  i64 = 32 / (bpb as i32);
    let mask: u32 = ((1 as u32) << bpb_u32) - 1;
    var bi: i64 = 0;
    for w in words {
        let word, ok_w = binary::read_u32le(data, words_off + w * 4);
        if !ok_w { return 0, false; }
        var k: i64 = 0;
        while k < bpw && bi < SC_BLOCKS_PER_SUBCHUNK {
            let pidx = ((word >> ((k as u32) * bpb_u32)) & mask) as i32;
            if pidx >= pal_len { return 0, false; }
            out_rids[bi] = g_sc_palette[pidx];
            bi++;
            k++;
        }
    }
    return off, true;
}
