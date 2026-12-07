// Player command-effect, vitals/environment, and post-tick sync/maintenance phases.
namespace server;

import std;
import math;
import core.version;
import core.logging;
import core.net;
import gameplay.blocks;
import gameplay.permission;
import gameplay.container;
import command.command;
import world.world;
import world.persistence;
import world.weather;
import world.terrain;
import entity.falling;
import entity.player;
import entity.mob;
import entity.boss;
import protocol.java;
import protocol.bedrock;
import protocol.crossplay;
import plugin.plugin;
import server.tick_state;
import server.tick_boss_raid;
import server.extension_host;

const EVICT_MAX_SCAN_PER_TICK: i64 = 128;
const SVTP_COORD_LIMIT:        f64 = 1000000000.0;
const SVTP_VIEW_DIST_MAX:      i32 = 1000000;
const SVTP_AUTOSAVE_SEC_MAX:   i64 = 9223372036854775807 / TICKS_PER_SECOND;

fn svtp_floor_i32(v: f64) -> i32 {
    if !is_finite(v) { return 0; }
    if v > SVTP_COORD_LIMIT { return 1000000000; }
    if v < -SVTP_COORD_LIMIT { return -1000000000; }
    return floor(v) as i32;
}

fn svtp_abs_diff_i32(a: i32, b: i32) -> i64 {
    let d = (a as i64) - b;
    return if d < 0 { -d } else { d };
}

fn svtp_ends_with(s: const u8[:], suffix: const u8[:]) -> bool {
    if suffix.len == 0 || s.len < suffix.len { return false; }
    let off = s.len - suffix.len;
    for i in suffix.len {
        if s[off + i] != suffix[i] { return false; }
    }
    return true;
}

fn svtp_tick_death_cause(p: player::Player&) -> const u8[:] {
    if svtp_ends_with(p.pending_death_msg, " withered away") {
        return "wither";
    }
    if svtp_ends_with(p.pending_death_msg, " starved to death") {
        return "starve";
    }
    if p.hunger_state.food == 0 {
        return "starve";
    }
    return "generic";
}

var g_pending_be_cmd_hp_eids:  i32[>..]                                 = [];
var g_pending_java_falling:    java_proto::PendingFallingSummon[>..]    = [];
var g_pending_bedrock_falling: bedrock_proto::PendingFallingSummon[>..] = [];
var g_pending_boss_summons:    boss::PendingBossSummon[>..]             = [];
var g_evict_pdim:              i32[>..]                                 = [];
var g_evict_pcx:               i32[>..]                                 = [];
var g_evict_pcz:               i32[>..]                                 = [];

fn queue_pending_be_cmd_hp(eid: i32) {
    for cur in g_pending_be_cmd_hp_eids {
        if cur == eid { return; }
    }
    g_pending_be_cmd_hp_eids.push(eid);
}

fn has_pending_be_cmd_hp(eid: i32) -> bool {
    for cur in g_pending_be_cmd_hp_eids {
        if cur == eid { return true; }
    }
    return false;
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
            BanPlayer => {
                let _ = java_proto::kick_banned_players(java_srv, players, res.target_name, res.extra_text, res.arg_i32);
                let _ = bedrock_proto::kick_banned_players(rt.bedrock_srv, players, res.target_name, res.extra_text, res.arg_i32);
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
                crossplay::sync_player_xp_crossplay(java_srv, rt.bedrock_srv, players, res.target_name, w.age as! u64);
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
                crossplay::broadcast_weather_dim(java_srv, rt.bedrock_srv, players, world::DIM_OVERWORLD, w.weather_state);
            },
            SetBlock => {
                if w.block_changes.len > 0 {
                    crossplay::broadcast_block_changes_dim(java_srv, rt.bedrock_srv, players, w.block_changes);
                    w.block_changes.clear();
                } else {
                    crossplay::broadcast_block_change_dim(java_srv, rt.bedrock_srv, players, res.dim, res.x1, res.y1, res.z1, res.block_id);
                }
            },
            FillRegion => {
                crossplay::broadcast_block_changes_dim(java_srv, rt.bedrock_srv, players, w.block_changes);
                w.block_changes.clear();
            },
            SummonMob => {
                if res.target_name == "falling_block" || res.target_name == "minecraft:falling_block" {
                    if is_finite(res.fx) && is_finite(res.fy) && is_finite(res.fz) {
                        let bstate = if res.block_id != blocks::AIR { res.block_id } else { blocks::SAND };
                        let _ = falling::spawn_dim(
                            g_falling,
                            res.dim,
                            svtp_floor_i32(res.fx),
                            svtp_floor_i32(res.fy),
                            svtp_floor_i32(res.fz),
                            bstate,
                        );
                        crossplay::sync_new_falling_blocks_dim(java_srv, rt.bedrock_srv, players, g_falling);
                    }
                } else if res.target_name == "wither" || res.target_name == "minecraft:wither" {
                    if is_finite(res.fx) && is_finite(res.fy) && is_finite(res.fz) {
                        start_wither_summoned_dim(g_boss_raid, res.fx, res.fy, res.fz, res.dim);
                    }
                } else if res.target_name == "ender_dragon" || res.target_name == "minecraft:ender_dragon" {
                    start_ender_dragon_dim(g_boss_raid, false, res.dim);
                } else {
                    if is_finite(res.fx) && is_finite(res.fy) && is_finite(res.fz) {
                        let _ = mob::spawn_by_name_dim(mobs, res.target_name, res.fx, res.fy, res.fz, res.dim);
                    }
                }
            },
            OpChange => {
                let op_lvl: u8 = if res.arg_i32 <= 0 {
                    0
                } else if res.arg_i32 >= 4 {
                    4
                } else {
                    res.arg_i32 as u8
                };
                crossplay::sync_player_op_change(java_srv, rt.bedrock_srv, players, res.target_name, op_lvl, res.extra_text);
            },
            EffectChange => {
                let eid = res.arg_i32;
                let affects_hp = eid == player::EFFECT_INSTANT_HEALTH
                    || eid == player::EFFECT_INSTANT_DAMAGE
                    || eid == player::EFFECT_HEALTH_BOOST
                    || eid == 0;
                if affects_hp && res.target_name.len > 0 {
                    let tidx = player::find_by_name(players, res.target_name);
                    if tidx >= 0 && tidx < players.players.len && players.players[tidx].online {
                        match players.players[tidx].edition {
                            Java => {
                                if eid != 0 || players.players[tidx].absorption == players.players[tidx].synced_absorption {
                                    java_proto::sync_player_health_by_idx_dim(java_srv, players, tidx);
                                }
                            },
                            Bedrock => {
                                bedrock_proto::sync_player_vitals(rt.bedrock_srv, players.players[tidx], w.age as! u64, false, true);
                            },
                        }
                    }
                }
            },
            _ => {},
        }
    }
    if res.request_stop {
        net::request_stop();
    }
}

// Authoritative command-effect phase after polling and before ordinary vitals
// snapshots. The Java adapter only publishes the accepted domain transitions.
fn tick_command_instant_health(java_srv: java_proto::Server&, players: player::Manager&, simulate: bool) {
    if java_proto::has_pending_falling_summons() {
        g_pending_java_falling.clear();
        java_proto::drain_pending_falling_summons(g_pending_java_falling);
        for pf in g_pending_java_falling {
            let _ = falling::spawn_dim(g_falling, pf.dim, pf.x, pf.y, pf.z, pf.block_state);
        }
    }
    if bedrock_proto::has_pending_falling_summons() {
        g_pending_bedrock_falling.clear();
        bedrock_proto::drain_pending_falling_summons(g_pending_bedrock_falling);
        for pf in g_pending_bedrock_falling {
            let _ = falling::spawn_dim(g_falling, pf.dim, pf.x, pf.y, pf.z, pf.block_state);
        }
    }
    if boss::has_pending_boss_summons() {
        g_pending_boss_summons.clear();
        boss::drain_pending_boss_summons(g_pending_boss_summons);
        for pb in g_pending_boss_summons {
            if pb.kind == boss::BOSS_SUMMON_WITHER {
                start_wither_summoned_dim(g_boss_raid, pb.x, pb.y, pb.z, pb.dim);
            } else if pb.kind == boss::BOSS_SUMMON_ENDER_DRAGON {
                start_ender_dragon_dim(g_boss_raid, false, pb.dim);
            }
        }
    }
    if players.players.len == 0 { return; }
    for pi in players.players.len {
        if !players.players[pi].command_instant_health.pending_add
            && !players.players[pi].command_instant_health.active
            && !players.players[pi].command_instant_health.pending_remove
            && !players.players[pi].command_instant_health.particles
            && !players.players[pi].command_instant_health.health_dirty { continue; }
        let phase = player::prepare_command_instant_health_tick(players.players[pi], simulate);
        if !players.players[pi].online { continue; }
        let is_java = players.players[pi].edition == version::Edition.Java;
        let is_bedrock = players.players[pi].edition == version::Edition.Bedrock;
        let peid = players.players[pi].entity_id;
        if is_java {
            if phase.publish_health || phase.clear_particles {
                java_proto::send_command_health_metadata_by_idx_dim(java_srv, players, pi, phase.publish_health, false, phase.clear_particles);
            }
            if phase.remove {
                java_proto::send_command_instant_health_effect(java_srv, peid, 0, 0, true);
            }
            if phase.add {
                java_proto::send_command_instant_health_effect(java_srv, peid, phase.amplifier, phase.duration_ticks, false);
            }
        } else if is_bedrock && phase.publish_health {
            queue_pending_be_cmd_hp(peid);
        }
        if !phase.apply { continue; }
        if is_java && phase.start_particles {
            java_proto::send_command_health_metadata_by_idx_dim(java_srv, players, pi, false, true, true);
        }
        if is_java && java_proto::g_damage_trace_enabled { java_proto::damage_trace_player(players.players[pi], "command_effect:before"); }
        let outcome = player::tick_command_instant_health(players.players[pi]);
        if is_java {
            if outcome.expired {
                java_proto::send_command_instant_health_effect(java_srv, peid, 0, 0, true);
            }
            if outcome.health_changed { java_proto::sync_player_health_by_idx_dim(java_srv, players, pi); }
            if java_proto::g_damage_trace_enabled { java_proto::damage_trace_player(players.players[pi], "command_effect:after"); }
        } else if is_bedrock && outcome.health_changed {
            queue_pending_be_cmd_hp(peid);
        }
    }
}

fn is_contact_damage_cause(cause: const u8[:]) -> bool {
    return cause == "cactus" || cause == "hotFloor" || cause == "lava" || cause == "in_fire" || cause == "on_fire" || cause == "fire";
}

fn tick_players_phase(
    rt:         Runtime&,
    w:          world::World&,
    players:    player::Manager&,
    java_srv:   java_proto::Server&,
    online_cnt: i32,
) {
    g_prev_hp.clear();
    g_prev_food.clear();
    for &p in players.players {
        g_prev_hp.push(p.health);
        g_prev_food.push(p.hunger_state.food);
    }
    player::tick_all_with_rules(players, w.difficulty, w.natural_health_regeneration);
    assert(g_prev_hp.len == players.players.len && g_prev_food.len == players.players.len);
    for pi in players.players.len {
        let p .= players.players[pi];
        if !p.online { continue; }
        if !p.alive {
            if java_proto::g_damage_trace_enabled {
                java_proto::damage_trace_player(p, "environment:before");
            }
            if g_prev_hp[pi] > 0.0 {
                let tick_cause = svtp_tick_death_cause(p);
                if p.edition == version::Edition.Java {
                    java_proto::sync_player_env_fatal_damage(java_srv, players, pi, tick_cause);
                    crossplay::broadcast_bedrock_player_hurt(rt.bedrock_srv, p, true, tick_cause);
                } else {
                    crossplay::sync_player_contact_damage(java_srv, rt.bedrock_srv, players, pi, w.age as! u64, tick_cause);
                }
                java_proto::apply_player_death_drops(p);
                p.pending_hurt = false;
            } else if p.death_ticks < DEATH_POOF_TICKS {
                if p.death_ticks == 0 {
                    java_proto::apply_player_death_drops(p);
                }
                p.death_ticks++;
                if p.death_ticks == DEATH_POOF_TICKS {
                    let pdim = p.dim;
                    let peid = p.entity_id;
                    java_proto::sync_player_death_poof_dim(java_srv, players, pdim, peid);
                    java_proto::remove_player_waypoints(java_srv, players, pi);
                }
            }
            if java_proto::g_damage_trace_enabled {
                java_proto::damage_trace_player(p, "environment:after");
            }
            continue;
        }
        let was_on_fire = p.on_fire;
        let prev_air = p.air_supply;
        let prev_breathing = p.breathing;
        let prev_swimming = p.swimming;
        if java_proto::g_damage_trace_enabled {
            java_proto::damage_trace_player(p, "environment:before");
        }
        let env = player::tick_player_motion_and_environment(p, w);
        if java_proto::g_damage_trace_enabled {
            java_proto::damage_trace_player(p, "environment:after");
        }
        let hp_changed = p.health != g_prev_hp[pi];
        let food_changed = p.hunger_state.food != g_prev_food[pi];
        let took_dmg = p.health < g_prev_hp[pi] || env.damage > 0.0;
        let be_cmd_hp = p.edition == version::Edition.Bedrock && has_pending_be_cmd_hp(p.entity_id);
        let send_health = hp_changed || food_changed || env.damage > 0.0 || be_cmd_hp;
        if p.edition == version::Edition.Java && env.fire_extinguished {
            java_proto::sync_player_fire_extinguished(java_srv, players, pi);
        }
        let air_changed = p.air_supply != prev_air;
        let other_visible_change = p.on_fire != was_on_fire || p.swimming != prev_swimming;
        if env.meta_changed { p.meta_dirty = true; }
        if env.died {
            let fatal_cause: const u8[:] = if env.damage_cause.len > 0 {
                env.damage_cause
            } else if p.y < player::void_damage_y_for_dim(p.dim) {
                "void"
            } else {
                "generic"
            };
            if p.edition == version::Edition.Java {
                if env.damage_cause == "drown" {
                    java_proto::sync_player_drowning(java_srv, players, pi);
                    crossplay::broadcast_bedrock_player_hurt(rt.bedrock_srv, p, true, "drown");
                } else if is_contact_damage_cause(env.damage_cause) {
                    crossplay::sync_player_contact_damage(java_srv, rt.bedrock_srv, players, pi, w.age as! u64, env.damage_cause);
                } else {
                    java_proto::sync_player_env_fatal_damage(java_srv, players, pi, fatal_cause);
                    crossplay::broadcast_bedrock_player_hurt(rt.bedrock_srv, p, true, fatal_cause);
                }
            } else {
                crossplay::sync_player_contact_damage(java_srv, rt.bedrock_srv, players, pi, w.age as! u64, fatal_cause);
                if env.meta_changed {
                    bedrock_proto::sync_player_vitals(rt.bedrock_srv, p, w.age as! u64, true, false);
                }
            }
            java_proto::apply_player_death_drops(p);
            p.pending_hurt = false;
            continue;
        }
        let drowning_feedback = p.edition == version::Edition.Java && env.drowning_only && !env.died && env.damage > 0.0;
        if p.edition == version::Edition.Java && air_changed && !env.died {
            java_proto::queue_player_air_metadata(java_srv, p, drowning_feedback);
        }
        if drowning_feedback {
            java_proto::sync_player_drowning(java_srv, players, pi);
            crossplay::broadcast_bedrock_player_hurt(rt.bedrock_srv, p, false, "drown");
            if other_visible_change {
                java_proto::sync_player_vitals_by_idx_dim(java_srv, players, pi, true, false, false);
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
        let contact_feedback = is_contact_damage_cause(env.damage_cause) && !env.died;
        if contact_feedback {
            if p.edition == version::Edition.Java && env.damage > 0.0 {
                java_proto::queue_player_motion(java_srv, p.entity_id, p.motion_x, p.motion_y, p.motion_z, true);
            }
            crossplay::sync_player_contact_damage(java_srv, rt.bedrock_srv, players, pi, w.age as! u64, env.damage_cause);
        }
        if env.meta_changed || (send_health && !contact_feedback) {
            match p.edition {
                Bedrock => {
                    bedrock_proto::sync_player_vitals(rt.bedrock_srv, p, w.age as! u64, env.meta_changed, send_health && !contact_feedback);
                    if took_dmg && !contact_feedback && !p.pending_hurt {
                        p.pending_hurt = true;
                        p.pending_hurt_yaw = 0.0;
                    }
                },
                Java => {
                    let fire_only = env.meta_changed && p.on_fire != was_on_fire
                        && p.air_supply == prev_air && p.breathing == prev_breathing
                        && p.swimming == prev_swimming && !env.died;
                    if fire_only {
                        java_proto::queue_player_fire_flags(java_srv, p);
                    }
                    java_proto::sync_player_vitals_by_idx_dim(java_srv, players, pi, env.meta_changed && !fire_only, send_health && !contact_feedback, took_dmg && !contact_feedback);
                    if took_dmg && !contact_feedback && !p.pending_hurt {
                        crossplay::broadcast_bedrock_player_hurt(rt.bedrock_srv, p, false, env.damage_cause);
                    }
                },
            }
        }
    }
    if g_pending_be_cmd_hp_eids.len > 0 { g_pending_be_cmd_hp_eids.clear(); }
    crossplay::sync_player_effects(java_srv, rt.bedrock_srv, players, w.age as! u64);
    if online_cnt >= 2 {
        crossplay::tick_player_push(java_srv, rt.bedrock_srv, players, w.age as! u64);
    }
}

fn chunk_near_any_online_player(players: player::Manager&, dim: i32, cx: i32, cz: i32, keep_r: i32) -> bool {
    let keep_r64 = keep_r as i64;
    for &p in players.players {
        if !p.online || p.dim != dim || !is_finite(p.x) || !is_finite(p.z) { continue; }
        let pcx = world::floor_div16(svtp_floor_i32(p.x));
        let pcz = world::floor_div16(svtp_floor_i32(p.z));
        if svtp_abs_diff_i32(cx, pcx) <= keep_r64 && svtp_abs_diff_i32(cz, pcz) <= keep_r64 {
            return true;
        }
    }
    return false;
}

fn evict_far_chunks_for_dim_budgeted(
    w:          world::World&,
    keep_dim:   i32,
    center_cx:  i32,
    center_cz:  i32,
    max_dist:   i32,
    max_chunks: i64,
    budget_ns:  i64,
) -> i64, bool {
    return world::evict_far_chunks_dim_budgeted(w, keep_dim, center_cx, center_cz, max_dist, max_chunks, budget_ns);
}

// Vanilla Java 26.3 SleepStatus / playersSleepingPercentage night-skip aggregation.
// Only online, alive players in world::DIM_OVERWORLD participate; players in Nether/End
// do not inflate active_players or block Overworld night-skip (spectators excluded).
fn tick_overworld_sleep_skip(
    rt:       Runtime&,
    w:        world::World&,
    players:  player::Manager&,
    java_srv: java_proto::Server&,
) -> bool {
    var any_sleeping = false;
    for &p in players.players {
        if p.online && p.alive && p.dim == world::DIM_OVERWORLD && p.sleeping {
            any_sleeping = true;
            break;
        }
    }
    if !any_sleeping {
        return false;
    }
    if !world::can_sleep(w) {
        for &p in players.players {
            if p.online && p.dim == world::DIM_OVERWORLD && p.sleeping {
                player::wake_up(p);
                crossplay::broadcast_wake_up_dim(java_srv, rt.bedrock_srv, players, world::DIM_OVERWORLD, p.entity_id);
            }
        }
        return false;
    }
    var ss = weather::SleepStatus {};
    for &p in players.players {
        if !p.online || !p.alive || p.dim != world::DIM_OVERWORLD {
            continue;
        }
        weather::sleep_status_add_player(ss, p.gamemode == 3, p.sleeping, p.sleep_ticks);
    }
    if !weather::should_skip_night(ss, command::g_gamerules.players_sleeping_percentage) {
        return false;
    }
    let do_daylight = w.day_night_cycle && !w.always_day;
    let next_time, weather_cleared, skipped = weather::perform_sleep_skip(
        w.daytime,
        do_daylight,
        w.weather_state,
        w.rng_state,
    );
    if !skipped {
        return false;
    }
    w.daytime = next_time;
    if weather_cleared {
        w.weather_changed = true;
    }
    for &p in players.players {
        if p.online && p.dim == world::DIM_OVERWORLD && p.sleeping {
            player::wake_up(p);
            crossplay::broadcast_wake_up_dim(java_srv, rt.bedrock_srv, players, world::DIM_OVERWORLD, p.entity_id);
        }
    }
    crossplay::broadcast_time(java_srv, rt.bedrock_srv, w.age, w.daytime, do_daylight && !w.tick_frozen);
    return true;
}

fn chunk_near_cached_players(dim: i32, cx: i32, cz: i32, keep_r: i32) -> bool {
    let keep_r64 = keep_r as i64;
    for i in g_evict_pdim.len {
        if g_evict_pdim[i] != dim { continue; }
        if svtp_abs_diff_i32(cx, g_evict_pcx[i]) <= keep_r64 && svtp_abs_diff_i32(cz, g_evict_pcz[i]) <= keep_r64 {
            return true;
        }
    }
    return false;
}

fn evict_far_chunks_multiplayer_budgeted(
    w:          world::World&,
    players:    player::Manager&,
    keep_r:     i32,
    max_chunks: i64,
    budget_ns:  i64,
) -> i64, bool {
    if max_chunks <= 0 { return 0, false; }
    if w.eviction_chunk_cursor < 0 {
        w.eviction_chunk_cursor = 0;
    }
    let start_ns = clock_ns();
    g_evict_pdim.clear();
    g_evict_pcx.clear();
    g_evict_pcz.clear();
    for &p in players.players {
        if !p.online || !is_finite(p.x) || !is_finite(p.z) { continue; }
        g_evict_pdim.push(p.dim);
        g_evict_pcx.push(world::floor_div16(svtp_floor_i32(p.x)));
        g_evict_pcz.push(world::floor_div16(svtp_floor_i32(p.z)));
    }
    var evicted:   i64 = 0;
    var attempted: i64 = 0;
    var scanned:   i64 = 0;
    while w.eviction_chunk_cursor < w.chunks.len {
        if scanned >= EVICT_MAX_SCAN_PER_TICK || (scanned > 0 && (scanned & 31) == 0 && (clock_ns() - start_ns) >= budget_ns) {
            return evicted, true;
        }
        scanned++;
        let i = w.eviction_chunk_cursor;
        let cdim = w.chunks[i].dim;
        let ccx = w.chunks[i].cx;
        let ccz = w.chunks[i].cz;
        if chunk_near_cached_players(cdim, ccx, ccz, keep_r) {
            w.eviction_chunk_cursor++;
            continue;
        }
        if attempted >= max_chunks || (attempted > 0 && (clock_ns() - start_ns) >= budget_ns) {
            return evicted, true;
        }
        attempted++;
        if world::unload_chunk_dim(w, cdim, ccx, ccz) {
            evicted++;
        } else {
            w.eviction_chunk_cursor++;
        }
    }
    w.eviction_chunk_cursor = 0;
    return evicted, false;
}

fn tick_maintenance_phase(
    rt:            Runtime&,
    w:             world::World&,
    players:       player::Manager&,
    mobs:          mob::Store&,
    containers:    container::Store&,
    perms:         permission::Engine&,
    java_srv:      java_proto::Server&,
    has_online:    bool,
    online_cnt:    i32,
    tick_start_ns: i64,
) {
    if !has_online && (rt.ticks_executed % TIME_SYNC_PERIOD_TICKS) == IDLE_WORLDGEN_PHASE {
        terrain::release_steel_if_idle(IDLE_WORLDGEN_RELEASE_NS);
    }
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
                    world::set_block_dim(w, a.dim, a.x, a.y, a.z, a.block_id);
                    if w.block_changes.len > 0 {
                        crossplay::broadcast_block_changes_dim(java_srv, rt.bedrock_srv, players, w.block_changes);
                        w.block_changes.clear();
                    }
                },
                RunCommand => {
                    let pres = command::dispatch("plugin", true, a.text, w, players, perms);
                    apply_console_command_result(pres, rt, w, players, mobs, perms, java_srv);
                },
            }
        }
    }
    if rt.cfg.extensions.enabled { let _ = tick_extensions_for_config(rt.cfg, rt.ticks_executed as! u64); }
    if (rt.ticks_executed % CHUNK_EVICT_PERIOD_TICKS) == CHUNK_EVICT_PHASE {
        rt.evict_pending = true;
    }
    var did_evict = false;
    if rt.evict_pending {
        if w.chunks.len == 0 {
            rt.evict_pending = false;
        } else if (clock_ns() - tick_start_ns) < MAINTENANCE_BUDGET_NS {
            var evict_more = false;
            if online_cnt == 0 {
                let _, more = evict_far_chunks_for_dim_budgeted(
                    w,
                    world::DIM_OVERWORLD,
                    world::floor_div16(w.spawn_x),
                    world::floor_div16(w.spawn_z),
                    1,
                    EVICT_MAX_CHUNKS_TICK,
                    EVICT_BUDGET_NS,
                );
                evict_more = more;
            } else {
                var base_vd = if rt.cfg.java.view_distance > rt.cfg.bedrock.view_distance {
                    rt.cfg.java.view_distance
                } else {
                    rt.cfg.bedrock.view_distance
                };
                if base_vd < 0 {
                    base_vd = 0;
                } else if base_vd > SVTP_VIEW_DIST_MAX {
                    base_vd = SVTP_VIEW_DIST_MAX;
                }
                let keep_r = base_vd + CHUNK_EVICT_KEEP_MARGIN;
                let _, more = evict_far_chunks_multiplayer_budgeted(w, players, keep_r, EVICT_MAX_CHUNKS_TICK, EVICT_BUDGET_NS);
                evict_more = more;
            }
            rt.evict_pending = evict_more;
            did_evict = true;
        }
    }
    // Poll headless console stdin at 5 Hz (every 4 ticks, draining up to 8 queued lines)
    // to cut idle non-blocking stdin syscalls 4x without delaying interactive commands (VP-PF02 PF-22).
    if !logging::tui_active && (rt.ticks_executed % 4) == 0 {
        for _ in 8 {
            g_cmd_line.clear();
            if !net::stdin_readline(g_cmd_line) { break; }
            let res = command::dispatch("console", true, g_cmd_line, w, players, perms);
            if res.output.len > 0 {
                logging::info("console", res.output);
            }
            apply_console_command_result(res, rt, w, players, mobs, perms, java_srv);
        }
    }
    let autosave_secs = if rt.cfg.world.autosave_seconds > SVTP_AUTOSAVE_SEC_MAX {
        SVTP_AUTOSAVE_SEC_MAX
    } else {
        rt.cfg.world.autosave_seconds
    };
    let autosave_ticks = if autosave_secs > 0 { autosave_secs * TICKS_PER_SECOND } else { 0 };
    if rt.cfg.world.persistence && command::g_autosave_enabled && autosave_ticks > 0 {
        if (rt.ticks_executed % autosave_ticks) == 0 {
            rt.autosave_pending = true;
        }
        if rt.autosave_pending && !did_evict && (clock_ns() - tick_start_ns) < MAINTENANCE_BUDGET_NS {
            let autosave_start_ns = clock_ns();
            var chunks_more = false;
            var chunks_saved: i64 = 0;
            if rt.autosave_player_cursor == 0 {
                let saved, more = world::save_dirty_chunks_budgeted(w, AUTOSAVE_MAX_CHUNKS_TICK, AUTOSAVE_BUDGET_NS);
                chunks_saved = saved;
                chunks_more = more;
                rt.autosave_saved_acc += saved;
            }
            if !chunks_more {
                var players_more = false;
                if has_online {
                    let elapsed_ns = clock_ns() - autosave_start_ns;
                    if chunks_saved > 0 && elapsed_ns >= AUTOSAVE_BUDGET_NS {
                        players_more = true;
                    } else {
                        let rem_budget = AUTOSAVE_BUDGET_NS - elapsed_ns;
                        let _, p_more = save_players_budgeted(rt, players, AUTOSAVE_MAX_PLAYERS_TICK, rem_budget);
                        players_more = p_more;
                    }
                } else {
                    rt.autosave_player_cursor = 0;
                }
                if !players_more {
                    if containers.dirty {
                        g_save_dir.clear();
                        format(g_save_dir, rt.cfg.world.directory, "/dimensions");
                        let _ = container::save_file(g_save_dir, containers);
                    }
                    var lvl_meta = persistence::LevelMeta {
                        seed:       w.seed,
                        daytime:    w.daytime,
                        raining:    w.weather_state.raining,
                        thundering: w.weather_state.thundering,
                    };
                    let _ = persistence::save_level_meta(rt.cfg.world.directory, lvl_meta);
                    if rt.autosave_saved_acc > 0 {
                        g_save_msg.clear();
                        format(g_save_msg, "Autosaved ", rt.autosave_saved_acc, " dirty chunks");
                        logging::info("Server", g_save_msg);
                        rt.autosave_saved_acc = 0;
                    }
                    rt.autosave_player_cursor = 0;
                    rt.autosave_pending = false;
                }
            }
        }
    }
}
