// Standalone Area 14 crossplay & version migration tests:
// Verifies Java 26.3 (777) + Bedrock 26.66 (2225) version matrix, Bedrock 2225 FFI LUTs,
// core runtime ID constants, wire asset payloads, and skinbridge normalization.
import std;
import binary;
import lw from "../src";
import lw.core.auth;
import lw.core.net;
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.world.world;
import lw.entity.drops;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.vehicle.minecart;
import lw.command.handlers.player_meta;
import lw.command.handlers.world_blocks;
import lw.protocol.codec;
import lw.protocol.blockconv;
import lw.protocol.skinbridge;
import lw.protocol.java;
import lw.protocol.java_packets;
import lw.protocol.java_packets.damage_feedback;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;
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

    // Default Steve (slim=false) and Alex (slim=true) skins must have 100% opaque pixels across all 6 body parts.
    var steve: u8[>..] = [];
    var alex:  u8[>..] = [];
    skinbridge::generate_default_skin_rgba(false, steve);
    skinbridge::generate_default_skin_rgba(true, alex);
    assert(steve.len == skinbridge::JAVA_SKIN_BYTES && alex.len == skinbridge::JAVA_SKIN_BYTES);
    var base_px: i32 = 0;
    for y in 64 {
        for x in 64 {
            if skinbridge::is_base_layer_uv(x as i32, y as i32) {
                let a_idx = (y * 64 + x) * 4 + 3;
                assert(steve[a_idx] == 255 && alex[a_idx] == 255);
                base_px++;
            }
        }
    }
    assert(base_px > 1600);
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

fn xt2_unwrap_bedrock_body(batch: const u8[:], expected_pk: i32, out_body: u8[>..]&) {
    out_body.clear();
    var inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(batch, inner));
    let pk_id, off, blen, _, ok = bedrock_packets::unwrap_game_batch_at(inner, 0);
    assert(ok && pk_id == expected_pk && blen > 0);
    out_body.append(inner[off..off + blen]);
}

fn xt2_read_java_packet_id(wire: const u8[:], at: i64) -> i32, i64, i64, bool {
    let plen, n1, ok1 = codec::read_i32(wire, at);
    if !ok1 || plen <= 0 || at + n1 + plen > wire.len { return 0, 0, at, false; }
    let pid, n2, ok2 = codec::read_i32(wire, at + n1);
    if !ok2 { return 0, 0, at, false; }
    return pid, at + n1 + n2, at + n1 + plen, true;
}

fn test_xt2_player_metadata_and_poses() {
    assert(crossplay::translate_player_pose_java(false, false) == java_packets::POSE_STANDING);
    assert(crossplay::translate_player_pose_java(true, false) == java_packets::POSE_CROUCHING);
    assert(crossplay::translate_player_pose_java(false, true) == java_packets::POSE_SWIMMING);
    assert(crossplay::translate_player_pose_java(true, true) == java_packets::POSE_SWIMMING);

    assert(crossplay::translate_player_height_bedrock(false, false) == 1.8);
    assert(crossplay::translate_player_height_bedrock(true, false) == 1.5);
    assert(crossplay::translate_player_height_bedrock(false, true) == 0.6);

    var p = player::Player {
        entity_id:  42,
        sneaking:   true,
        sprinting:  false,
        swimming:   false,
        on_fire:    true,
        breathing:  true,
        air_supply: 240,
        health:     16.5,
    };
    var jwire: u8[>..] = [];
    var bwire: u8[>..] = [];
    crossplay::encode_player_metadata_crossplay(jwire, bwire, p, 100);

    // Verify Java SetEntityData packet ID and entity ID
    let jpid, jbody, jnext, jok = xt2_read_java_packet_id(jwire, 0);
    assert(jok && jpid == java_packets::CB_PLAY_ENTITY_META && jnext == jwire.len);
    let jeid, _, ok_je = codec::read_i32(jwire, jbody);
    assert(ok_je && jeid == 42);

    // Verify Bedrock SetActorData (0x27) runtime ID and flags bitmask (OnFire=0, Sneaking=1, Breathing=35, HasCollision=48, HasGravity=49)
    var bbody: u8[>..] = [];
    xt2_unwrap_bedrock_body(bwire, bedrock_packets::PK_SET_ACTOR_DATA, bbody);
    let brid, n0, ok_br = codec::read_i64(bbody, 0);
    assert(ok_br && brid == 42);
    let cnt, n1, ok_cnt = codec::read_i32(bbody, n0);
    assert(ok_cnt && cnt == 6);
    var boff = n0 + n1;
    let k0, nk0, okk0 = codec::read_i32(bbody, boff);
    boff += nk0;
    let t0, nt0, okt0 = codec::read_i32(bbody, boff);
    boff += nt0 + 1; // cereal type + legacyType byte
    let flags, _, okf = codec::read_zigzag64(bbody, boff);
    assert(okk0 && okt0 && okf && k0 == 0 && t0 == 7);
    let one: i64 = 1;
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_ON_FIRE)) != 0);
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_SNEAKING)) != 0);
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_SWIMMING)) == 0);
}

fn test_xt2_mob_effects_and_attributes() {
    // Java 0-based -> Bedrock 1-based mapping (including Java-only gaps & shifted high IDs)
    assert(crossplay::java_effect_to_bedrock(0) == 1);   // speed -> 1
    assert(crossplay::java_effect_to_bedrock(9) == 10);  // regeneration -> 10
    assert(crossplay::java_effect_to_bedrock(18) == 19); // poison -> 19
    assert(crossplay::java_effect_to_bedrock(22) == 23); // saturation -> 23
    assert(crossplay::java_effect_to_bedrock(23) == 0);  // glowing -> unsupported on Bedrock
    assert(crossplay::java_effect_to_bedrock(24) == 24); // levitation -> 24
    assert(crossplay::java_effect_to_bedrock(25) == 0);  // luck -> unsupported
    assert(crossplay::java_effect_to_bedrock(26) == 0);  // unluck -> unsupported
    assert(crossplay::java_effect_to_bedrock(27) == 27); // slow_falling -> 27
    assert(crossplay::java_effect_to_bedrock(28) == 26); // conduit_power -> 26
    assert(crossplay::java_effect_to_bedrock(29) == 0);  // dolphins_grace -> unsupported
    assert(crossplay::java_effect_to_bedrock(30) == 28); // bad_omen -> 28
    assert(crossplay::java_effect_to_bedrock(31) == 29); // hero_of_the_village -> 29
    assert(crossplay::java_effect_to_bedrock(32) == 30); // darkness -> 30

    // Wire-level MobEffect crossplay encoding (Add + Remove)
    var jadd: u8[>..] = [];
    var badd: u8[>..] = [];
    crossplay::encode_mob_effect_crossplay(jadd, badd, 55, 9, 1, 200, 0x02, 77);
    let jpid, _, jend, jok = xt2_read_java_packet_id(jadd, 0);
    assert(jok && jpid == java_packets::CB_PLAY_UPDATE_MOB_EFFECT && jend == jadd.len);
    var bbody: u8[>..] = [];
    xt2_unwrap_bedrock_body(badd, bedrock_packets::PK_MOB_EFFECT, bbody);
    let brid, n0, ok0 = codec::read_i64(bbody, 0);
    assert(ok0 && brid == 55 && bbody[n0] == 1); // Operation = 1 (Add)
    let beff, n1, ok1 = codec::read_zigzag32(bbody, n0 + 1);
    let bamp, _, ok2 = codec::read_zigzag32(bbody, n0 + 1 + n1);
    assert(ok1 && ok2 && beff == 10 && bamp == 1);

    var jrem: u8[>..] = [];
    var brem: u8[>..] = [];
    crossplay::encode_remove_mob_effect_crossplay(jrem, brem, 55, 9, 78);
    let jrpid, _, jrend, jrok = xt2_read_java_packet_id(jrem, 0);
    assert(jrok && jrpid == java_packets::CB_PLAY_REMOVE_MOB_EFFECT && jrend == jrem.len);
    var rbbody: u8[>..] = [];
    xt2_unwrap_bedrock_body(brem, bedrock_packets::PK_MOB_EFFECT, rbbody);
    let rrid, rn0, rok0 = codec::read_i64(rbbody, 0);
    assert(rok0 && rrid == 55 && rbbody[rn0] == 3); // Operation = 3 (Remove)
}

fn test_xt2_motion_combat_and_vehicles() {
    // 1. Symmetric entity motion (Java SetEntityMotion + Bedrock SetActorMotion)
    var jmot: u8[>..] = [];
    var bmot: u8[>..] = [];
    crossplay::encode_entity_motion_crossplay(jmot, bmot, 77, 0.25, 0.5, -0.25, 90);
    let jmpid, _, jmend, jmok = xt2_read_java_packet_id(jmot, 0);
    assert(jmok && jmpid == java_packets::CB_PLAY_SET_ENTITY_MOTION && jmend == jmot.len);
    var bmot_body: u8[>..] = [];
    xt2_unwrap_bedrock_body(bmot, bedrock_packets::PK_SET_ACTOR_MOTION, bmot_body);
    let mrid, mn0, mok0 = codec::read_i64(bmot_body, 0);
    let mvx, okx = binary::read_f32le(bmot_body, mn0);
    let mvy, oky = binary::read_f32le(bmot_body, mn0 + 4);
    let mvz, okz = binary::read_f32le(bmot_body, mn0 + 8);
    let mtk, mn1, okt = codec::read_i64(bmot_body, mn0 + 12);
    assert(mok0 && okx && oky && okz && okt && mrid == 77 && mvx == 0.25 && mvy == 0.5 && mvz == -0.25 && mtk == 90 && mn0 + 12 + mn1 == bmot_body.len);

    // 2. Symmetric combat feedback (Hurt + Crit + Death)
    var jcmb: u8[>..] = [];
    var bcmb: u8[>..] = [];
    crossplay::encode_combat_feedback_crossplay(jcmb, bcmb, 88, 90.0, true, true);
    let p1, _, n1, ok1 = xt2_read_java_packet_id(jcmb, 0);
    let p2, _, n2, ok2 = xt2_read_java_packet_id(jcmb, n1);
    let p3, _, n3, ok3 = xt2_read_java_packet_id(jcmb, n2);
    assert(ok1 && ok2 && ok3 && p1 == java_packets::CB_PLAY_HURT_ANIM && p2 == java_packets::CB_PLAY_ENTITY_EVENT && p3 == java_packets::CB_PLAY_ANIMATE && n3 == jcmb.len);
    assert(bcmb.len > 0);

    // 3. Symmetric vehicle mount & dismount (Java SetPassengers + Bedrock SetActorLink)
    var jmnt: u8[>..] = [];
    var bmnt: u8[>..] = [];
    crossplay::encode_vehicle_link_crossplay(jmnt, bmnt, 500, 42, true);
    let vpid, _, vend, vok = xt2_read_java_packet_id(jmnt, 0);
    assert(vok && vpid == java_packets::CB_PLAY_SET_PASSENGERS && vend == jmnt.len);
    var bmnt_body: u8[>..] = [];
    xt2_unwrap_bedrock_body(bmnt, bedrock_packets::PK_SET_ACTOR_LINK, bmnt_body);
    let vid, vn0, vok0 = codec::read_zigzag64(bmnt_body, 0);
    let rid, vn1, vok1 = codec::read_zigzag64(bmnt_body, vn0);
    assert(vok0 && vok1 && vid == 500 && rid == 42 && bmnt_body[vn0 + vn1] == 1); // link_type=1 (Rider)

    var jdis: u8[>..] = [];
    var bdis: u8[>..] = [];
    crossplay::encode_vehicle_link_crossplay(jdis, bdis, 500, 42, false);
    var bdis_body: u8[>..] = [];
    xt2_unwrap_bedrock_body(bdis, bedrock_packets::PK_SET_ACTOR_LINK, bdis_body);
    let dvid, dn0, dok0 = codec::read_zigzag64(bdis_body, 0);
    let drid, dn1, dok1 = codec::read_zigzag64(bdis_body, dn0);
    assert(dok0 && dok1 && dvid == 500 && drid == 42 && bdis_body[dn0 + dn1] == 0); // link_type=0 (Remove)
}

fn test_xt3_inventory_ui_translation() {
    // 1. Window type translation: Java 26.3 (minecraft:menu) <-> Bedrock 26.66 (ContainerType.json)
    assert(crossplay::java_menu_to_bedrock_container_type(2) == 0);   // generic_9x3 -> CONTAINER
    assert(crossplay::java_menu_to_bedrock_container_type(20) == 0);  // shulker_box -> CONTAINER
    assert(crossplay::java_menu_to_bedrock_container_type(12) == 1);  // crafting -> WORKBENCH
    assert(crossplay::java_menu_to_bedrock_container_type(14) == 2);  // furnace -> FURNACE
    assert(crossplay::java_menu_to_bedrock_container_type(13) == 3);  // enchantment -> ENCHANTMENT
    assert(crossplay::java_menu_to_bedrock_container_type(11) == 4);  // brewing_stand -> BREWING_STAND
    assert(crossplay::java_menu_to_bedrock_container_type(8) == 5);   // anvil -> ANVIL
    assert(crossplay::java_menu_to_bedrock_container_type(16) == 8);  // hopper -> HOPPER
    assert(crossplay::java_menu_to_bedrock_container_type(9) == 13);  // beacon -> BEACON
    assert(crossplay::java_menu_to_bedrock_container_type(19) == 15); // merchant -> TRADE
    assert(crossplay::java_menu_to_bedrock_container_type(18) == 24); // loom -> LOOM
    assert(crossplay::java_menu_to_bedrock_container_type(17) == 25); // lectern -> LECTERN
    assert(crossplay::java_menu_to_bedrock_container_type(15) == 26); // grindstone -> GRINDSTONE
    assert(crossplay::java_menu_to_bedrock_container_type(10) == 27); // blast_furnace -> BLAST_FURNACE
    assert(crossplay::java_menu_to_bedrock_container_type(22) == 28); // smoker -> SMOKER
    assert(crossplay::java_menu_to_bedrock_container_type(24) == 29); // stonecutter -> STONECUTTER
    assert(crossplay::java_menu_to_bedrock_container_type(23) == 30); // cartography_table -> CARTOGRAPHY (30, not 25)
    assert(crossplay::java_menu_to_bedrock_container_type(21) == 33); // smithing -> SMITHING_TABLE
    assert(crossplay::java_menu_to_bedrock_container_type(7) == 36);  // crafter_3x3 -> CRAFTER
    assert(crossplay::bedrock_container_type_to_java_menu(30) == 23); // CARTOGRAPHY -> cartography_table
    assert(crossplay::bedrock_container_type_to_java_menu(25) == 17); // LECTERN -> lectern
    assert(crossplay::bedrock_container_type_to_java_menu(5) == 8);   // ANVIL -> anvil

    // 2. Furnace ContainerSetData property ID translation (Java 0/1/2/3 <-> Bedrock 1/2/0)
    assert(crossplay::java_furnace_prop_to_bedrock(0) == 1); // burn_ticks -> LitTime
    assert(crossplay::java_furnace_prop_to_bedrock(1) == 2); // burn_max -> LitDuration
    assert(crossplay::java_furnace_prop_to_bedrock(2) == 0); // cook_ticks -> TickCount
    assert(crossplay::java_furnace_prop_to_bedrock(3) == -1);
    assert(crossplay::bedrock_furnace_prop_to_java(0) == 2);
    assert(crossplay::bedrock_furnace_prop_to_java(1) == 0);
    assert(crossplay::bedrock_furnace_prop_to_java(2) == 1);

    // 3. Slot translation across Player, Chest, Crafting 3x3, Furnace, Enchanting, and Anvil UIs
    // Player inventory (menu -1): armor reversed, hotbar 36..44 -> 0..8, offhand 45 -> 0, 2x2 craft 1..4 -> 28..31
    let bc0, bs0, ok0 = crossplay::java_slot_to_bedrock(-1, 36);
    assert(ok0 && bc0 == 28 && bs0 == 0); // HotbarContainer(28), slot 0
    let bc1, bs1, ok1 = crossplay::java_slot_to_bedrock(-1, 5);
    assert(ok1 && bc1 == 6 && bs1 == 0);  // ArmorContainer(6), helmet slot 0
    let bc2, bs2, ok2 = crossplay::java_slot_to_bedrock(-1, 45);
    assert(ok2 && bc2 == 34 && bs2 == 0); // OffhandContainer(34), slot 0
    let bc3, bs3, ok3 = crossplay::java_slot_to_bedrock(-1, 1);
    assert(ok3 && bc3 == 13 && bs3 == 28); // CraftingInput(13), 2x2 slot 28

    // Crafting 3x3 (menu 12): output 0 -> CreatedOutput(60)/50, grid 1..9 -> CraftingInput(13)/32..40
    let cc0, cs0, cok0 = crossplay::java_slot_to_bedrock(12, 0);
    assert(cok0 && cc0 == 60 && cs0 == 50);
    let cc1, cs1, cok1 = crossplay::java_slot_to_bedrock(12, 9);
    assert(cok1 && cc1 == 13 && cs1 == 40);
    let jcs1, jok1 = crossplay::bedrock_slot_to_java(12, 13, 40);
    assert(jok1 && jcs1 == 9);

    // Enchanting Table (menu 13): slot 0 -> EnchantingInput(21)/14, slot 1 -> EnchantingMaterial(22)/15
    let ec0, es0, eok0 = crossplay::java_slot_to_bedrock(13, 0);
    assert(eok0 && ec0 == 21 && es0 == 14);
    let ec1, es1, eok1 = crossplay::java_slot_to_bedrock(13, 1);
    assert(eok1 && ec1 == 22 && es1 == 15);
    let jec1, jeok1 = crossplay::bedrock_slot_to_java(13, 22, 15);
    assert(jeok1 && jec1 == 1);

    // Anvil (menu 8): slot 0 -> AnvilInput(0)/1, slot 1 -> AnvilMaterial(1)/2, slot 2 -> CreatedOutput(60)/50
    let ac0, as0, aok0 = crossplay::java_slot_to_bedrock(8, 0);
    assert(aok0 && ac0 == 0 && as0 == 1);
    let ac1, as1, aok1 = crossplay::java_slot_to_bedrock(8, 1);
    assert(aok1 && ac1 == 1 && as1 == 2);
    let ac2, as2, aok2 = crossplay::java_slot_to_bedrock(8, 2);
    assert(aok2 && ac2 == 60 && as2 == 50);
    let jac1, jaok1 = crossplay::bedrock_slot_to_java(8, 1, 2);
    assert(jaok1 && jac1 == 1);

    // Furnace / Blast Furnace / Smoker (menus 14 / 10 / 22)
    let fc0, fs0, fok0 = crossplay::java_slot_to_bedrock(14, 0);
    assert(fok0 && fc0 == 25 && fs0 == 0); // FurnaceIngredient(25)
    let fc1, fs1, fok1 = crossplay::java_slot_to_bedrock(10, 0);
    assert(fok1 && fc1 == 45 && fs1 == 0); // BlastFurnaceIngredient(45)
    let fc2, fs2, fok2 = crossplay::java_slot_to_bedrock(22, 0);
    assert(fok2 && fc2 == 46 && fs2 == 0); // SmokerIngredient(46)
    let fc3, fs3, fok3 = crossplay::java_slot_to_bedrock(14, 1);
    assert(fok3 && fc3 == 24 && fs3 == 1); // FurnaceFuel(24)
    let fc4, fs4, fok4 = crossplay::java_slot_to_bedrock(14, 2);
    assert(fok4 && fc4 == 26 && fs4 == 2); // FurnaceResult(26)

    // Shulker Box (menu 20) -> ShulkerBoxContainer(30) per official v1.26.66 ContainerEnumName.json
    let sc0, ss0, sok0 = crossplay::java_slot_to_bedrock(20, 13);
    assert(sok0 && sc0 == 30 && ss0 == 13);
    let jsc0, jsok0 = crossplay::bedrock_slot_to_java(20, 30, 13);
    assert(jsok0 && jsc0 == 13);
}

fn test_s8_pl9_and_mob_metadata() {
    // 1. Java 26.3 & Bedrock 26.66 PL9 encoders
    var jbuf: u8[>..] = [];
    java_packets::encode_initialize_border(jbuf, 10.0, -20.0, 500.0, 8, 12);
    assert(jbuf.len > 30);
    var plen, vn, ok = codec::read_i32(jbuf, 0);
    assert(ok && plen > 0);
    let jid, _, ok2 = codec::read_i32(jbuf, vn);
    assert(ok2 && jid == java_packets::CB_PLAY_INITIALIZE_BORDER);

    jbuf.clear();
    java_packets::encode_clear_titles(jbuf, true);
    let _, vn2, ok3 = codec::read_i32(jbuf, 0);
    assert(ok3);
    let jid2, _, ok4 = codec::read_i32(jbuf, vn2);
    assert(ok4 && jid2 == java_packets::CB_PLAY_CLEAR_TITLES);

    jbuf.clear();
    java_packets::encode_stop_sound(jbuf, 0, "minecraft:music.game");
    let _, vn3, ok5 = codec::read_i32(jbuf, 0);
    assert(ok5);
    let jid3, _, ok6 = codec::read_i32(jbuf, vn3);
    assert(ok6 && jid3 == java_packets::CB_PLAY_STOP_SOUND);

    var bbuf: u8[>..] = [];
    bedrock_packets::encode_stop_sound(bbuf, "music.game", false);
    let bpk, _, _, bok = bedrock_packets::unwrap_game_batch(bbuf);
    assert(bok && bpk == bedrock_packets::PK_STOP_SOUND);

    // 2. XT2 ICR-1: Java mob metadata (on_fire + Creeper ignited)
    var m = mob::MobEntity { entity_id: 77, species: mob::MOB_CREEPER, fire_ticks: 40, fuse_progress: 5 };
    jbuf.clear();
    java_packets::encode_mob_metadata(jbuf, m);
    let _, vn4, ok7 = codec::read_i32(jbuf, 0);
    assert(ok7);
    let jid4, _, ok8 = codec::read_i32(jbuf, vn4);
    assert(ok8 && jid4 == java_packets::CB_PLAY_ENTITY_META);

    // 3. PL9 domain store sync (all 6 domains: title, sound, particle, scoreboard, bossbar, worldborder)
    command::reset_pl9_stores();
    command::reset_world_cmd_state();
    crossplay::reset_pl9_protocol_sync();
    command::g_pl9_store.title_events.push(command::TitleEvent { kind: "title", text: "Hello" });
    command::g_pl9_store.sound_events.push(command::SoundCmdEvent { sound: "minecraft:entity.experience_orb.pickup", source: "master", x: 1.0, y: 64.0, z: 1.0 });
    command::g_pl9_store.particle_events.push(command::ParticleCmdEvent { name: "minecraft:flame", x: 1.0, y: 65.0, z: 1.0, count: 3 });
    command::g_pl9_store.objectives.push(command::ScoreObjective { name: "kills", display_name: "Kills" });
    command::g_pl9_store.display_sidebar = "kills";
    command::g_pl9_store.scores.push(command::ScoreValue { holder: "Steve", objective: "kills", value: 7 });
    command::g_pl9_store.bossbars.push(command::BossbarRecord { id: "raid:1", name: "Raid", color: "white", value: 50, max_val: 100, visible: true, has_players: true, player_count: 1 });
    command::g_worldborder.diameter = 256.0;
    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    let emitted = crossplay::sync_pl9_domain_store(jsrv, bsrv);
    assert(emitted == 7);
    assert(command::g_pl9_store.title_events.len == 0);
    assert(command::g_pl9_store.sound_events.len == 0);
    assert(command::g_pl9_store.particle_events.len == 0);
    command::reset_pl9_stores();
    command::reset_world_cmd_state();
    crossplay::reset_pl9_protocol_sync();
}

fn test_java_drop_pickup_vanilla_packet_order() {
    // Regression test: on Java drop pickup, TakeItemEntity + RemoveEntities MUST be sent
    // BEFORE SetContainerSlot (with incremented state_id), followed by SetEquipment when
    // the picked-up stack lands in the player's selected hotbar slot.
    let lfd = net::tcp_listen("127.0.0.1", 27411);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 27411);
    assert(cli >= 0);
    var srv_fd: i64 = -1;
    var tries:  i32 = 0;
    while srv_fd < 0 && tries < 200 {
        srv_fd = net::tcp_accept(lfd);
        if srv_fd < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv_fd >= 0);

    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "JavaPicker", version::Edition.Java, 4.5, 64.0, 4.5, 0);
    pmgr.players[pidx].selected_slot = 0;

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    srv_fd,
        state:                 java_proto::ConnState.Play,
        username:              "JavaPicker",
        player_idx:            pidx,
        entity_id:             pmgr.players[pidx].entity_id,
        compression_threshold: -1,
        state_id:              5,
    });
    var bsrv = bedrock_proto::Server {};

    var drop_store = drops::Store {};
    let did = drops::spawn_with_vel(
        drop_store,
        4.5,
        64.0,
        4.5,
        0.0,
        0.0,
        0.0,
        item::ItemStack { item_id: item::ITEM_DIRT, count: 1 },
        0,
    );
    assert(did > 0);
    drop_store.items[0].spawned_net = true;

    crossplay::sync_drops(jsrv, bsrv, drop_store, pmgr);
    assert(pmgr.players[pidx].inventory[0].item_id == item::ITEM_DIRT && pmgr.players[pidx].inventory[0].count == 1);
    assert(jsrv.conns[0].state_id == 6);

    var rx: u8[>..] = [];
    var rx_tries = 0;
    var rx_idle = 0;
    while rx_tries < 400 && rx_idle < 20 {
        let got = net::tcp_recv(cli, rx, 16384);
        if got > 0 {
            rx_idle = 0;
        } else {
            if rx.len > 0 { rx_idle++; }
            sleep_ms(1);
        }
        rx_tries++;
    }
    assert(rx.len > 0);

    var idx_take:   i64 = -1;
    var idx_remove: i64 = -1;
    var idx_slot:   i64 = -1;
    var idx_equip:  i64 = -1;
    var pkt_i:      i64 = 0;
    var off:        i64 = 0;
    while off < rx.len {
        let flen, nl, okl = codec::read_i32(rx, off);
        assert(okl && flen > 0 && off + nl + flen <= rx.len);
        let pid, _, okp = codec::read_i32(rx, off + nl);
        assert(okp);
        if pid == java_packets::CB_PLAY_TAKE_ITEM_ENTITY && idx_take < 0 { idx_take = pkt_i; }
        if pid == java_packets::CB_PLAY_REMOVE_ENTITIES && idx_remove < 0 { idx_remove = pkt_i; }
        // sync_hotbar emits single-packet ContainerSetContent (ID 18) since f3652eb.
        if (pid == java_packets::CB_PLAY_SET_CONTENT || pid == java_packets::CB_PLAY_SET_SLOT) && idx_slot < 0 { idx_slot = pkt_i; }
        if pid == java_packets::CB_PLAY_SET_EQUIPMENT && idx_equip < 0 { idx_equip = pkt_i; }
        off += nl + flen;
        pkt_i++;
    }
    assert(idx_take >= 0 && idx_remove > idx_take && idx_slot > idx_remove && idx_equip > idx_slot);

    net::close(cli);
    net::close(srv_fd);
    net::close(lfd);
}

fn test_async_java_skin_applies_and_broadcasts_to_bedrock() {
    var jsrv = java_proto::Server { online_mode: true, skin_source: "mojang", port: 25565 };
    var bsrv = bedrock_proto::Server {};
    let srv_udp = net::udp_bind("127.0.0.1", 0);
    let rx_port: i32 = 39474;
    let rx_udp = net::udp_bind("127.0.0.1", rx_port);
    assert(srv_udp >= 0 && rx_udp >= 0);
    bsrv.udp_fd = srv_udp;
    let bpi = bedrock_proto::ensure_peer(bsrv, "127.0.0.1", rx_port);
    bsrv.peers[bpi].spawned = true;

    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "AsyncSkinJava", version::Edition.Java, 4.5, 64.0, 4.5, 0);
    pmgr.players[pidx].bedrock_spawned = true;
    pmgr.players[pidx].last_sync_x = pmgr.players[pidx].x;
    pmgr.players[pidx].last_sync_y = pmgr.players[pidx].y;
    pmgr.players[pidx].last_sync_z = pmgr.players[pidx].z;
    pmgr.players[pidx].last_sync_yaw = pmgr.players[pidx].yaw;
    pmgr.players[pidx].last_sync_pitch = pmgr.players[pidx].pitch;
    pmgr.players[pidx].last_sync_ground = pmgr.players[pidx].on_ground;
    pmgr.players[pidx].meta_dirty = false;
    assert(pmgr.players[pidx].skin_slot < 0);

    // Populate cached async Java skin + cape (base pixel alpha=0 to verify normalization to 255).
    var raw_skin: u8[>..] = [];
    for _ in 64 * 64 {
        raw_skin.push(12);
        raw_skin.push(34);
        raw_skin.push(56);
        raw_skin.push(0);
    }
    var raw_cape: u8[>..] = [];
    for _ in 64 * 32 {
        raw_cape.push(200);
        raw_cape.push(10);
        raw_cape.push(10);
        raw_cape.push(255);
    }
    auth::skin_fetch_cache_store(
        auth::g_skin_fetch_cache, "mojang", "AsyncSkinJava",
        "dGVzdF92YWw=", "dGVzdF9zaWc=",
        raw_skin, 64, 64, true,
        raw_cape, 64, 32,
    );

    let seq_before = bsrv.peers[bpi].send_seq;
    crossplay::sync_player_positions(jsrv, bsrv, pmgr, 1);
    let sslot = pmgr.players[pidx].skin_slot;
    assert(sslot >= 0 && sslot < pmgr.skins.len);
    assert(pmgr.skins[sslot].skin_rgba.len == skinbridge::JAVA_SKIN_BYTES);
    assert(pmgr.skins[sslot].skin_width == 64 && pmgr.skins[sslot].skin_height == 64 && pmgr.skins[sslot].skin_slim);
    let head_off = ((4 as i64) * 64 + 10) * 4;
    assert(pmgr.skins[sslot].skin_rgba[head_off] == 12 && pmgr.skins[sslot].skin_rgba[head_off + 3] == 255);
    assert(pmgr.skins[sslot].cape_rgba.len == 8192 && pmgr.skins[sslot].cape_width == 64 && pmgr.skins[sslot].cape_height == 32);
    assert(pmgr.skins[sslot].skin_tex_val == "dGVzdF92YWw=" && pmgr.skins[sslot].skin_tex_sig == "dGVzdF9zaWc=");
    let seq_after = bsrv.peers[bpi].send_seq;
    assert(seq_after >= seq_before + 2);

    // Subsequent tick with no movement must NOT re-broadcast skin packets.
    crossplay::sync_player_positions(jsrv, bsrv, pmgr, 2);
    assert(bsrv.peers[bpi].send_seq == seq_after);

    net::close(rx_udp);
    net::close(srv_udp);
}

fn test_crossplay_hurt_and_fall_damage_relay() {
    let port: i32 = 27412;
    let listener = net::tcp_listen("127.0.0.1", port);
    assert(listener >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", port);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries = 0;
    while ow_srv < 0 && tries < 200 {
        ow_srv = net::tcp_accept(listener);
        if ow_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", port);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 200 {
        ne_srv = net::tcp_accept(listener);
        if ne_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(ne_srv >= 0);

    let srv_udp = net::udp_bind("127.0.0.1", 0);
    let ow_b_port: i32 = 39476;
    let ne_b_port: i32 = 39477;
    let ow_b_rx = net::udp_bind("127.0.0.1", ow_b_port);
    let ne_b_rx = net::udp_bind("127.0.0.1", ne_b_port);
    assert(srv_udp >= 0 && ow_b_rx >= 0 && ne_b_rx >= 0);

    var pmgr = player::Manager {};
    let j_ow_idx = player::spawn_player(pmgr, "JavaFaller", version::Edition.Java, 4.5, 64.0, 4.5, 0);
    let j_ne_idx = player::spawn_player(pmgr, "JavaNether", version::Edition.Java, 4.5, 64.0, 4.5, 0);
    let b_ow_idx = player::spawn_player(pmgr, "BedOwWatch", version::Edition.Bedrock, 6.5, 64.0, 4.5, 0);
    let b_ne_idx = player::spawn_player(pmgr, "BedNeWatch", version::Edition.Bedrock, 6.5, 64.0, 4.5, 0);
    let j_ow2_idx = player::spawn_player(pmgr, "JavaAttacker", version::Edition.Java, 5.5, 64.0, 4.5, 0);
    pmgr.players[j_ow_idx].dim = world::DIM_OVERWORLD;
    pmgr.players[j_ne_idx].dim = world::DIM_NETHER;
    pmgr.players[b_ow_idx].dim = world::DIM_OVERWORLD;
    pmgr.players[b_ne_idx].dim = world::DIM_NETHER;
    pmgr.players[j_ow2_idx].dim = world::DIM_OVERWORLD;
    let j_eid = pmgr.players[j_ow_idx].entity_id;
    let b_eid = pmgr.players[b_ow_idx].entity_id;

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    ow_srv,
        state:                 java_proto::ConnState.Play,
        username:              "JavaFaller",
        player_idx:            j_ow_idx,
        entity_id:             j_eid,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    ne_srv,
        state:                 java_proto::ConnState.Play,
        username:              "JavaNether",
        player_idx:            j_ne_idx,
        entity_id:             pmgr.players[j_ne_idx].entity_id,
        compression_threshold: -1,
    });

    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = srv_udp;
    bsrv.peers.push(bedrock_proto::BedrockPeer {
        host:        "127.0.0.1",
        port:        ow_b_port as u16,
        mtu:         1400,
        spawned:     true,
        player_idx:  b_ow_idx,
        entity_id:   b_eid,
        active:      true,
        current_dim: world::DIM_OVERWORLD,
    });
    bsrv.peers.push(bedrock_proto::BedrockPeer {
        host:        "127.0.0.1",
        port:        ne_b_port as u16,
        mtu:         1400,
        spawned:     true,
        player_idx:  b_ne_idx,
        entity_id:   pmgr.players[b_ne_idx].entity_id,
        active:      true,
        current_dim: world::DIM_NETHER,
    });

    // 1. Non-fatal Java fall damage -> Overworld Bedrock receives ActorEvent(HURT) + fallsmall; Java owner gets DamageEvent(FALL) and ZERO HurtAnimation.
    pmgr.players[j_ow_idx].health = 17.0;
    java_proto::sync_player_fall_damage(jsrv, pmgr, j_ow_idx, 3.0, blocks::STONE);
    assert(jsrv.pending_effects.len == 1);
    assert(jsrv.pending_effects[0].kind == crossplay::RELAY_EFFECT_ENTITY_HURT);
    assert(jsrv.pending_effects[0].entity_id == j_eid);
    assert((jsrv.pending_effects[0].data & crossplay::RELAY_HURT_FLAG_SMALL_FALL) != 0);
    assert((jsrv.pending_effects[0].data & crossplay::RELAY_HURT_FLAG_FATAL) == 0);

    var j_rx: u8[>..] = [];
    tries = 0;
    while j_rx.len == 0 && tries < 200 {
        let _ = net::tcp_recv(ow_cli, j_rx, 4096);
        if j_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, j_rx, 4096);
    var seen_dmg_ev = false;
    var seen_hurt_anim = false;
    var pos: i64 = 0;
    while pos < j_rx.len {
        let flen, nl, okl = codec::read_i32(j_rx, pos);
        assert(okl && flen > 0 && pos + nl + flen <= j_rx.len);
        let pid, _, okp = codec::read_i32(j_rx, pos + nl);
        assert(okp);
        if pid == java_packets::CB_PLAY_DAMAGE_EVENT { seen_dmg_ev = true; }
        if pid == java_packets::CB_PLAY_HURT_ANIM { seen_hurt_anim = true; }
        pos += nl + flen;
    }
    assert(seen_dmg_ev && !seen_hurt_anim);

    let r1 = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r1 == 1 && jsrv.pending_effects.len == 0);
    // Expected 2 Bedrock packets to Overworld peer: ActorEvent(HURT) + PlaySound(damage.fallsmall).
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 0);

    var udp_pkt:   u8[>..] = [];
    var from_peer: u8[>..] = [];
    var found_actor_hurt = false;
    tries = 0;
    while !found_actor_hurt && tries < 200 {
        udp_pkt.clear();
        from_peer.clear();
        let n = net::udp_recvfrom(ow_b_rx, from_peer, udp_pkt);
        if n > 0 {
            var expected_ae: u8[>..] = [];
            bedrock_packets::encode_actor_event(expected_ae, j_eid as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
            if udp_pkt.len >= expected_ae.len {
                var off: i64 = 0;
                while off + expected_ae.len <= udp_pkt.len {
                    var eq = true;
                    for k in expected_ae.len {
                        if udp_pkt[off + k] != expected_ae[k] {
                            eq = false;
                            break;
                        }
                    }
                    if eq {
                        found_actor_hurt = true;
                        break;
                    }
                    off++;
                }
            }
        } else {
            sleep_ms(1);
        }
        tries++;
    }
    assert(found_actor_hurt);

    // 2. Fatal Java big fall -> Overworld Bedrock receives HURT + fallbig + DEATH (3 packets); Nether gets 0.
    pmgr.players[j_ow_idx].health = 0.0;
    pmgr.players[j_ow_idx].alive = false;
    let seq_before_fatal = bsrv.peers[0].send_seq;
    java_proto::sync_player_fall_damage(jsrv, pmgr, j_ow_idx, 8.0, blocks::STONE);
    let r2 = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r2 == 1 && bsrv.peers[0].send_seq == seq_before_fatal + 3 && bsrv.peers[1].send_seq == 0);

    // 3. Java -> Java crit melee hit -> Overworld Bedrock receives HURT + CRIT (2 packets); Nether gets 0.
    pmgr.players[j_ow_idx].health = 16.0;
    pmgr.players[j_ow_idx].alive = true;
    let seq_before_melee = bsrv.peers[0].send_seq;
    java_proto::sync_player_melee_hit(jsrv, pmgr, j_ow2_idx, j_ow_idx, 4.0, 1.0, true, false, false, 0.1, 0.4, 0.0);
    let r3 = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r3 == 1 && bsrv.peers[0].send_seq == seq_before_melee + 2 && bsrv.peers[1].send_seq == 0);

    // 4. Java /damage targeting Bedrock player -> syncs Bedrock owner vitals + ActorEvent(HURT).
    pmgr.players[b_ow_idx].health = 12.0;
    let seq_before_cmd = bsrv.peers[0].send_seq;
    java_proto::sync_player_command_damage(jsrv, pmgr, "BedOwWatch", "generic", 0, 0);
    let r4 = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r4 == 1 && bsrv.peers[0].send_seq >= seq_before_cmd + 2 && bsrv.peers[1].send_seq == 0);

    // 5. Direct crossplay::broadcast_bedrock_player_hurt (drowning/void/starve/anvil) stays dim-isolated.
    let seq_before_env = bsrv.peers[0].send_seq;
    crossplay::broadcast_bedrock_player_hurt(bsrv, pmgr.players[j_ow_idx], false, "drown");
    assert(bsrv.peers[0].send_seq == seq_before_env + 1 && bsrv.peers[1].send_seq == 0);
    crossplay::broadcast_bedrock_player_hurt(bsrv, pmgr.players[j_ow_idx], true, "drown");
    assert(bsrv.peers[0].send_seq == seq_before_env + 3 && bsrv.peers[1].send_seq == 0);

    // Drain any buffered Java bytes from earlier steps before testing Bedrock -> Java fall relay.
    sleep_ms(2);
    j_rx.clear();
    let _ = net::tcp_recv(ow_cli, j_rx, 16384);
    var ne_rx: u8[>..] = [];
    let _ = net::tcp_recv(ne_cli, ne_rx, 16384);
    j_rx.clear();
    ne_rx.clear();

    // 6. Bedrock fatal big fall relay -> Overworld Java observer gets DamageEvent(FALL) + EntityEvent(DEATH); Nether Java gets 0.
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay {
        kind:      crossplay::RELAY_EFFECT_ENTITY_HURT,
        entity_id: b_eid,
        x:         6,
        y:         64,
        z:         4,
        data:      crossplay::RELAY_HURT_FLAG_BIG_FALL | crossplay::RELAY_HURT_FLAG_FATAL,
        dim:       world::DIM_OVERWORLD,
    });
    let r5 = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r5 == 1 && bsrv.pending_effects.len == 0);
    tries = 0;
    while j_rx.len == 0 && tries < 200 {
        let _ = net::tcp_recv(ow_cli, j_rx, 4096);
        let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
        if j_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, j_rx, 4096);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    assert(ne_rx.len == 0);
    var got_fall_dmg = false;
    var got_death_ev = false;
    pos = 0;
    while pos < j_rx.len {
        let flen, nl, okl = codec::read_i32(j_rx, pos);
        assert(okl && flen > 0 && pos + nl + flen <= j_rx.len);
        let pid, np, okp = codec::read_i32(j_rx, pos + nl);
        assert(okp);
        if pid == java_packets::CB_PLAY_DAMAGE_EVENT {
            let deid, ne1, oke1 = codec::read_i32(j_rx, pos + nl + np);
            let dtype, _, oke2 = codec::read_i32(j_rx, pos + nl + np + ne1);
            assert(oke1 && oke2 && deid == b_eid && dtype == java_packets::DAMAGE_TYPE_FALL);
            got_fall_dmg = true;
        }
        if pid == java_packets::CB_PLAY_ENTITY_EVENT {
            got_death_ev = true;
        }
        pos += nl + flen;
    }
    assert(got_fall_dmg && got_death_ev);

    net::close(ne_b_rx);
    net::close(ow_b_rx);
    net::close(srv_udp);
    net::close(ne_cli);
    net::close(ne_srv);
    net::close(ow_cli);
    net::close(ow_srv);
    net::close(listener);
}

fn test_normalize_allowed_skin_url() {
    var out: u8[>..] = [];
    assert(auth::normalize_allowed_skin_url("http://textures.minecraft.net/texture/abc123", out));
    assert(out == "https://textures.minecraft.net/texture/abc123");
    out.clear();
    assert(auth::normalize_allowed_skin_url("http://skinsystem.ely.by/textures/xyz789", out));
    assert(out == "https://skinsystem.ely.by/textures/xyz789");
    out.clear();
    assert(auth::normalize_allowed_skin_url("https://textures.minecraft.net/texture/already_tls", out));
    assert(out == "https://textures.minecraft.net/texture/already_tls");
    out.clear();
    assert(!auth::normalize_allowed_skin_url("http://evil.example.com/skin.png", out));
    assert(!auth::normalize_allowed_skin_url("https://textures.minecraft.net/../secret", out));
    assert(!auth::normalize_allowed_skin_url("https://textures.minecraft.net@evil.com/a", out));
    assert(!auth::normalize_allowed_skin_url("https://textures.minecraft.net/a#frag", out));
    assert(!auth::normalize_allowed_skin_url("https://textures.minecraft.net/a\r\nb", out));
}

fn test_bedrock_mob_effect_modify_operation() {
    // Verify Bedrock Protocol 2225 MobEffect (0x1C) wire format for Operation = 2 (MODIFY).
    var bmod: u8[>..] = [];
    bedrock_packets::encode_mob_effect(bmod, 55, 2, 10, 2, true, 400, 120);
    var body: u8[>..] = [];
    xt2_unwrap_bedrock_body(bmod, bedrock_packets::PK_MOB_EFFECT, body);
    let rid, n0, ok0 = codec::read_i64(body, 0);
    assert(ok0 && rid == 55 && n0 < body.len && body[n0] == 2); // Operation = 2 (Modify)
    let beff, n1, ok1 = codec::read_zigzag32(body, n0 + 1);
    let bamp, n2, ok2 = codec::read_zigzag32(body, n0 + 1 + n1);
    let po = n0 + 1 + n1 + n2;
    assert(ok1 && ok2 && beff == 10 && bamp == 2 && po < body.len && body[po] == 1);
    let bdur, n3, ok3 = codec::read_zigzag32(body, po + 1);
    let btick, n4, ok4 = codec::read_i64(body, po + 1 + n3);
    let ao = po + 1 + n3 + n4;
    assert(ok3 && ok4 && bdur == 400 && btick == 120 && ao + 1 == body.len && body[ao] == 0);

    // Verify MODIFY with particles disabled (particles=false, amplifier=0) encodes distinct op=2.
    var bmod_quiet: u8[>..] = [];
    bedrock_packets::encode_mob_effect(bmod_quiet, 55, 2, 22, 0, false, 2400, 121);
    var qbody: u8[>..] = [];
    xt2_unwrap_bedrock_body(bmod_quiet, bedrock_packets::PK_MOB_EFFECT, qbody);
    let qrid, qn0, qok0 = codec::read_i64(qbody, 0);
    assert(qok0 && qrid == 55 && qn0 < qbody.len && qbody[qn0] == 2);
    let qeff, qn1, qok1 = codec::read_zigzag32(qbody, qn0 + 1);
    let qamp, qn2, qok2 = codec::read_zigzag32(qbody, qn0 + 1 + qn1);
    let qpo = qn0 + 1 + qn1 + qn2;
    assert(qok1 && qok2 && qeff == 22 && qamp == 0 && qpo < qbody.len && qbody[qpo] == 0);
    let qdur, qn3, qok3 = codec::read_zigzag32(qbody, qpo + 1);
    let qtick, qn4, qok4 = codec::read_i64(qbody, qpo + 1 + qn3);
    let qao = qpo + 1 + qn3 + qn4;
    assert(qok3 && qok4 && qdur == 2400 && qtick == 121 && qao + 1 == qbody.len && qbody[qao] == 0);
}

fn test_crossplay_status_effect_ids_33_to_39() {
    // 1. Verify internal status effect IDs 33..39 (Darkness..Infested) registry & Java protocol IDs (32..38).
    assert(player::EFFECT_DARKNESS == 33);
    assert(player::EFFECT_TRIAL_OMEN == 34);
    assert(player::EFFECT_RAID_OMEN == 35);
    assert(player::EFFECT_WIND_CHARGED == 36);
    assert(player::EFFECT_WEAVING == 37);
    assert(player::EFFECT_OOZING == 38);
    assert(player::EFFECT_INFESTED == 39);

    var eff_id: u8 = player::EFFECT_DARKNESS;
    while eff_id <= player::EFFECT_INFESTED {
        let proto_id = player::effect_protocol_id(eff_id);
        assert(proto_id == (eff_id as i32) - 1);
        let ename = player::effect_name_by_id(eff_id);
        assert(ename.len > 0 && player::effect_id_by_name(ename) == eff_id);
        eff_id++;
    }

    // 2. Darkness (internal 33 -> Java protocol 32 -> Bedrock 30) full Java + Bedrock wire encoding.
    let dark_proto = player::effect_protocol_id(player::EFFECT_DARKNESS);
    assert(dark_proto == 32 && crossplay::java_effect_to_bedrock(dark_proto) == 30);
    var jd_add: u8[>..] = [];
    var bd_add: u8[>..] = [];
    crossplay::encode_mob_effect_crossplay(jd_add, bd_add, 61, dark_proto, 0, 200, 0x02, 50);
    let jdpid, _, jdend, jdok = xt2_read_java_packet_id(jd_add, 0);
    assert(jdok && jdpid == java_packets::CB_PLAY_UPDATE_MOB_EFFECT && jdend == jd_add.len);
    var bd_body: u8[>..] = [];
    xt2_unwrap_bedrock_body(bd_add, bedrock_packets::PK_MOB_EFFECT, bd_body);
    let bdrid, bdn0, bdok0 = codec::read_i64(bd_body, 0);
    let bdeff, _, bdok1 = codec::read_zigzag32(bd_body, bdn0 + 1);
    assert(bdok0 && bdok1 && bdrid == 61 && bd_body[bdn0] == 1 && bdeff == 30);

    // 3. Java protocol IDs 33..39 (Trial Omen, Raid Omen, Wind Charged, Weaving, Oozing, Infested, Breath of the Nautilus):
    //    Java wire always emits Update/RemoveMobEffect; Bedrock emits valid PK_MOB_EFFECT when mapped (>0)
    //    or fails closed (empty buffer) when unmapped (==0) so invalid EffectType=0 is never sent.
    var jpid_eff: i32 = 33;
    while jpid_eff <= 39 {
        let beff = crossplay::java_effect_to_bedrock(jpid_eff);
        assert(beff >= 0);

        var jadd: u8[>..] = [];
        var badd: u8[>..] = [];
        crossplay::encode_mob_effect_crossplay(jadd, badd, 62, jpid_eff, 0, 120, 0x02, 51);
        let apid, _, aend, aok = xt2_read_java_packet_id(jadd, 0);
        assert(aok && apid == java_packets::CB_PLAY_UPDATE_MOB_EFFECT && aend == jadd.len);

        var jrem: u8[>..] = [];
        var brem: u8[>..] = [];
        crossplay::encode_remove_mob_effect_crossplay(jrem, brem, 62, jpid_eff, 52);
        let rpid, _, rend, rok = xt2_read_java_packet_id(jrem, 0);
        assert(rok && rpid == java_packets::CB_PLAY_REMOVE_MOB_EFFECT && rend == jrem.len);

        if beff > 0 {
            var abody: u8[>..] = [];
            xt2_unwrap_bedrock_body(badd, bedrock_packets::PK_MOB_EFFECT, abody);
            let arid, an0, aok0 = codec::read_i64(abody, 0);
            let aeff, _, aok1 = codec::read_zigzag32(abody, an0 + 1);
            assert(aok0 && aok1 && arid == 62 && abody[an0] == 1 && aeff == beff);

            var rbody: u8[>..] = [];
            xt2_unwrap_bedrock_body(brem, bedrock_packets::PK_MOB_EFFECT, rbody);
            let rrid, rn0, rok0 = codec::read_i64(rbody, 0);
            let reff, _, rok1 = codec::read_zigzag32(rbody, rn0 + 1);
            assert(rok0 && rok1 && rrid == 62 && rbody[rn0] == 3 && reff == beff);
        } else {
            assert(badd.len == 0 && brem.len == 0);
        }
        jpid_eff++;
    }
}

fn test_crossplay_absorption_effect_and_attributes() {
    // 1. Verify Absorption ID mapping across player registry, Java protocol, and Bedrock MobEffect.
    assert(player::EFFECT_ABSORPTION == 22);
    assert(player::effect_protocol_id(player::EFFECT_ABSORPTION) == java_packets::MOB_EFFECT_ABSORPTION);
    assert(crossplay::java_effect_to_bedrock(java_packets::MOB_EFFECT_ABSORPTION) == 22);

    // 2. Set up loopback Java TCP + Bedrock UDP sessions to verify crossplay::sync_player_effects.
    let jport: i32 = 27413;
    let lfd = net::tcp_listen("127.0.0.1", jport);
    assert(lfd >= 0);
    let jcli = net::tcp_connect("127.0.0.1", jport);
    assert(jcli >= 0);
    var jsrv_fd: i64 = -1;
    var tries:   i32 = 0;
    while jsrv_fd < 0 && tries < 200 {
        jsrv_fd = net::tcp_accept(lfd);
        if jsrv_fd < 0 { sleep_ms(1); }
        tries++;
    }
    assert(jsrv_fd >= 0);

    let srv_udp = net::udp_bind("127.0.0.1", 0);
    let b_port: i32 = 39478;
    let b_rx = net::udp_bind("127.0.0.1", b_port);
    assert(srv_udp >= 0 && b_rx >= 0);

    var pmgr = player::Manager {};
    let jidx = player::spawn_player(pmgr, "JavaAbsorber", version::Edition.Java, 4.5, 64.0, 4.5, 0);
    let bidx = player::spawn_player(pmgr, "BedAbsorber", version::Edition.Bedrock, 6.5, 64.0, 4.5, 0);
    let jeid = pmgr.players[jidx].entity_id;
    let beid = pmgr.players[bidx].entity_id;

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    jsrv_fd,
        state:                 java_proto::ConnState.Play,
        username:              "JavaAbsorber",
        player_idx:            jidx,
        entity_id:             jeid,
        compression_threshold: -1,
    });

    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = srv_udp;
    bsrv.peers.push(bedrock_proto::BedrockPeer {
        host:        "127.0.0.1",
        port:        b_port as u16,
        mtu:         1400,
        spawned:     true,
        player_idx:  bidx,
        entity_id:   beid,
        active:      true,
        current_dim: world::DIM_OVERWORLD,
    });

    let one_u64: u64 = 1;
    let abs_bit = one_u64 << player::EFFECT_ABSORPTION;

    // 3. Grant Absorption I (4.0 shield HP) on both editions and sync via crossplay::sync_player_effects.
    assert(player::apply_effect(pmgr.players[jidx], player::EFFECT_ABSORPTION, 0, 2400));
    assert(player::apply_effect(pmgr.players[bidx], player::EFFECT_ABSORPTION, 0, 2400));
    assert(pmgr.players[jidx].absorption == 4.0 && pmgr.players[jidx].max_absorption == 4.0);
    assert(pmgr.players[bidx].absorption == 4.0 && pmgr.players[bidx].max_absorption == 4.0);

    let bseq0 = bsrv.peers[0].send_seq;
    crossplay::sync_player_effects(jsrv, bsrv, pmgr, 10);
    assert((pmgr.players[jidx].synced_effect_mask & abs_bit) != 0);
    assert((pmgr.players[bidx].synced_effect_mask & abs_bit) != 0);
    assert(pmgr.players[jidx].synced_absorption == 4.0 && pmgr.players[jidx].synced_max_absorption == 4.0);
    assert(bsrv.peers[0].send_seq >= bseq0 + 1);

    // Read Java grant packets: UpdateMobEffect + SetEntityData (absorption) + UpdateAttributes (max_absorption).
    var jrx: u8[>..] = [];
    tries = 0;
    while jrx.len == 0 && tries < 200 {
        let _ = net::tcp_recv(jcli, jrx, 4096);
        if jrx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(jcli, jrx, 4096);
    var saw_add_eff = false;
    var saw_meta = false;
    var saw_attr = false;
    var pos: i64 = 0;
    while pos < jrx.len {
        let pid, _, next_pos, okp = xt2_read_java_packet_id(jrx, pos);
        assert(okp);
        if pid == java_packets::CB_PLAY_UPDATE_MOB_EFFECT { saw_add_eff = true; }
        if pid == java_packets::CB_PLAY_ENTITY_META { saw_meta = true; }
        if pid == java_packets::CB_PLAY_UPDATE_ATTRIBUTES { saw_attr = true; }
        pos = next_pos;
    }
    assert(saw_add_eff && saw_meta && saw_attr);

    // 4. Partially deplete Java absorption shield -> sync_player_effects emits updated absorption metadata.
    let spill = player::apply_absorbed_health_loss(pmgr.players[jidx], 2.0);
    assert(spill == 0.0 && pmgr.players[jidx].absorption == 2.0);
    jrx.clear();
    crossplay::sync_player_effects(jsrv, bsrv, pmgr, 11);
    assert(pmgr.players[jidx].synced_absorption == 2.0);
    tries = 0;
    while jrx.len == 0 && tries < 200 {
        let _ = net::tcp_recv(jcli, jrx, 4096);
        if jrx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(jcli, jrx, 4096);
    var saw_deplete_meta = false;
    pos = 0;
    while pos < jrx.len {
        let pid, _, next_pos, okp = xt2_read_java_packet_id(jrx, pos);
        assert(okp);
        if pid == java_packets::CB_PLAY_ENTITY_META { saw_deplete_meta = true; }
        pos = next_pos;
    }
    assert(saw_deplete_meta);

    // 5. Remove Absorption on both editions -> Java emits RemoveMobEffect + UpdateAttributes clear; Bedrock emits Remove.
    assert(player::remove_effect(pmgr.players[jidx], player::EFFECT_ABSORPTION));
    assert(player::remove_effect(pmgr.players[bidx], player::EFFECT_ABSORPTION));
    jrx.clear();
    let bseq1 = bsrv.peers[0].send_seq;
    crossplay::sync_player_effects(jsrv, bsrv, pmgr, 12);
    assert((pmgr.players[jidx].synced_effect_mask & abs_bit) == 0);
    assert((pmgr.players[bidx].synced_effect_mask & abs_bit) == 0);
    assert(pmgr.players[jidx].synced_absorption == 0.0 && pmgr.players[jidx].synced_max_absorption == 0.0);
    assert(bsrv.peers[0].send_seq >= bseq1 + 1);

    tries = 0;
    while jrx.len == 0 && tries < 200 {
        let _ = net::tcp_recv(jcli, jrx, 4096);
        if jrx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(jcli, jrx, 4096);
    var saw_rem_eff = false;
    var saw_clear_attr = false;
    pos = 0;
    while pos < jrx.len {
        let pid, _, next_pos, okp = xt2_read_java_packet_id(jrx, pos);
        assert(okp);
        if pid == java_packets::CB_PLAY_REMOVE_MOB_EFFECT { saw_rem_eff = true; }
        if pid == java_packets::CB_PLAY_UPDATE_ATTRIBUTES { saw_clear_attr = true; }
        pos = next_pos;
    }
    assert(saw_rem_eff && saw_clear_attr);

    net::close(b_rx);
    net::close(srv_udp);
    net::close(jcli);
    net::close(jsrv_fd);
    net::close(lfd);
}

fn test_crossplay_layer1_waterlogged_block_translation() {
    // 1. Verify waterlogged predicate and layer-0 Bedrock RID parity between dry and waterlogged Java states.
    let slab_dry = blocks::id_by_state_str("minecraft:stone_slab[type=bottom,waterlogged=false]") as u16;
    let slab_wet = blocks::id_by_state_str("minecraft:stone_slab[type=bottom,waterlogged=true]") as u16;
    let stairs_dry = blocks::id_by_state_str("minecraft:cobblestone_stairs[facing=north,half=bottom,shape=straight,waterlogged=false]") as u16;
    let stairs_wet = blocks::id_by_state_str("minecraft:cobblestone_stairs[facing=north,half=bottom,shape=straight,waterlogged=true]") as u16;

    assert(!blockconv::bedrock_is_waterlogged(slab_dry));
    assert(blockconv::bedrock_is_waterlogged(slab_wet));
    assert(!blockconv::bedrock_is_waterlogged(stairs_dry));
    assert(blockconv::bedrock_is_waterlogged(stairs_wet));
    assert(!blockconv::bedrock_is_waterlogged(blocks::STONE));
    assert(!blockconv::bedrock_is_waterlogged(blocks::AIR));

    // Layer-0 Bedrock runtime ID must match between dry and waterlogged variants (water lives on Layer 1).
    let slab_rid = blockconv::canonical_to_bedrock(slab_dry);
    assert(blockconv::canonical_to_bedrock(slab_wet) == slab_rid);
    let stairs_rid = blockconv::canonical_to_bedrock(stairs_dry);
    assert(blockconv::canonical_to_bedrock(stairs_wet) == stairs_rid);

    // 2. Verify Bedrock UpdateBlock (0x15) Layer-0 vs Layer-1 encoding for waterlogged block.
    var pkt_l0: u8[>..] = [];
    bedrock_packets::encode_update_block(pkt_l0, 12, 64, -7, slab_wet);
    var body0: u8[>..] = [];
    xt2_unwrap_bedrock_body(pkt_l0, bedrock_packets::PK_UPDATE_BLOCK, body0);
    let x0, nx0, okx0 = codec::read_zigzag32(body0, 0);
    let y0, ny0, oky0 = codec::read_zigzag32(body0, nx0);
    let z0, nz0, okz0 = codec::read_zigzag32(body0, nx0 + ny0);
    let o0 = nx0 + ny0 + nz0;
    let r0, nr0, okr0 = codec::read_i32(body0, o0);
    let f0, nf0, okf0 = codec::read_i32(body0, o0 + nr0);
    let l0, nl0, okl0 = codec::read_i32(body0, o0 + nr0 + nf0);
    assert(okx0 && oky0 && okz0 && okr0 && okf0 && okl0);
    assert(x0 == 12 && y0 == 64 && z0 == -7);
    assert((r0 as u32) == slab_rid);
    assert((f0 as u32) == bedrock_packets::UPDATE_BLOCK_FLAGS_NEIGHBORS_NET);
    assert(l0 == 0 && o0 + nr0 + nf0 + nl0 == body0.len);

    var pkt_l1_wet: u8[>..] = [];
    bedrock_packets::encode_update_block_layer1(pkt_l1_wet, 12, 64, -7, slab_wet);
    var body1: u8[>..] = [];
    xt2_unwrap_bedrock_body(pkt_l1_wet, bedrock_packets::PK_UPDATE_BLOCK, body1);
    let x1, nx1, okx1 = codec::read_zigzag32(body1, 0);
    let y1, ny1, oky1 = codec::read_zigzag32(body1, nx1);
    let z1, nz1, okz1 = codec::read_zigzag32(body1, nx1 + ny1);
    let o1 = nx1 + ny1 + nz1;
    let r1, nr1, okr1 = codec::read_i32(body1, o1);
    let f1, nf1, okf1 = codec::read_i32(body1, o1 + nr1);
    let l1, nl1, okl1 = codec::read_i32(body1, o1 + nr1 + nf1);
    assert(okx1 && oky1 && okz1 && okr1 && okf1 && okl1);
    assert(x1 == 12 && y1 == 64 && z1 == -7);
    assert((r1 as u32) == blockconv::still_water_rid());
    assert((f1 as u32) == bedrock_packets::UPDATE_BLOCK_FLAGS_NEIGHBORS_NET);
    assert(l1 == 1 && o1 + nr1 + nf1 + nl1 == body1.len);

    // 3. Non-waterlogged state on Layer-1 must clear liquid with Bedrock air RID.
    var pkt_l1_dry: u8[>..] = [];
    bedrock_packets::encode_update_block_layer1(pkt_l1_dry, 12, 64, -7, slab_dry);
    var body2: u8[>..] = [];
    xt2_unwrap_bedrock_body(pkt_l1_dry, bedrock_packets::PK_UPDATE_BLOCK, body2);
    let x2, nx2, okx2 = codec::read_zigzag32(body2, 0);
    let y2, ny2, oky2 = codec::read_zigzag32(body2, nx2);
    let z2, nz2, okz2 = codec::read_zigzag32(body2, nx2 + ny2);
    let o2 = nx2 + ny2 + nz2;
    let r2, nr2, okr2 = codec::read_i32(body2, o2);
    let f2, nf2, okf2 = codec::read_i32(body2, o2 + nr2);
    let l2, nl2, okl2 = codec::read_i32(body2, o2 + nr2 + nf2);
    assert(okx2 && oky2 && okz2 && okr2 && okf2 && okl2);
    assert(x2 == 12 && y2 == 64 && z2 == -7);
    assert((r2 as u32) == blockconv::air_rid());
    assert((f2 as u32) == bedrock_packets::UPDATE_BLOCK_FLAGS_NEIGHBORS_NET);
    assert(l2 == 1 && o2 + nr2 + nf2 + nl2 == body2.len);
}

fn main() {
    test_version_matrix_26_3_and_26_66();
    test_blockconv_2225_rids_and_assets();
    test_skinbridge_normalization();
    test_normalize_allowed_skin_url();
    test_xt1_exhaustive_block_and_item_lut_parity();
    test_xt2_player_metadata_and_poses();
    test_xt2_mob_effects_and_attributes();
    test_xt2_motion_combat_and_vehicles();
    test_xt3_inventory_ui_translation();
    test_s8_pl9_and_mob_metadata();
    test_java_drop_pickup_vanilla_packet_order();
    test_async_java_skin_applies_and_broadcasts_to_bedrock();
    test_crossplay_hurt_and_fall_damage_relay();
    test_bedrock_mob_effect_modify_operation();
    test_crossplay_status_effect_ids_33_to_39();
    test_crossplay_absorption_effect_and_attributes();
    test_crossplay_layer1_waterlogged_block_translation();
    print("[PASS] test_area14_crossplay");
}
