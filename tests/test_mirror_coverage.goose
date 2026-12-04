// Mirror coverage unit tests (W13-HD05): direct unit coverage for previously uncovered src/
// modules across all 7 architectural layers (core, gameplay, world, entity, command, protocol, server).
namespace test_mirror_coverage;

import std;
import lw.core.net;
import lw.core.config;
import lw.core.version;
import lw.core.auth;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.anticheat;
import lw.gameplay.permission;
import lw.gameplay.crafting;
import lw.world.world;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.spatial;
import lw.command.command;
import lw.command.parser.parser;
import lw.command.handlers.damage_types;
import lw.protocol.codec;
import lw.protocol.java;
import lw.protocol.java.waypoints;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;
import lw.protocol.crossplay.common;
import lw.protocol.crossplay.chat_bossbar;
import lw.protocol.resourcepack;
import lw.protocol.resourcepack_archive;
import lw.protocol.resourcepack_http;
import lw.server.server;

fn run_all() {
    test_core_auth_types();
    test_gameplay_anticheat_checks();
    test_gameplay_permission_types();
    test_gameplay_crafting_shapeless();
    test_world_support_place();
    test_entity_spatial_grid();
    test_command_damage_types();
    test_protocol_crossplay_common_and_bossbar();
    test_protocol_resourcepack_archive();
    test_protocol_resourcepack_http();
    test_protocol_java_waypoints();
    test_server_tick_state();
    print("[PASS] test_mirror_coverage");
}

fn test_core_auth_types() {
    var b16: u8[..16] = "old";
    auth::copy_s16(b16, "0123456789abcdefghij");
    assert(b16.len == 16 && b16 == "0123456789abcdef");

    var b24: u8[..24] = "";
    auth::copy_s24(b24, "012345678901234567890123456789");
    assert(b24.len == 24 && b24 == "012345678901234567890123");

    var b32: u8[..32] = "";
    auth::copy_s32(b32, "short");
    assert(b32 == "short");

    var b40: u8[..40] = "";
    auth::copy_s40(b40, "11111111-2222-3333-4444-555555555555");
    assert(b40.len == 36);

    var b64: u8[..64] = "";
    auth::copy_s64(b64, "device-model-test");
    assert(b64 == "device-model-test");

    var b96: u8[..96] = "";
    auth::copy_s96(b96, "play.livingworld.local:19132");
    assert(b96 == "play.livingworld.local:19132");

    var b128: u8[..128] = "";
    auth::copy_s128(b128, "skin_id_custom");
    assert(b128 == "skin_id_custom");

    var b192: u8[..192] = "";
    auth::copy_s192(b192, "MHYwEAYHKoZIzj0CAQYFK4EEACIDYgAE");
    assert(b192 == "MHYwEAYHKoZIzj0CAQYFK4EEACIDYgAE");
}

fn test_gameplay_anticheat_checks() {
    var ctx = anticheat::PlayerCtx {
        pos:        anticheat::Vec3 { x: 0.0, y: 64.0, z: 0.0 },
        eye_height: 1.62,
        yaw:        0.0,
        pitch:      0.0,
        sprinting:  false,
        on_ground:  true,
    };

    let walk_ok = anticheat::inspect_speed(
        ctx,
        anticheat::MoveEvent {
            from: anticheat::Vec3 { x: 0.0, y: 64.0, z: 0.0 },
            to:   anticheat::Vec3 { x: 0.2, y: 64.0, z: 0.0 },
            dt:   0.05,
        },
    );
    assert(walk_ok.vio == 0.0);

    let speed_bad = anticheat::inspect_speed(
        ctx,
        anticheat::MoveEvent {
            from: anticheat::Vec3 { x: 0.0, y: 64.0, z: 0.0 },
            to:   anticheat::Vec3 { x: 2.0, y: 64.0, z: 0.0 },
            dt:   0.05,
        },
    );
    assert(speed_bad.vio > 0.0 && speed_bad.mitigate == anticheat::Mitigation.Setback);

    let speed_scaled = anticheat::inspect_speed_scaled(
        ctx,
        anticheat::MoveEvent {
            from: anticheat::Vec3 { x: 0.0, y: 64.0, z: 0.0 },
            to:   anticheat::Vec3 { x: 0.6, y: 64.0, z: 0.0 },
            dt:   0.05,
        },
        2.0,
    );
    assert(speed_scaled.vio == 0.0);

    let reach_ok = anticheat::inspect_reach(
        ctx,
        anticheat::AttackEvent { target_pos: anticheat::Vec3 { x: 0.0, y: 65.62, z: 3.0 } },
    );
    assert(reach_ok.vio == 0.0);

    let reach_bad = anticheat::inspect_reach(
        ctx,
        anticheat::AttackEvent { target_pos: anticheat::Vec3 { x: 0.0, y: 65.62, z: 7.5 } },
    );
    assert(reach_bad.vio > 0.0 && reach_bad.mitigate == anticheat::Mitigation.Cancel);

    let timer_ok = anticheat::inspect_timer(anticheat::MoveEvent { dt: 0.05, real_dt: 0.05 });
    assert(timer_ok.vio == 0.0);
    let timer_bad = anticheat::inspect_timer(anticheat::MoveEvent { dt: 0.10, real_dt: 0.05 });
    assert(timer_bad.vio > 0.0 && timer_bad.mitigate == anticheat::Mitigation.None);

    let cps_ok = anticheat::inspect_autoclicker(anticheat::AttackEvent { interval: 0.10 });
    assert(cps_ok.vio == 0.0);
    let cps_bad = anticheat::inspect_autoclicker(anticheat::AttackEvent { interval: 0.02 });
    assert(cps_bad.vio > 0.0);

    let aim_ok = anticheat::inspect_killaura(
        ctx,
        anticheat::AttackEvent { target_pos: anticheat::Vec3 { x: 0.0, y: 65.62, z: 2.5 } },
    );
    assert(aim_ok.vio == 0.0);
    let aim_bad = anticheat::inspect_killaura(
        ctx,
        anticheat::AttackEvent { target_pos: anticheat::Vec3 { x: 0.0, y: 65.62, z: -2.5 } },
    );
    assert(aim_bad.vio > 0.0 && aim_bad.mitigate == anticheat::Mitigation.Cancel);
}

fn test_gameplay_permission_types() {
    assert(permission::is_ws(' ') && permission::is_ws('\t') && permission::is_ws('\n') && !permission::is_ws('a'));
    assert(permission::ascii_lower('A') == 'a' && permission::ascii_lower('Z') == 'z' && permission::ascii_lower('9') == '9');

    let s0, e0 = permission::trim_bounds("  \tHello World\r\n ");
    assert(s0 == 3 && e0 == 14);

    var raw32: u8[..32] = "";
    permission::copy_raw32(raw32, "AdminPrefix");
    assert(raw32 == "AdminPrefix");

    var norm32: u8[..32] = "";
    permission::copy_norm32(norm32, "  ModGroup \n");
    assert(norm32 == "modgroup");

    var norm64: u8[..64] = "";
    permission::copy_norm64(norm64, " LivingWorld.Command.TP ");
    assert(norm64 == "livingworld.command.tp");

    assert(permission::make_name32("  VIP ") == "vip");

    let rule = permission::make_rule(" LivingWorld.Admin.* ", true);
    assert(rule.allow && rule.node == "livingworld.admin.*");

    let def_grp = permission::make_default_group();
    assert(def_grp.name == "default" && def_grp.weight == 0 && def_grp.permissions.len == 4);
}

fn test_gameplay_crafting_shapeless() {
    let flint_id = item::id_by_name("minecraft:flint");
    let fas_id = item::id_by_name("minecraft:flint_and_steel");
    let paper_id = item::id_by_name("minecraft:paper");
    let leather_id = item::id_by_name("minecraft:leather");
    let book_id = item::id_by_name("minecraft:book");
    assert(flint_id != 0 && fas_id != 0 && paper_id != 0 && leather_id != 0 && book_id != 0);

    let g_fas: u16[4] = [flint_id, item::ITEM_AIR, item::ITEM_IRON_INGOT, item::ITEM_AIR];
    let r_fas = crafting::match_shapeless(g_fas, 4);
    assert(r_fas.item_id == fas_id && r_fas.count == 1);

    let g_book: u16[4] = [paper_id, leather_id, paper_id, paper_id];
    let r_book = crafting::match_shapeless(g_book, 4);
    assert(r_book.item_id == book_id && r_book.count == 1);

    let pick_id = item::id_by_name("minecraft:iron_pickaxe");
    assert(pick_id != 0);
    let g_rep: u16[4] = [pick_id, pick_id, item::ITEM_AIR, item::ITEM_AIR];
    let r_rep = crafting::match_shapeless(g_rep, 4);
    assert(r_rep.item_id == pick_id && r_rep.count == 1);

    let white_cush = item::id_by_name("minecraft:white_cushion");
    let red_dye = item::id_by_name("minecraft:red_dye");
    let red_cush = item::id_by_name("minecraft:red_cushion");
    if white_cush != 0 && red_dye != 0 && red_cush != 0 {
        let g_cush: u16[4] = [white_cush, red_dye, item::ITEM_AIR, item::ITEM_AIR];
        let r_cush = crafting::match_shapeless(g_cush, 4);
        assert(r_cush.item_id == red_cush && r_cush.count == 1);
    }

    let g_bad: u16[4] = [item::ITEM_COBBLESTONE, item::ITEM_IRON_INGOT, item::ITEM_AIR, item::ITEM_AIR];
    let r_bad = crafting::match_shapeless(g_bad, 4);
    assert(r_bad.item_id == item::ITEM_AIR && r_bad.count == 0);
}

fn test_world_support_place() {
    assert(world::is_full_side_support(blocks::STONE));
    assert(!world::is_full_side_support(blocks::AIR));

    let fx_n, fz_n, ok_n = world::state_facing_xz("minecraft:ladder[facing=north]");
    assert(ok_n && fx_n == 0 && fz_n == -1);
    let fx_e, fz_e, ok_e = world::state_facing_xz("minecraft:wall_torch[facing=east]");
    assert(ok_e && fx_e == 1 && fz_e == 0);
    let _, _, ok_none = world::state_facing_xz("minecraft:stone");
    assert(!ok_none);

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 91);

    assert(!world::can_place_block_support(w, 0, -100, 0, blocks::STONE, 1));
    assert(!world::can_place_block_support(w, 0, 400, 0, blocks::STONE, 1));

    let wheat = blocks::id_by_name("minecraft:wheat");
    let farmland = blocks::id_by_name("minecraft:farmland");
    assert(wheat != 0 && farmland != 0);
    world::set_block(w, 4, 10, 4, blocks::DIRT);
    assert(!world::can_place_block_support(w, 4, 11, 4, wheat, 1));
    world::set_block(w, 4, 10, 4, farmland);
    assert(world::can_place_block_support(w, 4, 11, 4, wheat, 1));

    let cactus = blocks::id_by_name("minecraft:cactus");
    assert(cactus != 0);
    world::set_block(w, 8, 10, 8, blocks::SAND);
    world::set_block(w, 9, 11, 8, blocks::AIR);
    assert(world::can_place_block_support(w, 8, 11, 8, cactus, 1));
    world::set_block(w, 9, 11, 8, blocks::STONE);
    assert(!world::can_place_block_support(w, 8, 11, 8, cactus, 1));

    let cane = blocks::id_by_name("minecraft:sugar_cane");
    assert(cane != 0);
    world::set_block(w, 12, 10, 12, blocks::SAND);
    world::set_block(w, 13, 10, 12, blocks::DIRT);
    assert(!world::can_place_block_support(w, 12, 11, 12, cane, 1));
    world::set_block(w, 13, 10, 12, blocks::WATER);
    assert(world::can_place_block_support(w, 12, 11, 12, cane, 1));

    let snow = blocks::id_by_name("minecraft:snow");
    assert(snow != 0);
    world::set_block(w, 16, 10, 16, blocks::STONE);
    assert(world::can_place_block_support(w, 16, 11, 16, snow, 1));
    world::set_block(w, 16, 10, 16, blocks::ICE);
    assert(!world::can_place_block_support(w, 16, 11, 16, snow, 1));
}

fn test_entity_spatial_grid() {
    var g = spatial::SpatialGrid {};
    var out: i32[>..<] = [];

    var empty: spatial::Body[>..] = [];
    spatial::grid_build_bodies(g, empty, 4.0);
    assert(g.count == 0 && g.entries.len == 0);
    spatial::grid_query_radius_xz(g, 0.0, 0.0, 10.0, out);
    assert(out.len == 0);

    var bodies: spatial::Body[>..] = [];
    bodies.push(spatial::Body { id: 10, x: 0.0, y: 64.0, z: 0.0 });
    bodies.push(spatial::Body { id: 11, x: 3.0, y: 64.0, z: 4.0 });
    bodies.push(spatial::Body { id: 12, x: -2.0, y: 64.0, z: 1.0 });
    bodies.push(spatial::Body { id: 13, x: 100.0, y: 64.0, z: -50.0 });
    spatial::grid_build_bodies(g, bodies, 4.0);
    assert(g.count == 4 && g.entries.len == 4);

    spatial::grid_query_radius_xz(g, 0.0, 0.0, 5.0, out);
    assert(out.len == 3);
    spatial::grid_query_radius_xz(g, 0.0, 0.0, -1.0, out);
    assert(out.len == 0);
    spatial::grid_query_radius_xz(g, 0.0, 0.0, 2000.0, out);
    assert(out.len == 4);

    spatial::grid_query_aabb_xz(g, -3.0, 1.0, -1.0, 2.0, out);
    assert(out.len == 2);
    spatial::grid_query_aabb_xz(g, 5.0, 1.0, 0.0, 5.0, out);
    assert(out.len == 0);
    spatial::grid_query_aabb_xz(g, -2000.0, 2000.0, -2000.0, 2000.0, out);
    assert(out.len == 4);

    spatial::grid_clear(g);
    assert(g.count == 0 && g.entries.len == 0);
}

fn test_command_damage_types() {
    assert(command::damage_type_protocol_id("arrow") == 0);
    assert(command::damage_type_protocol_id("generic") == 18);
    assert(command::damage_type_protocol_id("out_of_world") == 32);
    assert(command::damage_type_protocol_id("wither_skull") == 50);
    assert(command::damage_type_protocol_id("not_a_damage_type") == -1);

    assert(command::is_valid_damage_type("lava"));
    assert(!command::is_valid_damage_type("bogus"));

    assert(command::damage_type_bypasses_armor("fall"));
    assert(command::damage_type_bypasses_armor("sonic_boom"));
    assert(!command::damage_type_bypasses_armor("arrow"));

    assert(command::damage_type_bypasses_invulnerability("out_of_world"));
    assert(command::damage_type_bypasses_invulnerability("generic_kill"));
    assert(!command::damage_type_bypasses_invulnerability("fall"));

    assert(command::damage_type_is_fire("in_fire"));
    assert(command::damage_type_is_fire("lava"));
    assert(command::damage_type_is_fire("sulfur_cube_hot"));
    assert(!command::damage_type_is_fire("drown"));

    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "CmdTester", version::Edition.Java, 10.0, 64.0, -5.0, 0);

    var res = command::CommandResult {};
    var a1 = command::tokenize_args("/damage @s 4.5 minecraft:lava at 1 2 3");
    let p1, ok1 = command::parse_damage_args(a1, a1.tokens.len - 1, pmgr, "CmdTester", res);
    assert(ok1 && p1.amount == 4.5 && p1.dtype == "lava" && p1.has_at && p1.at_x == 1.0 && p1.at_y == 2.0 && p1.at_z == 3.0);

    var a2 = command::tokenize_args("/damage @s 3 arrow by @e[type=skeleton,limit=1] from @p");
    let p2, ok2 = command::parse_damage_args(a2, a2.tokens.len - 1, pmgr, "CmdTester", res);
    assert(ok2 && p2.amount == 3.0 && p2.dtype == "arrow" && p2.has_by && p2.has_from);

    var a_bad = command::tokenize_args("/damage @s -2 generic");
    let _, ok_bad = command::parse_damage_args(a_bad, a_bad.tokens.len - 1, pmgr, "CmdTester", res);
    assert(!ok_bad);

    var mobs = mob::Store {};
    let _ = mob::spawn_species(mobs, mob::MobSpecies.Zombie, 20.0, 64.0, 0.0);
    let _ = mob::spawn_species(mobs, mob::MobSpecies.Zombie, 2.0, 64.0, 0.0);
    let _ = mob::spawn_species(mobs, mob::MobSpecies.Cow, 1.0, 64.0, 0.0);
    let tl, ok_tl = command::resolve_mob_targets_at(mobs, pmgr, "CmdTester", "@n[type=zombie]", 0.0, 64.0, 0.0);
    assert(ok_tl && tl.indices.len == 1 && tl.indices[0] == 1);
}

fn test_protocol_crossplay_common_and_bossbar() {
    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    assert(!crossplay::has_active_java(jsrv));
    assert(!crossplay::has_active_bedrock(bsrv));
    assert(!crossplay::has_bedrock_spawned(bsrv));

    assert(crossplay::java_boss_color_to_bedrock(crossplay::JAVA_BOSS_COLOR_WHITE) == crossplay::BEDROCK_BOSS_COLOR_WHITE);
    assert(crossplay::java_boss_color_to_bedrock(2) == 2);
    assert(crossplay::java_boss_color_to_bedrock(99) == crossplay::JAVA_BOSS_COLOR_PURPLE);

    assert(crossplay::bedrock_boss_color_to_java(crossplay::BEDROCK_BOSS_COLOR_WHITE) == crossplay::JAVA_BOSS_COLOR_WHITE);
    assert(crossplay::bedrock_boss_color_to_java(crossplay::BEDROCK_BOSS_COLOR_REBECCA) == crossplay::JAVA_BOSS_COLOR_PURPLE);
    assert(crossplay::bedrock_boss_color_to_java(3) == 3);
    assert(crossplay::bedrock_boss_color_to_java(-1) == crossplay::JAVA_BOSS_COLOR_PURPLE);

    assert(crossplay::clamp_boss_health(-0.5) == 0.0);
    assert(crossplay::clamp_boss_health(0.45) == 0.45);
    assert(crossplay::clamp_boss_health(2.5) == 1.0);

    let buuid: u8[16] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
    var j_add: u8[>..] = [];
    crossplay::encode_java_boss_add(j_add, buuid, "Ender Dragon", 0.75, 5, 0, 0);
    assert(j_add.len > 25);

    var j_hp: u8[>..] = [];
    crossplay::encode_java_boss_update_health(j_hp, buuid, 0.5);
    assert(j_hp.len > 20);

    var j_title: u8[>..] = [];
    crossplay::encode_java_boss_update_title(j_title, buuid, "Wither");
    assert(j_title.len > 20);

    var j_style: u8[>..] = [];
    crossplay::encode_java_boss_update_style(j_style, buuid, 2, 1);
    assert(j_style.len > 18);

    var j_rem: u8[>..] = [];
    crossplay::encode_java_boss_remove(j_rem, buuid);
    assert(j_rem.len > 17);

    var b_ev: u8[>..] = [];
    crossplay::encode_bedrock_boss_event(b_ev, 9001, bedrock_packets::BOSS_EVENT_ADD, "Ender Dragon", 0.75, 5, 0);
    assert(b_ev.len > 16 && b_ev[0] == bedrock_packets::RAK_GAME_BATCH);
}

fn test_protocol_resourcepack_archive() {
    assert(resourcepack::safe_pack_member_name("pack.mcmeta"));
    assert(resourcepack::safe_pack_member_name("assets/minecraft/textures/block/stone.png"));
    assert(!resourcepack::safe_pack_member_name("../evil.txt"));
    assert(!resourcepack::safe_pack_member_name("a/../../b"));
    assert(!resourcepack::safe_pack_member_name("C:drive.txt"));
    assert(!resourcepack::safe_pack_member_name("back\\slash.txt"));
    assert(!resourcepack::safe_pack_member_name("/leading_slash.txt"));

    var zip_bytes: u8[>..]                         = [];
    var entries:   resourcepack::ZipEntryMeta[>..] = [];
    assert(resourcepack::write_zip_member(
        zip_bytes,
        entries,
        "pack.mcmeta",
        "{\"pack\":{\"pack_format\":97,\"description\":\"Test\"}}",
    ));
    assert(resourcepack::write_zip_member(
        zip_bytes,
        entries,
        "assets/minecraft/textures/block/stone.png",
        "fake-png-bytes",
    ));
    assert(resourcepack::finish_zip(zip_bytes, entries));

    var members: resourcepack::PackZipMember[>..] = [];
    assert(resourcepack::index_pack_zip(zip_bytes, members));
    assert(members.len == 2);
    assert(resourcepack::pack_archive_edition(zip_bytes, members) == resourcepack::PackEdition.Java);
    let idx = resourcepack::pack_member_index(zip_bytes, members, "pack.mcmeta");
    assert(idx >= 0);

    var unpacked: u8[>..] = [];
    assert(resourcepack::unpack_pack_member(zip_bytes, members[idx], 4096, unpacked));
    assert(unpacked == "{\"pack\":{\"pack_format\":97,\"description\":\"Test\"}}");

    var u1: u8[>..] = [];
    var u2: u8[>..] = [];
    resourcepack::content_pack_uuid(zip_bytes, 1, u1);
    resourcepack::content_pack_uuid(zip_bytes, 2, u2);
    assert(u1.len == 36 && u2.len == 36 && u1 != u2);

    var converted: u8[>..] = [];
    let rep = resourcepack::convert_pack_zip(zip_bytes, members, resourcepack::PackEdition.Java, converted);
    assert(rep.ok && rep.target == resourcepack::PackEdition.Bedrock && rep.copied >= 1);
    var conv_members: resourcepack::PackZipMember[>..] = [];
    assert(resourcepack::index_pack_zip(converted, conv_members));
    assert(resourcepack::pack_archive_edition(converted, conv_members) == resourcepack::PackEdition.Bedrock);
}

fn test_protocol_resourcepack_http() {
    assert(resourcepack::find_http_char("GET /foo HTTP/1.1", ' ', 0) == 3);
    assert(resourcepack::find_http_char("GET /foo HTTP/1.1", 'Z', 0) == -1);

    var c400 = resourcepack::PackHttpClient {};
    resourcepack::queue_http_pack_response(c400, "MALFORMED");
    assert(c400.header.len > 12 && c400.header[9] == '4' && c400.header[10] == '0' && c400.header[11] == '0');

    var c405 = resourcepack::PackHttpClient {};
    resourcepack::queue_http_pack_response(c405, "POST /resourcepacks/test.zip HTTP/1.1");
    assert(c405.header.len > 12 && c405.header[9] == '4' && c405.header[10] == '0' && c405.header[11] == '5');

    var c404 = resourcepack::PackHttpClient {};
    resourcepack::queue_http_pack_response(c404, "GET /not-a-pack HTTP/1.1");
    assert(c404.header.len > 12 && c404.header[9] == '4' && c404.header[10] == '0' && c404.header[11] == '4');

    let saved_packs = resourcepack::g_packs.packs.len;
    let saved_blob = resourcepack::g_packs.blob.len;
    let test_uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
    let payload = "PK\x03\x04test-zip-body";
    let blob_off = resourcepack::g_packs.blob.len;
    resourcepack::g_packs.blob.append(payload);
    resourcepack::g_packs.packs.push(resourcepack::PackEntry {
        uuid:        test_uuid,
        version:     "1.0.0",
        java_only:   true,
        size:        payload.len,
        sha256:      "0000000000000000000000000000000000000000000000000000000000000000",
        data_offset: blob_off,
        data_len:    payload.len,
    });

    var chead = resourcepack::PackHttpClient {};
    resourcepack::queue_http_pack_response(chead, "HEAD /resourcepacks/aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee.zip HTTP/1.1");
    assert(chead.header[9] == '2' && chead.header[10] == '0' && chead.header[11] == '0');
    assert(chead.pack_index == -1);

    assert(net::init() == 0);
    assert(resourcepack::start_pack_http("127.0.0.1", 24410));
    assert(resourcepack::pack_http_running());
    let cli = net::tcp_connect("127.0.0.1", 24410);
    assert(cli >= 0);
    let req = "GET /resourcepacks/aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee.zip HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n";
    assert(net::tcp_send(cli, req) == req.len);

    var resp: u8[>..] = [];
    var tries = 0;
    while tries < 200 {
        resourcepack::poll_pack_http();
        let got = net::tcp_recv(cli, resp, 1024);
        if got < 0 { break; }
        if resp.len >= 60 && resp[resp.len - payload.len..] == payload { break; }
        tries++;
    }
    assert(resp.len >= payload.len + 20);
    assert(resp[9] == '2' && resp[10] == '0' && resp[11] == '0');
    assert(resp[resp.len - payload.len..] == payload);

    net::close(cli);
    resourcepack::stop_pack_http();
    assert(!resourcepack::pack_http_running());

    while resourcepack::g_packs.packs.len > saved_packs { let _ = resourcepack::g_packs.packs.pop(); }
    while resourcepack::g_packs.blob.len > saved_blob { let _ = resourcepack::g_packs.blob.pop(); }
}

fn test_protocol_java_waypoints() {
    var s = java_proto::Server {};
    s.locator_bar = true;
    s.tick_count = 10;

    var pmgr = player::Manager {};
    let idx0 = player::spawn_player(pmgr, "WpOne", version::Edition.Java, 12.7, 64.2, -3.4, 0);
    let idx1 = player::spawn_player(pmgr, "WpTwo", version::Edition.Java, -5.1, 70.0, 8.9, 0);

    java_proto::ensure_waypoint_slots(s, pmgr);
    assert(s.waypoints.len == 2);

    let _ = java_proto::publish_player_waypoint(s, pmgr, idx0);
    assert(s.waypoints[idx0].tracked);
    assert(s.waypoints[idx0].x == 12 && s.waypoints[idx0].y == 64 && s.waypoints[idx0].z == -4);

    pmgr.players[idx0].sneaking = true;
    let _ = java_proto::publish_player_waypoint(s, pmgr, idx0);
    assert(!s.waypoints[idx0].tracked);
    pmgr.players[idx0].sneaking = false;

    let _ = java_proto::sync_player_waypoints(s, pmgr);
    assert(s.waypoints[idx0].tracked && s.waypoints[idx1].tracked);

    java_proto::prepare_respawn_waypoints(s, pmgr, idx0);
    assert(!s.waypoints[idx0].tracked);
    assert(s.waypoints[idx0].available_tick == 11);
    let _ = java_proto::publish_player_waypoint(s, pmgr, idx0);
    assert(!s.waypoints[idx0].tracked);
    s.tick_count = 11;
    let _ = java_proto::publish_player_waypoint(s, pmgr, idx0);
    assert(s.waypoints[idx0].tracked);
}

fn test_server_tick_state() {
    var rt = server::Runtime {};
    rt.ticks_executed = 1;

    server::record_tick_work(rt, -500000);
    assert(rt.last_tick_work_ns == 0 && rt.peak_tick_work_ns == 0 && server::current_mspt_x10(rt) == 0);

    rt = server::Runtime {};
    rt.ticks_executed = 2;
    for _ in server::MSPT_SAMPLE_WINDOW {
        server::record_tick_work(rt, 2000000);
    }
    assert(server::current_mspt_x10(rt) == 20);
    assert(rt.peak_tick_work_ns == 2000000);
    assert(rt.tick_work_samples == 0);

    var pmgr = player::Manager {};
    let p0 = player::spawn_player(pmgr, "OnlineA", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let p1 = player::spawn_player(pmgr, "OfflineB", version::Edition.Bedrock, 0.0, 64.0, 0.0, 0);
    pmgr.players[p1].online = false;
    assert(server::count_online_players(pmgr) == 1);
    pmgr.players[p0].online = false;
    assert(server::count_online_players(pmgr) == 0);
}
