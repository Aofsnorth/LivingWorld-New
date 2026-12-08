// LivingWorld Server Composition Root: orchestrates world, players, mobs, drops,
// projectiles, cracks, anti-cheat, access control, permissions, commands, plugin bus,
// Java TCP (777), and Bedrock UDP/RakNet (2225).
namespace server;

import std;
import os;
import core.config;
import core.logging;
import core.net;
import core.access;
import gameplay.permission;
import gameplay.combat;
import entity.drops;
import gameplay.container;
import command.command;
import gameplay.anticheat;
import world.world;
import world.terrain;
import world.persistence;
import world.weather;
import entity.player;
import entity.mob;
import protocol.java;
import protocol.bedrock;
import protocol.resourcepack;
import protocol.resourcepack_auto;
import protocol.resourcepack_cooldown;
import protocol.resourcepack_http;
import plugin.plugin;
import server.tui;
import server.server_loop;
import server.extension_host;

// Reusable scratch buffers for server lifecycle, resource-pack URL setup, and loop logging.
var _srv_dim_dir_buf:         u8[>..] = [];
var _srv_loop_dim_dir_buf:    u8[>..] = [];
var _srv_level_path_buf:      u8[>..] = [];
var _srv_sub_dir_buf:         u8[>..] = [];
var _srv_pack_base_buf:       u8[>..] = [];
var _srv_pack_host_buf:       u8[>..] = [];
var _srv_log_buf:             u8[>..] = [];
var _srv_level_load_failed:   bool    = false;
var _srv_level_load_err_buf:  u8[>..] = [];
var _srv_version_history_buf: u8[>..] = [];

fn copy_srv_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n {
        dst.push(src[i]);
    }
}

fn init_server(
    rt:    Runtime&,
    cfg:   config::Config,
    w:     world::World&,
    perms: permission::Engine&,
) {
    rt.cfg = cfg;
    rt.started = false;
    rt.stopped = false;
    _srv_level_load_failed = false;
    _srv_level_load_err_buf.clear();
    _srv_version_history_buf.clear();
    logging::debug_enabled = cfg.java.debug_chunks;
    combat::set_bedrock_mechanics(config::eq_ignore_case(cfg.mechanics_mode, "bedrock"));

    // 1. Resolve world seed & level metadata from <dir>/dimensions/level.json (exact LivingWorld layout)
    var seed = cfg.world.seed;
    var restored_daytime: i64 = -1;
    var restored_raining = false;
    var restored_thundering = false;
    _srv_dim_dir_buf.clear();
    format(_srv_dim_dir_buf, cfg.world.directory, "/dimensions");
    _srv_level_path_buf.clear();
    format(_srv_level_path_buf, _srv_dim_dir_buf, "/level.json");
    if cfg.world.persistence {
        let _ = make_dir(cfg.world.directory);
        let _ = make_dir(_srv_dim_dir_buf);
        _srv_sub_dir_buf.clear();
        format(_srv_sub_dir_buf, _srv_dim_dir_buf, "/region");
        let _ = make_dir(_srv_sub_dir_buf);
        _srv_sub_dir_buf.clear();
        format(_srv_sub_dir_buf, cfg.world.directory, "/playerdata");
        let _ = make_dir(_srv_sub_dir_buf);

        let had_level_file = file_exists(_srv_level_path_buf);
        let meta, ok = persistence::load_level_meta(_srv_level_path_buf);
        if ok {
            if seed == 0 && meta.seed != 0 { seed = meta.seed; }
            if meta.daytime >= 0 { restored_daytime = meta.daytime; }
            restored_raining = meta.raining;
            restored_thundering = meta.thundering;
            if meta.version_history.len > 0 {
                _srv_version_history_buf.append(meta.version_history);
            }
        } else if had_level_file || meta.error_msg.len > 0 {
            // Fail-closed: abort startup and preserve existing corrupt/incompatible level.json untouched.
            _srv_level_load_failed = true;
            rt.started = false;
            rt.stopped = true;
            _srv_level_load_err_buf.clear();
            format(_srv_level_load_err_buf, "Refusing to start or overwrite unreadable/incompatible level.json at ", _srv_level_path_buf);
            if meta.error_msg.len > 0 {
                format(_srv_level_load_err_buf, ": ", meta.error_msg);
            }
            logging::err("server", _srv_level_load_err_buf);
            return;
        }
    }
    if seed == 0 {
        seed = (random_seed() & 0x7FFFFFFFFFFFFFFF) as! i64;
        if seed == 0 { seed = 20261123; }
    }

    world::init(w, cfg.world, seed);
    w.falling_entities_enabled = true;
    if restored_daytime >= 0 {
        w.daytime = restored_daytime;
    }
    if restored_thundering {
        w.weather_state.phase = weather::Phase.Thunder;
        w.weather_state.rain_level = 1.0;
        w.weather_state.thunder_level = 1.0;
    } else if restored_raining {
        w.weather_state.phase = weather::Phase.Rain;
        w.weather_state.rain_level = 1.0;
    }
    if cfg.world.persistence && !_srv_level_load_failed {
        var init_meta = persistence::LevelMeta {
            seed:       w.seed,
            daytime:    w.daytime,
            raining:    w.weather_state.phase != weather::Phase.Clear,
            thundering: w.weather_state.phase == weather::Phase.Thunder,
        };
        if _srv_version_history_buf.len > 0 {
            copy_srv_128(init_meta.version_history, _srv_version_history_buf);
        }
        let _ = persistence::save_level_meta(_srv_level_path_buf, init_meta);
    }

    // 2. Initialize RBAC permissions, access lists (ops/whitelist), and anti-cheat engine
    permission::init_defaults(perms);
    access::g_ops.entries.clear();
    access::g_whitelist.entries.clear();
    let _ = access::load_ops_file(access::g_ops, "config/ops.txt");
    for entry in access::g_ops.entries {
        if entry.len > 0 {
            permission::set_op(perms, entry, true);
        }
    }
    if cfg.default_op.len > 0 {
        permission::set_op(perms, cfg.default_op, true);
        let _ = access::add_op(access::g_ops, cfg.default_op);
    }
    let _ = access::load_whitelist_file(access::g_whitelist, "config/whitelist.txt");
    anticheat::init_engine(anticheat::g_engine, anticheat::default_config());

    // 3. Lazy worldgen: do NOT eagerly generate (0, 0) or spin up SteelMC at boot so
    //    TCP/UDP listeners bind in <50ms with ~6 MB idle RAM. Chunks & safe spawn
    //    compute on demand when the first player joins.
    if w.is_superflat {
        rt.cfg.world.spawn_y = terrain::SUPERFLAT_SPAWN_Y;
    }

    _srv_log_buf.clear();
    if w.is_superflat {
        format(_srv_log_buf, "World initialized (type=", cfg.world.world_type, ", seed=", w.seed, ")");
    } else {
        format(_srv_log_buf, "World initialized (type=", cfg.world.world_type, ", seed=", w.seed, ", worldgen=", terrain::worldgen_backend_name(), ")");
    }
    logging::info("Server", _srv_log_buf);
    if ext_runtime_init(g_ext_runtime, cfg) {
        command::sync_extension_command_state(g_ext_runtime.manager, cfg);
        command::sync_extension_telemetry(g_ext_runtime.telemetry);
    }
}

fn start_server(
    rt:       Runtime&,
    java_srv: java_proto::Server&,
    plugins:  plugin::Bus&,
) -> bool {
    if rt.started { return true; }
    if _srv_level_load_failed {
        if _srv_level_load_err_buf.len > 0 {
            logging::err("server", _srv_level_load_err_buf);
        } else {
            logging::err("server", "cannot start server: level.json failed validation");
        }
        return false;
    }
    if net::init() != 0 {
        logging::err("server", "network subsystem init failed");
        return false;
    }
    let java_on = config::java_enabled(rt.cfg);
    let bedrock_on = config::bedrock_enabled(rt.cfg);
    if !java_on && !bedrock_on {
        logging::err("server", "invalid serverMode: neither Java nor Bedrock edition is enabled");
        return false;
    }
    if java_on {
        if !java_proto::start(java_srv, rt.cfg) { return false; }
    }
    if bedrock_on {
        if !bedrock_proto::start(rt.bedrock_srv, rt.cfg) {
            if java_on { java_proto::stop(java_srv); }
            return false;
        }
    }
    load_server_resource_packs(rt.cfg);
    if bedrock_on {
        bedrock_proto::nethernet_start_with_advertise(rt.cfg.bedrock.bind, rt.cfg.bedrock.port, rt.cfg.bedrock.advertise_ip);
    }
    rt.started = true;
    rt.stopped = false;
    var ev = plugin::Event { kind: plugin::EventKind.ServerStart };
    let _ = plugin::dispatch(plugins, ev);
    let _ = plugin::dispatch(plugin::g_bus, ev);
    _srv_log_buf.clear();
    if java_on && bedrock_on {
        format(_srv_log_buf, "LivingWorld (Goose Edition) started — serverMode=", config::server_mode_name(rt.cfg.server_mode), " (Java + Bedrock cross-play active)");
    } else if java_on {
        format(_srv_log_buf, "LivingWorld (Goose Edition) started — serverMode=", config::server_mode_name(rt.cfg.server_mode), " (Java-only active)");
    } else {
        format(_srv_log_buf, "LivingWorld (Goose Edition) started — serverMode=", config::server_mode_name(rt.cfg.server_mode), " (Bedrock-only active)");
    }
    logging::info("server", _srv_log_buf);
    return true;
}

fn load_server_resource_packs(cfg: config::Config) {
    let settings = cfg.resource_packs;
    _srv_pack_base_buf.clear();
    if settings.java_base_url.len > 0 {
        var end = settings.java_base_url.len;
        while end > 0 && settings.java_base_url[end - 1] == '/' { end--; }
        _srv_pack_base_buf.append(settings.java_base_url[..end]);
    } else {
        _srv_pack_host_buf.clear();
        let host_bind: const u8[:] = if config::java_enabled(cfg) { cfg.java.bind } else { cfg.bedrock.bind };
        if host_bind.len == 0 || host_bind == "0.0.0.0" || host_bind == "::" || host_bind == "*" {
            if !net::local_ipv4(_srv_pack_host_buf) { _srv_pack_host_buf.append("127.0.0.1"); }
        } else {
            _srv_pack_host_buf.append(host_bind);
        }
        format(_srv_pack_base_buf, "http://", _srv_pack_host_buf, ":", settings.java_http_port);
    }
    let java_on = config::java_enabled(cfg);
    let bedrock_on = config::bedrock_enabled(cfg);
    for entry in settings.entries {
        resourcepack::prepare_local_pack_for_editions(resourcepack::g_packs, entry, _srv_pack_base_buf, java_on, bedrock_on);
    }
    resourcepack::discover_local_packs_for_editions(resourcepack::g_packs, settings, _srv_pack_base_buf, cfg.bedrock.resource_pack_path, java_on, bedrock_on);
    if bedrock_on {
        load_server_bedrock_pack(cfg.bedrock);
    }

    if (java_on || bedrock_on) && resourcepack::has_hostable_http_pack(resourcepack::g_packs) {
        _srv_log_buf.clear();
        let bind_host: const u8[:] = if java_on { cfg.java.bind } else { cfg.bedrock.bind };
        if resourcepack::start_pack_http(bind_host, settings.java_http_port) {
            if bedrock_on {
                let assigned = resourcepack::assign_bedrock_http_urls(resourcepack::g_packs, _srv_pack_base_buf);
                if assigned > 0 {
                    format(_srv_log_buf, "Resource pack HTTP downloads available at ", _srv_pack_base_buf, "/resourcepacks/ (", assigned, " Bedrock CDN URL(s))");
                } else {
                    format(_srv_log_buf, "Resource pack HTTP downloads available at ", _srv_pack_base_buf, "/resourcepacks/");
                }
            } else {
                format(_srv_log_buf, "Java pack downloads available at ", _srv_pack_base_buf, "/resourcepacks/");
            }
            logging::info("resourcepack", _srv_log_buf);
        } else {
            format(_srv_log_buf, "Could not bind resource pack HTTP port ", settings.java_http_port);
            logging::warn("resourcepack", _srv_log_buf);
        }
    }
}

// Only non-quarantined external packs are eligible.
fn load_server_bedrock_pack(cfg: config::BedrockConfig) {
    if cfg.resource_pack_path.len > 0 && cfg.resource_pack_path != resourcepack::COOLDOWN_PACK_PATH {
        _srv_log_buf.clear();
        // Kept local so multi-MB one-time startup pack archive capacity is released immediately after registration.
        var archive: u8[>..] = [];
        if resourcepack::read_pack_archive(cfg.resource_pack_path, archive)
            && !resourcepack::is_reserved_cooldown_archive(archive)
            && !(combat::is_bedrock_mechanics() && resourcepack::is_boss_cooldown_archive(archive))
            && resourcepack::register_native_bedrock_zip(resourcepack::g_packs, archive, cfg.resource_pack_subpack, false) {
            format(_srv_log_buf, "Loaded Bedrock resource pack: ", cfg.resource_pack_path);
            if cfg.resource_pack_subpack.len > 0 { format(_srv_log_buf, " (subpack ", cfg.resource_pack_subpack, ")"); }
            logging::info("bedrock", _srv_log_buf);
        } else {
            format(_srv_log_buf, "Could not load Bedrock resource pack: ", cfg.resource_pack_path);
            logging::warn("bedrock", _srv_log_buf);
        }
        return;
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

fn svrt_stop_runtime_services(
    rt:       Runtime&,
    java_srv: java_proto::Server&,
    plugins:  plugin::Bus&,
) {
    let was_started = rt.started;
    rt.stopped = true;
    rt.started = false;
    if was_started {
        var ev = plugin::Event { kind: plugin::EventKind.ServerStop };
        let _ = plugin::dispatch(plugins, ev);
        let _ = plugin::dispatch(plugin::g_bus, ev);
    }
    ext_runtime_shutdown(g_ext_runtime);

    if config::java_enabled(rt.cfg) {
        java_proto::stop(java_srv);
    }
    resourcepack::stop_pack_http();
    if config::bedrock_enabled(rt.cfg) {
        bedrock_proto::nethernet_stop();
        bedrock_proto::stop(rt.bedrock_srv);
    }
    world::shutdown_async_chunk_gen();
}

fn svrt_save_world_on_shutdown(rt: Runtime&, w: world::World&) {
    if rt.cfg.world.persistence && !_srv_level_load_failed {
        _srv_dim_dir_buf.clear();
        format(_srv_dim_dir_buf, rt.cfg.world.directory, "/dimensions");
        let _ = make_dir(rt.cfg.world.directory);
        let _ = make_dir(_srv_dim_dir_buf);
        let saved = world::save_dirty_chunks(w);
        var meta = persistence::LevelMeta {
            seed:       w.seed,
            daytime:    w.daytime,
            raining:    w.weather_state.phase != weather::Phase.Clear,
            thundering: w.weather_state.phase == weather::Phase.Thunder,
        };
        if _srv_version_history_buf.len > 0 {
            copy_srv_128(meta.version_history, _srv_version_history_buf);
        }
        _srv_level_path_buf.clear();
        format(_srv_level_path_buf, _srv_dim_dir_buf, "/level.json");
        let _ = persistence::save_level_meta(_srv_level_path_buf, meta);
        _srv_log_buf.clear();
        format(_srv_log_buf, "Shutdown complete (saved ", saved, " dirty chunks)");
        logging::info("Server", _srv_log_buf);
    } else {
        logging::info("Server", "Shutdown complete");
    }
}

fn stop_server(
    rt:       Runtime&,
    w:        world::World&,
    java_srv: java_proto::Server&,
    plugins:  plugin::Bus&,
) {
    if rt.stopped {
        rt.started = false;
        return;
    }
    svrt_stop_runtime_services(rt, java_srv, plugins);
    svrt_save_world_on_shutdown(rt, w);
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
    if _srv_level_load_failed {
        logging::tui_active = false;
        return start_server(rt, java_srv, plugins);
    }
    _srv_loop_dim_dir_buf.clear();
    format(_srv_loop_dim_dir_buf, rt.cfg.world.directory, "/dimensions");
    if rt.cfg.world.persistence {
        let _ = container::load_file(_srv_loop_dim_dir_buf, containers);
    }
    if !start_server(rt, java_srv, plugins) {
        let was_tui = logging::tui_active;
        logging::tui_active = false;
        if was_tui {
            logging::err("server", "Server failed to start (see bind/config errors)");
        }
        ext_runtime_shutdown(g_ext_runtime);
        world::shutdown_async_chunk_gen();
        rt.started = false;
        rt.stopped = true;
        return false;
    }
    var tui_st = tui::State {};
    if rt.use_tui && max_ticks == 0 {
        if !tui::start(tui_st) {
            logging::tui_active = false;
        }
    }
    let ms_ns:                         i64 = 1000000;
    let stall_threshold_ns:            i64 = 250 * ms_ns;
    let stall_log_interval_ns:         i64 = 5000 * ms_ns;
    let idle_nn_http_poll_interval_ns: i64 = 100 * ms_ns;
    var next_stall_log_ns:         i64 = 0;
    var next_idle_nn_http_poll_ns: i64 = 0;
    var next_tick_ns = clock_ns();
    while !net::stop_requested() {
        let loop_start_ns = clock_ns();
        var tui_ns: i64 = 0;
        if tui_st.active {
            var tui_res = command::CommandResult {};
            if tui::poll_input(tui_st, w, players, perms, tui_res) {
                apply_console_command_result(tui_res, rt, w, players, mobs, perms, java_srv);
            }
            tui_ns = clock_ns() - loop_start_ns;
            if net::stop_requested() { break; }
        }
        tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv);
        let online = rt.last_online_count;
        if rt.bench_profile {
            print("LW_PROFILE tick=", rt.ticks_executed, " input=", rt.profile_ns[0], " scheduled=", rt.profile_ns[1],
                " random=", rt.profile_ns[2], " players=", rt.profile_ns[3], " entities=", rt.profile_ns[4], " tail=", rt.profile_ns[5]);
        }
        if rt.bench_metrics {
            print("LW_BENCH tick=", rt.ticks_executed, " work_ns=", rt.last_tick_work_ns, " online=", online, " end_ns=", clock_ns());
        }
        if tui_st.active {
            let render_start_ns = clock_ns();
            tui::set_work_mspt(tui_st, current_mspt_x10(rt));
            tui::render(tui_st, rt.cfg, online, rt.ticks_executed);
            tui_ns += clock_ns() - render_start_ns;
        }
        if (max_ticks > 0 && rt.ticks_executed >= max_ticks) || net::stop_requested() {
            break;
        }
        // Fixed-cadence pacing (default 50.0ms / 20.0 Hz, adjustable via /tick rate & /tick sprint)
        // using monotonic clock_ns() without oversleep drift or busy-spinning.
        let step_ns = world::tick_interval_ns(w);
        var subtick_network_ns: i64 = 0;
        if step_ns <= 0 {
            next_tick_ns = clock_ns();
        } else {
            next_tick_ns += step_ns;
            let now_after = clock_ns();
            if now_after < next_tick_ns {
                if max_ticks == 0 || rt.bench_metrics {
                    // Adaptive sub-tick network polling:
                    // - 2ms slices when players, Bedrock peers, or Java clients are active (keeps NetherNet
                    //   HTTP/STUN/DTLS/SCTP, SubChunkRequest, and Java TX drains under 2ms)
                    // - 10ms slices when completely idle (cuts idle wakeup overhead 5x)
                    let java_on = config::java_enabled(rt.cfg);
                    let bedrock_on = config::bedrock_enabled(rt.cfg);
                    let nn_active = if bedrock_on { bedrock_proto::has_active_nethernet_activity() } else { false };
                    var bedrock_active = bedrock_on && (rt.bedrock_srv.peers.len > 0 || nn_active);
                    let has_net_activity = online > 0
                        || bedrock_active
                        || (java_on && java_srv.conns.len > 0);
                    let subtick_budget_ns = next_tick_ns - now_after;
                    let slice_ms: i64 = if has_net_activity { 2 } else { 10 };
                    while !net::stop_requested() {
                        if subtick_network_ns >= subtick_budget_ns { break; }
                        let cur_ns = clock_ns();
                        if cur_ns >= next_tick_ns { break; }
                        let rem_ms = (next_tick_ns - cur_ns) / 1000000;
                        if rem_ms <= 0 { break; }
                        sleep_ms(if rem_ms > slice_ms { slice_ms } else { rem_ms });
                        if net::stop_requested() { break; }
                        let poll_start_ns = clock_ns();
                        if poll_start_ns >= next_tick_ns { break; }
                        if bedrock_on && rt.bedrock_srv.udp_fd >= 0 {
                            if bedrock_active {
                                bedrock_proto::poll(rt.bedrock_srv, w, players, perms, drop_store, mobs, containers);
                                next_idle_nn_http_poll_ns = poll_start_ns + idle_nn_http_poll_interval_ns;
                                bedrock_active = rt.bedrock_srv.peers.len > 0 || bedrock_proto::has_active_nethernet_activity();
                            } else if poll_start_ns >= next_idle_nn_http_poll_ns {
                                next_idle_nn_http_poll_ns = poll_start_ns + idle_nn_http_poll_interval_ns;
                                bedrock_proto::poll_nethernet_http(rt.bedrock_srv, players);
                                bedrock_active = rt.bedrock_srv.peers.len > 0 || bedrock_proto::has_active_nethernet_activity();
                            }
                        }
                        if java_on && java_srv.conns.len > 0 {
                            java_proto::flush_all_tx(java_srv);
                        }
                        subtick_network_ns += clock_ns() - poll_start_ns;
                        if subtick_network_ns >= subtick_budget_ns { break; }
                    }
                } else {
                    let rem_ns = next_tick_ns - now_after;
                    if rem_ns >= 1000000 {
                        sleep_ms(rem_ns / 1000000);
                    }
                }
                let after_wait_ns = clock_ns();
                if after_wait_ns - next_tick_ns > step_ns * 5 {
                    next_tick_ns = after_wait_ns;
                }
            } else if now_after - next_tick_ns > step_ns * 5 {
                next_tick_ns = now_after;
            }
        }
        let loop_end_ns = clock_ns();
        let loop_elapsed_ns = loop_end_ns - loop_start_ns;
        if loop_end_ns >= next_stall_log_ns && loop_elapsed_ns >= step_ns + stall_threshold_ns {
            next_stall_log_ns = loop_end_ns + stall_log_interval_ns;
            _srv_log_buf.clear();
            format(_srv_log_buf, "Slow server loop at tick ", rt.ticks_executed, " (", loop_elapsed_ns / ms_ns,
                " ms, tick work ", rt.last_tick_work_ns / ms_ns, " ms, console ", tui_ns / ms_ns,
                " ms, between-tick network ", subtick_network_ns / ms_ns, " ms)");
            logging::warn("Server", _srv_log_buf);
        }
    }
    if tui_st.active {
        tui::stop(tui_st);
    }
    svrt_stop_runtime_services(rt, java_srv, plugins);
    if rt.cfg.world.persistence && !_srv_level_load_failed {
        let _ = make_dir(rt.cfg.world.directory);
        let _ = make_dir(_srv_loop_dim_dir_buf);
        _srv_sub_dir_buf.clear();
        format(_srv_sub_dir_buf, rt.cfg.world.directory, "/playerdata");
        let _ = make_dir(_srv_sub_dir_buf);
        save_all_players(rt, players);
        if containers.dirty {
            let _ = container::save_file(_srv_loop_dim_dir_buf, containers);
        }
    }
    svrt_save_world_on_shutdown(rt, w);
    return true;
}
