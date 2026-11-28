// Bedrock Edition Protocol 2225 SubChunk v8/v9, 3D biomes, LevelChunk, and UpdateBlock codecs.
namespace bedrock_packets;

import std;
import binary;
import world.chunk;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

fn encode_update_block(out: u8[>..]&, x: i32, y: i32, z: i32, canonical_state: u16) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, x);
    codec::write_zigzag32(body, y);
    codec::write_zigzag32(body, z);
    codec::write_u32(body, blockconv::canonical_to_bedrock(canonical_state));
    codec::write_u32(body, 3);
    codec::write_u32(body, 0);
    wrap_game_batch(out, PK_UPDATE_BLOCK, body);
}

fn encode_subchunk_v8(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    let base_y = chunk::MIN_Y + section_idx * 16;
    out.push(8);
    out.push(1);

    let is_uni, uni_blk = chunk::is_section_uniform_block(c, section_idx);
    let first = blockconv::canonical_to_bedrock(if is_uni { uni_blk } else { chunk::get_block_idx(c, chunk::block_index(0, base_y, 0)) });
    var uniform = is_uni;
    if !is_uni {
        uniform = true;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let rid = blockconv::canonical_to_bedrock(chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + dy as i32, lz as i32)));
                    if rid != first { uniform = false; }
                }
            }
        }
    }

    if uniform {
        out.push(1);
        codec::write_zigzag32(out, first as! i32);
    } else {
        var palette: u32[>..] = [];
        var indices: u8[4096] = [0; 4096];
        var wi:      i64      = 0;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let rid = blockconv::canonical_to_bedrock(chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + dy as i32, lz as i32)));
                    var pidx: i64 = -1;
                    for pi in palette.len {
                        if palette[pi] == rid {
                            pidx = pi;
                            break;
                        }
                    }
                    if pidx < 0 {
                        pidx = palette.len;
                        palette.push(rid);
                    }
                    indices[wi] = pidx as u8;
                    wi++;
                }
            }
        }
        out.push((8 << 1) | 1);
        var i: i64 = 0;
        while i < 4096 {
            let word = indices[i] | ((indices[i + 1] as u32) << 8) | ((indices[i + 2] as u32) << 16) | ((indices[i + 3] as u32) << 24);
            binary::write_u32le(out, word);
            i += 4;
        }
        codec::write_zigzag32(out, palette.len as i32);
        for rid in palette {
            codec::write_zigzag32(out, rid as! i32);
        }
    }
}

// Encode a Bedrock SubChunk v9 ([9, num_layers, int8(y_idx)]) with layer-1 waterlogging support.
fn encode_subchunk_v9(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    let base_y = chunk::MIN_Y + section_idx * 16;
    let y_idx: i8 = ((base_y >> 4) as i8);
    let is_uni, uni_blk = chunk::is_section_uniform_block(c, section_idx);
    let first_raw = if is_uni { uni_blk } else { chunk::get_block_idx(c, chunk::block_index(0, base_y, 0)) };
    let first = blockconv::canonical_to_bedrock(first_raw);
    var uniform = is_uni;
    var has_waterlogged = if is_uni { blockconv::bedrock_is_waterlogged(uni_blk) } else { false };
    if !is_uni {
        uniform = true;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let raw = chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + dy as i32, lz as i32));
                    let rid = blockconv::canonical_to_bedrock(raw);
                    if rid != first { uniform = false; }
                    if blockconv::bedrock_is_waterlogged(raw) { has_waterlogged = true; }
                }
            }
        }
    }

    out.push(9); // SubChunk storage version 9
    out.push(if has_waterlogged { 2 } else { 1 });
    out.push(y_idx as! u8);

    // Layer 0: main blocks
    if uniform {
        out.push(1); // 0-bit single-value runtime palette
        codec::write_zigzag32(out, first as! i32);
    } else {
        var palette: u32[>..] = [];
        var indices: u8[4096] = [0; 4096];
        var wi:      i64      = 0;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let rid = blockconv::canonical_to_bedrock(chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + dy as i32, lz as i32)));
                    var pidx: i64 = -1;
                    for pi in palette.len {
                        if palette[pi] == rid {
                            pidx = pi;
                            break;
                        }
                    }
                    if pidx < 0 {
                        pidx = palette.len;
                        palette.push(rid);
                    }
                    indices[wi] = pidx as u8;
                    wi++;
                }
            }
        }
        out.push((8 << 1) | 1);
        var i: i64 = 0;
        while i < 4096 {
            let word = indices[i] | ((indices[i + 1] as u32) << 8) | ((indices[i + 2] as u32) << 16) | ((indices[i + 3] as u32) << 24);
            binary::write_u32le(out, word);
            i += 4;
        }
        codec::write_zigzag32(out, palette.len as i32);
        for rid in palette {
            codec::write_zigzag32(out, rid as! i32);
        }
    }

    // Layer 1: waterlogging layer (only when section contains waterlogged blocks)
    if has_waterlogged {
        let air_rid = blockconv::air_rid();
        let water_rid = blockconv::still_water_rid();
        out.push((1 << 1) | 1); // 1-bit palette (32 blocks/word = 128 u32 words)
        var word: u32 = 0;
        var bit:  u32 = 0;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let raw = chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + dy as i32, lz as i32));
                    if blockconv::bedrock_is_waterlogged(raw) {
                        word = word | ((1 as u32) << bit);
                    }
                    bit++;
                    if bit == 32 {
                        binary::write_u32le(out, word);
                        word = 0;
                        bit = 0;
                    }
                }
            }
        }
        codec::write_zigzag32(out, 2);
        codec::write_zigzag32(out, air_rid as! i32);
        codec::write_zigzag32(out, water_rid as! i32);
    }
}

// Encode Bedrock 24-section 3D biomes into `payload` using chunk.biomes[1536].
fn encode_bedrock_biomes_24(payload: u8[>..]&, c: chunk::Chunk&) {
    for s in 24 {
        let b0 = blockconv::java_biome_to_bedrock(c.biomes[s * 64]);
        payload.push(0x01); // 0-bit uniform section biome
        codec::write_zigzag32(payload, b0 as! i32);
    }
}

// Bedrock 26.66 (Protocol 2225) LevelChunk (0x3A) in SubChunk-request mode:
// SubChunkCount=0, SubChunkLimit=Some(highest), payload = 24 biome storages + 0x00 border count,
// followed by IsClientBiomeUpdate (bool = 0).
fn encode_level_chunk_subchunk_mode(out: u8[>..]&, c: chunk::Chunk&) {
    var highest: i32 = 1;
    var s:       i32 = 23;
    while s >= 0 {
        let is_uni, uni_blk = chunk::is_section_uniform_block(c, s);
        if !is_uni || uni_blk != 0 {
            highest = s + 1;
            break;
        }
        s--;
    }
    if highest > 24 { highest = 24; }

    var body: u8[>..] = [];
    codec::write_zigzag32(body, c.cx);
    codec::write_zigzag32(body, c.cz);
    codec::write_zigzag32(body, 0); // dimension Overworld
    codec::write_u32(body, 0);      // SubChunkCount = 0 (subchunk request mode)
    body.push(1);                   // SubChunkLimit present
    codec::write_zigzag32(body, highest);
    body.push(0);                   // CacheEnabled = false
    codec::write_u32(body, 0);      // BlobHashes count = 0

    var payload: u8[>..] = [];
    encode_bedrock_biomes_24(payload, c);
    payload.push(0); // border blocks count = 0
    codec::write_u32(body, payload.len as u32);
    body.append(payload);
    body.push(0);                   // IsClientBiomeUpdate = false (Protocol 2225)
    wrap_game_batch(out, PK_LEVEL_CHUNK, body);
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

    var hm: i16[256] = [0; 256];
    compute_bedrock_heightmap(c, hm);
    var sub_map: i8[256] = [0; 256];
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

    var hm_type: u8 = 1; // HeightMapDataHasData
    if higher {
        hm_type = 2; // HeightMapDataTooHigh
    } else if lower {
        hm_type = 3; // HeightMapDataTooLow
    }

    body.push(hm_type);
    if hm_type == 1 {
        write_optional_heightmap(body, sub_map);
    } else {
        body.push(0);
    }
    body.push(hm_type); // RenderHeightMapType
    if hm_type == 1 {
        write_optional_heightmap(body, sub_map);
    } else {
        body.push(0);
    }
    body.push(0); // Optional BlobHash = absent
}

// Encode Bedrock UpdateAttributes (0x1D) for health, movement speed, hunger, and saturation.

fn decode_subchunk_request_header(body: const u8[:], out_dx: i8[>..]&, out_dy: i8[>..]&, out_dz: i8[>..]&) -> i32, i32, i32, i32, bool {
    let dim, n1, ok1 = codec::read_zigzag32(body, 0);
    if !ok1 { return 0, 0, 0, 0, false; }
    let cnt, n2, ok2 = codec::read_i32(body, n1);
    if !ok2 || cnt < 0 || cnt > 256 { return 0, 0, 0, 0, false; }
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
    body.push(0); // HeightMapType = 0 (NoData)
    body.push(0); // Optional HeightMapData = absent
    body.push(0); // RenderHeightMapType = 0
    body.push(0); // Optional RenderHeightMapData = absent
    body.push(0); // Optional BlobHash = absent
}

// Keep encode_level_chunk_column as an alias to subchunk mode for callers.
fn encode_level_chunk_column(out: u8[>..]&, c: chunk::Chunk&) {
    encode_level_chunk_subchunk_mode(out, c);
}

// Encode Bedrock MoveActorAbsolute (0x12) for smooth mob position updates.
