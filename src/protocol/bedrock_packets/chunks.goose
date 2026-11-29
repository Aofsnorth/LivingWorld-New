// Bedrock Edition Protocol 2225 SubChunk v8/v9, 3D biomes, LevelChunk, and UpdateBlock codecs.
namespace bedrock_packets;

import std;
import binary;
import world.chunk;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets.constants;
import protocol.bedrock_packets.raknet;

var g_bc_body:    u8[>..]  = [];
var g_bc_payload: u8[>..]  = [];
var g_bc_palette: u32[>..] = [];
var g_bc_indices: u8[4096] = [0; 4096];
var g_bc_hm:      i16[256] = [0; 256];
var g_bc_sub_map: i8[256]  = [0; 256];

// Map canonical 26.3 block state ID to Bedrock BlockActor NBT "id", or "" if none.
fn bedrock_block_actor_id(raw: u16) -> const u8[:] {
    if raw < 665 { return ""; }
    if (raw >= 5543 && raw <= 5566) || (raw >= 12974 && raw <= 12997) || (raw >= 32925 && raw <= 33116) { return "Chest"; }
    if raw >= 11317 && raw <= 11324 { return "EnderChest"; }
    if raw >= 6883 && raw <= 6890 { return "Furnace"; }
    if raw >= 24119 && raw <= 24126 { return "BlastFurnace"; }
    if raw >= 24111 && raw <= 24118 { return "Smoker"; }
    if raw >= 24099 && raw <= 24110 { return "Barrel"; }
    if raw >= 665 && raw <= 676 { return "Dispenser"; }
    if raw >= 13199 && raw <= 13210 { return "Dropper"; }
    if raw >= 13080 && raw <= 13089 { return "Hopper"; }
    if raw == 5444 { return "MobSpawner"; }
    if raw >= 2030 && raw <= 2301 { return "Bed"; }
    if raw >= 14774 && raw <= 15093 { return "Banner"; }
    if (raw >= 6891 && raw <= 7242) || (raw >= 7415 && raw <= 7502) || (raw >= 24999 && raw <= 25078) { return "Sign"; }
    if raw >= 7503 && raw <= 8438 { return "HangingSign"; }
    if raw >= 24234 && raw <= 24297 { return "Campfire"; }
    if raw >= 16845 && raw <= 16946 { return "ShulkerBox"; }
    if raw >= 12682 && raw <= 12961 { return "Skull"; }
    if raw >= 35443 && raw <= 35458 { return "DecoratedPot"; }
    if raw >= 11186 && raw <= 11193 { return "BrewingStand"; }
    if raw == 11185 { return "EnchantTable"; }
    if raw == 11722 { return "Beacon"; }
    if raw >= 24141 && raw <= 24156 { return "Lectern"; }
    if raw >= 24162 && raw <= 24193 { return "Bell"; }
    if raw >= 25125 && raw <= 25172 { return "Beehive"; }
    if raw == 18633 || raw == 18634 { return "Conduit"; }
    if raw == 11202 { return "EndPortal"; }
    if raw == 16797 { return "EndGateway"; }
    if raw >= 35507 && raw <= 35518 { return "TrialSpawner"; }
    if raw >= 35519 && raw <= 35550 { return "Vault"; }
    return "";
}

// Return Bedrock dye color (0..15) for canonical 26.3 bed states (2030..2301), or -1 if not a bed.
fn bedrock_bed_color(raw: u16) -> i32 {
    if raw < 2030 || raw > 2301 { return -1; }
    let idx = ((raw - 2030) / 16) as i32;
    if idx >= 16 { return 4; } // straw_bed -> yellow
    return idx;
}

// Write one Bedrock NetworkLittleEndian NBT BlockActor root compound (id, x, y, z, isMovable[, color]).
fn write_bedrock_block_actor_nbt(out: u8[>..]&, actor_id: const u8[:], wx: i32, wy: i32, wz: i32, bed_color: i32) {
    out.push(10); // TAG_Compound
    out.push(0);  // empty root name (VarUInt32 = 0)
    out.push(8);  // TAG_String "id"
    codec::write_string(out, "id");
    codec::write_string(out, actor_id);
    out.push(3);  // TAG_Int "x" (ZigZag32)
    codec::write_string(out, "x");
    codec::write_zigzag32(out, wx);
    out.push(3);  // TAG_Int "y" (ZigZag32)
    codec::write_string(out, "y");
    codec::write_zigzag32(out, wy);
    out.push(3);  // TAG_Int "z" (ZigZag32)
    codec::write_string(out, "z");
    codec::write_zigzag32(out, wz);
    out.push(1);  // TAG_Byte "isMovable"
    codec::write_string(out, "isMovable");
    out.push(1);
    if bed_color >= 0 {
        out.push(1); // TAG_Byte "color"
        codec::write_string(out, "color");
        out.push(bed_color as u8);
    }
    out.push(0); // TAG_End
}

// Encode Bedrock BlockActorData (0x38) for dynamic block-entity placement/updates.
fn encode_block_actor_data(out: u8[>..]&, x: i32, y: i32, z: i32, actor_id: const u8[:], bed_color: i32) {
    g_bc_body.clear();
    codec::write_zigzag32(g_bc_body, x);
    codec::write_zigzag32(g_bc_body, y);
    codec::write_zigzag32(g_bc_body, z);
    write_bedrock_block_actor_nbt(g_bc_body, actor_id, x, y, z, bed_color);
    wrap_game_batch(out, PK_BLOCK_ACTOR_DATA, g_bc_body);
}

// Encode Bedrock BlockActorData (0x38) for a ringing Bell (Ringing=1, Ticks=0, Direction=dir).
fn encode_bell_block_actor_data(out: u8[>..]&, x: i32, y: i32, z: i32, direction: i32) {
    g_bc_body.clear();
    codec::write_zigzag32(g_bc_body, x);
    codec::write_zigzag32(g_bc_body, y);
    codec::write_zigzag32(g_bc_body, z);
    g_bc_body.push(10); // TAG_Compound
    g_bc_body.push(0);  // empty root name
    g_bc_body.push(8);  // TAG_String "id"
    codec::write_string(g_bc_body, "id");
    codec::write_string(g_bc_body, "Bell");
    g_bc_body.push(3);  // TAG_Int "x"
    codec::write_string(g_bc_body, "x");
    codec::write_zigzag32(g_bc_body, x);
    g_bc_body.push(3);  // TAG_Int "y"
    codec::write_string(g_bc_body, "y");
    codec::write_zigzag32(g_bc_body, y);
    g_bc_body.push(3);  // TAG_Int "z"
    codec::write_string(g_bc_body, "z");
    codec::write_zigzag32(g_bc_body, z);
    g_bc_body.push(1);  // TAG_Byte "isMovable"
    codec::write_string(g_bc_body, "isMovable");
    g_bc_body.push(1);
    g_bc_body.push(1);  // TAG_Byte "Ringing"
    codec::write_string(g_bc_body, "Ringing");
    g_bc_body.push(1);
    g_bc_body.push(3);  // TAG_Int "Ticks"
    codec::write_string(g_bc_body, "Ticks");
    codec::write_zigzag32(g_bc_body, 0);
    g_bc_body.push(3);  // TAG_Int "Direction"
    codec::write_string(g_bc_body, "Direction");
    codec::write_zigzag32(g_bc_body, direction);
    g_bc_body.push(0);  // TAG_End
    wrap_game_batch(out, PK_BLOCK_ACTOR_DATA, g_bc_body);
}

fn encode_update_block(out: u8[>..]&, x: i32, y: i32, z: i32, canonical_state: u16) {
    g_bc_body.clear();
    codec::write_zigzag32(g_bc_body, x);
    codec::write_zigzag32(g_bc_body, y);
    codec::write_zigzag32(g_bc_body, z);
    codec::write_u32(g_bc_body, blockconv::canonical_to_bedrock(canonical_state));
    codec::write_u32(g_bc_body, 3);
    codec::write_u32(g_bc_body, 0);
    wrap_game_batch(out, PK_UPDATE_BLOCK, g_bc_body);
}

fn encode_subchunk_v8(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    let base_y = chunk::MIN_Y + section_idx * 16;
    out.push(8);
    out.push(1);

    let is_uni, uni_blk = chunk::is_section_uniform_block(c, section_idx);
    if is_uni {
        out.push(1);
        codec::write_zigzag32(out, blockconv::canonical_to_bedrock(uni_blk) as! i32);
        return;
    }

    g_bc_palette.clear();
    var has_last = false;
    var last_raw:  u16 = 0;
    var last_pidx: u8  = 0;
    var wi:        i64 = 0;
    for lx in 16 {
        for lz in 16 {
            for dy in 16 {
                let raw = chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + dy as i32, lz as i32));
                if has_last && raw == last_raw {
                    g_bc_indices[wi] = last_pidx;
                    wi++;
                    continue;
                }
                let rid = blockconv::canonical_to_bedrock(raw);
                var pidx: i64 = -1;
                for pi in g_bc_palette.len {
                    if g_bc_palette[pi] == rid {
                        pidx = pi;
                        break;
                    }
                }
                if pidx < 0 {
                    pidx = g_bc_palette.len;
                    g_bc_palette.push(rid);
                }
                last_raw = raw;
                last_pidx = pidx as u8;
                has_last = true;
                g_bc_indices[wi] = last_pidx;
                wi++;
            }
        }
    }

    if g_bc_palette.len == 1 {
        out.push(1);
        codec::write_zigzag32(out, g_bc_palette[0] as! i32);
    } else {
        out.push((8 << 1) | 1);
        var i: i64 = 0;
        while i < 4096 {
            let word = g_bc_indices[i] | ((g_bc_indices[i + 1] as u32) << 8) | ((g_bc_indices[i + 2] as u32) << 16) | ((g_bc_indices[i + 3] as u32) << 24);
            binary::write_u32le(out, word);
            i += 4;
        }
        codec::write_zigzag32(out, g_bc_palette.len as i32);
        for rid in g_bc_palette {
            codec::write_zigzag32(out, rid as! i32);
        }
    }
}

// Encode a Bedrock SubChunk v9 ([9, num_layers, int8(y_idx)]) with layer-1 waterlogging support.
fn encode_subchunk_v9(out: u8[>..]&, c: chunk::Chunk&, section_idx: i32) {
    let base_y = chunk::MIN_Y + section_idx * 16;
    let y_idx: i8 = ((base_y >> 4) as i8);
    let is_uni, uni_blk = chunk::is_section_uniform_block(c, section_idx);
    if is_uni {
        let first = blockconv::canonical_to_bedrock(uni_blk);
        let has_waterlogged = blockconv::bedrock_is_waterlogged(uni_blk);
        out.push(9); // SubChunk storage version 9
        out.push(if has_waterlogged { 2 } else { 1 });
        out.push(y_idx as! u8);
        out.push(1); // 0-bit single-value runtime palette
        codec::write_zigzag32(out, first as! i32);
        if has_waterlogged {
            let air_rid = blockconv::air_rid();
            let water_rid = blockconv::still_water_rid();
            out.push((1 << 1) | 1); // 1-bit palette (32 blocks/word = 128 u32 words)
            for _ in 128 {
                binary::write_u32le(out, 0xFFFFFFFF);
            }
            codec::write_zigzag32(out, 2);
            codec::write_zigzag32(out, air_rid as! i32);
            codec::write_zigzag32(out, water_rid as! i32);
        }
        return;
    }

    g_bc_palette.clear();
    var has_waterlogged = false;
    var has_block_actors = false;
    var has_last = false;
    var last_raw:  u16 = 0;
    var last_pidx: u8  = 0;
    var wi:        i64 = 0;
    for lx in 16 {
        for lz in 16 {
            for dy in 16 {
                let raw = chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + dy as i32, lz as i32));
                if has_last && raw == last_raw {
                    g_bc_indices[wi] = last_pidx;
                    wi++;
                    continue;
                }
                if !has_waterlogged && blockconv::bedrock_is_waterlogged(raw) {
                    has_waterlogged = true;
                }
                if !has_block_actors && raw >= 665 && bedrock_block_actor_id(raw).len > 0 {
                    has_block_actors = true;
                }
                let rid = blockconv::canonical_to_bedrock(raw);
                var pidx: i64 = -1;
                for pi in g_bc_palette.len {
                    if g_bc_palette[pi] == rid {
                        pidx = pi;
                        break;
                    }
                }
                if pidx < 0 {
                    pidx = g_bc_palette.len;
                    g_bc_palette.push(rid);
                }
                last_raw = raw;
                last_pidx = pidx as u8;
                has_last = true;
                g_bc_indices[wi] = last_pidx;
                wi++;
            }
        }
    }

    out.push(9); // SubChunk storage version 9
    out.push(if has_waterlogged { 2 } else { 1 });
    out.push(y_idx as! u8);

    // Layer 0: main blocks
    if g_bc_palette.len == 1 {
        out.push(1); // 0-bit single-value runtime palette
        codec::write_zigzag32(out, g_bc_palette[0] as! i32);
    } else {
        out.push((8 << 1) | 1);
        var i: i64 = 0;
        while i < 4096 {
            let word = g_bc_indices[i] | ((g_bc_indices[i + 1] as u32) << 8) | ((g_bc_indices[i + 2] as u32) << 16) | ((g_bc_indices[i + 3] as u32) << 24);
            binary::write_u32le(out, word);
            i += 4;
        }
        codec::write_zigzag32(out, g_bc_palette.len as i32);
        for rid in g_bc_palette {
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

    // Append Bedrock SubChunk BlockActor NetworkLittleEndian NBT stream (for chests, spawners, beds, signs, etc.).
    // Per SubChunk Request System spec, BlockActors for skeleton LevelChunks live inside each SubChunk payload.
    if has_block_actors {
        let base_x = c.cx * 16;
        let base_z = c.cz * 16;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let raw = chunk::get_block_idx(c, chunk::block_index(lx as i32, base_y + dy as i32, lz as i32));
                    if raw >= 665 {
                        let actor_id = bedrock_block_actor_id(raw);
                        if actor_id.len > 0 {
                            write_bedrock_block_actor_nbt(out, actor_id, base_x + (lx as i32), base_y + (dy as i32), base_z + (lz as i32), bedrock_bed_color(raw));
                        }
                    }
                }
            }
        }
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

    g_bc_body.clear();
    codec::write_zigzag32(g_bc_body, c.cx);
    codec::write_zigzag32(g_bc_body, c.cz);
    codec::write_zigzag32(g_bc_body, 0); // dimension Overworld
    codec::write_u32(g_bc_body, 0);      // SubChunkCount = 0 (subchunk request mode)
    g_bc_body.push(1);                   // SubChunkLimit present
    codec::write_zigzag32(g_bc_body, highest);
    g_bc_body.push(0);                   // CacheEnabled = false
    codec::write_u32(g_bc_body, 0);      // BlobHashes count = 0

    g_bc_payload.clear();
    encode_bedrock_biomes_24(g_bc_payload, c);
    g_bc_payload.push(0); // border blocks count = 0
    codec::write_u32(g_bc_body, g_bc_payload.len as u32);
    g_bc_body.append(g_bc_payload);
    g_bc_body.push(0);                   // IsClientBiomeUpdate = false (Protocol 2225)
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

    compute_bedrock_heightmap(c, g_bc_hm);
    var higher = true;
    var lower = true;
    let min_ind: i32 = chunk::MIN_Y >> 4; // -4
    for i in 256 {
        let y = g_bc_hm[i] as i32;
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

    var hm_type: u8 = 1; // HeightMapDataHasData
    if higher {
        hm_type = 2; // HeightMapDataTooHigh
    } else if lower {
        hm_type = 3; // HeightMapDataTooLow
    }

    body.push(hm_type);
    if hm_type == 1 {
        write_optional_heightmap(body, g_bc_sub_map);
    } else {
        body.push(0);
    }
    body.push(hm_type); // RenderHeightMapType
    if hm_type == 1 {
        write_optional_heightmap(body, g_bc_sub_map);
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
