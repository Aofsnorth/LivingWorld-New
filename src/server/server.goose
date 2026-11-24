// LivingWorld Server Composition Root: orchestrates world, players, mobs, drops,
// permissions, commands, plugin bus, Java TCP server, and Bedrock UDP server.
namespace server;

import std;
import os;
import core.config;
import core.logging;
import core.net;
import core.version;
import gameplay.permission;
import gameplay.drops;
import gameplay.container;
import gameplay.command;
import world.world;
import world.persistence;
import world.weather;
import world.randomticks;
import world.mobspawn;
import entity.player;
import entity.mob;
import protocol.java;
import protocol.bedrock;
import protocol.crossplay;
import plugin.plugin;
import server.tui;

const TICK_INTERVAL_NS: i64 = 50000000; // 20 Hz = 50 ms

struct Runtime {
    cfg:            config::Config        = config::Config {},
    bedrock_srv:    bedrock_proto::Server = bedrock_proto::Server {},
    started:        bool                  = false,
    stopped:        bool                  = false,
    use_tui:        bool                  = false,
    ticks_executed: i64                   = 0,
}

fn init_server(
    rt:    Runtime&,
    cfg:   config::Config,
    w:     world::World&,
    perms: permission::Engine&,
) {
    rt.cfg = cfg;
    logging::debug_enabled = cfg.java.debug_chunks;

    // 1. Resolve world seed (config -> level.json -> CSPRNG)
    var seed = cfg.world.seed;
    var level_path: u8[>..] = [];
    format(level_path, cfg.world.directory, "/level.json");
    if cfg.world.persistence {
        let meta, ok = persistence::load_level_meta(level_path);
        if ok && seed == 0 && meta.seed != 0 {
            seed = meta.seed;
        }
    }
    if seed == 0 {
        seed = (random_seed() & 0x7FFFFFFFFFFFFFFF) as! i64;
        if seed == 0 { seed = 20261123; }
    }

    world::init(w, cfg.world, seed);

    // 2. Initialize RBAC permissions and bootstrap default operator
    permission::init_defaults(perms);
    if cfg.default_op.len > 0 {
        permission::set_op(perms, cfg.default_op, true);
    }

    // 3. Pre-generate 3x3 spawn chunks around (0, 0) and snap spawn Y
    var cz: i32 = -1;
    while cz <= 1 {
        var cx: i32 = -1;
        while cx <= 1 {
            let _ = world::ensure_chunk(w, cx, cz);
            cx++;
        }
        cz++;
    }
    rt.cfg.world.spawn_y = world::surface_y(w, rt.cfg.world.spawn_x as i32, rt.cfg.world.spawn_z as i32) + 1.0;

    var msg: u8[>..] = [];
    format(msg, "World initialized (type=", cfg.world.world_type, ", seed=", w.seed, ", spawnY=", rt.cfg.world.spawn_y, ")");
    logging::info("server", msg);
}

fn start_server(
    rt:       Runtime&,
    java_srv: java_proto::Server&,
    plugins:  plugin::Bus&,
) -> bool {
    if rt.started { return true; }
    if net::init() != 0 {
        logging::err("server", "network subsystem init failed");
        return false;
    }
    if !java_proto::start(java_srv, rt.cfg) { return false; }
    if !bedrock_proto::start(rt.bedrock_srv, rt.cfg) {
        java_proto::stop(java_srv);
        return false;
    }
    rt.started = true;
    rt.stopped = false;
    var ev = plugin::Event { kind: plugin::EventKind.ServerStart };
    let _ = plugin::dispatch(plugins, ev);
    logging::info("server", "LivingWorld (Goose Edition) started — Java + Bedrock cross-play active");
    return true;
}

fn tick_once(
    rt:         Runtime&,
    w:          world::World&,
    players:    player::Manager&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
    containers: container::Store&,
    perms:      permission::Engine&,
    java_srv:   java_proto::Server&,
) {
    java_proto::poll(java_srv, w, players, perms, drop_store, mobs, containers);
    bedrock_proto::poll(rt.bedrock_srv, w, players, perms, drop_store, mobs);
    let _ = crossplay::flush_cross_edition_events(java_srv, rt.bedrock_srv);
    world::tick(w);
    let _ = container::tick_furnaces(containers);
    randomticks::tick_world(w, w.rng_state, 1);
    player::tick_all(players, w.difficulty);
    mob::tick_all(mobs, w, players, w.rng_state);
    if rt.cfg.world.spawn_mobs && (rt.ticks_executed % 5) == 0 {
        let _ = mobspawn::spawn_tick(w, players, mobs, w.rng_state, false);
    }
    drops::tick(drop_store);
    rt.ticks_executed++;
    if (rt.ticks_executed % 2) == 0 {
        crossplay::sync_player_positions(java_srv, rt.bedrock_srv, players);
        crossplay::sync_mobs_and_drops(java_srv, rt.bedrock_srv, mobs, drop_store, players);
    }
    if (rt.ticks_executed % 5) == 0 {
        let _ = crossplay::sync_furnace_block_states(containers, w, java_srv, rt.bedrock_srv);
        java_proto::sync_open_furnaces(java_srv, containers);
    }
    if (rt.ticks_executed % 20) == 0 {
        crossplay::broadcast_time(java_srv, rt.bedrock_srv, w.age, w.daytime, w.day_night_cycle && !w.always_day);
    }

    // Poll interactive console stdin commands when running in plain (non-TUI) mode
    if !logging::tui_active {
        var cmd_line: u8[>..] = [];
        if net::stdin_readline(cmd_line) {
            let res = command::dispatch("console", true, cmd_line, w, players, perms);
            if res.output.len > 0 {
                logging::info("console", res.output);
            }
            if res.request_stop {
                net::request_stop();
            }
        }
    }

    let autosave_ticks = (rt.cfg.world.autosave_seconds as i64) * 20;
    if rt.cfg.world.persistence && autosave_ticks > 0 && (rt.ticks_executed % autosave_ticks) == 0 {
        let saved = world::save_dirty_chunks(w);
        if containers.dirty {
            let _ = container::save_file(rt.cfg.world.directory, containers);
        }
        if saved > 0 {
            var msg: u8[>..] = [];
            format(msg, "Autosaved ", saved, " dirty chunks");
            logging::info("world", msg);
        }
    }
}

fn exec_command(
    sender:     const u8[:],
    is_console: bool,
    line:       const u8[:],
    w:          world::World&,
    players:    player::Manager&,
    perms:      permission::Engine&,
) -> command::CommandResult {
    return command::dispatch(sender, is_console, line, w, players, perms);
}

fn stop_server(
    rt:       Runtime&,
    w:        world::World&,
    java_srv: java_proto::Server&,
    plugins:  plugin::Bus&,
) {
    if rt.stopped { return; }
    rt.stopped = true;
    var ev = plugin::Event { kind: plugin::EventKind.ServerStop };
    let _ = plugin::dispatch(plugins, ev);

    java_proto::stop(java_srv);
    bedrock_proto::stop(rt.bedrock_srv);

    if rt.cfg.world.persistence {
        make_dir(rt.cfg.world.directory);
        let saved = world::save_dirty_chunks(w);
        var meta = persistence::LevelMeta {
            seed:    w.seed,
            daytime: w.daytime,
            age:     w.age,
        };
        let wname = weather::phase_name(w.weather_state.phase);
        meta.weather.clear();
        for i in wname.len {
            if i < 16 { meta.weather.push(wname[i]); }
        }
        var level_path: u8[>..] = [];
        format(level_path, rt.cfg.world.directory, "/level.json");
        let _ = persistence::save_level_meta(level_path, meta);
        var msg: u8[>..] = [];
        format(msg, "Shutdown complete (saved ", saved, " dirty chunks)");
        logging::info("server", msg);
    } else {
        logging::info("server", "Shutdown complete");
    }
}

fn run_loop(
    rt:         Runtime&,
    w:          world::World&,
    players:    player::Manager&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
    containers: container::Store&,
    perms:      permission::Engine&,
    java_srv:   java_proto::Server&,
    plugins:    plugin::Bus&,
    max_ticks:  i64,
) -> bool {
    if rt.cfg.world.persistence {
        let _ = container::load_file(rt.cfg.world.directory, containers);
    }
    if !start_server(rt, java_srv, plugins) { return false; }
    var tui_st = tui::State {};
    if rt.use_tui && max_ticks == 0 {
        let _ = tui::start(tui_st);
    }
    while !net::stop_requested() {
        let t0 = clock_ns();
        if tui_st.active {
            tui::poll_input(tui_st, w, players, perms);
        }
        tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv);
        if tui_st.active {
            tui::render(tui_st, rt.cfg, player::online_count(players), rt.ticks_executed);
        }
        if max_ticks > 0 && rt.ticks_executed >= max_ticks {
            break;
        }
        let elapsed = clock_ns() - t0;
        let rem_ns = TICK_INTERVAL_NS - elapsed;
        if rem_ns > 1000000 {
            sleep_ms(rem_ns / 1000000);
        }
    }
    if tui_st.active {
        tui::stop(tui_st);
    }
    if rt.cfg.world.persistence && containers.dirty {
        let _ = container::save_file(rt.cfg.world.directory, containers);
    }
    stop_server(rt, w, java_srv, plugins);
    return true;
}
