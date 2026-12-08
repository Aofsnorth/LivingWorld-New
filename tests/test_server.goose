// End-to-end server integration tests: composition root, commands, plugin bus,
// projectiles, explosions, player persistence, ops/whitelist, resourcepack, and 20Hz ticks.
namespace test_server;

import std;
import os;
import binary;
import lw.core.net;
import lw.core.config;
import lw.core.version;
import lw.core.access;
import lw.gameplay.blocks;
import lw.gameplay.experience;
import lw.gameplay.item;
import lw.gameplay.anticheat;
import lw.gameplay.permission;
import lw.entity.drops;
import lw.entity.falling;
import lw.gameplay.container;
import lw.world.world;
import lw.world.fire;
import lw.world.redstone;
import lw.command.command;
import lw.entity.player;
import lw.entity.player.persistence;
import lw.entity.combat_sim;
import lw.entity.mob;
import lw.protocol.codec;
import lw.protocol.java;
import lw.protocol.java_packets;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;
import lw.protocol.crossplay;
import lw.protocol.resourcepack;
import lw.plugin.plugin;
import lw.server.server;
import lw.server.tick_state;
import lw.server.tick_boss_raid;
import lw.server.tick_world;
import lw.server.tick_players;
import test_core;

fn run_all() {
    test_plugin_bus();
    test_projectiles_and_explosions();
    test_player_persistence_access_and_packs();
    test_server_lifecycle_and_commands();
    test_fire_tick_wiring_icrs();
    test_w13b_09_mob_attrs_boss_raid_and_wire();
    test_anvil_impact_helmet_mobs_dims_and_level_event();
    test_ban_online_kick_routing();
    test_save_off_and_incremental_player_autosave();
    test_java_pose_reach_and_spawn_protection();
    test_java263_give_mob_spawn_and_join_chat_parity();
    test_java263_xp_set_and_container_close_parity();
    test_java263_command_feedback();
    test_headless_cross_edition_smoke();
    print("[PASS] test_server");
}

fn test_plugin_bus() {
    var bus = plugin::Bus {};
    plugin::register(bus, "AntiGrief", "1.0.0");
    bus.plugins[0].cancel_block_break = true;

    var ev1 = plugin::Event { kind: plugin::EventKind.BlockBreak, actor: "Steve" };
    assert(!plugin::dispatch(bus, ev1));
    assert(ev1.cancelled);

    var ev2 = plugin::Event { kind: plugin::EventKind.Chat, actor: "Steve", message: "hello" };
    assert(plugin::dispatch(bus, ev2));
    assert(bus.events_dispatched == 2);
}

fn test_projectiles_and_explosions() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 77);
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "Target", version::Edition.Java, 3.0, 4.0, 0.0, 0);

    var pstore = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile(pstore, 999, 0.0, 4.9, 0.0, 1.0, 0.05, 0.0, 6.0);
    var hits: i32 = 0;
    for _ in 5 { hits += combat_sim::tick_projectiles(pstore, w, pmgr); }
    assert(hits == 1 && pmgr.players[pidx].health == 14.0);

    // Explosion breaks dirt/grass but NOT bedrock
    world::set_block(w, 8, -60, 8, blocks::DIRT);
    world::set_block(w, 8, -59, 8, blocks::OBSIDIAN);
    let destroyed = combat_sim::explode(w, pmgr, 8.0, -60.0, 8.0, 2.5);
    assert(destroyed > 0);
    assert(world::get_block(w, 8, -60, 8) == blocks::AIR);
    assert(world::get_block(w, 8, -59, 8) == blocks::OBSIDIAN);
    assert(world::get_block(w, 8, -64, 8) == blocks::BEDROCK);
}

fn test_player_persistence_access_and_packs() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "PersistTest", version::Edition.Java, 12.0, 70.0, -4.0, 1);
    pmgr.players[idx].health = 15.0;
    pmgr.players[idx].xp_state.total_xp = 352;
    assert(player_persistence::save_player("worlds_test_tmp", pmgr.players[idx]));

    var pmgr2 = player::Manager {};
    let idx2 = player::spawn_player(pmgr2, "PersistTest", version::Edition.Java, 0.0, 0.0, 0.0, 0);
    assert(player_persistence::load_player("worlds_test_tmp", pmgr2.players[idx2]));
    assert(pmgr2.players[idx2].x == 12.0 && pmgr2.players[idx2].gamemode == 1 && pmgr2.players[idx2].xp_state.level == 16);
    let _ = delete_file("worlds_test_tmp/PersistTest.json");
    let _ = delete_dir("worlds_test_tmp");

    var ops = access::AccessList {};
    assert(access::load_file(ops, "config/ops.txt"));
    assert(write_file_atomic("worlds_test_tmp_ops.txt", "TestOperator\n"));
    var ops_fixture = access::AccessList {};
    assert(access::load_file(ops_fixture, "worlds_test_tmp_ops.txt"));
    assert(access::contains(ops_fixture, "TestOperator"));
    let _ = delete_file("worlds_test_tmp_ops.txt");

    var packs = resourcepack::Registry {};
    resourcepack::register_bytes(packs, "11111111-2222-3333-4444-555555555555", "1.0.0", "pack-bytes", true);
    assert(packs.packs.len == 1 && packs.packs[0].sha256.len == 64);
}

fn test_server_lifecycle_and_commands() {
    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 39355;
    cfg.bedrock.bind = "127.0.0.1";
    cfg.bedrock.port = 39332;

    var rt = server::Runtime {};
    var w = world::World {};
    var players = player::Manager {};
    var mobs = mob::Store {};
    var drop_store = drops::Store {};
    var containers = container::Store {};
    var perms = permission::Engine {};
    var plugins = plugin::Bus {};
    var java_srv = java_proto::Server {};

    server::init_server(rt, cfg, w, perms);
    assert(w.chunks.len == 0); // Lazy startup: no chunks pre-generated until first player/access

    let _ = player::spawn_player(players, "Alex", version::Edition.Bedrock, 0.0, 64.0, 0.0, 0);
    let r_ver = server::exec_command("console", true, "/lwversion", w, players, perms);
    assert(r_ver.ok && r_ver.output.len > 10);

    let r_gm = server::exec_command("Aofsnorth", false, "/gamemode creative Alex", w, players, perms);
    assert(r_gm.ok && players.players[0].gamemode == 1);

    let r_xp = server::exec_command("Aofsnorth", false, "/xp add Alex 352", w, players, perms);
    assert(r_xp.ok && players.players[0].xp_state.level == 16);

    let r_give = server::exec_command("Aofsnorth", false, "/give Alex furnace 2", w, players, perms);
    assert(r_give.ok && players.players[0].inventory[0].count == 2);

    let r_eff = server::exec_command("Aofsnorth", false, "/effect Alex regen 10 1", w, players, perms);
    assert(r_eff.ok && players.players[0].effects.len == 1 && players.players[0].effects[0].effect_id == player::EFFECT_REGEN);

    let r_eff_clr = server::exec_command("Aofsnorth", false, "/effect Alex clear", w, players, perms);
    assert(r_eff_clr.ok && players.players[0].effects.len == 0);

    let r_denied = server::exec_command("Alex", false, "/stop", w, players, perms);
    assert(!r_denied.ok && !r_denied.request_stop);

    let r_stop = server::exec_command("Aofsnorth", false, "/stop", w, players, perms);
    assert(r_stop.ok && r_stop.request_stop);

    assert(server::run_loop(rt, w, players, mobs, drop_store, containers, perms, java_srv, plugins, 5));
    assert(rt.ticks_executed == 5 && rt.stopped);
    server::stop_server(rt, w, java_srv, plugins);
}

fn send_java_uncompressed_play(fd: i64, pid: i32, payload: const u8[:]) {
    var inner: u8[>..] = [];
    codec::write_i32(inner, 0);
    codec::write_i32(inner, pid);
    inner.append(payload);
    var wire: u8[>..] = [];
    codec::write_i32(wire, inner.len as i32);
    wire.append(inner);
    assert(net::tcp_send(fd, wire) == wire.len);
}

fn send_bedrock_use_item(fd: i64, port: i32, seq: u32, action: i32, x: i32, y: i32, z: i32, face: u8, slot: i32) {
    var body: u8[>..] = [];
    codec::write_zigzag32(body, 0); // legacy_request_id
    body.push(0);                   // has_legacy = false
    codec::write_u32(body, 2);      // UseItem
    codec::write_u32(body, 0);      // actions = 0
    codec::write_zigzag32(body, action);
    body.push(0);                   // TriggerType
    codec::write_zigzag32(body, x);
    codec::write_zigzag32(body, y);
    codec::write_zigzag32(body, z);
    body.push(face);
    codec::write_zigzag32(body, slot);
    var batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(batch, bedrock_packets::PK_INVENTORY_TRANSACTION, body);
    var fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(fs, seq, seq, seq, batch);
    assert(net::udp_sendto(fd, "127.0.0.1", port, fs) == fs.len);
}

// End-to-end headless client smoke checks for Java 26.3 (Protocol 777) and Bedrock 26.66 (Protocol 2225):
// login, move, break/place block, and open chest & furnace in a shared cross-edition world.
fn test_headless_cross_edition_smoke() {
    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 39455;
    cfg.java.view_distance = 1;
    cfg.bedrock.bind = "127.0.0.1";
    cfg.bedrock.port = 39432;
    cfg.bedrock.auth_disabled = true;

    var w = world::World {};
    world::init(w, cfg.world, 12345);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};

    var saved_ops: u8[..64][>..] = [];
    for e in access::g_ops.entries { saved_ops.push(e); }
    access::g_ops.entries.clear();

    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    assert(java_proto::start(jsrv, cfg));
    jsrv.spawn_protection = 0; // isolate smoke test from global access::g_ops left by earlier suites
    access::g_ops.entries.clear();
    assert(bedrock_proto::start(bsrv, cfg));

    // --- 1. Java 26.3 (Protocol 777) headless client ---
    let jcli = net::tcp_connect("127.0.0.1", 39455);
    assert(jcli >= 0);
    var jhs: u8[>..] = [];
    codec::write_i32(jhs, 777);
    codec::write_string(jhs, "127.0.0.1");
    binary::write_u16be(jhs, 39455);
    codec::write_i32(jhs, 2); // Login
    var jls: u8[>..] = [];
    codec::write_string(jls, "SmokeJava");
    var jwire: u8[>..] = [];
    codec::frame_java_packet(jwire, 0x00, jhs);
    codec::frame_java_packet(jwire, 0x00, jls);
    assert(net::tcp_send(jcli, jwire) == jwire.len);

    var jbuf: u8[>..] = [];
    var tries = 0;
    while jbuf.len <= 16 && tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let _ = net::tcp_recv(jcli, jbuf, 1024);
        tries++;
    }
    let jidx = player::find_by_name(pmgr, "SmokeJava");
    assert(jidx >= 0);

    var empty: u8[>..] = [];
    send_java_uncompressed_play(jcli, 0x03, empty); // Login Acknowledged
    tries = 0;
    while tries < 300 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let _ = net::tcp_recv(jcli, jbuf, 4096);
        tries++;
    }
    send_java_uncompressed_play(jcli, java_packets::SB_CFG_FINISH, empty); // Enter Play
    tries = 0;
    while tries < 300 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let _ = net::tcp_recv(jcli, jbuf, 4096);
        tries++;
    }

    // Java Move
    pmgr.players[jidx].ac_profile.exempt = true;
    var jmv: u8[>..] = [];
    binary::write_f64be(jmv, 6.5);
    binary::write_f64be(jmv, 4.0);
    binary::write_f64be(jmv, 6.5);
    jmv.push(1);
    send_java_uncompressed_play(jcli, java_packets::SB_PLAY_MOVE_POS, jmv);
    tries = 0;
    while (pmgr.players[jidx].x != 6.5 || pmgr.players[jidx].z != 6.5) && tries < 1000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(pmgr.players[jidx].x == 6.5 && pmgr.players[jidx].z == 6.5);

    // Java Break & Place block
    world::set_block(w, 7, 4, 6, blocks::STONE);
    var jdig0: u8[>..] = [];
    codec::write_i32(jdig0, 0);
    binary::write_u64be(jdig0, codec::pack_pos(7, 4, 6));
    jdig0.push(1);
    codec::write_i32(jdig0, 1);
    send_java_uncompressed_play(jcli, java_packets::SB_PLAY_PLAYER_ACTION, jdig0);
    var jdig2: u8[>..] = [];
    codec::write_i32(jdig2, 3); // 26.3 STOP_DESTROY ordinal = 3
    binary::write_u64be(jdig2, codec::pack_pos(7, 4, 6));
    jdig2.push(1);
    codec::write_i32(jdig2, 2);
    send_java_uncompressed_play(jcli, java_packets::SB_PLAY_PLAYER_ACTION, jdig2);
    tries = 0;
    while world::get_block(w, 7, 4, 6) != blocks::AIR && tries < 1000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(world::get_block(w, 7, 4, 6) == blocks::AIR);

    world::set_block(w, 7, 3, 6, blocks::STONE);
    pmgr.players[jidx].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4 };
    var jplc: u8[>..] = [];
    codec::write_i32(jplc, 0);
    binary::write_u64be(jplc, codec::pack_pos(7, 3, 6));
    codec::write_i32(jplc, 1);
    binary::write_f32be(jplc, 0.5);
    binary::write_f32be(jplc, 1.0);
    binary::write_f32be(jplc, 0.5);
    jplc.push(0);
    jplc.push(0);
    codec::write_i32(jplc, 3);
    send_java_uncompressed_play(jcli, java_packets::SB_PLAY_USE_ITEM_ON, jplc);
    tries = 0;
    while world::get_block(w, 7, 4, 6) == blocks::AIR && tries < 1000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(world::get_block(w, 7, 4, 6) == blocks::COBBLESTONE);

    // Java Open Chest & Furnace
    world::set_block(w, 6, 4, 7, blocks::CHEST);
    var jch: u8[>..] = [];
    codec::write_i32(jch, 0);
    binary::write_u64be(jch, codec::pack_pos(6, 4, 7));
    codec::write_i32(jch, 1);
    binary::write_f32be(jch, 0.5);
    binary::write_f32be(jch, 0.5);
    binary::write_f32be(jch, 0.5);
    jch.push(0);
    jch.push(0);
    codec::write_i32(jch, 4);
    send_java_uncompressed_play(jcli, java_packets::SB_PLAY_USE_ITEM_ON, jch);
    tries = 0;
    while containers.chests.len == 0 && tries < 1000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(containers.chests.len >= 1);

    world::set_block(w, 7, 4, 7, blocks::FURNACE);
    var jfn: u8[>..] = [];
    codec::write_i32(jfn, 0);
    binary::write_u64be(jfn, codec::pack_pos(7, 4, 7));
    codec::write_i32(jfn, 1);
    binary::write_f32be(jfn, 0.5);
    binary::write_f32be(jfn, 0.5);
    binary::write_f32be(jfn, 0.5);
    jfn.push(0);
    jfn.push(0);
    codec::write_i32(jfn, 5);
    send_java_uncompressed_play(jcli, java_packets::SB_PLAY_USE_ITEM_ON, jfn);
    tries = 0;
    while containers.furnaces.len == 0 && tries < 1000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(containers.furnaces.len >= 1);

    // --- 2. Bedrock 26.66 (Protocol 2225) headless client ---
    let bcli = net::udp_bind("127.0.0.1", 39433);
    assert(bcli >= 0);

    var blogin: u8[>..] = [];
    binary::write_i32be(blogin, 2225);
    codec::write_string(blogin, "SmokeBedrock");
    var blogin_b: u8[>..] = [];
    bedrock_packets::wrap_game_batch(blogin_b, bedrock_packets::PK_LOGIN, blogin);
    var blogin_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(blogin_fs, 1, 1, 1, blogin_b);
    assert(net::udp_sendto(bcli, "127.0.0.1", 39432, blogin_fs) == blogin_fs.len);
    var bidx:   i64 = -1;
    var btries: i32 = 0;
    while bidx < 0 && btries < 2000 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        bidx = player::find_by_name(pmgr, "SmokeBedrock");
        if bidx < 0 && (btries % 25) == 24 { sleep_ms(1); }
        btries++;
    }
    assert(bidx >= 0);

    // Canonical Cereal empty/cached pack flow and stack acknowledgement.
    var brp: u8[>..] = [3, 25];
    brp.append("resourcepackstackfinished");
    var brp_b: u8[>..] = [];
    bedrock_packets::wrap_game_batch(brp_b, bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP, brp);
    var finished: u8[>..] = [2, 19];
    finished.append("downloadingfinished");
    var finished_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(finished_batch, bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP, finished);
    finished_batch.append(brp_b[2..]);
    var brp_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(brp_fs, 2, 2, 2, finished_batch);
    assert(net::udp_sendto(bcli, "127.0.0.1", 39432, brp_fs) == brp_fs.len);
    var rp_completed = false;
    var rptries: i32 = 0;
    while !rp_completed && rptries < 2000 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        for pi in bsrv.peers.len {
            if bsrv.peers[pi].active && bsrv.peers[pi].logged_in && bsrv.peers[pi].player_idx == bidx {
                rp_completed = bsrv.peers[pi].start_game_sent;
            }
        }
        if !rp_completed && (rptries % 25) == 24 { sleep_ms(1); }
        rptries++;
    }
    assert(rp_completed);

    var brcr: u8[>..] = [];
    codec::write_zigzag32(brcr, 4);
    var brcr_b: u8[>..] = [];
    bedrock_packets::wrap_game_batch(brcr_b, bedrock_packets::PK_REQUEST_CHUNK_RADIUS, brcr);
    var brcr_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(brcr_fs, 3, 3, 3, brcr_b);
    assert(net::udp_sendto(bcli, "127.0.0.1", 39432, brcr_fs) == brcr_fs.len);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }

    // Bedrock Move
    pmgr.players[bidx].ac_profile.exempt = true;
    var bai: u8[>..] = [];
    binary::write_f32le(bai, 0.0);
    binary::write_f32le(bai, 0.0);
    binary::write_f32le(bai, 10.5);
    binary::write_f32le(bai, 4.0);
    binary::write_f32le(bai, 10.5);
    codec::write_i64(bai, 0);
    codec::write_i64(bai, 10);
    var bai_b: u8[>..] = [];
    bedrock_packets::wrap_game_batch(bai_b, bedrock_packets::PK_PLAYER_AUTH_INPUT, bai);
    var bai_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(bai_fs, 4, 4, 4, bai_b);
    assert(net::udp_sendto(bcli, "127.0.0.1", 39432, bai_fs) == bai_fs.len);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(pmgr.players[bidx].x == 10.5 && pmgr.players[bidx].z == 10.5);

    // Bedrock Break & Place block
    world::set_block(w, 11, 4, 10, blocks::STONE);
    send_bedrock_use_item(bcli, 39432, 5, 2, 11, 4, 10, 1, 0); // BreakBlock
    var brk_tries: i32 = 0;
    while world::get_block(w, 11, 4, 10) != blocks::AIR && brk_tries < 1000 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        if world::get_block(w, 11, 4, 10) != blocks::AIR && (brk_tries % 25) == 24 { sleep_ms(1); }
        brk_tries++;
    }
    assert(world::get_block(w, 11, 4, 10) == blocks::AIR);

    world::set_block(w, 11, 3, 10, blocks::STONE);
    pmgr.players[bidx].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4 };
    send_bedrock_use_item(bcli, 39432, 6, 0, 11, 3, 10, 1, 0); // ClickBlock -> Place
    var plc_tries: i32 = 0;
    while world::get_block(w, 11, 4, 10) != blocks::COBBLESTONE && plc_tries < 1000 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        if world::get_block(w, 11, 4, 10) != blocks::COBBLESTONE && (plc_tries % 25) == 24 { sleep_ms(1); }
        plc_tries++;
    }
    assert(world::get_block(w, 11, 4, 10) == blocks::COBBLESTONE);

    // Bedrock Open Chest & Furnace
    let chests_before = containers.chests.len;
    world::set_block(w, 10, 4, 11, blocks::CHEST);
    send_bedrock_use_item(bcli, 39432, 7, 0, 10, 4, 11, 1, 0);
    var ch_tries: i32 = 0;
    while containers.chests.len <= chests_before && ch_tries < 1000 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        if containers.chests.len <= chests_before && (ch_tries % 25) == 24 { sleep_ms(1); }
        ch_tries++;
    }
    assert(containers.chests.len > chests_before);

    let furnaces_before = containers.furnaces.len;
    world::set_block(w, 11, 4, 11, blocks::FURNACE);
    send_bedrock_use_item(bcli, 39432, 8, 0, 11, 4, 11, 1, 0);
    var fn_tries: i32 = 0;
    while containers.furnaces.len <= furnaces_before && fn_tries < 1000 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        if containers.furnaces.len <= furnaces_before && (fn_tries % 25) == 24 { sleep_ms(1); }
        fn_tries++;
    }
    assert(containers.furnaces.len > furnaces_before);

    net::close(bcli);
    net::close(jcli);
    bedrock_proto::stop(bsrv);
    java_proto::stop(jsrv);
    access::g_ops.entries.clear();
    for e in saved_ops { access::g_ops.entries.push(e); }
}

fn test_fire_tick_wiring_icrs() {
    command::reset_gamerules();
    combat_sim::g_primed_tnt.items.clear();

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26701);
    var drain0: world::ScheduledTick[>..] = [];
    world::drain_due_fire(w, drain0);

    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "FireWatcher", version::Edition.Java, 10.5, 65.0, 10.5, 0);
    pmgr.players[pidx].dim = world::DIM_OVERWORLD;

    let fire_id = blocks::id_by_name("minecraft:fire");
    assert(fire_id != blocks::AIR);

    // 1. Live gamerule fire_spread_radius_around_player=0 skips fire ticking while rescheduling.
    assert(command::gamerule_set_int(command::g_gamerules, 5, 0));
    world::set_block(w, 6, 64, 6, blocks::STONE);
    world::set_block(w, 6, 65, 6, fire_id);
    for _ in 45 {
        world::tick(w);
        server::tick_due_fire(w, pmgr);
    }
    assert(world::get_block(w, 6, 65, 6) == fire_id);
    assert(world::has_scheduled_tick(w, world::DIM_OVERWORLD, 6, 65, 6, world::TICK_KIND_FIRE));

    // 2. Player dimension (fp.dim) gates Nether fire when fire_spread_radius_around_player > 0.
    assert(command::gamerule_set_int(command::g_gamerules, 5, 64));
    world::set_block_dim(w, world::DIM_NETHER, 10, 64, 10, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 10, 65, 10, fire_id);
    for _ in 120 {
        world::tick(w);
        server::tick_due_fire(w, pmgr);
    }
    // Player is still in Overworld -> Nether fire remained skipped at age 0.
    assert(world::get_block_dim(w, world::DIM_NETHER, 10, 65, 10) == fire_id);

    // Move player into Nether -> Nether fire now ticks and ages/burns out.
    pmgr.players[pidx].dim = world::DIM_NETHER;
    var nether_changed = false;
    for _ in 600 {
        world::tick(w);
        server::tick_due_fire(w, pmgr);
        if world::get_block_dim(w, world::DIM_NETHER, 10, 65, 10) != fire_id {
            nether_changed = true;
            break;
        }
    }
    assert(nether_changed);

    // 3. Fire burning TNT spawns primed TNT entities into combat_sim::g_primed_tnt.
    assert(command::gamerule_set_int(command::g_gamerules, 5, -1));
    world::set_block(w, 20, 64, 20, blocks::NETHERRACK);
    world::set_block(w, 20, 65, 20, fire_id);
    world::set_block(w, 21, 65, 20, blocks::TNT);
    world::set_block(w, 19, 65, 20, blocks::TNT);
    world::set_block(w, 20, 65, 21, blocks::TNT);
    world::set_block(w, 20, 65, 19, blocks::TNT);
    world::set_block(w, 20, 66, 20, blocks::TNT);
    var tnt_spawned = false;
    for _ in 1200 {
        world::tick(w);
        server::tick_due_fire(w, pmgr);
        if combat_sim::g_primed_tnt.items.len > 0 {
            tnt_spawned = true;
            break;
        }
    }
    assert(tnt_spawned);

    combat_sim::g_primed_tnt.items.clear();
    command::reset_gamerules();
}

fn test_w13b_09_mob_attrs_boss_raid_and_wire() {
    // 1. Java UpdateAttributes (134) on mob spawn & delta movement packets (54 / 55)
    var mstore = mob::Store {};
    let zid = mob::spawn_by_id(mstore, mob::MOB_ZOMBIE, 10.0, 64.0, 10.0);
    assert(zid > 0 && mstore.mobs.len == 1);
    var attr_pkt: u8[>..] = [];
    java_packets::encode_mob_attributes(attr_pkt, mstore.mobs[0]);
    let alen, aoff, aok = codec::read_i32(attr_pkt, 0);
    assert(aok && alen > 0);
    let apid, _, apok = codec::read_i32(attr_pkt, aoff);
    assert(apok && apid == java_packets::CB_PLAY_UPDATE_ATTRIBUTES);

    var dpos: u8[>..] = [];
    java_packets::encode_move_entity_pos(dpos, zid, 512, 0, -256, true);
    let dplen, dpoff, dpok = codec::read_i32(dpos, 0);
    let dppid, dppn, dppok = codec::read_i32(dpos, dpoff);
    let dpeid, dpen, dpeok = codec::read_i32(dpos, dpoff + dppn);
    let dpprop, dpprn, dpprok = codec::read_i32(dpos, dpoff + dppn + dpen);
    assert(dpok && dppok && dpeok && dpprok && dppid == java_packets::CB_PLAY_MOVE_ENTITY_POS);
    assert(dpeid == zid && dpprop == 1); // packProperties(onGround=true, stepCount=0)
    assert(dplen == dppn + dpen + dpprn + 6); // VecDelta.Linear: 3x i16be, no trailing bool

    var dposrot: u8[>..] = [];
    java_packets::encode_move_entity_pos_rot(dposrot, zid, 512, 0, -256, 90.0, 15.0, true);
    let drlen, droff, drok = codec::read_i32(dposrot, 0);
    let drpid, drpn, drpok = codec::read_i32(dposrot, droff);
    let dreid, dren, dreok = codec::read_i32(dposrot, droff + drpn);
    let drprop, drprn, drprok = codec::read_i32(dposrot, droff + drpn + dren);
    assert(drok && drpok && dreok && drprok && drpid == java_packets::CB_PLAY_MOVE_ENTITY_POS_ROT);
    assert(dreid == zid && drprop == 1); // packProperties(onGround=true, stepCount=0)
    assert(drlen == drpn + dren + drprn + 8); // VecDelta.Linear (6) + yRot (1) + xRot (1)

    // 2. Java Slot potion_contents component (53) & infinite/hideParticles MobEffect wire
    let pot_iid = item::id_by_name("minecraft:potion");
    var slot_pkt: u8[>..] = [];
    java_packets::encode_set_container_slot_stack(
        slot_pkt, 0, 1, 36,
        item::ItemStack { item_id: pot_iid, count: 1, potion_id: 19 },
    );
    assert(slot_pkt.len > 12);

    var j_eff: u8[>..] = [];
    java_packets::encode_update_mob_effect(j_eff, 101, 0, 1, -1, 0x04);
    assert(j_eff.len > 8 && j_eff[j_eff.len - 1] == 0x04);
    var b_eff: u8[>..] = [];
    bedrock_packets::encode_mob_effect(b_eff, 101, 1, 1, 1, false, -1, 10);
    assert(b_eff.len > 8);

    // 3. Server-loop Boss (EnderDragon & Wither) + Raid BossBar + Spawners wiring
    var st = server::BossRaidState {};
    var rt = server::Runtime {};
    rt.cfg = config::default_config();
    var w = world::World {};
    world::init(w, rt.cfg.world, 2603);
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "BossHero", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = mob::spawn_by_id(mstore, mob::MOB_VILLAGER, 2.0, 64.0, 2.0);
    var jsrv = java_proto::Server {};

    server::start_ender_dragon(st, false);
    server::start_wither(st, 5.0, 66.0, 5.0);
    let ridx = server::start_village_raid(st, pmgr.players[pidx].entity_id, 0.0, 64.0, 0.0, 2, 1, 2);
    assert(ridx >= 0);

    server::tick_boss_raid_and_spawners(st, rt, w, pmgr, mstore, jsrv, true);
    assert(st.dragon_bar_added && st.wither_bar_added && st.raid_bar_added);
    assert(st.boss_bar_events >= 3);
}

fn test_anvil_impact_helmet_mobs_dims_and_level_event() {
    assert(java_packets::LEVEL_EVENT_SOUND_ANVIL_BROKEN == 1029);
    assert(java_packets::LEVEL_EVENT_SOUND_ANVIL_LAND == 1031);
    assert(bedrock_packets::LEVEL_EVENT_SOUND_ANVIL_BROKEN == 1020);
    assert(bedrock_packets::LEVEL_EVENT_SOUND_ANVIL_LAND == 1022);

    var rt = server::Runtime {};
    var players = player::Manager {};
    var mobs = mob::Store {};
    var java_srv = java_proto::Server {};

    // 1. Helmeted player receives 25% reduced damage and max(1, floor(raw / 4)) durability loss
    let p_helm = player::spawn_player(players, "AnvilHelm", version::Edition.Java, 5.5, 64.0, 5.5, 0);
    let iron_helm = item::id_by_name("minecraft:iron_helmet");
    assert(iron_helm != item::ITEM_AIR);
    players.players[p_helm].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: iron_helm, count: 1, durability: 0 };

    // 2. Nearly-broken leather helmet breaks on anvil impact (durability 52 + 4 >= 55)
    let p_brk = player::spawn_player(players, "AnvilBreak", version::Edition.Java, 10.5, 64.0, 10.5, 0);
    let leather_helm = item::id_by_name("minecraft:leather_helmet");
    assert(leather_helm != item::ITEM_AIR);
    players.players[p_brk].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: leather_helm, count: 1, durability: 52 };

    // 3. Creative player takes 0 damage and 0 helmet wear
    let p_cre = player::spawn_player(players, "AnvilCreative", version::Edition.Java, 15.5, 64.0, 15.5, 1);
    players.players[p_cre].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: iron_helm, count: 1, durability: 0 };

    // 4. Unhelmeted player in Nether (dim = -1) takes full anvil damage; Overworld bystander at same coords takes 0
    let p_nether = player::spawn_player(players, "AnvilNether", version::Edition.Bedrock, 20.5, 64.0, 20.5, 0);
    players.players[p_nether].dim = world::DIM_NETHER;
    let p_ow_safe = player::spawn_player(players, "AnvilOwSafe", version::Edition.Java, 20.5, 64.0, 20.5, 0);

    // 5. Intersecting mob in End (dim = 1) takes anvil damage and I-frames
    let mob_id = mob::spawn_by_id(mobs, mob::MOB_ZOMBIE, 25.5, 64.0, 25.5);
    assert(mob_id > 0 && mobs.mobs.len == 1);
    mobs.mobs[0].dim = world::DIM_END;
    let mob_hp_before = mobs.mobs[0].health;
    let mob_ow_id = mob::spawn_by_id(mobs, mob::MOB_ZOMBIE, 25.5, 64.0, 25.5);
    assert(mob_ow_id > 0 && mobs.mobs.len == 2);
    let mob_ow_hp = mobs.mobs[1].health;

    var impacts: falling::AnvilImpact[>..] = [];
    impacts.push(falling::AnvilImpact { dim: world::DIM_OVERWORLD, x: 5, y: 64, z: 5, fall_distance: 9.0, damage: 16.0, degraded: false, destroyed: false });
    impacts.push(falling::AnvilImpact { dim: world::DIM_OVERWORLD, x: 10, y: 64, z: 10, fall_distance: 9.0, damage: 16.0, degraded: true, destroyed: true });
    impacts.push(falling::AnvilImpact { dim: world::DIM_OVERWORLD, x: 15, y: 64, z: 15, fall_distance: 9.0, damage: 16.0, degraded: false, destroyed: false });
    impacts.push(falling::AnvilImpact { dim: world::DIM_NETHER, x: 20, y: 64, z: 20, fall_distance: 5.0, damage: 8.0, degraded: false, destroyed: false });
    impacts.push(falling::AnvilImpact { dim: world::DIM_END, x: 25, y: 64, z: 25, fall_distance: 6.0, damage: 10.0, degraded: true, destroyed: false });

    server::dispatch_anvil_impacts(rt, players, mobs, java_srv, impacts);

    assert(players.players[p_helm].health == 8.0);
    assert(players.players[p_helm].inventory[player::SLOT_HELMET].durability == 4);
    assert(players.players[p_brk].health == 8.0);
    assert(item::is_empty(players.players[p_brk].inventory[player::SLOT_HELMET]));
    assert(players.players[p_cre].health == 20.0);
    assert(players.players[p_cre].inventory[player::SLOT_HELMET].durability == 0);
    assert(players.players[p_nether].health == 12.0 && players.players[p_nether].pending_hurt);
    assert(players.players[p_ow_safe].health == 20.0 && !players.players[p_ow_safe].pending_hurt);
    assert(mobs.mobs[0].health == mob_hp_before - 10.0 && mobs.mobs[0].invuln_ticks == 10);
    assert(mobs.mobs[1].health == mob_ow_hp && mobs.mobs[1].invuln_ticks == 0);

    // 6. Verify Java LevelEvent 1031 (land) and 1029 (broken) wire broadcast
    var wire_srv = java_proto::Server {};
    let lfd = net::tcp_listen("127.0.0.1", 26610);
    assert(lfd >= 0);
    let cfd = net::tcp_connect("127.0.0.1", 26610);
    assert(cfd >= 0);
    var sfd: i64 = -1;
    for _ in 50 {
        let afd = net::tcp_accept(lfd);
        if afd >= 0 { sfd = afd; break; }
        sleep_ms(1);
    }
    assert(sfd >= 0);
    wire_srv.conns.push(java_proto::JavaConn { fd: sfd, state: java_proto::ConnState.Play, player_idx: 0 });

    var ev_impacts: falling::AnvilImpact[>..] = [];
    ev_impacts.push(falling::AnvilImpact { dim: world::DIM_OVERWORLD, x: 3, y: 64, z: 4, fall_distance: 5.0, damage: 0.0, degraded: false, destroyed: false });
    ev_impacts.push(falling::AnvilImpact { dim: world::DIM_OVERWORLD, x: 3, y: 64, z: 4, fall_distance: 20.0, damage: 0.0, degraded: true, destroyed: true });
    server::dispatch_anvil_impacts(rt, players, mobs, wire_srv, ev_impacts);
    java_proto::flush_all_tx(wire_srv);

    var rx: u8[>..] = [];
    for _ in 50 {
        let got = net::tcp_recv(cfd, rx, 1024);
        if got > 0 && rx.len >= 38 { break; }
        sleep_ms(1);
    }
    var expected_land: u8[>..] = [];
    java_packets::encode_level_event(expected_land, java_packets::LEVEL_EVENT_SOUND_ANVIL_LAND, 3, 64, 4, 0, false);
    var expected_broken: u8[>..] = [];
    java_packets::encode_level_event(expected_broken, java_packets::LEVEL_EVENT_SOUND_ANVIL_BROKEN, 3, 64, 4, 0, false);
    assert(rx.len == expected_land.len + expected_broken.len);
    assert(rx[..expected_land.len] == expected_land);
    assert(rx[expected_land.len..] == expected_broken);

    net::close(cfd);
    net::close(sfd);
    net::close(lfd);
}

fn accept_loopback_pair(lfd: i64, port: i32) -> i64, i64 {
    let cfd = net::tcp_connect("127.0.0.1", port);
    assert(cfd >= 0);
    var sfd: i64 = -1;
    for _ in 50 {
        let afd = net::tcp_accept(lfd);
        if afd >= 0 {
            sfd = afd;
            break;
        }
        sleep_ms(1);
    }
    assert(sfd >= 0);
    return cfd, sfd;
}

fn test_ban_online_kick_routing() {
    command::reset_bans();
    command::reset_ip_bans();

    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = false;
    var rt = server::Runtime {};
    var w = world::World {};
    var perms = permission::Engine {};
    server::init_server(rt, cfg, w, perms);
    permission::set_op_level(perms, "JavaAdmin", permission::OP_LEVEL_OWNER);
    permission::set_op_level(perms, "BedrockAdmin", permission::OP_LEVEL_OWNER);

    var players = player::Manager {};
    var mobs = mob::Store {};
    let j_admin = player::spawn_player(players, "JavaAdmin", version::Edition.Java, 0.0, 64.0, 0.0, 1);
    let j_con_v = player::spawn_player(players, "JavaVictim", version::Edition.Java, 1.0, 64.0, 0.0, 0);
    let j_cmd_v = player::spawn_player(players, "JavaRouterVictim", version::Edition.Java, 2.0, 64.0, 0.0, 0);
    let b_admin = player::spawn_player(players, "BedrockAdmin", version::Edition.Bedrock, 3.0, 64.0, 0.0, 1);
    let b_con_v = player::spawn_player(players, "BedrockVictim", version::Edition.Bedrock, 4.0, 64.0, 0.0, 0);
    let b_ip_a = player::spawn_player(players, "IpPeerA", version::Edition.Bedrock, 5.0, 64.0, 0.0, 0);
    let b_ip_b = player::spawn_player(players, "IpPeerB", version::Edition.Bedrock, 6.0, 64.0, 0.0, 0);
    let b_safe = player::spawn_player(players, "SafePeer", version::Edition.Bedrock, 7.0, 64.0, 0.0, 0);
    let b_cmd_v = player::spawn_player(players, "BedrockRouterVictim", version::Edition.Bedrock, 8.0, 64.0, 0.0, 0);

    var java_srv = java_proto::Server {};
    let lfd = net::tcp_listen("127.0.0.1", 26612);
    assert(lfd >= 0);
    let c0, s0 = accept_loopback_pair(lfd, 26612);
    let c1, s1 = accept_loopback_pair(lfd, 26612);
    let c2, s2 = accept_loopback_pair(lfd, 26612);
    java_srv.conns.push(java_proto::JavaConn { fd: s0, state: java_proto::ConnState.Play, username: "JavaAdmin", player_idx: j_admin, entity_id: players.players[j_admin].entity_id });
    java_srv.conns.push(java_proto::JavaConn { fd: s1, state: java_proto::ConnState.Play, username: "JavaVictim", player_idx: j_con_v, entity_id: players.players[j_con_v].entity_id });
    java_srv.conns.push(java_proto::JavaConn { fd: s2, state: java_proto::ConnState.Play, username: "JavaRouterVictim", player_idx: j_cmd_v, entity_id: players.players[j_cmd_v].entity_id });

    rt.bedrock_srv.peers.push(bedrock_proto::BedrockPeer { host: "192.0.2.30", connected: true, logged_in: true, spawned: true, player_idx: b_admin, entity_id: players.players[b_admin].entity_id, active: true });
    rt.bedrock_srv.peers.push(bedrock_proto::BedrockPeer { host: "192.0.2.40", connected: true, logged_in: true, spawned: true, player_idx: b_con_v, entity_id: players.players[b_con_v].entity_id, active: true });
    rt.bedrock_srv.peers.push(bedrock_proto::BedrockPeer { host: "192.0.2.10", connected: true, logged_in: true, spawned: true, player_idx: b_ip_a, entity_id: players.players[b_ip_a].entity_id, active: true });
    rt.bedrock_srv.peers.push(bedrock_proto::BedrockPeer { host: "192.0.2.10", connected: true, logged_in: true, spawned: true, player_idx: b_ip_b, entity_id: players.players[b_ip_b].entity_id, active: true });
    rt.bedrock_srv.peers.push(bedrock_proto::BedrockPeer { host: "192.0.2.20", connected: true, logged_in: true, spawned: true, player_idx: b_safe, entity_id: players.players[b_safe].entity_id, active: true });
    rt.bedrock_srv.peers.push(bedrock_proto::BedrockPeer { host: "192.0.2.50", connected: true, logged_in: true, spawned: true, player_idx: b_cmd_v, entity_id: players.players[b_cmd_v].entity_id, active: true });

    // Console /ban disconnects online Java and Bedrock targets.
    let r_bj = command::dispatch("console", true, "/ban JavaVictim griefing", w, players, perms);
    assert(r_bj.ok && r_bj.action == command::CommandActionKind.BanPlayer);
    server::apply_console_command_result(r_bj, rt, w, players, mobs, perms, java_srv);
    assert(java_srv.conns[1].state == java_proto::ConnState.Closed && java_srv.conns[1].tx_error);
    assert(java_srv.conns[0].state == java_proto::ConnState.Play && !java_srv.conns[0].tx_error);

    let r_bb = command::dispatch("console", true, "/ban BedrockVictim griefing", w, players, perms);
    assert(r_bb.ok && r_bb.action == command::CommandActionKind.BanPlayer);
    server::apply_console_command_result(r_bb, rt, w, players, mobs, perms, java_srv);
    assert(!rt.bedrock_srv.peers[1].active && !players.players[b_con_v].online);

    // Console /ban-ip kicks all Bedrock peers whose host matches target_name, sparing others.
    let r_bip = command::dispatch("console", true, "/ban-ip 192.0.2.10 spam", w, players, perms);
    assert(r_bip.ok && r_bip.action == command::CommandActionKind.BanPlayer);
    server::apply_console_command_result(r_bip, rt, w, players, mobs, perms, java_srv);
    assert(!rt.bedrock_srv.peers[2].active && !players.players[b_ip_a].online);
    assert(!rt.bedrock_srv.peers[3].active && !players.players[b_ip_b].online);
    assert(rt.bedrock_srv.peers[4].active && players.players[b_safe].online);

    // Java chat command router handles BanPlayer.
    var jcmd: u8[>..] = [];
    codec::write_string(jcmd, "ban JavaRouterVictim rule");
    java_proto::handle_java_chat_cmd(java_srv, java_srv.conns[0], jcmd, w, players, perms, mobs);
    assert(java_srv.conns[2].state == java_proto::ConnState.Closed && java_srv.conns[2].tx_error);
    assert(java_srv.conns[0].state == java_proto::ConnState.Play && !java_srv.conns[0].tx_error);

    // Bedrock command router handles both /ban and /ban-ip.
    var bcmd_u: u8[>..] = [];
    codec::write_string(bcmd_u, "/ban BedrockRouterVictim rule");
    bedrock_proto::handle_bedrock_command_request(rt.bedrock_srv, 0, bcmd_u, w, players, perms, mobs);
    assert(!rt.bedrock_srv.peers[5].active && !players.players[b_cmd_v].online);

    var bcmd_ip: u8[>..] = [];
    codec::write_string(bcmd_ip, "/ban-ip 192.0.2.20 flood");
    bedrock_proto::handle_bedrock_command_request(rt.bedrock_srv, 0, bcmd_ip, w, players, perms, mobs);
    assert(!rt.bedrock_srv.peers[4].active && !players.players[b_safe].online);
    assert(rt.bedrock_srv.peers[0].active && players.players[b_admin].online);

    net::close(c0);
    net::close(s0);
    net::close(c1);
    net::close(s1);
    net::close(c2);
    net::close(s2);
    net::close(lfd);
    command::reset_bans();
    command::reset_ip_bans();
}

fn delete_saved_player_file(pdir: const u8[:], p: player::Player&) {
    var uuid_buf: u8[>..] = [];
    player::format_uuid(p.uuid, uuid_buf);
    var path: u8[>..] = [];
    format(path, pdir, "/", uuid_buf, ".json");
    let _ = delete_file(path);
}

fn test_save_off_and_incremental_player_autosave() {
    command::reset_admin_state();
    let wdir = "worlds_test_w12_autosave_tmp";
    let pdir = "worlds_test_w12_autosave_tmp/playerdata";

    var cfg = config::default_config();
    cfg.world.world_type = "superflat";
    cfg.world.persistence = true;
    cfg.world.directory = "worlds_test_w12_autosave_tmp";
    cfg.world.autosave_seconds = 1;
    cfg.extensions.enabled = false;

    var rt = server::Runtime {};
    var w = world::World {};
    var perms = permission::Engine {};
    var players = player::Manager {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    var java_srv = java_proto::Server {};
    server::init_server(rt, cfg, w, perms);

    world::set_block(w, 1, 4, 1, blocks::SNOW_BLOCK);
    let cidx = world::find_chunk(w, 0, 0);
    assert(cidx >= 0 && w.chunks[cidx].dirty);

    let p0 = player::spawn_player(players, "AutoP0", version::Edition.Java, 1.0, 64.0, 0.0, 0);
    let p_off = player::spawn_player(players, "AutoOff", version::Edition.Java, 2.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(players, "AutoP1", version::Edition.Java, 3.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(players, "AutoP2", version::Edition.Java, 4.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(players, "AutoP3", version::Edition.Java, 5.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(players, "AutoP4", version::Edition.Java, 6.0, 64.0, 0.0, 0);
    let p5 = player::spawn_player(players, "AutoP5", version::Edition.Java, 7.0, 64.0, 0.0, 0);
    // Mark AutoOff offline after spawning all slots so VP-PF07 slot recycling does not reuse p_off for AutoP1.
    players.players[p_off].online = false;

    // 1. /save-off gates periodic autosave while preserving manual /save-all.
    let r_off = command::dispatch("console", true, "/save-off", w, players, perms);
    assert(r_off.ok && !command::g_autosave_enabled);
    rt.ticks_executed = 20;
    server::tick_maintenance_phase(rt, w, players, mobs, containers, perms, java_srv, true, 6, clock_ns());
    assert(!rt.autosave_pending && rt.autosave_player_cursor == 0 && w.chunks[cidx].dirty);

    let r_all = command::dispatch("console", true, "/save-all", w, players, perms);
    assert(r_all.ok && !w.chunks[cidx].dirty);

    // 2. /save-on resumes incremental player autosave (<= 4 online players per tick).
    let r_on = command::dispatch("console", true, "/save-on", w, players, perms);
    assert(r_on.ok && command::g_autosave_enabled);
    rt.ticks_executed = 20;
    server::tick_maintenance_phase(rt, w, players, mobs, containers, perms, java_srv, true, 6, clock_ns());
    assert(rt.autosave_pending && rt.autosave_player_cursor > 0 && rt.autosave_player_cursor <= 5);

    var probe0 = player::Player { uuid: players.players[p0].uuid };
    var probe_off = player::Player { uuid: players.players[p_off].uuid };
    var probe5 = player::Player { uuid: players.players[p5].uuid };
    assert(player_persistence::load_player_by_uuid(pdir, probe0) && probe0.x == 1.0);
    assert(!player_persistence::load_player_by_uuid(pdir, probe_off));
    assert(!player_persistence::load_player_by_uuid(pdir, probe5));

    var ticks_needed: i32 = 1;
    while rt.autosave_pending && ticks_needed < 8 {
        rt.ticks_executed++;
        server::tick_maintenance_phase(rt, w, players, mobs, containers, perms, java_srv, true, 6, clock_ns());
        ticks_needed++;
    }
    assert(!rt.autosave_pending && rt.autosave_player_cursor == 0 && ticks_needed >= 2);
    assert(player_persistence::load_player_by_uuid(pdir, probe5) && probe5.x == 7.0);
    assert(!player_persistence::load_player_by_uuid(pdir, probe_off));

    // 3. Deterministic cursor progression: 4-player batch skips offline slot, then resets to 0.
    let b1, m1 = server::save_players_budgeted(rt, players, 4, 60000000000);
    assert(b1 == 4 && m1 && rt.autosave_player_cursor == 5);
    let b2, m2 = server::save_players_budgeted(rt, players, 4, 60000000000);
    assert(b2 == 2 && !m2 && rt.autosave_player_cursor == 0);

    // 4. Exhausted budget stops after first online player and keeps forward progress.
    let bz, mz = server::save_players_budgeted(rt, players, 4, 0);
    assert(bz == 1 && mz && rt.autosave_player_cursor == 2);

    // 5. Mid-cycle /save-off pauses an active autosave without advancing cursor.
    rt.autosave_pending = true;
    assert(command::dispatch("console", true, "/save-off", w, players, perms).ok);
    rt.ticks_executed = 40;
    server::tick_maintenance_phase(rt, w, players, mobs, containers, perms, java_srv, true, 6, clock_ns());
    assert(rt.autosave_pending && rt.autosave_player_cursor == 2);

    command::reset_admin_state();
    for &p in players.players {
        delete_saved_player_file(pdir, p);
    }
    let _ = delete_dir(pdir);
    let _ = delete_file("worlds_test_w12_autosave_tmp/dimensions/region/r.0.0.lwr");
    let _ = delete_dir("worlds_test_w12_autosave_tmp/dimensions/region");
    let _ = delete_file("worlds_test_w12_autosave_tmp/dimensions/level.json");
    let _ = delete_dir("worlds_test_w12_autosave_tmp/dimensions");
    let _ = delete_dir(wdir);
}

fn test_java_pose_reach_and_spawn_protection() {
    // 1. Pose eye-height values and precedence (sleeping > swim/elytra > sneak > stand).
    assert(anticheat::player_eye_height(false, false, false, false) == 1.62);
    assert(anticheat::player_eye_height(true, false, false, false) == 1.27);
    assert(anticheat::player_eye_height(false, true, false, false) == 0.4);
    assert(anticheat::player_eye_height(false, false, true, false) == 0.4);
    assert(anticheat::player_eye_height(false, false, false, true) == 0.2);
    assert(anticheat::player_eye_height(true, true, true, true) == 0.2);
    assert(anticheat::player_eye_height(true, false, true, false) == 0.4);

    let prev_ac_enabled = anticheat::g_engine.cfg.enabled;
    anticheat::g_engine.cfg.enabled = true;

    // 2. Direct pose-aware reach discrimination (player feet at y=10.0, overhead block center y=17.5,
    //    underfoot block center y=4.5, survival MAX_REACH_SURVIVAL=6.0).
    var prof = anticheat::Profile {};
    assert(anticheat::check_player_block_reach_dim_eye(0, 0.5, 10.0, 0.5, 1.62, 0, 0, 17, 0, false, prof));
    assert(!anticheat::check_player_block_reach_dim_eye(0, 0.5, 10.0, 0.5, 1.27, 0, 0, 17, 0, false, prof));
    assert(!anticheat::check_player_block_reach_dim_eye(0, 0.5, 10.0, 0.5, 0.4, 0, 0, 17, 0, false, prof));
    assert(!anticheat::check_player_block_reach_dim_eye(0, 0.5, 10.0, 0.5, 0.2, 0, 0, 17, 0, false, prof));
    // Underfoot: standing (dy=7.12) rejected, swimming (dy=5.90) & sleeping (dy=5.70) accepted.
    assert(!anticheat::check_player_block_reach_dim_eye(0, 0.5, 10.0, 0.5, 1.62, 0, 0, 4, 0, false, prof));
    assert(anticheat::check_player_block_reach_dim_eye(0, 0.5, 10.0, 0.5, 0.4, 0, 0, 4, 0, false, prof));
    assert(anticheat::check_player_block_reach_dim_eye(0, 0.5, 10.0, 0.5, 0.2, 0, 0, 4, 0, false, prof));
    // Cross-dimension always rejected.
    assert(!anticheat::check_player_block_reach_dim_eye(0, 0.5, 10.0, 0.5, 1.62, world::DIM_NETHER, 0, 11, 0, false, prof));

    // 3. End-to-end Java break, place, and interact reach honor pose flags.
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 404);
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "PoseTester", version::Edition.Java, 0.5, 10.0, 0.5, 0);
    var drop_store = drops::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server {};
    jsrv.spawn_protection = 0;
    var conn = java_proto::JavaConn {
        fd:         -1,
        state:      java_proto::ConnState.Play,
        player_idx: pidx,
        entity_id:  pmgr.players[pidx].entity_id,
    };

    // within_block_interact_reach: AABB nearest y=17.0, survival range < 5.5.
    assert(java_proto::within_block_interact_reach(pmgr.players[pidx], 0, 17, 0));
    pmgr.players[pidx].sneaking = true;
    assert(!java_proto::within_block_interact_reach(pmgr.players[pidx], 0, 17, 0));
    pmgr.players[pidx].sneaking = false;
    pmgr.players[pidx].elytra_flying = true;
    assert(!java_proto::within_block_interact_reach(pmgr.players[pidx], 0, 17, 0));
    pmgr.players[pidx].elytra_flying = false;
    pmgr.players[pidx].sleeping = true;
    assert(!java_proto::within_block_interact_reach(pmgr.players[pidx], 0, 17, 0));
    pmgr.players[pidx].sleeping = false;

    // Break overhead stone at (0, 17, 0): rejected when sneaking/elytra/sleeping, allowed standing.
    var stop_dig: u8[>..] = [];
    codec::write_i32(stop_dig, 3); // STOP_DESTROY
    binary::write_u64be(stop_dig, codec::pack_pos(0, 17, 0));
    stop_dig.push(0);
    codec::write_i32(stop_dig, 1);
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 17, 0, blocks::STONE);

    pmgr.players[pidx].sneaking = true;
    java_proto::handle_play_player_action(jsrv, conn, stop_dig, w, pmgr, drop_store, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 17, 0) == blocks::STONE);
    pmgr.players[pidx].sneaking = false;

    pmgr.players[pidx].elytra_flying = true;
    java_proto::handle_play_player_action(jsrv, conn, stop_dig, w, pmgr, drop_store, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 17, 0) == blocks::STONE);
    pmgr.players[pidx].elytra_flying = false;

    pmgr.players[pidx].sleeping = true;
    java_proto::handle_play_player_action(jsrv, conn, stop_dig, w, pmgr, drop_store, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 17, 0) == blocks::STONE);
    pmgr.players[pidx].sleeping = false;

    java_proto::handle_play_player_action(jsrv, conn, stop_dig, w, pmgr, drop_store, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 17, 0) == blocks::AIR);

    // Place cobblestone at (0, 17, 0) on top of (0, 16, 0): rejected while swimming, allowed standing.
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 16, 0, blocks::STONE);
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 2 };
    pmgr.players[pidx].swimming = true;
    java_proto::place_java_block(jsrv, conn, 0, 0, 16, 0, 1, 1.0, blocks::STONE, w, pmgr, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 17, 0) == blocks::AIR);
    assert(pmgr.players[pidx].inventory[0].count == 2);

    pmgr.players[pidx].swimming = false;
    java_proto::place_java_block(jsrv, conn, 0, 0, 16, 0, 1, 1.0, blocks::STONE, w, pmgr, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 17, 0) == blocks::COBBLESTONE);
    assert(pmgr.players[pidx].inventory[0].count == 1);

    // 4. Unified spawn protection SSoT via permission::Engine.
    w.spawn_x = 10;
    w.spawn_z = -20;
    jsrv.spawn_protection = 16;
    var perms = permission::Engine {};
    permission::init_defaults(perms);

    // No ops exist -> protection disabled.
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "Guest", 10, -20));

    // Level-1 op enables protection and bypasses (case-insensitive); level-0 user does not bypass.
    permission::set_op_level(perms, "BypassOp", permission::OP_LEVEL_BYPASS);
    permission::set_op_level(perms, "ZeroUser", permission::OP_LEVEL_NONE);
    assert(java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "Guest", 10, -20));
    assert(java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "ZeroUser", 10, -20));
    assert(java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "Guest", 26, -4));
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "Guest", 27, -20));
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "Guest", 10, -37));
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "Guest", 2147483647, -20));
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_NETHER, "Guest", 10, -20));
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_END, "Guest", 10, -20));
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "BypassOp", 10, -20));
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "bypassop", 10, -20));

    jsrv.spawn_protection = 0;
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "Guest", 10, -20));
    jsrv.spawn_protection = -4;
    assert(!java_proto::is_java_spawn_protected_with_perms(jsrv, w, perms, world::DIM_OVERWORLD, "Guest", 10, -20));
    jsrv.spawn_protection = 16;

    // 5. Preserved 6-arg is_java_spawn_protected wrapper delegates via permission::Engine SSoT.
    // Uses access::add (in-memory only, never touches disk/path).
    var saved_ops: u8[..32][>..] = [];
    for e in access::g_ops.entries { saved_ops.push(e); }
    access::g_ops.entries.clear();

    assert(!java_proto::is_java_spawn_protected(jsrv, w, world::DIM_OVERWORLD, "Guest", 10, -20));
    access::add(access::g_ops, "ServerOp");
    assert(java_proto::is_java_spawn_protected(jsrv, w, world::DIM_OVERWORLD, "Guest", 10, -20));
    assert(java_proto::is_java_spawn_protected(jsrv, w, world::DIM_OVERWORLD, "Guest", 26, -36));
    assert(!java_proto::is_java_spawn_protected(jsrv, w, world::DIM_OVERWORLD, "Guest", 27, -36));
    assert(!java_proto::is_java_spawn_protected(jsrv, w, world::DIM_NETHER, "Guest", 10, -20));
    assert(!java_proto::is_java_spawn_protected(jsrv, w, world::DIM_OVERWORLD, "ServerOp", 10, -20));
    assert(!java_proto::is_java_spawn_protected(jsrv, w, world::DIM_OVERWORLD, "serverop", 10, -20));

    // End-to-end placement blocked for non-op and allowed for op inside spawn radius.
    let gidx = player::spawn_player(pmgr, "Guest", version::Edition.Java, 10.5, 4.0, -20.5, 0);
    let oidx = player::spawn_player(pmgr, "ServerOp", version::Edition.Java, 10.5, 4.0, -20.5, 0);
    pmgr.players[gidx].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 2 };
    pmgr.players[oidx].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 2 };
    world::set_block_dim(w, world::DIM_OVERWORLD, 12, 4, -20, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 12, 5, -20, blocks::AIR);
    var gconn = java_proto::JavaConn { fd: -1, state: java_proto::ConnState.Play, player_idx: gidx, entity_id: pmgr.players[gidx].entity_id };
    var oconn = java_proto::JavaConn { fd: -1, state: java_proto::ConnState.Play, player_idx: oidx, entity_id: pmgr.players[oidx].entity_id };
    java_proto::place_java_block(jsrv, gconn, 0, 12, 4, -20, 1, 1.0, blocks::STONE, w, pmgr, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 12, 5, -20) == blocks::AIR);
    assert(pmgr.players[gidx].inventory[0].count == 2);
    java_proto::place_java_block(jsrv, oconn, 0, 12, 4, -20, 1, 1.0, blocks::STONE, w, pmgr, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 12, 5, -20) == blocks::COBBLESTONE);
    assert(pmgr.players[oidx].inventory[0].count == 1);

    access::g_ops.entries.clear();
    for e in saved_ops { access::g_ops.entries.push(e); }
    anticheat::g_engine.cfg.enabled = prev_ac_enabled;
}

fn test_java263_give_mob_spawn_and_join_chat_parity() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26344);
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "DiffBot", version::Edition.Java, -1.5, -60.0, 12.5, 0);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "DiffBot", permission::OP_LEVEL_GAMEMASTER);

    // 1. /give fake item drop count matches Java 26.3 GiveCommand.giveItem per-stack loop:
    //    unstackable iron_sword x2 spawns 2 fake drops, while stackable coal x2 spawns 1.
    var dstore = drops::Store {};
    if command::has_pending_give_drops() {
        command::flush_pending_give_drops(dstore);
        dstore.items.clear();
    }
    let r_swords = command::dispatch("DiffBot", false, "/give @s iron_sword 2", w, pmgr, perms);
    assert(r_swords.ok && command::has_pending_give_drops());
    command::flush_pending_give_drops(dstore);
    assert(dstore.items.len == 2);
    assert(dstore.items[0].stack.item_id == item::id_by_name("minecraft:iron_sword"));
    assert(dstore.items[1].stack.item_id == item::id_by_name("minecraft:iron_sword"));
    assert(dstore.items[0].stack.count == 1 && dstore.items[1].stack.count == 1);
    assert(dstore.items[0].age_ticks == drops::DESPAWN_TICKS - 1 && dstore.items[1].age_ticks == drops::DESPAWN_TICKS - 1);

    dstore.items.clear();
    let r_coal = command::dispatch("DiffBot", false, "/give @s coal 2", w, pmgr, perms);
    assert(r_coal.ok && command::has_pending_give_drops());
    command::flush_pending_give_drops(dstore);
    assert(dstore.items.len == 1);
    assert(dstore.items[0].stack.item_id == item::id_by_name("minecraft:coal"));

    // 2. Newly spawned mobs broadcast AddEntity at exact spawn Y before mob::tick_all gravity runs.
    let lfd = net::tcp_listen("127.0.0.1", 39441);
    assert(lfd >= 0);
    let cli_joiner = net::tcp_connect("127.0.0.1", 39441);
    assert(cli_joiner >= 0);
    var srv_joiner: i64 = -1;
    var tries:      i32 = 0;
    while srv_joiner < 0 && tries < 500 {
        srv_joiner = net::tcp_accept(lfd);
        if srv_joiner < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv_joiner >= 0);

    let cli_watcher = net::tcp_connect("127.0.0.1", 39441);
    assert(cli_watcher >= 0);
    var srv_watcher: i64 = -1;
    tries = 0;
    while srv_watcher < 0 && tries < 500 {
        srv_watcher = net::tcp_accept(lfd);
        if srv_watcher < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv_watcher >= 0);

    let widx = player::spawn_player(pmgr, "Watcher", version::Edition.Java, 0.5, -60.0, 0.5, 0);
    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    srv_joiner,
        state:                 java_proto::ConnState.Play,
        player_idx:            pidx,
        entity_id:             pmgr.players[pidx].entity_id,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    srv_watcher,
        state:                 java_proto::ConnState.Play,
        player_idx:            widx,
        entity_id:             pmgr.players[widx].entity_id,
        compression_threshold: -1,
    });

    // 3. Java join message broadcast excludes the joining connection (Vanilla PlayerList.placeNewPlayer).
    java_proto::broadcast_system_chat_colored_except(jsrv, srv_joiner, "DiffBot joined the game", "yellow");
    var watcher_rx: u8[>..] = [];
    var joiner_rx:  u8[>..] = [];
    tries = 0;
    while watcher_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(cli_watcher, watcher_rx, 2048);
        let _ = net::tcp_recv(cli_joiner, joiner_rx, 2048);
        if watcher_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    let _ = net::tcp_recv(cli_joiner, joiner_rx, 2048);
    assert(watcher_rx.len > 0);
    assert(joiner_rx.len == 0);

    // Pre-physics mob spawn broadcast captures exact Y=64.0 before gravity drops it on subsequent ticks.
    let _ = world::ensure_chunk(w, 0, 0);
    var mobs = mob::Store {};
    let zid = mob::spawn_by_name_dim(mobs, "zombie", 2.5, 64.0, 0.5, world::DIM_OVERWORLD);
    assert(zid >= 0 && mobs.has_new_mobs && !mobs.mobs[0].spawned_net);
    crossplay::sync_new_mobs_dim(jsrv, bsrv, pmgr, mobs);
    java_proto::flush_all_tx(jsrv);
    assert(!mobs.has_new_mobs && mobs.mobs[0].spawned_net);
    assert(mobs.mobs[0].last_sync_y == 64.0);
    mob::tick_all(mobs, w, pmgr, w.rng_state);
    assert(mobs.mobs[0].vy < 0.0);
    mob::tick_all(mobs, w, pmgr, w.rng_state);
    assert(mobs.mobs[0].y < 64.0);

    var mob_rx: u8[>..] = [];
    tries = 0;
    while mob_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(cli_joiner, mob_rx, 4096);
        if mob_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    assert(mob_rx.len > 0);

    net::close(cli_joiner);
    net::close(srv_joiner);
    net::close(cli_watcher);
    net::close(srv_watcher);
    net::close(lfd);
}

fn test_java263_xp_set_and_container_close_parity() {
    // 1. /xp set levels & points preserve total_xp (Java 26.3 ServerPlayer.setExperienceLevels/Points).
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26302);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op(perms, "XpBot", true);
    let pidx = player::spawn_player(pmgr, "XpBot", version::Edition.Java, 0.5, -60.0, 0.5, 0);

    let r1 = command::dispatch("XpBot", false, "/xp add @s 1395 points", w, pmgr, perms);
    assert(r1.ok && pmgr.players[pidx].xp_state.level == 30 && pmgr.players[pidx].xp_state.total_xp == 1395);

    let r2 = command::dispatch("XpBot", false, "/xp set @s 0 points", w, pmgr, perms);
    assert(r2.ok && pmgr.players[pidx].xp_state.level == 30 && pmgr.players[pidx].xp_state.total_xp == 1395);

    let r3 = command::dispatch("XpBot", false, "/xp set @s 0 levels", w, pmgr, perms);
    assert(r3.ok && pmgr.players[pidx].xp_state.level == 0 && pmgr.players[pidx].xp_state.total_xp == 1395);

    // Out-of-range points (> xp_to_next_level(0) == 7) fails without mutating state.
    let r_bad = command::dispatch("XpBot", false, "/xp set @s 99 points", w, pmgr, perms);
    assert(!r_bad.ok && pmgr.players[pidx].xp_state.level == 0 && pmgr.players[pidx].xp_state.total_xp == 1395);

    let r4 = command::dispatch("XpBot", false, "/xp add @s 352 points", w, pmgr, perms);
    assert(r4.ok && pmgr.players[pidx].xp_state.level == 16 && pmgr.players[pidx].xp_state.total_xp == 1747);

    // 2. Switching containers emits CB_PLAY_CONTAINER_CLOSE (0x11) for prev_wid before closing state.
    let lfd = net::tcp_listen("127.0.0.1", 39442);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 39442);
    assert(cli >= 0);
    var srv:   i64 = -1;
    var tries: i32 = 0;
    while srv < 0 && tries < 500 {
        srv = net::tcp_accept(lfd);
        if srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv >= 0);

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            pidx,
        entity_id:             pmgr.players[pidx].entity_id,
        compression_threshold: -1,
        open_window_id:        3,
        open_window_type:      2,
    });
    var dstore = drops::Store {};
    java_proto::pwi_close_prior_container(jsrv, jsrv.conns[0], w, pmgr, dstore, false);
    java_proto::flush_all_tx(jsrv);
    assert(jsrv.conns[0].open_window_id == 0);

    var rx: u8[>..] = [];
    tries = 0;
    var found_close = false;
    var close_wid: i32 = -1;
    while !found_close && tries < 500 {
        let _ = net::tcp_recv(cli, rx, 2048);
        var pos: i64 = 0;
        while pos < rx.len {
            let flen, o1, ok1 = codec::read_i32(rx, pos);
            if !ok1 || flen <= 0 || pos + o1 + flen > rx.len { break; }
            let fpid, o2, ok2 = codec::read_i32(rx, pos + o1);
            if ok2 && fpid == java_packets::CB_PLAY_CONTAINER_CLOSE {
                let fwid, _, ok3 = codec::read_i32(rx, pos + o1 + o2);
                if ok3 {
                    found_close = true;
                    close_wid = fwid;
                    break;
                }
            }
            pos += o1 + flen;
        }
        if !found_close { sleep_ms(1); }
        tries++;
    }
    assert(found_close && close_wid == 3);

    // 3. Vanilla Java 26.3 ServerGamePacketListenerImpl.handlePlayerPositionChange (offsets 243-251):
    // skips "moved too quickly!" snap-back while tick-frozen (runsNormally() == false).
    pmgr.players[pidx].gamemode = 0;
    pmgr.players[pidx].x = 0.5;
    pmgr.players[pidx].y = -60.0;
    pmgr.players[pidx].z = 0.5;
    pmgr.players[pidx].tp_pending = false;
    w.tick_frozen = false;
    w.tick_step_remaining = 0;
    assert(!java_proto::validate_java_move(jsrv.conns[0], 2.5, 64.0, 2.5, 0.0, 0.0, true, w, pmgr));
    pmgr.players[pidx].tp_pending = false;
    jsrv.conns[0].pending_teleport_id = 0;
    w.tick_frozen = true;
    w.tick_step_remaining = 0;
    assert(java_proto::validate_java_move(jsrv.conns[0], 2.5, 64.0, 2.5, 0.0, 0.0, true, w, pmgr));
    w.tick_frozen = false;

    // 4. Unsupported redstone_wire and repeater break on neighbor propagation and spawn item drops.
    let _ = world::ensure_chunk(w, 0, 0);
    let wire_id = blocks::id_by_name("minecraft:redstone_wire");
    let rep_id = blocks::id_by_name("minecraft:repeater");
    world::set_block(w, 11, 64, 6, wire_id);
    world::set_block(w, 12, 64, 6, rep_id);
    var rs_chg: redstone::ChangedBlock[>..] = [];
    var rs_tnt: redstone::ChangedBlock[>..] = [];
    dstore.items.clear();
    let _ = redstone::propagate_collect_dim(w, world::DIM_OVERWORLD, 13, 64, 6, rs_chg, rs_tnt);
    server::flush_pending_redstone_popped_drops(w, dstore);
    assert(world::get_block(w, 11, 64, 6) == blocks::AIR);
    assert(world::get_block(w, 12, 64, 6) == blocks::AIR);
    assert(dstore.items.len == 2);

    net::close(cli);
    net::close(srv);
    net::close(lfd);
}

fn assert_java263_numeric_command_chat(res: const command::CommandResult&, expected_body_hex: const u8[:]) {
    assert(res.ok && res.i18n_int_params.len > 0);
    var packet: u8[>..] = [];
    java_packets::encode_system_chat_translate_ints(packet, res.i18n_key, res.i18n_int_params, false);
    let frame_len, frame_off, frame_ok = codec::read_i32(packet, 0);
    let packet_id, id_len, id_ok = codec::read_i32(packet, frame_off);
    assert(frame_ok && id_ok && frame_len == packet.len - frame_off && packet_id == java_packets::CB_PLAY_SYSTEM_CHAT);
    var expected_body: u8[>..] = [];
    test_core::decode_hex(expected_body_hex, expected_body);
    assert(packet[frame_off + id_len..] == expected_body);
}

fn test_java263_command_feedback() {
    var cfg = config::WorldConfig {};
    cfg.world_type = "superflat";
    cfg.persistence = false;
    var w = world::World {};
    world::init(w, cfg, 12345);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};

    // Packet bodies from Java 26.3 ClientboundSystemChatPacket.STREAM_CODEC
    // encoding the official SetBlockCommand, FillCommand and TickCommand replies.
    let setblock = command::dispatch("", true, "/setblock 2 -60 5 minecraft:stone", w, pmgr, perms);
    assert(setblock.i18n_params.len == 3);
    assert(setblock.i18n_params[0] == "2" && setblock.i18n_params[1] == "-60" && setblock.i18n_params[2] == "5");
    assert_java263_numeric_command_chat(setblock,
        "0a09000477697468030000000300000002ffffffc4000000050800097472616e736c6174650019636f6d6d616e64732e736574626c6f636b2e737563636573730000");

    let fill = command::dispatch("", true, "/fill 20 -60 20 26 -60 24 minecraft:stone", w, pmgr, perms);
    assert(fill.i18n_params.len == 1 && fill.i18n_params[0] == "35");
    assert_java263_numeric_command_chat(fill,
        "0a090004776974680300000001000000230800097472616e736c6174650015636f6d6d616e64732e66696c6c2e737563636573730000");

    let freeze = command::dispatch("", true, "/tick freeze", w, pmgr, perms);
    assert(freeze.ok && freeze.i18n_int_params.len == 0 && freeze.i18n_params.len == 0);
    let step = command::dispatch("", true, "/tick step 2", w, pmgr, perms);
    assert(step.i18n_params.len == 1 && step.i18n_params[0] == "2");
    assert_java263_numeric_command_chat(step,
        "0a090004776974680300000001000000020800097472616e736c617465001a636f6d6d616e64732e7469636b2e737465702e737563636573730000");
}
