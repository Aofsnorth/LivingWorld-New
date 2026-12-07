// Vanilla Parity Unit Tests: 128-bit 5-tab Advancements & wire packets, announceAdvancements gamerule,
// Skin & Cape normalization/default generation/Bedrock PlayerList & PlayerSkin codecs, and Bedrock CreativeContent.
namespace test_vanilla_parity;

import std;
import binary;
import lw.world.chunk;
import lw.world.light;
import lw.world.hunger;
import lw.world.fire;
import lw.world.convert;
import lw.world.worldgen.spline;
import lw.world.worldgen.density;
import lw.world.worldgen.features;
import lw.world.worldgen.nether_end;
import lw.world.worldgen.structures;
import lw.world.world;
import lw.world.persistence;
import lw.world.persistence_upgrade;
import lw.world.fluid;
import lw.world.terrain;
import lw.world.dimension;
import lw.world.randomticks;
import lw.world.weather;
import lw.world.crack;
import lw.world.fluid_flow;
import lw.world.interact;
import lw.world.redstone;
import lw.entity.player;
import lw.entity.player.persistence;
import lw.entity.drops;
import lw.entity.falling;
import lw.entity.mob;
import lw.entity.mob.vanilla_registry;
import lw.entity.mobspawn;
import lw.entity.pathfind;
import lw.entity.boat;
import lw.entity.spatial_push;
import lw.entity.vehicle.minecart;
import lw.entity.combat_sim;
import lw.entity.boss;
import lw.entity.villager;
import lw.entity.raid;
import lw.gameplay.blocks;
import lw.gameplay.combat;
import lw.gameplay.item;
import lw.gameplay.container;
import lw.gameplay.permission;
import lw.gameplay.anticheat;
import lw.gameplay.enchant;
import lw.gameplay.experience;
import lw.plugin.types;
import lw.plugin.plugin;
import lw.plugin.datapack_loader;
import lw.plugin.datapack_runtime;
import lw.command.command;
import lw.command.data.advancement_data;
import lw.command.state.advancement;
import lw.command.state.gamerule;
import lw.protocol.codec;
import lw.protocol.nbt;
import lw.protocol.resourcepack;
import lw.protocol.skinbridge;
import lw.core.config;
import lw.core.net;
import lw.protocol.blockconv;
import lw.protocol.java;
import lw.protocol.java.respawn;
import lw.protocol.java_packets;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;
import lw.protocol.bedrock_packets.subchunk_enc;
import lw.protocol.crossplay;
import lw.server.tick_boss_raid;

fn run_all() {
    test_advancements_128bit_and_wire_packets();
    test_announce_advancements_gamerule();
    test_skin_and_cape_codecs();
    test_bedrock_creative_content();
    test_vanilla_mob_stats();
    test_wave74_75_lwc4_and_campfire();
    test_wave74_75_mob_iframe_and_multidim();
    test_wave74_75_bedrock_and_player_json();
    test_wave76_parity();
    test_wave77_parity();
    test_wave78_parity();
    test_wave79_parity();
    test_wave80_parity();
    test_wave81_parity();
    test_wave82_parity();
    test_wave82b_parity();
    test_wave83_parity();
    test_wave84_parity();
    test_wave85a_parity();
    test_wave85b_parity();
    test_wave86_parity();
    test_wave87_parity();
    test_wave88_parity();
    test_wave89_parity();
    test_wave90_parity();
    test_wave91_parity();
    test_wave92_parity();
    test_wave93_parity();
    test_wave94_parity();
    test_wave95_parity();
    test_wave96_parity();
    test_wave97_parity();
    test_wave98_parity();
    test_wave99_parity();
    test_wave100_parity();
    test_wave101_parity();
    test_wave102_parity();
    test_wave103_parity();
    test_wave104a_parity();
    test_wave104b_parity();
    test_wave104c_parity();
    test_wave104d_parity();
    test_wave104e_parity();
    test_wave104f_parity();
    test_wave104g_parity();
    test_wave104i_parity();
    test_vp_w12_06_immediate_respawn_and_falling_sync();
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

fn test_wave74_75_lwc4_and_campfire() {
    // 1. LWC4 preserves potion_id (including 0 = minecraft:water) while LWC3 remains decodable.
    var src = container::Store {};
    let ci = container::ensure_chest(src, 1, 64, 2);
    src.chests[ci].slots[0] = item::ItemStack { item_id: 1, count: 1, potion_id: 0 };
    src.chests[ci].slots[1] = item::ItemStack { item_id: 1, count: 1, potion_id: 11 };
    src.chests[ci].slots[2] = item::ItemStack { item_id: 2, count: 5, potion_id: -1 };

    var buf4: u8[>..] = [];
    container::encode_lwc4(src, buf4);
    var dst4 = container::Store {};
    assert(container::decode_lwc(buf4, dst4));
    assert(dst4.chests.len == 1);
    assert(dst4.chests[0].slots[0].potion_id == 0);
    assert(dst4.chests[0].slots[1].potion_id == 11);
    assert(dst4.chests[0].slots[2].potion_id == -1 && dst4.chests[0].slots[2].count == 5);

    var buf3: u8[>..] = [];
    container::encode_lwc3(src, buf3);
    var dst3 = container::Store {};
    assert(container::decode_lwc(buf3, dst3));
    assert(dst3.chests.len == 1 && dst3.chests[0].slots[2].count == 5);

    // 2. Campfire cooks for 600 ticks when lit and cools down -2 ticks/tick when unlit.
    var food_id: u16 = 0;
    for id in 1..2000 {
        if container::campfire_cook_result(id as u16) != item::ITEM_AIR {
            food_id = id as u16;
            break;
        }
    }
    assert(food_id != 0);
    let cooked_id = container::campfire_cook_result(food_id);
    var cf = container::Store {};
    assert(container::campfire_add_item(cf, 4, 64, 4, food_id));
    var drops: container::CampfireCookDrop[>..] = [];
    for _ in 10 {
        let _ = container::tick_campfires(cf, drops);
    }
    assert(drops.len == 0 && cf.campfires[0].cook_ticks[0] == 10);
    assert(container::campfire_set_lit(cf, 4, 64, 4, false));
    for _ in 3 {
        let _ = container::tick_campfires(cf, drops);
    }
    assert(cf.campfires[0].cook_ticks[0] == 4);
    for _ in 5 {
        let _ = container::tick_campfires(cf, drops);
    }
    assert(cf.campfires[0].cook_ticks[0] == 0);
    assert(container::campfire_set_lit(cf, 4, 64, 4, true));
    for _ in 599 {
        let _ = container::tick_campfires(cf, drops);
    }
    assert(drops.len == 0);
    let done = container::tick_campfires(cf, drops);
    assert(done == 1 && drops.len == 1 && drops[0].item.item_id == cooked_id && drops[0].item.count == 1);
}

fn test_wave74_75_mob_iframe_and_multidim() {
    // 1. Mob I-frame higher-damage delta override (Vanilla LivingEntity.hurt).
    var ms = mob::Store {};
    let _ = mob::spawn(ms, mob::MobKind.Zombie, 0.0, 64.0, 0.0);
    assert(ms.mobs.len == 1);
    let start_hp = ms.mobs[0].health;
    let _, hit1, _ = mob::damage_mob_by_attacker(ms, 0, 1, 4.0, 0.0, 0.0);
    assert(hit1 && ms.mobs[0].health == start_hp - 4.0);
    assert(!mob::can_override_iframe(ms.mobs[0], 3.0));
    let _, hit_low, _ = mob::damage_mob_by_attacker(ms, 0, 1, 3.0, 0.0, 0.0);
    assert(!hit_low && ms.mobs[0].health == start_hp - 4.0);
    assert(mob::can_override_iframe(ms.mobs[0], 7.0));
    let _, hit_hi, _ = mob::damage_mob_by_attacker(ms, 0, 1, 7.0, 0.0, 0.0);
    assert(hit_hi && ms.mobs[0].health == start_hp - 7.0);

    // 2. Multi-dim explosion isolation & raycast_source_dim & water/lava reaction.
    var w = world::World {};
    var pmgr = player::Manager {};
    world::set_block_dim(w, world::DIM_OVERWORLD, 16, 64, 16, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 16, 64, 16, blocks::STONE);
    let _ = combat_sim::explode_dim(w, world::DIM_NETHER, pmgr, 16.5, 64.5, 16.5, 4.0);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 16, 64, 16) == blocks::STONE);
    assert(world::get_block_dim(w, world::DIM_NETHER, 16, 64, 16) == blocks::AIR);

    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 66, 30, blocks::AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 65, 30, blocks::AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 64, 30, blocks::AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 63, 30, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 62, 30, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 61, 30, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 30, 66, 30, blocks::AIR);
    world::set_block_dim(w, world::DIM_NETHER, 30, 65, 30, blocks::AIR);
    world::set_block_dim(w, world::DIM_NETHER, 30, 64, 30, blocks::LAVA);
    let _, _, _, _, hit_ow = fluid::raycast_source_dim(w, world::DIM_OVERWORLD, 30.5, 66.5, 30.5, 0.0, 90.0, 5.0);
    let rx, ry, rz, rbid, hit_ne = fluid::raycast_source_dim(w, world::DIM_NETHER, 30.5, 66.5, 30.5, 0.0, 90.0, 5.0);
    assert(!hit_ow && hit_ne && rx == 30 && ry == 64 && rz == 30 && rbid == blocks::LAVA);

    // 3. Fluid water + lava immediate & flowing reaction in walled channel.
    for fx in 7..12 {
        world::set_block_dim(w, world::DIM_OVERWORLD, fx as i32, 63, 4, blocks::STONE);
        world::set_block_dim(w, world::DIM_OVERWORLD, fx as i32, 64, 3, blocks::STONE);
        world::set_block_dim(w, world::DIM_OVERWORLD, fx as i32, 64, 5, blocks::STONE);
        world::set_block_dim(w, world::DIM_OVERWORLD, fx as i32, 64, 4, blocks::AIR);
    }
    world::set_block_dim(w, world::DIM_OVERWORLD, 7, 64, 4, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 11, 64, 4, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 8, 64, 4, blocks::WATER);
    world::set_block_dim(w, world::DIM_OVERWORLD, 9, 64, 4, blocks::LAVA);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 9, 64, 4) == blocks::OBSIDIAN);
    world::set_block_dim(w, world::DIM_OVERWORLD, 9, 64, 4, blocks::LAVA + 2);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 9, 64, 4) == blocks::COBBLESTONE);
    // Flowing water reaction across 1-block gap when channel is walled.
    world::set_block_dim(w, world::DIM_OVERWORLD, 9, 64, 4, blocks::AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 10, 64, 4, blocks::LAVA);
    for _ in 20 {
        world::tick(w);
        let _ = fluid::tick_scheduled(w);
    }
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 10, 64, 4) == blocks::OBSIDIAN);
}

fn write_stack_act_hdr(out: u8[>..]&, aid: u8) {
    let v: u32 = if aid >= 9 { ((aid as i32) - 2) as u32 } else { aid };
    codec::write_u32(out, v);
    out.push(0); // legacyID
}

fn test_wave74_75_bedrock_and_player_json() {
    // 1. Bedrock spectator wire gamemode mapping (3 -> 6, 6 -> 6).
    assert(bedrock_packets::spawn_pkt_wire_gamemode(3) == 6);
    assert(bedrock_packets::spawn_pkt_wire_gamemode(6) == 6);
    assert(bedrock_packets::spawn_pkt_wire_gamemode(0) == 0);

    // 2. StackAction decode for BeaconPayment, CraftGrindstone, CraftLoom.
    var payload: u8[>..] = [];
    codec::write_u32(payload, 1); // 1 request
    codec::write_zigzag32(payload, 42); // request_id
    codec::write_u32(payload, 3); // 3 actions

    write_stack_act_hdr(payload, bedrock_packets::STACK_ACT_BEACON_PAYMENT);
    codec::write_zigzag32(payload, 1);  // Speed
    codec::write_zigzag32(payload, 10); // Regeneration

    write_stack_act_hdr(payload, bedrock_packets::STACK_ACT_CRAFT_GRINDSTONE);
    binary::write_i32le(payload, 77); // recipe_net_id
    payload.push(1);                  // times_crafted
    codec::write_zigzag32(payload, 5); // repair_cost

    write_stack_act_hdr(payload, bedrock_packets::STACK_ACT_CRAFT_LOOM);
    codec::write_string(payload, "cre");
    payload.push(2); // times_crafted

    codec::write_u32(payload, 0);    // filter strings count
    binary::write_i32le(payload, 0); // filter cause

    var reqs: bedrock_packets::StackRequest[>..] = [];
    assert(bedrock_packets::decode_item_stack_requests(payload, reqs));
    assert(reqs.len == 1 && reqs[0].request_id == 42 && reqs[0].actions.len == 3);
    assert(reqs[0].actions[0].kind == bedrock_packets::STACK_ACT_BEACON_PAYMENT);
    assert(reqs[0].actions[0].primary_effect == 1 && reqs[0].actions[0].secondary_effect == 10);
    assert(reqs[0].actions[1].kind == bedrock_packets::STACK_ACT_CRAFT_GRINDSTONE);
    assert(reqs[0].actions[1].recipe_net_id == 77 && reqs[0].actions[1].repair_cost == 5);
    assert(reqs[0].actions[2].kind == bedrock_packets::STACK_ACT_CRAFT_LOOM);
    assert(reqs[0].actions[2].pattern_id == "cre" && reqs[0].actions[2].times_crafted == 2);

    // 3. Player JSON persistence round-trip for PotionID (including 0 = water vs -1 omitted) & EnderItems.
    var p_out = player::Player {};
    p_out.username = "Tester";
    p_out.inventory[0] = item::ItemStack { item_id: 1, count: 1, potion_id: 0 };
    p_out.inventory[1] = item::ItemStack { item_id: 2, count: 4, potion_id: -1 };
    p_out.inventory[2] = item::ItemStack { item_id: 3, count: 1, potion_id: 12 };
    p_out.ender_chest[5] = item::ItemStack { item_id: 10, count: 3, potion_id: 9 };

    var js: u8[>..] = [];
    player_persistence::write_player_json(p_out, js);

    var p_in = player::Player {};
    p_in.ender_chest[0] = item::ItemStack { item_id: 99, count: 1, potion_id: -1 };
    assert(player_persistence::apply_player_json(js, p_in));
    assert(p_in.inventory[0].potion_id == 0);
    assert(p_in.inventory[1].potion_id == -1 && p_in.inventory[1].count == 4);
    assert(p_in.inventory[2].potion_id == 12);
    assert(item::is_empty(p_in.ender_chest[0]));
    assert(p_in.ender_chest[5].item_id == 10 && p_in.ender_chest[5].count == 3 && p_in.ender_chest[5].potion_id == 9);
}

fn w76_find_bytes(hay: const u8[:], needle: const u8[:]) -> i64 {
    if needle.len == 0 || needle.len > hay.len {
        return -1;
    }
    var i: i64 = 0;
    while i <= hay.len - needle.len {
        var ok = true;
        var j: i64 = 0;
        while j < needle.len {
            if hay[i + j] != needle[j] {
                ok = false;
                break;
            }
            j++;
        }
        if ok {
            return i;
        }
        i++;
    }
    return -1;
}

fn test_wave76_parity() {
    // 1. Player JSON Dimension persistence: omit default 0, round-trip -1/1, reset stale, reject invalid.
    var p0 = player::Player {};
    p0.username = "DimZero";
    p0.dim = 0;
    var j0: u8[>..] = [];
    player_persistence::write_player_json(p0, j0);
    assert(w76_find_bytes(j0, "\"Dimension\"") < 0);

    var p_stale = player::Player {};
    p_stale.dim = 1;
    assert(player_persistence::apply_player_json(j0, p_stale));
    assert(p_stale.dim == 0);

    var pn = player::Player {};
    pn.username = "DimNether";
    pn.dim = -1;
    var jn: u8[>..] = [];
    player_persistence::write_player_json(pn, jn);
    assert(w76_find_bytes(jn, "\"Dimension\":-1") >= 0);
    var pn_in = player::Player {};
    assert(player_persistence::apply_player_json(jn, pn_in));
    assert(pn_in.dim == -1);

    var pe = player::Player {};
    pe.username = "DimEnd";
    pe.dim = 1;
    var je: u8[>..] = [];
    player_persistence::write_player_json(pe, je);
    assert(w76_find_bytes(je, "\"Dimension\":1") >= 0);
    var pe_in = player::Player {};
    assert(player_persistence::apply_player_json(je, pe_in));
    assert(pe_in.dim == 1);

    var p_bad = player::Player {};
    p_bad.dim = -1;
    assert(player_persistence::apply_player_json("{\"Dimension\":2}", p_bad));
    assert(p_bad.dim == 0);
    p_bad.dim = 1;
    assert(player_persistence::apply_player_json("{\"Dimension\":-2}", p_bad));
    assert(p_bad.dim == 0);
    p_bad.dim = 1;
    assert(player_persistence::apply_player_json("{\"Dimension\":1.5}", p_bad));
    assert(p_bad.dim == 0);
    p_bad.dim = -1;
    assert(player_persistence::apply_player_json("{\"Dimension\":\"nether\"}", p_bad));
    assert(p_bad.dim == 0);

    // 2. Bedrock BlockActorData (0x38) double-chest pairing NBT encoder (lead & follower).
    var pkt_lead: u8[>..] = [];
    bedrock_packets::encode_chest_pair_block_actor_data(pkt_lead, 10, 64, -5, 11, -5, true);
    var body_lead: u8[>..] = [];
    let pk_lead, ok_lead = unwrap_bedrock_packet(pkt_lead, body_lead);
    assert(ok_lead && pk_lead == bedrock_packets::PK_BLOCK_ACTOR_DATA);
    var hdr: u8[>..] = [];
    codec::write_zigzag32(hdr, 10);
    codec::write_zigzag32(hdr, 64);
    codec::write_zigzag32(hdr, -5);
    assert(w76_find_bytes(body_lead, hdr) == 0);
    assert(w76_find_bytes(body_lead, "Chest") >= 0);

    var exp_lead: u8[>..] = [];
    exp_lead.push(1); // TAG_Byte
    codec::write_string(exp_lead, "pairlead");
    exp_lead.push(1);
    exp_lead.push(3); // TAG_Int
    codec::write_string(exp_lead, "pairx");
    codec::write_zigzag32(exp_lead, 11);
    exp_lead.push(3); // TAG_Int
    codec::write_string(exp_lead, "pairz");
    codec::write_zigzag32(exp_lead, -5);
    assert(w76_find_bytes(body_lead, exp_lead) >= 0);

    var pkt_sub: u8[>..] = [];
    bedrock_packets::encode_chest_pair_block_actor_data(pkt_sub, 11, 64, -5, 10, -5, false);
    var body_sub: u8[>..] = [];
    let pk_sub, ok_sub = unwrap_bedrock_packet(pkt_sub, body_sub);
    assert(ok_sub && pk_sub == bedrock_packets::PK_BLOCK_ACTOR_DATA);
    var exp_sub: u8[>..] = [];
    exp_sub.push(1); // TAG_Byte
    codec::write_string(exp_sub, "pairlead");
    exp_sub.push(0);
    exp_sub.push(3); // TAG_Int
    codec::write_string(exp_sub, "pairx");
    codec::write_zigzag32(exp_sub, 10);
    exp_sub.push(3); // TAG_Int
    codec::write_string(exp_sub, "pairz");
    codec::write_zigzag32(exp_sub, -5);
    assert(w76_find_bytes(body_sub, exp_sub) >= 0);

    // 3. Campfire unlit add + pop_all on break preserves raw food without cooking while unlit.
    var cs = container::Store {};
    let beef = item::id_by_name("minecraft:beef");
    assert(beef != item::ITEM_AIR);
    assert(container::campfire_add_item(cs, 4, 65, 9, beef));
    container::campfire_set_lit(cs, 4, 65, 9, false);
    let cf_idx = container::find_campfire(cs, 4, 65, 9);
    assert(cf_idx >= 0 && !cs.campfires[cf_idx].lit);
    var popped: container::CampfireCookDrop[>..] = [];
    let n_pop = container::campfire_pop_all(cs, 4, 65, 9, popped);
    assert(n_pop == 1 && popped.len == 1 && popped[0].item.item_id == beef && popped[0].item.count == 1);
    assert(container::remove_campfire(cs, 4, 65, 9));
    assert(container::find_campfire(cs, 4, 65, 9) < 0);
}

fn test_wave77_parity() {
    // 1. Ground drop spawn & merge preserve and isolate distinct potion_id values.
    let tipped = item::id_by_name("minecraft:tipped_arrow");
    assert(tipped != item::ITEM_AIR);
    var ds = drops::Store {};
    let id_a = drops::spawn(ds, 10.5, 64.0, 10.5, item::ItemStack { item_id: tipped, count: 2, durability: 0, potion_id: 5 });
    let id_b = drops::spawn(ds, 10.5, 64.0, 10.5, item::ItemStack { item_id: tipped, count: 4, durability: 0, potion_id: 9 });
    assert(id_a > 0 && id_b > 0 && id_a != id_b);
    let id_a2 = drops::spawn(ds, 10.5, 64.0, 10.5, item::ItemStack { item_id: tipped, count: 3, durability: 0, potion_id: 5 });
    assert(id_a2 == id_a);
    var cnt_p5:  i32 = 0;
    var cnt_p9:  i32 = 0;
    var alive_n: i32 = 0;
    for d in ds.items {
        if !d.alive { continue; }
        alive_n++;
        if d.stack.potion_id == 5 { cnt_p5 += d.stack.count; }
        if d.stack.potion_id == 9 { cnt_p9 += d.stack.count; }
    }
    assert(alive_n == 2 && cnt_p5 == 5 && cnt_p9 == 4);

    // Distinct potion_id drops must stay separate across drops::merge_nearby_drops, while matching ones merge.
    let id_b2 = drops::spawn(ds, 20.5, 64.0, 20.5, item::ItemStack { item_id: tipped, count: 6, durability: 0, potion_id: 9 });
    assert(id_b2 != id_b);
    for &d in ds.items {
        if d.id == id_b2 {
            d.x = 10.5;
            d.y = 64.0;
            d.z = 10.5;
        }
    }
    drops::merge_nearby_drops(ds);
    cnt_p5 = 0;
    cnt_p9 = 0;
    alive_n = 0;
    for d in ds.items {
        if !d.alive { continue; }
        alive_n++;
        if d.stack.potion_id == 5 { cnt_p5 += d.stack.count; }
        if d.stack.potion_id == 9 { cnt_p9 += d.stack.count; }
    }
    assert(alive_n == 2 && cnt_p5 == 5 && cnt_p9 == 10);

    // 2. Bedrock StartGame encodes requested wire dimension (0=Overworld, 1=Nether, 2=End).
    var sg_def:    u8[>..] = [];
    var sg_ow:     u8[>..] = [];
    var sg_nether: u8[>..] = [];
    var sg_end:    u8[>..] = [];
    bedrock_packets::encode_start_game_with_weather(sg_def, 7, 0, 1.0, 65.0, 2.0, 12345, "LW", 0.0, 0.0);
    bedrock_packets::encode_start_game_with_weather_dim(sg_ow, 7, 0, 1.0, 65.0, 2.0, 12345, "LW", 0.0, 0.0, 0);
    bedrock_packets::encode_start_game_with_weather_dim(sg_nether, 7, 0, 1.0, 65.0, 2.0, 12345, "LW", 0.0, 0.0, 1);
    bedrock_packets::encode_start_game_with_weather_dim(sg_end, 7, 0, 1.0, 65.0, 2.0, 12345, "LW", 0.0, 0.0, 2);
    assert(sg_def.len == sg_ow.len);
    for i in sg_def.len { assert(sg_def[i] == sg_ow[i]); }

    var b_ow: u8[>..] = [];
    var b_ne: u8[>..] = [];
    var b_en: u8[>..] = [];
    let pk_ow, ok_ow = unwrap_bedrock_packet(sg_ow, b_ow);
    let pk_ne, ok_ne = unwrap_bedrock_packet(sg_nether, b_ne);
    let pk_en, ok_en = unwrap_bedrock_packet(sg_end, b_en);
    assert(ok_ow && pk_ow == bedrock_packets::PK_START_GAME);
    assert(ok_ne && pk_ne == bedrock_packets::PK_START_GAME);
    assert(ok_en && pk_en == bedrock_packets::PK_START_GAME);
    var marker: u8[>..] = [];
    codec::write_string(marker, "plains");
    let pos_ow = w76_find_bytes(b_ow, marker);
    let pos_ne = w76_find_bytes(b_ne, marker);
    let pos_en = w76_find_bytes(b_en, marker);
    assert(pos_ow > 0 && pos_ne == pos_ow && pos_en == pos_ow);
    let dim_off = pos_ow + marker.len;
    // zigzag32(0)=0, zigzag32(1)=2, zigzag32(2)=4
    assert(b_ow[dim_off] == 0);
    assert(b_ne[dim_off] == 2);
    assert(b_en[dim_off] == 4);
}

fn test_wave78_parity() {
    // 1. Container & hopper insert/transfer preserve and isolate distinct potion_id values.
    let tipped = item::id_by_name("minecraft:tipped_arrow");
    assert(tipped != item::ITEM_AIR);
    var cs = container::Store {};

    let ci = container::ensure_chest(cs, 1, 64, 1);
    assert(ci >= 0);
    assert(container::chest_insert_stack(cs, ci, item::ItemStack { item_id: tipped, count: 2, durability: 0, potion_id: 5 }) == 0);
    assert(container::chest_insert_stack(cs, ci, item::ItemStack { item_id: tipped, count: 4, durability: 0, potion_id: 9 }) == 0);
    assert(container::chest_insert_stack(cs, ci, item::ItemStack { item_id: tipped, count: 3, durability: 0, potion_id: 5 }) == 0);
    assert(container::chest_occupied_slots(cs, ci) == 2);
    assert(cs.chests[ci].slots[0].count == 5 && cs.chests[ci].slots[0].potion_id == 5);
    assert(cs.chests[ci].slots[1].count == 4 && cs.chests[ci].slots[1].potion_id == 9);

    let hi = container::ensure_hopper(cs, 2, 64, 1);
    assert(hi >= 0);
    assert(container::hopper_insert_stack(cs, hi, item::ItemStack { item_id: tipped, count: 2, durability: 0, potion_id: 5 }) == 0);
    assert(container::hopper_insert_stack(cs, hi, item::ItemStack { item_id: tipped, count: 4, durability: 0, potion_id: 9 }) == 0);
    assert(container::hopper_insert_stack(cs, hi, item::ItemStack { item_id: tipped, count: 1, durability: 0, potion_id: 5 }) == 0);
    assert(container::hopper_occupied_slots(cs, hi) == 2);
    let hs0 = container::hopper_get_slot(cs, hi, 0);
    let hs1 = container::hopper_get_slot(cs, hi, 1);
    assert(hs0.count == 3 && hs0.potion_id == 5);
    assert(hs1.count == 4 && hs1.potion_id == 9);

    let di = container::ensure_dispenser(cs, 3, 64, 1, false);
    assert(di >= 0);
    assert(container::dispenser_insert_stack(cs, di, item::ItemStack { item_id: tipped, count: 2, durability: 0, potion_id: 5 }) == 0);
    assert(container::dispenser_insert_stack(cs, di, item::ItemStack { item_id: tipped, count: 3, durability: 0, potion_id: 9 }) == 0);
    assert(container::dispenser_insert_stack(cs, di, item::ItemStack { item_id: tipped, count: 2, durability: 0, potion_id: 9 }) == 0);
    assert(container::dispenser_occupied_slots(cs, di) == 2);
    let ds0 = container::dispenser_get_slot(cs, di, 0);
    let ds1 = container::dispenser_get_slot(cs, di, 1);
    assert(ds0.count == 2 && ds0.potion_id == 5);
    assert(ds1.count == 5 && ds1.potion_id == 9);

    // hopper_insert_one_ex + push/pull round-trip with chest preserves potion_id.
    var h_src = container::HopperData { active: true };
    assert(container::hopper_insert_one_ex(h_src, tipped, 0, 5));
    assert(container::hopper_insert_one_ex(h_src, tipped, 0, 9));
    assert(container::hopper_insert_one_ex(h_src, tipped, 0, 5));
    assert(h_src.slots[0].count == 2 && h_src.slots[0].potion_id == 5);
    assert(h_src.slots[1].count == 1 && h_src.slots[1].potion_id == 9);
    let ci2 = container::ensure_chest(cs, 4, 64, 1);
    assert(container::hopper_push_to_chest(cs, h_src, ci2));
    assert(container::hopper_push_to_chest(cs, h_src, ci2));
    assert(container::hopper_push_to_chest(cs, h_src, ci2));
    assert(container::chest_occupied_slots(cs, ci2) == 2);
    assert(cs.chests[ci2].slots[0].count == 2 && cs.chests[ci2].slots[0].potion_id == 5);
    assert(cs.chests[ci2].slots[1].count == 1 && cs.chests[ci2].slots[1].potion_id == 9);
    var h_dst = container::HopperData { active: true };
    assert(container::hopper_pull_from_chest(cs, h_dst, ci2));
    assert(container::hopper_pull_from_chest(cs, h_dst, ci2));
    assert(container::hopper_pull_from_chest(cs, h_dst, ci2));
    assert(h_dst.slots[0].count == 2 && h_dst.slots[0].potion_id == 5);
    assert(h_dst.slots[1].count == 1 && h_dst.slots[1].potion_id == 9);

    // 2. Hopper <-> Brewing Stand potion bottle round-trip preserves potion_id.
    let pot = item::id_by_name("minecraft:potion");
    assert(pot != item::ITEM_AIR);
    var brew = container::BrewingStandData { active: true };
    var h_bin = container::HopperData { active: true };
    assert(container::hopper_insert_one_ex(h_bin, pot, 0, 5));
    assert(container::hopper_push_to_brewing_stand(h_bin, brew, container::HopperFace.Side));
    var h_bout = container::HopperData { active: true };
    assert(container::hopper_pull_from_brewing_stand(h_bout, brew));
    assert(h_bout.slots[0].item_id == pot && h_bout.slots[0].count == 1 && h_bout.slots[0].potion_id == 5);

    // 3. Dimension-keyed jukebox & lectern storage isolates Overworld vs Nether at identical coords.
    interact::reset_functional_state();
    let disc_ow = item::id_by_name("minecraft:music_disc_cat");
    let disc_ne = item::id_by_name("minecraft:music_disc_blocks");
    let disc_fb = item::id_by_name("minecraft:music_disc_13");
    assert(disc_ow != item::ITEM_AIR && disc_ne != item::ITEM_AIR && disc_fb != item::ITEM_AIR);
    interact::store_jukebox_disc_dim(world::DIM_OVERWORLD, 12, 64, 12, disc_ow);
    interact::store_jukebox_disc_dim(world::DIM_NETHER, 12, 64, 12, disc_ne);
    assert(interact::take_jukebox_disc_dim(world::DIM_NETHER, 12, 64, 12) == disc_ne);
    assert(interact::take_jukebox_disc_dim(world::DIM_NETHER, 12, 64, 12) == disc_fb);
    assert(interact::take_jukebox_disc_dim(world::DIM_OVERWORLD, 12, 64, 12) == disc_ow);

    let book_ow = item::id_by_name("minecraft:book");
    let book_ne = item::id_by_name("minecraft:written_book");
    let book_fb = item::id_by_name("minecraft:writable_book");
    assert(book_ow != item::ITEM_AIR && book_ne != item::ITEM_AIR && book_fb != item::ITEM_AIR);
    interact::store_lectern_book_dim(world::DIM_OVERWORLD, 12, 64, 12, book_ow);
    interact::store_lectern_book_dim(world::DIM_NETHER, 12, 64, 12, book_ne);
    assert(interact::take_lectern_book_dim(world::DIM_NETHER, 12, 64, 12) == book_ne);
    assert(interact::take_lectern_book_dim(world::DIM_NETHER, 12, 64, 12) == book_fb);
    assert(interact::take_lectern_book_dim(world::DIM_OVERWORLD, 12, 64, 12) == book_ow);

    // 4. Multi-dim door & functional block interactions in Nether do not mutate Overworld.
    var w = world::World {};
    let oak_lo = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=lower,hinge=left,open=false,powered=false]") as u16;
    let oak_hi = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=upper,hinge=left,open=false,powered=false]") as u16;
    let oak_lo_open = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=lower,hinge=left,open=true,powered=false]") as u16;
    let oak_hi_open = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=upper,hinge=left,open=true,powered=false]") as u16;
    world::set_block_dim(w, world::DIM_OVERWORLD, 10, 64, 10, oak_lo);
    world::set_block_dim(w, world::DIM_OVERWORLD, 10, 65, 10, oak_hi);
    world::set_block_dim(w, world::DIM_NETHER, 10, 64, 10, oak_lo);
    world::set_block_dim(w, world::DIM_NETHER, 10, 65, 10, oak_hi);
    let dr = interact::interact_door_dim(w, world::DIM_NETHER, 10, 64, 10);
    assert(dr.handled && dr.block_changed && dr.has_second_block);
    assert(world::get_block_dim(w, world::DIM_NETHER, 10, 64, 10) == oak_lo_open);
    assert(world::get_block_dim(w, world::DIM_NETHER, 10, 65, 10) == oak_hi_open);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 10, 64, 10) == oak_lo);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 10, 65, 10) == oak_hi);

    let cauldron_id = blocks::id_by_state_str("minecraft:cauldron") as u16;
    let water_bkt = item::id_by_name("minecraft:water_bucket");
    assert(water_bkt != item::ITEM_AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 14, 64, 14, cauldron_id);
    world::set_block_dim(w, world::DIM_NETHER, 14, 64, 14, cauldron_id);
    let cr = interact::interact_functional_block_dim(w, world::DIM_NETHER, 14, 64, 14, water_bkt, 20, false, false);
    assert(cr.handled && cr.block_changed);
    assert(world::get_block_dim(w, world::DIM_NETHER, 14, 64, 14) != cauldron_id);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 14, 64, 14) == cauldron_id);
    interact::reset_functional_state();
}

fn test_wave79_parity() {
    var w = world::World {};
    let stone_id = blocks::id_by_state_str("minecraft:stone") as u16;
    let torch_id = blocks::id_by_state_str("minecraft:torch") as u16;
    let oak_lo = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=lower,hinge=left,open=false,powered=false]") as u16;
    let oak_hi = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=upper,hinge=left,open=false,powered=false]") as u16;
    assert(stone_id != blocks::AIR && torch_id != blocks::AIR);

    // 1. cascade_support_break_collect_dim in Nether pops torch + oak door without affecting Overworld.
    world::set_block_dim(w, world::DIM_OVERWORLD, 16, 64, 16, stone_id);
    world::set_block_dim(w, world::DIM_OVERWORLD, 16, 65, 16, torch_id);
    world::set_block_dim(w, world::DIM_NETHER, 16, 64, 16, stone_id);
    world::set_block_dim(w, world::DIM_NETHER, 16, 65, 16, torch_id);
    world::set_block_dim(w, world::DIM_NETHER, 16, 64, 16, blocks::AIR);
    var popped: crack::PoppedBlock[>..] = [];
    let cnt_torch = crack::cascade_support_break_collect_dim(w, world::DIM_NETHER, 16, 64, 16, popped);
    assert(cnt_torch >= 1 && popped.len >= 1);
    assert(world::get_block_dim(w, world::DIM_NETHER, 16, 65, 16) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 16, 64, 16) == stone_id);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 16, 65, 16) == torch_id);

    world::set_block_dim(w, world::DIM_OVERWORLD, 18, 64, 18, stone_id);
    world::set_block_dim(w, world::DIM_OVERWORLD, 18, 65, 18, oak_lo);
    world::set_block_dim(w, world::DIM_OVERWORLD, 18, 66, 18, oak_hi);
    world::set_block_dim(w, world::DIM_NETHER, 18, 64, 18, stone_id);
    world::set_block_dim(w, world::DIM_NETHER, 18, 65, 18, oak_lo);
    world::set_block_dim(w, world::DIM_NETHER, 18, 66, 18, oak_hi);
    world::set_block_dim(w, world::DIM_NETHER, 18, 64, 18, blocks::AIR);
    popped.clear();
    let cnt_door = crack::cascade_support_break_collect_dim(w, world::DIM_NETHER, 18, 64, 18, popped);
    assert(cnt_door >= 2);
    assert(world::get_block_dim(w, world::DIM_NETHER, 18, 65, 18) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_NETHER, 18, 66, 18) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 18, 65, 18) == oak_lo);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 18, 66, 18) == oak_hi);

    // 2. cascade_support_break_dim in End leaves Overworld and Nether intact.
    world::set_block_dim(w, world::DIM_OVERWORLD, 22, 64, 22, stone_id);
    world::set_block_dim(w, world::DIM_OVERWORLD, 22, 65, 22, torch_id);
    world::set_block_dim(w, world::DIM_NETHER, 22, 64, 22, stone_id);
    world::set_block_dim(w, world::DIM_NETHER, 22, 65, 22, torch_id);
    world::set_block_dim(w, world::DIM_END, 22, 64, 22, stone_id);
    world::set_block_dim(w, world::DIM_END, 22, 65, 22, torch_id);
    world::set_block_dim(w, world::DIM_END, 22, 64, 22, blocks::AIR);
    let cnt_end = crack::cascade_support_break_dim(w, world::DIM_END, 22, 64, 22);
    assert(cnt_end >= 1);
    assert(world::get_block_dim(w, world::DIM_END, 22, 65, 22) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 22, 65, 22) == torch_id);
    assert(world::get_block_dim(w, world::DIM_NETHER, 22, 65, 22) == torch_id);

    // 3. can_place_block_support_dim allows torch on stone in Nether while rejecting air below in Overworld.
    world::set_block_dim(w, world::DIM_OVERWORLD, 26, 64, 26, blocks::AIR);
    world::set_block_dim(w, world::DIM_NETHER, 26, 64, 26, stone_id);
    assert(world::can_place_block_support_dim(w, world::DIM_NETHER, 26, 65, 26, torch_id, 1));
    assert(!world::can_place_block_support_dim(w, world::DIM_OVERWORLD, 26, 65, 26, torch_id, 1));
}

fn test_wave80_parity() {
    var w = world::World {};
    let stone_id = blocks::id_by_state_str("minecraft:stone") as u16;
    let water_id = blocks::id_by_state_str("minecraft:water[level=0]") as u16;
    let fire_id = blocks::id_by_name("minecraft:fire");
    let cactus_id = blocks::id_by_name("minecraft:cactus");
    let psnow_id = blocks::id_by_name("minecraft:powder_snow");
    assert(stone_id != blocks::AIR && water_id != blocks::AIR && fire_id != blocks::AIR && cactus_id != blocks::AIR && psnow_id != blocks::AIR);

    // 1. get_block_or_air_dim returns AIR on unloaded chunks without generating them, and isolates dimensions.
    assert(world::get_block_or_air_dim(w, world::DIM_END, 800, 64, 800) == blocks::AIR);
    assert(world::find_chunk_dim(w, world::DIM_END, 50, 50) < 0);
    world::set_block_dim(w, world::DIM_NETHER, 32, 64, 32, stone_id);
    assert(world::get_block_or_air_dim(w, world::DIM_NETHER, 32, 64, 32) == stone_id);
    assert(world::get_block_or_air_dim(w, world::DIM_OVERWORLD, 32, 64, 32) == blocks::AIR);

    // 2. Player water, swim, and step block predicates use explicit dimension.
    world::set_block_dim(w, world::DIM_END, 34, 64, 34, water_id);
    world::set_block_dim(w, world::DIM_END, 34, 65, 34, water_id);
    assert(player::is_player_in_water_dim(w, world::DIM_END, 34.5, 64.0, 34.5));
    assert(!player::is_player_in_water_dim(w, world::DIM_OVERWORLD, 34.5, 64.0, 34.5));
    assert(player::resolve_swim_state_dim(w, world::DIM_END, 34.5, 64.0, 34.5, true, false));
    assert(!player::resolve_swim_state_dim(w, world::DIM_OVERWORLD, 34.5, 64.0, 34.5, true, false));
    assert(player::step_block_under_feet_dim(w, world::DIM_NETHER, 32.5, 65.0, 32.5) == stone_id);
    assert(player::step_block_under_feet_dim(w, world::DIM_OVERWORLD, 32.5, 65.0, 32.5) == blocks::AIR);

    // 3. Fire, cactus, and fall-reset block predicates isolate Nether from Overworld.
    world::set_block_dim(w, world::DIM_NETHER, 36, 65, 36, fire_id);
    assert(player::is_player_touching_fire_dim(w, world::DIM_NETHER, 36.5, 65.0, 36.5));
    assert(!player::is_player_touching_fire_dim(w, world::DIM_OVERWORLD, 36.5, 65.0, 36.5));
    world::set_block_dim(w, world::DIM_NETHER, 38, 65, 38, cactus_id);
    assert(player::is_player_touching_cactus_dim(w, world::DIM_NETHER, 38.5, 65.0, 38.5));
    assert(!player::is_player_touching_cactus_dim(w, world::DIM_OVERWORLD, 38.5, 65.0, 38.5));
    assert(player::touches_fall_reset_along_dim(w, world::DIM_END, 34.5, 70.0, 64.5, 34.5));
    assert(!player::touches_fall_reset_along_dim(w, world::DIM_OVERWORLD, 34.5, 70.0, 64.5, 34.5));

    // 4. update_movement_in_world resets fall distance on End water while preserving Overworld fall damage.
    var pe = player::Player {};
    pe.dim = world::DIM_END;
    pe.x = 34.5;
    pe.y = 70.0;
    pe.z = 34.5;
    pe.on_ground = false;
    pe.alive = true;
    pe.online = true;
    pe.fall_distance = 8.0;
    let dmg_end = player::update_movement_in_world(pe, w, 34.5, 64.5, 34.5, true);
    assert(dmg_end == 0.0 && pe.fall_distance == 0.0);
    var po = player::Player {};
    po.dim = world::DIM_OVERWORLD;
    po.x = 34.5;
    po.y = 70.0;
    po.z = 34.5;
    po.on_ground = false;
    po.alive = true;
    po.online = true;
    po.fall_distance = 8.0;
    let dmg_ow = player::update_movement_in_world(po, w, 34.5, 64.5, 34.5, true);
    assert(dmg_ow > 0.0);

    // 5. tick_player_powder_snow_freeze reads p.dim.
    world::set_block_dim(w, world::DIM_NETHER, 40, 65, 40, psnow_id);
    var pn_ps = player::Player {};
    pn_ps.dim = world::DIM_NETHER;
    pn_ps.x = 40.5;
    pn_ps.y = 65.0;
    pn_ps.z = 40.5;
    pn_ps.alive = true;
    pn_ps.online = true;
    pn_ps.gamemode = 0;
    let _ = player::tick_player_powder_snow_freeze(pn_ps, w, true);
    assert(pn_ps.in_powder_snow && pn_ps.frozen_ticks == 1);
    var po_ps = player::Player {};
    po_ps.dim = world::DIM_OVERWORLD;
    po_ps.x = 40.5;
    po_ps.y = 65.0;
    po_ps.z = 40.5;
    po_ps.alive = true;
    po_ps.online = true;
    po_ps.gamemode = 0;
    let _ = player::tick_player_powder_snow_freeze(po_ps, w, true);
    assert(!po_ps.in_powder_snow && po_ps.frozen_ticks == 0);
}

fn test_wave81_parity() {
    var w = world::World { is_superflat: true };
    var r = rng { 8181 };
    let stone_id = blocks::STONE;
    let water_id = blocks::WATER;
    let cactus_id = blocks::id_by_name("minecraft:cactus");
    let glowstone_id = blocks::id_by_name("minecraft:glowstone");
    let copper_id = blocks::id_by_name("minecraft:copper_block");
    let exposed_id = blocks::id_by_name("minecraft:exposed_copper");
    assert(cactus_id != blocks::AIR && glowstone_id != blocks::AIR && copper_id != blocks::AIR && exposed_id != blocks::AIR);

    // 1. dimension::is_valid_nether_portal_dim isolates Nether from Overworld and End.
    for dx in 2 {
        world::set_block_dim(w, world::DIM_NETHER, 10 + (dx as i32), 139, 10, blocks::OBSIDIAN);
        world::set_block_dim(w, world::DIM_NETHER, 10 + (dx as i32), 143, 10, blocks::OBSIDIAN);
    }
    for dy in 3 {
        world::set_block_dim(w, world::DIM_NETHER, 9, 140 + (dy as i32), 10, blocks::OBSIDIAN);
        world::set_block_dim(w, world::DIM_NETHER, 12, 140 + (dy as i32), 10, blocks::OBSIDIAN);
    }
    assert(dimension::is_valid_nether_portal_dim(w, world::DIM_NETHER, 10, 140, 10));
    assert(!dimension::is_valid_nether_portal_dim(w, world::DIM_OVERWORLD, 10, 140, 10));
    assert(!dimension::is_valid_nether_portal_dim(w, world::DIM_END, 10, 140, 10));

    // 2. is_exposed_to_sky_dim checks roof in the requested dimension only.
    world::set_block_dim(w, world::DIM_END, 16, 140, 16, stone_id);
    world::set_block_dim(w, world::DIM_OVERWORLD, 16, 140, 16, stone_id);
    world::set_block_dim(w, world::DIM_END, 16, 160, 16, stone_id);
    assert(!randomticks::is_exposed_to_sky_dim(w, world::DIM_END, 16, 144, 16));
    assert(randomticks::is_exposed_to_sky_dim(w, world::DIM_OVERWORLD, 16, 144, 16));

    // 3. is_cactus_crowded_at_dim and has_nearby_water_dim isolate dimensions.
    world::set_block_dim(w, world::DIM_NETHER, 20, 140, 20, cactus_id);
    world::set_block_dim(w, world::DIM_NETHER, 21, 140, 20, stone_id);
    world::set_block_dim(w, world::DIM_OVERWORLD, 20, 140, 20, cactus_id);
    assert(randomticks::is_cactus_crowded_at_dim(w, world::DIM_NETHER, 20, 140, 20));
    assert(!randomticks::is_cactus_crowded_at_dim(w, world::DIM_OVERWORLD, 20, 140, 20));

    world::set_block_dim(w, world::DIM_END, 25, 140, 25, water_id);
    world::set_block_dim(w, world::DIM_OVERWORLD, 25, 136, 25, stone_id);
    assert(randomticks::has_nearby_water_dim(w, world::DIM_END, 27, 140, 25));
    assert(!randomticks::has_nearby_water_dim(w, world::DIM_OVERWORLD, 27, 140, 25));

    // 4. crop_growth_speed_dim and trample_farmland_dim isolate dimensions.
    world::set_block_dim(w, world::DIM_END, 30, 140, 30, blocks::FARMLAND + 7);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 140, 30, blocks::FARMLAND);
    let spd_end = randomticks::crop_growth_speed_dim(w, world::DIM_END, 30, 141, 30, "minecraft:wheat");
    let spd_ow = randomticks::crop_growth_speed_dim(w, world::DIM_OVERWORLD, 30, 141, 30, "minecraft:wheat");
    assert(spd_end > spd_ow);
    let trampled = randomticks::trample_farmland_dim(w, world::DIM_END, r, 30, 140, 30, 10.0, true);
    assert(trampled);
    assert(world::get_block_dim(w, world::DIM_END, 30, 140, 30) == blocks::DIRT);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 30, 140, 30) == blocks::FARMLAND);

    // 5. Farmland rain hydration only happens in Overworld (Vanilla: no rain in Nether/End).
    w.weather_state.phase = weather::Phase.Rain;
    world::set_block_dim(w, world::DIM_OVERWORLD, 35, 140, 35, blocks::FARMLAND);
    world::set_block_dim(w, world::DIM_NETHER, 35, 140, 35, blocks::FARMLAND);
    assert(randomticks::is_exposed_to_sky_dim(w, world::DIM_OVERWORLD, 35, 141, 35));
    assert(!randomticks::is_exposed_to_sky_dim(w, world::DIM_NETHER, 35, 141, 35));
    assert(randomticks::tick_growth_block_dim(w, world::DIM_OVERWORLD, r, 35, 140, 35));
    assert(randomticks::tick_growth_block_dim(w, world::DIM_NETHER, r, 35, 140, 35));
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 35, 140, 35) == blocks::FARMLAND + 7);
    assert(world::get_block_dim(w, world::DIM_NETHER, 35, 140, 35) == blocks::DIRT);

    // 6. tick_block_dim_collect_drops melts ice to AIR in Nether and WATER in End.
    world::set_block_dim(w, world::DIM_NETHER, 40, 140, 40, blocks::ICE);
    world::set_block_dim(w, world::DIM_NETHER, 41, 140, 40, glowstone_id);
    world::set_block_dim(w, world::DIM_END, 40, 140, 40, blocks::ICE);
    world::set_block_dim(w, world::DIM_END, 41, 140, 40, glowstone_id);
    var drops: randomticks::LeafDrop[>..] = [];
    randomticks::tick_block_dim_collect_drops(w, world::DIM_NETHER, r, 40, 140, 40, drops);
    randomticks::tick_block_dim_collect_drops(w, world::DIM_END, r, 40, 140, 40, drops);
    assert(world::get_block_dim(w, world::DIM_NETHER, 40, 140, 40) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_END, 40, 140, 40) == blocks::WATER);

    // 7. copper_oxidation_chance_dim aborts on younger neighbor in same dim only.
    world::set_block_dim(w, world::DIM_NETHER, 45, 140, 45, exposed_id);
    world::set_block_dim(w, world::DIM_NETHER, 46, 140, 45, copper_id);
    world::set_block_dim(w, world::DIM_OVERWORLD, 45, 140, 45, exposed_id);
    assert(randomticks::copper_oxidation_chance_dim(w, world::DIM_NETHER, 45, 140, 45, 1) == 0.0);
    assert(randomticks::copper_oxidation_chance_dim(w, world::DIM_OVERWORLD, 45, 140, 45, 1) > 0.0);
}

fn test_wave82_parity() {
    var w = world::World { is_superflat: true };
    var r = rng { 8282 };
    let rail_id = blocks::id_by_name("minecraft:rail");
    let cactus_id = blocks::CACTUS;
    assert(rail_id != blocks::AIR && cactus_id != blocks::AIR);

    // 1. player::movement_anticheat_mult checks ice in the player's own dimension.
    world::set_block_dim(w, world::DIM_NETHER, 10, 139, 10, blocks::ICE);
    var p_nether = player::Player { dim: world::DIM_NETHER, x: 10.5, y: 140.0, z: 10.5 };
    var p_ow = player::Player { dim: world::DIM_OVERWORLD, x: 10.5, y: 140.0, z: 10.5 };
    assert(player::movement_anticheat_mult(p_nether, w) > player::movement_anticheat_mult(p_ow, w));

    // 2. pathfind::find_path_into_scratch_dim isolates End bridge from Overworld void.
    for dx in 6 {
        world::set_block_dim(w, world::DIM_END, 15 + (dx as i32), 139, 15, blocks::STONE);
    }
    var sc = pathfind::AStarScratch {};
    let prof = pathfind::default_land_profile();
    let found_end, _, _ = pathfind::find_path_into_scratch_dim(w, world::DIM_END, 15, 140, 15, 20, 140, 15, 128, prof, sc);
    let found_ow, _, _ = pathfind::find_path_into_scratch_dim(w, world::DIM_OVERWORLD, 15, 140, 15, 20, 140, 15, 128, prof, sc);
    assert(found_end);
    assert(!found_ow);

    // 3. minecart::place_on_rail_dim stores .dim and ignores cross-dim player pushes.
    world::set_block_dim(w, world::DIM_NETHER, 25, 139, 25, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 25, 140, 25, rail_id);
    var mc_store = minecart::Store {};
    assert(minecart::place_on_rail_dim(mc_store, w, world::DIM_OVERWORLD, 25, 140, 25, "minecraft:minecart") == -1);
    let cid = minecart::place_on_rail_dim(mc_store, w, world::DIM_NETHER, 25, 140, 25, "minecraft:minecart");
    assert(cid > 0);
    assert(mc_store.items[0].dim == world::DIM_NETHER);
    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, x: 25.2, y: 140.0, z: 25.5, alive: true, online: true });
    minecart::tick_all(mc_store, w, pmgr);
    assert(mc_store.items[0].vx == 0.0 && mc_store.items[0].vz == 0.0);
    pmgr.players[0].dim = world::DIM_NETHER;
    minecart::tick_all(mc_store, w, pmgr);
    assert(mc_store.items[0].vx != 0.0 || mc_store.items[0].vz != 0.0);

    // 4. drops cactus damage, merge isolation, pickup_dim, and XP orb magnet/pickup_dim.
    world::set_block_dim(w, world::DIM_NETHER, 30, 139, 30, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 30, 140, 30, cactus_id);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 139, 30, blocks::STONE);
    var dstore = drops::Store {};
    let st_one = item::ItemStack { item_id: 1, count: 1 };
    let dn_id = drops::spawn_with_vel(dstore, 30.5, 140.2, 30.5, 0.0, 0.0, 0.0, st_one, 10);
    let do_id = drops::spawn_with_vel(dstore, 30.5, 140.2, 30.5, 0.0, 0.0, 0.0, st_one, 10);
    let dn_idx = drops::find_drop(dstore, dn_id);
    let do_idx = drops::find_drop(dstore, do_id);
    assert(dn_idx != do_idx);
    dstore.items[dn_idx].dim = world::DIM_NETHER;
    dstore.items[do_idx].dim = world::DIM_OVERWORLD;

    world::set_block_dim(w, world::DIM_OVERWORLD, 32, 139, 32, blocks::STONE);
    world::set_block_dim(w, world::DIM_END, 32, 139, 32, blocks::STONE);
    let m1_id = drops::spawn_with_vel(dstore, 32.5, 140.0, 32.5, 0.0, 0.0, 0.0, st_one, 10);
    let m2_id = drops::spawn_with_vel(dstore, 32.5, 140.0, 32.5, 0.0, 0.0, 0.0, st_one, 0);
    let m1_idx = drops::find_drop(dstore, m1_id);
    let m2_idx = drops::find_drop(dstore, m2_id);
    assert(m1_idx != m2_idx);
    dstore.items[m1_idx].dim = world::DIM_OVERWORLD;
    dstore.items[m2_idx].dim = world::DIM_END;

    drops::tick_world(dstore, w);
    assert(drops::find_drop(dstore, dn_id) == -1);
    assert(drops::find_drop(dstore, do_id) >= 0);
    assert(drops::find_drop(dstore, m1_id) >= 0);
    let m2_after = drops::find_drop(dstore, m2_id);
    assert(m2_after >= 0);
    assert(drops::find_pickup_index_dim(dstore, world::DIM_NETHER, 32.5, 140.0, 32.5) == -1);
    assert(drops::find_pickup_index_dim(dstore, world::DIM_END, 32.5, 140.0, 32.5) == m2_after);

    let orb_id = drops::spawn_xp(dstore, 7, 34.5, 140.5, 34.5);
    let orb_idx = drops::find_orb(dstore, orb_id);
    dstore.orbs[orb_idx].dim = world::DIM_NETHER;
    dstore.orbs[orb_idx].pickup_delay = 0;
    assert(drops::tick_orbs_for_player_dim(dstore, world::DIM_OVERWORLD, 34.5, 140.0, 34.5) == 0);
    assert(drops::tick_orbs_for_player_dim(dstore, world::DIM_NETHER, 34.5, 140.0, 34.5) == 7);

    // 5. mob::is_raining_at_dim & sunburn_system are Overworld-only (y=140 above Nether roof).
    w.weather_state.phase = weather::Phase.Rain;
    assert(mob::is_raining_at_dim(w, world::DIM_OVERWORLD, 35.5, 140.0, 35.5));
    assert(!mob::is_raining_at_dim(w, world::DIM_NETHER, 35.5, 140.0, 35.5));
    assert(!mob::is_raining_at_dim(w, world::DIM_END, 35.5, 140.0, 35.5));
    w.weather_state.phase = weather::Phase.Clear;
    var mstore = mob::Store {};
    let z_ow_eid = mob::spawn_with_options(mstore, mob::MOB_ZOMBIE, 36.5, 140.0, 36.5, 0, false);
    let z_ne_eid = mob::spawn_with_options(mstore, mob::MOB_ZOMBIE, 36.5, 140.0, 36.5, 0, false);
    let z_ow_idx = mob::find_by_entity_id(mstore, z_ow_eid);
    let z_ne_idx = mob::find_by_entity_id(mstore, z_ne_eid);
    mstore.mobs[z_ow_idx].dim = world::DIM_OVERWORLD;
    mstore.mobs[z_ne_idx].dim = world::DIM_NETHER;
    let zdef = mob::mob_def(mstore.mobs[z_ow_idx].kind);
    let _ = mob::sunburn_system(mstore, z_ow_idx, zdef, w, true);
    let _ = mob::sunburn_system(mstore, z_ne_idx, zdef, w, true);
    assert(mstore.mobs[z_ow_idx].fire_ticks > 0);
    assert(mstore.mobs[z_ne_idx].fire_ticks == 0);

    // 6. mob cactus & lava hazard dim isolation.
    world::set_block_dim(w, world::DIM_END, 40, 140, 40, cactus_id);
    let c_end_eid = mob::spawn_with_options(mstore, mob::MOB_ZOMBIE, 40.5, 140.0, 40.5, 0, false);
    let c_ow_eid = mob::spawn_with_options(mstore, mob::MOB_ZOMBIE, 40.5, 140.0, 40.5, 0, false);
    let c_end_idx = mob::find_by_entity_id(mstore, c_end_eid);
    let c_ow_idx = mob::find_by_entity_id(mstore, c_ow_eid);
    mstore.mobs[c_end_idx].dim = world::DIM_END;
    mstore.mobs[c_ow_idx].dim = world::DIM_OVERWORLD;
    let c_end_hp0 = mstore.mobs[c_end_idx].health;
    let c_ow_hp0 = mstore.mobs[c_ow_idx].health;
    let _ = mob::cactus_damage_system(mstore, c_end_idx, zdef, w);
    let _ = mob::cactus_damage_system(mstore, c_ow_idx, zdef, w);
    assert(mstore.mobs[c_end_idx].health < c_end_hp0);
    assert(mstore.mobs[c_ow_idx].health == c_ow_hp0);

    world::set_block_dim(w, world::DIM_NETHER, 42, 140, 42, blocks::LAVA);
    let l_ne_eid = mob::spawn_with_options(mstore, mob::MOB_ZOMBIE, 42.5, 140.0, 42.5, 0, false);
    let l_end_eid = mob::spawn_with_options(mstore, mob::MOB_ZOMBIE, 42.5, 140.0, 42.5, 0, false);
    let l_ne_idx = mob::find_by_entity_id(mstore, l_ne_eid);
    let l_end_idx = mob::find_by_entity_id(mstore, l_end_eid);
    mstore.mobs[l_ne_idx].dim = world::DIM_NETHER;
    mstore.mobs[l_end_idx].dim = world::DIM_END;
    let l_ne_hp0 = mstore.mobs[l_ne_idx].health;
    let l_end_hp0 = mstore.mobs[l_end_idx].health;
    let _ = mob::lava_and_fire_damage_system(mstore, l_ne_idx, zdef, w);
    let _ = mob::lava_and_fire_damage_system(mstore, l_end_idx, zdef, w);
    assert(mstore.mobs[l_ne_idx].health < l_ne_hp0 && mstore.mobs[l_ne_idx].fire_ticks > 0);
    assert(mstore.mobs[l_end_idx].health == l_end_hp0 && mstore.mobs[l_end_idx].fire_ticks == 0);

    // 7. Village iron golem spawn_dim propagation, nearby isolation, & snow golem trail dim.
    for gx in 17 {
        for gz in 17 {
            world::set_block_dim(w, world::DIM_END, 42 + (gx as i32), 139, 42 + (gz as i32), blocks::STONE);
        }
    }
    let ig_eid = mob::try_spawn_village_iron_golem_dim(mstore, w, world::DIM_END, 50.5, 140.0, 50.5, 3, true, true, r);
    assert(ig_eid > 0);
    let ig_idx = mob::find_by_entity_id(mstore, ig_eid);
    assert(mstore.mobs[ig_idx].dim == world::DIM_END);
    assert(mob::has_nearby_iron_golem_dim(mstore, world::DIM_END, 50.5, 140.0, 50.5));
    assert(!mob::has_nearby_iron_golem_dim(mstore, world::DIM_OVERWORLD, 50.5, 140.0, 50.5));

    world::set_block_dim(w, world::DIM_NETHER, 60, 139, 60, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 60, 139, 60, blocks::STONE);
    var sg = mob::make_snow_golem_dim(9001, world::DIM_NETHER, 60.5, 140.0, 60.5);
    assert(mob::tick_snow_golem_trail(sg, w, 0.2, true) > 0);
    assert(world::get_block_dim(w, world::DIM_NETHER, 60, 140, 60) != blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 60, 140, 60) == blocks::AIR);

    // 8. mob::despawn_system ignores online players in other dimensions.
    var d_pmgr = player::Manager {};
    d_pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, x: 270.5, y: 140.0, z: 70.5, alive: true, online: true });
    let dm_eid = mob::spawn_natural(mstore, mob::MOB_ZOMBIE, 70.5, 140.0, 70.5, r);
    let dm_idx = mob::find_by_entity_id(mstore, dm_eid);
    mstore.mobs[dm_idx].dim = world::DIM_NETHER;
    assert(!mob::despawn_system(mstore.mobs[dm_idx], zdef, d_pmgr, r));
    d_pmgr.players[0].dim = world::DIM_NETHER;
    assert(mob::despawn_system(mstore.mobs[dm_idx], zdef, d_pmgr, r));
}

fn test_wave82b_parity() {
    var w = world::World { is_superflat: true };
    var r = rng { 8283 };
    var mstore = mob::Store {};

    // 1. mob::spawn_natural_dim sets dimension and mobspawn::count_by_category_dim isolates per dim.
    let z_eid = mob::spawn_natural_dim(mstore, world::DIM_NETHER, mob::MOB_ZOMBIE, 10.5, 140.0, 10.5, r);
    assert(z_eid > 0);
    let z_idx = mob::find_by_entity_id(mstore, z_eid);
    assert(mstore.mobs[z_idx].dim == world::DIM_NETHER);
    let h_ne, p_ne, a_ne, w_ne = mobspawn::count_by_category_dim(mstore, world::DIM_NETHER);
    let h_ow, p_ow, a_ow, w_ow = mobspawn::count_by_category_dim(mstore, world::DIM_OVERWORLD);
    assert(h_ne + p_ne + a_ne + w_ne == 1);
    assert(h_ow + p_ow + a_ow + w_ow == 0);

    // 2. within_spawn_sphere_dim isolates players by dimension.
    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, x: 10.5, y: 140.0, z: 10.5, alive: true, online: true });
    assert(mobspawn::within_spawn_sphere_dim(pmgr, world::DIM_NETHER, 40.5, 140.0, 10.5));
    assert(!mobspawn::within_spawn_sphere_dim(pmgr, world::DIM_OVERWORLD, 40.5, 140.0, 10.5));
    assert(!mobspawn::within_spawn_sphere_dim(pmgr, world::DIM_END, 40.5, 140.0, 10.5));

    // 3. is_valid_spawn_col_dim and can_hostile_spawn_at_dim inspect the requested dimension only.
    world::set_block_dim(w, world::DIM_END, 20, 139, 20, blocks::STONE);
    world::set_block_dim(w, world::DIM_END, 20, 140, 20, blocks::AIR);
    world::set_block_dim(w, world::DIM_END, 20, 141, 20, blocks::AIR);
    assert(mobspawn::is_valid_spawn_col_dim(w, world::DIM_END, 20, 140, 20));
    assert(!mobspawn::is_valid_spawn_col_dim(w, world::DIM_OVERWORLD, 20, 140, 20));
    assert(mobspawn::can_hostile_spawn_at_dim(w, world::DIM_END, 20, 140, 20, false));
    assert(!mobspawn::can_hostile_spawn_at_dim(w, world::DIM_OVERWORLD, 20, 140, 20, false));
}

fn test_wave83_parity() {
    var w = world::World { is_superflat: true };
    let rb = blocks::id_by_name("minecraft:redstone_block");
    let rep = blocks::id_by_name("minecraft:repeater[delay=1,facing=west,locked=false,powered=false]");
    let comp = blocks::id_by_name("minecraft:comparator[facing=west,mode=compare,powered=false]");
    let piston_e = blocks::id_by_name("minecraft:piston[extended=false,facing=east]");
    let bulb = blocks::id_by_name("minecraft:copper_bulb[lit=false,powered=false]");
    let dripleaf = blocks::id_by_name("minecraft:big_dripleaf");
    assert(rb != blocks::AIR && rep != blocks::AIR && comp != blocks::AIR);
    assert(piston_e != blocks::AIR && bulb != blocks::AIR && dripleaf != blocks::AIR);

    // 1. get_power_into_component_dim isolates Nether from Overworld.
    world::set_block_dim(w, world::DIM_NETHER, 11, 140, 10, rb);
    assert(redstone::get_power_into_component_dim(w, world::DIM_NETHER, 10, 140, 10, redstone::DIR_NONE) == 15);
    assert(redstone::get_power_into_component_dim(w, world::DIM_OVERWORLD, 10, 140, 10, redstone::DIR_NONE) == 0);

    // 2. compute_wire_connections_dim isolates neighbor wires per dimension.
    world::set_block_dim(w, world::DIM_NETHER, 20, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 21, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 20, 140, 10, blocks::REDSTONE_WIRE);
    world::set_block_dim(w, world::DIM_NETHER, 21, 140, 10, blocks::REDSTONE_WIRE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 20, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 20, 140, 10, blocks::REDSTONE_WIRE);
    let cn_ne, cs_ne, ce_ne, cw_ne = redstone::compute_wire_connections_dim(w, world::DIM_NETHER, 20, 140, 10);
    let cn_ow, cs_ow, ce_ow, cw_ow = redstone::compute_wire_connections_dim(w, world::DIM_OVERWORLD, 20, 140, 10);
    assert(cn_ne != redstone::WIRE_NONE || cs_ne != redstone::WIRE_NONE || ce_ne != redstone::WIRE_NONE || cw_ne != redstone::WIRE_NONE);
    assert(cn_ow == redstone::WIRE_NONE && cs_ow == redstone::WIRE_NONE && ce_ow == redstone::WIRE_NONE && cw_ow == redstone::WIRE_NONE);

    // 3. diode_back_input_power_dim & update_repeater_state_dim isolate target dimension (schedules tick only in Nether).
    world::set_block_dim(w, world::DIM_NETHER, 30, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 30, 140, 10, rep);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 140, 10, rep);
    world::set_block_dim(w, world::DIM_NETHER, 29, 140, 10, rb);
    assert(redstone::diode_back_input_power_dim(w, world::DIM_NETHER, 30, 140, 10, redstone::DIR_WEST) == 15);
    assert(redstone::diode_back_input_power_dim(w, world::DIM_OVERWORLD, 30, 140, 10, redstone::DIR_WEST) == 0);
    var changed: redstone::ChangedBlock[>..] = [];
    assert(!redstone::update_repeater_state_dim(w, world::DIM_OVERWORLD, 30, 140, 10, changed));
    assert(!world::has_scheduled_tick(w, world::DIM_OVERWORLD, 30, 140, 10, world::TICK_KIND_REDSTONE));
    assert(!redstone::update_repeater_state_dim(w, world::DIM_NETHER, 30, 140, 10, changed));
    assert(world::has_scheduled_tick(w, world::DIM_NETHER, 30, 140, 10, world::TICK_KIND_REDSTONE));
    assert(!world::has_scheduled_tick(w, world::DIM_OVERWORLD, 30, 140, 10, world::TICK_KIND_REDSTONE));

    // 4. compute_comparator_output_dim isolates rear signal per dimension.
    world::set_block_dim(w, world::DIM_NETHER, 40, 140, 10, comp);
    world::set_block_dim(w, world::DIM_OVERWORLD, 40, 140, 10, comp);
    world::set_block_dim(w, world::DIM_NETHER, 39, 140, 10, rb);
    assert(redstone::compute_comparator_output_dim(w, world::DIM_NETHER, 40, 140, 10, comp, -1) == 15);
    assert(redstone::compute_comparator_output_dim(w, world::DIM_OVERWORLD, 40, 140, 10, comp, -1) == 0);

    // 5. try_extend_piston_dim extends in End without modifying Overworld.
    world::set_block_dim(w, world::DIM_END, 50, 140, 10, piston_e);
    world::set_block_dim(w, world::DIM_END, 51, 140, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 50, 140, 10, piston_e);
    world::set_block_dim(w, world::DIM_OVERWORLD, 51, 140, 10, blocks::STONE);
    changed.clear();
    assert(redstone::try_extend_piston_dim(w, world::DIM_END, 50, 140, 10, changed));
    assert(world::get_block_dim(w, world::DIM_END, 50, 140, 10) != piston_e);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 50, 140, 10) == piston_e);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 52, 140, 10) == blocks::AIR);

    // 6. update_copper_bulb_dim toggles lit/powered only in Nether.
    world::set_block_dim(w, world::DIM_NETHER, 60, 140, 10, bulb);
    world::set_block_dim(w, world::DIM_OVERWORLD, 60, 140, 10, bulb);
    world::set_block_dim(w, world::DIM_NETHER, 59, 140, 10, rb);
    assert(redstone::update_copper_bulb_dim(w, world::DIM_NETHER, 60, 140, 10));
    assert(redstone::get_prop_bool(world::get_block_dim(w, world::DIM_NETHER, 60, 140, 10), "lit"));
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_OVERWORLD, 60, 140, 10), "lit"));

    // 7. update_redstone_lamp_dim lights lamp only in Nether.
    world::set_block_dim(w, world::DIM_NETHER, 70, 140, 10, blocks::REDSTONE_LAMP);
    world::set_block_dim(w, world::DIM_OVERWORLD, 70, 140, 10, blocks::REDSTONE_LAMP);
    world::set_block_dim(w, world::DIM_NETHER, 69, 140, 10, rb);
    assert(redstone::update_redstone_lamp_dim(w, world::DIM_NETHER, 70, 140, 10));
    assert(world::get_block_dim(w, world::DIM_NETHER, 70, 140, 10) == blocks::REDSTONE_LAMP_LIT);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 70, 140, 10) == blocks::REDSTONE_LAMP);

    // 8. check_tnt_redstone_ignition_dim records ig.dim and keeps Overworld TNT intact.
    world::set_block_dim(w, world::DIM_NETHER, 80, 140, 10, blocks::TNT);
    world::set_block_dim(w, world::DIM_OVERWORLD, 80, 140, 10, blocks::TNT);
    world::set_block_dim(w, world::DIM_NETHER, 81, 140, 10, rb);
    let ig = redstone::check_tnt_redstone_ignition_dim(w, world::DIM_NETHER, 80, 140, 10);
    assert(ig.ignited && ig.dim == world::DIM_NETHER && ig.fuse_ticks == 80);
    assert(world::get_block_dim(w, world::DIM_NETHER, 80, 140, 10) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 80, 140, 10) == blocks::TNT);

    // 9. interact::is_dripleaf_powered_dim isolates End from Overworld.
    world::set_block_dim(w, world::DIM_END, 90, 140, 10, dripleaf);
    world::set_block_dim(w, world::DIM_OVERWORLD, 90, 140, 10, dripleaf);
    world::set_block_dim(w, world::DIM_END, 91, 140, 10, rb);
    assert(interact::is_dripleaf_powered_dim(w, world::DIM_END, 90, 140, 10));
    assert(!interact::is_dripleaf_powered_dim(w, world::DIM_OVERWORLD, 90, 140, 10));
}

fn test_wave84_parity() {
    var w = world::World { is_superflat: true };
    let rb = blocks::id_by_name("minecraft:redstone_block");
    let lever_off = blocks::id_by_name("minecraft:lever[face=floor,facing=north,powered=false]");
    let stone_plate = blocks::id_by_name("minecraft:stone_pressure_plate[powered=false]");
    let oak_plate = blocks::id_by_name("minecraft:oak_pressure_plate[powered=false]");
    assert(rb != blocks::AIR && lever_off != blocks::AIR && stone_plate != blocks::AIR && oak_plate != blocks::AIR);

    // 1. propagate_collect_dim lights lamp & records tnt_hits in Nether only; Overworld stays unlit & unhit.
    var x: i32 = 10;
    while x < 14 {
        world::set_block_dim(w, world::DIM_NETHER, x, 139, 10, blocks::STONE);
        world::set_block_dim(w, world::DIM_OVERWORLD, x, 139, 10, blocks::STONE);
        x++;
    }
    world::set_block_dim(w, world::DIM_NETHER, 12, 139, 11, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 12, 139, 11, blocks::STONE);

    world::set_block_dim(w, world::DIM_NETHER, 10, 140, 10, rb);
    world::set_block_dim(w, world::DIM_NETHER, 11, 140, 10, blocks::REDSTONE_WIRE);
    world::set_block_dim(w, world::DIM_NETHER, 12, 140, 10, blocks::REDSTONE_WIRE);
    world::set_block_dim(w, world::DIM_NETHER, 13, 140, 10, blocks::REDSTONE_LAMP);
    world::set_block_dim(w, world::DIM_NETHER, 10, 140, 11, blocks::TNT);

    world::set_block_dim(w, world::DIM_OVERWORLD, 11, 140, 10, blocks::REDSTONE_WIRE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 12, 140, 10, blocks::REDSTONE_WIRE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 13, 140, 10, blocks::REDSTONE_LAMP);
    world::set_block_dim(w, world::DIM_OVERWORLD, 10, 140, 11, blocks::TNT);

    var ch_ow:  redstone::ChangedBlock[>..] = [];
    var tnt_ow: redstone::ChangedBlock[>..] = [];
    let _ = redstone::propagate_collect_dim(w, world::DIM_OVERWORLD, 10, 140, 10, ch_ow, tnt_ow);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 13, 140, 10) == blocks::REDSTONE_LAMP);
    assert(tnt_ow.len == 0);

    var ch_ne:  redstone::ChangedBlock[>..] = [];
    var tnt_ne: redstone::ChangedBlock[>..] = [];
    let _ = redstone::propagate_collect_dim(w, world::DIM_NETHER, 10, 140, 10, ch_ne, tnt_ne);
    assert(world::get_block_dim(w, world::DIM_NETHER, 13, 140, 10) == blocks::REDSTONE_LAMP_LIT);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 13, 140, 10) == blocks::REDSTONE_LAMP);
    assert(tnt_ne.len == 1 && tnt_ne[0].x == 10 && tnt_ne[0].y == 140 && tnt_ne[0].z == 11);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 10, 140, 11) == blocks::TNT);

    // 2. interact_block_dim toggles lever in End while Overworld lever stays unpowered.
    world::set_block_dim(w, world::DIM_END, 20, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 20, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_END, 20, 140, 10, lever_off);
    world::set_block_dim(w, world::DIM_OVERWORLD, 20, 140, 10, lever_off);
    assert(redstone::interact_block_dim(w, world::DIM_END, 20, 140, 10));
    assert(redstone::get_prop_bool(world::get_block_dim(w, world::DIM_END, 20, 140, 10), "powered"));
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_OVERWORLD, 20, 140, 10), "powered"));

    // 3. press_pressure_plate_dim & release_pressure_plate_dim isolate Nether from Overworld.
    var rel_clear: redstone::ReleasedPlate[>..] = [];
    redstone::drain_released_plates_dim(rel_clear);
    var rel_ow_clear: redstone::BlockPos[>..] = [];
    redstone::drain_released_plates(rel_ow_clear);

    world::set_block_dim(w, world::DIM_NETHER, 30, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 31, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 31, 139, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 30, 140, 10, stone_plate);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 140, 10, stone_plate);
    world::set_block_dim(w, world::DIM_NETHER, 31, 140, 10, oak_plate);
    world::set_block_dim(w, world::DIM_OVERWORLD, 31, 140, 10, oak_plate);

    assert(!redstone::press_pressure_plate_dim(w, world::DIM_NETHER, 30, 140, 10, 1, false));
    assert(redstone::press_pressure_plate_dim(w, world::DIM_NETHER, 30, 140, 10, 1, true));
    assert(redstone::press_pressure_plate_dim(w, world::DIM_NETHER, 31, 140, 10, 1, false));
    assert(redstone::get_prop_bool(world::get_block_dim(w, world::DIM_NETHER, 30, 140, 10), "powered"));
    assert(redstone::get_prop_bool(world::get_block_dim(w, world::DIM_NETHER, 31, 140, 10), "powered"));
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_OVERWORLD, 30, 140, 10), "powered"));
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_OVERWORLD, 31, 140, 10), "powered"));
    assert(redstone::is_plate_occupied(world::DIM_NETHER, 30, 140, 10));
    assert(!redstone::is_plate_occupied(world::DIM_OVERWORLD, 30, 140, 10));

    assert(!redstone::release_pressure_plate_dim(w, world::DIM_NETHER, 30, 140, 10, 0, false));
    assert(!redstone::release_pressure_plate_dim(w, world::DIM_NETHER, 31, 140, 10, 0, false));
    assert(!redstone::is_plate_occupied(world::DIM_NETHER, 30, 140, 10));
    assert(!redstone::is_plate_occupied(world::DIM_NETHER, 31, 140, 10));

    for _ in 21 {
        world::tick(w);
        let _ = redstone::tick_scheduled(w);
    }
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_NETHER, 30, 140, 10), "powered"));
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_NETHER, 31, 140, 10), "powered"));
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_OVERWORLD, 30, 140, 10), "powered"));
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_OVERWORLD, 31, 140, 10), "powered"));

    var rel_dim: redstone::ReleasedPlate[>..] = [];
    redstone::drain_released_plates_dim(rel_dim);
    assert(rel_dim.len == 2);
    assert(rel_dim[0].dim == world::DIM_NETHER && rel_dim[1].dim == world::DIM_NETHER);
    var rel_ow: redstone::BlockPos[>..] = [];
    redstone::drain_released_plates(rel_ow);
    assert(rel_ow.len == 0);

    // 4. queue_pending_tnt_hit + drain_pending_tnt_ignitions ignite only Nether TNT & clear to AIR.
    var stray_igns: redstone::TntIgnition[>..] = [];
    redstone::drain_pending_tnt_ignitions(w, stray_igns);
    world::set_block_dim(w, world::DIM_NETHER, 40, 140, 10, blocks::TNT);
    world::set_block_dim(w, world::DIM_OVERWORLD, 40, 140, 10, blocks::TNT);
    world::set_block_dim(w, world::DIM_NETHER, 41, 140, 10, rb);
    redstone::queue_pending_tnt_hit(world::DIM_NETHER, 40, 140, 10);
    redstone::queue_pending_tnt_hit(world::DIM_OVERWORLD, 40, 140, 10);

    var igns: redstone::TntIgnition[>..] = [];
    redstone::drain_pending_tnt_ignitions(w, igns);
    assert(igns.len == 1);
    assert(igns[0].ignited && igns[0].dim == world::DIM_NETHER && igns[0].x == 40 && igns[0].y == 140 && igns[0].z == 10);
    assert(world::get_block_dim(w, world::DIM_NETHER, 40, 140, 10) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 40, 140, 10) == blocks::TNT);
}

fn test_wave85a_parity() {
    var ds = drops::Store {};
    let st3 = item::ItemStack { item_id: item::ITEM_DIAMOND, count: 3 };
    let st4 = item::ItemStack { item_id: item::ITEM_DIAMOND, count: 4 };

    // 1. spawn_dim keeps identical drops at identical coords separate across dimensions (no cross-dim merge).
    let id_ne = drops::spawn_dim(ds, world::DIM_NETHER, 10.5, 140.0, 10.5, st3);
    let id_ow = drops::spawn_dim(ds, world::DIM_OVERWORLD, 10.5, 140.0, 10.5, st3);
    assert(id_ne != 0 && id_ow != 0 && id_ne != id_ow);
    let idx_ne = drops::find_drop(ds, id_ne);
    let idx_ow = drops::find_drop(ds, id_ow);
    assert(idx_ne >= 0 && idx_ow >= 0 && idx_ne != idx_ow);
    assert(ds.items[idx_ne].dim == world::DIM_NETHER && ds.items[idx_ne].stack.count == 3);
    assert(ds.items[idx_ow].dim == world::DIM_OVERWORLD && ds.items[idx_ow].stack.count == 3);

    // 2. Spawning a second compatible drop in Nether merges into Nether only, leaving Overworld untouched.
    let id_ne2 = drops::spawn_dim(ds, world::DIM_NETHER, 10.5, 140.0, 10.5, st4);
    assert(id_ne2 == id_ne);
    assert(ds.items[drops::find_drop(ds, id_ne)].stack.count == 7);
    assert(ds.items[drops::find_drop(ds, id_ow)].stack.count == 3);

    // 3. find_pickup_index_dim isolates pickup candidates by dimension.
    ds.items[drops::find_drop(ds, id_ne)].pickup_delay = 0;
    ds.items[drops::find_drop(ds, id_ow)].pickup_delay = 0;
    assert(drops::find_pickup_index_dim(ds, world::DIM_NETHER, 10.5, 140.0, 10.5) == drops::find_drop(ds, id_ne));
    assert(drops::find_pickup_index_dim(ds, world::DIM_OVERWORLD, 10.5, 140.0, 10.5) == drops::find_drop(ds, id_ow));
    assert(drops::find_pickup_index_dim(ds, world::DIM_END, 10.5, 140.0, 10.5) == -1);

    // 4. spawn_xp_dim & tick_orbs_for_player_dim keep XP orb merging and pickup isolated per dimension.
    let orb_ne = drops::spawn_xp_dim(ds, world::DIM_NETHER, 5, 20.5, 140.5, 20.5);
    let orb_ow = drops::spawn_xp_dim(ds, world::DIM_OVERWORLD, 9, 20.5, 140.5, 20.5);
    assert(orb_ne != 0 && orb_ow != 0 && orb_ne != orb_ow);
    let oidx_ne = drops::find_orb(ds, orb_ne);
    let oidx_ow = drops::find_orb(ds, orb_ow);
    assert(oidx_ne >= 0 && oidx_ow >= 0 && oidx_ne != oidx_ow);
    assert(ds.orbs[oidx_ne].dim == world::DIM_NETHER && ds.orbs[oidx_ne].experience == 5);
    assert(ds.orbs[oidx_ow].dim == world::DIM_OVERWORLD && ds.orbs[oidx_ow].experience == 9);

    let orb_ne2 = drops::spawn_xp_dim(ds, world::DIM_NETHER, 6, 20.5, 140.5, 20.5);
    assert(orb_ne2 == orb_ne);
    assert(ds.orbs[drops::find_orb(ds, orb_ne)].experience == 11);
    assert(ds.orbs[drops::find_orb(ds, orb_ow)].experience == 9);

    ds.orbs[drops::find_orb(ds, orb_ne)].pickup_delay = 0;
    ds.orbs[drops::find_orb(ds, orb_ow)].pickup_delay = 0;
    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_END, 20.5, 140.0, 20.5) == 0);
    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_NETHER, 20.5, 140.0, 20.5) == 11);
    assert(drops::find_orb(ds, orb_ne) == -1);
    assert(drops::find_orb(ds, orb_ow) >= 0);
    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_NETHER, 20.5, 140.0, 20.5) == 0);
    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_OVERWORLD, 20.5, 140.0, 20.5) == 9);
    assert(drops::find_orb(ds, orb_ow) == -1);
}

fn test_wave85b_parity() {
    var ds = drops::Store {};
    let st2 = item::ItemStack { item_id: item::ITEM_DIAMOND, count: 2 };
    let st3 = item::ItemStack { item_id: item::ITEM_DIAMOND, count: 3 };
    let st5 = item::ItemStack { item_id: item::ITEM_DIAMOND, count: 5 };

    // 1. spawn_with_vel_dim stamps .dim across Overworld, Nether, and End with no cross-dim merge.
    let v_ow = drops::spawn_with_vel_dim(ds, world::DIM_OVERWORLD, 30.5, 140.0, 30.5, 0.05, 0.2, 0.0, st2, 0);
    let v_ne = drops::spawn_with_vel_dim(ds, world::DIM_NETHER, 30.5, 140.0, 30.5, 0.05, 0.2, 0.0, st3, 0);
    let v_en = drops::spawn_with_vel_dim(ds, world::DIM_END, 30.5, 140.0, 30.5, 0.05, 0.2, 0.0, st5, 0);
    assert(v_ow != 0 && v_ne != 0 && v_en != 0);
    assert(v_ow != v_ne && v_ow != v_en && v_ne != v_en);
    let vi_ow = drops::find_drop(ds, v_ow);
    let vi_ne = drops::find_drop(ds, v_ne);
    let vi_en = drops::find_drop(ds, v_en);
    assert(ds.items[vi_ow].dim == world::DIM_OVERWORLD && ds.items[vi_ow].stack.count == 2);
    assert(ds.items[vi_ne].dim == world::DIM_NETHER && ds.items[vi_ne].stack.count == 3);
    assert(ds.items[vi_en].dim == world::DIM_END && ds.items[vi_en].stack.count == 5);
    assert(drops::find_pickup_index_dim(ds, world::DIM_OVERWORLD, 30.5, 140.0, 30.5) == vi_ow);
    assert(drops::find_pickup_index_dim(ds, world::DIM_NETHER, 30.5, 140.0, 30.5) == vi_ne);
    assert(drops::find_pickup_index_dim(ds, world::DIM_END, 30.5, 140.0, 30.5) == vi_en);

    // 2. spawn_from_player_dim stamps .dim across all 3 dims and isolates pickup lookup.
    let p_ow = drops::spawn_from_player_dim(ds, world::DIM_OVERWORLD, 40.5, 140.0, 40.5, 0.0, 0.0, st2);
    let p_ne = drops::spawn_from_player_dim(ds, world::DIM_NETHER, 40.5, 140.0, 40.5, 0.0, 0.0, st3);
    let p_en = drops::spawn_from_player_dim(ds, world::DIM_END, 40.5, 140.0, 40.5, 0.0, 0.0, st5);
    assert(p_ow != 0 && p_ne != 0 && p_en != 0);
    assert(p_ow != p_ne && p_ow != p_en && p_ne != p_en);
    let pi_ow = drops::find_drop(ds, p_ow);
    let pi_ne = drops::find_drop(ds, p_ne);
    let pi_en = drops::find_drop(ds, p_en);
    assert(ds.items[pi_ow].dim == world::DIM_OVERWORLD && ds.items[pi_ow].stack.count == 2);
    assert(ds.items[pi_ne].dim == world::DIM_NETHER && ds.items[pi_ne].stack.count == 3);
    assert(ds.items[pi_en].dim == world::DIM_END && ds.items[pi_en].stack.count == 5);
    assert(drops::find_pickup_index_dim(ds, world::DIM_NETHER, 40.5, 140.0, 40.5) == -1);
    ds.items[pi_ow].pickup_delay = 0;
    ds.items[pi_ne].pickup_delay = 0;
    ds.items[pi_en].pickup_delay = 0;
    assert(drops::find_pickup_index_dim(ds, world::DIM_OVERWORLD, 40.5, 140.0, 40.5) == pi_ow);
    assert(drops::find_pickup_index_dim(ds, world::DIM_NETHER, 40.5, 140.0, 40.5) == pi_ne);
    assert(drops::find_pickup_index_dim(ds, world::DIM_END, 40.5, 140.0, 40.5) == pi_en);

    // Merging via spawn_dim in End only touches the End entry at (40.5, 140.0, 40.5).
    let pm_en = drops::spawn_dim(ds, world::DIM_END, 40.5, 140.0, 40.5, st2);
    assert(pm_en == p_en);
    assert(ds.items[drops::find_drop(ds, p_en)].stack.count == 7);
    assert(ds.items[drops::find_drop(ds, p_ow)].stack.count == 2);
    assert(ds.items[drops::find_drop(ds, p_ne)].stack.count == 3);

    // 3. spawn_xp_split_dim stamps .dim across all 3 dims without cross-dim merging,
    // and tick_orbs_for_player_dim collects strictly per dimension.
    let n_ow = drops::spawn_xp_split_dim(ds, world::DIM_OVERWORLD, 12, 50.5, 140.5, 50.5);
    let n_ne = drops::spawn_xp_split_dim(ds, world::DIM_NETHER, 19, 50.5, 140.5, 50.5);
    let n_en = drops::spawn_xp_split_dim(ds, world::DIM_END, 27, 50.5, 140.5, 50.5);
    assert(n_ow >= 1 && n_ne >= 1 && n_en >= 1);
    assert((ds.orbs.len as i32) == n_ow + n_ne + n_en);
    var sum_ow: i32 = 0;
    var sum_ne: i32 = 0;
    var sum_en: i32 = 0;
    for &o in ds.orbs {
        o.pickup_delay = 0;
        if o.dim == world::DIM_OVERWORLD {
            sum_ow += o.experience;
        } else if o.dim == world::DIM_NETHER {
            sum_ne += o.experience;
        } else if o.dim == world::DIM_END {
            sum_en += o.experience;
        } else {
            assert(false);
        }
    }
    assert(sum_ow == 12 && sum_ne == 19 && sum_en == 27);

    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_NETHER, 50.5, 140.0, 50.5) == 19);
    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_NETHER, 50.5, 140.0, 50.5) == 0);
    var alive_after_ne: i32 = 0;
    for o in ds.orbs {
        if o.alive {
            assert(o.dim != world::DIM_NETHER);
            alive_after_ne++;
        }
    }
    assert(alive_after_ne == n_ow + n_en);

    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_END, 50.5, 140.0, 50.5) == 27);
    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_END, 50.5, 140.0, 50.5) == 0);
    var alive_after_en: i32 = 0;
    for o in ds.orbs {
        if o.alive {
            assert(o.dim == world::DIM_OVERWORLD);
            alive_after_en++;
        }
    }
    assert(alive_after_en == n_ow);

    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_OVERWORLD, 50.5, 140.0, 50.5) == 12);
    assert(drops::tick_orbs_for_player_dim(ds, world::DIM_OVERWORLD, 50.5, 140.0, 50.5) == 0);
    for o in ds.orbs {
        assert(!o.alive);
    }
}

fn test_wave86_parity() {
    var w = world::World { is_superflat: true };
    let cx: i32 = 3;
    let cz: i32 = -2;
    let bx: i32 = cx * 16 + 4;
    let by: i32 = 140;
    let bz: i32 = cz * 16 + 7;

    // Unloaded before ensure_chunk_dim in all 3 dimensions.
    assert(world::find_chunk_dim(w, world::DIM_OVERWORLD, cx, cz) < 0);
    assert(world::find_chunk_dim(w, world::DIM_NETHER, cx, cz) < 0);
    assert(world::find_chunk_dim(w, world::DIM_END, cx, cz) < 0);
    let _, pre_ok = world::get_block_if_loaded_dim(w, world::DIM_NETHER, bx, by, bz);
    assert(!pre_ok);

    // ensure_chunk_dim + find_chunk_dim maintain distinct chunk indices for identical (cx, cz).
    let ci_ow = world::ensure_chunk_dim(w, world::DIM_OVERWORLD, cx, cz);
    let ci_ne = world::ensure_chunk_dim(w, world::DIM_NETHER, cx, cz);
    let ci_en = world::ensure_chunk_dim(w, world::DIM_END, cx, cz);
    assert(ci_ow >= 0 && ci_ne >= 0 && ci_en >= 0);
    assert(ci_ow != ci_ne && ci_ow != ci_en && ci_ne != ci_en);
    assert(world::find_chunk_dim(w, world::DIM_OVERWORLD, cx, cz) == ci_ow);
    assert(world::find_chunk_dim(w, world::DIM_NETHER, cx, cz) == ci_ne);
    assert(world::find_chunk_dim(w, world::DIM_END, cx, cz) == ci_en);
    assert(world::ensure_chunk_dim(w, world::DIM_NETHER, cx, cz) == ci_ne);
    assert(world::find_chunk_dim(w, world::DIM_OVERWORLD, cx + 1, cz) < 0);

    // get_block_if_loaded_dim returns distinct blocks per dim at identical (x, y, z).
    let blk_ow = blocks::STONE;
    let blk_ne = blocks::id_by_name("minecraft:netherrack");
    let blk_en = blocks::id_by_name("minecraft:end_stone");
    assert(blk_ne != blocks::AIR && blk_en != blocks::AIR);
    assert(blk_ow != blk_ne && blk_ow != blk_en && blk_ne != blk_en);
    world::set_block_dim(w, world::DIM_OVERWORLD, bx, by, bz, blk_ow);
    world::set_block_dim(w, world::DIM_NETHER, bx, by, bz, blk_ne);
    world::set_block_dim(w, world::DIM_END, bx, by, bz, blk_en);

    let got_ow, ok_ow = world::get_block_if_loaded_dim(w, world::DIM_OVERWORLD, bx, by, bz);
    let got_ne, ok_ne = world::get_block_if_loaded_dim(w, world::DIM_NETHER, bx, by, bz);
    let got_en, ok_en = world::get_block_if_loaded_dim(w, world::DIM_END, bx, by, bz);
    assert(ok_ow && got_ow == blk_ow);
    assert(ok_ne && got_ne == blk_ne);
    assert(ok_en && got_en == blk_en);

    let _, unl_ok = world::get_block_if_loaded_dim(w, world::DIM_END, (cx + 1) * 16, by, bz);
    assert(!unl_ok);
}

fn test_wave87_parity() {
    // 1. plugin::host_set_block_dim stamps HostAction.dim for Nether vs Overworld.
    var bus = plugin::Bus {};
    plugin::host_set_block_dim(bus, world::DIM_NETHER, 10, 64, -5, blocks::STONE);
    plugin::host_set_block_dim(bus, world::DIM_OVERWORLD, 10, 64, -5, blocks::STONE);
    assert(bus.host_actions.len == 2);
    var actions: plugin::HostAction[>..] = [];
    plugin::drain_host_actions(bus, actions);
    assert(actions.len == 2);
    assert(actions[0].dim == world::DIM_NETHER);
    assert(actions[0].x == 10 && actions[0].y == 64 && actions[0].z == -5 && actions[0].block_id == blocks::STONE);
    assert(actions[1].dim == world::DIM_OVERWORLD);
    assert(bus.host_actions.len == 0);

    // 2. boat::spawn_dim records Boat.dim for Nether vs Overworld and cleans up global table.
    boat::reset();
    let oak_boat = item::id_by_name("minecraft:oak_boat");
    let zero_yaw: f32 = 0.0;
    let eid_ne = boat::spawn_dim(world::DIM_NETHER, oak_boat, false, 0, 12.0, 64.0, -8.0, zero_yaw, boat::ORIGIN_JAVA);
    let eid_ow = boat::spawn_dim(world::DIM_OVERWORLD, oak_boat, false, 0, 12.0, 64.0, -8.0, zero_yaw, boat::ORIGIN_BEDROCK);
    let bidx_ne = boat::find_by_entity_id(eid_ne);
    let bidx_ow = boat::find_by_entity_id(eid_ow);
    assert(bidx_ne >= 0 && bidx_ow >= 0 && bidx_ne != bidx_ow);
    assert(boat::g_boats[bidx_ne].dim == world::DIM_NETHER);
    assert(boat::g_boats[bidx_ow].dim == world::DIM_OVERWORLD);
    boat::reset();

    // 3. Furnace & campfire dim isolation at identical (x, y, z) + CampfireCookDrop.dim propagation.
    var cs = container::Store {};
    let fx: i32 = 33;
    let fy: i32 = 65;
    let fz: i32 = -17;
    let fi_ow = container::ensure_furnace_kind_dim(cs, world::DIM_OVERWORLD, fx, fy, fz, container::FurnaceKind.Regular);
    let fi_ne = container::ensure_furnace_kind_dim(cs, world::DIM_NETHER, fx, fy, fz, container::FurnaceKind.BlastFurnace);
    let fi_en = container::ensure_furnace_kind_dim(cs, world::DIM_END, fx, fy, fz, container::FurnaceKind.Smoker);
    assert(fi_ow >= 0 && fi_ne >= 0 && fi_en >= 0);
    assert(fi_ow != fi_ne && fi_ow != fi_en && fi_ne != fi_en);
    assert(cs.furnaces[fi_ow].dim == world::DIM_OVERWORLD);
    assert(cs.furnaces[fi_ne].dim == world::DIM_NETHER);
    assert(cs.furnaces[fi_en].dim == world::DIM_END);
    assert(container::find_furnace_dim(cs, world::DIM_OVERWORLD, fx, fy, fz) == fi_ow);
    assert(container::find_furnace_dim(cs, world::DIM_NETHER, fx, fy, fz) == fi_ne);
    assert(container::find_furnace_dim(cs, world::DIM_END, fx, fy, fz) == fi_en);

    let ci_ow = container::ensure_campfire_dim(cs, world::DIM_OVERWORLD, fx, fy, fz);
    let ci_ne = container::ensure_campfire_dim(cs, world::DIM_NETHER, fx, fy, fz);
    assert(ci_ow >= 0 && ci_ne >= 0 && ci_ow != ci_ne);
    assert(cs.campfires[ci_ow].dim == world::DIM_OVERWORLD);
    assert(cs.campfires[ci_ne].dim == world::DIM_NETHER);
    let raw_beef = item::id_by_name("minecraft:beef");
    assert(raw_beef != item::ITEM_AIR);
    assert(container::campfire_add_item_dim(cs, world::DIM_NETHER, fx, fy, fz, raw_beef));
    assert(container::campfire_add_item_dim(cs, world::DIM_OVERWORLD, fx, fy, fz, raw_beef));

    var cf_drops_ne: container::CampfireCookDrop[>..] = [];
    let popped_ne = container::campfire_pop_all_dim(cs, world::DIM_NETHER, fx, fy, fz, cf_drops_ne);
    assert(popped_ne == 1 && cf_drops_ne.len == 1);
    assert(cf_drops_ne[0].dim == world::DIM_NETHER);
    assert(cf_drops_ne[0].item.item_id == raw_beef);

    var cf_drops_ow: container::CampfireCookDrop[>..] = [];
    let popped_ow = container::campfire_pop_all_dim(cs, world::DIM_OVERWORLD, fx, fy, fz, cf_drops_ow);
    assert(popped_ow == 1 && cf_drops_ow.len == 1);
    assert(cf_drops_ow[0].dim == world::DIM_OVERWORLD);
    assert(cf_drops_ow[0].item.item_id == raw_beef);

    // 4. randomticks::LeafDrop & PlayerChunk .dim fields + cross-dim proximity isolation.
    let ld_def = randomticks::LeafDrop { x: 1, y: 70, z: 2, item_id: raw_beef, count: 1 };
    let ld_ne = randomticks::LeafDrop { x: 1, y: 70, z: 2, item_id: raw_beef, count: 1, dim: world::DIM_NETHER };
    assert(ld_def.dim == world::DIM_OVERWORLD);
    assert(ld_ne.dim == world::DIM_NETHER);

    var centers: randomticks::PlayerChunk[>..] = [];
    centers.push(randomticks::PlayerChunk { cx: 4, cz: -3, dim: world::DIM_NETHER });
    assert(centers[0].dim == world::DIM_NETHER);
    assert(randomticks::is_chunk_near_any_player(world::DIM_NETHER, 4, -3, centers, 8));
    assert(randomticks::is_chunk_near_any_player(world::DIM_NETHER, 8, -3, centers, 8));
    assert(!randomticks::is_chunk_near_any_player(world::DIM_OVERWORLD, 4, -3, centers, 8));
    assert(!randomticks::is_chunk_near_any_player(world::DIM_END, 4, -3, centers, 8));
}

fn test_wave88_parity() {
    // 1. LWC5 persistence round-trip & LWC4 backward compatibility for multi-dim furnaces/campfires.
    var cs = container::Store {};
    let fx: i32 = 41;
    let fy: i32 = 66;
    let fz: i32 = -23;
    let fi_ow = container::ensure_furnace_kind_dim(cs, world::DIM_OVERWORLD, fx, fy, fz, container::FurnaceKind.Regular);
    let fi_ne = container::ensure_furnace_kind_dim(cs, world::DIM_NETHER, fx, fy, fz, container::FurnaceKind.BlastFurnace);
    let fi_en = container::ensure_furnace_kind_dim(cs, world::DIM_END, fx, fy, fz, container::FurnaceKind.Smoker);
    assert(fi_ow >= 0 && fi_ne >= 0 && fi_en >= 0);

    let ci_ow = container::ensure_campfire_dim(cs, world::DIM_OVERWORLD, fx, fy, fz);
    let ci_ne = container::ensure_campfire_dim(cs, world::DIM_NETHER, fx, fy, fz);
    let ci_en = container::ensure_campfire_dim(cs, world::DIM_END, fx, fy, fz);
    assert(ci_ow >= 0 && ci_ne >= 0 && ci_en >= 0);
    assert(container::campfire_set_lit_dim(cs, world::DIM_NETHER, fx, fy, fz, false));

    var buf5: u8[>..] = [];
    container::encode_lwc5(cs, buf5);
    var dec5 = container::Store {};
    assert(container::decode_lwc(buf5, dec5));
    assert(dec5.furnaces.len == 3);
    assert(dec5.campfires.len == 3);
    let df_ow = container::find_furnace_dim(dec5, world::DIM_OVERWORLD, fx, fy, fz);
    let df_ne = container::find_furnace_dim(dec5, world::DIM_NETHER, fx, fy, fz);
    let df_en = container::find_furnace_dim(dec5, world::DIM_END, fx, fy, fz);
    assert(df_ow >= 0 && df_ne >= 0 && df_en >= 0);
    assert(dec5.furnaces[df_ow].dim == world::DIM_OVERWORLD && dec5.furnaces[df_ow].kind == container::FurnaceKind.Regular);
    assert(dec5.furnaces[df_ne].dim == world::DIM_NETHER && dec5.furnaces[df_ne].kind == container::FurnaceKind.BlastFurnace);
    assert(dec5.furnaces[df_en].dim == world::DIM_END && dec5.furnaces[df_en].kind == container::FurnaceKind.Smoker);

    let dc_ow = container::find_campfire_dim(dec5, world::DIM_OVERWORLD, fx, fy, fz);
    let dc_ne = container::find_campfire_dim(dec5, world::DIM_NETHER, fx, fy, fz);
    let dc_en = container::find_campfire_dim(dec5, world::DIM_END, fx, fy, fz);
    assert(dc_ow >= 0 && dc_ne >= 0 && dc_en >= 0);
    assert(dec5.campfires[dc_ow].dim == world::DIM_OVERWORLD && dec5.campfires[dc_ow].lit);
    assert(dec5.campfires[dc_ne].dim == world::DIM_NETHER && !dec5.campfires[dc_ne].lit);
    assert(dec5.campfires[dc_en].dim == world::DIM_END && dec5.campfires[dc_en].lit);

    var buf4: u8[>..] = [];
    container::encode_lwc4(cs, buf4);
    var dec4 = container::Store {};
    assert(container::decode_lwc(buf4, dec4));
    assert(dec4.furnaces.len == 3);
    assert(dec4.campfires.len == 3);
    for f in dec4.furnaces {
        assert(f.dim == world::DIM_OVERWORLD);
    }
    for cf in dec4.campfires {
        assert(cf.dim == world::DIM_OVERWORLD);
    }

    // 2. boat::SyncEvent.dim stamped on EV_SPAWN, EV_HURT, and EV_REMOVE.
    boat::reset();
    let oak_boat = item::id_by_name("minecraft:oak_boat");
    let zero_yaw: f32 = 0.0;
    let beid = boat::spawn_dim(world::DIM_NETHER, oak_boat, false, 0, 5.0, 64.0, -9.0, zero_yaw, boat::ORIGIN_JAVA);
    let bidx = boat::find_by_entity_id(beid);
    assert(bidx >= 0);
    let broke_hit, _, _, _, _, _ = boat::damage_boat(bidx, 1.0, false, boat::ORIGIN_JAVA);
    assert(!broke_hit);
    let broke_rm, _, _, _, _, _ = boat::damage_boat(bidx, 1.0, true, boat::ORIGIN_JAVA);
    assert(broke_rm);
    assert(boat::g_sync_events.len == 3);
    assert(boat::g_sync_events[0].kind == boat::EV_SPAWN && boat::g_sync_events[0].dim == world::DIM_NETHER);
    assert(boat::g_sync_events[1].kind == boat::EV_HURT && boat::g_sync_events[1].dim == world::DIM_NETHER);
    assert(boat::g_sync_events[2].kind == boat::EV_REMOVE && boat::g_sync_events[2].dim == world::DIM_NETHER);
    boat::reset();

    // 3. terrain::async_gen_cancel_dim cancels only the matching dimension.
    var q = terrain::AsyncChunkGenQueue {};
    let test_seed: i64 = 123456789;
    let test_cx:   i32 = 7;
    let test_cz:   i32 = -4;
    q.pending.push(terrain::ChunkGenRequest {
        seq:      1,
        seed:     test_seed,
        cx:       test_cx,
        cz:       test_cz,
        priority: 0,
        dim:      world::DIM_OVERWORLD,
    });
    assert(!terrain::async_gen_cancel_dim(q, test_seed, world::DIM_NETHER, test_cx, test_cz));
    assert(q.pending.len == 1);
    assert(terrain::async_gen_cancel_dim(q, test_seed, world::DIM_OVERWORLD, test_cx, test_cz));
    assert(q.pending.len == 0);
}

fn test_wave89_parity() {
    // ChestData, HopperData, DispenserData default dim == 0 (Overworld) and preserve explicit Nether/End dim on Store.
    var cs = container::Store {};
    let ch_def = container::ChestData { x: 1, y: 64, z: 2 };
    let hp_def = container::HopperData { x: 3, y: 64, z: 4 };
    let dp_def = container::DispenserData { x: 5, y: 64, z: 6 };
    assert(ch_def.dim == world::DIM_OVERWORLD);
    assert(hp_def.dim == world::DIM_OVERWORLD);
    assert(dp_def.dim == world::DIM_OVERWORLD);

    cs.chests.push(ch_def);
    cs.chests.push(container::ChestData { x: 1, y: 64, z: 2, dim: world::DIM_NETHER });
    cs.chests.push(container::ChestData { x: 1, y: 64, z: 2, dim: world::DIM_END });
    assert(cs.chests.len == 3);
    assert(cs.chests[0].dim == 0 && cs.chests[1].dim == world::DIM_NETHER && cs.chests[2].dim == world::DIM_END);

    cs.hoppers.push(hp_def);
    cs.hoppers.push(container::HopperData { x: 3, y: 64, z: 4, dim: world::DIM_NETHER });
    cs.hoppers.push(container::HopperData { x: 3, y: 64, z: 4, dim: world::DIM_END });
    assert(cs.hoppers.len == 3);
    assert(cs.hoppers[0].dim == 0 && cs.hoppers[1].dim == world::DIM_NETHER && cs.hoppers[2].dim == world::DIM_END);

    cs.dispensers.push(dp_def);
    cs.dispensers.push(container::DispenserData { x: 5, y: 64, z: 6, is_dropper: true, dim: world::DIM_NETHER });
    cs.dispensers.push(container::DispenserData { x: 5, y: 64, z: 6, dim: world::DIM_END });
    assert(cs.dispensers.len == 3);
    assert(cs.dispensers[0].dim == 0 && cs.dispensers[1].dim == world::DIM_NETHER && cs.dispensers[2].dim == world::DIM_END);
}

fn test_wave90_parity() {
    // 1. LWC6 round-trip preserves .dim for all 5 container types at identical (x, y, z);
    //    LWC5 backward compatibility defaults chest/hopper/dispenser .dim to 0 while keeping furnace/campfire .dim.
    var cs = container::Store {};
    let px: i32 = 22;
    let py: i32 = 65;
    let pz: i32 = -17;
    let sample_item = item::id_by_name("minecraft:beef");
    assert(sample_item != item::ITEM_AIR);

    let ch_ow = container::ensure_chest_dim(cs, world::DIM_OVERWORLD, px, py, pz);
    let ch_ne = container::ensure_chest_dim(cs, world::DIM_NETHER, px, py, pz);
    let ch_en = container::ensure_chest_dim(cs, world::DIM_END, px, py, pz);
    assert(ch_ow >= 0 && ch_ne >= 0 && ch_en >= 0);
    assert(ch_ow != ch_ne && ch_ne != ch_en && ch_ow != ch_en);
    assert(container::chest_insert_stack(cs, ch_ne, item::ItemStack { item_id: sample_item, count: 3 }) == 0);

    let hp_ow = container::ensure_hopper_dim(cs, world::DIM_OVERWORLD, px, py, pz);
    let hp_ne = container::ensure_hopper_dim(cs, world::DIM_NETHER, px, py, pz);
    let hp_en = container::ensure_hopper_dim(cs, world::DIM_END, px, py, pz);
    assert(hp_ow >= 0 && hp_ne >= 0 && hp_en >= 0);

    let dp_ow = container::ensure_dispenser_dim(cs, world::DIM_OVERWORLD, px, py, pz, false);
    let dp_ne = container::ensure_dispenser_dim(cs, world::DIM_NETHER, px, py, pz, true);
    let dp_en = container::ensure_dispenser_dim(cs, world::DIM_END, px, py, pz, false);
    assert(dp_ow >= 0 && dp_ne >= 0 && dp_en >= 0);

    assert(container::ensure_furnace_kind_dim(cs, world::DIM_OVERWORLD, px, py, pz, container::FurnaceKind.Regular) >= 0);
    assert(container::ensure_furnace_kind_dim(cs, world::DIM_NETHER, px, py, pz, container::FurnaceKind.BlastFurnace) >= 0);
    assert(container::ensure_furnace_kind_dim(cs, world::DIM_END, px, py, pz, container::FurnaceKind.Smoker) >= 0);

    assert(container::ensure_campfire_dim(cs, world::DIM_OVERWORLD, px, py, pz) >= 0);
    assert(container::ensure_campfire_dim(cs, world::DIM_NETHER, px, py, pz) >= 0);
    assert(container::ensure_campfire_dim(cs, world::DIM_END, px, py, pz) >= 0);

    var buf6: u8[>..] = [];
    container::encode_lwc6(cs, buf6);
    assert(buf6.len >= 4 && buf6[0..4] == "LWC6");
    var dec6 = container::Store {};
    assert(container::decode_lwc(buf6, dec6));
    assert(dec6.chests.len == 3 && dec6.hoppers.len == 3 && dec6.dispensers.len == 3);
    assert(dec6.furnaces.len == 3 && dec6.campfires.len == 3);

    let dch_ow = container::find_chest_dim(dec6, world::DIM_OVERWORLD, px, py, pz);
    let dch_ne = container::find_chest_dim(dec6, world::DIM_NETHER, px, py, pz);
    let dch_en = container::find_chest_dim(dec6, world::DIM_END, px, py, pz);
    assert(dch_ow >= 0 && dch_ne >= 0 && dch_en >= 0);
    assert(dec6.chests[dch_ow].dim == world::DIM_OVERWORLD);
    assert(dec6.chests[dch_ne].dim == world::DIM_NETHER && dec6.chests[dch_ne].slots[0].count == 3);
    assert(dec6.chests[dch_en].dim == world::DIM_END);

    let dhp_ow = container::find_hopper_dim(dec6, world::DIM_OVERWORLD, px, py, pz);
    let dhp_ne = container::find_hopper_dim(dec6, world::DIM_NETHER, px, py, pz);
    let dhp_en = container::find_hopper_dim(dec6, world::DIM_END, px, py, pz);
    assert(dhp_ow >= 0 && dhp_ne >= 0 && dhp_en >= 0);
    assert(dec6.hoppers[dhp_ow].dim == world::DIM_OVERWORLD && dec6.hoppers[dhp_ne].dim == world::DIM_NETHER && dec6.hoppers[dhp_en].dim == world::DIM_END);

    let ddp_ow = container::find_dispenser_dim(dec6, world::DIM_OVERWORLD, px, py, pz);
    let ddp_ne = container::find_dispenser_dim(dec6, world::DIM_NETHER, px, py, pz);
    let ddp_en = container::find_dispenser_dim(dec6, world::DIM_END, px, py, pz);
    assert(ddp_ow >= 0 && ddp_ne >= 0 && ddp_en >= 0);
    assert(dec6.dispensers[ddp_ow].dim == world::DIM_OVERWORLD && dec6.dispensers[ddp_ne].dim == world::DIM_NETHER && dec6.dispensers[ddp_ne].is_dropper && dec6.dispensers[ddp_en].dim == world::DIM_END);

    assert(container::find_furnace_dim(dec6, world::DIM_OVERWORLD, px, py, pz) >= 0);
    assert(container::find_furnace_dim(dec6, world::DIM_NETHER, px, py, pz) >= 0);
    assert(container::find_furnace_dim(dec6, world::DIM_END, px, py, pz) >= 0);
    assert(container::find_campfire_dim(dec6, world::DIM_OVERWORLD, px, py, pz) >= 0);
    assert(container::find_campfire_dim(dec6, world::DIM_NETHER, px, py, pz) >= 0);
    assert(container::find_campfire_dim(dec6, world::DIM_END, px, py, pz) >= 0);

    var buf5: u8[>..] = [];
    container::encode_lwc5(cs, buf5);
    assert(buf5.len >= 4 && buf5[0..4] == "LWC5");
    var dec5 = container::Store {};
    assert(container::decode_lwc(buf5, dec5));
    assert(dec5.chests.len == 3 && dec5.hoppers.len == 3 && dec5.dispensers.len == 3);
    for c in dec5.chests { assert(c.dim == world::DIM_OVERWORLD); }
    for h in dec5.hoppers { assert(h.dim == world::DIM_OVERWORLD); }
    for d in dec5.dispensers { assert(d.dim == world::DIM_OVERWORLD); }
    assert(container::find_furnace_dim(dec5, world::DIM_NETHER, px, py, pz) >= 0);
    assert(container::find_furnace_dim(dec5, world::DIM_END, px, py, pz) >= 0);
    assert(container::find_campfire_dim(dec5, world::DIM_NETHER, px, py, pz) >= 0);
    assert(container::find_campfire_dim(dec5, world::DIM_END, px, py, pz) >= 0);

    // 2. Chest/Hopper/Dispenser _dim isolation & double-chest guard.
    var iso = container::Store {};
    let ic_ow = container::ensure_chest_dim(iso, world::DIM_OVERWORLD, 10, 64, 10);
    let ic_ne = container::ensure_chest_dim(iso, world::DIM_NETHER, 10, 64, 10);
    let ic_ne2 = container::ensure_chest_dim(iso, world::DIM_NETHER, 11, 64, 10);
    assert(ic_ow >= 0 && ic_ne >= 0 && ic_ne2 >= 0);
    assert(container::find_chest_dim(iso, world::DIM_OVERWORLD, 10, 64, 10) == ic_ow);
    assert(container::find_chest_dim(iso, world::DIM_NETHER, 10, 64, 10) == ic_ne);
    assert(container::find_chest_dim(iso, world::DIM_END, 10, 64, 10) < 0);
    assert(!container::is_double_chest_dim(iso, world::DIM_OVERWORLD, 10, 64, 10));
    assert(container::is_double_chest_dim(iso, world::DIM_NETHER, 10, 64, 10));

    let ih_ow = container::ensure_hopper_dim(iso, world::DIM_OVERWORLD, 10, 63, 10);
    let ih_ne = container::ensure_hopper_dim(iso, world::DIM_NETHER, 10, 63, 10);
    assert(ih_ow >= 0 && ih_ne >= 0 && ih_ow != ih_ne);
    assert(container::find_hopper_dim(iso, world::DIM_OVERWORLD, 10, 63, 10) == ih_ow);
    assert(container::find_hopper_dim(iso, world::DIM_NETHER, 10, 63, 10) == ih_ne);

    let id_ow = container::ensure_dispenser_dim(iso, world::DIM_OVERWORLD, 12, 64, 10, false);
    let id_ne = container::ensure_dispenser_dim(iso, world::DIM_NETHER, 12, 64, 10, true);
    assert(id_ow >= 0 && id_ne >= 0 && id_ow != id_ne);
    assert(container::remove_dispenser_dim(iso, world::DIM_OVERWORLD, 12, 64, 10));
    assert(container::find_dispenser_dim(iso, world::DIM_OVERWORLD, 12, 64, 10) < 0);
    assert(container::find_dispenser_dim(iso, world::DIM_NETHER, 12, 64, 10) == id_ne);

    // 3. Cross-dim hopper transfer rejection (no cross-dim item teleportation).
    assert(container::chest_insert_stack(iso, ic_ne, item::ItemStack { item_id: sample_item, count: 2 }) == 0);
    var h_ow = container::HopperData { active: true, dim: world::DIM_OVERWORLD };
    assert(container::hopper_insert_one_ex(h_ow, sample_item, 0, 0));
    assert(!container::hopper_push_to_chest(iso, h_ow, ic_ne));
    assert(!container::hopper_pull_from_chest(iso, h_ow, ic_ne));
    assert(container::hopper_insert_one_ex(iso.hoppers[ih_ow], sample_item, 0, 0));
    assert(!container::hopper_push_to_hopper(iso, ih_ow, ih_ne, false));
    // Same-dim transfer still succeeds.
    assert(container::hopper_push_to_chest(iso, h_ow, ic_ow));
    assert(container::hopper_pull_from_chest(iso, h_ow, ic_ow));

    assert(container::remove_chest_dim(iso, world::DIM_NETHER, 11, 64, 10));
    assert(!container::is_double_chest_dim(iso, world::DIM_NETHER, 10, 64, 10));
    assert(container::find_chest_dim(iso, world::DIM_OVERWORLD, 10, 64, 10) == ic_ow);
    assert(container::remove_hopper_dim(iso, world::DIM_OVERWORLD, 10, 63, 10));
    assert(container::find_hopper_dim(iso, world::DIM_OVERWORLD, 10, 63, 10) < 0);
    assert(container::find_hopper_dim(iso, world::DIM_NETHER, 10, 63, 10) == ih_ne);

    // 4. BrewingStandData, BeaconData, ExplosionResult, QueuedExplosion, DripleafEvent .dim defaults & explicit values.
    let bs_def = container::BrewingStandData {};
    let bs_ne = container::BrewingStandData { x: 1, y: 64, z: 2, dim: world::DIM_NETHER };
    assert(bs_def.dim == world::DIM_OVERWORLD && bs_ne.dim == world::DIM_NETHER);

    let bc_def = container::BeaconData {};
    let bc_en = container::BeaconData { x: 3, y: 64, z: 4, dim: world::DIM_END };
    assert(bc_def.dim == world::DIM_OVERWORLD && bc_en.dim == world::DIM_END);

    let ex_def = combat_sim::ExplosionResult {};
    let ex_ne = combat_sim::ExplosionResult { x: 1.0, y: 64.0, z: 2.0, power: 4.0, radius: 8.0, dim: world::DIM_NETHER };
    assert(ex_def.dim == world::DIM_OVERWORLD && ex_ne.dim == world::DIM_NETHER);

    let qe_def = mob::QueuedExplosion { mob_id: 7, x: 1.0, y: 65.0, z: 2.0, power: 3.0 };
    let qe_en = mob::QueuedExplosion { mob_id: 8, x: 1.0, y: 65.0, z: 2.0, power: 3.0, dim: world::DIM_END };
    assert(qe_def.dim == world::DIM_OVERWORLD && qe_en.dim == world::DIM_END);

    let dl_def = interact::DripleafEvent {};
    let dl_ne = interact::DripleafEvent { x: 5, y: 64, z: 6, dim: world::DIM_NETHER };
    assert(dl_def.dim == world::DIM_OVERWORLD && dl_ne.dim == world::DIM_NETHER);
}

fn test_wave91_parity() {
    // 1. Default .dim == Overworld (0) on final 5 positional block-entity structs.
    assert((container::JukeboxData {}).dim == world::DIM_OVERWORLD);
    assert((container::LecternData {}).dim == world::DIM_OVERWORLD);
    assert((container::ChiseledBookshelfData {}).dim == world::DIM_OVERWORLD);
    assert((container::DecoratedPotData {}).dim == world::DIM_OVERWORLD);
    assert((container::ShulkerBoxData {}).dim == world::DIM_OVERWORLD);
    // 2. All 5 block-entity _dim helper suites isolate identical (20, 64, 20) across OW/Nether/End.
    var st = container::Store {};
    let jb_ow = container::ensure_jukebox_dim(st, world::DIM_OVERWORLD, 20, 64, 20);
    let jb_ne = container::ensure_jukebox_dim(st, world::DIM_NETHER, 20, 64, 20);
    let jb_en = container::ensure_jukebox_dim(st, world::DIM_END, 20, 64, 20);
    assert(jb_ow >= 0 && jb_ne >= 0 && jb_en >= 0 && jb_ow != jb_ne && jb_ow != jb_en && jb_ne != jb_en);
    assert(st.jukeboxes[jb_ow].dim == world::DIM_OVERWORLD && st.jukeboxes[jb_ne].dim == world::DIM_NETHER && st.jukeboxes[jb_en].dim == world::DIM_END);
    assert(container::find_jukebox_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == jb_ow);
    assert(container::find_jukebox_dim(st, world::DIM_NETHER, 20, 64, 20) == jb_ne);
    assert(container::find_jukebox_dim(st, world::DIM_END, 20, 64, 20) == jb_en);
    assert(container::find_jukebox(st, 20, 64, 20) == jb_ow && container::ensure_jukebox(st, 20, 64, 20) == jb_ow);
    assert(container::remove_jukebox_dim(st, world::DIM_NETHER, 20, 64, 20));
    assert(container::find_jukebox_dim(st, world::DIM_NETHER, 20, 64, 20) < 0);
    assert(container::find_jukebox_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == jb_ow && container::find_jukebox_dim(st, world::DIM_END, 20, 64, 20) == jb_en);
    let lc_ow = container::ensure_lectern_dim(st, world::DIM_OVERWORLD, 20, 64, 20);
    let lc_ne = container::ensure_lectern_dim(st, world::DIM_NETHER, 20, 64, 20);
    let lc_en = container::ensure_lectern_dim(st, world::DIM_END, 20, 64, 20);
    assert(lc_ow >= 0 && lc_ne >= 0 && lc_en >= 0 && lc_ow != lc_ne && lc_ow != lc_en && lc_ne != lc_en);
    assert(st.lecterns[lc_ow].dim == world::DIM_OVERWORLD && st.lecterns[lc_ne].dim == world::DIM_NETHER && st.lecterns[lc_en].dim == world::DIM_END);
    assert(container::find_lectern_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == lc_ow);
    assert(container::find_lectern_dim(st, world::DIM_NETHER, 20, 64, 20) == lc_ne);
    assert(container::find_lectern_dim(st, world::DIM_END, 20, 64, 20) == lc_en);
    assert(container::find_lectern(st, 20, 64, 20) == lc_ow && container::ensure_lectern(st, 20, 64, 20) == lc_ow);
    assert(container::remove_lectern_dim(st, world::DIM_NETHER, 20, 64, 20));
    assert(container::find_lectern_dim(st, world::DIM_NETHER, 20, 64, 20) < 0);
    assert(container::find_lectern_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == lc_ow && container::find_lectern_dim(st, world::DIM_END, 20, 64, 20) == lc_en);
    let bs_ow = container::ensure_bookshelf_dim(st, world::DIM_OVERWORLD, 20, 64, 20);
    let bs_ne = container::ensure_bookshelf_dim(st, world::DIM_NETHER, 20, 64, 20);
    let bs_en = container::ensure_bookshelf_dim(st, world::DIM_END, 20, 64, 20);
    assert(bs_ow >= 0 && bs_ne >= 0 && bs_en >= 0 && bs_ow != bs_ne && bs_ow != bs_en && bs_ne != bs_en);
    assert(st.bookshelves[bs_ow].dim == world::DIM_OVERWORLD && st.bookshelves[bs_ne].dim == world::DIM_NETHER && st.bookshelves[bs_en].dim == world::DIM_END);
    assert(container::find_bookshelf_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == bs_ow);
    assert(container::find_bookshelf_dim(st, world::DIM_NETHER, 20, 64, 20) == bs_ne);
    assert(container::find_bookshelf_dim(st, world::DIM_END, 20, 64, 20) == bs_en);
    assert(container::find_bookshelf(st, 20, 64, 20) == bs_ow && container::ensure_bookshelf(st, 20, 64, 20) == bs_ow);
    assert(container::remove_bookshelf_dim(st, world::DIM_NETHER, 20, 64, 20));
    assert(container::find_bookshelf_dim(st, world::DIM_NETHER, 20, 64, 20) < 0);
    assert(container::find_bookshelf_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == bs_ow && container::find_bookshelf_dim(st, world::DIM_END, 20, 64, 20) == bs_en);
    let pt_ow = container::ensure_decorated_pot_dim(st, world::DIM_OVERWORLD, 20, 64, 20);
    let pt_ne = container::ensure_decorated_pot_dim(st, world::DIM_NETHER, 20, 64, 20);
    let pt_en = container::ensure_decorated_pot_dim(st, world::DIM_END, 20, 64, 20);
    assert(pt_ow >= 0 && pt_ne >= 0 && pt_en >= 0 && pt_ow != pt_ne && pt_ow != pt_en && pt_ne != pt_en);
    assert(st.pots[pt_ow].dim == world::DIM_OVERWORLD && st.pots[pt_ne].dim == world::DIM_NETHER && st.pots[pt_en].dim == world::DIM_END);
    assert(container::find_decorated_pot_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == pt_ow);
    assert(container::find_decorated_pot_dim(st, world::DIM_NETHER, 20, 64, 20) == pt_ne);
    assert(container::find_decorated_pot_dim(st, world::DIM_END, 20, 64, 20) == pt_en);
    assert(container::find_decorated_pot(st, 20, 64, 20) == pt_ow && container::ensure_decorated_pot(st, 20, 64, 20) == pt_ow);
    assert(container::remove_decorated_pot_dim(st, world::DIM_NETHER, 20, 64, 20));
    assert(container::find_decorated_pot_dim(st, world::DIM_NETHER, 20, 64, 20) < 0);
    assert(container::find_decorated_pot_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == pt_ow && container::find_decorated_pot_dim(st, world::DIM_END, 20, 64, 20) == pt_en);
    let sb_ow = container::ensure_shulker_box_dim(st, world::DIM_OVERWORLD, 20, 64, 20, 0);
    let sb_ne = container::ensure_shulker_box_dim(st, world::DIM_NETHER, 20, 64, 20, 14);
    let sb_en = container::ensure_shulker_box_dim(st, world::DIM_END, 20, 64, 20, 10);
    assert(sb_ow >= 0 && sb_ne >= 0 && sb_en >= 0 && sb_ow != sb_ne && sb_ow != sb_en && sb_ne != sb_en);
    assert(st.shulker_boxes[sb_ow].dim == world::DIM_OVERWORLD && st.shulker_boxes[sb_ne].dim == world::DIM_NETHER && st.shulker_boxes[sb_en].dim == world::DIM_END);
    assert(container::find_shulker_box_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == sb_ow);
    assert(container::find_shulker_box_dim(st, world::DIM_NETHER, 20, 64, 20) == sb_ne);
    assert(container::find_shulker_box_dim(st, world::DIM_END, 20, 64, 20) == sb_en);
    assert(container::find_shulker_box(st, 20, 64, 20) == sb_ow && container::ensure_shulker_box(st, 20, 64, 20, 3) == sb_ow);
    assert(container::remove_shulker_box_dim(st, world::DIM_NETHER, 20, 64, 20));
    assert(container::find_shulker_box_dim(st, world::DIM_NETHER, 20, 64, 20) < 0);
    assert(container::find_shulker_box_dim(st, world::DIM_OVERWORLD, 20, 64, 20) == sb_ow && container::find_shulker_box_dim(st, world::DIM_END, 20, 64, 20) == sb_en);
    // 3. Redstone comparator_store_{hopper,dispenser}_signal_dim isolation.
    let s_item = if item::id_by_name("stone") != item::ITEM_AIR { item::id_by_name("stone") } else { 1 as u16 };
    let h_ow = container::ensure_hopper_dim(st, world::DIM_OVERWORLD, 22, 64, 22);
    let h_ne = container::ensure_hopper_dim(st, world::DIM_NETHER, 22, 64, 22);
    let h_en = container::ensure_hopper_dim(st, world::DIM_END, 22, 64, 22);
    st.hoppers[h_ne].slots[0] = item::ItemStack { item_id: s_item, count: 64 };
    var hi: i32 = 0; while hi < 5 { st.hoppers[h_en].slots[hi] = item::ItemStack { item_id: s_item, count: 64 }; hi++; }
    assert(h_ow >= 0 && redstone::comparator_store_hopper_signal_dim(st, world::DIM_OVERWORLD, 22, 64, 22) == 0);
    assert(redstone::comparator_store_hopper_signal(st, 22, 64, 22) == 0);
    let hs_ne = redstone::comparator_store_hopper_signal_dim(st, world::DIM_NETHER, 22, 64, 22);
    let hs_en = redstone::comparator_store_hopper_signal_dim(st, world::DIM_END, 22, 64, 22);
    assert(hs_ne > 0 && hs_en == 15 && hs_ne < hs_en);
    let d_ow = container::ensure_dispenser_dim(st, world::DIM_OVERWORLD, 24, 64, 24, false);
    let d_ne = container::ensure_dispenser_dim(st, world::DIM_NETHER, 24, 64, 24, false);
    let d_en = container::ensure_dispenser_dim(st, world::DIM_END, 24, 64, 24, true);
    st.dispensers[d_ne].slots[0] = item::ItemStack { item_id: s_item, count: 64 };
    var di: i32 = 0; while di < 9 { st.dispensers[d_en].slots[di] = item::ItemStack { item_id: s_item, count: 64 }; di++; }
    assert(d_ow >= 0 && redstone::comparator_store_dispenser_signal_dim(st, world::DIM_OVERWORLD, 24, 64, 24) == 0);
    assert(redstone::comparator_store_dispenser_signal(st, 24, 64, 24) == 0);
    let ds_ne = redstone::comparator_store_dispenser_signal_dim(st, world::DIM_NETHER, 24, 64, 24);
    let ds_en = redstone::comparator_store_dispenser_signal_dim(st, world::DIM_END, 24, 64, 24);
    assert(ds_ne > 0 && ds_en == 15 && ds_ne < ds_en);
}

fn test_wave92_parity() {
    var st = container::Store {};
    let px: i32 = 30;
    let py: i32 = 64;
    let pz: i32 = 30;
    let si = item::id_by_name("minecraft:beef");
    assert(si != item::ITEM_AIR);
    let dims: i32[3] = [world::DIM_OVERWORLD, world::DIM_NETHER, world::DIM_END];
    var di: i32 = 0;
    while di < 3 {
        let d = dims[di];
        assert(container::ensure_chest_dim(st, d, px, py, pz) >= 0);
        assert(container::ensure_hopper_dim(st, d, px, py, pz) >= 0);
        assert(container::ensure_dispenser_dim(st, d, px, py, pz, d == world::DIM_NETHER) >= 0);
        assert(container::ensure_furnace_kind_dim(st, d, px, py, pz, container::FurnaceKind.Regular) >= 0);
        assert(container::ensure_campfire_dim(st, d, px, py, pz) >= 0);
        di++;
    }
    let jb_ow = container::ensure_jukebox_dim(st, world::DIM_OVERWORLD, px, py, pz);
    let jb_ne = container::ensure_jukebox_dim(st, world::DIM_NETHER, px, py, pz);
    let jb_en = container::ensure_jukebox_dim(st, world::DIM_END, px, py, pz);
    st.jukeboxes[jb_ow].disc_item_id = 11;
    st.jukeboxes[jb_ne].disc_item_id = 12;
    st.jukeboxes[jb_en].disc_item_id = 13;
    let lc_ow = container::ensure_lectern_dim(st, world::DIM_OVERWORLD, px, py, pz);
    let lc_ne = container::ensure_lectern_dim(st, world::DIM_NETHER, px, py, pz);
    let lc_en = container::ensure_lectern_dim(st, world::DIM_END, px, py, pz);
    st.lecterns[lc_ne].has_book = true; st.lecterns[lc_ne].page = 2; st.lecterns[lc_ne].total_pages = 5;
    st.lecterns[lc_en].has_book = true; st.lecterns[lc_en].page = 4; st.lecterns[lc_en].total_pages = 9;
    let bs_ow = container::ensure_bookshelf_dim(st, world::DIM_OVERWORLD, px, py, pz);
    let bs_ne = container::ensure_bookshelf_dim(st, world::DIM_NETHER, px, py, pz);
    let bs_en = container::ensure_bookshelf_dim(st, world::DIM_END, px, py, pz);
    st.bookshelves[bs_ne].last_interacted_slot = 3;
    st.bookshelves[bs_en].last_interacted_slot = 5;
    let pt_ow = container::ensure_decorated_pot_dim(st, world::DIM_OVERWORLD, px, py, pz);
    let pt_ne = container::ensure_decorated_pot_dim(st, world::DIM_NETHER, px, py, pz);
    let pt_en = container::ensure_decorated_pot_dim(st, world::DIM_END, px, py, pz);
    st.pots[pt_ne].item = item::ItemStack { item_id: si, count: 7 };
    st.pots[pt_en].item = item::ItemStack { item_id: si, count: 9 };
    assert(container::ensure_shulker_box_dim(st, world::DIM_OVERWORLD, px, py, pz, 1) >= 0);
    assert(container::ensure_shulker_box_dim(st, world::DIM_NETHER, px, py, pz, 14) >= 0);
    assert(container::ensure_shulker_box_dim(st, world::DIM_END, px, py, pz, 10) >= 0);
    assert(lc_ow >= 0 && bs_ow >= 0 && pt_ow >= 0);
    var buf7: u8[>..] = [];
    container::encode_lwc7(st, buf7);
    assert(buf7.len >= 4 && buf7[0..4] == "LWC7");
    var d7 = container::Store {};
    assert(container::decode_lwc(buf7, d7));
    assert(d7.chests.len == 3 && d7.hoppers.len == 3 && d7.dispensers.len == 3 && d7.furnaces.len == 3 && d7.campfires.len == 3);
    assert(d7.jukeboxes.len == 3 && d7.lecterns.len == 3 && d7.bookshelves.len == 3 && d7.pots.len == 3 && d7.shulker_boxes.len == 3);
    di = 0;
    while di < 3 {
        let d = dims[di];
        assert(container::find_chest_dim(d7, d, px, py, pz) >= 0);
        assert(container::find_hopper_dim(d7, d, px, py, pz) >= 0);
        assert(container::find_dispenser_dim(d7, d, px, py, pz) >= 0);
        assert(container::find_furnace_dim(d7, d, px, py, pz) >= 0);
        assert(container::find_campfire_dim(d7, d, px, py, pz) >= 0);
        assert(container::find_jukebox_dim(d7, d, px, py, pz) >= 0);
        assert(container::find_lectern_dim(d7, d, px, py, pz) >= 0);
        assert(container::find_bookshelf_dim(d7, d, px, py, pz) >= 0);
        assert(container::find_decorated_pot_dim(d7, d, px, py, pz) >= 0);
        assert(container::find_shulker_box_dim(d7, d, px, py, pz) >= 0);
        di++;
    }
    assert(d7.jukeboxes[container::find_jukebox_dim(d7, world::DIM_NETHER, px, py, pz)].disc_item_id == 12);
    assert(d7.jukeboxes[container::find_jukebox_dim(d7, world::DIM_END, px, py, pz)].disc_item_id == 13);
    assert(d7.lecterns[container::find_lectern_dim(d7, world::DIM_NETHER, px, py, pz)].page == 2);
    assert(d7.lecterns[container::find_lectern_dim(d7, world::DIM_END, px, py, pz)].page == 4);
    assert(d7.bookshelves[container::find_bookshelf_dim(d7, world::DIM_NETHER, px, py, pz)].last_interacted_slot == 3);
    assert(d7.pots[container::find_decorated_pot_dim(d7, world::DIM_END, px, py, pz)].item.count == 9);
    assert(d7.shulker_boxes[container::find_shulker_box_dim(d7, world::DIM_NETHER, px, py, pz)].color == 14);
    assert(d7.shulker_boxes[container::find_shulker_box_dim(d7, world::DIM_END, px, py, pz)].color == 10);
    // LWC6 backward compatibility: new 5 collections default .dim == 0; prior 5 retain .dim.
    var buf6: u8[>..] = [];
    container::encode_lwc6(st, buf6);
    assert(buf6.len >= 4 && buf6[0..4] == "LWC6");
    var d6 = container::Store {};
    assert(container::decode_lwc(buf6, d6));
    assert(d6.jukeboxes.len == 3 && d6.lecterns.len == 3 && d6.bookshelves.len == 3 && d6.pots.len == 3 && d6.shulker_boxes.len == 3);
    for x in d6.jukeboxes { assert(x.dim == world::DIM_OVERWORLD); }
    for x in d6.lecterns { assert(x.dim == world::DIM_OVERWORLD); }
    for x in d6.bookshelves { assert(x.dim == world::DIM_OVERWORLD); }
    for x in d6.pots { assert(x.dim == world::DIM_OVERWORLD); }
    for x in d6.shulker_boxes { assert(x.dim == world::DIM_OVERWORLD); }
    assert(container::find_chest_dim(d6, world::DIM_NETHER, px, py, pz) >= 0 && container::find_chest_dim(d6, world::DIM_END, px, py, pz) >= 0);
    assert(container::find_hopper_dim(d6, world::DIM_NETHER, px, py, pz) >= 0 && container::find_hopper_dim(d6, world::DIM_END, px, py, pz) >= 0);
    assert(container::find_dispenser_dim(d6, world::DIM_NETHER, px, py, pz) >= 0 && container::find_dispenser_dim(d6, world::DIM_END, px, py, pz) >= 0);
    assert(container::find_furnace_dim(d6, world::DIM_NETHER, px, py, pz) >= 0 && container::find_furnace_dim(d6, world::DIM_END, px, py, pz) >= 0);
    assert(container::find_campfire_dim(d6, world::DIM_NETHER, px, py, pz) >= 0 && container::find_campfire_dim(d6, world::DIM_END, px, py, pz) >= 0);
    // Truncated LWC7 rejection.
    var bad1 = container::Store {};
    assert(!container::decode_lwc(buf7[0..buf7.len - 1], bad1));
    var bad2 = container::Store {};
    assert(!container::decode_lwc(buf7[0..buf7.len - 2], bad2));
}

fn test_wave93_parity() {
    // 1. BedrockEffectRelay.dim default (Overworld) and explicit dim stamps.
    let fx_def = bedrock_proto::BedrockEffectRelay {};
    let fx_ow = bedrock_proto::BedrockEffectRelay {
        kind:      crossplay::RELAY_EFFECT_CRACK,
        entity_id: 1,
        x:         10,
        y:         64,
        z:         20,
        data:      4,
        dim:       world::DIM_OVERWORLD,
    };
    let fx_ne = bedrock_proto::BedrockEffectRelay {
        kind:      crossplay::RELAY_EFFECT_DESTROY,
        entity_id: 0,
        x:         11,
        y:         65,
        z:         21,
        data:      blocks::STONE,
        dim:       world::DIM_NETHER,
    };
    let fx_en = bedrock_proto::BedrockEffectRelay {
        kind:      crossplay::RELAY_EFFECT_BELL,
        entity_id: 0,
        x:         12,
        y:         66,
        z:         22,
        data:      2,
        dim:       world::DIM_END,
    };
    assert(fx_def.dim == world::DIM_OVERWORLD);
    assert(fx_ow.dim == world::DIM_OVERWORLD && fx_ne.dim == world::DIM_NETHER && fx_en.dim == world::DIM_END);

    // 2. spawn_primed_tnt_default_dim stamps per-dim metadata and removes TNT strictly in target dim.
    var w = world::World {};
    world::set_block_dim(w, world::DIM_OVERWORLD, 16, 64, 16, blocks::TNT);
    world::set_block_dim(w, world::DIM_NETHER, 16, 64, 16, blocks::TNT);
    world::set_block_dim(w, world::DIM_END, 16, 64, 16, blocks::TNT);
    var tstore = combat_sim::PrimedTntStore { next_id: 93001 };

    let tid_ne = combat_sim::spawn_primed_tnt_default_dim(tstore, w, world::DIM_NETHER, 16, 64, 16);
    assert(combat_sim::primed_tnt_dim(tid_ne) == world::DIM_NETHER);
    assert(world::get_block_dim(w, world::DIM_NETHER, 16, 64, 16) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 16, 64, 16) == blocks::TNT);
    assert(world::get_block_dim(w, world::DIM_END, 16, 64, 16) == blocks::TNT);

    let tid_en = combat_sim::spawn_primed_tnt_default_dim(tstore, w, world::DIM_END, 16, 64, 16);
    assert(combat_sim::primed_tnt_dim(tid_en) == world::DIM_END);
    assert(world::get_block_dim(w, world::DIM_END, 16, 64, 16) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 16, 64, 16) == blocks::TNT);

    let tid_ow = combat_sim::spawn_primed_tnt_default_dim(tstore, w, world::DIM_OVERWORLD, 16, 64, 16);
    assert(combat_sim::primed_tnt_dim(tid_ow) == world::DIM_OVERWORLD);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 16, 64, 16) == blocks::AIR);
    assert(tstore.items.len == 3);
    var ti: i32 = 0;
    while ti < 3 {
        assert(tstore.items[ti].fuse_ticks == combat_sim::TNT_DEFAULT_FUSE);
        ti++;
    }

    // 3. broadcast_game_packet_dim scopes Bedrock packets strictly to matching-dim peers.
    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39711, spawned: true, entity_id: 931, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39712, spawned: true, entity_id: 932, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39713, spawned: true, entity_id: 933, active: true, current_dim: world::DIM_END });

    var bpkt: u8[>..] = [];
    bedrock_packets::encode_play_sound(bpkt, "block.bell.hit", 1.5, 64.5, 2.5, 1.0, 1.0);
    bedrock_proto::broadcast_game_packet_dim(bsrv, world::DIM_NETHER, bpkt);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 0);
    bedrock_proto::broadcast_game_packet_dim(bsrv, world::DIM_END, bpkt);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 1);
    bedrock_proto::broadcast_game_packet_dim(bsrv, world::DIM_OVERWORLD, bpkt);
    assert(bsrv.peers[0].send_seq == 1 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 1);

    // 4. broadcast_named_sound_dim scopes both Java and Bedrock sounds strictly by dim.
    var jsrv = java_proto::Server {};
    var pmgr = player::Manager {};
    let lfd = net::tcp_listen("127.0.0.1", 27824);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27824);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 {
        ow_srv = net::tcp_accept(lfd);
        if ow_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27824);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 {
        ne_srv = net::tcp_accept(lfd);
        if ne_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(ne_srv >= 0);

    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    ow_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            0,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    ne_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            1,
        compression_threshold: -1,
    });

    crossplay::broadcast_named_sound_dim(jsrv, bsrv, pmgr, world::DIM_NETHER, "minecraft:block.big_dripleaf.tilt_down", "tilt_down.big_dripleaf", 4.5, 65.5, 4.5, 1.0, 1.0);
    assert(bsrv.peers[0].send_seq == 1 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 1);
    var ow_rx: u8[>..] = [];
    var ne_rx: u8[>..] = [];
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        if g <= 0 && ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(ne_rx.len > 0 && ow_rx.len == 0);

    ow_rx.clear();
    ne_rx.clear();
    crossplay::broadcast_named_sound_dim(jsrv, bsrv, pmgr, world::DIM_END, "minecraft:block.big_dripleaf.tilt_up", "tilt_up.big_dripleaf", 4.5, 65.5, 4.5, 1.0, 1.0);
    assert(bsrv.peers[0].send_seq == 1 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 2);
    sleep_ms(5);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len == 0 && ne_rx.len == 0);

    net::close(ow_cli);
    net::close(ow_srv);
    net::close(ne_cli);
    net::close(ne_srv);
    net::close(lfd);
    net::close(udp_fd);
}

fn test_wave94_parity() {
    let jfx_def = java_proto::JavaEffectRelay { kind: 1, entity_id: 10, x: 3, y: 64, z: 5, data: 4 };
    assert(jfx_def.dim == world::DIM_OVERWORLD);
    let jfx_ne = java_proto::JavaEffectRelay { kind: 2, entity_id: 11, x: 3, y: 64, z: 5, data: 9, dim: world::DIM_NETHER };
    assert(jfx_ne.dim == world::DIM_NETHER);

    var drain_ms = mob::Store {};
    mob::flush_pending_bee_anger(drain_ms);
    var ms = mob::Store {};
    let ow_bee_eid = mob::spawn_with_options(ms, mob::MOB_BEE, 12.5, 64.5, 10.5, 1, false);
    let ow_bee_idx = mob::find_by_entity_id(ms, ow_bee_eid);
    assert(ow_bee_idx >= 0);
    ms.mobs[ow_bee_idx].dim = world::DIM_OVERWORLD;
    let ne_bee_eid = mob::spawn_with_options(ms, mob::MOB_BEE, 11.5, 64.5, 10.5, 1, false);
    let ne_bee_idx = mob::find_by_entity_id(ms, ne_bee_eid);
    assert(ne_bee_idx >= 0);
    ms.mobs[ne_bee_idx].dim = world::DIM_NETHER;
    let en_bee_eid = mob::spawn_with_options(ms, mob::MOB_BEE, 10.5, 64.5, 11.5, 1, false);
    let en_bee_idx = mob::find_by_entity_id(ms, en_bee_eid);
    assert(en_bee_idx >= 0);
    ms.mobs[en_bee_idx].dim = world::DIM_END;

    mob::queue_bee_hive_anger_dim(world::DIM_NETHER, 10, 64, 10, 420, 2);
    mob::flush_pending_bee_anger(ms);
    assert(!ms.mobs[ow_bee_idx].provoked && ms.mobs[ow_bee_idx].anger_target_id != 420);
    assert(!ms.mobs[en_bee_idx].provoked && ms.mobs[en_bee_idx].anger_target_id != 420);
    assert(ms.mobs[ne_bee_idx].provoked && ms.mobs[ne_bee_idx].anger_target_id == 420);
    assert(ms.mobs.len == 5);
    var ei: i32 = 3;
    while ei < 5 {
        assert(ms.mobs[ei].species == mob::MOB_BEE && ms.mobs[ei].dim == world::DIM_NETHER);
        assert(ms.mobs[ei].provoked && ms.mobs[ei].anger_target_id == 420);
        ei++;
    }

    mob::queue_bee_hive_anger(10, 64, 10, 777, 1);
    mob::flush_pending_bee_anger(ms);
    assert(ms.mobs[ow_bee_idx].provoked && ms.mobs[ow_bee_idx].anger_target_id == 777);
    assert(!ms.mobs[en_bee_idx].provoked && ms.mobs[en_bee_idx].anger_target_id != 777);
    assert(ms.mobs.len == 6);
    assert(ms.mobs[5].dim == world::DIM_OVERWORLD && ms.mobs[5].anger_target_id == 777);

    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39731, spawned: true, entity_id: 951, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39732, spawned: true, entity_id: 952, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39733, spawned: true, entity_id: 953, active: true, current_dim: world::DIM_END });

    var jsrv = java_proto::Server {};
    var pmgr = player::Manager {};
    let lfd = net::tcp_listen("127.0.0.1", 27826);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27826);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27826);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);

    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 1, compression_threshold: -1 });

    crossplay::broadcast_anvil_impact_sound_dim(jsrv, bsrv, pmgr, world::DIM_NETHER, 10, 64, 10, false);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 0);
    var ow_rx: u8[>..] = [];
    var ne_rx: u8[>..] = [];
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        if g <= 0 && ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(ne_rx.len > 0 && ow_rx.len == 0);

    ow_rx.clear(); ne_rx.clear();
    crossplay::broadcast_anvil_impact_sound_dim(jsrv, bsrv, pmgr, world::DIM_OVERWORLD, 10, 64, 10, true);
    assert(bsrv.peers[0].send_seq == 1 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 0);
    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if g <= 0 && ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len > 0 && ne_rx.len == 0);

    ow_rx.clear(); ne_rx.clear();
    crossplay::broadcast_anvil_impact_sound_dim(jsrv, bsrv, pmgr, world::DIM_END, 10, 64, 10, false);
    assert(bsrv.peers[0].send_seq == 1 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 1);
    sleep_ms(5);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len == 0 && ne_rx.len == 0);

    net::close(ow_cli); net::close(ow_srv); net::close(ne_cli); net::close(ne_srv); net::close(lfd); net::close(udp_fd);
}

fn test_wave95_parity() {
    // 1. mob::alert_pack_anger isolates Overworld, Nether, and End packmates.
    var ms = mob::Store {};
    let src_wolf_eid = mob::spawn_with_options(ms, mob::MOB_WOLF, 10.5, 64.0, 10.5, 1, false);
    let ne_wolf_eid = mob::spawn_with_options(ms, mob::MOB_WOLF, 12.5, 64.0, 10.5, 1, false);
    let ow_wolf_eid = mob::spawn_with_options(ms, mob::MOB_WOLF, 11.5, 64.0, 10.5, 1, false);
    let en_wolf_eid = mob::spawn_with_options(ms, mob::MOB_WOLF, 10.5, 64.0, 11.5, 1, false);
    let src_w = mob::find_by_entity_id(ms, src_wolf_eid);
    let ne_w = mob::find_by_entity_id(ms, ne_wolf_eid);
    let ow_w = mob::find_by_entity_id(ms, ow_wolf_eid);
    let en_w = mob::find_by_entity_id(ms, en_wolf_eid);
    assert(src_w >= 0 && ne_w >= 0 && ow_w >= 0 && en_w >= 0);
    ms.mobs[src_w].dim = world::DIM_NETHER;
    ms.mobs[ne_w].dim = world::DIM_NETHER;
    ms.mobs[ow_w].dim = world::DIM_OVERWORLD;
    ms.mobs[en_w].dim = world::DIM_END;

    mob::alert_pack_anger(ms, src_w, 555);
    assert(ms.mobs[ne_w].provoked && ms.mobs[ne_w].anger_target_id == 555 && ms.mobs[ne_w].target_entity_id == 555);
    assert(!ms.mobs[ow_w].provoked && ms.mobs[ow_w].anger_target_id != 555);
    assert(!ms.mobs[en_w].provoked && ms.mobs[en_w].anger_target_id != 555);

    let src_zp_eid = mob::spawn_with_options(ms, mob::MOB_ZOMBIFIED_PIGLIN, 40.5, 64.0, 40.5, 1, false);
    let ow_zp_eid = mob::spawn_with_options(ms, mob::MOB_ZOMBIFIED_PIGLIN, 42.0, 64.0, 40.5, 1, false);
    let ne_zp_eid = mob::spawn_with_options(ms, mob::MOB_ZOMBIFIED_PIGLIN, 41.0, 64.0, 40.5, 1, false);
    let src_zp = mob::find_by_entity_id(ms, src_zp_eid);
    let ow_zp = mob::find_by_entity_id(ms, ow_zp_eid);
    let ne_zp = mob::find_by_entity_id(ms, ne_zp_eid);
    assert(src_zp >= 0 && ow_zp >= 0 && ne_zp >= 0);
    ms.mobs[src_zp].dim = world::DIM_OVERWORLD;
    ms.mobs[ow_zp].dim = world::DIM_OVERWORLD;
    ms.mobs[ne_zp].dim = world::DIM_NETHER;

    mob::alert_pack_anger(ms, src_zp, 666);
    assert(ms.mobs[ow_zp].provoked && ms.mobs[ow_zp].anger_target_id == 666);
    assert(!ms.mobs[ne_zp].provoked && ms.mobs[ne_zp].anger_target_id != 666);

    // 2. Dual-dim queue_bee_hive_anger_dim batch flushes strictly per dimension.
    var drain_ms = mob::Store {};
    mob::flush_pending_bee_anger(drain_ms);
    var bms = mob::Store {};
    let ow_bee_eid = mob::spawn_with_options(bms, mob::MOB_BEE, 20.5, 64.5, 20.5, 1, false);
    let ne_bee_eid = mob::spawn_with_options(bms, mob::MOB_BEE, 21.0, 64.5, 20.5, 1, false);
    let en_bee_eid = mob::spawn_with_options(bms, mob::MOB_BEE, 20.5, 64.5, 21.0, 1, false);
    let ow_b = mob::find_by_entity_id(bms, ow_bee_eid);
    let ne_b = mob::find_by_entity_id(bms, ne_bee_eid);
    let en_b = mob::find_by_entity_id(bms, en_bee_eid);
    assert(ow_b >= 0 && ne_b >= 0 && en_b >= 0);
    bms.mobs[ow_b].dim = world::DIM_OVERWORLD;
    bms.mobs[ne_b].dim = world::DIM_NETHER;
    bms.mobs[en_b].dim = world::DIM_END;

    mob::queue_bee_hive_anger_dim(world::DIM_OVERWORLD, 20, 64, 20, 811, 1);
    mob::queue_bee_hive_anger_dim(world::DIM_END, 20, 64, 20, 822, 1);
    mob::flush_pending_bee_anger(bms);
    assert(bms.mobs[ow_b].provoked && bms.mobs[ow_b].anger_target_id == 811);
    assert(!bms.mobs[ne_b].provoked && bms.mobs[ne_b].anger_target_id != 811 && bms.mobs[ne_b].anger_target_id != 822);
    assert(bms.mobs[en_b].provoked && bms.mobs[en_b].anger_target_id == 822);
    assert(bms.mobs.len == 5);
    assert(bms.mobs[3].species == mob::MOB_BEE && bms.mobs[3].dim == world::DIM_OVERWORLD && bms.mobs[3].anger_target_id == 811);
    assert(bms.mobs[4].species == mob::MOB_BEE && bms.mobs[4].dim == world::DIM_END && bms.mobs[4].anger_target_id == 822);

    // 3. Respawn old_dim/new_dim split via broadcast_play_except_dim.
    let lfd = net::tcp_listen("127.0.0.1", 27828);
    assert(lfd >= 0);
    let mv_cli = net::tcp_connect("127.0.0.1", 27828);
    assert(mv_cli >= 0);
    var mv_srv: i64 = -1;
    var tries:  i32 = 0;
    while mv_srv < 0 && tries < 500 { mv_srv = net::tcp_accept(lfd); if mv_srv < 0 { sleep_ms(1); } tries++; }
    assert(mv_srv >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27828);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    tries = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27828);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: mv_srv, state: java_proto::ConnState.Play, player_idx: 0, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 1, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 2, compression_threshold: -1 });

    let old_dim = pmgr.players[0].dim;
    let new_dim = world::DIM_OVERWORLD;
    pmgr.players[0].dim = new_dim;
    var pkt: u8[>..] = [];
    java_packets::encode_level_event(pkt, java_packets::LEVEL_EVENT_SOUND_ANVIL_LAND, 2, 64, 2, 0, false);

    // Despawn to old_dim (Nether) reaches only ne_srv.
    java_proto::broadcast_play_except_dim(jsrv, pmgr, old_dim, mv_srv, pkt);
    java_proto::flush_tx(jsrv.conns[2]);
    var mv_rx: u8[>..] = [];
    var ow_rx: u8[>..] = [];
    var ne_rx: u8[>..] = [];
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(mv_cli, mv_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        if g <= 0 && ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(mv_cli, mv_rx, 2048);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(ne_rx.len > 0 && mv_rx.len == 0 && ow_rx.len == 0);

    // Respawn to new_dim (Overworld) reaches only ow_srv (mover excluded).
    ne_rx.clear();
    java_proto::broadcast_play_except_dim(jsrv, pmgr, new_dim, mv_srv, pkt);
    java_proto::flush_tx(jsrv.conns[1]);
    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(mv_cli, mv_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if g <= 0 && ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(mv_cli, mv_rx, 2048);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len > 0 && mv_rx.len == 0 && ne_rx.len == 0);

    net::close(mv_cli); net::close(mv_srv); net::close(ow_cli); net::close(ow_srv); net::close(ne_cli); net::close(ne_srv); net::close(lfd);
}

fn test_wave96_parity() {
    // 1. Regression: initiate_bedrock_dimension_change keeps pmgr.players[pidx].dim synced with peer.current_dim.
    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    var w = world::World { is_superflat: true };
    var bpmgr = player::Manager {};
    bpmgr.players.push(player::Player { username: "W96Bedrock", dim: world::DIM_OVERWORLD, x: 16.5, y: 64.0, z: 16.5, online: true });
    let peer_idx = bedrock_proto::ensure_peer(bsrv, "127.0.0.1", 39830);
    assert(peer_idx >= 0);
    bsrv.peers[peer_idx].connected = true;
    bsrv.peers[peer_idx].spawned = true;
    bsrv.peers[peer_idx].active = true;
    bsrv.peers[peer_idx].player_idx = 0;
    bsrv.peers[peer_idx].current_dim = world::DIM_OVERWORLD;

    assert(bedrock_proto::initiate_bedrock_dimension_change(bsrv, peer_idx, w, bpmgr, world::DIM_NETHER, 2.5, 70.0, 2.5, false));
    assert(bsrv.peers[peer_idx].current_dim == world::DIM_NETHER);
    assert(bpmgr.players[0].dim == world::DIM_NETHER);

    bsrv.peers[peer_idx].dim_change.in_progress = false;
    assert(bedrock_proto::initiate_bedrock_dimension_change(bsrv, peer_idx, w, bpmgr, world::DIM_END, 100.5, 49.0, 0.5, false));
    assert(bsrv.peers[peer_idx].current_dim == world::DIM_END);
    assert(bpmgr.players[0].dim == world::DIM_END);

    bsrv.peers[peer_idx].dim_change.in_progress = false;
    assert(!bedrock_proto::initiate_bedrock_dimension_change(bsrv, peer_idx, w, bpmgr, 77, 0.0, 64.0, 0.0, false));
    assert(bsrv.peers[peer_idx].current_dim == world::DIM_END && bpmgr.players[0].dim == world::DIM_END);

    // 2. send_observers_only_dim excludes owner and isolates Overworld vs Nether Java observers.
    let lfd = net::tcp_listen("127.0.0.1", 27830);
    assert(lfd >= 0);
    let own_cli = net::tcp_connect("127.0.0.1", 27830);
    assert(own_cli >= 0);
    var own_srv: i64 = -1;
    var tries:   i32 = 0;
    while own_srv < 0 && tries < 500 { own_srv = net::tcp_accept(lfd); if own_srv < 0 { sleep_ms(1); } tries++; }
    assert(own_srv >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27830);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    tries = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27830);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);

    var jpmgr = player::Manager {};
    jpmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    jpmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    jpmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: own_srv, state: java_proto::ConnState.Play, player_idx: 0, entity_id: 9601, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 1, entity_id: 9602, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 2, entity_id: 9603, compression_threshold: -1 });

    var pkt: u8[>..] = [];
    java_packets::encode_level_event(pkt, java_packets::LEVEL_EVENT_SOUND_ANVIL_LAND, 4, 64, 4, 0, false);

    java_proto::send_observers_only_dim(jsrv, jpmgr, world::DIM_OVERWORLD, 9601, pkt);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    var own_rx: u8[>..] = [];
    var ow_rx:  u8[>..] = [];
    var ne_rx:  u8[>..] = [];
    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(own_cli, own_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if g <= 0 && ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(own_cli, own_rx, 2048);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len > 0 && own_rx.len == 0 && ne_rx.len == 0);

    // Unknown owner entity falls back to broadcast_play_dim for Nether only.
    ow_rx.clear();
    java_proto::send_observers_only_dim(jsrv, jpmgr, world::DIM_NETHER, 9999, pkt);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(own_cli, own_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        if g <= 0 && ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(own_cli, own_rx, 2048);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(ne_rx.len > 0 && own_rx.len == 0 && ow_rx.len == 0);

    net::close(own_cli); net::close(own_srv); net::close(ow_cli); net::close(ow_srv); net::close(ne_cli); net::close(ne_srv); net::close(lfd); net::close(udp_fd);
}

fn test_wave97_parity() {
    let lfd = net::tcp_listen("127.0.0.1", 27832);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27832);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27832);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);
    let far_cli = net::tcp_connect("127.0.0.1", 27832);
    assert(far_cli >= 0);
    var far_srv: i64 = -1;
    tries = 0;
    while far_srv < 0 && tries < 500 { far_srv = net::tcp_accept(lfd); if far_srv < 0 { sleep_ms(1); } tries++; }
    assert(far_srv >= 0);

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, x: 8.0, y: 64.0, z: 8.0, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, x: 8.0, y: 64.0, z: 8.0, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, x: 100.0, y: 64.0, z: 100.0, online: true });
    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, entity_id: 9701, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 1, entity_id: 9702, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: far_srv, state: java_proto::ConnState.Play, player_idx: 2, entity_id: 9703, compression_threshold: -1 });

    // 1. broadcast_play_nearby_dim isolates same-coord players in different dimensions & enforces radius.
    var pkt: u8[>..] = [];
    java_packets::encode_level_event(pkt, java_packets::LEVEL_EVENT_SOUND_ANVIL_LAND, 8, 64, 8, 0, false);
    java_proto::broadcast_play_nearby_dim(jsrv, pmgr, world::DIM_OVERWORLD, -1, 8.0, 64.0, 8.0, 256.0, pkt);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    var ow_rx:  u8[>..] = [];
    var ne_rx:  u8[>..] = [];
    var far_rx: u8[>..] = [];
    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(far_cli, far_rx, 2048);
        if ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    let _ = net::tcp_recv(far_cli, far_rx, 2048);
    assert(ow_rx.len > 0 && ne_rx.len == 0 && far_rx.len == 0);

    ow_rx.clear();
    java_proto::broadcast_play_nearby_dim(jsrv, pmgr, world::DIM_NETHER, -1, 8.0, 64.0, 8.0, 256.0, pkt);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(far_cli, far_rx, 2048);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(far_cli, far_rx, 2048);
    assert(ne_rx.len > 0 && ow_rx.len == 0 && far_rx.len == 0);

    // 2. broadcast_chunk_update_for_dim only delivers chunks to viewers in the target dimension.
    var w = world::World { is_superflat: true };
    let _ = world::ensure_chunk_dim(w, world::DIM_OVERWORLD, 0, 0);
    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 0, 0);
    let key00 = java_proto::pack_chunk_key(0, 0);
    jsrv.conns[0].loaded_chunks.push(key00);
    jsrv.conns[1].loaded_chunks.push(key00);

    ow_rx.clear();
    ne_rx.clear();
    far_rx.clear();
    java_proto::broadcast_chunk_update_for_dim(jsrv, pmgr, w, world::DIM_NETHER, 0, 0);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 8192);
        let _ = net::tcp_recv(ne_cli, ne_rx, 8192);
        let _ = net::tcp_recv(far_cli, far_rx, 8192);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 8192);
    let _ = net::tcp_recv(far_cli, far_rx, 8192);
    assert(ne_rx.len > 0 && ow_rx.len == 0 && far_rx.len == 0);

    // Drain remaining chunk bytes on ne_cli before bossbar check.
    while net::tcp_recv(ne_cli, ne_rx, 16384) > 0 {}
    ow_rx.clear();
    ne_rx.clear();
    far_rx.clear();

    // 3. send_boss_event_dim and broadcast_bossbar_add_dim cross-dimension isolation.
    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39831, spawned: true, entity_id: 9711, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39832, spawned: true, entity_id: 9712, active: true, current_dim: world::DIM_NETHER });

    bedrock_proto::send_boss_event_dim(bsrv, world::DIM_NETHER, 97001, bedrock_packets::BOSS_EVENT_ADD, "Wither", "Wither", 1.0, 0, 0);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1);

    let boss_uuid: u8[16] = [151, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1];
    crossplay::broadcast_bossbar_add_dim(jsrv, bsrv, pmgr, world::DIM_OVERWORLD, boss_uuid, 97002, "Ender Dragon", 1.0, 0, 0, 0);
    assert(bsrv.peers[0].send_seq == 1 && bsrv.peers[1].send_seq == 1);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while (ow_rx.len == 0 || far_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(far_cli, far_rx, 2048);
        if ow_rx.len == 0 || far_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len > 0 && far_rx.len > 0 && ne_rx.len == 0);

    net::close(ow_cli); net::close(ow_srv); net::close(ne_cli); net::close(ne_srv); net::close(far_cli); net::close(far_srv); net::close(lfd); net::close(udp_fd);
}

fn test_wave98_parity() {
    // 1. sender_dim, /playsound & /particle .dim stamping and cross-dim filtering.
    var w = world::World { is_superflat: true };
    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { username: "Alice", entity_id: 9851, dim: world::DIM_OVERWORLD, x: 0.0, y: 64.0, z: 0.0, online: true });
    pmgr.players.push(player::Player { username: "Bob", entity_id: 9852, dim: world::DIM_NETHER, x: 0.0, y: 64.0, z: 0.0, online: true });
    pmgr.players.push(player::Player { username: "Cara", entity_id: 9853, dim: world::DIM_END, x: 0.0, y: 64.0, z: 0.0, online: true });
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Alice", permission::OP_LEVEL_GAMEMASTER);
    permission::set_op_level(perms, "Bob", permission::OP_LEVEL_GAMEMASTER);

    command::g_exec_override.active = false;
    command::g_pl9_store.sound_events.clear();
    command::g_pl9_store.particle_events.clear();

    assert(command::sender_dim(pmgr, "Alice") == world::DIM_OVERWORLD);
    assert(command::sender_dim(pmgr, "Bob") == world::DIM_NETHER);
    assert(command::sender_dim(pmgr, "Unknown") == world::DIM_OVERWORLD);
    command::g_exec_override.active = true;
    command::g_exec_override.dim = world::DIM_END;
    assert(command::sender_dim(pmgr, "Alice") == world::DIM_END);
    command::g_exec_override.active = false;

    let r_snd = command::dispatch("Bob", false, "/playsound minecraft:entity.experience_orb.pickup master @a 0 64 0", w, pmgr, perms);
    assert(r_snd.ok && r_snd.arg_i32 == 1);
    assert(command::g_pl9_store.sound_events.len == 1);
    assert(command::g_pl9_store.sound_events[0].dim == world::DIM_NETHER);

    let r_snd_x = command::dispatch("Bob", false, "/playsound minecraft:entity.experience_orb.pickup master Alice 0 64 0", w, pmgr, perms);
    assert(!r_snd_x.ok);

    let r_pt = command::dispatch("Bob", false, "/particle minecraft:flame 0 64 0 0 0 0 0 1", w, pmgr, perms);
    assert(r_pt.ok && command::g_pl9_store.particle_events.len == 1);
    let pev = command::g_pl9_store.particle_events[0];
    assert(pev.dim == world::DIM_NETHER);
    assert((pev.viewer_mask & 1) == 0);
    assert((pev.viewer_mask & 2) != 0);
    assert((pev.viewer_mask & 4) == 0);
    command::g_pl9_store.sound_events.clear();
    command::g_pl9_store.particle_events.clear();

    // 2. boss:: & raid:: trailing .dim defaults and cross-dim guards.
    let def_dragon = boss::EnderDragon {};
    let def_crystal = boss::EndCrystal {};
    let def_shulker = boss::Shulker {};
    let def_wither = boss::Wither {};
    let def_raid = raid::Raid {};
    assert(def_dragon.dim == 1 && def_crystal.dim == 1 && def_shulker.dim == 1);
    assert(def_wither.dim == 0 && def_raid.dim == 0);

    var r_rng = rng { 98042 };
    var wi = boss::spawn_wither_dim(0.0, 64.0, 0.0, world::DIM_NETHER);
    assert(wi.dim == world::DIM_NETHER);
    wi.invuln_ticks = 0;
    wi.skull_cooldown = 0;
    let _, fired_x, _ = boss::tick_wither_dim(wi, 5.0, 64.0, 0.0, true, false, r_rng, world::DIM_OVERWORLD);
    assert(!fired_x);
    wi.skull_cooldown = 0;
    let sk, fired_ok, _ = boss::tick_wither_dim(wi, 5.0, 64.0, 0.0, true, false, r_rng, world::DIM_NETHER);
    assert(fired_ok && sk.dim == world::DIM_NETHER);

    var dr = boss::spawn_ender_dragon_dim(false, world::DIM_END);
    assert(dr.dim == world::DIM_END && dr.crystals.len > 0 && dr.crystals[0].dim == world::DIM_END);
    dr.crystals[0].dim = world::DIM_OVERWORLD;
    let dmg_x = boss::destroy_crystal(dr, 0);
    assert(dmg_x == 0.0 && dr.crystals[0].alive);
    dr.crystals[0].dim = world::DIM_END;
    let _ = boss::destroy_crystal(dr, 0);
    assert(!dr.crystals[0].alive);
    let _ = boss::tick_dragon_dim(dr, 0.0, 64.0, 0.0, true, r_rng, world::DIM_OVERWORLD);

    var eg = boss::ElderGuardian { x: 0.0, y: 64.0, z: 0.0, curse_timer: boss::ELDER_GUARDIAN_CURSE_INTERVAL - 1, alive: true, dim: world::DIM_OVERWORLD };
    assert(!boss::tick_elder_guardian_curse_dim(eg, 1.0, 64.0, 0.0, true, world::DIM_NETHER));
    eg.curse_timer = boss::ELDER_GUARDIAN_CURSE_INTERVAL - 1;
    assert(boss::tick_elder_guardian_curse_dim(eg, 1.0, 64.0, 0.0, true, world::DIM_OVERWORLD));

    var rm = raid::RaidManager {};
    let rid_x = raid::try_trigger_raid_omen_dim(rm, 1, 0.0, 64.0, 0.0, 1, 0.0, 64.0, 0.0, 3, raid::DIFFICULTY_NORMAL, world::DIM_NETHER, world::DIM_OVERWORLD);
    assert(rid_x < 0);
    let rid_ok = raid::try_trigger_raid_omen_dim(rm, 1, 0.0, 64.0, 0.0, 1, 0.0, 64.0, 0.0, 3, raid::DIFFICULTY_NORMAL, world::DIM_NETHER, world::DIM_NETHER);
    assert(rid_ok >= 0 && rm.raids[0].dim == world::DIM_NETHER);
    let bb = raid::raid_boss_bar(rm.raids[0]);
    assert(bb.dim == world::DIM_NETHER);

    var psp = raid::PatrolSpawner {};
    let pat, _ = raid::try_spawn_patrol_dim(psp, 140000, raid::DIFFICULTY_NORMAL, 1.5, false, true, 0.0, 64.0, 0.0, r_rng, world::DIM_NETHER);
    assert(pat.dim == world::DIM_NETHER);

    // 3. End-only dragon bossbar TCP verification (port 27834).
    let lfd = net::tcp_listen("127.0.0.1", 27834);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27834);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let en_cli = net::tcp_connect("127.0.0.1", 27834);
    assert(en_cli >= 0);
    var en_srv: i64 = -1;
    tries = 0;
    while en_srv < 0 && tries < 500 { en_srv = net::tcp_accept(lfd); if en_srv < 0 { sleep_ms(1); } tries++; }
    assert(en_srv >= 0);

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, entity_id: 9851, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: en_srv, state: java_proto::ConnState.Play, player_idx: 2, entity_id: 9853, compression_threshold: -1 });
    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39861, spawned: true, entity_id: 9861, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39862, spawned: true, entity_id: 9862, active: true, current_dim: world::DIM_END });

    let dragon_uuid: u8[16] = [152, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1];
    crossplay::broadcast_bossbar_add_dim(jsrv, bsrv, pmgr, world::DIM_END, dragon_uuid, 98001, "Ender Dragon", 1.0, 0, 0, 0);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    var ow_rx: u8[>..] = [];
    var en_rx: u8[>..] = [];
    tries = 0;
    while en_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if en_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(en_rx.len > 0 && ow_rx.len == 0);

    net::close(ow_cli); net::close(ow_srv); net::close(en_cli); net::close(en_srv); net::close(lfd); net::close(udp_fd);
}

fn test_wave99_parity() {
    // 1. mob::spawn_by_name_dim stamps .dim, slime/magma split inherits parent .dim,
    //    and cross-dim targeting / collision-grid stay isolated.
    var w = world::World {};
    w.difficulty = 2;
    var mobs = mob::Store {};
    let zid = mob::spawn_by_name_dim(mobs, "zombie", 0.0, 64.0, 0.0, world::DIM_NETHER);
    assert(zid >= 0 && mobs.mobs.len == 1 && mobs.mobs[0].dim == world::DIM_NETHER);

    let sl_id = mob::spawn_with_options_dim(mobs, mob::MOB_SLIME, 5.0, 64.0, 0.0, 2, false, world::DIM_NETHER);
    assert(sl_id >= 0);
    let sl_idx = mobs.mobs.len - 1;
    let before_sl = mobs.mobs.len;
    let _ = mob::damage_mob(mobs, sl_idx, 100.0);
    assert(mobs.mobs.len == before_sl + 2);
    assert(mobs.mobs[before_sl].dim == world::DIM_NETHER && mobs.mobs[before_sl].size == 1);
    assert(mobs.mobs[before_sl + 1].dim == world::DIM_NETHER && mobs.mobs[before_sl + 1].size == 1);

    let mc_id = mob::spawn_with_options_dim(mobs, mob::MOB_MAGMA_CUBE, 8.0, 64.0, 0.0, 2, false, world::DIM_NETHER);
    assert(mc_id >= 0);
    let mc_idx = mobs.mobs.len - 1;
    let before_mc = mobs.mobs.len;
    let _ = mob::damage_mob(mobs, mc_idx, 100.0);
    assert(mobs.mobs.len == before_mc + 2);
    assert(mobs.mobs[before_mc].dim == world::DIM_NETHER && mobs.mobs[before_mc].size == 1);
    assert(mobs.mobs[before_mc + 1].dim == world::DIM_NETHER && mobs.mobs[before_mc + 1].size == 1);

    let end_sl = mob::spawn_by_name_dim(mobs, "slime", 12.0, 64.0, 0.0, world::DIM_END);
    assert(end_sl >= 0 && mobs.mobs[mobs.mobs.len - 1].dim == world::DIM_END);

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { entity_id: 9951, dim: world::DIM_OVERWORLD, x: 2.0, y: 64.0, z: 0.0, gamemode: 0, health: 20.0, alive: true, online: true });
    let zdef = mob::def_by_id(mobs.mobs[0].species);
    let tgt_cross = mob::run_target_selector(mobs.mobs[0], zdef, w, pmgr, false);
    assert(tgt_cross < 0);

    pmgr.players.push(player::Player { entity_id: 9952, dim: world::DIM_NETHER, x: 3.0, y: 64.0, z: 0.0, gamemode: 0, health: 20.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 9953, dim: world::DIM_END, x: 2.0, y: 64.0, z: 0.0, gamemode: 0, health: 20.0, alive: true, online: true });
    let tgt_same = mob::run_target_selector(mobs.mobs[0], zdef, w, pmgr, false);
    assert(tgt_same == 1);

    // Cross-dim mob collision-grid isolation: 1 cow per dim skips push_bodies (len == 0);
    // adding a 2nd cow in END yields push_bodies.len == 2 (isolated from Overworld & Nether).
    var cmobs = mob::Store {};
    let _ = mob::spawn_by_name_dim(cmobs, "cow", 0.0, 64.0, 0.0, world::DIM_OVERWORLD);
    let _ = mob::spawn_by_name_dim(cmobs, "cow", 0.0, 64.0, 0.0, world::DIM_NETHER);
    let _ = mob::spawn_by_name_dim(cmobs, "cow", 0.0, 64.0, 0.0, world::DIM_END);
    var m_rng = rng { 99011 };
    mob::tick_all(cmobs, w, pmgr, m_rng);
    assert(cmobs.push_bodies.len == 0);
    let _ = mob::spawn_by_name_dim(cmobs, "cow", 0.2, 64.0, 0.0, world::DIM_END);
    mob::tick_all(cmobs, w, pmgr, m_rng);
    assert(cmobs.push_bodies.len == 2);

    // 2. tick_boss_raid: start_wither_dim / start_ender_dragon_dim / start_village_raid_dim
    //    + sync_boss_and_raid_bars isolate bossbars per dimension and remove from last_*_dim.
    let lfd = net::tcp_listen("127.0.0.1", 27836);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27836);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27836);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);
    let en_cli = net::tcp_connect("127.0.0.1", 27836);
    assert(en_cli >= 0);
    var en_srv: i64 = -1;
    tries = 0;
    while en_srv < 0 && tries < 500 { en_srv = net::tcp_accept(lfd); if en_srv < 0 { sleep_ms(1); } tries++; }
    assert(en_srv >= 0);

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, entity_id: 9951, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 1, entity_id: 9952, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: en_srv, state: java_proto::ConnState.Play, player_idx: 2, entity_id: 9953, compression_threshold: -1 });
    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39961, spawned: true, entity_id: 9961, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39962, spawned: true, entity_id: 9962, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39963, spawned: true, entity_id: 9963, active: true, current_dim: world::DIM_END });

    var br = server::BossRaidState {};
    var ow_rx: u8[>..] = [];
    var ne_rx: u8[>..] = [];
    var en_rx: u8[>..] = [];

    // Wither in Nether -> only Nether receives add.
    server::start_wither_dim(br, 0.0, 64.0, 0.0, world::DIM_NETHER);
    server::sync_boss_and_raid_bars(br, jsrv, bsrv, pmgr);
    assert(br.wither_bar_added && br.last_wither_dim == world::DIM_NETHER);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 0);
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(en_cli, en_rx, 2048);
    assert(ne_rx.len > 0 && ow_rx.len == 0 && en_rx.len == 0);
    for _d in 2 {
        for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
        while net::tcp_recv(ow_cli, ow_rx, 2048) > 0 {}
        while net::tcp_recv(ne_cli, ne_rx, 2048) > 0 {}
        while net::tcp_recv(en_cli, en_rx, 2048) > 0 {}
        sleep_ms(5);
    }

    // Wither moves Nether -> Overworld: remove sent to last_wither_dim (Nether), add sent to Overworld.
    ow_rx.clear(); ne_rx.clear(); en_rx.clear();
    br.wither.dim = world::DIM_OVERWORLD;
    server::sync_boss_and_raid_bars(br, jsrv, bsrv, pmgr);
    assert(br.wither_bar_added && br.last_wither_dim == world::DIM_OVERWORLD);
    assert(bsrv.peers[0].send_seq == 1 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 0);
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while (ow_rx.len == 0 || ne_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if ow_rx.len == 0 || ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(en_cli, en_rx, 2048);
    assert(ow_rx.len > 0 && ne_rx.len > 0 && en_rx.len == 0);
    for _d in 2 {
        for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
        while net::tcp_recv(ow_cli, ow_rx, 2048) > 0 {}
        while net::tcp_recv(ne_cli, ne_rx, 2048) > 0 {}
        while net::tcp_recv(en_cli, en_rx, 2048) > 0 {}
        sleep_ms(5);
    }

    // Wither dies -> remove sent only to last_wither_dim (Overworld).
    ow_rx.clear(); ne_rx.clear(); en_rx.clear();
    br.wither.alive = false;
    server::sync_boss_and_raid_bars(br, jsrv, bsrv, pmgr);
    assert(!br.wither_bar_added);
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 0);
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    let _ = net::tcp_recv(en_cli, en_rx, 2048);
    assert(ow_rx.len > 0 && ne_rx.len == 0 && en_rx.len == 0);
    for _d in 2 {
        for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
        while net::tcp_recv(ow_cli, ow_rx, 2048) > 0 {}
        while net::tcp_recv(ne_cli, ne_rx, 2048) > 0 {}
        while net::tcp_recv(en_cli, en_rx, 2048) > 0 {}
        sleep_ms(5);
    }

    // Ender Dragon in End -> only End receives add and remove.
    ow_rx.clear(); ne_rx.clear(); en_rx.clear();
    server::start_ender_dragon_dim(br, false, world::DIM_END);
    server::sync_boss_and_raid_bars(br, jsrv, bsrv, pmgr);
    assert(br.dragon_bar_added && br.last_dragon_dim == world::DIM_END);
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 1);
    br.dragon.alive = false;
    server::sync_boss_and_raid_bars(br, jsrv, bsrv, pmgr);
    assert(!br.dragon_bar_added);
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 2);
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while en_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if en_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(en_rx.len > 0 && ow_rx.len == 0 && ne_rx.len == 0);
    // Drain all trailing loopback segments (e.g. second boss-bar remove packet on macOS)
    // before asserting ow_rx/en_rx are empty in the subsequent Nether raid test.
    for _d in 3 {
        for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
        while net::tcp_recv(ow_cli, ow_rx, 2048) > 0 {}
        while net::tcp_recv(ne_cli, ne_rx, 2048) > 0 {}
        while net::tcp_recv(en_cli, en_rx, 2048) > 0 {}
        sleep_ms(5);
    }
    while net::tcp_recv(ow_cli, ow_rx, 2048) > 0 {}
    while net::tcp_recv(ne_cli, ne_rx, 2048) > 0 {}
    while net::tcp_recv(en_cli, en_rx, 2048) > 0 {}

    // Village Raid in Nether -> only Nether receives add and remove via last_raid_dim.
    ow_rx.clear(); ne_rx.clear(); en_rx.clear();
    let ridx = server::start_village_raid_dim(br, 9952, 0.0, 64.0, 0.0, 1, 2, 2, world::DIM_NETHER);
    assert(ridx >= 0);
    server::sync_boss_and_raid_bars(br, jsrv, bsrv, pmgr);
    assert(br.raid_bar_added && br.last_raid_dim == world::DIM_NETHER);
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 3 && bsrv.peers[2].send_seq == 2);
    br.raid_mgr.raids[ridx].active = false;
    server::sync_boss_and_raid_bars(br, jsrv, bsrv, pmgr);
    assert(!br.raid_bar_added);
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 4 && bsrv.peers[2].send_seq == 2);
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while ne_rx.len == 0 && tries < 2000 {
        for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(en_cli, en_rx, 2048);
    assert(ne_rx.len > 0);
    assert(ow_rx.len == 0);
    assert(en_rx.len == 0);

    net::close(ow_cli); net::close(ow_srv);
    net::close(ne_cli); net::close(ne_srv);
    net::close(en_cli); net::close(en_srv);
    net::close(lfd); net::close(udp_fd);

    // 3. boss::enqueue_boss_summon_dim preserves DIM_NETHER / DIM_END without leakage.
    var stale: boss::PendingBossSummon[>..] = [];
    boss::drain_pending_boss_summons(stale);
    assert(boss::enqueue_boss_summon_dim(boss::BOSS_SUMMON_WITHER, 10.0, 70.0, -5.0, world::DIM_NETHER));
    assert(boss::enqueue_boss_summon_dim(boss::BOSS_SUMMON_ENDER_DRAGON, 0.0, 80.0, 0.0, world::DIM_END));
    assert(boss::has_pending_boss_summons());
    var drained: boss::PendingBossSummon[>..] = [];
    boss::drain_pending_boss_summons(drained);
    assert(drained.len == 2);
    assert(drained[0].kind == boss::BOSS_SUMMON_WITHER && drained[0].dim == world::DIM_NETHER);
    assert(drained[1].kind == boss::BOSS_SUMMON_ENDER_DRAGON && drained[1].dim == world::DIM_END);
    assert(!boss::has_pending_boss_summons());
}

fn test_wave100_parity() {
    // 1. CommandResult.dim end-to-end across /execute in minecraft:the_nether & Nether sender.
    var w = world::World {};
    w.seed = 100;
    var bx: i32 = -8;
    while bx <= 8 {
        var bz: i32 = -8;
        while bz <= 8 {
            world::set_block_dim(w, world::DIM_NETHER, bx, 63, bz, blocks::STONE);
            world::set_block_dim(w, world::DIM_OVERWORLD, bx, 63, bz, blocks::STONE);
            bz++;
        }
        bx++;
    }
    w.block_changes.clear();

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { entity_id: 10101, username: "ExecOp", dim: world::DIM_OVERWORLD, x: 0.0, y: 64.0, z: 0.0, health: 20.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 10102, username: "NeSender", dim: world::DIM_NETHER, x: 0.0, y: 64.0, z: 0.0, health: 20.0, alive: true, online: true });
    var perms = permission::Engine {};

    let r_sum = command::dispatch("ExecOp", true, "/execute in minecraft:the_nether run summon zombie 4 64 4", w, pmgr, perms);
    assert(r_sum.ok && r_sum.action == command::CommandActionKind.SummonMob && r_sum.dim == world::DIM_NETHER);

    let r_set = command::dispatch("ExecOp", true, "/execute in minecraft:the_nether run setblock 5 64 5 stone", w, pmgr, perms);
    assert(r_set.ok && r_set.action == command::CommandActionKind.SetBlock && r_set.dim == world::DIM_NETHER);
    assert(world::get_block_dim(w, world::DIM_NETHER, 5, 64, 5) == blocks::STONE);
    w.block_changes.clear();

    let r_fill = command::dispatch("ExecOp", true, "/execute in minecraft:the_nether run fill 1 64 1 2 64 2 stone", w, pmgr, perms);
    assert(r_fill.ok && r_fill.action == command::CommandActionKind.FillRegion && r_fill.dim == world::DIM_NETHER);
    w.block_changes.clear();

    let r_sp = command::dispatch("ExecOp", true, "/execute in minecraft:the_nether run spreadplayers 0 0 1 5 false @a", w, pmgr, perms);
    assert(r_sp.ok && r_sp.dim == world::DIM_NETHER);
    assert(pmgr.players[0].dim == world::DIM_NETHER);
    pmgr.players[0].dim = world::DIM_OVERWORLD;
    let r_sp_ne = command::dispatch("NeSender", true, "/spreadplayers 0 0 1 5 false NeSender", w, pmgr, perms);
    assert(r_sp_ne.ok && r_sp_ne.dim == world::DIM_NETHER);

    let r_fl = command::dispatch("ExecOp", true, "/execute in minecraft:the_nether run forceload add 0 0", w, pmgr, perms);
    assert(r_fl.ok && r_fl.dim == world::DIM_NETHER);
    let r_fl_ne = command::dispatch("NeSender", true, "/forceload query", w, pmgr, perms);
    assert(r_fl_ne.ok && r_fl_ne.dim == world::DIM_NETHER);
    let _ = command::dispatch("ExecOp", true, "/execute in minecraft:the_nether run forceload remove all", w, pmgr, perms);

    // Wire isolation check on TCP port 27838 using CommandResult.dim from SetBlock.
    let lfd = net::tcp_listen("127.0.0.1", 27838);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27838);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27838);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);
    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, entity_id: 10101, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 1, entity_id: 10102, compression_threshold: -1 });
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39941, spawned: true, entity_id: 10111, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39942, spawned: true, entity_id: 10112, active: true, current_dim: world::DIM_NETHER });

    crossplay::broadcast_block_change_dim(jsrv, bsrv, pmgr, r_set.dim, r_set.x1, r_set.y1, r_set.z1, r_set.block_id);
    // Layer-0 block update + Layer-1 waterlog sync packet sent only to Nether peer (2 packets; Overworld peer gets 0).
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 2);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    var ow_rx: u8[>..] = [];
    var ne_rx: u8[>..] = [];
    tries = 0;
    while ne_rx.len == 0 && tries < 400 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(ne_rx.len > 0 && ow_rx.len == 0);
    net::close(ow_cli); net::close(ow_srv);
    net::close(ne_cli); net::close(ne_srv);
    net::close(lfd); net::close(udp_fd);

    // 2. apply_splash_potion_dim cross-dimension isolation.
    var pmgr2 = player::Manager {};
    pmgr2.players.push(player::Player { entity_id: 10201, username: "OwVic", dim: world::DIM_OVERWORLD, x: 0.0, y: 64.0, z: 0.0, health: 20.0, max_health: 20.0, alive: true, online: true });
    pmgr2.players.push(player::Player { entity_id: 10202, username: "NeVic", dim: world::DIM_NETHER, x: 0.0, y: 64.0, z: 0.0, health: 20.0, max_health: 20.0, alive: true, online: true });
    combat_sim::apply_splash_potion_dim(pmgr2, world::DIM_NETHER, 0.0, 64.9, 0.0, player::EFFECT_NONE, 0, 0, 6.0, -1);
    assert(pmgr2.players[0].health == 20.0 && pmgr2.players[1].health < 20.0);

    // 3. Projectile.dim tick-1 latch & ProjectileHit.dim stamping (shooter moves dim mid-flight).
    var pstore = combat_sim::ProjectileStore {};
    var mstore = mob::Store {};
    world::set_block_dim(w, world::DIM_NETHER, 12, 70, 0, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 12, 69, 0, blocks::STONE);
    let arr_id = combat_sim::spawn_projectile(pstore, 10202, 10.2, 70.5, 0.5, 1.0, 0.0, 0.0, 4.0);
    let _ = combat_sim::tick_projectiles_full(pstore, w, pmgr2, mstore);
    var latched_dim: i32 = 99;
    for pi in pstore.items.len {
        if pstore.items[pi].id == arr_id { latched_dim = pstore.items[pi].dim; }
    }
    assert(latched_dim == world::DIM_NETHER);
    // Shooter changes dimension mid-flight -> projectile stays latched in DIM_NETHER and hits Nether wall.
    pmgr2.players[1].dim = world::DIM_OVERWORLD;
    var step: i32 = 0;
    while step < 5 && pstore.hits.len == 0 {
        let _ = combat_sim::tick_projectiles_full(pstore, w, pmgr2, mstore);
        step++;
    }
    latched_dim = 99;
    for pi in pstore.items.len {
        if pstore.items[pi].id == arr_id { latched_dim = pstore.items[pi].dim; }
    }
    assert(latched_dim == world::DIM_NETHER);
    assert(pstore.hits.len >= 1 && pstore.hits[pstore.hits.len - 1].dim == world::DIM_NETHER);

    // 4. drain_mob_projectiles inherits q.dim even when shooter mob is no longer in mstore.
    mstore.pending_projectiles.push(mob::QueuedProjectile {
        shooter_id:  99999,
        target_id:   10201,
        ranged_kind: mob::RANGED_ARROW,
        x:           0.0,
        y:           75.0,
        z:           0.0,
        yaw:         0.0,
        pitch:       0.0,
        damage:      4.0,
        dim:         world::DIM_END,
    });
    let drained_cnt = combat_sim::drain_mob_projectiles(mstore, pstore);
    assert(drained_cnt == 1 && mstore.pending_projectiles.len == 0);
    var found_end_proj = false;
    for pi in pstore.items.len {
        if pstore.items[pi].shooter == 99999 && pstore.items[pi].dim == world::DIM_END {
            found_end_proj = true;
        }
    }
    assert(found_end_proj);

    // 5. PrimedTnt.dim stamping.
    var tnt_store = combat_sim::PrimedTntStore {};
    let tid = combat_sim::spawn_primed_tnt_dim(tnt_store, w, world::DIM_NETHER, 20, 65, 20, 40);
    var found_tnt_dim = false;
    for ti in tnt_store.items.len {
        if tnt_store.items[ti].id == tid && tnt_store.items[ti].dim == world::DIM_NETHER {
            found_tnt_dim = true;
        }
    }
    assert(found_tnt_dim);

    // 6. process_mob_explosions_collect honors q.dim even when shooter mob is already removed/compacted.
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 65, 30, blocks::DIRT);
    world::set_block_dim(w, world::DIM_NETHER, 30, 65, 30, blocks::DIRT);
    mstore.pending_explosions.push(mob::QueuedExplosion {
        mob_id: 88888,
        x:      30.5,
        y:      65.5,
        z:      30.5,
        power:  3.0,
        dim:    world::DIM_NETHER,
    });
    var out_exps: mob::QueuedExplosion[>..] = [];
    let exp_cnt = combat_sim::process_mob_explosions_collect(mstore, w, pmgr2, true, out_exps);
    assert(exp_cnt == 1 && out_exps.len == 1 && out_exps[0].dim == world::DIM_NETHER);
    assert(world::get_block_dim(w, world::DIM_NETHER, 30, 65, 30) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 30, 65, 30) == blocks::DIRT);
}

fn test_wave101_parity() {
    // 1. /execute at cross-dim, selector_is_world_limited & resolve_*_targets_at_dim (+ if entity).
    var w = world::World {};
    w.seed = 101;
    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { entity_id: 10201, username: "OwExec", dim: world::DIM_OVERWORLD, x: 10.0, y: 64.0, z: 10.0, health: 20.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 10202, username: "NeTarget", dim: world::DIM_NETHER, x: 10.0, y: 64.0, z: 10.0, health: 20.0, alive: true, online: true });
    var perms = permission::Engine {};

    let f_dist, ok_fd = command::parse_selector("@a[distance=..5]");
    assert(ok_fd && command::selector_is_world_limited(f_dist));
    let f_all, ok_fa = command::parse_selector("@a");
    assert(ok_fa && !command::selector_is_world_limited(f_all));

    let t_ne, ok_tne = command::resolve_targets_at_dim(pmgr, "OwExec", "@a[distance=..5]", 10.0, 64.0, 10.0, world::DIM_NETHER);
    assert(ok_tne && t_ne.indices.len == 1 && t_ne.indices[0] == 1);

    let r_at = command::dispatch("OwExec", true, "/execute at NeTarget run setblock 12 64 12 stone", w, pmgr, perms);
    assert(r_at.ok && r_at.dim == world::DIM_NETHER);
    assert(world::get_block_dim(w, world::DIM_NETHER, 12, 64, 12) == blocks::STONE);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 12, 64, 12) != blocks::STONE);
    w.block_changes.clear();

    let r_cond_miss = command::dispatch("OwExec", true, "/execute in minecraft:the_end positioned 10 64 10 if entity @a[distance=..5] run setblock 14 64 14 stone", w, pmgr, perms);
    assert(!r_cond_miss.ok || world::get_block_dim(w, world::DIM_END, 14, 64, 14) != blocks::STONE);

    var mstore = mob::Store {};
    let _ = mob::spawn_by_id_dim(mstore, mob::MOB_ZOMBIE, 10.0, 64.0, 10.0, world::DIM_OVERWORLD);
    let _ = mob::spawn_by_id_dim(mstore, mob::MOB_PIGLIN, 10.0, 64.0, 10.0, world::DIM_NETHER);
    let mt_ne, ok_mne = command::resolve_mob_targets_at_dim(mstore, pmgr, "OwExec", "@e[distance=..5]", 10.0, 64.0, 10.0, world::DIM_NETHER);
    assert(ok_mne && mt_ne.indices.len == 1 && mstore.mobs[mt_ne.indices[0]].dim == world::DIM_NETHER);

    // TCP port 27840 wire smoke for cross-dim /execute at block broadcast isolation.
    let lfd = net::tcp_listen("127.0.0.1", 27840);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 27840);
    assert(cli >= 0);
    var srv:   i64 = -1;
    var tries: i32 = 0;
    while srv < 0 && tries < 500 {
        srv = net::tcp_accept(lfd);
        if srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv >= 0);
    net::close(cli);
    net::close(srv);
    net::close(lfd);

    // 2. spatial_push Body.dim isolation.
    var bodies_diff: spatial::Body[2] = [
        spatial::Body { id: 1, x: 5.0, y: 64.0, z: 5.0, radius: 0.4, dim: world::DIM_OVERWORLD },
        spatial::Body { id: 2, x: 5.1, y: 64.0, z: 5.0, radius: 0.4, dim: world::DIM_NETHER },
    ];
    spatial::resolve_pushes(bodies_diff);
    assert(bodies_diff[0].push_x == 0.0 && bodies_diff[0].push_z == 0.0);
    assert(bodies_diff[1].push_x == 0.0 && bodies_diff[1].push_z == 0.0);

    var bodies_same: spatial::Body[2] = [
        spatial::Body { id: 1, x: 5.0, y: 64.0, z: 5.0, radius: 0.4, dim: world::DIM_NETHER },
        spatial::Body { id: 2, x: 5.1, y: 64.0, z: 5.0, radius: 0.4, dim: world::DIM_NETHER },
    ];
    spatial::resolve_pushes(bodies_same);
    assert(bodies_same[0].push_x < 0.0 && bodies_same[1].push_x > 0.0);

    // 3. Minecart cross-dim mount/dismount/attack & boat *_dim isolation.
    let rail_id = blocks::id_by_name("minecraft:rail");
    world::set_block_dim(w, world::DIM_NETHER, 20, 64, 20, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 20, 65, 20, rail_id);
    var mc_store = minecart::Store {};
    let cid = minecart::place_on_rail_dim(mc_store, w, world::DIM_NETHER, 20, 65, 20, "minecraft:minecart");
    assert(cid > 0);
    assert(minecart::find_by_id_dim(mc_store, world::DIM_OVERWORLD, cid) < 0);
    assert(minecart::find_by_id_dim(mc_store, world::DIM_NETHER, cid) >= 0);
    assert(!minecart::mount_player(mc_store, cid, pmgr.players[0])); // Overworld player blocked
    assert(minecart::mount_player(mc_store, cid, pmgr.players[1]));  // Nether player allowed
    // Simulate rider changing dimension -> tick_all dismounts rider cleanly.
    pmgr.players[1].dim = world::DIM_OVERWORLD;
    minecart::tick_all(mc_store, w, pmgr);
    let cidx = minecart::find_by_id_dim(mc_store, world::DIM_NETHER, cid);
    assert(cidx >= 0 && mc_store.items[cidx].rider_entity_id == -1 && pmgr.players[1].riding_entity_id == -1);
    pmgr.players[1].dim = world::DIM_NETHER;
    var drop_store = drops::Store {};
    let hit_ow, _ = minecart::attack_minecart_dim(mc_store, world::DIM_OVERWORLD, cid, 4.0, true, drop_store, pmgr);
    assert(!hit_ow);
    let hit_ne, brk_ne = minecart::attack_minecart_dim(mc_store, world::DIM_NETHER, cid, 4.0, true, drop_store, pmgr);
    assert(hit_ne && brk_ne);

    boat::reset();
    let boat_item = item::id_by_name("minecraft:oak_boat");
    let beid = boat::spawn_dim(world::DIM_END, boat_item, false, 0, 8.0, 64.0, 8.0, 0.0, boat::ORIGIN_JAVA);
    assert(boat::find_by_entity_id_dim(world::DIM_OVERWORLD, beid) < 0);
    let bidx = boat::find_by_entity_id_dim(world::DIM_END, beid);
    assert(bidx >= 0);
    assert(!boat::mount_dim(bidx, world::DIM_OVERWORLD, 10201, boat::ORIGIN_JAVA));
    assert(boat::mount_dim(bidx, world::DIM_END, 10202, boat::ORIGIN_JAVA));
    let b_brk_ow, _, _, _, _, _ = boat::damage_boat_dim(bidx, world::DIM_OVERWORLD, 10.0, true, boat::ORIGIN_JAVA);
    assert(!b_brk_ow);
    let b_brk_en, _, _, _, _, _ = boat::damage_boat_dim(bidx, world::DIM_END, 10.0, true, boat::ORIGIN_JAVA);
    assert(b_brk_en);
    boat::reset();

    // 4. Player.respawn_dim JSON roundtrip, void_damage_y_for_dim, start_sleep guard, can_place_block_at_dim.
    var p_save = player::Player {
        username:          "RespawnHero",
        dim:               world::DIM_NETHER,
        alive:             true,
        online:            true,
        has_respawn_point: true,
        respawn_x:         32,
        respawn_y:         70,
        respawn_z:         -16,
        respawn_dim:       world::DIM_NETHER,
    };
    assert(player::respawn_target_dim(p_save) == world::DIM_NETHER);
    var pjson: u8[>..] = [];
    player_persistence::write_player_json(p_save, pjson);
    var p_load = player::Player {};
    assert(player_persistence::apply_player_json(pjson, p_load));
    assert(p_load.respawn_dim == world::DIM_NETHER && p_load.has_respawn_point);

    // BH-R1-170: Vanilla void damage begins at min_y - 64 (-128.0 Overworld, -64.0 Nether/End).
    assert(player::void_damage_y_for_dim(world::DIM_OVERWORLD) == player::VOID_DAMAGE_Y - 64.0);
    assert(player::void_damage_y_for_dim(world::DIM_NETHER) == player::VOID_DAMAGE_Y_NON_OVERWORLD - 64.0);
    assert(player::void_damage_y_for_dim(world::DIM_END) == player::VOID_DAMAGE_Y_NON_OVERWORLD - 64.0);

    let red_bed = blocks::id_by_name("minecraft:red_bed");
    var p_bed_ne = player::Player { username: "BedNe", dim: world::DIM_NETHER, alive: true, online: true };
    var p_bed_en = player::Player { username: "BedEn", dim: world::DIM_END, alive: true, online: true };
    var p_bed_ow = player::Player { username: "BedOw", dim: world::DIM_OVERWORLD, alive: true, online: true };
    assert(!player::start_sleep(p_bed_ne, 0, 64, 0, red_bed, true));
    assert(!player::start_sleep(p_bed_en, 0, 64, 0, red_bed, true));
    assert(player::start_sleep(p_bed_ow, 0, 64, 0, red_bed, true));
    assert(p_bed_ow.respawn_dim == world::DIM_OVERWORLD);

    var pmgr_place = player::Manager {};
    pmgr_place.players.push(player::Player { entity_id: 10299, username: "BlockerOw", dim: world::DIM_OVERWORLD, x: 40.5, y: 64.0, z: 40.5, alive: true, online: true });
    assert(!player::can_place_block_at_dim(pmgr_place, world::DIM_OVERWORLD, 40, 64, 40, blocks::STONE));
    assert(player::can_place_block_at_dim(pmgr_place, world::DIM_NETHER, 40, 64, 40, blocks::STONE));

    // 5. spawn_thrown_potion_dim stamps Projectile.dim.
    var pstore = combat_sim::ProjectileStore {};
    let pot_id = combat_sim::spawn_thrown_potion_dim(pstore, 10202, 5.0, 66.0, 5.0, 0.0, 0.0, 1, false, world::DIM_END);
    var found_pot = false;
    for pi in pstore.items.len {
        if pstore.items[pi].id == pot_id && pstore.items[pi].dim == world::DIM_END {
            found_pot = true;
        }
    }
    assert(found_pot);
}

fn test_wave102_parity() {
    // 1. /spawnpoint sets respawn_dim (direct Overworld & /execute in minecraft:the_nether).
    var w = world::World {};
    w.seed = 102;
    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { entity_id: 10301, username: "OwSpawn", dim: world::DIM_OVERWORLD, x: 4.0, y: 64.0, z: 4.0, health: 20.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 10302, username: "NeRef", dim: world::DIM_NETHER, x: 20.0, y: 70.0, z: -10.0, health: 20.0, alive: true, online: true });
    var perms = permission::Engine {};

    let r_sp_ow = command::dispatch("OwSpawn", true, "/spawnpoint OwSpawn 6 65 8", w, pmgr, perms);
    assert(r_sp_ow.ok && pmgr.players[0].has_respawn_point && pmgr.players[0].respawn_dim == world::DIM_OVERWORLD);
    assert(player::respawn_target_dim(pmgr.players[0]) == world::DIM_OVERWORLD);

    let r_sp_ne = command::dispatch("OwSpawn", true, "/execute in minecraft:the_nether run spawnpoint OwSpawn 12 70 -8", w, pmgr, perms);
    assert(r_sp_ne.ok && pmgr.players[0].has_respawn_point && pmgr.players[0].respawn_dim == world::DIM_NETHER);
    assert(player::respawn_target_dim(pmgr.players[0]) == world::DIM_NETHER);

    // 2. /tp entity & /execute in ... run tp update p.dim.
    let r_tp_ent = command::dispatch("OwSpawn", true, "/tp OwSpawn NeRef", w, pmgr, perms);
    assert(r_tp_ent.ok && pmgr.players[0].dim == world::DIM_NETHER);
    let r_tp_end = command::dispatch("OwSpawn", true, "/execute in minecraft:the_end run tp OwSpawn 16 80 -16", w, pmgr, perms);
    assert(r_tp_end.ok && pmgr.players[0].dim == world::DIM_END);

    // Loopback TCP smoke (port 27842) for SetDefaultSpawnPosition End dimension framing.
    var sp_end: u8[>..] = [];
    java_packets::encode_set_default_spawn_dim(sp_end, 16, 80, -16, 0.0, world::DIM_END);
    let lfd = net::tcp_listen("127.0.0.1", 27842);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 27842);
    assert(cli >= 0);
    var srv:   i64 = -1;
    var tries: i32 = 0;
    while srv < 0 && tries < 500 {
        srv = net::tcp_accept(lfd);
        if srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv >= 0);
    let _ = net::tcp_send(srv, sp_end);
    var rx: u8[>..] = [];
    tries = 0;
    while rx.len < sp_end.len && tries < 500 {
        let n = net::tcp_recv(cli, rx, 256);
        if n <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(rx.len == sp_end.len);
    net::close(cli);
    net::close(srv);
    net::close(lfd);

    // 3. Nether comparator & persistent dispenser/dropper work without Overworld gate.
    var cstore = container::Store {};
    let cmp_st = blocks::id_by_state_str("minecraft:comparator[facing=north,mode=compare,powered=false]");
    assert(cmp_st >= 0);
    world::set_block_dim(w, world::DIM_NETHER, 10, 64, 10, cmp_st as u16);
    world::set_block_dim(w, world::DIM_NETHER, 10, 64, 9, blocks::id_by_name("minecraft:chest"));
    let cidx = container::ensure_chest_dim(cstore, world::DIM_NETHER, 10, 64, 9);
    let stone_item = item::id_by_name("minecraft:stone");
    cstore.chests[cidx].slots[0] = item::ItemStack { item_id: stone_item, count: 64 };
    let cmp_out = redstone::update_comparator_with_containers_dim(w, world::DIM_NETHER, cstore, 10, 64, 10);
    assert(cmp_out > 0);

    let drp_st = blocks::id_by_state_str("minecraft:dropper[facing=east,triggered=false]");
    assert(drp_st >= 0);
    world::set_block_dim(w, world::DIM_NETHER, 20, 64, 10, drp_st as u16);
    world::set_block_dim(w, world::DIM_NETHER, 21, 64, 10, blocks::AIR);
    let didx = container::ensure_dispenser_dim(cstore, world::DIM_NETHER, 20, 64, 10, true);
    cstore.dispensers[didx].slots[0] = item::ItemStack { item_id: stone_item, count: 2 };
    var rng_s: u64 = 10203040;
    let dres = redstone::execute_persistent_dispenser_or_dropper_tick_dim(w, world::DIM_NETHER, cstore, 20, 64, 10, rng_s);
    assert(dres.fired && dres.dim == world::DIM_NETHER);
    assert(cstore.dispensers[didx].slots[0].count == 1);

    // 4. ChunkTicket *_dim isolation across dimensions at identical (cx, cz).
    var tm = persistence::TicketManager {};
    persistence::ticket_add_dim(tm, world::DIM_NETHER, persistence::TicketKind.Forced, 3, -4, 31, 100);
    assert(persistence::chunk_ticket_level_dim(tm, world::DIM_NETHER, 3, -4) == 31);
    assert(persistence::chunk_ticket_level_dim(tm, world::DIM_OVERWORLD, 3, -4) == persistence::TICKET_LEVEL_UNLOADED);
    assert(persistence::chunk_ticket_level_dim(tm, world::DIM_END, 3, -4) == persistence::TICKET_LEVEL_UNLOADED);
    assert(!persistence::ticket_remove_dim(tm, world::DIM_OVERWORLD, persistence::TicketKind.Forced, 3, -4));
    assert(persistence::chunk_ticket_level_dim(tm, world::DIM_NETHER, 3, -4) == 31);
    assert(persistence::ticket_remove_dim(tm, world::DIM_NETHER, persistence::TicketKind.Forced, 3, -4));
    assert(persistence::chunk_ticket_level_dim(tm, world::DIM_NETHER, 3, -4) == persistence::TICKET_LEVEL_UNLOADED);

    // 5. Nether try_waterlog_block evaporates (false), Overworld succeeds (true).
    let slab_dry = blocks::id_by_state_str("minecraft:oak_slab[type=bottom,waterlogged=false]");
    assert(slab_dry >= 0);
    world::set_block_dim(w, world::DIM_NETHER, 30, 64, 30, slab_dry as u16);
    world::set_block_dim(w, world::DIM_OVERWORLD, 30, 64, 30, slab_dry as u16);
    assert(!fluid::try_waterlog_block(w, world::DIM_NETHER, 30, 64, 30));
    assert(fluid::try_waterlog_block(w, world::DIM_OVERWORLD, 30, 64, 30));

    // 6. Respawn anchor (interact_functional_blocks_part2) explodes outside Nether, sets respawn in Nether.
    let anc_ch = blocks::id_by_state_str("minecraft:respawn_anchor[charges=1]");
    assert(anc_ch >= 0);
    world::set_block_dim(w, world::DIM_OVERWORLD, 34, 64, 30, anc_ch as u16);
    let r_anc_ow = interact::interact_functional_blocks_part2(w, world::DIM_OVERWORLD, 34, 64, 30, anc_ch as u16, "minecraft:respawn_anchor", 0, "", false, false);
    assert(r_anc_ow.handled && r_anc_ow.trigger_explosion && r_anc_ow.explosion_power == 5.0);
    world::set_block_dim(w, world::DIM_END, 34, 64, 30, anc_ch as u16);
    let r_anc_en = interact::interact_functional_blocks_part2(w, world::DIM_END, 34, 64, 30, anc_ch as u16, "minecraft:respawn_anchor", 0, "", false, false);
    assert(r_anc_en.handled && r_anc_en.trigger_explosion && r_anc_en.explosion_power == 5.0);
    world::set_block_dim(w, world::DIM_NETHER, 34, 64, 30, anc_ch as u16);
    let r_anc_ne = interact::interact_functional_blocks_part2(w, world::DIM_NETHER, 34, 64, 30, anc_ch as u16, "minecraft:respawn_anchor", 0, "", false, false);
    assert(r_anc_ne.handled && r_anc_ne.set_respawn && !r_anc_ne.trigger_explosion);

    // 7. is_exposed_to_sky_dim & get_sky_light_if_loaded_dim return false/0 in Nether & End.
    world::set_block_dim(w, world::DIM_NETHER, 40, 64, 40, blocks::STONE);
    world::set_block_dim(w, world::DIM_END, 40, 64, 40, blocks::STONE);
    assert(!randomticks::is_exposed_to_sky_dim(w, world::DIM_NETHER, 40, 65, 40));
    assert(!randomticks::is_exposed_to_sky_dim(w, world::DIM_END, 40, 65, 40));
    assert(world::get_sky_light_if_loaded_dim(w, world::DIM_NETHER, 40, 65, 40) == 0);
    assert(world::get_sky_light_if_loaded_dim(w, world::DIM_END, 40, 65, 40) == 0);

    // 8. CrackEntry update_stage_dim / continue_or_switch_dim & PoppedBlock.dim.
    var ctrk = crack::Tracker {};
    crack::update_stage_dim(ctrk, world::DIM_NETHER, 77, 5, 64, 5, 4);
    assert(ctrk.entries.len == 1 && ctrk.entries[0].dim == world::DIM_NETHER && ctrk.entries[0].stage == 4);
    let _ = crack::continue_or_switch_dim(ctrk, world::DIM_END, 77, 5, 64, 5, 2.0);
    assert(ctrk.entries[0].dim == world::DIM_END && ctrk.entries[0].stage == 0);

    world::set_block_dim(w, world::DIM_NETHER, 48, 64, 48, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 48, 65, 48, blocks::id_by_name("minecraft:torch"));
    world::set_block_dim(w, world::DIM_NETHER, 48, 64, 48, blocks::AIR);
    var popped: crack::PoppedBlock[>..] = [];
    let n_pop = crack::cascade_support_break_collect_dim(w, world::DIM_NETHER, 48, 64, 48, popped);
    assert(n_pop >= 1 && popped[0].dim == world::DIM_NETHER);
}

fn test_wave103_parity() {
    // 1. mob::find_by_entity_id_dim isolates alive mobs per dimension.
    var ms = mob::Store {};
    ms.mobs.push(mob::MobEntity { entity_id: 10351, alive: true, dim: world::DIM_NETHER });
    ms.mobs.push(mob::MobEntity { entity_id: 10352, alive: false, dim: world::DIM_END });
    assert(mob::find_by_entity_id_dim(ms, world::DIM_NETHER, 10351) == 0);
    assert(mob::find_by_entity_id_dim(ms, world::DIM_OVERWORLD, 10351) == -1);
    assert(mob::find_by_entity_id_dim(ms, world::DIM_END, 10351) == -1);
    assert(mob::find_by_entity_id_dim(ms, world::DIM_END, 10352) == -1);

    // 2. player::is_player_extinguished_by_rain: Overworld sky-exposed rain only (never Nether/End or indoors).
    var w = world::World {};
    w.seed = 103;
    world::set_block_dim(w, world::DIM_OVERWORLD, 4, 63, 4, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 4, 63, 4, blocks::STONE);
    world::set_block_dim(w, world::DIM_END, 4, 63, 4, blocks::STONE);
    let bid_plains = blocks::biome_id_by_name("minecraft:plains");
    let bid_nether = blocks::biome_id_by_name("minecraft:nether_wastes");
    let ow_cidx = world::find_chunk_dim(w, world::DIM_OVERWORLD, 0, 0);
    let ne_cidx = world::find_chunk_dim(w, world::DIM_NETHER, 0, 0);
    assert(ow_cidx >= 0 && ne_cidx >= 0);
    chunk::fill_biomes(w.chunks[ow_cidx], bid_plains);
    chunk::fill_biomes(w.chunks[ne_cidx], bid_nether);

    let mb_ow = chunk::motion_blocking_y(w.chunks[ow_cidx], 4, 4);
    let rain_y = if mb_ow + 2 > 140 { mb_ow + 2 } else { 140 };
    weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);
    var p_ow = player::Player { entity_id: 10360, username: "RainOw", dim: world::DIM_OVERWORLD, x: 4.5, y: rain_y, z: 4.5, alive: true, online: true };
    var p_ne = player::Player { entity_id: 10361, username: "RainNe", dim: world::DIM_NETHER, x: 4.5, y: rain_y, z: 4.5, alive: true, online: true };
    var p_en = player::Player { entity_id: 10362, username: "RainEn", dim: world::DIM_END, x: 4.5, y: rain_y, z: 4.5, alive: true, online: true };
    assert(player::is_player_extinguished_by_rain(w, p_ow));
    assert(!player::is_player_extinguished_by_rain(w, p_ne));
    assert(!player::is_player_extinguished_by_rain(w, p_en));
    world::set_block_dim(w, world::DIM_OVERWORLD, 4, rain_y + 6, 4, blocks::STONE);
    assert(!player::is_player_extinguished_by_rain(w, p_ow));
    world::set_block_dim(w, world::DIM_OVERWORLD, 4, rain_y + 6, 4, blocks::AIR);
    assert(player::is_player_extinguished_by_rain(w, p_ow));
    weather::set_phase(w.weather_state, weather::Phase.Clear, 6000);
    assert(!player::is_player_extinguished_by_rain(w, p_ow));

    // 3. anticheat *_dim helpers reject cross-dimension targets even at identical coordinates.
    var ac_prof = anticheat::Profile {};
    var ac_exempt = anticheat::Profile { exempt: true };
    assert(anticheat::check_reach_dim(world::DIM_OVERWORLD, 0.0, 64.0, 0.0, world::DIM_OVERWORLD, 1.0, 64.0, 0.0, false, ac_prof));
    assert(!anticheat::check_reach_dim(world::DIM_OVERWORLD, 0.0, 64.0, 0.0, world::DIM_NETHER, 0.0, 64.0, 0.0, false, ac_prof));
    assert(ac_prof.violations == 1);
    assert(!anticheat::check_reach_dim(world::DIM_NETHER, 0.0, 64.0, 0.0, world::DIM_END, 0.0, 64.0, 0.0, true, ac_exempt));
    assert(ac_exempt.violations == 0);
    assert(anticheat::check_player_attack_dim("w103_atk", world::DIM_NETHER, 0.0, 64.0, 0.0, 0.0, 0.0, world::DIM_NETHER, 1.0, 64.0, 0.0, true));
    assert(!anticheat::check_player_attack_dim("w103_atk", world::DIM_OVERWORLD, 0.0, 64.0, 0.0, 0.0, 0.0, world::DIM_NETHER, 0.0, 64.0, 0.0, true));
    assert(!anticheat::check_player_attack_dim("w103_atk", world::DIM_OVERWORLD, 0.0, 64.0, 0.0, 0.0, 0.0, world::DIM_END, 0.0, 64.0, 0.0, false));
    assert(anticheat::check_player_block_reach_dim(world::DIM_NETHER, 0.0, 64.0, 0.0, world::DIM_NETHER, 1, 65, 0, false, ac_prof));
    assert(!anticheat::check_player_block_reach_dim(world::DIM_OVERWORLD, 0.0, 64.0, 0.0, world::DIM_NETHER, 0, 65, 0, false, ac_prof));
    assert(!anticheat::check_player_block_reach_dim(world::DIM_NETHER, 0.0, 64.0, 0.0, world::DIM_END, 0, 65, 0, true, ac_exempt));

    // 4. interact_functional_blocks_part3 forwards dim to interact_bed (explodes in Nether & End, not Overworld).
    let bed_st = blocks::id_by_state_str("minecraft:red_bed[facing=north,occupied=false,part=head]");
    assert(bed_st >= 0);
    world::set_block_dim(w, world::DIM_NETHER, 12, 64, 12, bed_st as u16);
    let r_bed_ne = interact::interact_functional_blocks_part3(w, world::DIM_NETHER, 12, 64, 12, bed_st as u16, "minecraft:red_bed", item::ITEM_AIR, "", false, false, false);
    assert(r_bed_ne.handled && r_bed_ne.trigger_explosion && r_bed_ne.explosion_power == 5.0);
    assert(world::get_block_dim(w, world::DIM_NETHER, 12, 64, 12) == blocks::AIR);
    world::set_block_dim(w, world::DIM_END, 14, 64, 12, bed_st as u16);
    let r_bed_en = interact::interact_functional_blocks_part3(w, world::DIM_END, 14, 64, 12, bed_st as u16, "minecraft:red_bed", item::ITEM_AIR, "", false, false, false);
    assert(r_bed_en.handled && r_bed_en.trigger_explosion && r_bed_en.explosion_power == 5.0);
    assert(world::get_block_dim(w, world::DIM_END, 14, 64, 12) == blocks::AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 12, 64, 12, bed_st as u16);
    let r_bed_ow = interact::interact_functional_blocks_part3(w, world::DIM_OVERWORLD, 12, 64, 12, bed_st as u16, "minecraft:red_bed", item::ITEM_AIR, "", false, false, false);
    assert(!r_bed_ow.trigger_explosion);

    // 5. /execute in ... if|unless loaded & if|unless biome honor context dimension.
    var pmgr = player::Manager {};
    pmgr.players.push(p_ow);
    var perms = permission::Engine {};
    let gold_id = blocks::id_by_name("minecraft:gold_block");
    let diamond_id = blocks::id_by_name("minecraft:diamond_block");
    let iron_id = blocks::id_by_name("minecraft:iron_block");
    world::set_block_dim(w, world::DIM_OVERWORLD, 160, 64, 160, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 65, 0, blocks::AIR);
    world::set_block_dim(w, world::DIM_NETHER, 0, 65, 0, blocks::AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 1, 65, 0, blocks::AIR);
    world::set_block_dim(w, world::DIM_NETHER, 1, 65, 0, blocks::AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 2, 65, 0, blocks::AIR);

    let _ = command::dispatch("RainOw", true, "/execute in minecraft:the_nether if loaded 160 64 160 run setblock 0 65 0 minecraft:gold_block", w, pmgr, perms);
    assert(world::get_block_dim(w, world::DIM_NETHER, 0, 65, 0) == blocks::AIR);
    let _ = command::dispatch("RainOw", true, "/execute in minecraft:the_nether unless loaded 160 64 160 run setblock 0 65 0 minecraft:gold_block", w, pmgr, perms);
    assert(world::get_block_dim(w, world::DIM_NETHER, 0, 65, 0) == gold_id);
    let _ = command::dispatch("RainOw", true, "/execute in minecraft:overworld if loaded 160 64 160 run setblock 0 65 0 minecraft:diamond_block", w, pmgr, perms);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 65, 0) == diamond_id);

    let _ = command::dispatch("RainOw", true, "/execute in minecraft:the_nether if biome 4 65 4 minecraft:plains run setblock 1 65 0 minecraft:gold_block", w, pmgr, perms);
    assert(world::get_block_dim(w, world::DIM_NETHER, 1, 65, 0) == blocks::AIR);
    let _ = command::dispatch("RainOw", true, "/execute in minecraft:the_nether if biome 4 65 4 minecraft:nether_wastes run setblock 1 65 0 minecraft:gold_block", w, pmgr, perms);
    assert(world::get_block_dim(w, world::DIM_NETHER, 1, 65, 0) == gold_id);
    let _ = command::dispatch("RainOw", true, "/execute in minecraft:overworld if biome 4 65 4 minecraft:plains run setblock 1 65 0 minecraft:diamond_block", w, pmgr, perms);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 1, 65, 0) == diamond_id);
    let _ = command::dispatch("RainOw", true, "/execute in minecraft:overworld unless biome 4 65 4 minecraft:nether_wastes run setblock 2 65 0 minecraft:iron_block", w, pmgr, perms);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 2, 65, 0) == iron_id);

    // 6. Bedrock per-peer break/open container dimension side-tables & stale-id fallback.
    var bsrv = bedrock_proto::Server {};
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39951, spawned: true, open_window_id: 1, open_bx: 8, open_by: 64, open_bz: 8, entity_id: 10371, active: true, current_dim: world::DIM_OVERWORLD });
    bedrock_proto::record_peer_break_dim(bsrv, 0, world::DIM_NETHER);
    assert(bedrock_proto::peer_break_dim(bsrv, 0, world::DIM_OVERWORLD) == world::DIM_NETHER);
    bsrv.peers[0].entity_id = 10372;
    assert(bedrock_proto::peer_break_dim(bsrv, 0, world::DIM_END) == world::DIM_END);
    bsrv.peers[0].entity_id = 10371;

    bedrock_proto::record_peer_open_dim(bsrv, 0, world::DIM_NETHER);
    assert(bedrock_proto::peer_open_dim(bsrv, 0) == world::DIM_NETHER);
    bsrv.peers[0].open_window_id = 2;
    assert(bedrock_proto::peer_open_dim(bsrv, 0) == world::DIM_OVERWORLD);
    bsrv.peers[0].open_window_id = 1;
    assert(bedrock_proto::peer_open_dim(bsrv, 0) == world::DIM_NETHER);
    bedrock_proto::clear_peer_open_dim(0);
    assert(bedrock_proto::peer_open_dim(bsrv, 0) == world::DIM_OVERWORLD);

    // 7. persistence_upgrade .dim defaults, terrain::async_gen *_dim dedup isolation & monotonic sleep skip.
    let ep_def = persistence_upgrade::EntityPersistData {};
    let be_def = persistence_upgrade::BlockEntityPersistData {};
    assert(ep_def.dim == 0 && be_def.dim == 0);
    let ep_ne = persistence_upgrade::EntityPersistData { dim: world::DIM_NETHER };
    let be_en = persistence_upgrade::BlockEntityPersistData { dim: world::DIM_END };
    assert(ep_ne.dim == world::DIM_NETHER && be_en.dim == world::DIM_END);

    var agq = terrain::AsyncChunkGenQueue {};
    let _ = terrain::async_gen_enqueue_dim(agq, 103, world::DIM_OVERWORLD, 2, -3, 1);
    let _ = terrain::async_gen_enqueue_dim(agq, 103, world::DIM_NETHER, 2, -3, 1);
    assert(terrain::async_gen_has_inflight_dim(agq, 103, world::DIM_OVERWORLD, 2, -3));
    assert(terrain::async_gen_has_inflight_dim(agq, 103, world::DIM_NETHER, 2, -3));
    assert(!terrain::async_gen_has_inflight_dim(agq, 103, world::DIM_END, 2, -3));
    assert(terrain::async_gen_cancel_dim(agq, 103, world::DIM_OVERWORLD, 2, -3));
    assert(!terrain::async_gen_has_inflight_dim(agq, 103, world::DIM_OVERWORLD, 2, -3));
    assert(terrain::async_gen_has_inflight_dim(agq, 103, world::DIM_NETHER, 2, -3));

    world::set_daytime(w, 13000);
    w.day_night_cycle = true;
    w.always_day = false;
    assert(world::skip_night_sleep(w) && w.daytime == 24000);
}

fn test_wave104a_parity() {
    // 1. MOB_PIGLIN baby metadata uses index 17 vs AgeableMob/MOB_ZOMBIE index 16.
    assert(java_packets::META_INDEX_PIGLIN_BABY == 17);
    assert(java_packets::META_INDEX_AGEABLE_BABY == 16);
    var m_piglin = mob::MobEntity { entity_id: 1, species: mob::MOB_PIGLIN, baby: true, is_living: false };
    var m_zombie = mob::MobEntity { entity_id: 1, species: mob::MOB_ZOMBIE, baby: true, is_living: false };
    var m_cow = mob::MobEntity { entity_id: 1, species: mob::MOB_COW, baby: true, is_living: false };
    var meta_pig: u8[>..] = [];
    var meta_zom: u8[>..] = [];
    var meta_cow: u8[>..] = [];
    java_packets::encode_mob_metadata(meta_pig, m_piglin);
    java_packets::encode_mob_metadata(meta_zom, m_zombie);
    java_packets::encode_mob_metadata(meta_cow, m_cow);
    assert(meta_pig.len >= 4 && meta_pig[meta_pig.len - 4] == 17 && meta_pig[meta_pig.len - 3] == 8 && meta_pig[meta_pig.len - 2] == 1 && meta_pig[meta_pig.len - 1] == 0xFF);
    assert(meta_zom.len >= 4 && meta_zom[meta_zom.len - 4] == 16 && meta_zom[meta_zom.len - 3] == 8 && meta_zom[meta_zom.len - 2] == 1 && meta_zom[meta_zom.len - 1] == 0xFF);
    assert(meta_cow.len >= 4 && meta_cow[meta_cow.len - 4] == 16 && meta_cow[meta_cow.len - 3] == 8 && meta_cow[meta_cow.len - 2] == 1 && meta_cow[meta_cow.len - 1] == 0xFF);

    // 2. encode_spawn_item_entity empty slot (VarInt(0)) & non-colliding write_pseudo_uuid.
    var empty_item_pkt: u8[>..] = [];
    var full_item_pkt:  u8[>..] = [];
    java_packets::encode_spawn_item_entity(empty_item_pkt, 1, 0.0, 64.0, 0.0, item::ItemStack {});
    java_packets::encode_spawn_item_entity(full_item_pkt, 1, 0.0, 64.0, 0.0, item::ItemStack { item_id: 1, count: 1 });
    assert(full_item_pkt.len == empty_item_pkt.len + 3);
    var p_off: i64 = 0;
    var saw_item_meta = false;
    while p_off < empty_item_pkt.len {
        let flen, fn1, fok = codec::read_i32(empty_item_pkt, p_off);
        assert(fok && flen > 0);
        let fstart = p_off + fn1;
        let pid, fn2, pok = codec::read_i32(empty_item_pkt, fstart);
        assert(pok);
        if pid == java_packets::CB_PLAY_ENTITY_META {
            let bstart = fstart + fn2;
            let blen = flen - fn2;
            assert(blen == 5);
            assert(empty_item_pkt[bstart] == 1);
            assert(empty_item_pkt[bstart + 1] == java_packets::META_INDEX_ITEM_ENTITY);
            assert(empty_item_pkt[bstart + 2] == 7);
            assert(empty_item_pkt[bstart + 3] == 0);
            assert(empty_item_pkt[bstart + 4] == 0xFF);
            saw_item_meta = true;
        }
        p_off = fstart + flen;
    }
    assert(saw_item_meta);

    var u1: u8[>..] = [];
    var u2: u8[>..] = [];
    var u3: u8[>..] = [];
    var u4: u8[>..] = [];
    java_packets::write_pseudo_uuid(u1, 100, 17);
    java_packets::write_pseudo_uuid(u2, 100, 18);
    java_packets::write_pseudo_uuid(u3, 101, 17);
    java_packets::write_pseudo_uuid(u4, 100, 17);
    assert(u1.len == 16 && u2.len == 16 && u3.len == 16 && u4.len == 16);
    assert(u1[..] == u4[..]);
    assert(u1[..] != u2[..] && u1[..] != u3[..] && u2[..] != u3[..]);
    assert((u1[6] & 0xF0) == 0x40 && (u1[8] & 0xC0) == 0x80);

    // 3. damage_feedback negative/overflow sound_id guard & non-finite float clamping.
    var snd_out: u8[>..] = [];
    java_packets::encode_registered_player_sound(snd_out, -1, 0.0, 64.0, 0.0, 1.0, 1.0, 0);
    assert(snd_out.len == 0);
    java_packets::encode_registered_player_sound(snd_out, java_packets::DMG_I32_MAX, 0.0, 64.0, 0.0, 1.0, 1.0, 0);
    assert(snd_out.len == 0);
    java_packets::encode_registered_player_sound(snd_out, 0, 1.0, 2.0, 3.0, 1.0, 1.0, 42);
    assert(snd_out.len > 0);

    var nan64_b:  u8[>..] = [0x7F, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    var pinf64_b: u8[>..] = [0x7F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    var ninf64_b: u8[>..] = [0xFF, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    let nan64, ok_n64 = binary::read_f64be(nan64_b, 0);
    let pinf64, ok_p64 = binary::read_f64be(pinf64_b, 0);
    let ninf64, ok_m64 = binary::read_f64be(ninf64_b, 0);
    assert(ok_n64 && ok_p64 && ok_m64);
    assert(java_packets::clamp_f64_to_i32(nan64) == 0);
    assert(java_packets::clamp_f64_to_i32(pinf64) == java_packets::DMG_I32_MAX);
    assert(java_packets::clamp_f64_to_i32(ninf64) == java_packets::DMG_I32_MIN);
    assert(java_packets::clamp_f64_to_i32(1.0e20) == java_packets::DMG_I32_MAX);
    assert(java_packets::clamp_f64_to_i32(-1.0e20) == java_packets::DMG_I32_MIN);
    assert(java_packets::clamp_f64_to_i32(42.5) == 42);

    // 4. NBT dom duplicate compound key overwrite, OOB safe empty slices, clone depth cap,
    //    decode 2 MiB byte budget, and encode > MAX_STRING_LEN fail-closed.
    var doc = nbt::NbtDoc {};
    let root = nbt::new_compound(doc);
    let nv1 = nbt::new_int(doc, 10);
    let nv2 = nbt::new_int(doc, 20);
    nbt::compound_put(doc, root, "dup", nv1);
    nbt::compound_put(doc, root, "dup", nv2);
    assert(doc.nodes[root].child_count == 1);
    let found_dup = nbt::find_child(doc, root, "dup");
    assert(found_dup == nv2 && doc.nodes[found_dup].i_val == 20);

    assert(nbt::node_name(doc, -1).len == 0);
    assert(nbt::node_name(doc, 999999).len == 0);
    assert(nbt::node_string(doc, -1).len == 0);
    assert(nbt::node_string(doc, 999999).len == 0);
    assert(nbt::node_byte_array(doc, -1).len == 0);
    assert(nbt::node_int_array(doc, 999999).len == 0);
    assert(nbt::node_long_array(doc, -1).len == 0);
    let bad_str = nbt::new_string(doc, "ok");
    doc.nodes[bad_str].data_off = doc.strings.len + 10;
    doc.nodes[bad_str].data_len = 5;
    assert(nbt::node_string(doc, bad_str).len == 0);

    var dst_doc = nbt::NbtDoc {};
    assert(nbt::clone_subtree_into(doc, root, dst_doc, nbt::MAX_NESTING_DEPTH + 1) == -1);
    assert(nbt::clone_subtree_into(doc, -1, dst_doc, 0) == -1);
    let cloned_root = nbt::clone_subtree_into(doc, root, dst_doc, 0);
    assert(cloned_root >= 0 && nbt::find_child(dst_doc, cloned_root, "dup") >= 0);

    assert(nbt::MAX_DECODED_BYTES == 2097152);
    var used_bytes: i64     = nbt::MAX_DECODED_BYTES - 10;
    var nbt_err:    u8[>..] = [];
    assert(nbt::account_nbt_bytes(used_bytes, nbt::MAX_DECODED_BYTES, 10, nbt_err));
    assert(!nbt::account_nbt_bytes(used_bytes, nbt::MAX_DECODED_BYTES, 1, nbt_err));
    assert(!nbt::account_nbt_bytes(used_bytes, nbt::MAX_DECODED_BYTES, -1, nbt_err));

    var big_name: u8[>..] = [];
    for _ in (nbt::MAX_STRING_LEN as i64) + 1 {
        big_name.push('a');
    }
    var nbt_enc_out: u8[>..] = [];
    assert(!nbt::encode_doc(doc, root, big_name, nbt::FORMAT_JAVA_DISK, nbt_enc_out));

    // 5. raknet unwrap_game_batch_at short packet & split bounds; subchunk_enc bpb > 32.
    var empty_batch: u8[>..] = [];
    let _, _, _, _, ok_eb = bedrock_packets::unwrap_game_batch_at(empty_batch, 0);
    let _, _, _, _, ok_nb = bedrock_packets::unwrap_game_batch_at(empty_batch, -1);
    assert(!ok_eb && !ok_nb);
    var short_batch: u8[>..] = [10, 1];
    let _, _, _, _, ok_sb = bedrock_packets::unwrap_game_batch_at(short_batch, 0);
    assert(!ok_sb);

    var split_zero: u8[>..] = [0x10, 0x00, 0x08, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0xAA];
    var split_oob:  u8[>..] = [0x10, 0x00, 0x08, 0, 0, 0, 2, 0, 1, 0, 0, 0, 2, 0xAA];
    var split_huge: u8[>..] = [0x10, 0x00, 0x08, 0, 0, 0x10, 0x01, 0, 1, 0, 0, 0, 0, 0xAA];
    var split_ok:   u8[>..] = [0x10, 0x00, 0x08, 0, 0, 0, 2, 0, 1, 0, 0, 0, 1, 0xAA];
    assert(!bedrock_packets::parse_frameset_frame(split_zero, 0).ok);
    assert(!bedrock_packets::parse_frameset_frame(split_oob, 0).ok);
    assert(!bedrock_packets::parse_frameset_frame(split_huge, 0).ok);
    let pf_ok = bedrock_packets::parse_frameset_frame(split_ok, 0);
    assert(pf_ok.ok && pf_ok.is_split && pf_ok.split_count == 2 && pf_ok.split_index == 1 && pf_ok.payload_len == 1);

    assert(bedrock_packets::subchunk_enc_word_count(33) == 0);
    assert(bedrock_packets::subchunk_enc_word_count(255) == 0);
    var sc_out: u8[>..] = [];
    bedrock_packets::subchunk_enc_write_paletted_layer(sc_out, 33, 2);
    assert(sc_out.len == 0);

    // 6. java/waypoints angle_diff_abs & java/chunks record_chunk_batch_received with NaN/±Inf.
    var nan32_b:  u8[>..] = [0x7F, 0xC0, 0x00, 0x00];
    var pinf32_b: u8[>..] = [0x7F, 0x80, 0x00, 0x00];
    var ninf32_b: u8[>..] = [0xFF, 0x80, 0x00, 0x00];
    let nan32, ok_n32 = binary::read_f32be(nan32_b, 0);
    let pinf32, ok_p32 = binary::read_f32be(pinf32_b, 0);
    let ninf32, ok_m32 = binary::read_f32be(ninf32_b, 0);
    assert(ok_n32 && ok_p32 && ok_m32);
    assert(java_proto::angle_diff_abs(nan32, 0.0) == 0.0);
    assert(java_proto::angle_diff_abs(0.0, nan32) == 0.0);
    assert(java_proto::angle_diff_abs(pinf32, 0.0) == 0.0);
    assert(java_proto::angle_diff_abs(0.0, ninf32) == 0.0);
    assert(java_proto::angle_diff_abs(1.0, 1.0) == 0.0);

    java_proto::record_chunk_batch_received(10401, 12.0);
    assert(java_proto::desired_chunks_for_fd(10401, 4) == 12);
    java_proto::record_chunk_batch_received(10401, nan32);
    java_proto::record_chunk_batch_received(10401, pinf32);
    java_proto::record_chunk_batch_received(10401, ninf32);
    assert(java_proto::desired_chunks_for_fd(10401, 4) == 12);
    java_proto::record_chunk_batch_received(10402, nan32);
    assert(java_proto::desired_chunks_for_fd(10402, 7) == 7);

    // 7. skinbridge/mineskin invalid api_key (\r\n) & private/loopback skin_url SSRF rejection.
    assert(skinbridge::mineskin_is_valid_api_key("valid-key_123"));
    assert(!skinbridge::mineskin_is_valid_api_key("bad\r\nX-Injected: 1"));
    assert(!skinbridge::mineskin_is_valid_api_key("bad\nkey"));
    assert(!skinbridge::mineskin_is_valid_api_key("bad\rkey"));
    assert(skinbridge::mineskin_is_valid_skin_url("https://textures.minecraft.net/texture/abc"));
    assert(!skinbridge::mineskin_is_valid_skin_url("http://textures.minecraft.net/texture/abc"));
    assert(!skinbridge::mineskin_is_valid_skin_url("https://127.0.0.1/skin.png"));
    assert(!skinbridge::mineskin_is_valid_skin_url("https://10.0.0.1/skin.png"));
    assert(!skinbridge::mineskin_is_valid_skin_url("https://192.168.1.1/skin.png"));
    assert(!skinbridge::mineskin_is_valid_skin_url("https://169.254.169.254/latest/meta-data/"));
    assert(!skinbridge::mineskin_is_valid_skin_url("https://localhost/skin.png"));
    assert(!skinbridge::mineskin_is_valid_skin_url("https://[::1]/skin.png"));

    // 8. resourcepack/convert unsafe path traversal & JSON escaping; zip non-root manifest rejection.
    assert(resourcepack::is_safe_rel_path("textures/blocks/stone.png"));
    assert(!resourcepack::is_safe_rel_path("../escape.png"));
    assert(!resourcepack::is_safe_rel_path("a/../b.png"));
    assert(!resourcepack::is_safe_rel_path("/abs/path.png"));
    assert(!resourcepack::is_safe_rel_path("C:drive.png"));
    assert(!resourcepack::is_safe_rel_path("win\\path.png"));
    assert(!resourcepack::is_safe_rel_path(""));

    var jesc: u8[>..] = [];
    resourcepack::append_json_escaped("a\"b\\c\nd\re\tf", jesc);
    assert(jesc[..] == "a\\\"b\\\\c\\nd\\re\\tf");

    assert(resourcepack::is_manifest_entry_name("manifest.json"));
    assert(!resourcepack::is_manifest_entry_name("sub/manifest.json"));
    assert(!resourcepack::is_manifest_entry_name("../manifest.json"));
    assert(!resourcepack::is_manifest_entry_name("/manifest.json"));

    var z_sub:  u8[>..]                         = [];
    var ze_sub: resourcepack::ZipEntryMeta[>..] = [];
    assert(resourcepack::write_zip_member(z_sub, ze_sub, "sub/manifest.json", "{}"));
    assert(resourcepack::finish_zip(z_sub, ze_sub));
    var m_out: u8[>..] = [];
    assert(!resourcepack::extract_zip_manifest(z_sub, m_out));

    var z_root:  u8[>..]                         = [];
    var ze_root: resourcepack::ZipEntryMeta[>..] = [];
    assert(resourcepack::write_zip_member(z_root, ze_root, "manifest.json", "{}"));
    assert(resourcepack::finish_zip(z_root, ze_root));
    assert(resourcepack::extract_zip_manifest(z_root, m_out) && m_out[..] == "{}");
}

fn test_wave104b_parity() {
    var nan32_b:  u8[>..] = [0x7F, 0xC0, 0x00, 0x00];
    var pinf32_b: u8[>..] = [0x7F, 0x80, 0x00, 0x00];
    var ninf32_b: u8[>..] = [0xFF, 0x80, 0x00, 0x00];
    let nan32, ok_n32 = binary::read_f32be(nan32_b, 0);
    let pinf32, ok_p32 = binary::read_f32be(pinf32_b, 0);
    let ninf32, ok_m32 = binary::read_f32be(ninf32_b, 0);
    assert(ok_n32 && ok_p32 && ok_m32);

    // FB-1: world/light — Nether (-1) & End (1) chunks leave skylight 0; OOB verify_border_integrity safe;
    // vertical skylight < 15 decays through air (no infinite sky=14 pillar under leaves).
    var cn = chunk::Chunk { dim: world::DIM_NETHER };
    chunk::set_block(cn, 0, 10, 0, blocks::STONE);
    light::recompute_all(cn);
    assert(chunk::get_sky_light_idx(cn, chunk::block_index(0, 20, 0)) == 0);
    chunk::release_sections(cn);

    var ce = chunk::Chunk { dim: world::DIM_END };
    chunk::set_block(ce, 0, 10, 0, blocks::STONE);
    light::recompute_all(ce);
    assert(chunk::get_sky_light_idx(ce, chunk::block_index(0, 20, 0)) == 0);
    chunk::release_sections(ce);

    var co = chunk::Chunk { dim: world::DIM_OVERWORLD };
    let leaves_id = blocks::id_by_name("minecraft:oak_leaves");
    for lx in 16 {
        for lz in 16 {
            chunk::set_block(co, lx as i32, 80, lz as i32, leaves_id);
        }
    }
    light::recompute_all(co);
    assert(chunk::get_sky_light_idx(co, chunk::block_index(8, 79, 8)) < 15);
    assert(chunk::get_sky_light_idx(co, chunk::block_index(8, 60, 8)) == 0);
    chunk::release_sections(co);

    var empty_chunks: chunk::Chunk[>..] = [];
    var bad_grid:     i64[9]            = [99, -1, -1, -1, 0, -1, -1, -1, -1];
    assert(light::verify_border_integrity(empty_chunks, bad_grid));

    // FB-2: crack_support (solid blocks no longer pop), crack_mining (tool-swap scale & NaN), hunger (NaN & starvation), fluid_flow (NaN/Inf).
    assert(!crack::requires_solid_below(blocks::id_by_name("minecraft:bamboo_planks")));
    assert(!crack::requires_solid_below(blocks::id_by_name("minecraft:brown_mushroom_block")));
    assert(!crack::requires_solid_below(blocks::id_by_name("minecraft:dried_kelp_block")));
    assert(!crack::requires_solid_below(blocks::id_by_name("minecraft:flowering_azalea_leaves")));
    assert(!crack::requires_solid_below(blocks::id_by_name("minecraft:lily_pad")));
    assert((crack::crack_flags(blocks::id_by_name("minecraft:grindstone")) & crack::CF_FACE_MOUNTED) == 0);
    assert((crack::crack_flags(blocks::id_by_name("minecraft:lily_pad")) & crack::CF_LILY_PAD) != 0);

    var mt = crack::Tracker {};
    let _ = crack::continue_or_switch_dim(mt, world::DIM_OVERWORLD, 1, 0, 64, 0, 1.0);
    let st_nan, _, _ = crack::advance_stage(mt, 1, nan32);
    assert(st_nan >= 0);
    let _, _, done_fast = crack::advance_stage(mt, 1, 0.5);
    assert(!done_fast);
    let _ = crack::continue_or_switch_dim(mt, world::DIM_OVERWORLD, 1, 0, 64, 0, 10.0);
    let _, _, done_slow = crack::advance_stage(mt, 1, 0.1);
    assert(!done_slow);

    var hs = hunger::HungerState { food: 20, saturation: 5.0, exhaustion: 1.0 };
    hunger::add_exhaustion(hs, nan32);
    hunger::add_exhaustion(hs, -5.0);
    assert(hs.exhaustion == 1.0);
    var starve = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0, tick_timer: 79 };
    let sres = hunger::tick(starve, 10.0, 20.0, 2);
    assert(sres.health_delta == -1.0 && sres.changed);

    var w_ray = world::World {};
    let _, _, _, _, hit_nan = fluid::raycast_source_dim(w_ray, world::DIM_OVERWORLD, 0.0, 64.0, 0.0, 0.0, 0.0, nan32);
    let _, _, _, _, hit_inf = fluid::raycast_source_dim(w_ray, world::DIM_OVERWORLD, 0.0, 64.0, 0.0, 0.0, 0.0, pinf32);
    assert(!hit_nan && !hit_inf);

    // FB-3: chunk_sections release_sections resets uniform tags; scan_down clamping resets top_dy=15; convert truncated body; fire_tick biome.
    var cu = chunk::Chunk { dim: world::DIM_OVERWORLD };
    chunk::set_block(cu, 0, 0, 0, blocks::STONE);
    chunk::release_sections(cu);
    assert(chunk::get_block(cu, 0, 0, 0) == blocks::AIR);

    var cs = chunk::Chunk { dim: world::DIM_OVERWORLD };
    chunk::set_block(cs, 3, chunk::MAX_Y, 4, blocks::STONE);
    let surf_y, _ = chunk::scan_down_world_surface(cs, 3, 4, chunk::MAX_Y + 50);
    assert(surf_y == chunk::MAX_Y);
    let mb_y, _ = chunk::scan_down_motion_blocking(cs, 3, 4, chunk::MAX_Y + 50);
    assert(mb_y == chunk::MAX_Y);
    chunk::release_sections(cs);

    var bad_mca: u8[>..] = [];
    for _ in 8192 { bad_mca.push(0); }
    // sector offset 2, count 1, but file only has 2 sectors -> must fail closed.
    bad_mca[2] = 2;
    bad_mca[3] = 1;
    var raw_out: u8[>..] = [];
    var err_out: u8[>..] = [];
    assert(!worldconvert::decompress_anvil_body(bad_mca, 0, 0, raw_out, err_out));
    assert(fire::is_dry_biome_name("minecraft:the_end"));
    assert(!fire::is_dry_biome_name("minecraft:frozen_lavender_plains"));

    // FB-4: interact negative daytime floor-mod.
    assert(interact::can_sleep_in_overworld(-6000, weather::Phase.Clear));
    assert(!interact::can_sleep_in_overworld(-18000, weather::Phase.Clear));

    // FB-5: persistence overflow-safe i64 parse, i64::MIN, tickets chebyshev_dist.
    let v_min, st_min = persistence::extract_json_i64_checked("{\"seed\":-9223372036854775808}", "seed");
    assert(st_min == persistence::META_JSON_OK && v_min == ((-9223372036854775807) - 1));
    let _, st_ovf = persistence::extract_json_i64_checked("{\"dataVersion\":99999999999999999999}", "dataVersion");
    assert(st_ovf == persistence::META_JSON_OVERFLOW_POS);
    let cd = persistence::chebyshev_dist(2147483647, 0, -2147483647, 0);
    assert(cd == 4294967294);

    // FB-6: redstone piston destroyable/immovable narrowing, per-dim Y bounds, pressure plate overflow.
    assert(!redstone::is_destroyable_by_piston(blocks::id_by_name("minecraft:crimson_stem")));
    assert(!redstone::is_destroyable_by_piston(blocks::id_by_name("minecraft:tube_coral_block")));
    assert(!redstone::is_destroyable_by_piston(blocks::id_by_name("minecraft:red_mushroom_block")));
    assert(redstone::is_immovable_by_piston(blocks::id_by_name("minecraft:oak_sign")));
    assert(redstone::is_immovable_by_piston(blocks::id_by_name("minecraft:white_banner")));
    assert(redstone::piston_y_in_bounds(world::DIM_NETHER, 255));
    assert(!redstone::piston_y_in_bounds(world::DIM_NETHER, 256));
    assert(redstone::piston_y_in_bounds(world::DIM_END, 255));
    assert(!redstone::piston_y_in_bounds(world::DIM_END, 256));
    let hpp = blocks::id_by_name("minecraft:heavy_weighted_pressure_plate");
    assert(redstone::pressure_plate_signal(hpp, 2147483647, true) == 15);

    // FB-7: worldgen spline NaN/n==1/0*Inf, density DF_DIV 0 & OOB, features AIR!=log & OOB, nether_end y>=128 AIR.
    var sa = worldgen::SplineArena {};
    let sc0 = worldgen::spline_add_constant(sa, 3.5);
    var slocs: f32[1] = [0.0];
    var svals: i32[1] = [sc0];
    var sderv: f32[1] = [0.0];
    let sm1 = worldgen::spline_add_multipoint(sa, 0, slocs[..], svals[..], sderv[..]);
    var c_nan:  f32[1] = [nan32];
    var c_inf:  f32[1] = [pinf32];
    var c_ninf: f32[1] = [ninf32];
    assert(worldgen::spline_eval(sa, sm1, c_nan[..]) == 3.5);
    assert(worldgen::spline_eval(sa, sm1, c_inf[..]) == 3.5);
    assert(worldgen::spline_eval(sa, sm1, c_ninf[..]) == 3.5);

    var dg = worldgen::DensityGraph {};
    let d1 = worldgen::df_constant(dg, 5.0);
    let d0 = worldgen::df_constant(dg, 0.0);
    let dd = worldgen::df_div(dg, d1, d0);
    let dval = worldgen::df_sample(dg, dd, 0, 0, 0);
    assert(dval == dval);
    assert(worldgen::df_sample(dg, 9999, 0, 0, 0) == 0.0);

    assert(!worldgen::is_log_state(blocks::AIR));
    var cf = chunk::Chunk { dim: world::DIM_OVERWORLD };
    assert(!worldgen::is_valid_aquatic_flora_spot(cf, -1, 60, 0));
    assert(!worldgen::is_valid_aquatic_flora_spot(cf, 16, 60, 0));
    assert(worldgen::nether_default_block_for_y(128) == blocks::AIR);

    // FB-9: structures floor_div_i32 b<=0, frequency_passes_legacy_type_1 NaN/<=0, bbox_intersects_chunk i64.
    assert(worldgen::floor_div_i32(10, 0) == 0);
    assert(worldgen::floor_div_i32(10, -3) == 0);
    assert(!worldgen::frequency_passes_legacy_type_1(42, 0, 0, 0.0));
    assert(!worldgen::frequency_passes_legacy_type_1(42, 0, 0, -0.5));
    assert(!worldgen::frequency_passes_legacy_type_1(42, 0, 0, nan32));
    assert(worldgen::frequency_passes_legacy_type_1(42, 0, 0, 1.0));
    let bb = worldgen::StructureBoundingBox { min_x: 0, min_y: 0, min_z: 0, max_x: 15, max_y: 15, max_z: 15 };
    assert(!worldgen::bbox_intersects_chunk(bb, 200000000, 0));

    // FB-10: randomticks is_flammable tightened (no stone/copper slab, nether_brick_fence, crimson/warped, moss_block);
    // world/support can_survive_dim keeps already-placed lily_pad alive.
    assert(!randomticks::is_flammable("minecraft:stone_slab"));
    assert(!randomticks::is_flammable("minecraft:cut_copper_slab"));
    assert(!randomticks::is_flammable("minecraft:nether_brick_fence"));
    assert(!randomticks::is_flammable("minecraft:crimson_planks"));
    assert(!randomticks::is_flammable("minecraft:warped_fence"));
    assert(!randomticks::is_flammable("minecraft:moss_block"));
    assert(randomticks::is_flammable("minecraft:oak_slab"));
    assert(randomticks::is_flammable("minecraft:oak_planks"));

    var ws = world::World {};
    let water_id = blocks::WATER;
    let lily_id = blocks::id_by_name("minecraft:lily_pad");
    world::set_block_dim(ws, world::DIM_OVERWORLD, 0, 62, 0, water_id);
    world::set_block_dim(ws, world::DIM_OVERWORLD, 0, 63, 0, lily_id);
    assert(world::can_survive_dim(ws, world::DIM_OVERWORLD, 0, 63, 0, lily_id));
    for i in ws.chunks.len { chunk::release_sections(ws.chunks[i]); }

    // FB-11: weather_time floor-mod, weather NaN clamp/step, world/blocks sky below MIN_Y==0 & Nether spawn cap < 127.
    assert(weather::time_of_day(-1) == 23999);
    assert(weather::moon_phase_name(-1) == "waxing_gibbous");
    assert(weather::clamp_unit_f32(nan32) == 0.0);
    let sw = weather::step_weather_level(nan32, 0.5);
    assert(sw == sw && sw >= 0.0 && sw <= 1.0);

    var wb = world::World {};
    world::set_block_dim(wb, world::DIM_OVERWORLD, 0, 0, 0, blocks::STONE);
    assert(world::get_sky_light_if_loaded(wb, 0, chunk::MIN_Y - 1, 0) == 0);
    let n_lo, n_hi = world::spawn_ground_bounds_dim(world::DIM_NETHER);
    assert(n_lo == 0 && n_hi <= 124);
    for i in wb.chunks.len { chunk::release_sections(wb.chunks[i]); }
}

fn test_wave104c_parity() {
    let nan32: f32 = 0.0 / 0.0;
    let inf32: f32 = 1.0 / 0.0;
    let nan64: f64 = 0.0 / 0.0;
    let inf64: f64 = 1.0 / 0.0;

    // FC-1: pick_block_in_reach & potion_slot_from_item protocol potion_id decoding.
    var p_surv = player::Player { x: 0.0, y: 64.0, z: 0.0, gamemode: 0, alive: true, health: 20.0 };
    assert(java_proto::pick_block_in_reach(p_surv, 0, 65, 3));
    assert(!java_proto::pick_block_in_reach(p_surv, 0, 65, 10));
    p_surv.x = nan64;
    assert(!java_proto::pick_block_in_reach(p_surv, 0, 65, 0));

    let pid_sample: i16 = 5;
    let exp_ps = container::potion_slot_from_protocol_id(pid_sample);
    let sp_id = item::id_by_name("minecraft:splash_potion");
    let got_ps = java_proto::potion_slot_from_item(item::ItemStack { item_id: sp_id, count: 1, potion_id: pid_sample });
    assert(got_ps.kind == exp_ps.kind && got_ps.is_splash && !got_ps.is_lingering);
    let stone_ps = java_proto::potion_slot_from_item(item::ItemStack { item_id: item::id_by_name("minecraft:stone"), count: 1, potion_id: -1 });
    assert(stone_ps.kind == container::PotionKind.Empty);
    let bottle_ps = java_proto::potion_slot_from_item(item::ItemStack { item_id: item::id_by_name("minecraft:glass_bottle"), count: 1, potion_id: -1 });
    assert(bottle_ps.kind == container::PotionKind.GlassBottle);

    // FC-2: Java coords/rot/teleport validation & RFC 8259 SLP JSON escaping.
    assert(java_proto::is_valid_java_coords(0.0, 64.0, 0.0));
    assert(!java_proto::is_valid_java_coords(nan64, 64.0, 0.0));
    assert(!java_proto::is_valid_java_coords(inf64, 64.0, 0.0));
    assert(!java_proto::is_valid_java_coords(40000000.0, 64.0, 0.0));
    assert(java_proto::is_valid_java_rot(0.0, 0.0));
    assert(!java_proto::is_valid_java_rot(nan32, 0.0));
    assert(!java_proto::is_valid_java_rot(0.0, inf32));
    assert(java_proto::is_known_java_teleport_id(1));
    assert(java_proto::is_known_java_teleport_id(999));
    assert(!java_proto::is_known_java_teleport_id(42));
    var slp_esc: u8[>..] = [];
    java_proto::append_slp_json_escaped("A\"B\\C\n", slp_esc);
    assert(
        slp_esc.len == 9 && slp_esc[0] == 'A' && slp_esc[1] == '\\' && slp_esc[2] == '"'
        && slp_esc[3] == 'B' && slp_esc[4] == '\\' && slp_esc[5] == '\\'
        && slp_esc[6] == 'C' && slp_esc[7] == '\\' && slp_esc[8] == 'n',
    );

    // FC-3: deg_to_angle NaN/Inf/wrap, sound_coord_to_i32 saturation, creative slot & move_pos bounds.
    assert(java_packets::deg_to_angle(nan32) == 0);
    assert(java_packets::deg_to_angle(inf32) == 0);
    assert(java_packets::deg_to_angle(0.0) == 0);
    assert(java_packets::deg_to_angle(180.0) == 128);
    assert(java_packets::deg_to_angle(-90.0) == 192);
    assert(java_packets::deg_to_angle(720.0) == 0);
    assert(java_packets::sound_coord_to_i32(nan64) == 0);
    assert(java_packets::sound_coord_to_i32(inf64) == 0);
    assert(java_packets::sound_coord_to_i32(10.0) == 80);
    assert(java_packets::sound_coord_to_i32(1000000000.0) == 2147483647);
    assert(java_packets::sound_coord_to_i32(-1000000000.0) == -2147483648);

    var cs_bad_cnt: u8[>..] = [0, 36];
    codec::write_i32(cs_bad_cnt, 100);
    codec::write_i32(cs_bad_cnt, 1);
    let _, _, _, cs_ok_cnt = java_packets::decode_set_creative_slot(cs_bad_cnt);
    assert(!cs_ok_cnt);

    var cs_bad_id: u8[>..] = [0, 36];
    codec::write_i32(cs_bad_id, 1);
    codec::write_i32(cs_bad_id, 0);
    let _, _, _, cs_ok_id = java_packets::decode_set_creative_slot(cs_bad_id);
    assert(!cs_ok_id);

    var cs_good: u8[>..] = [0, 36];
    codec::write_i32(cs_good, 64);
    codec::write_i32(cs_good, 1);
    let g_slot, g_id, g_cnt, cs_ok_good = java_packets::decode_set_creative_slot(cs_good);
    assert(cs_ok_good && g_slot == 36 && g_id == 1 && g_cnt == 64);

    // 25-byte move_pos payload with IEEE-754 quiet NaN in big-endian x.
    var mv_nan: u8[>..] = [0x7F, 0xF8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1];
    let _, _, _, _, mv_ok = java_packets::decode_move_pos(mv_nan);
    assert(!mv_ok);

    // FC-4: resourcepack UUID & URL validation on register_pack.
    var rp_reg = resourcepack::Registry {};
    let rp_data: u8[>..] = [0x50, 0x4B, 0x05, 0x06];
    resourcepack::register_pack(rp_reg, "not-a-uuid", "1.0.0", "", "", rp_data, false);
    assert(rp_reg.packs.len == 0);
    resourcepack::register_pack(rp_reg, "11111111-2222-3333-4444-555555555555", "1.0.0", "javascript:alert(1)", "", rp_data, false);
    assert(rp_reg.packs.len == 0);
    resourcepack::register_pack(rp_reg, "11111111-2222-3333-4444-555555555555", "1.0.0", "", "", rp_data, false);
    assert(rp_reg.packs.len == 1);

    // FC-5: Bedrock XP attribute NaN/clamp & SNBT f32 overflow / zero orphan nodes in typed arrays.
    var xp_pkt: u8[>..] = [];
    bedrock_packets::encode_update_xp_attributes(xp_pkt, 1, 5, nan32, 10);
    assert(xp_pkt.len > 0);
    var snbt_doc = nbt::NbtDoc {};
    var snbt_err: u8[>..] = [];
    let _, ov_ok = nbt::parse_snbt("1e50f", snbt_doc, snbt_err);
    assert(!ov_ok);
    var snbt_doc2 = nbt::NbtDoc {};
    snbt_err.clear();
    let _, arr_ok = nbt::parse_snbt("[I;1,2,3,4,5]", snbt_doc2, snbt_err);
    assert(arr_ok && snbt_doc2.nodes.len <= 2);

    // FC-6: comparator table no-evict + dormant slot reuse, wire dot direction, boss bar ratio, candle_cake fire_charge, sky light below MIN_Y.
    redstone::g_comparators.clear();
    for i in 128 {
        redstone::set_comparator_output(99, i as i32, 0, 0, 7);
    }
    redstone::set_comparator_output(99, 200, 0, 0, 12);
    assert(redstone::get_comparator_output(99, 0, 0, 0) == 7);
    assert(redstone::get_comparator_output(99, 200, 0, 0) == 0);
    redstone::set_comparator_output(99, 5, 0, 0, 0);
    redstone::set_comparator_output(99, 201, 0, 0, 11);
    assert(redstone::get_comparator_output(99, 201, 0, 0) == 11);
    redstone::g_comparators.clear();

    let dot_wire = blocks::id_by_name("minecraft:redstone_wire");
    assert(redstone::wire_points_to(dot_wire, redstone::DIR_DOWN));
    assert(!redstone::wire_points_to(dot_wire, redstone::DIR_NORTH));
    assert(!redstone::wire_points_to(dot_wire, redstone::DIR_EAST));

    var wt = world::World {};
    world::set_block_dim(wt, world::DIM_OVERWORLD, 10, 64, 10, blocks::id_by_name("minecraft:tnt"));
    let ew_wire_raw = blocks::id_by_state_str("minecraft:redstone_wire[east=side,north=none,power=15,south=none,west=side]");
    assert(ew_wire_raw >= 0);
    world::set_block_dim(wt, world::DIM_OVERWORLD, 10, 64, 11, ew_wire_raw as u16);
    assert(!redstone::check_tnt_redstone_ignition_dim(wt, world::DIM_OVERWORLD, 10, 64, 10).ignited);
    let ns_wire_raw = blocks::id_by_state_str("minecraft:redstone_wire[east=none,north=side,power=15,south=side,west=none]");
    assert(ns_wire_raw >= 0);
    world::set_block_dim(wt, world::DIM_OVERWORLD, 10, 64, 11, ns_wire_raw as u16);
    assert(redstone::check_tnt_redstone_ignition_dim(wt, world::DIM_OVERWORLD, 10, 64, 10).ignited);

    let cc_id = blocks::id_by_name("minecraft:candle_cake");
    let fc_item = item::id_by_name("minecraft:fire_charge");
    let fas_item = item::id_by_name("minecraft:flint_and_steel");
    world::set_block_dim(wt, world::DIM_OVERWORLD, 0, 64, 0, cc_id);
    let r_fc = interact::interact_functional_blocks_part1(
        wt, world::DIM_OVERWORLD, 0, 64, 0, cc_id, "minecraft:candle_cake", fc_item, "minecraft:fire_charge", 20, false, true,
    );
    assert(r_fc.handled && r_fc.block_changed && r_fc.consume_held);
    world::set_block_dim(wt, world::DIM_OVERWORLD, 0, 64, 1, cc_id);
    let r_fas = interact::interact_functional_blocks_part1(
        wt, world::DIM_OVERWORLD, 0, 64, 1, cc_id, "minecraft:candle_cake", fas_item, "minecraft:flint_and_steel", 20, false, true,
    );
    assert(r_fas.handled && r_fas.block_changed && !r_fas.consume_held);

    assert(world::get_sky_light_if_loaded_dim(wt, world::DIM_OVERWORLD, 0, chunk::MIN_Y - 1, 0) == 0);
    assert(world::get_sky_light_if_loaded_dim(wt, world::DIM_OVERWORLD, 0, chunk::MAX_Y + 1, 0) == 15);
    for i in wt.chunks.len { chunk::release_sections(wt.chunks[i]); }

    assert(server::clamp_unit_ratio(nan32) == 0.0);
    assert(server::clamp_unit_ratio(2.5) == 1.0);
    assert(server::clamp_unit_ratio(-1.0) == 0.0);
    assert(server::safe_boss_ratio(nan32, 100.0) == 0.0);
    assert(server::safe_boss_ratio(50.0, 0.0) == 0.0);
    assert(server::safe_boss_ratio(150.0, 100.0) == 1.0);
    assert(server::safe_boss_ratio(25.0, 100.0) == 0.25);
}

fn test_wave104d_parity() {
    // FD-1: Bedrock MobEffect protocol mapping & raw tick duration (Protocol 2225 expects ticks, not seconds).
    assert(player::EFFECT_DURATION_INFINITE == -1);
    assert(crossplay::java_effect_to_bedrock(player::effect_protocol_id(1)) == 1);
    assert(crossplay::java_effect_to_bedrock(27) == 27);
    assert(crossplay::java_effect_to_bedrock(28) == 26);
    assert(crossplay::java_effect_to_bedrock(30) == 28);
    assert(crossplay::java_effect_to_bedrock(32) == 30);
    assert(crossplay::java_effect_to_bedrock(23) == 0);
    assert(crossplay::java_effect_to_bedrock(29) == 0);
    var me_pkt_ticks: u8[>..] = [];
    bedrock_packets::encode_mob_effect(me_pkt_ticks, 1, 1, 1, 0, true, 600, 10);
    var me_pkt_sec: u8[>..] = [];
    bedrock_packets::encode_mob_effect(me_pkt_sec, 1, 1, 1, 0, true, 30, 10);
    assert(me_pkt_ticks.len > 0 && me_pkt_ticks.len != me_pkt_sec.len);
    var me_pkt_inf: u8[>..] = [];
    bedrock_packets::encode_mob_effect(me_pkt_inf, 1, 1, 1, 0, false, player::EFFECT_DURATION_INFINITE, 10);
    assert(me_pkt_inf.len > 0);

    // FD-2: Java pending_teleport_id initialized cleanly & snapback ID matches wire contract.
    assert(java_proto::TP_ID_SNAPBACK == 999);
    var jconn = java_proto::JavaConn {};
    assert(jconn.pending_teleport_id == 0);

    // FD-3: Per-dimension Java Y bounds (Overworld -64..319, Nether 0..127, End 0..255).
    assert(!java_proto::java_dim_y_in_bounds(world::DIM_OVERWORLD, -65));
    assert(java_proto::java_dim_y_in_bounds(world::DIM_OVERWORLD, -64));
    assert(java_proto::java_dim_y_in_bounds(world::DIM_OVERWORLD, 319));
    assert(!java_proto::java_dim_y_in_bounds(world::DIM_OVERWORLD, 320));
    assert(!java_proto::java_dim_y_in_bounds(world::DIM_NETHER, -1));
    assert(java_proto::java_dim_y_in_bounds(world::DIM_NETHER, 0));
    assert(java_proto::java_dim_y_in_bounds(world::DIM_NETHER, 127));
    assert(!java_proto::java_dim_y_in_bounds(world::DIM_NETHER, 128));
    assert(!java_proto::java_dim_y_in_bounds(world::DIM_END, -1));
    assert(java_proto::java_dim_y_in_bounds(world::DIM_END, 0));
    assert(java_proto::java_dim_y_in_bounds(world::DIM_END, 255));
    assert(!java_proto::java_dim_y_in_bounds(world::DIM_END, 256));

    // FD-3: Advancement NBT string prefix clamps payload length to u16 max (65535).
    var big_s: u8[>..] = [];
    for _ in 66000 { big_s.push('a'); }
    var adv_big: u8[>..] = [];
    java_packets::adv_write_nbt_string(adv_big, big_s);
    assert(adv_big.len == 65538);
    assert(adv_big[0] == nbt::TAG_STRING && adv_big[1] == 0xFF && adv_big[2] == 0xFF);
    var adv_small: u8[>..] = [];
    java_packets::adv_write_nbt_string(adv_small, "ok");
    assert(adv_small.len == 5 && adv_small[0] == nbt::TAG_STRING && adv_small[1] == 0 && adv_small[2] == 2);

    // FD-3: Vanilla 26.3 FireBlock.bootStrap(): moss_block non-flammable, moss_carpet (60, 100), pale_moss_block (5, 100).
    let f_moss_block = fire::flammability_of(blocks::id_by_name("minecraft:moss_block"));
    assert(f_moss_block.encouragement == 0 && f_moss_block.flammability == 0);
    let f_moss_carpet = fire::flammability_of(blocks::id_by_name("minecraft:moss_carpet"));
    assert(f_moss_carpet.encouragement == 60 && f_moss_carpet.flammability == 100);
    let f_pale_moss = fire::flammability_of(blocks::id_by_name("minecraft:pale_moss_block"));
    assert(f_pale_moss.encouragement == 5 && f_pale_moss.flammability == 100);
}

fn test_wave104e_parity() {
    var nan32_b:  u8[>..] = [0x7F, 0xC0, 0x00, 0x00];
    var pinf32_b: u8[>..] = [0x7F, 0x80, 0x00, 0x00];
    var ninf32_b: u8[>..] = [0xFF, 0x80, 0x00, 0x00];
    let nan32, ok_n32 = binary::read_f32be(nan32_b, 0);
    let pinf32, ok_p32 = binary::read_f32be(pinf32_b, 0);
    let ninf32, ok_m32 = binary::read_f32be(ninf32_b, 0);
    assert(ok_n32 && ok_p32 && ok_m32);

    var nan64_b:  u8[>..] = [0x7F, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    var pinf64_b: u8[>..] = [0x7F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    var ninf64_b: u8[>..] = [0xFF, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    let nan64, ok_n64 = binary::read_f64be(nan64_b, 0);
    let pinf64, ok_p64 = binary::read_f64be(pinf64_b, 0);
    let ninf64, ok_m64 = binary::read_f64be(ninf64_b, 0);
    assert(ok_n64 && ok_p64 && ok_m64);

    // FE-01: Bossbar health clamping, Bedrock UpdateStyle (7), and 64-slot cache reuse.
    assert(crossplay::clamp_boss_health(nan32) == 0.0);
    assert(crossplay::clamp_boss_health(pinf32) == 0.0);
    assert(crossplay::clamp_boss_health(ninf32) == 0.0);
    assert(crossplay::clamp_boss_health(-0.25) == 0.0);
    assert(crossplay::clamp_boss_health(1.5) == 1.0);
    assert(crossplay::clamp_boss_health(0.5) == 0.5);
    assert(crossplay::BOSS_EVENT_UPDATE_STYLE == 7);

    crossplay::reset_bossbar_sync_cache();
    for i in 64 {
        var u: u8[16] = [0; 16];
        u[0] = i as u8;
        u[1] = 0xE1;
        crossplay::upsert_bossbar_sync(u, "Boss", 0.5, 0, 0, 0);
    }
    assert(crossplay::g_bossbar_sync_cache.len == crossplay::BOSS_SYNC_MAX_ENTRIES);
    var u65: u8[16] = [0; 16];
    u65[0] = 64;
    u65[1] = 0xE1;
    crossplay::upsert_bossbar_sync(u65, "Boss65", 0.75, 1, 0, 0);
    assert(crossplay::find_bossbar_sync_idx(u65) == -1);
    assert(crossplay::g_bossbar_sync_cache.len == 64);
    var u10: u8[16] = [0; 16];
    u10[0] = 10;
    u10[1] = 0xE1;
    crossplay::mark_bossbar_sync_removed(u10);
    crossplay::upsert_bossbar_sync(u65, "Boss65", 0.75, 1, 0, 0);
    assert(crossplay::find_bossbar_sync_idx(u65) == 10);
    assert(crossplay::find_bossbar_sync_idx(u10) == -1);
    assert(crossplay::g_bossbar_sync_cache.len == 64);
    crossplay::reset_bossbar_sync_cache();

    // FE-01: Scoreboard no duplicate CREATE(0) & untruncated objective names > 32 bytes.
    crossplay::reset_scoreboard_sync_cache();
    let obj_a = "wave104e_very_long_scoreboard_prefix_alpha_45";
    let obj_b = "wave104e_very_long_scoreboard_prefix_bravo_45";
    assert(obj_a.len > 32 && obj_b.len > 32);
    assert(!crossplay::cui_is_objective_created(obj_a));
    assert(!crossplay::cui_is_objective_created(obj_b));
    var sb_jsrv = java_proto::Server {};
    var sb_bsrv = bedrock_proto::Server {};
    crossplay::broadcast_scoreboard_objective(sb_jsrv, sb_bsrv, obj_a, "Alpha", 1, 0);
    assert(crossplay::cui_is_objective_created(obj_a));
    assert(!crossplay::cui_is_objective_created(obj_b));
    let count_after_first = crossplay::g_cui_created_objs.len;
    crossplay::broadcast_scoreboard_objective(sb_jsrv, sb_bsrv, obj_a, "Alpha2", 1, 0);
    assert(crossplay::g_cui_created_objs.len == count_after_first);
    crossplay::cui_mark_created_obj(obj_b);
    assert(crossplay::cui_is_objective_created(obj_b));
    crossplay::cui_unmark_created_obj(obj_a);
    assert(!crossplay::cui_is_objective_created(obj_a));
    assert(crossplay::cui_is_objective_created(obj_b));
    crossplay::reset_scoreboard_sync_cache();

    // FE-03: Crossplay falling_java_eid, daytime wrap, tick rate sanitize, furnace visual transition.
    assert(crossplay::falling_java_eid(70000) == 70000);
    assert(crossplay::falling_java_eid(0) == 1);
    assert(crossplay::falling_java_eid(2147483647) == 2147483647);
    assert(crossplay::falling_java_eid(2147483648) == 1);
    assert(crossplay::falling_java_eid(2147483650) == 3);
    assert(crossplay::falling_java_eid(-1) > 0);
    assert(crossplay::daytime_to_bedrock_i32(-1) == 23999);
    assert(crossplay::daytime_to_bedrock_i32(5000000000) == 8000);
    assert(crossplay::daytime_to_bedrock_i32(0) == 0);
    assert(crossplay::daytime_to_bedrock_i32(24000) == 0);
    assert(crossplay::sanitize_tick_rate(0.0) == 20.0);
    assert(crossplay::sanitize_tick_rate(-5.0) == 20.0);
    assert(crossplay::sanitize_tick_rate(nan32) == 20.0);
    assert(crossplay::sanitize_tick_rate(pinf32) == 20.0);
    assert(crossplay::sanitize_tick_rate(10.0) == 10.0);
    let fn_unlit, fn_chg1 = crossplay::furnace_next_visual_state(-5, blocks::FURNACE_LIT);
    assert(fn_chg1 && fn_unlit == blocks::FURNACE_LIT + 1);
    let fn_lit, fn_chg2 = crossplay::furnace_next_visual_state(10, blocks::FURNACE_LIT + 1);
    assert(fn_chg2 && fn_lit == blocks::FURNACE_LIT);
    let _, fn_chg3 = crossplay::furnace_next_visual_state(-5, blocks::FURNACE_LIT + 1);
    assert(!fn_chg3);

    // FE-04..06: Bedrock dim Y bounds, face offset overflow guard, break elapsed rescale, subchunk helpers.
    assert(bedrock_proto::bedrock_dim_min_y(world::DIM_OVERWORLD) == -64);
    assert(bedrock_proto::bedrock_dim_max_y(world::DIM_OVERWORLD) == 319);
    assert(bedrock_proto::bedrock_dim_min_y(world::DIM_NETHER) == 0);
    assert(bedrock_proto::bedrock_dim_max_y(world::DIM_NETHER) == 127);
    assert(bedrock_proto::bedrock_dim_min_y(world::DIM_END) == 0);
    assert(bedrock_proto::bedrock_dim_max_y(world::DIM_END) == 255);
    let _, _, _, off_ovf = bedrock_proto::try_offset_block_by_face(2147483647, 64, 0, 5);
    assert(!off_ovf);
    let ox, oy, oz, off_ok = bedrock_proto::try_offset_block_by_face(10, 64, -3, 5);
    assert(off_ok && ox == 11 && oy == 64 && oz == -3);
    assert(bedrock_proto::bbrk_rescale_elapsed(100000, 100000, 50000) == 200000);
    assert(bedrock_proto::bbrk_rescale_elapsed(10, 0, 50) == 0);
    assert(bedrock_proto::bbrk_rescale_elapsed(10, 50, 0) == 0);
    let wd_ow, ok_ow = bedrock_proto::subchunk_wire_dim_to_world_dim(bedrock_packets::BEDROCK_DIM_OVERWORLD);
    let wd_ne, ok_ne = bedrock_proto::subchunk_wire_dim_to_world_dim(bedrock_packets::BEDROCK_DIM_NETHER);
    let wd_en, ok_en = bedrock_proto::subchunk_wire_dim_to_world_dim(bedrock_packets::BEDROCK_DIM_END);
    let _, ok_bad_dim = bedrock_proto::subchunk_wire_dim_to_world_dim(99);
    assert(ok_ow && wd_ow == world::DIM_OVERWORLD);
    assert(ok_ne && wd_ne == world::DIM_NETHER);
    assert(ok_en && wd_en == world::DIM_END);
    assert(!ok_bad_dim);
    let smin_ow, smax_ow = bedrock_proto::subchunk_section_bounds(world::DIM_OVERWORLD);
    let smin_ne, smax_ne = bedrock_proto::subchunk_section_bounds(world::DIM_NETHER);
    let smin_en, smax_en = bedrock_proto::subchunk_section_bounds(world::DIM_END);
    assert(smin_ow == 0 && smax_ow == chunk::SECTIONS);
    assert(smin_ne == 4 && smax_ne == 12);
    assert(smin_en == 4 && smax_en == 20);

    // FE-09..10: Unconnected ping rate limit (8/s), retx_store reset on seq==0, portal coord & view_dist clamp.
    let ping_base_ns: i64 = 9000000000000;
    for _ in 8 {
        assert(bedrock_proto::allow_unconnected_ping("198.51.100.104", ping_base_ns));
    }
    assert(!bedrock_proto::allow_unconnected_ping("198.51.100.104", ping_base_ns + 500000000));
    assert(bedrock_proto::allow_unconnected_ping("198.51.100.104", ping_base_ns + 1000000000));

    let pidx_rx: i64 = 31;
    bedrock_proto::ensure_peer_buffers(pidx_rx);
    bedrock_proto::reset_peer_retx(pidx_rx);
    bedrock_proto::reset_retx_window(pidx_rx);
    var rx_frame: u8[>..] = [0xAA, 0xBB];
    bedrock_proto::retx_store(pidx_rx, 0, rx_frame);
    bedrock_proto::retx_store(pidx_rx, 1, rx_frame);
    bedrock_proto::retx_store(pidx_rx, 2, rx_frame);
    assert(bedrock_proto::retx_in_flight(pidx_rx) == 3);
    bedrock_proto::reset_peer_retx(pidx_rx);
    bedrock_proto::retx_store(pidx_rx, 0, rx_frame);
    assert(bedrock_proto::retx_in_flight(pidx_rx) == 1);
    bedrock_proto::reset_peer_retx(pidx_rx);
    bedrock_proto::retx_store(pidx_rx, 0, rx_frame);
    assert(bedrock_proto::retx_in_flight(pidx_rx) == 1);
    bedrock_proto::reset_peer_retx(pidx_rx);
    bedrock_proto::reset_retx_window(pidx_rx);

    assert(bedrock_proto::clamp_portal_coord(nan64) == 0.0);
    assert(bedrock_proto::clamp_portal_coord(pinf64) == 0.0);
    assert(bedrock_proto::clamp_portal_coord(ninf64) == 0.0);
    assert(bedrock_proto::clamp_portal_coord(123.5) == 123.5);
    assert(bedrock_proto::bmv_clamp_view_dist(0) == 2);
    assert(bedrock_proto::bmv_clamp_view_dist(32) == 10);
    assert(bedrock_proto::bmv_clamp_view_dist(6) == 6);
}

var g_w104f_dp_rt = plugin::DatapackRuntime {};

fn test_wave104f_parity() {
    var nan64_b:  u8[>..] = [0x7F, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    var pinf64_b: u8[>..] = [0x7F, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    var ninf64_b: u8[>..] = [0xFF, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    let nan64, ok_n64 = binary::read_f64be(nan64_b, 0);
    let pinf64, ok_p64 = binary::read_f64be(pinf64_b, 0);
    let ninf64, ok_m64 = binary::read_f64be(ninf64_b, 0);
    assert(ok_n64 && ok_p64 && ok_m64);

    // FF-02: mob::wrap_degrees O(1) NaN/Inf/large wrap (-180, 180] and mob::java_mob_cap i64 guard.
    assert(mob::wrap_degrees(nan64) == 0.0);
    assert(mob::wrap_degrees(pinf64) == 0.0);
    assert(mob::wrap_degrees(ninf64) == 0.0);
    assert(mob::wrap_degrees(360.0) == 0.0);
    assert(mob::wrap_degrees(-180.0) == 180.0);
    assert(mob::wrap_degrees(180.0) == 180.0);
    assert(mob::wrap_degrees(360000000045.0) == 45.0);
    assert(mob::wrap_degrees(-360000000045.0) == -45.0);

    assert(mob::java_mob_cap(0, 289) == 0);
    assert(mob::java_mob_cap(-70, 289) == 0);
    assert(mob::java_mob_cap(70, 0) == 0);
    assert(mob::java_mob_cap(70, -10) == 0);
    assert(mob::java_mob_cap(70, 289) == 70);
    assert(mob::java_mob_cap(1000000, 289000) == 1000000000);

    // FF-07: command::wrap_degrees_180 O(1) NaN/Inf/large wrap [-180, 180).
    assert(command::wrap_degrees_180(nan64) == 0.0);
    assert(command::wrap_degrees_180(pinf64) == 0.0);
    assert(command::wrap_degrees_180(ninf64) == 0.0);
    assert(command::wrap_degrees_180(180.0) == -180.0);
    assert(command::wrap_degrees_180(-180.0) == -180.0);
    assert(command::wrap_degrees_180(540.0) == -180.0);
    assert(command::wrap_degrees_180(360000000045.0) == 45.0);
    assert(command::wrap_degrees_180(-360000000045.0) == -45.0);

    // FF-05: experience MAX_LEVEL_I32 / state_from_total_xp i64 safety and enchant::java_random_next_int.
    assert(experience::MAX_LEVEL_I32 == 21863);
    let xp_neg = experience::state_from_total_xp(-50);
    assert(xp_neg.total_xp == 0 && xp_neg.level == 0);
    let xp_30 = experience::state_from_total_xp(1395);
    assert(xp_30.level == 30);
    assert(experience::total_xp_for_level(experience::MAX_LEVEL_I32) == 2147407943);
    assert(experience::total_xp_for_level(experience::MAX_LEVEL_I32 + 1) == 2147483647);
    let xp_max = experience::state_from_total_xp(2147483647);
    assert(xp_max.level == experience::MAX_LEVEL_I32 && xp_max.total_xp == 2147483647);
    assert(xp_max.progress >= 0.0 && xp_max.progress < 1.0);

    var jr1 = enchant::java_random_from_seed(12345);
    var jr2 = enchant::java_random_from_seed(12345);
    assert(enchant::java_random_next_int(jr1, 0) == 0);
    assert(enchant::java_random_next_int(jr1, -7) == 0);
    let r_p2 = enchant::java_random_next_int(jr1, 16);
    assert(r_p2 >= 0 && r_p2 < 16 && r_p2 == enchant::java_random_next_int(jr2, 16));
    let r_big = enchant::java_random_next_int(jr1, 2147483647);
    assert(r_big >= 0 && r_big < 2147483647 && r_big == enchant::java_random_next_int(jr2, 2147483647));
    for _ in 32 {
        let rv = enchant::java_random_next_int(jr1, 3);
        assert(rv >= 0 && rv < 3 && rv == enchant::java_random_next_int(jr2, 3));
    }

    // FF-08: plugin::pm_normalize_id traversal reject & parse_levilamina_manifest \u002d + monotonic hooks.
    var pid: u8[..64] = "";
    assert(!plugin::pm_normalize_id(pid, ""));
    assert(!plugin::pm_normalize_id(pid, "."));
    assert(!plugin::pm_normalize_id(pid, ".."));
    assert(!plugin::pm_normalize_id(pid, "../escape"));
    assert(!plugin::pm_normalize_id(pid, "foo..bar"));
    assert(!plugin::pm_normalize_id(pid, "foo/bar"));
    assert(!plugin::pm_normalize_id(pid, "foo\\bar"));
    assert(!plugin::pm_normalize_id(pid, ".hidden"));
    assert(!plugin::pm_normalize_id(pid, "trail."));
    assert(plugin::pm_normalize_id(pid, "  My-Plugin_1.0  ") && pid == "my-plugin_1.0");

    var ll_esc = plugin::LeviLaminaMeta {};
    assert(plugin::parse_levilamina_manifest("{\"name\":\"ll-esc\",\"version\":\"1.0.0\",\"type\":\"preload\\u002dnative\"}", ll_esc));
    assert(ll_esc.type_str == "preload-native" && ll_esc.uses_bds_hooks);
    var ll_mono = plugin::LeviLaminaMeta {};
    assert(plugin::parse_levilamina_manifest("{\"name\":\"ll-mono\",\"type\":\"native-hook\",\"type\":\"script\",\"uses_bds_hooks\":false}", ll_mono));
    assert(ll_mono.uses_bds_hooks);
    var ll_ok = plugin::LeviLaminaMeta {};
    assert(plugin::parse_levilamina_manifest("{\"name\":\"ll-clean\",\"version\":\"1.0.0\",\"type\":\"script\"}", ll_ok));
    assert(!ll_ok.uses_bds_hooks);
    assert(!plugin::parse_levilamina_manifest("{\"name\":\"unclosed\"", ll_ok));

    // FF-09: plugin::parse_pack_mcmeta strict JSON & datapack_queue_function recursive tick budget guard.
    var dpm = plugin::DataPackMeta {};
    assert(plugin::parse_pack_mcmeta("{\"pack\":{\"pack_format\":121,\"description\":\"ok\"}}", dpm));
    assert(dpm.valid && dpm.pack_format == 121);
    assert(!plugin::parse_pack_mcmeta("{\"pack\":{\"pack_format\":121,\"description\":\"ok\"}} junk", dpm));
    assert(!plugin::parse_pack_mcmeta("{\"pack\":{\"pack_format\":121,}}", dpm));

    g_w104f_dp_rt = plugin::DatapackRuntime {};
    var fan_script = plugin::McFunctionScript {};
    let n_lines = plugin::parse_mcfunction("function demo:fan\nfunction demo:fan\n", fan_script);
    assert(n_lines == 2);
    assert(!plugin::datapack_register_function(g_w104f_dp_rt, "demo:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", fan_script));
    assert(plugin::datapack_register_function(g_w104f_dp_rt, "demo:fan", fan_script));
    var budget_used: i32 = 0;
    let queued = plugin::datapack_queue_function(g_w104f_dp_rt, "demo:fan", budget_used);
    assert(queued == 0 && budget_used == plugin::DP_MAX_CMDS_PER_TICK && g_w104f_dp_rt.stats.tick_budget_hits >= 1);
}

fn test_wave104g_parity() {
    var zero: f64 = 0.0;
    let nan64: f64 = zero / zero;
    let nan32: f32 = nan64 as f32;

    // FG-01: NetherNet STUN strict IPv4/IPv6 parsers & DTLS 64-bit sliding anti-replay window.
    var oct: u8[4] = [0, 0, 0, 0];
    assert(!bedrock_proto::nn_parse_ipv4_octets("01.2.3.4", oct));
    assert(!bedrock_proto::nn_parse_ipv4_octets("192.168.00.1", oct));
    assert(bedrock_proto::nn_parse_ipv4_octets("127.0.0.1", oct));
    assert(oct[0] == 127 && oct[1] == 0 && oct[2] == 0 && oct[3] == 1);
    var ip6: u8[16] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    assert(!bedrock_proto::nn_parse_ipv6_bytes(":::1", ip6));
    assert(bedrock_proto::nn_parse_ipv6_bytes("::1", ip6) && ip6[15] == 1);
    var dsess = bedrock_proto::DtlsSession {};
    assert(bedrock_proto::dtls_replay_check(dsess, 10));
    bedrock_proto::dtls_replay_commit(dsess, 10);
    assert(!bedrock_proto::dtls_replay_check(dsess, 10));
    assert(bedrock_proto::dtls_replay_check(dsess, 5));
    bedrock_proto::dtls_replay_commit(dsess, 5);
    assert(!bedrock_proto::dtls_replay_check(dsess, 5));
    assert(bedrock_proto::dtls_replay_check(dsess, 100));
    bedrock_proto::dtls_replay_commit(dsess, 100);
    assert(!bedrock_proto::dtls_replay_check(dsess, 10));

    // FG-02: Config.default_op has no hardcoded operator.
    var cfg = config::Config {};
    assert(cfg.default_op.len == 0);
    assert(!config::is_op(cfg, "Aofsnorth"));

    // FG-03: Player persistence path traversal reject, dead reconnect, gamemode 0 & absorption.
    assert(!player_persistence::is_safe_player_filename("../evil.json"));
    assert(!player_persistence::is_safe_player_filename("sub/evil.json"));
    assert(!player_persistence::is_safe_player_filename("sub\\evil.json"));
    assert(!player_persistence::is_safe_player_filename(".."));
    assert(player_persistence::is_safe_player_filename("steve.json"));
    var p_dead = player::Player {};
    p_dead.health = 20.0;
    var dead_raw: u8[>..] = [];
    dead_raw.append("{\"Health\":0.0,\"gamemode\":0,\"AbsorptionAmount\":4.0,\"MaxAbsorption\":4.0}");
    assert(player_persistence::apply_player_json(dead_raw, p_dead));
    assert(p_dead.health == 0.0 && p_dead.gamemode == 0);
    var p_save = player::Player {};
    p_save.gamemode = 0;
    p_save.health = 14.0;
    p_save.absorption = 6.0;
    p_save.max_absorption = 8.0;
    var saved_json: u8[>..] = [];
    player_persistence::write_player_json(p_save, saved_json);
    var p_load = player::Player {};
    p_load.gamemode = 1;
    assert(player_persistence::apply_player_json(saved_json, p_load));
    assert(p_load.gamemode == 0 && p_load.absorption == 6.0 && p_load.max_absorption == 8.0);

    // FG-04: Explosion NaN/negative guards & disjoint entity ID ranges.
    assert(combat_sim::compute_explosion_damage_with_exposure(nan64, 1.0, 1.0) == 0.0);
    assert(combat_sim::compute_explosion_damage_with_exposure(4.0, nan64, 1.0) == 0.0);
    assert(combat_sim::compute_explosion_damage_with_exposure(4.0, 1.0, nan64) == 0.0);
    assert(combat_sim::compute_explosion_damage_with_exposure(-4.0, 1.0, 1.0) == 0.0);
    assert(combat_sim::PROJ_EID_MIN == 100000 && combat_sim::TNT_EID_MIN == 120000);

    // FG-05: Boss NaN damage guards & pending summon validation.
    var ed = boss::spawn_ender_dragon(false);
    assert(boss::damage_dragon(ed, nan32, false) == 0.0 && ed.health == 200.0 && ed.alive);
    var wi = boss::spawn_wither_summoned(0.0, 64.0, 0.0);
    assert(wi.invuln_ticks == 0 && boss::damage_wither(wi, nan32, false) == 0.0 && wi.health == 300.0 && wi.alive);
    var sh = boss::Shulker { health: 30.0, alive: true };
    var brng = rng { 1047 };
    let sd, _ = boss::damage_shulker(sh, nan32, false, false, 0, brng);
    assert(sd == 0.0 && sh.health == 30.0 && sh.alive);
    assert(!boss::enqueue_boss_summon_dim(boss::BOSS_SUMMON_WITHER, nan64, 64.0, 0.0, 0));
    assert(!boss::enqueue_boss_summon_dim(boss::BOSS_SUMMON_WITHER, 0.0, 64.0, 0.0, 99));

    // FG-07: Villager gossip caps (MajorPositive <= 20, MinorPositive <= 25) & workstation tier retention.
    var vil = villager::Villager {};
    villager::add_gossip(vil, 42, villager::GossipKind.MajorPositive, 100);
    villager::add_gossip(vil, 42, villager::GossipKind.MinorPositive, 100);
    assert(vil.gossip[0].major_positive == 20 && vil.gossip[0].minor_positive == 25);
    assert(villager::reputation_for(vil, 42) == 125);
    vil.xp = 15;
    vil.tier = 3;
    let _ = villager::claim_workstation(vil, 1, 64, 1, "minecraft:composter");
    assert(vil.tier == 3);

    // FG-08: Combat FALL_SAFE_BLOCKS oracle (3.35) & NaN safety.
    assert(combat::FALL_SAFE_BLOCKS == 3.35);
    assert(combat::fall_damage(3.35, 0) == 0.0);
    assert(combat::fall_damage(nan64, 0) == 0.0);
    assert(is_finite(combat::java_sin_f32(nan32)));

    // FG-09: /op privilege escalation 3 -> 4 blocked.
    var ow = world::World {};
    var op_pmgr = player::Manager {};
    let _ = player::spawn_player(op_pmgr, "Admin3", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    var op_perms = permission::Engine {};
    permission::set_op_level(op_perms, "Admin3", 3);
    let _ = command::dispatch("Admin3", false, "/op EscTarget 4", ow, op_pmgr, op_perms);
    assert(permission::op_level_of(op_perms, "EscTarget") <= 3);

    // FG-10: Canonical Java 26.3 gamerule "raids" boolean inversion (!disable_raids, default true).
    var gr = command::GameRules {};
    let r_idx = command::find_gamerule_index("raids");
    assert(r_idx == 30 && command::gamerule_get_bool(gr, r_idx) && !gr.disable_raids);
    assert(command::gamerule_set_bool(gr, r_idx, false));
    assert(!command::gamerule_get_bool(gr, r_idx) && gr.disable_raids);
    assert(command::gamerule_set_bool(gr, r_idx, true));
    assert(command::gamerule_get_bool(gr, r_idx) && !gr.disable_raids);

    // FG-11: azalea_leaves_flowered (18264..18267) reverse-maps to non-waterlogged 634/632
    // (bit 0 = update_bit, bit 1 = persistent_bit).
    let az0, ok_az0 = blockconv::bedrock_to_canonical_renamed(18264);
    let az1, ok_az1 = blockconv::bedrock_to_canonical_renamed(18265);
    let az2, ok_az2 = blockconv::bedrock_to_canonical_renamed(18266);
    let az3, ok_az3 = blockconv::bedrock_to_canonical_renamed(18267);
    assert(ok_az0 && az0 == 634 && ok_az1 && az1 == 634 && ok_az2 && az2 == 632 && ok_az3 && az3 == 632);

    // FG-12: plugin::has_capability fail-closed on cap == 0 and unknown bits.
    assert(!plugin::has_capability(plugin::CAP_ALL_MASK, 0));
    assert(!plugin::has_capability(plugin::CAP_ALL_MASK, 4096));
    assert(plugin::has_capability(plugin::CAP_FILESYSTEM, plugin::CAP_FILESYSTEM));
}

fn test_wave104i_parity() {
    // BH-001: unsigned left shift in write_zigzag32 / write_zigzag64 round-trips extremes cleanly.
    var zbuf: u8[>..] = [];
    let z32_vals: i32[4] = [0, -1, 2147483647, -2147483647 - 1];
    for i in 4 {
        zbuf.clear();
        codec::write_zigzag32(zbuf, z32_vals[i]);
        let dec32, _, ok32 = codec::read_zigzag32(zbuf, 0);
        assert(ok32 && dec32 == z32_vals[i]);
    }
    let z64_vals: i64[4] = [0, -1, 9223372036854775807, -9223372036854775807 - 1];
    for i in 4 {
        zbuf.clear();
        codec::write_zigzag64(zbuf, z64_vals[i]);
        let dec64, _, ok64 = codec::read_zigzag64(zbuf, 0);
        assert(ok64 && dec64 == z64_vals[i]);
    }

    // BH-057: nether/explore_nether is adv_idx 32 (5 criteria); loot_bastion (26) has 1.
    assert(command::adv_criterion_count(32) == 5);
    assert(command::adv_criterion_count(26) == 1);

    // BH-017: normalize_java_skin_for_bedrock delegates to normalize_java_skin_rgba & clears out.
    var leg_rgba: u8[>..] = [];
    leg_rgba.resize(64 * 32 * 4, 0);
    // Mark source right leg front pixel (x=4, y=20) so legacy 64x32 -> 64x64 mirror is testable.
    let src_off = (20 * 64 + 4) * 4;
    leg_rgba[src_off] = 200;
    leg_rgba[src_off + 1] = 100;
    leg_rgba[src_off + 2] = 50;
    leg_rgba[src_off + 3] = 255;
    var norm_a: u8[>..] = [1, 2, 3];
    var norm_b: u8[>..] = [];
    assert(skinbridge::normalize_java_skin_for_bedrock(leg_rgba, 64, 32, norm_a));
    assert(skinbridge::normalize_java_skin_rgba(leg_rgba, 64, 32, norm_b));
    assert(norm_a.len == 64 * 64 * 4 && norm_a.len == norm_b.len);
    for pi in norm_a.len {
        assert(norm_a[pi] == norm_b[pi]);
    }

    // BH-042: Slime / MagmaCube eye height = 0.325 * size (0.625 * 0.52 * size).
    var slime = mob::MobEntity { species: mob::MOB_SLIME, size: 4 };
    let sdef = mob::MobDef { eye_height: 1.0 };
    assert(abs(mob::mob_eye_height(slime, sdef) - 1.3) < 0.0001);
    var mag = mob::MobEntity { species: mob::MOB_MAGMA_CUBE, size: 2 };
    let mdef = mob::MobDef { eye_height: 1.0 };
    assert(abs(mob::mob_eye_height(mag, mdef) - 0.65) < 0.0001);

    // BH-061: OOB held_item returns empty stack; armor_totals enforces matching armor slot.
    var pl = player::Player {};
    pl.inventory[0] = item::ItemStack { item_id: item::ITEM_STONE, count: 5 };
    pl.selected_slot = 9;
    assert(item::is_empty(player::held_item(pl)));
    pl.selected_slot = 99;
    assert(item::is_empty(player::held_item(pl)));
    pl.selected_slot = 255;
    assert(item::is_empty(player::held_item(pl)));
    pl.inventory[player::SLOT_HELMET] = item::ItemStack { item_id: item::ITEM_DIAMOND_BOOTS, count: 1 };
    let pts_wrong, tough_wrong = player::armor_totals(pl);
    assert(pts_wrong == 0.0 && tough_wrong == 0.0);
    pl.inventory[player::SLOT_BOOTS] = item::ItemStack { item_id: item::ITEM_DIAMOND_BOOTS, count: 1 };
    let pts_right, tough_right = player::armor_totals(pl);
    assert(pts_right > 0.0 && tough_right > 0.0);

    // BH-041: Mushroom Fields excluded from Overworld hostile spawns; End/Warped Forest pick Enderman.
    assert(!mobspawn::is_overworld_hostile_biome(terrain::BIOME_MUSHROOM_FIELDS));
    var srng = rng { 10491 };
    for _k in 8 {
        assert(mobspawn::pick_hostile_species(srng, terrain::BIOME_THE_END, 1) == mob::MOB_ENDERMAN);
        assert(mobspawn::pick_hostile_species(srng, terrain::BIOME_END_HIGHLANDS, 1) == mob::MOB_ENDERMAN);
        assert(mobspawn::pick_hostile_species(srng, terrain::BIOME_WARPED_FOREST, 1) == mob::MOB_ENDERMAN);
    }

    // BH-020: Invalid SetScore actions & SetScoreboardIdentity packet_type are safely skipped/dropped.
    var sb_out: u8[>..] = [];
    let bad_scores: bedrock_packets::ScoreEntry[1] = [bedrock_packets::ScoreEntry { action: 99, scoreboard_id: 1 }];
    bedrock_packets::encode_set_score_entries(sb_out, bad_scores);
    assert(sb_out.len == 0);
    let id_entries: bedrock_packets::ScoreboardIdentityEntry[1] = [bedrock_packets::ScoreboardIdentityEntry { scoreboard_id: 1 }];
    bedrock_packets::encode_set_scoreboard_identity(sb_out, 9, id_entries);
    assert(sb_out.len == 0);

    // BH-062: Inactive chest rejects insert (returns full leftover count) and reports 0 occupied slots.
    var cstore = container::Store {};
    cstore.chests.push(container::ChestData { active: false });
    assert(container::chest_insert_stack(cstore, 0, item::ItemStack { item_id: item::ITEM_STONE, count: 4 }) == 4);
    assert(!cstore.dirty);
    assert(container::chest_occupied_slots(cstore, 0) == 0);

    // LWR2 batch save + merge + binary-search lookup round-trip (zlib level 1).
    let lwr_dir = ".cache/tmp/w104i_lwr2_test";
    let _ = make_dir(".cache");
    let _ = make_dir(".cache/tmp");
    let _ = make_dir(lwr_dir);
    let _ = delete_file(".cache/tmp/w104i_lwr2_test/region/r.0.0.lwr");
    var bchunks: chunk::Chunk[>..] = [];
    let coords_x: i32[4] = [5, 0, 1, 3];
    let coords_z: i32[4] = [3, 0, 7, 3];
    for ci in 3 {
        var ch = chunk::Chunk { cx: coords_x[ci], cz: coords_z[ci] };
        chunk::set_block(ch, 2, 64, 2, (10 + ci) as u16);
        bchunks.push(ch);
    }
    let idx1: i64[3] = [0, 1, 2];
    assert(persistence::save_region_chunks_batch(lwr_dir, bchunks, idx1) == 3);
    // Merge update to (1,7) + new chunk (3,3) in second batch.
    chunk::set_block(bchunks[2], 2, 64, 2, 77);
    var ch3 = chunk::Chunk { cx: coords_x[3], cz: coords_z[3] };
    chunk::set_block(ch3, 2, 64, 2, 88);
    bchunks.push(ch3);
    let idx2: i64[2] = [2, 3];
    assert(persistence::save_region_chunks_batch(lwr_dir, bchunks, idx2) == 2);
    // Read back all 4 via binary search + verify absent chunk misses.
    var rd = chunk::Chunk {};
    assert(persistence::load_region_chunk(lwr_dir, 5, 3, rd) && chunk::get_block(rd, 2, 64, 2) == 10);
    assert(persistence::load_region_chunk(lwr_dir, 0, 0, rd) && chunk::get_block(rd, 2, 64, 2) == 11);
    assert(persistence::load_region_chunk(lwr_dir, 1, 7, rd) && chunk::get_block(rd, 2, 64, 2) == 77);
    assert(persistence::load_region_chunk(lwr_dir, 3, 3, rd) && chunk::get_block(rd, 2, 64, 2) == 88);
    assert(!persistence::load_region_chunk(lwr_dir, 2, 2, rd));
    let _ = delete_file(".cache/tmp/w104i_lwr2_test/region/r.0.0.lwr");
}

fn vp_w12_06_drain_tcp(fd: i64, out: u8[>..]&, expect_bytes: bool) {
    out.clear();
    var tries: i32 = 0;
    var idle:  i32 = 0;
    let max_tries = if expect_bytes { 400 } else { 4 };
    while tries < max_tries && idle < 15 {
        let got = net::tcp_recv(fd, out, 16384);
        if got > 0 {
            idle = 0;
        } else {
            if out.len > 0 || !expect_bytes { idle++; }
            sleep_ms(1);
        }
        tries++;
    }
}

fn vp_w12_06_scan_game_event_11(
    wire: const u8[:],
) -> i32, f32, i32, i32, i32, i32 {
    var pos:         i64 = 0;
    var ge11_count:  i32 = 0;
    var last_ge11:   f32 = -1.0;
    var first_ge11:  i32 = -1;
    var first_kill:  i32 = -1;
    var respawn_cnt: i32 = 0;
    var chat_cnt:    i32 = 0;
    var pkt_idx:     i32 = 0;
    while pos < wire.len {
        let plen, n1, ok1 = codec::read_i32(wire, pos);
        if !ok1 || plen <= 0 || pos + n1 + plen > wire.len { break; }
        let bstart = pos + n1;
        let bend = bstart + plen;
        let pid, n2, ok2 = codec::read_i32(wire, bstart);
        if !ok2 || bstart + n2 > bend { break; }
        let pay = bstart + n2;
        if pid == java_packets::CB_PLAY_GAME_EVENT && pay + 5 <= bend {
            if wire[pay] == java_packets::GAME_EVENT_IMMEDIATE_RESPAWN {
                let v, vok = binary::read_f32be(wire, pay + 1);
                assert(vok);
                if first_ge11 < 0 { first_ge11 = pkt_idx; }
                last_ge11 = v;
                ge11_count++;
            }
        } else if pid == java_packets::CB_PLAY_PLAYER_COMBAT_KILL {
            if first_kill < 0 { first_kill = pkt_idx; }
        } else if pid == java_packets::CB_PLAY_RESPAWN {
            respawn_cnt++;
        } else if pid == java_packets::CB_PLAY_SYSTEM_CHAT {
            chat_cnt++;
        }
        pos = bend;
        pkt_idx++;
    }
    return ge11_count, last_ge11, first_ge11, first_kill, respawn_cnt, chat_cnt;
}

fn test_vp_w12_06_immediate_respawn_and_falling_sync() {
    let saved_ir = command::g_gamerules.immediate_respawn;
    let saved_ki = command::g_gamerules.keep_inventory;

    // 1. Direct wire encoding: GameEvent(11, 0.0) vs GameEvent(11, 1.0).
    var ge_off: u8[>..] = [];
    java_packets::encode_immediate_respawn_event(ge_off, false);
    assert(ge_off.len == 7);
    let c_off, v_off, _, _, _, _ = vp_w12_06_scan_game_event_11(ge_off);
    assert(c_off == 1 && v_off == 0.0);

    var ge_on: u8[>..] = [];
    java_packets::encode_immediate_respawn_event(ge_on, true);
    assert(ge_on.len == 7);
    let c_on, v_on, _, _, _, _ = vp_w12_06_scan_game_event_11(ge_on);
    assert(c_on == 1 && v_on == 1.0);

    // 2. Per-tick gamerule flip broadcast in poll.goose (silent init, Play-only fan-out, flip both ways).
    let lfd = net::tcp_listen("127.0.0.1", 27896);
    assert(lfd >= 0);
    let cli_a = net::tcp_connect("127.0.0.1", 27896);
    assert(cli_a >= 0);
    var srv_a: i64 = -1;
    var tries: i32 = 0;
    while srv_a < 0 && tries < 500 { srv_a = net::tcp_accept(lfd); if srv_a < 0 { sleep_ms(1); } tries++; }
    assert(srv_a >= 0);
    let cli_b = net::tcp_connect("127.0.0.1", 27896);
    assert(cli_b >= 0);
    var srv_b: i64 = -1;
    tries = 0;
    while srv_b < 0 && tries < 500 { srv_b = net::tcp_accept(lfd); if srv_b < 0 { sleep_ms(1); } tries++; }
    assert(srv_b >= 0);
    let cli_cfg = net::tcp_connect("127.0.0.1", 27896);
    assert(cli_cfg >= 0);
    var srv_cfg: i64 = -1;
    tries = 0;
    while srv_cfg < 0 && tries < 500 { srv_cfg = net::tcp_accept(lfd); if srv_cfg < 0 { sleep_ms(1); } tries++; }
    assert(srv_cfg >= 0);

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 4242);
    var pmgr = player::Manager {};
    var mobs = mob::Store {};
    var drop_store = drops::Store {};
    var containers = container::Store {};
    var perms = permission::Engine {};

    pmgr.players.push(player::Player {
        username:  "IrVictim",
        entity_id: 9801,
        dim:       world::DIM_OVERWORLD,
        x:         0.5,
        y:         4.0,
        z:         0.5,
        alive:     true,
        health:    20.0,
        online:    true,
    });
    pmgr.players.push(player::Player {
        username:  "IrWatcher",
        entity_id: 9802,
        dim:       world::DIM_OVERWORLD,
        x:         2.5,
        y:         4.0,
        z:         0.5,
        alive:     true,
        health:    20.0,
        online:    true,
    });

    var jsrv = java_proto::Server { listen_fd: lfd, view_dist: 1, sim_dist: 2 };
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    srv_a,
        state:                 java_proto::ConnState.Play,
        username:              "IrVictim",
        player_idx:            0,
        entity_id:             9801,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    srv_b,
        state:                 java_proto::ConnState.Play,
        username:              "IrWatcher",
        player_idx:            1,
        entity_id:             9802,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    srv_cfg,
        state:                 java_proto::ConnState.Configuration,
        username:              "IrConfig",
        player_idx:            -1,
        entity_id:             0,
        compression_threshold: -1,
        cfg_registries_sent:   true,
    });

    var rx_a:   u8[>..] = [];
    var rx_b:   u8[>..] = [];
    var rx_cfg: u8[>..] = [];

    command::g_gamerules.immediate_respawn = false;
    command::g_gamerules.keep_inventory = false;
    java_proto::reset_immediate_respawn_sync();

    // First tick: silent init + clears stale death flags on alive player.
    jsrv.conns[0].death_sent = true;
    jsrv.conns[0].pending_death_health = true;
    java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
    assert(!jsrv.conns[0].death_sent && !jsrv.conns[0].pending_death_health);
    vp_w12_06_drain_tcp(cli_a, rx_a, false);
    vp_w12_06_drain_tcp(cli_b, rx_b, false);
    vp_w12_06_drain_tcp(cli_cfg, rx_cfg, false);
    assert(rx_a.len == 0 && rx_b.len == 0 && rx_cfg.len == 0);

    // Steady tick with unchanged immediate_respawn = false emits nothing.
    assert(!java_proto::sync_immediate_respawn_gamerule(jsrv));

    // Flip false -> true broadcasts GameEvent(11, 1.0) to Play clients only.
    command::g_gamerules.immediate_respawn = true;
    java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
    vp_w12_06_drain_tcp(cli_a, rx_a, true);
    vp_w12_06_drain_tcp(cli_b, rx_b, true);
    vp_w12_06_drain_tcp(cli_cfg, rx_cfg, false);
    let fa_cnt, fa_val, _, _, _, _ = vp_w12_06_scan_game_event_11(rx_a);
    let fb_cnt, fb_val, _, _, _, _ = vp_w12_06_scan_game_event_11(rx_b);
    assert(fa_cnt == 1 && fa_val == 1.0);
    assert(fb_cnt == 1 && fb_val == 1.0);
    assert(rx_cfg.len == 0);

    // Flip true -> false broadcasts GameEvent(11, 0.0) to Play clients only.
    command::g_gamerules.immediate_respawn = false;
    java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
    vp_w12_06_drain_tcp(cli_a, rx_a, true);
    vp_w12_06_drain_tcp(cli_b, rx_b, true);
    vp_w12_06_drain_tcp(cli_cfg, rx_cfg, false);
    let ta_cnt, ta_val, _, _, _, _ = vp_w12_06_scan_game_event_11(rx_a);
    let tb_cnt, tb_val, _, _, _, _ = vp_w12_06_scan_game_event_11(rx_b);
    assert(ta_cnt == 1 && ta_val == 0.0);
    assert(tb_cnt == 1 && tb_val == 0.0);
    assert(rx_cfg.len == 0);

    // 3. Fatal death sequence with immediate_respawn = false: NO GameEvent(11), preserves chat & keepInventory=true.
    command::g_gamerules.keep_inventory = true;
    pmgr.players[0].inventory[0] = item::ItemStack { item_id: item::ITEM_STONE, count: 3 };
    pmgr.players[0].alive = false;
    pmgr.players[0].health = 0.0;
    java_proto::emit_fatal_player_death(jsrv, pmgr, 0, "cactus");
    vp_w12_06_drain_tcp(cli_a, rx_a, true);
    vp_w12_06_drain_tcp(cli_b, rx_b, true);
    let d0_ge, _, _, d0_kill, _, d0_chat = vp_w12_06_scan_game_event_11(rx_a);
    assert(d0_ge == 0 && d0_kill >= 0 && d0_chat == 1);
    assert(jsrv.conns[0].death_sent && jsrv.conns[0].pending_death_health);
    assert(pmgr.players[0].inventory[0].count == 3);

    // Respawn with immediate_respawn = false: omits GameEvent(11) (preserves default Vanilla 26.3 timeline).
    java_proto::begin_player_respawn(jsrv, jsrv.conns[0], w, pmgr, perms);
    vp_w12_06_drain_tcp(cli_a, rx_a, true);
    vp_w12_06_drain_tcp(cli_b, rx_b, false);
    let r0_ge, _, _, _, r0_rsp, _ = vp_w12_06_scan_game_event_11(rx_a);
    assert(r0_rsp == 1 && r0_ge == 0);
    assert(pmgr.players[0].alive && !jsrv.conns[0].death_sent && !jsrv.conns[0].pending_death_health);
    jsrv.conns[0].tx_buf.clear();
    jsrv.conns[0].tx_head = 0;
    jsrv.conns[0].tx_error = false;
    jsrv.conns[0].chunk_queue.clear();
    jsrv.conns[0].chunk_q_head = 0;
    vp_w12_06_drain_tcp(cli_a, rx_a, false);

    // 4. Fatal death with immediate_respawn = true & keepInventory = false:
    //    emits GameEvent(11, 1.0) BEFORE player_combat_kill, preserves chat & queues drops, blocks duplicate kill.
    command::g_gamerules.immediate_respawn = true;
    command::g_gamerules.keep_inventory = false;
    pmgr.players[0].alive = false;
    pmgr.players[0].health = 0.0;
    java_proto::emit_fatal_player_death(jsrv, pmgr, 0, "fall");
    vp_w12_06_drain_tcp(cli_a, rx_a, true);
    vp_w12_06_drain_tcp(cli_b, rx_b, true);
    let d1_ge, d1_val, d1_ge_idx, d1_kill_idx, _, d1_chat = vp_w12_06_scan_game_event_11(rx_a);
    assert(d1_ge == 1 && d1_val == 1.0);
    assert(d1_ge_idx >= 0 && d1_kill_idx > d1_ge_idx);
    assert(d1_chat == 1);
    assert(item::is_empty(pmgr.players[0].inventory[0]));
    assert(java_proto::has_pending_death_drops());
    java_proto::flush_pending_death_drops(drop_store);

    // Duplicate fatal emit while death_sent == true is suppressed (no second kill/chat).
    java_proto::emit_fatal_player_death(jsrv, pmgr, 0, "fall");
    vp_w12_06_drain_tcp(cli_a, rx_a, false);
    assert(rx_a.len == 0);

    // Respawn with immediate_respawn = true emits GameEvent(11, 1.0); second call while alive is a no-op.
    java_proto::begin_player_respawn(jsrv, jsrv.conns[0], w, pmgr, perms);
    vp_w12_06_drain_tcp(cli_a, rx_a, true);
    vp_w12_06_drain_tcp(cli_b, rx_b, false);
    let r1_ge, r1_val, _, _, r1_rsp, _ = vp_w12_06_scan_game_event_11(rx_a);
    assert(r1_rsp == 1 && r1_ge == 1 && r1_val == 1.0);
    assert(pmgr.players[0].alive && !jsrv.conns[0].death_sent && !jsrv.conns[0].pending_death_health);
    jsrv.conns[0].tx_buf.clear();
    jsrv.conns[0].tx_head = 0;
    jsrv.conns[0].tx_error = false;
    jsrv.conns[0].chunk_queue.clear();
    jsrv.conns[0].chunk_q_head = 0;
    vp_w12_06_drain_tcp(cli_a, rx_a, false);
    java_proto::begin_player_respawn(jsrv, jsrv.conns[0], w, pmgr, perms);
    vp_w12_06_drain_tcp(cli_a, rx_a, false);
    assert(rx_a.len == 0);

    // 5. ICR-W11-03-A: respawn falling-block re-sync filters by dim, alive, and spawned_net.
    var fstore = falling::Store {};
    let ow_live = falling::spawn_dim(fstore, world::DIM_OVERWORLD, 3, 20, 4, blocks::SAND);
    let _ = falling::spawn_dim(fstore, world::DIM_OVERWORLD, 5, 20, 6, blocks::SAND); // spawned_net=false
    let _ = falling::spawn_dim(fstore, world::DIM_NETHER, 1, 50, 2, blocks::SAND);
    let _ = falling::spawn_dim(fstore, world::DIM_OVERWORLD, 7, 20, 8, blocks::SAND);
    fstore.blocks[0].spawned_net = true;
    fstore.blocks[2].spawned_net = true;
    fstore.blocks[3].spawned_net = true;
    fstore.blocks[3].alive = false;
    var fbuf: u8[>..] = [];
    let fcnt = java_proto::encode_respawn_falling_blocks_dim(fbuf, fstore, world::DIM_OVERWORLD);
    assert(fcnt == 1 && fbuf.len > 0);
    let fplen, fn1, fok1 = codec::read_i32(fbuf, 0);
    assert(fok1 && fn1 + fplen == fbuf.len);
    let fpid, fn2, fok2 = codec::read_i32(fbuf, fn1);
    assert(fok2 && fpid == java_packets::CB_PLAY_SPAWN_ENTITY);
    let feid, fn3, fok3 = codec::read_i32(fbuf, fn1 + fn2);
    assert(fok3 && feid == (ow_live as i32));
    let ftype, _, fok4 = codec::read_i32(fbuf, fn1 + fn2 + fn3 + 16);
    assert(fok4 && ftype == java_packets::ENTITY_TYPE_FALLING_BLOCK);

    // sync_player_respawn_with_falling sends Overworld live falling block at ticks_seen >= 4.
    jsrv.tick_count = 20;
    jsrv.conns[0].respawn_tick = 16;
    java_proto::sync_player_respawn_with_falling(jsrv, jsrv.conns[0], pmgr, mobs, drop_store, fstore);
    assert(jsrv.conns[0].respawn_tick == -1);
    vp_w12_06_drain_tcp(cli_a, rx_a, true);
    var saw_falling: i32 = 0;
    var rpos:        i64 = 0;
    while rpos < rx_a.len {
        let rlen, rn1, rok1 = codec::read_i32(rx_a, rpos);
        if !rok1 || rlen <= 0 || rpos + rn1 + rlen > rx_a.len { break; }
        let rb = rpos + rn1;
        let rpid, rn2, rok2 = codec::read_i32(rx_a, rb);
        if !rok2 || rb + rn2 > rb + rlen { break; }
        if rpid == java_packets::CB_PLAY_SPAWN_ENTITY {
            let reid, rn3, rok3 = codec::read_i32(rx_a, rb + rn2);
            let rtype, _, rok4 = codec::read_i32(rx_a, rb + rn2 + rn3 + 16);
            if rok3 && rok4 && rtype == java_packets::ENTITY_TYPE_FALLING_BLOCK {
                assert(reid == (ow_live as i32));
                saw_falling++;
            }
        }
        rpos = rb + rlen;
    }
    assert(saw_falling == 1);

    // Cleanup global state and loopback sockets.
    command::g_gamerules.immediate_respawn = saved_ir;
    command::g_gamerules.keep_inventory = saved_ki;
    java_proto::reset_immediate_respawn_sync();
    net::close(cli_a);
    net::close(srv_a);
    net::close(cli_b);
    net::close(srv_b);
    net::close(cli_cfg);
    net::close(srv_cfg);
    net::close(lfd);
}
