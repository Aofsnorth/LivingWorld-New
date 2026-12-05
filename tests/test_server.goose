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
import lw.gameplay.item;
import lw.gameplay.permission;
import lw.entity.drops;
import lw.entity.falling;
import lw.gameplay.container;
import lw.world.world;
import lw.world.fire;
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
import lw.protocol.resourcepack;
import lw.plugin.plugin;
import lw.server.server;
import lw.server.tick_state;
import lw.server.tick_boss_raid;
import lw.server.tick_world;

fn run_all() {
    test_plugin_bus();
    test_projectiles_and_explosions();
    test_player_persistence_access_and_packs();
    test_server_lifecycle_and_commands();
    test_fire_tick_wiring_icrs();
    test_w13b_09_mob_attrs_boss_raid_and_wire();
    test_anvil_impact_helmet_mobs_dims_and_level_event();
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

    var w = world::World {};
    world::init(w, cfg.world, 12345);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};

    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    assert(java_proto::start(jsrv, cfg));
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
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    let bidx = player::find_by_name(pmgr, "SmokeBedrock");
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
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    var rp_completed = false;
    for pi in bsrv.peers.len {
        if bsrv.peers[pi].active && bsrv.peers[pi].logged_in && bsrv.peers[pi].player_idx == bidx {
            rp_completed = bsrv.peers[pi].start_game_sent;
        }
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
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(world::get_block(w, 11, 4, 10) == blocks::AIR);

    world::set_block(w, 11, 3, 10, blocks::STONE);
    pmgr.players[bidx].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4 };
    send_bedrock_use_item(bcli, 39432, 6, 0, 11, 3, 10, 1, 0); // ClickBlock -> Place
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(world::get_block(w, 11, 4, 10) == blocks::COBBLESTONE);

    // Bedrock Open Chest & Furnace
    let chests_before = containers.chests.len;
    world::set_block(w, 10, 4, 11, blocks::CHEST);
    send_bedrock_use_item(bcli, 39432, 7, 0, 10, 4, 11, 1, 0);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(containers.chests.len > chests_before);

    let furnaces_before = containers.furnaces.len;
    world::set_block(w, 11, 4, 11, blocks::FURNACE);
    send_bedrock_use_item(bcli, 39432, 8, 0, 11, 4, 11, 1, 0);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(containers.furnaces.len > furnaces_before);

    net::close(bcli);
    net::close(jcli);
    bedrock_proto::stop(bsrv);
    java_proto::stop(jsrv);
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
