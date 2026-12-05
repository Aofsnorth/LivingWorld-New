// Vanilla Parity Unit Tests: 128-bit 5-tab Advancements & wire packets, announceAdvancements gamerule,
// Skin & Cape normalization/default generation/Bedrock PlayerList & PlayerSkin codecs, and Bedrock CreativeContent.
namespace test_vanilla_parity;

import std;
import binary;
import lw.world.world;
import lw.entity.mob.vanilla_registry;
import lw.gameplay.item;
import lw.command.data.advancement_data;
import lw.command.state.advancement;
import lw.command.state.gamerule;
import lw.protocol.codec;
import lw.protocol.skinbridge;
import lw.protocol.java_packets;
import lw.protocol.bedrock_packets;

fn run_all() {
    test_advancements_128bit_and_wire_packets();
    test_announce_advancements_gamerule();
    test_skin_and_cape_codecs();
    test_bedrock_creative_content();
    test_vanilla_mob_stats();
    print("[PASS] test_vanilla_parity");
}

fn unwrap_bedrock_packet(batch: const u8[:], out_body: u8[>..]&) -> i32, bool {
    out_body.clear();
    var inner: u8[>..] = [];
    if !bedrock_packets::decompress_game_batch(batch, inner) {
        return 0, false;
    }
    let pk_id, boff, blen, _, ok = bedrock_packets::unwrap_game_batch_at(inner, 0);
    if !ok || boff < 0 || blen < 0 || boff + blen > inner.len {
        return 0, false;
    }
    out_body.append(inner[boff..boff + blen]);
    return pk_id, true;
}

fn test_advancements_128bit_and_wire_packets() {
    command::reset_advancements();
    assert(command::ADV_COUNT >= 100 && command::ADV_COUNT <= 128);

    // Verify all 5 vanilla tabs are represented (story, nether, end, adventure, husbandry)
    var has_story = false;
    var has_nether = false;
    var has_end = false;
    var has_adventure = false;
    var has_husbandry = false;
    for i in command::ADV_COUNT {
        let sp = command::advancement_spec_at(i);
        assert(sp.id.len > 0);
        if sp.tree == "story" { has_story = true; }
        else if sp.tree == "nether" { has_nether = true; }
        else if sp.tree == "end" { has_end = true; }
        else if sp.tree == "adventure" { has_adventure = true; }
        else if sp.tree == "husbandry" { has_husbandry = true; }
    }
    assert(has_story && has_nether && has_end && has_adventure && has_husbandry);

    // Test 128-bit mask roundtrip spanning both low (<64) and high (>=64) bits
    let lo_in: u64 = 1 | ((1 as u64) << 10);
    let hi_in: u64 = 1 | ((1 as u64) << 5);
    command::adv_set_masks(command::g_advancements, "ParityTester", lo_in, hi_in);
    let lo_out, hi_out = command::adv_get_masks(command::g_advancements, "ParityTester");
    assert(lo_out == lo_in && hi_out == hi_in);
    assert(command::adv_popcount(lo_out, hi_out) == 4);

    // Test Java CB_PLAY_UPDATE_ADVANCEMENTS (133) initial & delta wire encoding
    var jinit: u8[>..] = [];
    java_packets::encode_update_advancements_initial(jinit, lo_out, hi_out, 1700000000000);
    let jlen, jn1, jok1 = codec::read_i32(jinit, 0);
    assert(jok1 && jlen > 0 && jn1 + jlen == jinit.len);
    let jpid, jn2, jok2 = codec::read_i32(jinit, jn1);
    assert(jok2 && jpid == java_packets::CB_PLAY_UPDATE_ADVANCEMENTS);
    assert(jinit[jn1 + jn2] == 1); // reset = true

    var jdelta: u8[>..] = [];
    java_packets::encode_update_advancements_delta(jdelta, 1, 0, 1700000000001, true);
    let dlen, dn1, dok1 = codec::read_i32(jdelta, 0);
    assert(dok1 && dlen > 0 && dn1 + dlen == jdelta.len);
    let dpid, dn2, dok2 = codec::read_i32(jdelta, dn1);
    assert(dok2 && dpid == java_packets::CB_PLAY_UPDATE_ADVANCEMENTS);
    assert(jdelta[dn1 + dn2] == 0); // reset = false
    assert(jdelta[jdelta.len - 1] == 1); // show_advancements = true

    // ICR-W13-P09-03: CB_PLAY_UPDATE_ADVANCEMENTS incremental revoke packet wire layout
    // Vanilla Java 26.3 sends removed=0 and an empty criteria progress map so tree nodes remain visible.
    var jrev: u8[>..] = [];
    java_packets::encode_update_advancements_revoke(jrev, 1, 0);
    let rlen, rn1, rok1 = codec::read_i32(jrev, 0);
    assert(rok1 && rlen > 0 && rn1 + rlen == jrev.len);
    let rpid, rn2, rok2 = codec::read_i32(jrev, rn1);
    assert(rok2 && rpid == java_packets::CB_PLAY_UPDATE_ADVANCEMENTS);
    var rpos = rn1 + rn2;
    assert(jrev[rpos] == 0); // shouldReset = false
    rpos += 1;
    let r_added, rn3, rok3 = codec::read_i32(jrev, rpos);
    assert(rok3 && r_added == 0);
    rpos += rn3;
    let r_removed, rn4, rok4 = codec::read_i32(jrev, rpos);
    assert(rok4 && r_removed == 0);
    rpos += rn4;
    let r_prog, rn5, rok5 = codec::read_i32(jrev, rpos);
    assert(rok5 && r_prog == 1);
    rpos += rn5;
    let r_id, rn6, rok6 = codec::read_string(jrev, rpos, 128);
    assert(rok6 && r_id == command::advancement_spec_at(0).id);
    rpos += rn6;
    let r_crit, rn7, rok7 = codec::read_i32(jrev, rpos);
    assert(rok7 && r_crit == 0);
    rpos += rn7;
    assert(rpos + 1 == jrev.len && jrev[rpos] == 0); // showAdvancements = false

    // Test Bedrock PK_TOAST_REQUEST (0xBA) wire encoding
    var btoast: u8[>..] = [];
    bedrock_packets::encode_toast_request(btoast, "Advancement Made!", "Stone Age");
    assert(btoast.len > 10 && btoast[0] == bedrock_packets::RAK_GAME_BATCH);
    var pk_body: u8[>..] = [];
    let pk_id, ok_u = unwrap_bedrock_packet(btoast, pk_body);
    assert(ok_u && pk_id == bedrock_packets::PK_TOAST_REQUEST);
    let t_title, tn1, tok1 = codec::read_string(pk_body, 0, 128);
    let t_body, _, tok2 = codec::read_string(pk_body, tn1, 256);
    assert(tok1 && tok2 && t_title == "Advancement Made!" && t_body == "Stone Age");

    command::reset_advancements();
}

fn test_announce_advancements_gamerule() {
    command::reset_gamerules();
    let idx = command::find_gamerule_index("announceAdvancements");
    assert(idx >= 0);
    assert(!command::gamerule_is_int(idx));
    assert(command::gamerule_get_bool(command::g_gamerules, idx));
    assert(command::gamerule_set_bool(command::g_gamerules, idx, false));
    assert(!command::gamerule_get_bool(command::g_gamerules, idx));
    assert(!command::g_gamerules.announce_advancements);
    assert(command::gamerule_set_bool(command::g_gamerules, idx, true));
    assert(command::g_gamerules.announce_advancements);
    command::reset_gamerules();
}

fn test_skin_and_cape_codecs() {
    // 1) Legacy 64x32 Java skin -> 64x64 RGBA normalization with UV mirroring
    var legacy: u8[>..] = [];
    for _ in 64 * 32 {
        legacy.push(0x11);
        legacy.push(0x22);
        legacy.push(0x33);
        legacy.push(0x00); // transparent alpha on base layer must be sanitized to 255
    }
    // Paint a distinctive marker on Right Arm front (44, 20) -> mirrors to Left Arm front (39, 52)
    let ra_idx = (20 * 64 + 44) * 4;
    legacy[ra_idx] = 0xAA;
    legacy[ra_idx + 1] = 0xBB;
    legacy[ra_idx + 2] = 0xCC;
    legacy[ra_idx + 3] = 0xFF;

    var norm: u8[>..] = [];
    assert(skinbridge::normalize_java_skin_rgba(legacy, 64, 32, norm));
    assert(norm.len == skinbridge::JAVA_SKIN_BYTES);
    // Base-layer head pixel (8, 0) must be opaque
    assert(norm[(8) * 4 + 3] == 255);
    // Mirrored Left Arm pixel (39, 52) must match Right Arm (44, 20)
    let la_idx = (52 * 64 + 39) * 4;
    assert(norm[la_idx] == 0xAA && norm[la_idx + 1] == 0xBB && norm[la_idx + 2] == 0xCC && norm[la_idx + 3] == 255);

    // 2) Default Steve (wide) & Alex (slim) skin generator
    var steve: u8[>..] = [];
    var alex:  u8[>..] = [];
    skinbridge::generate_default_skin_rgba(false, steve);
    skinbridge::generate_default_skin_rgba(true, alex);
    assert(steve.len == skinbridge::JAVA_SKIN_BYTES);
    assert(alex.len == skinbridge::JAVA_SKIN_BYTES);
    // Steve and Alex have different hair/shirt tones
    let head_top = (0 * 64 + 8) * 4;
    assert(steve[head_top] != alex[head_top]);
    assert(steve[head_top + 3] == 255 && alex[head_top + 3] == 255);

    // 3) Bedrock encode_player_list_add_full with real XUID, PlayFabID, Skin, and 64x32 Cape
    var cape: u8[>..] = [];
    for _ in 64 * 32 {
        cape.push(0xDD);
        cape.push(0x22);
        cape.push(0x22);
        cape.push(0xFF);
    }
    let uuid: u8[16] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
    var pl_pkt: u8[>..] = [];
    bedrock_packets::encode_player_list_add_full(
        pl_pkt,
        uuid,
        42,
        "CapeHero",
        "2535412345678901",
        "PF12345678",
        steve,
        64,
        64,
        false,
        cape,
        64,
        32,
        "migrator-cape",
    );
    var pl_body: u8[>..] = [];
    let pl_id, pl_ok = unwrap_bedrock_packet(pl_pkt, pl_body);
    assert(pl_ok && pl_id == bedrock_packets::PK_PLAYER_LIST);
    // Verify wire body contains XUID, PlayFabID, and cape data (>= 16384 + 8192 bytes)
    assert(pl_body.len > 16384 + 8192);
    assert(bedrock_packets::contains_bytes(pl_body, "2535412345678901"));
    assert(bedrock_packets::contains_bytes(pl_body, "PF12345678"));
    assert(bedrock_packets::contains_bytes(pl_body, "migrator-cape"));

    // 4) Bedrock encode_player_skin_full + decode_player_skin_with_cape roundtrip
    var sk_pkt: u8[>..] = [];
    bedrock_packets::encode_player_skin_full(
        sk_pkt,
        uuid,
        42,
        alex,
        64,
        64,
        true,
        cape,
        64,
        32,
        "founder-cape",
    );
    var sk_body: u8[>..] = [];
    let sk_id, sk_ok = unwrap_bedrock_packet(sk_pkt, sk_body);
    assert(sk_ok && sk_id == bedrock_packets::PK_PLAYER_SKIN);
    var dec_skin: u8[>..] = [];
    var dec_cape: u8[>..] = [];
    let dw, dh, dslim, dcw, dch, dok = bedrock_packets::decode_player_skin_with_cape(sk_body, dec_skin, dec_cape);
    assert(dok && dw == 64 && dh == 64 && dslim);
    assert(dec_skin.len == 16384);
    assert(dcw == 64 && dch == 32 && dec_cape.len == 8192);
    assert(dec_cape[0] == 0xDD && dec_cape[1] == 0x22 && dec_cape[2] == 0x22 && dec_cape[3] == 0xFF);
}

fn test_bedrock_creative_content() {
    var cc: u8[>..] = [];
    bedrock_packets::encode_creative_content(cc);
    assert(cc.len > 100 && cc[0] == bedrock_packets::RAK_GAME_BATCH);
    let cnt = bedrock_packets::creative_item_count();
    assert(cnt > 100);
    let first_item = bedrock_packets::creative_item_id_by_net_id(1);
    assert(first_item != 0);
    assert(bedrock_packets::creative_item_id_by_net_id(0) == 0);

    var pk_body: u8[>..] = [];
    let pk_id, cc_ok = unwrap_bedrock_packet(cc, pk_body);
    assert(cc_ok && pk_id == bedrock_packets::PK_CREATIVE_CONTENT);
    let grp_cnt, _, ok_g = codec::read_i32(pk_body, 0);
    assert(ok_g && grp_cnt == 4);
}

fn test_vanilla_mob_stats() {
    // Representative canonical Java 26.3 max_health & movement_speed overrides
    assert(mob::vanilla_entity_max_health(146) == 500.0 && mob::vanilla_entity_move_speed(146) == 0.3);  // warden
    assert(mob::vanilla_entity_max_health(31) == 1.0 && mob::vanilla_entity_move_speed(31) == 0.4);      // creaking
    assert(mob::vanilla_entity_max_health(19) == 32.0 && mob::vanilla_entity_move_speed(19) == 0.09);    // camel
    assert(mob::vanilla_entity_max_health(122) == 14.0 && mob::vanilla_entity_move_speed(122) == 0.09);  // sniffer
    assert(mob::vanilla_entity_max_health(4) == 12.0 && mob::vanilla_entity_move_speed(4) == 0.14);      // armadillo
    assert(mob::vanilla_entity_max_health(56) == 10.0 && mob::vanilla_entity_move_speed(56) == 0.25);    // frog
    assert(mob::vanilla_entity_max_health(59) == 20.0 && mob::vanilla_entity_move_speed(59) == 0.05);    // happy_ghast
    assert(mob::vanilla_entity_max_health(65) == 40.0 && mob::vanilla_entity_move_speed(65) == 0.3);     // hoglin
    assert(mob::vanilla_entity_max_health(153) == 40.0 && mob::vanilla_entity_move_speed(153) == 0.3);   // zoglin
    assert(mob::vanilla_entity_max_health(132) == 20.0 && mob::vanilla_entity_move_speed(132) == 0.175); // strider
    assert(mob::vanilla_entity_max_health(2) == 20.0 && mob::vanilla_entity_move_speed(2) == 0.1);       // allay
    assert(mob::vanilla_entity_max_health(7) == 14.0 && mob::vanilla_entity_move_speed(7) == 1.0);       // axolotl
    assert(mob::vanilla_entity_max_health(62) == 10.0 && mob::vanilla_entity_move_speed(62) == 0.7);     // glow_squid
    assert(mob::vanilla_entity_max_health(63) == 10.0 && mob::vanilla_entity_move_speed(63) == 0.4);     // goat
    assert(mob::vanilla_entity_max_health(47) == 24.0 && mob::vanilla_entity_move_speed(47) == 0.5);     // evoker
    assert(mob::vanilla_entity_max_health(144) == 24.0 && mob::vanilla_entity_move_speed(144) == 0.35);  // vindicator
    assert(mob::vanilla_entity_max_health(142) == 14.0 && mob::vanilla_entity_move_speed(142) == 1.0);   // vex
    assert(mob::vanilla_entity_max_health(36) == 10.0 && mob::vanilla_entity_move_speed(36) == 1.2);     // dolphin
    assert(mob::vanilla_entity_max_health(141) == 30.0 && mob::vanilla_entity_move_speed(141) == 0.25);  // turtle
    assert(mob::vanilla_entity_max_health(99) == 6.0 && mob::vanilla_entity_move_speed(99) == 0.4);      // parrot
    assert(mob::vanilla_entity_max_health(67) == 53.0 && mob::vanilla_entity_move_speed(67) == 0.225);   // horse
    assert(mob::vanilla_entity_max_health(37) == 53.0 && mob::vanilla_entity_move_speed(37) == 0.175);   // donkey
    assert(mob::vanilla_entity_max_health(88) == 53.0 && mob::vanilla_entity_move_speed(88) == 0.175);   // mule
    assert(mob::vanilla_entity_max_health(79) == 30.0 && mob::vanilla_entity_move_speed(79) == 0.175);   // llama
    assert(mob::vanilla_entity_max_health(16) == 16.0 && mob::vanilla_entity_move_speed(16) == 0.25);    // bogged
    assert(mob::vanilla_entity_max_health(102) == 16.0 && mob::vanilla_entity_move_speed(102) == 0.35);  // piglin
    assert(mob::vanilla_entity_max_health(39) == 20.0 && mob::vanilla_entity_move_speed(39) == 0.23);    // drowned
}
