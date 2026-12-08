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

extern fn exit_process(code: i32) = "exit";

fn main() {
    let argv = args();
    var config_path: u8[>..] = [];
    format(config_path, "config/config.yml");
    var show_version = false;
    var debug_chunks = false;
    var no_tui = false;
    var bench_metrics = false;
    var bench_profile = false;
    var max_ticks: i64 = 0;
    var cli_config_missing = false;
    var cli_ticks_missing = false;
    var cli_ticks_invalid = false;
    var cli_mode_set = false;
    var cli_mode:     u8       = config::SERVER_MODE_CROSSPLAY;
    var cli_mode_raw: u8[..64] = "";
    var cli_mode_missing = false;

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
        } else if a == "--config" {
            if i + 1 < argv.len && argv[i + 1].len > 0 {
                i++;
                cli_config_missing = false;
                config_path.clear();
                format(config_path, argv[i]);
            } else {
                cli_config_missing = true;
            }
        } else if a == "--ticks" {
            if i + 1 < argv.len {
                i++;
                let parsed = config::parse_i64(argv[i], -1);
                if parsed < 0 {
                    cli_ticks_invalid = true;
                } else {
                    max_ticks = parsed;
                    cli_ticks_invalid = false;
                }
            } else {
                cli_ticks_missing = true;
            }
        } else if a == "--mode" {
            if i + 1 < argv.len {
                i++;
                cli_mode_set = true;
                cli_mode = config::parse_server_mode(argv[i]);
                cli_mode_raw.clear();
                let m = argv[i];
                let n = if m.len < 64 { m.len } else { 64 };
                for k in n { cli_mode_raw.push(m[k]); }
            } else {
                cli_mode_missing = true;
            }
        } else if a.len >= 7 && a[..7] == "--mode=" {
            cli_mode_set = true;
            let val = a[7..];
            cli_mode = config::parse_server_mode(val);
            cli_mode_raw.clear();
            let n = if val.len < 64 { val.len } else { 64 };
            for k in n { cli_mode_raw.push(val[k]); }
        }
        i++;
    }

    if show_version {
        version::print_version_matrix(lw::LW_APP_VERSION, lw::LW_BUILD_DATE);
        return;
    }
    if cli_config_missing {
        logging::err("Server", "missing value for --config");
        flush_stdout();
        exit_process(1);
        return;
    }
    if cli_ticks_missing {
        logging::err("Server", "missing value for --ticks (expected non-negative integer)");
        flush_stdout();
        exit_process(1);
        return;
    }
    if cli_ticks_invalid {
        logging::err("Server", "invalid --ticks value (expected non-negative integer)");
        flush_stdout();
        exit_process(1);
        return;
    }
    if cli_mode_missing {
        logging::err("Server", "missing value for --mode (expected: java, bedrock, or crossplay)");
        flush_stdout();
        exit_process(1);
        return;
    }
    if cli_mode_set && cli_mode == config::SERVER_MODE_INVALID {
        var emsg: u8[>..] = [];
        format(emsg, "invalid --mode value '", cli_mode_raw, "' (expected: java, bedrock, or crossplay)");
        logging::err("Server", emsg);
        flush_stdout();
        exit_process(1);
        return;
    }

    if net::init() != 0 {
        logging::err("Server", "failed to initialize network subsystem");
        flush_stdout();
        exit_process(1);
        return;
    }

    // Capture startup logs into the TUI ring buffer before alt-screen enters
    // (1:1 parity with LivingWorld RunTUI setting logStore before s.Start()).
    let want_tui = !no_tui && !bench_metrics && max_ticks == 0;
    if want_tui {
        logging::tui_active = true;
    }

    var banner: u8[>..] = [];
    format(banner, "LivingWorld v", lw::LW_APP_VERSION, " (build: ", lw::LW_BUILD_DATE, ")");
    logging::info("Server", banner);

    let mode_override = if cli_mode_set { cli_mode } else { config::SERVER_MODE_INVALID };
    let loaded_cfg, ok, created = config::load_or_create_file(config_path, mode_override);
    var cfg = loaded_cfg;
    if created {
        var cmsg: u8[>..] = [];
        format(cmsg, "config file not found, auto-generated default config at ", config_path);
        logging::info("Server", cmsg);
    } else if !ok {
        logging::warn("Server", "failed to load or generate config file, using built-in defaults");
    }
    cfg.java.debug_chunks = debug_chunks;
    if cfg.server_mode == config::SERVER_MODE_INVALID {
        logging::tui_active = false;
        logging::err("Server", "invalid serverMode in configuration (expected: java, bedrock, or crossplay)");
        flush_stdout();
        exit_process(1);
        return;
    }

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
    if !server::run_loop(rt, w, players, mobs, drop_store, containers, perms, java_srv, plugins, max_ticks) {
        flush_stdout();
        exit_process(1);
        return;
    }
}
