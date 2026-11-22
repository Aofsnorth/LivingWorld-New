// End-to-end server integration tests: composition root, commands, plugin bus, and 20Hz ticks.
namespace test_server;

import std;
import lw.core.config;
import lw.core.version;
import lw.gameplay.permission;
import lw.gameplay.drops;
import lw.world.world;
import lw.entity.player;
import lw.entity.mob;
import lw.protocol.java;
import lw.plugin.plugin;
import lw.server.server;

fn run_all() {
    test_plugin_bus();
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
    var perms = permission::Engine {};
    var plugins = plugin::Bus {};
    var java_srv = java_proto::Server {};

    server::init_server(rt, cfg, w, perms);
    assert(w.chunks.len == 9); // 3x3 spawn chunks pre-generated

    // Spawn a cross-play player and test commands
    let _ = player::spawn_player(players, "Alex", version::Edition.Bedrock, 0.0, 64.0, 0.0, 0);
    let r_ver = server::exec_command("console", true, "/lwversion", w, players, perms);
    assert(r_ver.ok && r_ver.output.len > 10);

    let r_gm = server::exec_command("Aofsnorth", false, "/gamemode creative Alex", w, players, perms);
    assert(r_gm.ok && players.players[0].gamemode == 1);

    let r_xp = server::exec_command("Aofsnorth", false, "/xp add Alex 352", w, players, perms);
    assert(r_xp.ok && players.players[0].xp_state.level == 16);

    let r_denied = server::exec_command("Alex", false, "/stop", w, players, perms);
    assert(!r_denied.ok && !r_denied.request_stop);

    let r_stop = server::exec_command("Aofsnorth", false, "/stop", w, players, perms);
    assert(r_stop.ok && r_stop.request_stop);

    // Run 3 live 20 Hz ticks with both Java TCP & Bedrock UDP bound, then idempotent stop
    assert(server::run_loop(rt, w, players, mobs, drop_store, java_srv, plugins, 3));
    assert(rt.ticks_executed == 3 && rt.stopped);
    server::stop_server(rt, w, java_srv, plugins); // idempotent second call
}
