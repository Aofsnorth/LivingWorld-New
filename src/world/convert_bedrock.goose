// Bedrock 26.66 (1.26.66 / Protocol 2225) LevelDB key encoding, level.dat header, and cross-edition metadata bridge.
//
// Public invariants:
// - LevelDB chunk keys are 9/10 bytes for Overworld (`dim_id == 0`) and 13/14 bytes for Nether/End (`dim_id != 0`).
// - Subchunk keys (`has_subchunk == true`) require `tag == LDB_TAG_SUBCHUNK_PREFIX` and dimension-bounded `subchunk_y`
//   (Overworld `-4..=19`, Nether `0..=7`, End `0..=15`); invalid inputs write nothing.
// - `encode_leveldat_header` rejects negative `payload_len`; `decode_leveldat_header` strictly validates
//   `storage_version == BEDROCK_LEVELDAT_STORAGE_VERSION (10)`, non-negative `payload_len`, and `8 + payload_len <= raw.len`.
namespace worldconvert_bedrock;

import std;
import binary;
import world.persistence;

const BEDROCK_LEVELDAT_STORAGE_VERSION: i32         = 10;
const BEDROCK_INVENTORY_VERSION:        const u8[:] = "1.26.66";
const BEDROCK_CHUNK_VERSION:            u8          = 40;
const BEDROCK_SUBCHUNK_VERSION:         u8          = 9;

// Bedrock 26.66 (Protocol 2225) per-dimension subchunk Y bounds (inclusive)
const BEDROCK_OVERWORLD_MIN_SUBCHUNK: i8 = -4; // Y = -64..-49
const BEDROCK_OVERWORLD_MAX_SUBCHUNK: i8 = 19; // Y = 304..319
const BEDROCK_NETHER_MIN_SUBCHUNK:    i8 = 0;  // Y = 0..15
const BEDROCK_NETHER_MAX_SUBCHUNK:    i8 = 7;  // Y = 112..127
const BEDROCK_END_MIN_SUBCHUNK:       i8 = 0;  // Y = 0..15
const BEDROCK_END_MAX_SUBCHUNK:       i8 = 15; // Y = 240..255

// Bedrock LevelDB chunk record tags
const LDB_TAG_DATA_3D:         u8 = 43; // 0x2B (Heightmap + 3D Biomes)
const LDB_TAG_VERSION:         u8 = 44; // 0x2C (ChunkVersion)
const LDB_TAG_SUBCHUNK_PREFIX: u8 = 47; // 0x2F (+ i8 subchunk index)
const LDB_TAG_BLOCK_ENTITY:    u8 = 49; // 0x31
const LDB_TAG_ENTITY:          u8 = 50; // 0x32 (legacy)
const LDB_TAG_FINALIZED_STATE: u8 = 54; // 0x36

// Maps Java canonical dimension IDs (0=Overworld, -1=Nether, 1=End) to Bedrock LevelDB IDs (0=Overworld, 1=Nether, 2=End).
fn java_dim_to_bedrock_dim(dim_id: i32) -> i32, bool {
    if dim_id == 0 { return 0, true; }
    if dim_id == -1 { return 1, true; }
    if dim_id == 1 { return 2, true; }
    return 0, false;
}

// Validates Bedrock 26.66 subchunk Y index against per-dimension vertical bounds.
fn is_valid_bedrock_subchunk_y(bdim: i32, subchunk_y: i8) -> bool {
    if bdim == 0 {
        return subchunk_y >= BEDROCK_OVERWORLD_MIN_SUBCHUNK && subchunk_y <= BEDROCK_OVERWORLD_MAX_SUBCHUNK;
    }
    if bdim == 1 {
        return subchunk_y >= BEDROCK_NETHER_MIN_SUBCHUNK && subchunk_y <= BEDROCK_NETHER_MAX_SUBCHUNK;
    }
    if bdim == 2 {
        return subchunk_y >= BEDROCK_END_MIN_SUBCHUNK && subchunk_y <= BEDROCK_END_MAX_SUBCHUNK;
    }
    return false;
}

// Encodes a canonical Bedrock LevelDB key:
// Overworld (dim == 0): [cx:i32le][cz:i32le][tag:u8] (+ [subchunk_y:i8] if has_subchunk) -> 9 or 10 bytes
// Nether/End (dim != 0): [cx:i32le][cz:i32le][bdim:i32le][tag:u8] (+ [subchunk_y:i8] if has_subchunk) -> 13 or 14 bytes
fn encode_leveldb_chunk_key(
    cx:           i32,
    cz:           i32,
    dim_id:       i32,
    tag:          u8,
    has_subchunk: bool,
    subchunk_y:   i8,
    out:          u8[>..]&,
) {
    let bdim, ok = java_dim_to_bedrock_dim(dim_id);
    if !ok { return; }
    if has_subchunk && (tag != LDB_TAG_SUBCHUNK_PREFIX || !is_valid_bedrock_subchunk_y(bdim, subchunk_y)) {
        return;
    }
    binary::write_i32le(out, cx);
    binary::write_i32le(out, cz);
    if bdim != 0 {
        binary::write_i32le(out, bdim);
    }
    out.push(tag);
    if has_subchunk {
        out.push(subchunk_y as! u8);
    }
}

struct BedrockLevelDatHeader {
    storage_version: i32 = 10,
    payload_len:     i32 = 0,
}

fn encode_leveldat_header(payload_len: i32, out: u8[>..]&) {
    if payload_len < 0 { return; }
    binary::write_i32le(out, BEDROCK_LEVELDAT_STORAGE_VERSION);
    binary::write_i32le(out, payload_len);
}

fn decode_leveldat_header(raw: const u8[:]) -> BedrockLevelDatHeader, bool {
    if raw.len < 8 { return BedrockLevelDatHeader {}, false; }
    let ver, ok1 = binary::read_i32le(raw, 0);
    let plen, ok2 = binary::read_i32le(raw, 4);
    if !ok1 || !ok2 || ver != BEDROCK_LEVELDAT_STORAGE_VERSION || plen < 0 || 8 + (plen as i64) > raw.len {
        return BedrockLevelDatHeader {}, false;
    }
    return BedrockLevelDatHeader { storage_version: ver, payload_len: plen }, true;
}

// Cross-edition save metadata projection (Java 26.3 DataVersion 5023 <-> Bedrock 26.66 StorageVersion 10).
struct BedrockWorldMeta {
    storage_version: i32 = 10,
    random_seed:     i64 = 0,
    time:            i64 = 6000,
    rain_level:      f32 = 0.0,
    lightning_level: f32 = 0.0,
    java_data_ver:   i64 = 5023,
}

fn java_meta_to_bedrock(m: persistence::LevelMeta) -> BedrockWorldMeta {
    return BedrockWorldMeta {
        storage_version: BEDROCK_LEVELDAT_STORAGE_VERSION,
        random_seed:     m.seed,
        time:            m.daytime,
        rain_level:      if m.raining { 1.0 } else { 0.0 },
        lightning_level: if m.thundering { 1.0 } else { 0.0 },
        java_data_ver:   if m.data_version > 0 { m.data_version } else { persistence::JAVA_26_3_DATA_VERSION },
    };
}

fn bedrock_meta_to_java(b: BedrockWorldMeta) -> persistence::LevelMeta {
    var m = persistence::LevelMeta {};
    m.seed = b.random_seed;
    m.daytime = b.time;
    m.raining = b.rain_level > 0.2;
    m.thundering = b.lightning_level > 0.2;
    m.data_version = if b.java_data_ver > 0 { b.java_data_ver } else { persistence::JAVA_26_3_DATA_VERSION };
    m.minecraft_version = "26.3";
    return m;
}
