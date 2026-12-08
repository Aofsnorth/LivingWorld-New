// LivingWorld Server 20 Hz Tick Orchestrator (phase dispatch & telemetry).
namespace server;

import std;
import core.config;
import core.version;
import gameplay.blocks;
import gameplay.permission;
import gameplay.container;
import gameplay.anticheat;
import plugin.bridge;
import command.command;
import world.world;
import world.crack;
import entity.drops;
import entity.spatial;
import entity.player;
import entity.mob;
import protocol.java;
import protocol.bedrock;
import protocol.crossplay;
import protocol.resourcepack_http;
import server.tick_state;
import server.tick_world;
import server.tick_players;

// Reusable zero-allocation CSR scratch for O(P + M) per-tick player entity cramming (VP-PF06).
var g_cram_scratch:     spatial::CrammingScratch   = spatial::CrammingScratch {};
var g_cram_player_body: i32[>..]                   = [];
var g_cram_victim_idxs: i64[>..]                   = [];
var g_ext_actions_buf:  plugin::SidecarAction[>..] = [];
var g_ext_cmd_buf:      u8[>..]                    = [];

// Executes live Java datapack #minecraft:load / #minecraft:tick tags (EXT-03) and
// drains inbound sidecar actions (EXT-04: runCommand, sendMessage, setBlock, spawnEntity).
fn flush_ext_sidecar_actions_and_datapacks(
    rt:         Runtime&,
    w:          world::World&,
    players:    player::Manager&,
    perms:      permission::Engine&,
    mobs:       mob::Store&,
    java_srv:   java_proto::Server&,
    sim_paused: bool,
) {
    if g_ext_runtime.enabled && g_ext_runtime.initialized {
        if !g_ext_runtime.datapack_load_ran && g_ext_runtime.datapack_rt.load_tag.len > 0 {
            g_ext_runtime.datapack_load_ran = true;
            let _ = command::dispatch("Server", true, "/function #minecraft:load", w, players, perms);
        }
        if !sim_paused && g_ext_runtime.datapack_rt.tick_tag.len > 0 {
            let _ = command::dispatch("Server", true, "/function #minecraft:tick", w, players, perms);
        }
    }
    if !plugin::bridge_has_sidecar_actions() { return; }
    g_ext_actions_buf.clear();
    let _ = plugin::bridge_drain_sidecar_actions(g_ext_actions_buf);
    for i in g_ext_actions_buf.len {
        let act = g_ext_actions_buf[i];
        if act.kind == plugin::SIDECAR_ACT_RUN_COMMAND && act.text.len > 0 {
            g_ext_cmd_buf.clear();
            if act.text[0] != 47 { g_ext_cmd_buf.push(47); }
            g_ext_cmd_buf.append(act.text);
            let _ = command::dispatch("Server", true, g_ext_cmd_buf, w, players, perms);
        } else if act.kind == plugin::SIDECAR_ACT_SEND_MESSAGE && act.text.len > 0 {
            crossplay::broadcast_system_message(java_srv, rt.bedrock_srv, act.text);
        } else if act.kind == plugin::SIDECAR_ACT_SET_BLOCK && act.text.len > 0 {
            let bid = blocks::id_by_name(act.text);
            if bid != blocks::AIR || act.text == "minecraft:air" || act.text == "air" {
                world::set_block_dim(w, act.dim, act.x, act.y, act.z, bid);
            }
        } else if act.kind == plugin::SIDECAR_ACT_SPAWN_ENTITY && act.text.len > 0 {
            let _ = mob::spawn_by_name_dim(mobs, act.text, act.x + 0.5, act.y + 0.0, act.z + 0.5, act.dim);
        }
    }
    g_ext_actions_buf.clear();
}

// Vanilla Java 26.3 LivingEntity.pushEntities / GameRules.RULE_MAX_ENTITY_CRAMMING player hook.
fn tick_player_entity_cramming(
    rt:       Runtime&,
    w:        world::World&,
    players:  player::Manager&,
    mobs:     mob::Store&,
    java_srv: java_proto::Server&,
) {
    let max_cramming = command::g_gamerules.max_entity_cramming;
    if max_cramming <= 0 { return; }
    let p_len = players.players.len;
    let m_len = mobs.mobs.len;
    if p_len == 0 || (p_len + m_len - 1) < max_cramming { return; }

    spatial::cramming_scratch_clear(g_cram_scratch);
    g_cram_player_body.clear();
    g_cram_victim_idxs.clear();

    // Pass 1 (O(P)): identify eligible survival/adventure cramming victims and index all pushable players.
    for pi in p_len {
        let p .= players.players[pi];
        if !p.online || !p.alive || p.gamemode == 3 || p.climbing || p.sleeping || p.riding_entity_id > 0
            || !is_finite(p.x) || !is_finite(p.y) || !is_finite(p.z) {
            g_cram_player_body.push(-1);
            continue;
        }
        let ph = spatial::player_pose_height(p.sneaking, p.swimming, p.elytra_flying, p.sleeping);
        let bidx = g_cram_scratch.bodies.len as i32;
        g_cram_player_body.push(bidx);
        g_cram_scratch.bodies.push(spatial::Body {
            id:     p.entity_id,
            x:      p.x,
            y:      p.y,
            z:      p.z,
            radius: 0.3,
            height: ph,
            dim:    p.dim,
        });
        if p.gamemode == 0 || p.gamemode == 2 {
            g_cram_victim_idxs.push(pi);
        }
    }
    if g_cram_victim_idxs.len == 0 { return; }

    // Pass 2 (O(M)): index living, non-ridden mobs once per tick (single def_by_id/hitbox lookup per mob).
    for mi in m_len {
        let m .= mobs.mobs[mi];
        if !m.alive || !m.is_living || m.rider_entity_id > 0 || !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) { continue; }
        let def = mob::def_by_id(m.species);
        let mw, eh = mob::mob_hitbox_size(m, def);
        g_cram_scratch.bodies.push(spatial::Body {
            id:     m.entity_id,
            x:      m.x,
            y:      m.y,
            z:      m.z,
            radius: mw * 0.5,
            height: eh,
            dim:    m.dim,
        });
    }
    if g_cram_scratch.bodies.len - 1 < max_cramming { return; }

    // Build 4-block CSR grid once and query each eligible victim in O(1) average time.
    spatial::cramming_build_csr(g_cram_scratch);

    for vi in g_cram_victim_idxs.len {
        let pi = g_cram_victim_idxs[vi];
        let p .= players.players[pi];
        let self_bidx = g_cram_player_body[pi];
        let ph = g_cram_scratch.bodies[self_bidx].height;
        let overlap_count = spatial::cramming_count_overlaps(
            g_cram_scratch,
            self_bidx,
            p.dim,
            p.x,
            p.y,
            p.z,
            0.3,
            ph,
            max_cramming,
        );

        if overlap_count >= max_cramming {
            let rand_mod4 = w.rng_state.rand_int(4) as i32;
            if spatial::should_apply_cramming(overlap_count, max_cramming, rand_mod4) {
                let cram_dmg = spatial::cramming_damage(overlap_count, max_cramming, rand_mod4);
                let dealt = player::apply_damage_with_epf_cause(p, cram_dmg, false, true, 0, "cramming");
                if dealt > 0.0 {
                    let died = !p.alive;
                    if p.edition == version::Edition.Java {
                        if died {
                            java_proto::sync_player_env_fatal_damage(java_srv, players, pi, "cramming");
                        } else {
                            java_proto::sync_player_contact_damage(java_srv, players, pi, "cramming");
                        }
                        crossplay::broadcast_bedrock_player_hurt(rt.bedrock_srv, p, died, "cramming");
                    } else if died {
                        crossplay::sync_player_contact_damage(java_srv, rt.bedrock_srv, players, pi, w.age as! u64, "cramming");
                    } else {
                        bedrock_proto::sync_player_vitals(rt.bedrock_srv, p, w.age as! u64, true, true);
                        p.pending_hurt = true;
                    }
                }
            }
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
    }
    if resourcepack::g_pack_http_fd >= 0 {
        resourcepack::poll_pack_http();
    }
    if bedrock_on && rt.bedrock_srv.udp_fd >= 0 {
        bedrock_proto::begin_chunk_tick(rt.bedrock_srv);
        if rt.bedrock_srv.peers.len > 0 || bedrock_proto::has_active_nethernet_activity() || (rt.ticks_executed % BEDROCK_IDLE_POLL_PERIOD) == 0 {
            bedrock_proto::poll(rt.bedrock_srv, w, players, perms, drop_store, mobs, containers);
        }
    }
    if command::has_pending_kill_requests() {
        let _ = command::flush_pending_kill_requests(mobs, drop_store);
    }

    let sim_paused = world::is_simulation_paused(w);
    if players.players.len > 0 {
        tick_command_instant_health(java_srv, players, true);
    }
    if crossplay_on {
        let _ = crossplay::flush_cross_edition_events_dim(java_srv, rt.bedrock_srv, players);
    }
    if java_proto::has_pending_death_drops() {
        java_proto::flush_pending_death_drops(drop_store);
    }
    if command::has_pending_give_drops() {
        command::flush_pending_give_drops(drop_store);
    }
    if redstone::has_pending_popped_drops() {
        flush_pending_redstone_popped_drops(w, drop_store);
    }
    flush_ext_sidecar_actions_and_datapacks(rt, w, players, perms, mobs, java_srv, sim_paused);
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
        if mobs.has_new_mobs {
            crossplay::sync_new_mobs_dim(java_srv, rt.bedrock_srv, players, mobs);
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
            tick_player_entity_cramming(rt, w, players, mobs, java_srv);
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
    if java_proto::has_pending_death_drops() {
        java_proto::flush_pending_death_drops(drop_store);
        if has_online && drop_store.has_new_drops {
            crossplay::sync_new_drops_dim(java_srv, rt.bedrock_srv, players, drop_store);
        }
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
    // Note: extension host ticking (`tick_extensions_for_config` -> `ext_runtime_tick`) is
    // dispatched once per tick inside `tick_maintenance_phase` only when `rt.cfg.extensions.enabled`.
    tick_maintenance_phase(rt, w, players, mobs, containers, perms, java_srv, has_online, online_cnt, tick_start_ns);
    if java_on && java_srv.conns.len > 0 {
        java_proto::flush_all_tx(java_srv);
    }
    let tick_end_ns = clock_ns();
    if rt.bench_profile { rt.profile_ns[5] = tick_end_ns - phase_start; }
    record_tick_work(rt, tick_end_ns - tick_start_ns);
}
