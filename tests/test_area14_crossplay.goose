// Standalone Area 14 crossplay & version migration tests:
// Verifies Java 26.3 (777) + Bedrock 26.66 (2225) version matrix, Bedrock 2225 FFI LUTs,
// core runtime ID constants, wire asset payloads, and skinbridge normalization.
import std;
import binary;
import lw from "../src";
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.protocol.codec;
import lw.protocol.blockconv;
import lw.protocol.skinbridge;
import lw.protocol.crossplay;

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

    // Legacy 64x32 -> 64x64 UV upgrade: Right Leg (4,20) -> Left Leg (20,52),
    // Right Arm (44,20) -> Left Arm (36,52), overlay (0,40) stays transparent (alpha 0).
    var leg32: u8[>..] = [];
    for _ in 64 * 32 {
        leg32.push(10);
        leg32.push(20);
        leg32.push(30);
        leg32.push(255);
    }
    let rl_idx = ((20 as i64) * 64 + 4) * 4;
    leg32[rl_idx] = 211;
    leg32[rl_idx + 1] = 222;
    leg32[rl_idx + 2] = 233;
    let ra_idx = ((20 as i64) * 64 + 44) * 4;
    leg32[ra_idx] = 111;
    leg32[ra_idx + 1] = 122;
    leg32[ra_idx + 2] = 133;
    var out32: u8[>..] = [];
    assert(skinbridge::compress_bedrock_skin_rgba(leg32, 64, 32, out32));
    assert(out32.len == skinbridge::JAVA_SKIN_BYTES);
    let ll_idx = ((52 as i64) * 64 + 20) * 4;
    assert(out32[ll_idx] == 211 && out32[ll_idx + 1] == 222 && out32[ll_idx + 2] == 233 && out32[ll_idx + 3] == 255);
    let la_idx = ((52 as i64) * 64 + 36) * 4;
    assert(out32[la_idx] == 111 && out32[la_idx + 1] == 122 && out32[la_idx + 2] == 133 && out32[la_idx + 3] == 255);
    let ov_idx = ((40 as i64) * 64 + 0) * 4 + 3;
    assert(out32[ov_idx] == 0);

    // Oversized dimensions (>1024) rejected cleanly
    var dummy: u8[>..] = [];
    assert(!skinbridge::compress_bedrock_skin_rgba(src, 2048, 2048, dummy));

    // MineSkin v2 JSON fallback parsing & arm size helper
    assert(skinbridge::bedrock_skin_arm_size(true) == "slim");
    assert(skinbridge::bedrock_skin_arm_size(false) == "wide");
    var mv_val: u8[>..] = [];
    var mv_sig: u8[>..] = [];
    let v2_json = "{\"skin\":{\"texture\":{\"data\":{\"value\":\"V2VAL\",\"signature\":\"V2SIG\"}}}}";
    assert(skinbridge::parse_mineskin_texture_json(v2_json, mv_val, mv_sig));
    assert(mv_val == "V2VAL" && mv_sig == "V2SIG");
}

fn test_xt4_chat_formatting_scoreboard_and_bossbar_wire() {
    // 1. Java <-> Bedrock color & section code translation
    assert(crossplay::java_color_to_bedrock_code("yellow") == "\xC2\xA7e");
    assert(crossplay::java_color_to_bedrock_code("red") == "\xC2\xA7c");
    assert(crossplay::java_color_to_bedrock_code("white") == "\xC2\xA7f");
    assert(crossplay::bedrock_code_to_java_color('e') == "yellow");
    assert(crossplay::bedrock_code_to_java_color('c') == "red");
    var stripped: u8[>..] = [];
    crossplay::strip_section_codes("\xC2\xA7eHello \xC2\xA7lWorld", stripped);
    assert(stripped == "Hello World");

    // 2. Scoreboard slot mapping & wire codecs (Java 108/100/112/80 <-> Bedrock 107/106/108)
    assert(crossplay::java_slot_to_bedrock_slot(0) == "list");
    assert(crossplay::java_slot_to_bedrock_slot(1) == "sidebar");
    assert(crossplay::java_slot_to_bedrock_slot(2) == "belowname");
    assert(crossplay::bedrock_slot_to_java_slot("sidebar") == 1);
    assert(crossplay::bedrock_slot_to_java_slot("belowname") == 2);

    var j_obj: u8[>..] = [];
    crossplay::encode_java_set_objective(j_obj, "kills", 0, "Top Kills", 0);
    let jolen, jon0, jook0 = codec::read_i32(j_obj, 0);
    assert(jook0 && jon0 + jolen == j_obj.len);
    let jopid, jon1, jook1 = codec::read_i32(j_obj, jon0);
    assert(jook1 && jopid == crossplay::JAVA_CB_PLAY_SET_OBJECTIVE);
    let joname, jon2, jook2 = codec::read_string(j_obj, jon0 + jon1, 64);
    assert(jook2 && joname == "kills" && j_obj[jon0 + jon1 + jon2] == 0);

    var j_disp: u8[>..] = [];
    crossplay::encode_java_set_display_objective(j_disp, 1, "kills");
    let jdlen, jdn0, jdok0 = codec::read_i32(j_disp, 0);
    assert(jdok0 && jdn0 + jdlen == j_disp.len);
    let jdpid, jdn1, jdok1 = codec::read_i32(j_disp, jdn0);
    let jdslot, jdn2, jdok2 = codec::read_i32(j_disp, jdn0 + jdn1);
    let jdname, _, jdok3 = codec::read_string(j_disp, jdn0 + jdn1 + jdn2, 64);
    assert(jdok1 && jdok2 && jdok3 && jdpid == crossplay::JAVA_CB_PLAY_SET_DISPLAY_OBJECTIVE && jdslot == 1 && jdname == "kills");

    var j_sc: u8[>..] = [];
    crossplay::encode_java_set_score(j_sc, "Steve", "kills", 42);
    let jslen, jsn0, jsok0 = codec::read_i32(j_sc, 0);
    assert(jsok0 && jsn0 + jslen == j_sc.len);
    let jspid, _, jsok1 = codec::read_i32(j_sc, jsn0);
    assert(jsok1 && jspid == crossplay::JAVA_CB_PLAY_SET_SCORE);

    var j_rst: u8[>..] = [];
    crossplay::encode_java_reset_score(j_rst, "Steve", "kills");
    let jrlen, jrn0, jrok0 = codec::read_i32(j_rst, 0);
    assert(jrok0 && jrn0 + jrlen == j_rst.len);
    let jrpid, _, jrok1 = codec::read_i32(j_rst, jrn0);
    assert(jrok1 && jrpid == crossplay::JAVA_CB_PLAY_RESET_SCORE);

    var b_disp: u8[>..] = [];
    crossplay::encode_bedrock_set_display_objective(b_disp, "sidebar", "kills", "Top Kills", 1);
    assert(b_disp.len > 10 && b_disp[0] == 0xFE);

    var b_rem: u8[>..] = [];
    crossplay::encode_bedrock_remove_objective(b_rem, "kills");
    assert(b_rem.len > 5 && b_rem[0] == 0xFE);

    var b_sc: u8[>..] = [];
    crossplay::encode_bedrock_set_score_fake_player(b_sc, 1001, "kills", "Steve", 42);
    assert(b_sc.len > 10 && b_sc[0] == 0xFE);

    // 3. Bossbar color translation (Java White=6 -> Bedrock WHITE=7) & wire codecs (Java 9 <-> Bedrock 74)
    assert(crossplay::java_boss_color_to_bedrock(0) == 0);
    assert(crossplay::java_boss_color_to_bedrock(5) == 5);
    assert(crossplay::java_boss_color_to_bedrock(6) == 7); // Java WHITE(6) -> Bedrock WHITE(7)
    assert(crossplay::bedrock_boss_color_to_java(7) == 6);
    assert(crossplay::bedrock_boss_color_to_java(6) == 5); // Bedrock REBECCA_PURPLE(6) -> Java PURPLE(5)

    var boss_uuid: u8[16]  = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
    var j_boss:    u8[>..] = [];
    crossplay::encode_java_boss_add(j_boss, boss_uuid, "Ender Dragon", 0.75, 6, 0, 0);
    let jblen, jbn0, jbok0 = codec::read_i32(j_boss, 0);
    assert(jbok0 && jbn0 + jblen == j_boss.len);
    let jbpid, jbn1, jbok1 = codec::read_i32(j_boss, jbn0);
    assert(jbok1 && jbpid == crossplay::JAVA_CB_PLAY_BOSS_EVENT);
    assert(j_boss[jbn0 + jbn1] == 1 && j_boss[jbn0 + jbn1 + 15] == 16);

    var b_boss: u8[>..] = [];
    crossplay::encode_bedrock_boss_event(b_boss, 999, 0, "Ender Dragon", 0.75, 7, 0);
    assert(b_boss.len > 15 && b_boss[0] == 0xFE);
}

fn main() {
    test_version_matrix_26_3_and_26_66();
    test_blockconv_2225_rids_and_assets();
    test_skinbridge_normalization();
    test_xt4_chat_formatting_scoreboard_and_bossbar_wire();
    print("[PASS] test_area14_crossplay");
}
