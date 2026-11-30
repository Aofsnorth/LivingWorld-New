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

fn test_xt1_exhaustive_block_and_item_lut_parity() {
    // 1. Exhaustive 35,723-state Java 26.3 -> Bedrock 26.66 (Protocol 2225) block LUT scan:
    //    - Zero out-of-bounds Bedrock RIDs (< 23960).
    //    - Only minecraft:stone (1) and genuinely Java-only test_block (4) + test_instance_block (1)
    //      may map to BR_STONE (3317) -> total <= 6 states (previously 930 states!).
    let state_cnt = blocks::state_count();
    let rid_cnt = blockconv::bedrock_rid_count() as u32;
    assert(state_cnt == 35723 && rid_cnt == 23960);
    var stone_hits: i32 = 0;
    for st in state_cnt {
        let rid = blockconv::canonical_to_bedrock(st as u16);
        assert(rid < rid_cnt);
        if rid == blockconv::BR_STONE {
            stone_hits++;
        }
    }
    assert(stone_hits <= 6);

    // 2. Spot-check exact property-preserving block mappings for previously-fallback families:
    //    cobblestone_stairs -> stone_stairs (7090..7129)
    let cob_n_bot = blocks::id_by_state_str("minecraft:cobblestone_stairs[facing=north,half=bottom,shape=straight,waterlogged=false]") as u16;
    assert(blockconv::canonical_to_bedrock(cob_n_bot) == 7093);
    assert(blockconv::bedrock_to_canonical(7093) == cob_n_bot);
    //    stone_slab -> normal_stone_slab (9745 bottom, 9746 top) / normal_stone_double_slab (10435)
    let slab_bot = blocks::id_by_state_str("minecraft:stone_slab[type=bottom,waterlogged=false]") as u16;
    let slab_top = blocks::id_by_state_str("minecraft:stone_slab[type=top,waterlogged=false]") as u16;
    let slab_dbl = blocks::id_by_state_str("minecraft:stone_slab[type=double,waterlogged=false]") as u16;
    assert(blockconv::canonical_to_bedrock(slab_bot) == 9745);
    assert(blockconv::canonical_to_bedrock(slab_top) == 9746);
    assert(blockconv::canonical_to_bedrock(slab_dbl) == 10435);
    assert(blockconv::bedrock_to_canonical(9745) == slab_bot);
    assert(blockconv::bedrock_to_canonical(9746) == slab_top);
    assert(blockconv::bedrock_to_canonical(10435) == slab_dbl);
    //    rooted_dirt <-> dirt_with_roots (13453), frogspawn <-> frog_spawn (10617), shulker_box <-> undyed_shulker_box (7059)
    let rd = blocks::id_by_state_str("minecraft:rooted_dirt") as u16;
    let fs = blocks::id_by_state_str("minecraft:frogspawn") as u16;
    let sb = blocks::id_by_state_str("minecraft:shulker_box[facing=up]") as u16;
    assert(blockconv::canonical_to_bedrock(rd) == 13453 && blockconv::bedrock_to_canonical(13453) == rd);
    assert(blockconv::canonical_to_bedrock(fs) == 10617 && blockconv::bedrock_to_canonical(10617) == fs);
    assert(blockconv::canonical_to_bedrock(sb) == 7059);
    //    light[level=15] -> light_block_15 (18521), light[level=0] -> light_block_0 (3272)
    let l0 = blocks::id_by_state_str("minecraft:light[level=0,waterlogged=false]") as u16;
    let l15 = blocks::id_by_state_str("minecraft:light[level=15,waterlogged=false]") as u16;
    assert(blockconv::canonical_to_bedrock(l0) == 3272 && blockconv::bedrock_to_canonical(3272) == l0);
    assert(blockconv::canonical_to_bedrock(l15) == 18521 && blockconv::bedrock_to_canonical(18521) == l15);
    //    cauldrons: water(1..3), lava, powder_snow(1..3)
    let wc3 = blocks::id_by_state_str("minecraft:water_cauldron[level=3]") as u16;
    let lc = blocks::id_by_state_str("minecraft:lava_cauldron") as u16;
    let psc3 = blocks::id_by_state_str("minecraft:powder_snow_cauldron[level=3]") as u16;
    assert(blockconv::canonical_to_bedrock(wc3) == 21774);
    assert(blockconv::canonical_to_bedrock(lc) == 21781);
    assert(blockconv::canonical_to_bedrock(psc3) == 21788);

    // 3. Exhaustive 23,960-RID Bedrock 26.66 -> Java 26.3 scan: zero OOB Java states.
    for rid in rid_cnt {
        let jst = blockconv::bedrock_to_canonical(rid);
        assert(jst < state_cnt);
    }

    // 4. Exhaustive 1,658-item Java 26.3 <-> Bedrock 26.66 item runtime ID parity:
    //    - Fix duplicate collisions: snow (78 snow_layer) vs snow_block (80 snow);
    //      nether_bricks (112 nether_brick block) vs nether_brick (533 netherbrick item).
    let id_snow = item::id_by_name("minecraft:snow");
    let id_snow_blk = item::id_by_name("minecraft:snow_block");
    let id_nbricks = item::id_by_name("minecraft:nether_bricks");
    let id_nbrick = item::id_by_name("minecraft:nether_brick");
    assert(blockconv::java_item_to_bedrock(id_snow) == 78 && blockconv::bedrock_item_to_java(78) == id_snow);
    assert(blockconv::java_item_to_bedrock(id_snow_blk) == 80 && blockconv::bedrock_item_to_java(80) == id_snow_blk);
    assert(blockconv::java_item_to_bedrock(id_nbricks) == 112 && blockconv::bedrock_item_to_java(112) == id_nbricks);
    assert(blockconv::java_item_to_bedrock(id_nbrick) == 533 && blockconv::bedrock_item_to_java(533) == id_nbrick);

    //    - Previously-unmapped Bedrock-present Java items now map to exact Bedrock 2225 item RIDs:
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:rooted_dirt")) == -318);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:flowering_azalea_leaves")) == -325);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:small_dripleaf")) == -336);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:stone_slab")) == -899);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:cobblestone_stairs")) == 67);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:prismarine_brick_stairs")) == -4);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:light_gray_glazed_terracotta")) == 228);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:end_stone_brick_stairs")) == -178);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:red_bed")) == 421);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:white_banner")) == 577);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:item_frame")) == 524);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:glow_item_frame")) == 638);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:map")) == 526);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:zombified_piglin_spawn_egg")) == 452);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:frogspawn")) == -468);
    assert(blockconv::java_item_to_bedrock(item::id_by_name("minecraft:buried_treasure_map")) == 423);

    //    - Reverse roundtrip for key newly-mapped 1:1 items:
    assert(blockconv::bedrock_item_to_java(-318) == item::id_by_name("minecraft:rooted_dirt"));
    assert(blockconv::bedrock_item_to_java(67) == item::id_by_name("minecraft:cobblestone_stairs"));
    assert(blockconv::bedrock_item_to_java(228) == item::id_by_name("minecraft:light_gray_glazed_terracotta"));
    assert(blockconv::bedrock_item_to_java(524) == item::id_by_name("minecraft:item_frame"));
    assert(blockconv::bedrock_item_to_java(638) == item::id_by_name("minecraft:glow_item_frame"));
    assert(blockconv::bedrock_item_to_java(-468) == item::id_by_name("minecraft:frogspawn"));

    //    - Count unmapped non-AIR items across all 1,658 Java items: <= 2 (test_block & test_instance_block only).
    var unmapped_items: i32 = 0;
    for jid in 1..1658 {
        if blockconv::java_item_to_bedrock(jid as u16) == 0 {
            unmapped_items++;
        }
    }
    assert(unmapped_items <= 2);
}

fn main() {
    test_version_matrix_26_3_and_26_66();
    test_blockconv_2225_rids_and_assets();
    test_skinbridge_normalization();
    test_xt1_exhaustive_block_and_item_lut_parity();
    print("[PASS] test_area14_crossplay");
}
