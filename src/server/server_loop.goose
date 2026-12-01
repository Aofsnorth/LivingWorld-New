// LivingWorld Server Runtime State & 20 Hz Tick Execution Loop helpers.
namespace server;

import std;
import os;
import core.config;
import core.version;
import core.logging;
import core.net;
import gameplay.permission;
import gameplay.item;
import entity.drops;
import entity.falling;
import gameplay.container;
import command.command;
import gameplay.anticheat;
import world.world;
import world.terrain;
import world.redstone;
import world.interact;
import world.fluid;
import world.fire;
import world.randomticks;
import entity.mobspawn;
import world.crack;
import entity.player;
import entity.player.persistence;
import entity.mob;
import entity.combat_sim;
import entity.vehicle.minecart;
import protocol.java;
import protocol.bedrock;
import protocol.crossplay;
import plugin.plugin;
import protocol.resourcepack_http;

const TICK_INTERVAL_NS:      i64 = 50000000;  // 20 Hz = 50 ms
const RANDOM_TICK_BUDGET_NS: i64 = 20000000;  // skip random ticks if tick work already exceeds 20 ms
const MAINTENANCE_BUDGET_NS: i64 = 25000000;  // defer non-critical maintenance (eviction/autosave/mobspawn) if tick work > 25 ms

var g_projectiles = combat_sim::ProjectileStore {};
var g_cracks = crack::Tracker {};
var g_falling = falling::Store {};
var g_rt_drops:        randomticks::LeafDrop[>..]       = [];
var g_rt_centers:      randomticks::PlayerChunk[>..<]   = [];
var g_detonated:       mob::QueuedExplosion[>..]        = [];
var g_due_fire:        world::ScheduledTick[>..]        = [];
var g_fire_players:    fire::PlayerPos[>..]             = [];
var g_ignited_tnt:     fire::IgnitedTnt[>..]            = [];
var g_anvil_impacts:   falling::AnvilImpact[>..]        = [];
var g_fire_rng:        fire::JavaRng                    = fire::java_rng_from_seed(1337);
var g_tnt_expls:       combat_sim::ExplosionResult[>..] = [];
var g_dripleaf_events: interact::DripleafEvent[>..]     = [];
var g_prev_hp:         f32[>..<]                        = [];
var g_prev_food:       i32[>..<]                        = [];
var g_host_acts:       plugin::HostAction[>..]          = [];
var g_cmd_line:        u8[>..]                          = [];
var g_save_dir:        u8[>..]                          = [];
var g_save_msg:        u8[>..]                          = [];

struct Runtime {
    cfg:                config::Config        = config::Config {},
    bedrock_srv:        bedrock_proto::Server = bedrock_proto::Server {},
    started:            bool                  = false,
    stopped:            bool                  = false,
    use_tui:            bool                  = false,
    bench_metrics:      bool                  = false,
    bench_profile:      bool                  = false,
    profile_ns:         i64[6]                = [0; 6],
    ticks_executed:     i64                   = 0,
    last_tick_work_ns:  i64                   = 0,
    tick_work_accum_ns: i64                   = 0,
    tick_work_samples:  i64                   = 0,
    mspt_work_x10:      i64                   = 0, // work-only MSPT in tenths of ms (excludes sleep)
    peak_tick_work_ns:  i64                   = 0,
    evict_pending:      bool                  = false,
    autosave_pending:   bool                  = false,
}

fn record_tick_work(rt: Runtime&, work_ns: i64) {
    let clamped = if work_ns < 0 { 0 } else { work_ns };
    rt.last_tick_work_ns = clamped;
    if clamped > rt.peak_tick_work_ns {
        rt.peak_tick_work_ns = clamped;
    }
    rt.tick_work_accum_ns += clamped;
    rt.tick_work_samples++;
    if rt.tick_work_samples >= 10 {
        // Tenths of a millisecond: (avg_ns) / 100_000
        rt.mspt_work_x10 = (rt.tick_work_accum_ns / rt.tick_work_samples) / 100000;
        rt.tick_work_accum_ns = 0;
        rt.tick_work_samples = 0;
    } else if rt.ticks_executed <= 1 {
        rt.mspt_work_x10 = clamped / 100000;
    }
}

fn current_mspt_x10(rt: Runtime&) -> i64 {
    return rt.mspt_work_x10;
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
                crossplay::broadcast_weather(java_srv, rt.bedrock_srv, w.weather_state);
            },
            SetBlock => {
                crossplay::broadcast_block_change(java_srv, rt.bedrock_srv, res.x1, res.y1, res.z1, res.block_id);
            },
            FillRegion => {
                crossplay::broadcast_block_changes(java_srv, rt.bedrock_srv, w.block_changes);
                w.block_changes.clear();
            },
            SummonMob => {
                let _ = mob::spawn_by_name(mobs, res.target_name, res.fx, res.fy, res.fz);
            },
            OpChange => {
                crossplay::sync_player_op_change(java_srv, rt.bedrock_srv, players, res.target_name, res.arg_i32 as u8, res.extra_text);
            },
            _ => {},
        }
    }
    if res.request_stop {
        net::request_stop();
    }
}

fn count_online_players(players: player::Manager&) -> i32 {
    var count: i32 = 0;
    for &p in players.players {
        if p.online { count++; }
    }
    return count;
}

fn save_all_players(rt: Runtime&, players: player::Manager&) {
    if !rt.cfg.world.persistence { return; }
    if count_online_players(players) == 0 { return; }
    g_save_dir.clear();
    format(g_save_dir, rt.cfg.world.directory, "/playerdata");
    for &p in players.players {
        if p.online && p.username.len > 0 {
            let _ = player_persistence::save_player_by_uuid(g_save_dir, p);
        }
    }
}

// Authoritative command-effect phase after polling and before ordinary vitals
// snapshots. The Java adapter only publishes the accepted domain transitions.
fn tick_command_instant_health(java_srv: java_proto::Server&, players: player::Manager&, simulate: bool) {
    if players.players.len == 0 { return; }
    for &p in players.players {
        let state .= p.command_instant_health;
        if !state.pending_add && !state.active && !state.pending_remove && !state.particles && !state.health_dirty { continue; }
        let phase = player::prepare_command_instant_health_tick(p, simulate);
        if !p.online { continue; }
        if phase.publish_health || phase.clear_particles {
            java_proto::send_command_health_metadata(java_srv, p, phase.publish_health, false, phase.clear_particles);
        }
        if phase.remove {
            java_proto::send_command_instant_health_effect(java_srv, p.entity_id, 0, 0, true);
        }
        if phase.add {
            java_proto::send_command_instant_health_effect(java_srv, p.entity_id, phase.amplifier, phase.duration_ticks, false);
        }
        if !phase.apply { continue; }
        if phase.start_particles {
            java_proto::send_command_health_metadata(java_srv, p, false, true, true);
        }
        if java_proto::g_damage_trace_enabled { java_proto::damage_trace_player(p, "command_effect:before"); }
        let outcome = player::tick_command_instant_health(p);
        if outcome.expired {
            java_proto::send_command_instant_health_effect(java_srv, p.entity_id, 0, 0, true);
        }
        if outcome.health_changed { java_proto::sync_player_health(java_srv, p.entity_id, p); }
        if java_proto::g_damage_trace_enabled { java_proto::damage_trace_player(p, "command_effect:after"); }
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
    if java_srv.pending_contact_metadata.len > 0 || java_srv.pending_fire_flags.len > 0 {
        java_proto::flush_contact_metadata(java_srv);
    }
    java_proto::flush_player_air_metadata(java_srv);
    java_proto::flush_player_motion(java_srv);
    java_proto::flush_player_melee_vitals(java_srv);

    java_proto::poll(java_srv, w, players, perms, drop_store, mobs, containers);
    resourcepack::poll_pack_http();
    bedrock_proto::poll(rt.bedrock_srv, w, players, perms, drop_store, mobs, containers);
    let sim_paused = world::is_simulation_paused(w);
    if players.players.len > 0 {
        tick_command_instant_health(java_srv, players, !sim_paused);
    }
    let _ = crossplay::flush_cross_edition_events(java_srv, rt.bedrock_srv);
    let online_cnt = count_online_players(players);
    let has_online = online_cnt > 0;
    if has_online {
        crossplay::sync_player_combat(java_srv, rt.bedrock_srv, players, w.age as! u64);
        bedrock_proto::sync_cooldown_hud(rt.bedrock_srv, players, mobs, w);
        if drop_store.has_new_drops {
            crossplay::sync_new_drops(java_srv, rt.bedrock_srv, drop_store);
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
    if !sim_paused {
        w.block_changes.clear();
        var light_budget: i32 = 2;
        var sched_budget: i32 = 256;
        if w.scheduled.len > 0 || w.pending_light_edits.len > 0 || w.dirty_light.len > 0 {
            let pre_world_ns = clock_ns() - tick_start_ns;
            if pre_world_ns >= MAINTENANCE_BUDGET_NS {
                light_budget = 0;
                sched_budget = 64;
            } else if pre_world_ns >= 15000000 {
                light_budget = 1;
            }
        }
        world::tick_budgeted(w, sched_budget, light_budget);
        if w.due_gravity.len > 0 {
            let _ = falling::spawn_due_from_world(g_falling, w);
        }
        if w.due_redstone.len > 0 {
            let _ = redstone::tick_scheduled(w);
        }
        if w.due_fluids.len > 0 {
            let _ = fluid::tick_scheduled(w);
        }
        g_due_fire.clear();
        world::drain_due_fire(w, g_due_fire);
        if g_due_fire.len > 0 {
            g_fire_players.clear();
            for &fp in players.players {
                if fp.online {
                    g_fire_players.push(fire::PlayerPos {
                        dim: 0,
                        x:   floor(fp.x) as i32,
                        y:   floor(fp.y) as i32,
                        z:   floor(fp.z) as i32,
                    });
                }
            }
            g_ignited_tnt.clear();
            let frules = fire::FireRules {};
            for &ft in g_due_fire {
                let fres = fire::tick_fire_block(w, ft.dim, ft.x, ft.y, ft.z, g_fire_rng, frules, g_fire_players, g_ignited_tnt);
                if !fres.extinguished && fres.next_delay_ticks > 0 {
                    world::schedule_tick(w, ft.dim, ft.x, ft.y, ft.z, fres.next_delay_ticks, world::TICK_KIND_FIRE, world::TICK_PRIORITY_NORMAL);
                }
            }
        }
        if interact::dripleaf_active_count() > 0 {
            g_dripleaf_events.clear();
            let _ = interact::tick_big_dripleaf(w, g_dripleaf_events);
            for &ev in g_dripleaf_events {
                crossplay::broadcast_block_change(java_srv, rt.bedrock_srv, ev.x, ev.y, ev.z, ev.new_state);
                if ev.has_sound {
                    crossplay::broadcast_named_sound(java_srv, rt.bedrock_srv, ev.java_sound, ev.bedrock_sound, ev.x + 0.5, ev.y + 0.5, ev.z + 0.5, ev.volume, ev.pitch);
                }
            }
        }
        if w.relit_chunks.len > 0 {
            let _ = crossplay::sync_relit_chunks(java_srv, w);
        }

        if containers.furnaces.len > 0 {
            let _ = container::tick_furnaces(containers);
        }
        if rt.bench_profile {
            let now = clock_ns();
            rt.profile_ns[1] = now - phase_start;
            phase_start = now;
        }
        if has_online && w.random_tick_speed > 0 && w.chunks.len > 0 && (clock_ns() - tick_start_ns) < RANDOM_TICK_BUDGET_NS {
            g_rt_drops.clear();
            g_rt_centers.clear();
            for &p in players.players {
                if p.online {
                    let pcx = world::floor_div16(p.x as i32);
                    let pcz = world::floor_div16(p.z as i32);
                    var dup = false;
                    for &c in g_rt_centers {
                        if c.cx == pcx && c.cz == pcz {
                            dup = true;
                            break;
                        }
                    }
                    if !dup {
                        g_rt_centers.push(randomticks::PlayerChunk {
                            cx: pcx,
                            cz: pcz,
                        });
                    }
                }
            }
            if g_rt_centers.len > 0 {
                randomticks::tick_world_near_players_collect_drops(w, w.rng_state, w.random_tick_speed, g_rt_centers, randomticks::DEFAULT_SIM_DISTANCE, g_rt_drops);
            }
            for &rd in g_rt_drops {
                let _ = drops::spawn(drop_store, rd.x + 0.5, rd.y + 0.25, rd.z + 0.5, item::ItemStack { item_id: rd.item_id, count: rd.count });
            }
        }
        if rt.bench_profile {
            let now = clock_ns();
            rt.profile_ns[2] = now - phase_start;
            phase_start = now;
        }
        if w.block_changes.len > 0 {
            crossplay::broadcast_block_changes(java_srv, rt.bedrock_srv, w.block_changes);
            w.block_changes.clear();
        }

        // Spawn newly detached falling blocks at their exact block origin, step gravity once,
        // broadcast any landed solid blocks BEFORE RemoveActor/RemoveEntity (zero landing flicker),
        // and stream 20Hz Bedrock MoveActorDelta (ticks=1) updates.
        if falling::active_count(g_falling) > 0 {
            crossplay::sync_new_falling_blocks(java_srv, rt.bedrock_srv, g_falling);
            falling::tick_world(g_falling, w, drop_store);
            g_anvil_impacts.clear();
            falling::drain_anvil_impacts(g_falling, g_anvil_impacts);
            for &imp in g_anvil_impacts {
                if imp.damage <= 0.0 || imp.dim != 0 { continue; }
                for pi in players.players.len {
                    let p = players.players[pi];
                    if !p.online || !p.alive { continue; }
                    if p.x >= imp.x - 0.3 && p.x <= imp.x + 1.3 && p.z >= imp.z - 0.3 && p.z <= imp.z + 1.3 && p.y >= imp.y - 1.8 && p.y <= imp.y + 1.1 {
                        let died = player::apply_env_damage(players.players[pi], imp.damage as f32, "falling_anvil", false);
                        if players.players[pi].edition == version::Edition.Java {
                            if died {
                                java_proto::sync_player_env_fatal_damage(java_srv, players, pi, "falling_anvil");
                            } else {
                                java_proto::sync_player_contact_damage(java_srv, players, pi, "falling_anvil");
                            }
                        } else {
                            players.players[pi].pending_hurt = true;
                        }
                    }
                }
            }
            if w.block_changes.len > 0 {
                crossplay::broadcast_block_changes(java_srv, rt.bedrock_srv, w.block_changes);
                w.block_changes.clear();
            }
            crossplay::sync_falling_blocks(java_srv, rt.bedrock_srv, g_falling);
        }
        if g_cracks.entries.len > 0 {
            crack::tick(g_cracks);
        }
        if has_online {
            g_prev_hp.clear();
            g_prev_food.clear();
            for &p in players.players {
                g_prev_hp.push(p.health);
                g_prev_food.push(p.hunger_state.food);
            }
            player::tick_all_with_rules(players, w.difficulty, w.natural_health_regeneration);
            for pi in players.players.len {
                if !players.players[pi].online { continue; }
                if !players.players[pi].alive {
                    if players.players[pi].edition == version::Edition.Java && g_prev_hp[pi] > 0.0 {
                        let tick_cause: const u8[:] = if players.players[pi].hunger_state.food == 0 {
                            "starve"
                        } else {
                            "generic"
                        };
                        java_proto::sync_player_env_fatal_damage(java_srv, players, pi, tick_cause);
                        players.players[pi].pending_hurt = false;
                        continue;
                    }
                    if players.players[pi].death_ticks < 20 {
                        players.players[pi].death_ticks++;
                        if players.players[pi].death_ticks == 20 && players.players[pi].edition == version::Edition.Java {
                            java_proto::sync_player_death_poof(java_srv, players.players[pi].entity_id);
                            java_proto::remove_player_waypoints(java_srv, players, pi);
                        }
                    }
                    continue;
                }
                let was_on_fire = players.players[pi].on_fire;
                let prev_air = players.players[pi].air_supply;
                let prev_breathing = players.players[pi].breathing;
                let prev_swimming = players.players[pi].swimming;
                if java_proto::g_damage_trace_enabled {
                    java_proto::damage_trace_player(players.players[pi], "environment:before");
                }
                let env = player::tick_player_motion_and_environment(players.players[pi], w);
                if java_proto::g_damage_trace_enabled {
                    java_proto::damage_trace_player(players.players[pi], "environment:after");
                }
                let hp_changed = players.players[pi].health != g_prev_hp[pi];
                let food_changed = players.players[pi].hunger_state.food != g_prev_food[pi];
                let took_dmg = players.players[pi].health < g_prev_hp[pi] || env.damage > 0.0;
                let send_health = hp_changed || food_changed || env.damage > 0.0;
                // Java tracks every actual air transition, independently of the
                // throttled Bedrock metadata cadence. Preserve existing mixed/fatal feedback.
                let p .= players.players[pi];
                if p.edition == version::Edition.Java && env.fire_extinguished {
                    java_proto::sync_player_fire_extinguished(java_srv, players, pi);
                }
                let air_changed = p.air_supply != prev_air;
                let other_visible_change = p.on_fire != was_on_fire || p.swimming != prev_swimming;
                // Keep the existing cross-edition metadata signal, including
                // Bedrock observers of Java players. Only Java wire sync is replaced.
                if env.meta_changed { p.meta_dirty = true; }
                if p.edition == version::Edition.Java && env.died {
                    if env.damage_cause == "drown" {
                        java_proto::sync_player_drowning(java_srv, players, pi);
                    } else if env.damage_cause == "cactus" || env.damage_cause == "hotFloor" || env.damage_cause == "lava"
                        || env.damage_cause == "in_fire" || env.damage_cause == "on_fire" {
                        crossplay::sync_player_contact_damage(java_srv, rt.bedrock_srv, players, pi, w.age as! u64, env.damage_cause);
                    } else {
                        let fatal_cause: const u8[:] = if env.damage_cause.len > 0 {
                            env.damage_cause
                        } else if p.y < player::VOID_DAMAGE_Y {
                            "void"
                        } else {
                            "generic"
                        };
                        java_proto::sync_player_env_fatal_damage(java_srv, players, pi, fatal_cause);
                    }
                    p.pending_hurt = false;
                    continue;
                }
                let drowning_feedback = p.edition == version::Edition.Java && env.drowning_only && !env.died && env.damage > 0.0;
                if p.edition == version::Edition.Java && air_changed && !env.died {
                    java_proto::queue_player_air_metadata(java_srv, p, drowning_feedback);
                }
                if drowning_feedback {
                    java_proto::sync_player_drowning(java_srv, players, pi);
                    if other_visible_change {
                        java_proto::sync_player_vitals(java_srv, p, true, false, false);
                    }
                    continue;
                }
                if p.edition == version::Edition.Bedrock && env.drowning_only && !env.died && env.damage > 0.0 {
                    p.pending_hurt = true;
                    p.pending_hurt_yaw = 0.0;
                }
                let air_only = p.edition == version::Edition.Java && !other_visible_change && !env.died
                    && !send_health && (air_changed || p.breathing != prev_breathing);
                if air_only { continue; }
                let contact_feedback = (env.damage_cause == "cactus" || env.damage_cause == "hotFloor" || env.damage_cause == "lava"
                    || env.damage_cause == "in_fire" || env.damage_cause == "on_fire") && !env.died;
                if contact_feedback {
                    if p.edition == version::Edition.Java && env.damage > 0.0 {
                        java_proto::queue_player_motion(java_srv, p.entity_id, p.motion_x, p.motion_y, p.motion_z, true);
                    }
                    crossplay::sync_player_contact_damage(java_srv, rt.bedrock_srv, players, pi, w.age as! u64, env.damage_cause);
                }
                if env.meta_changed || (send_health && !contact_feedback) {
                    match players.players[pi].edition {
                        Bedrock => {
                            bedrock_proto::sync_player_vitals(rt.bedrock_srv, players.players[pi], w.age as! u64, env.meta_changed, send_health && !contact_feedback);
                        },
                        Java => {
                            let fire_only = env.meta_changed && p.on_fire != was_on_fire
                                && p.air_supply == prev_air && p.breathing == prev_breathing
                                && p.swimming == prev_swimming && !env.died;
                            if fire_only {
                                java_proto::queue_player_fire_flags(java_srv, p);
                            }
                            java_proto::sync_player_vitals(java_srv, p, env.meta_changed && !fire_only, send_health && !contact_feedback, took_dmg && !contact_feedback);
                        },
                    }
                }
            }
            crossplay::sync_player_effects(java_srv, rt.bedrock_srv, players, w.age as! u64);
            if online_cnt >= 2 {
                crossplay::tick_player_push(java_srv, rt.bedrock_srv, players, w.age as! u64);
            }
        }
        if rt.bench_profile {
            let now = clock_ns();
            rt.profile_ns[3] = now - phase_start;
            phase_start = now;
        }
        if mobs.mobs.len > 0 {
            mob::tick_all(mobs, w, players, w.rng_state);
            if mobs.pending_sounds.len > 0 {
                let _ = crossplay::publish_mob_sounds(java_srv, rt.bedrock_srv, mobs);
            }
            if mobs.pending_projectiles.len > 0 {
                let _ = combat_sim::drain_mob_projectiles(mobs, g_projectiles);
            }
        }
        if g_projectiles.items.len > 0 {
            let _ = combat_sim::tick_projectiles_full(g_projectiles, w, players, mobs);
        }
        if mobs.mobs.len > 0 && mobs.pending_explosions.len > 0 {
            g_detonated.clear();
            let _ = combat_sim::process_mob_explosions_collect(mobs, w, players, true, g_detonated);
            for &q in g_detonated {
                crossplay::broadcast_explosion(java_srv, rt.bedrock_srv, q.x, q.y, q.z, q.power);
            }
        }
        if combat_sim::g_primed_tnt.items.len > 0 {
            crossplay::sync_new_primed_tnt(java_srv, rt.bedrock_srv, combat_sim::g_primed_tnt);
            g_tnt_expls.clear();
            let _ = combat_sim::tick_primed_tnt(combat_sim::g_primed_tnt, w, players, mobs, g_tnt_expls);
            for &ex in g_tnt_expls {
                crossplay::broadcast_tnt_explosion(java_srv, rt.bedrock_srv, ex.x, ex.y, ex.z, ex.power);
            }
            crossplay::sync_primed_tnt(java_srv, rt.bedrock_srv, combat_sim::g_primed_tnt, w.age as! u64);
            combat_sim::compact_primed_tnt(combat_sim::g_primed_tnt);
        }
        if minecart::g_minecarts.items.len > 0 {
            crossplay::sync_new_minecarts(java_srv, rt.bedrock_srv, minecart::g_minecarts);
            minecart::tick_all(minecart::g_minecarts, w, players);
            crossplay::sync_minecarts(java_srv, rt.bedrock_srv, minecart::g_minecarts);
        }
        if w.block_changes.len > 0 {
            crossplay::broadcast_block_changes(java_srv, rt.bedrock_srv, w.block_changes);
            w.block_changes.clear();
        }
        if has_online {
            crossplay::sync_player_combat(java_srv, rt.bedrock_srv, players, w.age as! u64);
            for &p in players.players {
                if p.pending_death_msg.len > 0 {
                    crossplay::broadcast_system_message(java_srv, rt.bedrock_srv, p.pending_death_msg);
                    p.pending_death_msg.clear();
                }
            }
        }

        // Stagger mob spawning (phase 1 mod 5) and gate behind 25ms tick budget
        if has_online && rt.cfg.world.spawn_mobs && (rt.ticks_executed % 5) == 1 && (clock_ns() - tick_start_ns) < MAINTENANCE_BUDGET_NS {
            let bedrock_spawn = config::eq_ignore_case(rt.cfg.world.spawn_mode, "bedrock");
            let _ = mobspawn::spawn_tick(w, players, mobs, w.rng_state, bedrock_spawn);
        }
        // Spawn newly created drops at their exact break origin BEFORE stepping tick 1 so Bedrock
        // immediately receives AddItemActor + MoveActorDelta(ticks=1) with zero spawn stall.
        if drop_store.items.len > 0 || drop_store.orbs.len > 0 {
            if has_online {
                crossplay::sync_new_drops(java_srv, rt.bedrock_srv, drop_store);
            }
            drops::tick_world(drop_store, w);
        }
    }
    if rt.bench_profile {
        let now = clock_ns();
        rt.profile_ns[4] = now - phase_start;
        phase_start = now;
    }
    if w.weather_changed {
        crossplay::broadcast_weather(java_srv, rt.bedrock_srv, w.weather_state);
        w.weather_changed = false;
        w.weather_state.rain_level_changed = false;
        w.weather_state.thunder_level_changed = false;
    } else if w.weather_state.rain_level_changed || w.weather_state.thunder_level_changed {
        crossplay::broadcast_weather_levels(java_srv, w.weather_state);
        w.weather_state.rain_level_changed = false;
        w.weather_state.thunder_level_changed = false;
    }
    rt.ticks_executed++;

    if has_online {
        crossplay::sync_player_positions(java_srv, rt.bedrock_srv, players, w.age as! u64);
        crossplay::flush_advancement_notifications(java_srv, rt.bedrock_srv, players);
    }
    if has_online && (drop_store.items.len > 0 || drop_store.orbs.len > 0) {
        crossplay::sync_drops(java_srv, rt.bedrock_srv, drop_store, players);
    }
    if has_online && mobs.mobs.len > 0 && (rt.ticks_executed % 2) == 0 {
        crossplay::sync_mobs(java_srv, rt.bedrock_srv, mobs);
    }
    // Stagger furnace sync (phase 3 mod 5) away from mob spawn (phase 1) and 20-tick sync (phase 0/10)
    if containers.furnaces.len > 0 && (rt.ticks_executed % 5) == 3 {
        let _ = crossplay::sync_furnace_block_states(containers, w, java_srv, rt.bedrock_srv);
        if has_online {
            if java_srv.conns.len > 0 {
                java_proto::sync_open_furnaces(java_srv, containers);
            }
            if rt.bedrock_srv.peers.len > 0 {
                bedrock_proto::sync_open_furnaces(rt.bedrock_srv, containers);
            }
        }
    }
    if has_online {
        anticheat::decay_all(anticheat::g_engine);
    }
    if has_online && (rt.ticks_executed % 20) == 0 {
        crossplay::broadcast_time(java_srv, rt.bedrock_srv, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
        if rt.cfg.world.locator_bar && players.players.len >= 2 && java_srv.conns.len > 0 {
            let _ = crossplay::sync_locator_bar(java_srv, players, true);
        }
    }
    // Stagger idle worldgen release (phase 10 mod 20) away from time/locator broadcast (phase 0)
    if (rt.ticks_executed % 20) == 10 {
        terrain::release_steel_if_idle(3000000000);
    }

    // Drain & execute queued plugin HostActions (Broadcast, Kick, SetBlock, RunCommand)
    if plugin::g_bus.host_actions.len > 0 {
        g_host_acts.clear();
        plugin::drain_host_actions(plugin::g_bus, g_host_acts);
        for &a in g_host_acts {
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

    // Stagger chunk eviction (phase 107 mod 200) and defer when tick work already exceeds 25ms
    if (rt.ticks_executed % 200) == 107 {
        rt.evict_pending = true;
    }
    var did_evict = false;
    if rt.evict_pending {
        if w.chunks.len == 0 {
            rt.evict_pending = false;
        } else if (clock_ns() - tick_start_ns) < MAINTENANCE_BUDGET_NS {
            // Evict chunks far from the active player (or all non-spawn chunks when empty)
            var found_p = false;
            var pcx:        i32 = 0;
            var pcz:        i32 = 0;
            var online_cnt: i32 = 0;
            for &p in players.players {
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
            rt.evict_pending = false;
            did_evict = true;
        }
    }

    // Poll interactive console stdin commands when running in plain (non-TUI) mode
    if !logging::tui_active {
        g_cmd_line.clear();
        if net::stdin_readline(g_cmd_line) {
            let res = command::dispatch("console", true, g_cmd_line, w, players, perms);
            if res.output.len > 0 {
                logging::info("console", res.output);
            }
            apply_console_command_result(res, rt, w, players, mobs, perms, java_srv);
        }
    }

    // Defer autosave if chunk eviction already ran this tick or tick work exceeds 25ms
    let autosave_ticks = (rt.cfg.world.autosave_seconds as i64) * 20;
    if rt.cfg.world.persistence && autosave_ticks > 0 {
        if (rt.ticks_executed % autosave_ticks) == 0 {
            rt.autosave_pending = true;
        }
        if rt.autosave_pending && !did_evict && (clock_ns() - tick_start_ns) < MAINTENANCE_BUDGET_NS {
            let saved = world::save_dirty_chunks(w);
            if has_online {
                save_all_players(rt, players);
            }
            if containers.dirty {
                g_save_dir.clear();
                format(g_save_dir, rt.cfg.world.directory, "/dimensions");
                let _ = container::save_file(g_save_dir, containers);
            }
            if saved > 0 {
                g_save_msg.clear();
                format(g_save_msg, "Autosaved ", saved, " dirty chunks");
                logging::info("Server", g_save_msg);
            }
            rt.autosave_pending = false;
        }
    }

    // Flush any remaining Java TX buffers immediately after tick broadcasts before sleeping.
    if java_srv.conns.len > 0 {
        java_proto::flush_all_tx(java_srv);
    }

    let tick_end_ns = clock_ns();
    if rt.bench_profile { rt.profile_ns[5] = tick_end_ns - phase_start; }
    record_tick_work(rt, tick_end_ns - tick_start_ns);
}
