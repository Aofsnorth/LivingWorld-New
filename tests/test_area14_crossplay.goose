// Standalone Area 14 crossplay & version migration tests:
// Verifies Java 26.3 (777) + Bedrock 26.66 (2225) version matrix, Bedrock 2225 FFI LUTs,
// core runtime ID constants, wire asset payloads, and skinbridge normalization.
import std;
import lw from "../src";
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.protocol.blockconv;
import lw.protocol.skinbridge;

fn test_version_matrix_26_3_and_26_66() {
    version::reset_versions();
    let cur = version::current();
    assert(cur.label == "26.3/26.66");
    assert(cur.java_protocol == 777);
    assert(cur.java_builds == "26.3");
    assert(cur.bedrock_protocol == 2225);
    assert(cur.bedrock_builds == "26.66");
    assert(cur.changelog_url == "https://github.com/Aofsnorth/LivingWorld-New/releases/tag/v26.3-26.66");

    let jv, jok = version::resolve(version::Edition.Java, 777);
    assert(jok && jv.label == "26.3/26.66");
    let _, jold_ok = version::resolve(version::Edition.Java, 776);
    assert(!jold_ok);

    let bv, bok = version::resolve(version::Edition.Bedrock, 2225);
    assert(bok && bv.label == "26.3/26.66");
    let _, bold_ok = version::resolve(version::Edition.Bedrock, 2193);
    assert(!bold_ok);

    var jbuilds: u8[..32][>..] = [];
    version::sorted_builds(version::Edition.Java, jbuilds);
    assert(jbuilds.len == 1 && jbuilds[0] == "26.3");

    var bbuilds: u8[..32][>..] = [];
    version::sorted_builds(version::Edition.Bedrock, bbuilds);
    assert(bbuilds.len == 1 && bbuilds[0] == "26.66");
}

fn test_blockconv_2225_rids_and_assets() {
    assert(blockconv::air_rid() == blockconv::BR_AIR);
    assert(blockconv::BR_AIR == 18894);
    assert(blockconv::still_water_rid() == blockconv::BR_WATER);
    assert(blockconv::BR_WATER == 14122);
    assert(blockconv::bedrock_rid_count() > 20000);

    // Verify core canonical -> Bedrock 2225 runtime IDs match exact FNV-sorted values.
    assert(blockconv::canonical_to_bedrock(blocks::AIR) == blockconv::BR_AIR);
    assert(blockconv::canonical_to_bedrock(blocks::STONE) == blockconv::BR_STONE);
    assert(blockconv::canonical_to_bedrock(blocks::GRASS_BLOCK) == blockconv::BR_GRASS_BLOCK);
    assert(blockconv::canonical_to_bedrock(blocks::DIRT) == blockconv::BR_DIRT);
    assert(blockconv::canonical_to_bedrock(blocks::COBBLESTONE) == blockconv::BR_COBBLESTONE);
    assert(blockconv::canonical_to_bedrock(blocks::BEDROCK) == blockconv::BR_BEDROCK);
    assert(blockconv::canonical_to_bedrock(blocks::OBSIDIAN) == blockconv::BR_OBSIDIAN);
    assert(blockconv::canonical_to_bedrock(blocks::DEEPSLATE) == blockconv::BR_DEEPSLATE);
    assert(blockconv::canonical_to_bedrock(blocks::TNT) == blockconv::BR_TNT);

    // Reverse lookup Bedrock 2225 -> Canonical Java 26.3.
    assert(blockconv::bedrock_to_canonical(blockconv::BR_AIR) == blocks::AIR);
    assert(blockconv::bedrock_to_canonical(blockconv::BR_STONE) == blocks::STONE);
    assert(blockconv::bedrock_to_canonical(blockconv::BR_DIRT) == blocks::DIRT);
    assert(blockconv::bedrock_to_canonical(blockconv::BR_BEDROCK) == blocks::BEDROCK);
    assert(blockconv::bedrock_blocks_light(blockconv::BR_STONE));
    assert(!blockconv::bedrock_blocks_light(blockconv::BR_AIR));

    // Pre-encoded Protocol 2225 wire assets.
    var cb: u8[>..] = [];
    blockconv::append_custom_blocks(cb);
    assert(cb.len == blockconv::custom_blocks_len() && cb.len > 0);

    var ir: u8[>..] = [];
    blockconv::append_item_registry(ir);
    assert(ir.len == blockconv::item_registry_len() && ir.len > 0);

    var sg: u8[>..] = [];
    blockconv::append_skin_geometry(sg);
    assert(sg.len == blockconv::skin_geometry_len() && sg.len > 0);

    var srp: u8[>..] = [];
    blockconv::append_skin_resource_patch(srp);
    assert(srp.len == blockconv::skin_resource_patch_len() && srp.len > 0);

    // Item mapping roundtrip.
    let stone_br = blockconv::java_item_to_bedrock(item::ITEM_STONE);
    assert(stone_br != 0);
    assert(blockconv::bedrock_item_to_java(stone_br) == item::ITEM_STONE);
}

fn test_skinbridge_normalization() {
    assert(skinbridge::is_base_layer_uv(10, 4));
    var src: u8[>..] = [];
    for _ in 64 * 64 {
        src.push(100);
        src.push(150);
        src.push(200);
        src.push(0);
    }
    var out: u8[>..] = [];
    assert(skinbridge::compress_bedrock_skin_rgba(src, 64, 64, out));
    assert(out.len == skinbridge::JAVA_SKIN_BYTES);
    // Head base pixel (10, 4) must be sanitized to opaque alpha 255.
    let head_idx = ((4 as i64) * 64 + 10) * 4 + 3;
    assert(out[head_idx] == 255);
}

fn main() {
    test_version_matrix_26_3_and_26_66();
    test_blockconv_2225_rids_and_assets();
    test_skinbridge_normalization();
    print("[PASS] test_area14_crossplay");
}
