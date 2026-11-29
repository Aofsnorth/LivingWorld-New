// LivingWorld Server Composition Root: orchestrates world, players, mobs, drops,
// projectiles, cracks, anti-cheat, access control, permissions, commands, plugin bus,
// Java TCP (777), and Bedrock UDP/RakNet (2225).
namespace server;

import std;
import os;
import core.config;
import core.logging;
import core.net;
import core.version;
import core.access;
import gameplay.permission;
import entity.drops;
import entity.falling;
import gameplay.container;
import command.command;
import gameplay.anticheat;
import world.world;
import world.terrain;
import world.persistence;
import world.weather;
import world.redstone;
import world.fluid;
import world.randomticks;
import entity.mobspawn;
import world.crack;
import entity.player;
import entity.player.persistence;
import entity.mob;
import entity.combat_sim;
import protocol.java;
import protocol.bedrock;
import protocol.crossplay;
import plugin.plugin;
import server.tui;

const TICK_INTERVAL_NS: i64 = 50000000; // 20 Hz = 50 ms

var g_projectiles = combat_sim::ProjectileStore {};
var g_cracks = crack::Tracker {};
var g_falling = falling::Store {};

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

    // 1. Resolve world seed & level metadata from <dir>/dimensions/level.json (exact LivingWorld layout)
    var seed = cfg.world.seed;
    var restored_daytime: i64 = -1;
    var restored_raining = false;
    var restored_thundering = false;
    var dim_dir: u8[>..] = [];
    format(dim_dir, cfg.world.directory, "/dimensions");
    var level_path: u8[>..] = [];
    format(level_path, dim_dir, "/level.json");
    if cfg.world.persistence {
        let _ = make_dir(cfg.world.directory);
        let _ = make_dir(dim_dir);
        var region_dir: u8[>..] = [];
        format(region_dir, dim_dir, "/region");
        let _ = make_dir(region_dir);
        var pdata_dir: u8[>..] = [];
        format(pdata_dir, cfg.world.directory, "/playerdata");
        let _ = make_dir(pdata_dir);

        let meta, ok = persistence::load_level_meta(level_path);
        if ok {
            if seed == 0 && meta.seed != 0 { seed = meta.seed; }
            if meta.daytime > 0 { restored_daytime = meta.daytime; }
            restored_raining = meta.raining;
            restored_thundering = meta.thundering;
        }
    }
    if seed == 0 {
        seed = (random_seed() & 0x7FFFFFFFFFFFFFFF) as! i64;
        if seed == 0 { seed = 20261123; }
    }

    world::init(w, cfg.world, seed);
    w.falling_entities_enabled = true;
    if restored_daytime > 0 {
        w.daytime = restored_daytime;
    }
    if restored_thundering {
        w.weather_state.phase = weather::Phase.Thunder;
    } else if restored_raining {
        w.weather_state.phase = weather::Phase.Rain;
    }
    if cfg.world.persistence {
        let init_meta = persistence::LevelMeta {
            seed:       w.seed,
            daytime:    w.daytime,
            raining:    w.weather_state.phase != weather::Phase.Clear,
            thundering: w.weather_state.phase == weather::Phase.Thunder,
        };
        let _ = persistence::save_level_meta(level_path, init_meta);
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

    var msg: u8[>..] = [];
    if w.is_superflat {
        format(msg, "World initialized (type=", cfg.world.world_type, ", seed=", w.seed, ")");
    } else {
        format(msg, "World initialized (type=", cfg.world.world_type, ", seed=", w.seed, ", worldgen=", terrain::worldgen_backend_name(), ")");
    }
    logging::info("Server", msg);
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
    bedrock_proto::nethernet_start_with_advertise(rt.cfg.bedrock.bind, rt.cfg.bedrock.port, rt.cfg.bedrock.advertise_ip);
    rt.started = true;
    rt.stopped = false;
    var ev = plugin::Event { kind: plugin::EventKind.ServerStart };
    let _ = plugin::dispatch(plugins, ev);
    let _ = plugin::dispatch(plugin::g_bus, ev);
    logging::info("server", "LivingWorld (Goose Edition) started — Java + Bedrock cross-play active");
    return true;
}

fn apply_console_command_result(
    res:      command::CommandResult,
    rt:       Runtime&,
    w:        world::World&,
    players:  player::Manager&,
    mobs:     mob::Store&,
    perms:    permission::Engine&,
    java_srv: java_proto::Server&,
) {
    if res.ok {
        match res.action {
            BroadcastChat => {
                crossplay::broadcast_system_message(java_srv, rt.bedrock_srv, res.extra_text);
            },
            PrivateMessage => {
                crossplay::send_private_message(java_srv, rt.bedrock_srv, players, res.target_name, res.extra_text);
            },
            KickPlayer => {
                let _ = crossplay::kick_player(java_srv, rt.bedrock_srv, players, res.target_name, res.extra_text);
            },
            SetGamemode => {
                crossplay::sync_player_gamemode(java_srv, rt.bedrock_srv, players, res.target_name, permission::is_op(perms, res.target_name));
            },
            Teleport => {
                crossplay::sync_player_teleport(java_srv, rt.bedrock_srv, players, res.target_name);
            },
            GiveItem => {
                crossplay::sync_player_inventory_by_name(java_srv, rt.bedrock_srv, players, res.target_name);
            },
            XpChange => {
                crossplay::sync_player_xp(java_srv, players, res.target_name);
            },
            SetTime => {
                crossplay::broadcast_time(java_srv, rt.bedrock_srv, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
            },
            TickChange => {
                crossplay::broadcast_tick_state(java_srv, w.tick_rate, w.tick_frozen, w.tick_step_remaining);
                crossplay::broadcast_time(java_srv, rt.bedrock_srv, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
                w.tick_state_dirty = false;
            },
            SetWeather => {
                crossplay::broadcast_weather(java_srv, rt.bedrock_srv, w.weather_state.phase);
            },
            SetBlock => {
                crossplay::broadcast_block_change(java_srv, rt.bedrock_srv, res.x1, res.y1, res.z1, res.block_id);
            },
            FillRegion => {
                for bc in w.block_changes {
                    if bc.dim == world::DIM_OVERWORLD {
                        crossplay::broadcast_block_change(java_srv, rt.bedrock_srv, bc.x, bc.y, bc.z, bc.new_state);
                    }
                }
                w.block_changes.clear();
            },
            SummonMob => {
                let _ = mob::spawn_by_name(mobs, res.target_name, res.fx, res.fy, res.fz);
            },
            _ => {},
        }
    }
    if res.request_stop {
        net::request_stop();
    }
}

fn save_all_players(rt: Runtime&, players: player::Manager&) {
    if !rt.cfg.world.persistence { return; }
    var pdata_dir: u8[>..] = [];
    format(pdata_dir, rt.cfg.world.directory, "/playerdata");
    for &p in players.players {
        if p.online && p.username.len > 0 {
            let _ = player_persistence::save_player_by_uuid(pdata_dir, p);
        }
    }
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
    bedrock_proto::poll(rt.bedrock_srv, w, players, perms, drop_store, mobs, containers);
    java_proto::poll(java_srv, w, players, perms, drop_store, mobs, containers);
    bedrock_proto::poll(rt.bedrock_srv, w, players, perms, drop_store, mobs, containers);
    let _ = crossplay::flush_cross_edition_events(java_srv, rt.bedrock_srv);
    crossplay::sync_player_combat(java_srv, rt.bedrock_srv, players, w.age as! u64);

    if w.tick_state_dirty {
        crossplay::broadcast_tick_state(java_srv, w.tick_rate, w.tick_frozen, w.tick_step_remaining);
        crossplay::broadcast_time(java_srv, rt.bedrock_srv, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
        w.tick_state_dirty = false;
    }

    if !world::is_simulation_paused(w) {
        w.block_changes.clear();
        world::tick(w);
        let _ = falling::spawn_due_from_world(g_falling, w);
        let _ = redstone::tick_scheduled(w);
        let _ = fluid::tick_scheduled(w);
        if w.weather_changed {
            crossplay::broadcast_weather(java_srv, rt.bedrock_srv, w.weather_state.phase);
            w.weather_changed = false;
        }
        let _ = crossplay::sync_relit_chunks(java_srv, w);

        let _ = container::tick_furnaces(containers);
        var rt_drops: randomticks::LeafDrop[>..] = [];
        randomticks::tick_world_collect_drops(w, w.rng_state, 1, rt_drops);
        for rd in rt_drops {
            let _ = drops::spawn(drop_store, rd.x + 0.5, rd.y + 0.25, rd.z + 0.5, item::ItemStack { item_id: rd.item_id, count: rd.count });
        }
        for bc in w.block_changes {
            if bc.dim == world::DIM_OVERWORLD {
                crossplay::broadcast_block_change(java_srv, rt.bedrock_srv, bc.x, bc.y, bc.z, bc.new_state);
            }
        }
        w.block_changes.clear();

        // Spawn newly detached falling blocks at their exact block origin, step gravity once,
        // broadcast any landed solid blocks BEFORE RemoveActor/RemoveEntity (zero landing flicker),
        // and stream 20Hz Bedrock MoveActorDelta (ticks=1) updates.
        crossplay::sync_new_falling_blocks(java_srv, rt.bedrock_srv, g_falling);
        falling::tick_world(g_falling, w, drop_store);
        if w.block_changes.len > 0 {
            for bc in w.block_changes {
                if bc.dim == world::DIM_OVERWORLD {
                    crossplay::broadcast_block_change(java_srv, rt.bedrock_srv, bc.x, bc.y, bc.z, bc.new_state);
                }
            }
            w.block_changes.clear();
        }
        crossplay::sync_falling_blocks(java_srv, rt.bedrock_srv, g_falling);
        crack::tick(g_cracks);
        var prev_hp:   f32[>..] = [];
        var prev_food: i32[>..] = [];
        for p in players.players {
            prev_hp.push(p.health);
            prev_food.push(p.hunger_state.food);
        }
        player::tick_all(players, w.difficulty);
        for pi in players.players.len {
            if !players.players[pi].online { continue; }
            let env = player::tick_player_environment(players.players[pi], w);
            let hp_changed = players.players[pi].health != prev_hp[pi];
            let food_changed = players.players[pi].hunger_state.food != prev_food[pi];
            let took_dmg = players.players[pi].health < prev_hp[pi] || env.damage > 0.0;
            let send_health = hp_changed || food_changed || env.damage > 0.0;
            if env.meta_changed || send_health {
                if env.meta_changed {
                    players.players[pi].meta_dirty = true;
                }
                match players.players[pi].edition {
                    Bedrock => {
                        bedrock_proto::sync_player_vitals(rt.bedrock_srv, players.players[pi], w.age as! u64, env.meta_changed, send_health);
                    },
                    Java => {
                        java_proto::sync_player_vitals(java_srv, players.players[pi], env.meta_changed, send_health, took_dmg);
                    },
                }
            }
        }
        crossplay::sync_player_effects(java_srv, rt.bedrock_srv, players, w.age as! u64);
        crossplay::tick_player_push(java_srv, rt.bedrock_srv, players, w.age as! u64);
        mob::tick_all(mobs, w, players, w.rng_state);
        let _ = crossplay::publish_mob_sounds(java_srv, rt.bedrock_srv, mobs);
        let _ = combat_sim::drain_mob_projectiles(mobs, g_projectiles);
        let _ = combat_sim::tick_projectiles_full(g_projectiles, w, players, mobs);
        var detonated: mob::QueuedExplosion[>..] = [];
        let _ = combat_sim::process_mob_explosions_collect(mobs, w, players, true, detonated);
        for q in detonated {
            crossplay::broadcast_explosion(java_srv, rt.bedrock_srv, q.x, q.y, q.z, q.power);
        }
        if w.block_changes.len > 0 {
            for bc in w.block_changes {
                if bc.dim == world::DIM_OVERWORLD {
                    crossplay::broadcast_block_change(java_srv, rt.bedrock_srv, bc.x, bc.y, bc.z, bc.new_state);
                }
            }
            w.block_changes.clear();
        }
        crossplay::sync_player_combat(java_srv, rt.bedrock_srv, players, w.age as! u64);
        for &p in players.players {
            if p.pending_death_msg.len > 0 {
                crossplay::broadcast_system_message(java_srv, rt.bedrock_srv, p.pending_death_msg);
                p.pending_death_msg.clear();
            }
        }

        if rt.cfg.world.spawn_mobs && (rt.ticks_executed % 5) == 0 {
            let bedrock_spawn = config::eq_ignore_case(rt.cfg.world.spawn_mode, "bedrock");
            let _ = mobspawn::spawn_tick(w, players, mobs, w.rng_state, bedrock_spawn);
        }
        // Spawn newly created drops at their exact break origin BEFORE stepping tick 1 so Bedrock
        // immediately receives AddItemActor + MoveActorDelta(ticks=1) with zero spawn stall.
        crossplay::sync_new_drops(java_srv, rt.bedrock_srv, drop_store);
        drops::tick_world(drop_store, w);
    }
    rt.ticks_executed++;

    crossplay::sync_player_positions(java_srv, rt.bedrock_srv, players, w.age as! u64);
    crossplay::sync_drops(java_srv, rt.bedrock_srv, drop_store, players);
    if (rt.ticks_executed % 2) == 0 {
        crossplay::sync_mobs(java_srv, rt.bedrock_srv, mobs);
    }
    if (rt.ticks_executed % 5) == 0 {
        let _ = crossplay::sync_furnace_block_states(containers, w, java_srv, rt.bedrock_srv);
        java_proto::sync_open_furnaces(java_srv, containers);
    }
    anticheat::decay_all(anticheat::g_engine);
    if (rt.ticks_executed % 20) == 0 {
        crossplay::broadcast_time(java_srv, rt.bedrock_srv, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
        let _ = crossplay::sync_locator_bar(java_srv, players, rt.cfg.world.locator_bar);
        terrain::release_steel_if_idle(3000000000);
    }

    // Drain & execute queued plugin HostActions (Broadcast, Kick, SetBlock, RunCommand)
    if plugin::g_bus.host_actions.len > 0 {
        var acts: plugin::HostAction[>..] = [];
        plugin::drain_host_actions(plugin::g_bus, acts);
        for a in acts {
            match a.kind {
                Broadcast => {
                    crossplay::broadcast_system_message(java_srv, rt.bedrock_srv, a.text);
                },
                Kick => {
                    let _ = crossplay::kick_player(java_srv, rt.bedrock_srv, players, a.target, a.text);
                },
                SetBlock => {
                    world::set_block(w, a.x, a.y, a.z, a.block_id);
                    crossplay::broadcast_block_change(java_srv, rt.bedrock_srv, a.x, a.y, a.z, a.block_id);
                },
                RunCommand => {
                    let pres = command::dispatch("plugin", true, a.text, w, players, perms);
                    apply_console_command_result(pres, rt, w, players, mobs, perms, java_srv);
                },
            }
        }
    }
    if (rt.ticks_executed % 200) == 0 && w.chunks.len > 0 {
        // Evict chunks far from the active player (or all non-spawn chunks when empty)
        var found_p = false;
        var pcx:        i32 = 0;
        var pcz:        i32 = 0;
        var online_cnt: i32 = 0;
        for p in players.players {
            if p.online {
                online_cnt++;
                if !found_p {
                    pcx = world::floor_div16(p.x as i32);
                    pcz = world::floor_div16(p.z as i32);
                    found_p = true;
                }
            }
        }
        if online_cnt == 0 {
            let _ = world::evict_far_chunks(w, world::floor_div16(w.spawn_x), world::floor_div16(w.spawn_z), 1);
        } else if online_cnt == 1 {
            let keep_r = (if rt.cfg.java.view_distance > rt.cfg.bedrock.view_distance { rt.cfg.java.view_distance } else { rt.cfg.bedrock.view_distance }) + 2;
            let _ = world::evict_far_chunks(w, pcx, pcz, keep_r);
        }
    }

    // Poll interactive console stdin commands when running in plain (non-TUI) mode
    if !logging::tui_active {
        var cmd_line: u8[>..] = [];
        if net::stdin_readline(cmd_line) {
            let res = command::dispatch("console", true, cmd_line, w, players, perms);
            if res.output.len > 0 {
                logging::info("console", res.output);
            }
            apply_console_command_result(res, rt, w, players, mobs, perms, java_srv);
        }
    }

    let autosave_ticks = (rt.cfg.world.autosave_seconds as i64) * 20;
    if rt.cfg.world.persistence && autosave_ticks > 0 && (rt.ticks_executed % autosave_ticks) == 0 {
        let saved = world::save_dirty_chunks(w);
        save_all_players(rt, players);
        if containers.dirty {
            var dim_dir: u8[>..] = [];
            format(dim_dir, rt.cfg.world.directory, "/dimensions");
            let _ = container::save_file(dim_dir, containers);
        }
        if saved > 0 {
            var msg: u8[>..] = [];
            format(msg, "Autosaved ", saved, " dirty chunks");
            logging::info("Server", msg);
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
    let _ = plugin::dispatch(plugin::g_bus, ev);

    java_proto::stop(java_srv);
    bedrock_proto::nethernet_stop();
    bedrock_proto::stop(rt.bedrock_srv);

    if rt.cfg.world.persistence {
        var dim_dir: u8[>..] = [];
        format(dim_dir, rt.cfg.world.directory, "/dimensions");
        let _ = make_dir(rt.cfg.world.directory);
        let _ = make_dir(dim_dir);
        let saved = world::save_dirty_chunks(w);
        let meta = persistence::LevelMeta {
            seed:       w.seed,
            daytime:    w.daytime,
            raining:    w.weather_state.phase != weather::Phase.Clear,
            thundering: w.weather_state.phase == weather::Phase.Thunder,
        };
        var level_path: u8[>..] = [];
        format(level_path, dim_dir, "/level.json");
        let _ = persistence::save_level_meta(level_path, meta);
        var msg: u8[>..] = [];
        format(msg, "Shutdown complete (saved ", saved, " dirty chunks)");
        logging::info("Server", msg);
    } else {
        logging::info("Server", "Shutdown complete");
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
    var dim_dir: u8[>..] = [];
    format(dim_dir, rt.cfg.world.directory, "/dimensions");
    if rt.cfg.world.persistence {
        let _ = container::load_file(dim_dir, containers);
    }
    if !start_server(rt, java_srv, plugins) { return false; }
    var tui_st = tui::State {};
    if rt.use_tui && max_ticks == 0 {
        if !tui::start(tui_st) {
            logging::tui_active = false;
        }
    }
    var next_tick_ns = clock_ns();
    while !net::stop_requested() {
        if tui_st.active {
            var tui_res = command::CommandResult {};
            if tui::poll_input(tui_st, w, players, perms, tui_res) {
                apply_console_command_result(tui_res, rt, w, players, mobs, perms, java_srv);
            }
        }
        tick_once(rt, w, players, mobs, drop_store, containers, perms, java_srv);
        if tui_st.active {
            tui::render(tui_st, rt.cfg, player::online_count(players), rt.ticks_executed);
        }
        if max_ticks > 0 && rt.ticks_executed >= max_ticks {
            break;
        }
        // Fixed-cadence pacing (default 50.0ms / 20.0 Hz, adjustable via /tick rate & /tick sprint)
        // so entity interpolation (MoveActorDelta ticks=1) never drifts or stutters from sleep overshoot.
        let step_ns = world::tick_interval_ns(w);
        if step_ns <= 0 {
            next_tick_ns = clock_ns();
        } else {
            next_tick_ns += step_ns;
            let now_after = clock_ns();
            if now_after < next_tick_ns {
                let rem_ns = next_tick_ns - now_after;
                if rem_ns >= 1000000 {
                    sleep_ms(rem_ns / 1000000);
                }
            } else if now_after - next_tick_ns > step_ns * 5 {
                next_tick_ns = now_after;
            }
        }
    }
    if tui_st.active {
        tui::stop(tui_st);
    }
    if rt.cfg.world.persistence {
        save_all_players(rt, players);
        if containers.dirty {
            let _ = container::save_file(dim_dir, containers);
        }
    }
    stop_server(rt, w, java_srv, plugins);
    return true;
}
