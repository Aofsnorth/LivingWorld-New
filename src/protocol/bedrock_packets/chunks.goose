// Bedrock Edition Protocol 2225 SubChunk v8/v9, 3D biomes, and LevelChunk codecs.
//
// Invariants:
// - `encode_subchunk_v8` and `encode_subchunk_v9` map canonical Java 26.3 block states to Bedrock
//   26.66 runtime IDs via `blockconv`, emitting layer-1 waterlogging in v9 when present.
// - Module-level scratch buffers (`g_bc_body`, `g_bc_palette`, `g_bc_indices`) are cleared on use
//   so chunk serialization stays allocation-free on the hot path.
namespace bedrock_packets;

import std;
import binary;
import world.chunk;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;
import protocol.bedrock_packets.chunks_block_actors;

var g_bc_body:            u8[>..]   = [];
var g_bc_payload:         u8[>..]   = [];
var g_bc_palette:         u32[>..]  = [];
var g_bc_indices:         u16[4096] = [0; 4096];
var g_bc_biome_cell_pidx: u16[64]   = [0; 64];
var g_bc_hm:              i16[256]  = [0; 256];
var g_bc_sub_map:         i8[256]   = [0; 256];

// Zero-allocation scratch tables for O(1) subchunk palette lookup & single-pass v9 encoding.
const BC_RAW_CACHE_SIZE: i64 = 512;
const BC_RAW_CACHE_MASK: i64 = 511;
const BC_RID_CACHE_SIZE: i64 = 1024;
const BC_RID_CACHE_MASK: i64 = 1023;
const BC_FLAG_WATERLOG:  u8  = 1;
const BC_FLAG_ACTOR:     u8  = 2;

var g_bc_gen:       u32       = 0;
var g_bc_raw_gen:   u32[512]  = [0; 512];
var g_bc_raw_key:   u16[512]  = [0; 512];
var g_bc_raw_pidx:  u16[512]  = [0; 512];
var g_bc_raw_flags: u8[512]   = [0; 512];
var g_bc_rid_gen:   u32[1024] = [0; 1024];
var g_bc_rid_key:   u32[1024] = [0; 1024];
var g_bc_rid_pidx:  u16[1024] = [0; 1024];
var g_bc_wl_words:  u32[128]  = [0; 128];
var g_bc_ba_wi:     u16[4096] = [0; 4096];
var g_bc_ba_raw:    u16[4096] = [0; 4096];

fn bc_begin_palette_scan() {
    g_bc_palette.clear();
    g_bc_gen += 1;
    if g_bc_gen == 0 {
        g_bc_gen = 1;
        for i in BC_RAW_CACHE_SIZE { g_bc_raw_gen[i] = 0; }
        for i in BC_RID_CACHE_SIZE { g_bc_rid_gen[i] = 0; }
    }
}

fn bc_intern_rid(rid: u32) -> u16 {
    if g_bc_palette.len < 768 {
        var slot: i64 = ((rid * 2654435761) >> 22) & BC_RID_CACHE_MASK;
        while true {
            if g_bc_rid_gen[slot] != g_bc_gen {
                let pidx = g_bc_palette.len as u16;
                g_bc_palette.push(rid);
                g_bc_rid_gen[slot] = g_bc_gen;
                g_bc_rid_key[slot] = rid;
                g_bc_rid_pidx[slot] = pidx;
                return pidx;
            }
            if g_bc_rid_key[slot] == rid {
                return g_bc_rid_pidx[slot];
            }
            slot = (slot + 1) & BC_RID_CACHE_MASK;
        }
    }
    for pi in g_bc_palette.len {
        if g_bc_palette[pi] == rid {
            return pi as u16;
        }
    }
    let pidx = g_bc_palette.len as u16;
    g_bc_palette.push(rid);
    return pidx;
}

// Look up or insert canonical `raw` state in the generation-stamped cache.
// Returns (palette_index, flags) where flags encodes BC_FLAG_WATERLOG and BC_FLAG_ACTOR.
fn bc_lookup_raw(raw: u16, check_v9_flags: bool) -> u16, u8 {
    let base = (((raw as u32) * 40503) >> 7) as i64;
    var slot = base & BC_RAW_CACHE_MASK;
    for _ in 8 {
        if g_bc_raw_gen[slot] != g_bc_gen {
            let rid = blockconv::canonical_to_bedrock(raw);
            let pidx = bc_intern_rid(rid);
            var flags: u8 = 0;
            if check_v9_flags {
                if blockconv::bedrock_is_waterlogged(raw) {
                    flags = flags | BC_FLAG_WATERLOG;
                }
                if raw >= BLOCK_ACTOR_MIN_STATE && bedrock_block_actor_id(raw).len > 0 {
                    flags = flags | BC_FLAG_ACTOR;
                }
            }
            g_bc_raw_gen[slot] = g_bc_gen;
            g_bc_raw_key[slot] = raw;
            g_bc_raw_pidx[slot] = pidx;
            g_bc_raw_flags[slot] = flags;
            return pidx, flags;
        }
        if g_bc_raw_key[slot] == raw {
            return g_bc_raw_pidx[slot], g_bc_raw_flags[slot];
        }
        slot = (slot + 1) & BC_RAW_CACHE_MASK;
    }
    // Probe limit fallback (guaranteed exact via RID table)
    let rid = blockconv::canonical_to_bedrock(raw);
    let pidx = bc_intern_rid(rid);
    var flags: u8 = 0;
    if check_v9_flags {
        if blockconv::bedrock_is_waterlogged(raw) {
            flags = flags | BC_FLAG_WATERLOG;
        }
        if raw >= BLOCK_ACTOR_MIN_STATE && bedrock_block_actor_id(raw).len > 0 {
            flags = flags | BC_FLAG_ACTOR;
        }
    }
    return pidx, flags;
}

// Choose the minimal Bedrock 26.66 (Protocol 2225) PalettedStorage bits-per-block for `palette_len`.
fn subchunk_bpb_for_palette(palette_len: i64) -> u8 {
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

// Write Bedrock 26.66 (Protocol 2225) PalettedStorage (header + padded u32le word array + runtime palette).
fn write_paletted_storage(out: u8[>..]&, indices: const u16[:], palette: const u32[:]) {
    let plen = palette.len;
    if plen <= 1 {
        out.push(1); // 0-bit single-value runtime palette
        let rid: u32 = if plen == 1 { palette[0] } else { blockconv::BR_AIR };
        codec::write_zigzag32(out, rid as! i32);
        return;
    }

    let bpb = subchunk_bpb_for_palette(plen);
    out.push((bpb << 1) | 1);

    if bpb == 1 {
        // 32 blocks per u32 word -> 128 words (512 bytes)
        var i: i64 = 0;
        while i < 4096 {
            var w: u32 = 0;
            for k in 32 {
                w = w | ((indices[i + k] as u32) << (k as u32));
            }
            binary::write_u32le(out, w);
            i += 32;
        }
    } else if bpb == 2 {
        // 16 blocks per u32 word -> 256 words (1,024 bytes)
        var i: i64 = 0;
        while i < 4096 {
            let w0 = indices[i]
                | ((indices[i + 1] as u32) << 2)
                | ((indices[i + 2] as u32) << 4)
                | ((indices[i + 3] as u32) << 6);
            let w1 = ((indices[i + 4] as u32) << 8)
                | ((indices[i + 5] as u32) << 10)
                | ((indices[i + 6] as u32) << 12)
                | ((indices[i + 7] as u32) << 14);
            let w2 = ((indices[i + 8] as u32) << 16)
                | ((indices[i + 9] as u32) << 18)
                | ((indices[i + 10] as u32) << 20)
                | ((indices[i + 11] as u32) << 22);
            let w3 = ((indices[i + 12] as u32) << 24)
                | ((indices[i + 13] as u32) << 26)
                | ((indices[i + 14] as u32) << 28)
                | ((indices[i + 15] as u32) << 30);
            binary::write_u32le(out, w0 | w1 | w2 | w3);
            i += 16;
        }
    } else if bpb == 3 {
        // 10 blocks per u32 word (2 MSB pad bits) -> 409 full + 1 tail (6 blocks) = 410 words (1,640 bytes)
        var i: i64 = 0;
        while i < 4090 {
            let w = indices[i]
                | ((indices[i + 1] as u32) << 3)
                | ((indices[i + 2] as u32) << 6)
                | ((indices[i + 3] as u32) << 9)
                | ((indices[i + 4] as u32) << 12)
                | ((indices[i + 5] as u32) << 15)
                | ((indices[i + 6] as u32) << 18)
                | ((indices[i + 7] as u32) << 21)
                | ((indices[i + 8] as u32) << 24)
                | ((indices[i + 9] as u32) << 27);
            binary::write_u32le(out, w);
            i += 10;
        }
        let tail = indices[4090]
            | ((indices[4091] as u32) << 3)
            | ((indices[4092] as u32) << 6)
            | ((indices[4093] as u32) << 9)
            | ((indices[4094] as u32) << 12)
            | ((indices[4095] as u32) << 15);
        binary::write_u32le(out, tail);
    } else if bpb == 4 {
        // 8 blocks per u32 word -> 512 words (2,048 bytes)
        var i: i64 = 0;
        while i < 4096 {
            let w = indices[i]
                | ((indices[i + 1] as u32) << 4)
                | ((indices[i + 2] as u32) << 8)
                | ((indices[i + 3] as u32) << 12)
                | ((indices[i + 4] as u32) << 16)
                | ((indices[i + 5] as u32) << 20)
                | ((indices[i + 6] as u32) << 24)
                | ((indices[i + 7] as u32) << 28);
            binary::write_u32le(out, w);
            i += 8;
        }
    } else if bpb == 5 {
        // 6 blocks per u32 word (2 MSB pad bits) -> 682 full + 1 tail (4 blocks) = 683 words (2,732 bytes)
        var i: i64 = 0;
        while i < 4092 {
            let w = indices[i]
                | ((indices[i + 1] as u32) << 5)
                | ((indices[i + 2] as u32) << 10)
                | ((indices[i + 3] as u32) << 15)
                | ((indices[i + 4] as u32) << 20)
                | ((indices[i + 5] as u32) << 25);
            binary::write_u32le(out, w);
            i += 6;
        }
        let tail = indices[4092]
            | ((indices[4093] as u32) << 5)
            | ((indices[4094] as u32) << 10)
            | ((indices[4095] as u32) << 15);
        binary::write_u32le(out, tail);
    } else if bpb == 6 {
        // 5 blocks per u32 word (2 MSB pad bits) -> 819 full + 1 tail (1 block) = 820 words (3,280 bytes)
        var i: i64 = 0;
        while i < 4095 {
            let w = indices[i]
                | ((indices[i + 1] as u32) << 6)
                | ((indices[i + 2] as u32) << 12)
                | ((indices[i + 3] as u32) << 18)
                | ((indices[i + 4] as u32) << 24);
            binary::write_u32le(out, w);
            i += 5;
        }
        binary::write_u32le(out, indices[4095]);
    } else if bpb == 8 {
        // 4 blocks per u32 word -> 1,024 words (4,096 bytes)
        var i: i64 = 0;
        while i < 4096 {
            let w = indices[i]
                | ((indices[i + 1] as u32) << 8)
                | ((indices[i + 2] as u32) << 16)
                | ((indices[i + 3] as u32) << 24);
            binary::write_u32le(out, w);
            i += 4;
        }
    } else {
        // 16 bpb: 2 blocks per u32 word -> 2,048 words (8,192 bytes)
        var i: i64 = 0;
        while i < 4096 {
            let w = indices[i] | ((indices[i + 1] as u32) << 16);
            binary::write_u32le(out, w);
            i += 2;
        }
    }

    codec::write_zigzag32(out, plen as i32);
    for rid in palette {
        codec::write_zigzag32(out, rid as! i32);
    }
}

fn encode_subchunk_v8(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    out.push(SUBCHUNK_STORAGE_V8);
    out.push(1);

    let is_uni, uni_blk = chunk::is_section_uniform_block(c, section_idx);
    if is_uni {
        out.push(1);
        let rid = if uni_blk == 0 { blockconv::BR_AIR } else { blockconv::canonical_to_bedrock(uni_blk) };
        codec::write_zigzag32(out, rid as! i32);
        return;
    }

    bc_begin_palette_scan();
    var has_last = false;
    var last_raw:  u16 = 0;
    var last_pidx: u16 = 0;
    var wi:        i64 = 0;
    for lx in 16 {
        for lz in 16 {
            var off: i64 = (lz << 4) | lx;
            for _ in 16 {
                let raw = chunk::get_section_block_at(c, section_idx, off);
                off += 256;
                if has_last && raw == last_raw {
                    g_bc_indices[wi] = last_pidx;
                    wi++;
                    continue;
                }
                let pidx, _ = bc_lookup_raw(raw, false);
                last_raw = raw;
                last_pidx = pidx;
                has_last = true;
                g_bc_indices[wi] = pidx;
                wi++;
            }
        }
    }

    if g_bc_palette.len == 1 {
        out.push(1);
        codec::write_zigzag32(out, g_bc_palette[0] as! i32);
    } else if g_bc_palette.len <= 256 {
        out.push((8 << 1) | 1);
        var i: i64 = 0;
        while i < 4096 {
            let word = ((g_bc_indices[i] as u32) & 0xFF)
                | (((g_bc_indices[i + 1] as u32) & 0xFF) << 8)
                | (((g_bc_indices[i + 2] as u32) & 0xFF) << 16)
                | (((g_bc_indices[i + 3] as u32) & 0xFF) << 24);
            binary::write_u32le(out, word);
            i += 4;
        }
        codec::write_zigzag32(out, g_bc_palette.len as i32);
        for rid in g_bc_palette {
            codec::write_zigzag32(out, rid as! i32);
        }
    } else {
        out.push((16 << 1) | 1);
        var i: i64 = 0;
        while i < 4096 {
            let word = (g_bc_indices[i] as u32) | ((g_bc_indices[i + 1] as u32) << 16);
            binary::write_u32le(out, word);
            i += 2;
        }
        codec::write_zigzag32(out, g_bc_palette.len as i32);
        for rid in g_bc_palette {
            codec::write_zigzag32(out, rid as! i32);
        }
    }
}

// Encode a Bedrock SubChunk v9 ([9, num_layers, int8(y_idx)]) with adaptive bpb & layer-1 waterlogging support.
fn encode_subchunk_v9(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    let base_y = chunk::MIN_Y + section_idx * 16;
    let y_idx: i8 = ((base_y >> 4) as i8);
    let is_uni, uni_blk = chunk::is_section_uniform_block(c, section_idx);
    if is_uni {
        if uni_blk == 0 {
            out.push(SUBCHUNK_STORAGE_V9);
            out.push(1);
            out.push(y_idx as! u8);
            out.push(1); // 0-bit single-value runtime palette
            codec::write_zigzag32(out, blockconv::BR_AIR as! i32);
            return;
        }
        let first = blockconv::canonical_to_bedrock(uni_blk);
        let has_waterlogged = blockconv::bedrock_is_waterlogged(uni_blk);
        out.push(SUBCHUNK_STORAGE_V9);
        out.push(if has_waterlogged { 2 } else { 1 });
        out.push(y_idx as! u8);
        out.push(1); // 0-bit single-value runtime palette
        codec::write_zigzag32(out, first as! i32);
        if has_waterlogged {
            let water_rid = blockconv::still_water_rid();
            out.push(1); // 0-bit single-value runtime palette (uniform waterlogged layer)
            codec::write_zigzag32(out, water_rid as! i32);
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
                        }
                    }
                }
            }
        }
        return;
    }

    bc_begin_palette_scan();
    var has_waterlogged = false;
    var ba_count: i64 = 0;
    var has_last = false;
    var last_raw:   u16 = 0;
    var last_pidx:  u16 = 0;
    var last_flags: u8  = 0;
    var wi:         i64 = 0;

    // Single pass: build palette & block indices, waterlogging bitset, and BlockActor coordinate list.
    for lx in 16 {
        for lz in 16 {
            var off: i64 = (lz << 4) | lx;
            for _ in 16 {
                let raw = chunk::get_section_block_at(c, section_idx, off);
                off += 256;
                var pidx:  u16 = 0;
                var flags: u8  = 0;
                if has_last && raw == last_raw {
                    pidx = last_pidx;
                    flags = last_flags;
                } else {
                    let p, f = bc_lookup_raw(raw, true);
                    pidx = p;
                    flags = f;
                    last_raw = raw;
                    last_pidx = p;
                    last_flags = f;
                    has_last = true;
                }
                g_bc_indices[wi] = pidx;
                if (flags & BC_FLAG_WATERLOG) != 0 {
                    if !has_waterlogged {
                        for w in 128 { g_bc_wl_words[w] = 0; }
                        has_waterlogged = true;
                    }
                    let widx = wi >> 5;
                    g_bc_wl_words[widx] = g_bc_wl_words[widx] | ((1 as u32) << ((wi & 31) as u32));
                }
                if (flags & BC_FLAG_ACTOR) != 0 {
                    g_bc_ba_wi[ba_count] = wi as u16;
                    g_bc_ba_raw[ba_count] = raw;
                    ba_count++;
                }
                wi++;
            }
        }
    }

    out.push(SUBCHUNK_STORAGE_V9);
    out.push(if has_waterlogged { 2 } else { 1 });
    out.push(y_idx as! u8);

    // Layer 0: main blocks with adaptive bits-per-block (0/1/2/3/4/5/6/8/16 bpb).
    write_paletted_storage(out, g_bc_indices, g_bc_palette);

    // Layer 1: waterlogging layer (emitted directly from pre-built 1-bit words; zero second scan).
    if has_waterlogged {
        let air_rid = blockconv::air_rid();
        let water_rid = blockconv::still_water_rid();
        out.push((1 << 1) | 1); // 1-bit palette (32 blocks/word = 128 u32 words)
        for w in 128 {
            binary::write_u32le(out, g_bc_wl_words[w]);
        }
        codec::write_zigzag32(out, 2);
        codec::write_zigzag32(out, air_rid as! i32);
        codec::write_zigzag32(out, water_rid as! i32);
    }

    // Append Bedrock SubChunk BlockActor NetworkLittleEndian NBT stream from single-pass list.
    if ba_count > 0 {
        let base_x = c.cx * 16;
        let base_z = c.cz * 16;
        for bi in ba_count {
            let bwi = g_bc_ba_wi[bi] as i32;
            let lx = (bwi >> 8) & 15;
            let lz = (bwi >> 4) & 15;
            let dy = bwi & 15;
            let raw = g_bc_ba_raw[bi];
            let actor_id = bedrock_block_actor_id(raw);
            write_bedrock_block_actor_nbt(out, actor_id, base_x + lx, base_y + dy, base_z + lz, bedrock_bed_color(raw));
        }
    }
}

// Encode Bedrock 3D biomes for `[start_sec, start_sec + sec_count)` into `payload` using pooled chunk biome sections.
// Each 16x16x16 section expands the chunk's 4x4x4 quart biome grid (`off = by*16 + bz*4 + bx`)
// into Bedrock runtime PalettedStorage in XZY order (`idx = (x << 8) | (z << 4) | y`):
// - Uniform section (pooled uniform or all 64 cells mapping to one Bedrock biome): explicit
//   0-bit single-value storage (`0x01` + ZigZag32 biome runtime ID; avoids `0xFF` copy-previous).
// - Multi-biome section (2..64 distinct Bedrock biomes): minimal adaptive bpb via
//   `write_paletted_storage` (`(bpb << 1) | 1`, padded u32le words, ZigZag32 length + entries).
fn encode_bedrock_biomes_range(payload: u8[>..]&, c: chunk::Chunk&, start_sec: i32, sec_count: i32) {
    for i in (sec_count as i64) {
        let sec = start_sec + (i as i32);
        let is_uni, uni_java = chunk::is_section_uniform_biome(c, sec);
        if is_uni {
            let b0 = blockconv::java_biome_to_bedrock(uni_java);
            payload.push(0x01); // 0-bit uniform section biome
            codec::write_zigzag32(payload, b0 as! i32);
            continue;
        }

        bc_begin_palette_scan();
        for cell in 64 {
            let br_id = blockconv::java_biome_to_bedrock(chunk::get_biome_sec_cell(c, sec, cell));
            g_bc_biome_cell_pidx[cell] = bc_intern_rid(br_id);
        }

        if g_bc_palette.len == 1 {
            payload.push(0x01); // 0-bit uniform section biome (all 64 cells share one Bedrock ID)
            codec::write_zigzag32(payload, g_bc_palette[0] as! i32);
            continue;
        }

        // Expand 4x4x4 quart cell palette indices into 16x16x16 Bedrock XZY order:
        // cell = (by << 4) | (bz << 2) | bx, wi = (lx << 8) | (lz << 4) | ly.
        for bx in 4 {
            let x0 = bx << 2;
            for bz in 4 {
                let col = (bz << 2) | bx;
                let p0 = g_bc_biome_cell_pidx[col];
                let p1 = g_bc_biome_cell_pidx[16 | col];
                let p2 = g_bc_biome_cell_pidx[32 | col];
                let p3 = g_bc_biome_cell_pidx[48 | col];
                let z0 = bz << 2;
                for dx in 4 {
                    let x_base = (x0 + dx) << 8;
                    for dz in 4 {
                        let base = x_base | ((z0 + dz) << 4);
                        g_bc_indices[base] = p0;
                        g_bc_indices[base + 1] = p0;
                        g_bc_indices[base + 2] = p0;
                        g_bc_indices[base + 3] = p0;
                        g_bc_indices[base + 4] = p1;
                        g_bc_indices[base + 5] = p1;
                        g_bc_indices[base + 6] = p1;
                        g_bc_indices[base + 7] = p1;
                        g_bc_indices[base + 8] = p2;
                        g_bc_indices[base + 9] = p2;
                        g_bc_indices[base + 10] = p2;
                        g_bc_indices[base + 11] = p2;
                        g_bc_indices[base + 12] = p3;
                        g_bc_indices[base + 13] = p3;
                        g_bc_indices[base + 14] = p3;
                        g_bc_indices[base + 15] = p3;
                    }
                }
            }
        }
        write_paletted_storage(payload, g_bc_indices, g_bc_palette);
    }
}

// Encode Bedrock 24-section Overworld 3D biomes into `payload`.
fn encode_bedrock_biomes_24(payload: u8[>..]&, c: chunk::Chunk&) {
    encode_bedrock_biomes_range(payload, c, 0, chunk::SECTIONS);
}

const WORLD_DIM_NETHER: i32 = -1;
const WORLD_DIM_END:    i32 = 1;

// Map canonical world dimension ID (`world::DIM_*`) to Bedrock wire dimension and
// `[start_sec, sec_count]` in LivingWorld's MIN_Y=-64 (24-section) chunk layout.
fn level_chunk_dim_layout(world_dim: i32) -> i32, i32, i32 {
    let y0_sec: i32 = -(chunk::MIN_Y / 16); // 4 (Y = 0)
    if world_dim == WORLD_DIM_NETHER {
        return BEDROCK_DIM_NETHER, y0_sec, 8; // Y 0..127
    }
    if world_dim == WORLD_DIM_END {
        return BEDROCK_DIM_END, y0_sec, 16; // Y 0..255
    }
    return BEDROCK_DIM_OVERWORLD, 0, chunk::SECTIONS; // Y -64..319
}

// Bedrock 26.66 (Protocol 2225) LevelChunk (0x3A) in SubChunk-request mode:
// SubChunkCount=0, SubChunkLimit=Some(highest), payload = dimension biome storages (24/8/16) + 0x00 border count,
// followed by IsClientBiomeUpdate (bool = 0).
fn encode_level_chunk_subchunk_mode(out: u8[>..]&, c: chunk::Chunk&) {
    let wire_dim, start_sec, sec_count = level_chunk_dim_layout(c.dim);
    var highest: i32 = 1;
    var s:       i32 = start_sec + sec_count - 1;
    while s >= start_sec {
        let is_uni, uni_blk = chunk::is_section_uniform_block(c, s);
        if !is_uni || uni_blk != 0 {
            highest = (s - start_sec) + 1;
            break;
        }
        s--;
    }
    if highest > sec_count { highest = sec_count; }

    g_bc_body.clear();
    codec::write_zigzag32(g_bc_body, c.cx);
    codec::write_zigzag32(g_bc_body, c.cz);
    codec::write_zigzag32(g_bc_body, wire_dim);
    codec::write_u32(g_bc_body, 0);      // SubChunkCount = 0 (subchunk request mode)
    g_bc_body.push(1);                   // SubChunkLimit present
    codec::write_zigzag32(g_bc_body, highest);
    g_bc_body.push(0);                   // CacheEnabled = false
    codec::write_u32(g_bc_body, 0);      // BlobHashes count = 0

    g_bc_payload.clear();
    encode_bedrock_biomes_range(g_bc_payload, c, start_sec, sec_count);
    g_bc_payload.push(0); // border blocks count = 0
    codec::write_u32(g_bc_body, g_bc_payload.len as u32);
    g_bc_body.append(g_bc_payload);
    g_bc_body.push(0); // IsClientBiomeUpdate = false (Protocol 2225)
    wrap_game_batch(out, PK_LEVEL_CHUNK, g_bc_body);
}

// Compute Bedrock per-column skylight heightmap (Y of the Air block immediately above the
// highest light-blocking/diffusing block in each [z*16 + x] column, or MIN_Y if none).
// Matches LivingWorld Go computeChunkHeightMap using bedrock_blocks_light (includes leaves).
fn compute_bedrock_heightmap(c: chunk::Chunk&, hm: i16[256]&) {
    let air_rid = blockconv::air_rid();
    for lz in 16 {
        for lx in 16 {
            var top_y: i16 = chunk::MIN_Y as i16;
            var found = false;
            var sec: i32 = 23;
            while sec >= 0 && !found {
                let is_uni, uni_blk = chunk::is_section_uniform_block(c, sec);
                if is_uni {
                    if uni_blk != 0 {
                        let rid = blockconv::canonical_to_bedrock(uni_blk);
                        if rid != air_rid && blockconv::bedrock_blocks_light(rid) {
                            top_y = (chunk::MIN_Y + sec * 16 + 16) as i16;
                            found = true;
                        }
                    }
                    sec--;
                    continue;
                }
                let base_y = chunk::MIN_Y + sec * 16;
                var dy: i32 = 15;
                while dy >= 0 {
                    let raw = chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + dy, lz as i32));
                    if raw != 0 {
                        let rid = blockconv::canonical_to_bedrock(raw);
                        if rid != air_rid && blockconv::bedrock_blocks_light(rid) {
                            top_y = (base_y + dy + 1) as i16;
                            found = true;
                            break;
                        }
                    }
                    dy--;
                }
                sec--;
            }
            hm[(lz * 16 + lx) as i64] = top_y;
        }
    }
}

// Write Protocol 2225 Optional[HeightMap]: 1 + 16 rows of [Varuint32(16), 16x i8].
fn write_optional_heightmap(body: u8[>..]&, sub_map: const i8[256]) {
    body.push(1); // Optional present
    for z in 16 {
        codec::write_u32(body, 16); // row length = 16
        let row_off = z * 16;
        for x in 16 {
            body.push(sub_map[row_off + x] as! u8);
        }
    }
}

// Encode a Bedrock SubChunkEntry with exact per-subchunk skylight HeightMap & RenderHeightMap.
fn encode_subchunk_entry_with_heightmap(
    body:        u8[>..]&,
    dx:          i8,
    dy:          i8,
    dz:          i8,
    c:           chunk::Chunk&,
    sec_idx:     i32,
    result:      u8,
    raw_payload: const u8[:],
) {
    compute_bedrock_heightmap(c, g_bc_hm);
    encode_subchunk_entry_from_heightmap(body, dx, dy, dz, g_bc_hm, sec_idx, result, raw_payload);
}

fn encode_subchunk_entry_from_heightmap(
    body:        u8[>..]&,
    dx:          i8,
    dy:          i8,
    dz:          i8,
    hm:          const i16[256],
    sec_idx:     i32,
    result:      u8,
    raw_payload: const u8[:],
) {
    body.push(dx as! u8);
    body.push(dy as! u8);
    body.push(dz as! u8);
    body.push(result);
    if raw_payload.len > 0 {
        body.push(1); // Optional RawPayload present
        codec::write_u32(body, raw_payload.len as u32);
        body.append(raw_payload);
    } else {
        body.push(0); // Optional RawPayload absent
    }

    var higher = true;
    var lower = true;
    let min_ind: i32 = chunk::MIN_Y >> 4; // -4
    for i in 256 {
        let y = hm[i] as i32;
        let other_ind = (y >> 4) - min_ind;
        if other_ind > sec_idx {
            g_bc_sub_map[i] = 16;
            lower = false;
        } else if other_ind < sec_idx {
            g_bc_sub_map[i] = -1;
            higher = false;
        } else {
            g_bc_sub_map[i] = (y & 15) as i8;
            lower = false;
            higher = false;
        }
    }

    var hm_type: u8 = HEIGHTMAP_HAS_DATA;
    if higher {
        hm_type = HEIGHTMAP_TOO_HIGH;
    } else if lower {
        hm_type = HEIGHTMAP_TOO_LOW;
    }

    body.push(hm_type);
    if hm_type == HEIGHTMAP_HAS_DATA {
        write_optional_heightmap(body, g_bc_sub_map);
    } else {
        body.push(0);
    }
    body.push(hm_type); // RenderHeightMapType
    if hm_type == HEIGHTMAP_HAS_DATA {
        write_optional_heightmap(body, g_bc_sub_map);
    } else {
        body.push(0);
    }
    body.push(0); // Optional BlobHash = absent
}

fn decode_subchunk_request_header(body: const u8[:], out_dx: i8[>..]&, out_dy: i8[>..]&, out_dz: i8[>..]&) -> i32, i32, i32, i32, bool {
    let dim, n1, ok1 = codec::read_zigzag32(body, 0);
    if !ok1 { return 0, 0, 0, 0, false; }
    let cnt, n2, ok2 = codec::read_i32(body, n1);
    if !ok2 || cnt < 0 || cnt > 4096 { return 0, 0, 0, 0, false; }
    var off = n1 + n2;
    if off + (cnt as i64) * 3 > body.len { return 0, 0, 0, 0, false; }
    for _ in cnt {
        out_dx.push(body[off] as! i8);
        out_dy.push(body[off + 1] as! i8);
        out_dz.push(body[off + 2] as! i8);
        off += 3;
    }
    // Protocol 2225 SubChunkPos is 3x fixed little-endian int32 (12 bytes), not ZigZag32.
    let px, o1 = binary::read_i32le(body, off);
    let py, o2 = binary::read_i32le(body, off + 4);
    let pz, o3 = binary::read_i32le(body, off + 8);
    if !o1 || !o2 || !o3 { return 0, 0, 0, 0, false; }
    return dim, px, py, pz, true;
}

fn encode_subchunk_entry_into(body: u8[>..]&, dx: i8, dy: i8, dz: i8, result: u8, raw_payload: const u8[:]) {
    body.push(dx as! u8);
    body.push(dy as! u8);
    body.push(dz as! u8);
    body.push(result);
    if raw_payload.len > 0 {
        body.push(1); // Optional RawPayload present
        codec::write_u32(body, raw_payload.len as u32);
        body.append(raw_payload);
    } else {
        body.push(0); // Optional RawPayload absent
    }
    body.push(HEIGHTMAP_NO_DATA); // HeightMapType = 0 (NoData)
    body.push(0);                 // Optional HeightMapData = absent
    body.push(HEIGHTMAP_NO_DATA); // RenderHeightMapType = 0
    body.push(0);                 // Optional RenderHeightMapData = absent
    body.push(0);                 // Optional BlobHash = absent
}

// Keep encode_level_chunk_column as an alias to subchunk mode for callers.
fn encode_level_chunk_column(out: u8[>..]&, c: chunk::Chunk&) {
    encode_level_chunk_subchunk_mode(out, c);
}
