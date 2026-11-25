// End-to-end server integration tests: composition root, commands, plugin bus,
// projectiles, explosions, player persistence, ops/whitelist, resourcepack, and 20Hz ticks.
namespace test_server;

import std;
import os;
import lw.core.config;
import lw.core.version;
import lw.core.access;
import lw.gameplay.blocks;
import lw.gameplay.permission;
import lw.gameplay.drops;
import lw.gameplay.container;
import lw.world.world;
import lw.entity.player;
import lw.entity.player_persistence;
import lw.entity.combat_sim;
import lw.entity.mob;
import lw.protocol.java;
import lw.protocol.resourcepack;
import lw.plugin.plugin;
import lw.server.server;

fn run_all() {
    test_plugin_bus();
    test_projectiles_and_explosions();
    test_player_persistence_access_and_packs();
    test_server_lifecycle_and_commands();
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
    world::set_block(w, 8, 4, 8, blocks::DIRT);
    world::set_block(w, 8, 5, 8, blocks::OBSIDIAN);
    let destroyed = combat_sim::explode(w, pmgr, 8.0, 4.0, 8.0, 2.5);
    assert(destroyed > 0);
    assert(world::get_block(w, 8, 4, 8) == blocks::AIR);
    assert(world::get_block(w, 8, 5, 8) == blocks::OBSIDIAN);
    assert(world::get_block(w, 8, 0, 8) == blocks::BEDROCK);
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
    assert(access::contains(ops, "Aofsnorth"));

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
