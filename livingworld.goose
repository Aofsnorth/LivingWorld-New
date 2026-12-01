// LivingWorld (Goose Edition) — Main CLI Entrypoint
import std;
import os;
import lw from "./src";
import lw.core.version;
import lw.core.config;
import lw.core.logging;
import lw.core.net;
import lw.gameplay.permission;
import lw.entity.drops;
import lw.gameplay.container;
import lw.world.world;
import lw.entity.player;
import lw.entity.mob;
import lw.protocol.java;
import lw.protocol.java.damage_trace;
import lw.plugin.plugin;
import lw.server.server;

fn main() {
    let argv = args();
    var config_path: u8[..128] = "config/config.yml";
    var show_version = false;
    var debug_chunks = false;
    var no_tui = false;
    var bench_metrics = false;
    var bench_profile = false;
    var max_ticks: i64 = 0;

    var i: i64 = 1;
    while i < argv.len {
        let a = argv[i];
        if a == "--version" || a == "-v" {
            show_version = true;
        } else if a == "--debug-chunks" {
            debug_chunks = true;
        } else if a == "--no-tui" {
            no_tui = true;
        } else if a == "--bench-metrics" {
            bench_metrics = true;
        } else if a == "--bench-profile" {
            bench_metrics = true;
            bench_profile = true;
        } else if a == "--trace-damage" {
            java_proto::g_damage_trace_enabled = true;
        } else if a == "--config" && i + 1 < argv.len {
            i++;
            config_path.clear();
            let p = argv[i];
            let n = if p.len < 128 { p.len } else { 128 };
            for k in n { config_path.push(p[k]); }
        } else if a == "--ticks" && i + 1 < argv.len {
            i++;
            max_ticks = config::parse_i64(argv[i], 0);
        }
        i++;
    }

    if show_version {
        version::print_version_matrix(lw::LW_APP_VERSION, lw::LW_BUILD_DATE);
        return;
    }

    let _ = net::init();

    // Capture startup logs into the TUI ring buffer before alt-screen enters
    // (1:1 parity with LivingWorld RunTUI setting logStore before s.Start()).
    let want_tui = !no_tui && !bench_metrics && max_ticks == 0;
    if want_tui {
        logging::tui_active = true;
    }

    var banner: u8[>..] = [];
    format(banner, "LivingWorld v", lw::LW_APP_VERSION, " (build: ", lw::LW_BUILD_DATE, ")");
    logging::info("Server", banner);

    let loaded_cfg, ok, created = config::load_or_create_file(config_path);
    var cfg = loaded_cfg;
    if created {
        var cmsg: u8[>..] = [];
        format(cmsg, "config file not found, auto-generated default config at ", config_path);
        logging::info("Server", cmsg);
    } else if !ok {
        logging::warn("Server", "failed to load or generate config file, using built-in defaults");
    }
    cfg.java.debug_chunks = debug_chunks;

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
    rt.use_tui = want_tui;
    rt.bench_metrics = bench_metrics;
    rt.bench_profile = bench_profile;
    let _ = server::run_loop(rt, w, players, mobs, drop_store, containers, perms, java_srv, plugins, max_ticks);
}
