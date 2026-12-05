// LivingWorld Server 20 Hz Tick Orchestrator (phase dispatch & telemetry).
namespace server;

import std;
import core.config;
import gameplay.permission;
import gameplay.container;
import gameplay.anticheat;
import world.world;
import world.crack;
import entity.drops;
import entity.player;
import entity.mob;
import protocol.java;
import protocol.bedrock;
import protocol.crossplay;
import protocol.resourcepack_http;
import server.tick_state;
import server.tick_world;
import server.tick_players;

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
    let tick_start_ns = clock_ns();
    var phase_start = tick_start_ns;
    if rt.bench_profile { rt.profile_ns = [0; 6]; }
    if java_proto::g_damage_trace_enabled { java_proto::g_damage_trace_tick = rt.ticks_executed + 1; }

    let java_on = config::java_enabled(rt.cfg);
    let bedrock_on = config::bedrock_enabled(rt.cfg);
    let crossplay_on = java_on && bedrock_on;

    // Phase 0: Flush deferred contact/air/motion/vitals queues and poll network adapters.
    if java_on {
        if java_srv.pending_contact_metadata.len > 0 || java_srv.pending_fire_flags.len > 0 {
            java_proto::flush_contact_metadata_dim(java_srv, players);
        }
        if java_srv.pending_air_metadata.len > 0 {
            java_proto::flush_player_air_metadata_dim(java_srv, players);
        }
        if java_srv.pending_motion.len > 0 {
            java_proto::flush_player_motion_dim(java_srv, players);
        }
        if java_srv.pending_melee_vitals.len > 0 {
            java_proto::flush_player_melee_vitals_dim(java_srv, players);
        }

        java_proto::poll(java_srv, w, players, perms, drop_store, mobs, containers);
        if resourcepack::g_pack_http_fd >= 0 {
            resourcepack::poll_pack_http();
        }
    }
    if bedrock_on && rt.bedrock_srv.udp_fd >= 0 {
        bedrock_proto::begin_chunk_tick(rt.bedrock_srv);
        if rt.bedrock_srv.peers.len > 0 || bedrock_proto::has_active_nethernet_activity() || (rt.ticks_executed % BEDROCK_IDLE_POLL_PERIOD) == 0 {
            bedrock_proto::poll(rt.bedrock_srv, w, players, perms, drop_store, mobs, containers);
        } else {
            bedrock_proto::poll_nethernet_http(rt.bedrock_srv, players);
        }
    }

    let sim_paused = world::is_simulation_paused(w);
    if players.players.len > 0 {
        tick_command_instant_health(java_srv, players, true);
    }
    if crossplay_on {
        let _ = crossplay::flush_cross_edition_events_dim(java_srv, rt.bedrock_srv, players);
    }
    let online_cnt, has_bedrock_player, has_pending_combat = scan_player_presence(players);
    rt.last_online_count = online_cnt;
    let has_online = online_cnt > 0;
    if has_online {
        if has_pending_combat {
            crossplay::sync_player_combat(java_srv, rt.bedrock_srv, players, w.age as! u64);
        }
        if bedrock_on && rt.bedrock_srv.peers.len > 0 {
            bedrock_proto::sync_cooldown_hud(rt.bedrock_srv, players, mobs, w);
        }
        if drop_store.has_new_drops {
            crossplay::sync_new_drops_dim(java_srv, rt.bedrock_srv, players, drop_store);
        }
    }
    if w.tick_state_dirty {
        crossplay::broadcast_tick_state(java_srv, w.tick_rate, w.tick_frozen, w.tick_step_remaining);
        crossplay::broadcast_time(java_srv, rt.bedrock_srv, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
        w.tick_state_dirty = false;
    }
    if rt.bench_profile {
        let now = clock_ns();
        rt.profile_ns[0] = now - phase_start;
        phase_start = now;
    }

    // Flush any Phase-0 block reactions (bubble columns from Magma Block / Soul Sand, lava/water reactions)
    // before tick_world_phase clears the scratch buffer.
    if w.block_changes.len > 0 {
        crossplay::broadcast_block_changes_dim(java_srv, rt.bedrock_srv, players, w.block_changes);
        w.block_changes.clear();
    }

    // Phases 1-4: Authoritative simulation (skipped when tick-frozen).
    if !sim_paused {
        tick_world_phase(rt, w, players, containers, java_srv, tick_start_ns);
        if rt.bench_profile {
            let now = clock_ns();
            rt.profile_ns[1] = now - phase_start;
            phase_start = now;
        }
        tick_random_ticks_phase(w, players, drop_store, has_online, tick_start_ns);
        if rt.bench_profile {
            let now = clock_ns();
            rt.profile_ns[2] = now - phase_start;
            phase_start = now;
        }
        if w.block_changes.len > 0 {
            crossplay::broadcast_block_changes_dim(java_srv, rt.bedrock_srv, players, w.block_changes);
            w.block_changes.clear();
        }
        tick_falling_blocks_phase(rt, w, players, mobs, drop_store, java_srv);
        if g_cracks.entries.len > 0 {
            crack::tick(g_cracks);
        }
        if bedrock_on && has_online && rt.bedrock_srv.peers.len > 0 {
            for pi in rt.bedrock_srv.peers.len {
                if rt.bedrock_srv.peers[pi].active && rt.bedrock_srv.peers[pi].spawned {
                    let _ = bedrock_proto::tick_bedrock_portal_transition(rt.bedrock_srv, pi, w, players);
                }
            }
        }
    }
    // Phase 3: Players (Vanilla Java 26.3 TickRateManager.isEntityFrozen(Player) == false;
    // players continue ticking vitals, hunger/regen, and status effects while /tick freeze is active).
    if has_online {
        tick_players_phase(rt, w, players, java_srv, online_cnt);
        if !sim_paused {
            let _ = tick_overworld_sleep_skip(rt, w, players, java_srv);
        }
    }
    if rt.bench_profile {
        let now = clock_ns();
        rt.profile_ns[3] = now - phase_start;
        phase_start = now;
    }
    // Phase 4: Non-player entities (skipped when tick-frozen).
    if !sim_paused {
        tick_entities_phase(rt, w, players, mobs, drop_store, java_srv, has_online, tick_start_ns);
    }
    if rt.bench_profile {
        let now = clock_ns();
        rt.profile_ns[4] = now - phase_start;
        phase_start = now;
    }

    // Phase 5: Weather, periodic broadcasts, maintenance, console I/O, and TX flush.
    if w.weather_changed {
        crossplay::broadcast_weather_dim(java_srv, rt.bedrock_srv, players, world::DIM_OVERWORLD, w.weather_state);
        w.weather_changed = false;
        w.weather_state.rain_level_changed = false;
        w.weather_state.thunder_level_changed = false;
    } else if w.weather_state.rain_level_changed || w.weather_state.thunder_level_changed {
        crossplay::broadcast_weather_levels_dim(java_srv, players, world::DIM_OVERWORLD, w.weather_state);
        w.weather_state.rain_level_changed = false;
        w.weather_state.thunder_level_changed = false;
    }
    rt.ticks_executed++;

    if has_online {
        if crossplay_on && (rt.bedrock_srv.peers.len > 0 || has_bedrock_player) {
            crossplay::sync_player_positions(java_srv, rt.bedrock_srv, players, w.age as! u64);
        }
        crossplay::flush_advancement_notifications(java_srv, rt.bedrock_srv, players);
    }
    if has_online && (drop_store.items.len > 0 || drop_store.orbs.len > 0) {
        crossplay::sync_drops(java_srv, rt.bedrock_srv, drop_store, players);
    }
    if has_online && mobs.mobs.len > 0 && (rt.ticks_executed % MOB_SYNC_PERIOD_TICKS) == 0 {
        crossplay::sync_mobs_dim(java_srv, rt.bedrock_srv, players, mobs);
    }
    if containers.furnaces.len > 0 && (rt.ticks_executed % FURNACE_SYNC_PERIOD) == FURNACE_SYNC_PHASE {
        let _ = crossplay::sync_furnace_block_states_dim(containers, w, java_srv, rt.bedrock_srv, players);
        if has_online {
            if java_on && java_srv.conns.len > 0 {
                java_proto::sync_open_furnaces(java_srv, containers);
            }
            if bedrock_on && rt.bedrock_srv.peers.len > 0 {
                bedrock_proto::sync_open_furnaces(rt.bedrock_srv, containers);
            }
        }
    }
    if has_online {
        anticheat::decay_all(anticheat::g_engine);
    }
    if has_online && (rt.ticks_executed % TIME_SYNC_PERIOD_TICKS) == 0 {
        crossplay::broadcast_time(java_srv, rt.bedrock_srv, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
        if java_on && rt.cfg.world.locator_bar && players.players.len >= 2 && java_srv.conns.len > 0 {
            let _ = crossplay::sync_locator_bar(java_srv, players, true);
        }
    }
    if world::async_chunk_gen_has_work() && (clock_ns() - tick_start_ns) < MAINTENANCE_BUDGET_NS {
        let _ = world::tick_async_chunk_gen_default(w);
    }
    tick_maintenance_phase(rt, w, players, mobs, containers, perms, java_srv, has_online, online_cnt, tick_start_ns);
    if java_on && java_srv.conns.len > 0 {
        java_proto::flush_all_tx(java_srv);
    }
    let tick_end_ns = clock_ns();
    if rt.bench_profile { rt.profile_ns[5] = tick_end_ns - phase_start; }
    record_tick_work(rt, tick_end_ns - tick_start_ns);
}
