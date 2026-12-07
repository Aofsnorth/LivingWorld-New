// WS5: Bedrock 26.66 LevelDB Keys, level.dat Header & Cross-Edition Save Compatibility Tests
import std;
import lw from "../src";
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.convert;
import lw.world.convert_bedrock;
import lw.world.persistence;

fn test_leveldb_key_encoding() {
    // Overworld ChunkVersion key = 9 bytes
    var k_ow: u8[>..] = [];
    worldconvert_bedrock::encode_leveldb_chunk_key(1, -2, 0, worldconvert_bedrock::LDB_TAG_VERSION, false, 0, k_ow);
    assert(k_ow.len == 9);
    assert(k_ow[8] == 44);

    // Overworld SubChunkPrefix key at y=-4 = 10 bytes
    var k_ow_sub: u8[>..] = [];
    worldconvert_bedrock::encode_leveldb_chunk_key(0, 0, 0, worldconvert_bedrock::LDB_TAG_SUBCHUNK_PREFIX, true, -4, k_ow_sub);
    assert(k_ow_sub.len == 10);
    assert(k_ow_sub[8] == 47);
    assert(k_ow_sub[9] == 0xFC); // -4 as i8

    // Nether (LivingWorld dim=-1 -> Bedrock dim=1) SubChunkPrefix key at y=0 = 14 bytes (BH-R1-144)
    var k_ne_sub: u8[>..] = [];
    worldconvert_bedrock::encode_leveldb_chunk_key(3, 4, -1, worldconvert_bedrock::LDB_TAG_SUBCHUNK_PREFIX, true, 0, k_ne_sub);
    assert(k_ne_sub.len == 14);
    assert(k_ne_sub[8] == 1 && k_ne_sub[12] == 47 && k_ne_sub[13] == 0);
}

fn test_leveldat_header_and_cross_edition_meta() {
    var raw: u8[>..] = [];
    worldconvert_bedrock::encode_leveldat_header(4, raw);
    raw.push(10); // TAG_Compound
    raw.push(0);
    raw.push(0);
    raw.push(0);  // TAG_End
    let hdr, ok = worldconvert_bedrock::decode_leveldat_header(raw);
    assert(ok && hdr.storage_version == 10 && hdr.payload_len == 4);

    // Reject wrong storage version or truncated payload
    var bad: u8[>..] = [];
    bad.push(9);
    for _ in 7 { bad.push(0); }
    let _, ok_bad = worldconvert_bedrock::decode_leveldat_header(bad);
    assert(!ok_bad);

    var jm = persistence::LevelMeta { seed: 987654321, daytime: 13500, raining: true, thundering: false };
    let bm = worldconvert_bedrock::java_meta_to_bedrock(jm);
    assert(bm.storage_version == 10 && bm.random_seed == 987654321 && bm.time == 13500 && bm.rain_level == 1.0 && bm.lightning_level == 0.0);
    let jm2 = worldconvert_bedrock::bedrock_meta_to_java(bm);
    assert(jm2.seed == 987654321 && jm2.daytime == 13500 && jm2.raining && !jm2.thundering && jm2.data_version == 5023);
}

fn test_subchunk_v9_roundtrip() {
    var c = chunk::Chunk { cx: 0, cz: 0 };
    chunk::clear_blocks(c);
    chunk::fill_biomes(c, chunk::BIOME_PLAINS);
    chunk::set_block(c, 2, 0, 3, blocks::OBSIDIAN);
    var sub: u8[>..] = [];
    // section 4 = Y 0..15 (subchunk index 0)
    worldconvert::encode_bedrock_subchunk(c, 4, sub);
    assert(sub.len > 3 && sub[0] == 9 && sub[1] == 1 && sub[2] == 0);

    var c2 = chunk::Chunk { cx: 0, cz: 0 };
    assert(worldconvert::decode_bedrock_subchunk(sub, c2));
    assert(chunk::get_block(c2, 2, 0, 3) == blocks::OBSIDIAN);
}

fn main() {
    test_leveldb_key_encoding();
    test_leveldat_header_and_cross_edition_meta();
    test_subchunk_v9_roundtrip();
    print("[PASS] test_area12_ws5_bedrock_save (3 suites)\n");
}
