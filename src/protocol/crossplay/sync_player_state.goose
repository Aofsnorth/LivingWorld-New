// Cross-edition player push physics, status effect diff sync, locator bar waypoints,
// and advancement notifications (Java deltas, Bedrock toasts, XP rewards, chat announcements).
namespace crossplay;

import std;
import math;
import protocol.codec;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.common;
import protocol.crossplay.entities_effects;
import protocol.crossplay.sync_world;
import entity.player;
import entity.spatial_push;
import gameplay.experience;
import command.state.advancement;
import command.data.advancement_data;
import command.handlers.player_meta;
import command.state.gamerule;

const GAMEMODE_SPECTATOR:            u8  = 3;
const PLAYER_PUSH_RADIUS:            f64 = 0.6;
const PLAYER_PUSH_VERT_RANGE:        f64 = 1.8;
const PLAYER_PUSH_STRENGTH:          f64 = 0.14;
const PLAYER_PUSH_MIN_EPS:           f64 = 0.01;
const PLAYER_PUSH_MAX_SPEED:         f64 = 0.14;
const PLAYER_PUSH_TOTAL_MAX:         f64 = 0.45;
const PLAYER_PUSH_DIST_SQ_EPS:       f64 = 0.000001;
const PLAYER_PUSH_MOVE_STALE:        u64 = 2;
const PLAYER_PUSH_JUMP_VY_EPS:       f64 = 0.02;
const PLAYER_PUSH_SPATIAL_THRESHOLD: i64 = 8;
const NS_PER_MS:                     i64 = 1000000;
const BEDROCK_EFFECT_ACT_ADD:        u8  = 1;
const BEDROCK_EFFECT_ACT_MODIFY:     u8  = 2;
const BEDROCK_EFFECT_ACT_REMOVE:     u8  = 3;
const EFFECT_SYNC_SLOT_CAP:          i64 = 64;
const BEDROCK_ABSORPTION_DEF_MAX:    f32 = 16.0;

struct PlayerPushMotion {
    send: bool = false,
    vx:   f64  = 0.0,
    vz:   f64  = 0.0,
}

struct EffectSyncEntry {
    active:         bool = false,
    amplifier:      u8   = 0,
    duration_ticks: i32  = 0,
    show_particles: bool = false,
    infinite:       bool = false,
}

struct PlayerEffectSyncHeader {
    entity_id: i32  = 0,
    active:    bool = false,
}

var g_sync_recipe_advs:    command::RecipeAdvEvent[>..] = [];
var g_effect_sync_players: PlayerEffectSyncHeader[>..]  = [];
var g_effect_sync_entries: EffectSyncEntry[>..]         = [];
var g_sync_battr_body:     u8[>..]                      = [];
var g_player_push_scratch: spatial::PlayerPushScratch   = spatial::PlayerPushScratch {};
var g_player_push_out:     spatial::PlayerPush[>..<]    = [];

fn ensure_effect_sync_slot(pi: i64) {
    while g_effect_sync_players.len <= pi {
        g_effect_sync_players.push(PlayerEffectSyncHeader {});
    }
    let need = (pi + 1) * EFFECT_SYNC_SLOT_CAP;
    while g_effect_sync_entries.len < need {
        g_effect_sync_entries.push(EffectSyncEntry {});
    }
}

fn clear_effect_sync_slot(pi: i64) {
    if pi < 0 || pi >= g_effect_sync_players.len { return; }
    g_effect_sync_players[pi] = PlayerEffectSyncHeader {};
    let base = pi * EFFECT_SYNC_SLOT_CAP;
    if base + EFFECT_SYNC_SLOT_CAP <= g_effect_sync_entries.len {
        for k in EFFECT_SYNC_SLOT_CAP {
            g_effect_sync_entries[base + k] = EffectSyncEntry {};
        }
    }
}

fn reset_effect_sync_state() {
    g_effect_sync_players.clear();
    g_effect_sync_entries.clear();
}

fn xpsp_sanitize_nonneg_f32(v: f32) -> f32 {
    if !is_finite(v) || v < 0.0 { return 0.0; }
    return v;
}

fn xpsp_coords_finite(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

// Encode and send Bedrock UpdateAttributes (0x1D) with `minecraft:absorption` to the owning peer,
// updating `synced_absorption` and `synced_max_absorption` so mid-effect and clear deltas stay in sync.
fn send_bedrock_absorption_update(
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    pi:   i64,
    tick: u64,
) {
    if pi < 0 || pi >= pmgr.players.len { return; }
    let peid = pmgr.players[pi].entity_id;
    let cur_abs = xpsp_sanitize_nonneg_f32(pmgr.players[pi].absorption);
    let safe_max = xpsp_sanitize_nonneg_f32(pmgr.players[pi].max_absorption);
    pmgr.players[pi].absorption = cur_abs;
    pmgr.players[pi].max_absorption = safe_max;
    var attr_max: f32 = if safe_max > BEDROCK_ABSORPTION_DEF_MAX { safe_max } else { BEDROCK_ABSORPTION_DEF_MAX };
    if cur_abs > attr_max { attr_max = cur_abs; }
    let rid: i64 = peid;
    g_sync_battr_body.clear();
    codec::write_i64(g_sync_battr_body, rid);
    codec::write_u32(g_sync_battr_body, 1);
    bedrock_packets::write_attr_entry(
        g_sync_battr_body,
        0.0,
        attr_max,
        cur_abs,
        0.0,
        BEDROCK_ABSORPTION_DEF_MAX,
        0.0,
        "minecraft:absorption",
    );
    codec::write_i64(g_sync_battr_body, tick as! i64);
    g_sync_bpkt.clear();
    bedrock_packets::wrap_game_batch(g_sync_bpkt, bedrock_packets::PK_UPDATE_ATTRIBUTES, g_sync_battr_body);
    for bi in bsrv.peers.len {
        if bsrv.peers[bi].active && bsrv.peers[bi].spawned && bsrv.peers[bi].entity_id == peid {
            bedrock_proto::send_reliable(bsrv, bi, g_sync_bpkt);
            break;
        }
    }
    pmgr.players[pi].synced_absorption = cur_abs;
    pmgr.players[pi].synced_max_absorption = safe_max;
}

fn is_push_participant_at(pmgr: player::Manager&, i: i64) -> bool {
    let p .= pmgr.players[i];
    return p.online && p.alive && p.gamemode != GAMEMODE_SPECTATOR && !p.sleeping && p.riding_entity_id <= 0;
}

// Clamp and blend an accumulated horizontal push impulse with the player's recent movement velocity,
// preserving jump initiation and skipping overrides when the player is already separating faster.
fn finalize_player_push_motion(
    acc_x_in: f64,
    acc_z_in: f64,
    lm_tick:  u64,
    lm_vx:    f64,
    lm_vy:    f64,
    lm_vz:    f64,
    tick:     u64,
) -> PlayerPushMotion {
    if !is_finite(acc_x_in) || !is_finite(acc_z_in) { return PlayerPushMotion {}; }
    var acc_x = acc_x_in;
    var acc_z = acc_z_in;
    var push_mag = sqrt(acc_x * acc_x + acc_z * acc_z);
    if !is_finite(push_mag) || push_mag < PLAYER_PUSH_MIN_EPS { return PlayerPushMotion {}; }
    if push_mag > PLAYER_PUSH_MAX_SPEED {
        let scale = PLAYER_PUSH_MAX_SPEED / push_mag;
        acc_x *= scale;
        acc_z *= scale;
        push_mag = PLAYER_PUSH_MAX_SPEED;
    }

    var cur_vx: f64 = 0.0;
    var cur_vy: f64 = 0.0;
    var cur_vz: f64 = 0.0;
    if tick >= lm_tick && (tick - lm_tick) <= PLAYER_PUSH_MOVE_STALE {
        if !xpsp_coords_finite(lm_vx, lm_vy, lm_vz) { return PlayerPushMotion {}; }
        cur_vx = lm_vx;
        cur_vy = lm_vy;
        cur_vz = lm_vz;
    }
    // Never stomp upward jump velocity on jump initiation ticks.
    if cur_vy > PLAYER_PUSH_JUMP_VY_EPS { return PlayerPushMotion {}; }

    // Skip sending if the client is already separating faster than the push impulse.
    let away_speed = (cur_vx * acc_x + cur_vz * acc_z) / push_mag;
    if away_speed >= push_mag { return PlayerPushMotion {}; }

    var out_vx = cur_vx + acc_x;
    var out_vz = cur_vz + acc_z;
    let out_mag = sqrt(out_vx * out_vx + out_vz * out_vz);
    if !is_finite(out_mag) || !is_finite(out_vx) || !is_finite(out_vz) { return PlayerPushMotion {}; }
    if out_mag > PLAYER_PUSH_TOTAL_MAX {
        let clamp_s = PLAYER_PUSH_TOTAL_MAX / out_mag;
        out_vx *= clamp_s;
        out_vz *= clamp_s;
    }
    return PlayerPushMotion { send: true, vx: out_vx, vz: out_vz };
}

// Compute additive horizontal push velocity for `pmgr.players[idx]` against active same-dimension peers.
// Java 26.3 clients run vanilla additive LocalPlayer.pushEntities() (0.6x1.8) natively against all spawned
// players (Java and Bedrock) and must never receive SetEntityMotion push overrides (which cause velcro sticking
// and overwrite same-tick PvP knockback). Bedrock 1.26.66 lacks client-side player-player push (Geyser #3702),
// so the server synthesizes an additive horizontal separation velocity when grounded and outside KB/hurt grace.
fn compute_player_push_motion(pmgr: player::Manager&, idx: i64, tick: u64) -> PlayerPushMotion {
    let n = pmgr.players.len;
    if idx < 0 || idx >= n || n < 2 { return PlayerPushMotion {}; }
    if !is_push_participant_at(pmgr, idx) { return PlayerPushMotion {}; }
    let pi .= pmgr.players[idx];
    match pi.edition {
        Java => { return PlayerPushMotion {}; },
        Bedrock => {},
    }
    if !pi.on_ground || pi.pending_kb || pi.hurt_time > 0 || pi.kb_grace_ticks > 0 { return PlayerPushMotion {}; }

    let pi_x = pi.x;
    let pi_y = pi.y;
    let pi_z = pi.z;
    if !xpsp_coords_finite(pi_x, pi_y, pi_z) { return PlayerPushMotion {}; }
    let pi_dim = pi.dim;
    let pi_eid = pi.entity_id;
    let pi_lm_tick = pi.last_move_tick;
    let pi_lm_vx = pi.last_move_vx;
    let pi_lm_vy = pi.last_move_vy;
    let pi_lm_vz = pi.last_move_vz;

    let push_rad_sq: f64 = PLAYER_PUSH_RADIUS * PLAYER_PUSH_RADIUS;
    var acc_x: f64 = 0.0;
    var acc_z: f64 = 0.0;
    var touched = false;
    for j in n {
        if j == idx { continue; }
        let pj .= pmgr.players[j];
        if !pj.online || !pj.alive || pj.gamemode == GAMEMODE_SPECTATOR || pj.sleeping || pj.riding_entity_id > 0 { continue; }
        if pj.dim != pi_dim { continue; }
        if !xpsp_coords_finite(pj.x, pj.y, pj.z) { continue; }
        if abs(pj.y - pi_y) >= PLAYER_PUSH_VERT_RANGE { continue; }
        let dx = pi_x - pj.x;
        let dz = pi_z - pj.z;
        if abs(dx) >= PLAYER_PUSH_RADIUS || abs(dz) >= PLAYER_PUSH_RADIUS { continue; }
        let dsq = dx * dx + dz * dz;
        if dsq >= push_rad_sq { continue; }
        if dsq < PLAYER_PUSH_DIST_SQ_EPS {
            let dir = if pi_eid < pj.entity_id { -1.0 } else { 1.0 };
            acc_x += dir * PLAYER_PUSH_STRENGTH;
            touched = true;
        } else {
            let dist = sqrt(dsq);
            let f = PLAYER_PUSH_STRENGTH * (1.0 - dist / PLAYER_PUSH_RADIUS);
            if f >= PLAYER_PUSH_MIN_EPS {
                acc_x += (dx / dist) * f;
                acc_z += (dz / dist) * f;
                touched = true;
            }
        }
    }
    if !touched { return PlayerPushMotion {}; }
    return finalize_player_push_motion(acc_x, acc_z, pi_lm_tick, pi_lm_vx, pi_lm_vy, pi_lm_vz, tick);
}

// Server-authoritative cross-edition player-vs-player horizontal push (10Hz, vanilla width 0.6,
// additive Bedrock-only separation, never overwrites Java movement or PvP knockback).
// Uses the zero-allocation CSR spatial hash (`spatial::resolve_player_pushes_with_scratch`) when
// player count exceeds `PLAYER_PUSH_SPATIAL_THRESHOLD` to avoid O(B*N) scans on large servers.
fn tick_player_push(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    let _ = jsrv.conns.len;
    if (tick & 1) != 0 { return; }
    let n = pmgr.players.len;
    if n < 2 { return; }
    if n <= PLAYER_PUSH_SPATIAL_THRESHOLD {
        for i in n {
            let res = compute_player_push_motion(pmgr, i, tick);
            if res.send {
                bedrock_proto::send_player_motion(bsrv, pmgr.players[i].entity_id, res.vx as f32, 0.0, res.vz as f32, tick);
            }
        }
        return;
    }

    var has_bedrock = false;
    for i in n {
        if !is_push_participant_at(pmgr, i) { continue; }
        let p .= pmgr.players[i];
        if !p.on_ground || p.pending_kb || p.hurt_time > 0 || p.kb_grace_ticks > 0 { continue; }
        match p.edition {
            Bedrock => {
                has_bedrock = true;
                break;
            },
            Java => {},
        }
    }
    if !has_bedrock { return; }

    spatial::resolve_player_pushes_with_scratch(pmgr, g_player_push_scratch, g_player_push_out);
    let spatial_scale: f64 = PLAYER_PUSH_STRENGTH / spatial::PUSH_STRENGTH;
    for k in g_player_push_out.len {
        let push = g_player_push_out[k];
        let idx = push.player_idx;
        if idx < 0 || idx >= n { continue; }
        if !is_push_participant_at(pmgr, idx) { continue; }
        let p .= pmgr.players[idx];
        match p.edition {
            Java => { continue; },
            Bedrock => {},
        }
        if !p.on_ground || p.pending_kb || p.hurt_time > 0 || p.kb_grace_ticks > 0 { continue; }
        let res = finalize_player_push_motion(
            push.vx * spatial_scale,
            push.vz * spatial_scale,
            p.last_move_tick,
            p.last_move_vx,
            p.last_move_vy,
            p.last_move_vz,
            tick,
        );
        if res.send {
            bedrock_proto::send_player_motion(bsrv, p.entity_id, res.vx as f32, 0.0, res.vz as f32, tick);
        }
    }
}

// Diff active status effects per player and send UpdateMobEffect/RemoveMobEffect (Java)
// or MobEffect (Bedrock ADD=1 / MODIFY=2 / REMOVE=3) whenever effects are added, refreshed,
// upgraded, visibility-toggled, or expire, plus mid-effect Absorption attribute/metadata updates.
fn sync_player_effects(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    for pi in pmgr.players.len {
        if !pmgr.players[pi].online {
            if pi < g_effect_sync_players.len && g_effect_sync_players[pi].active {
                clear_effect_sync_slot(pi);
            }
            continue;
        }
        ensure_effect_sync_slot(pi);
        let peid = pmgr.players[pi].entity_id;
        if !g_effect_sync_players[pi].active || g_effect_sync_players[pi].entity_id != peid {
            clear_effect_sync_slot(pi);
            g_effect_sync_players[pi].entity_id = peid;
            g_effect_sync_players[pi].active = true;
        }
        pmgr.players[pi].absorption = xpsp_sanitize_nonneg_f32(pmgr.players[pi].absorption);
        pmgr.players[pi].max_absorption = xpsp_sanitize_nonneg_f32(pmgr.players[pi].max_absorption);
        if !is_finite(pmgr.players[pi].synced_absorption) { pmgr.players[pi].synced_absorption = 0.0; }
        if !is_finite(pmgr.players[pi].synced_max_absorption) { pmgr.players[pi].synced_max_absorption = 0.0; }
        if pmgr.players[pi].effects.len == 0 && pmgr.players[pi].synced_effect_mask == 0
            && pmgr.players[pi].absorption == pmgr.players[pi].synced_absorption && pmgr.players[pi].max_absorption == pmgr.players[pi].synced_max_absorption {
            continue;
        }
        let pedition = pmgr.players[pi].edition;
        let synced_mask = pmgr.players[pi].synced_effect_mask;
        let base = pi * EFFECT_SYNC_SLOT_CAP;
        var cur_mask: u64 = 0;
        for ei in pmgr.players[pi].effects.len {
            let eff_id = pmgr.players[pi].effects[ei].effect_id;
            let eff_inf = pmgr.players[pi].effects[ei].infinite;
            let eff_dur = pmgr.players[pi].effects[ei].duration_ticks;
            if eff_id >= 1 && eff_id <= player::EFFECT_MAX && eff_id < 64 && (eff_inf || eff_dur > 0) {
                let eff_amp = pmgr.players[pi].effects[ei].amplifier;
                let eff_particles = pmgr.players[pi].effects[ei].show_particles;
                let bit: u64 = (1 as u64) << eff_id;
                cur_mask = cur_mask | bit;
                let slot_idx = base + eff_id;
                if (synced_mask & bit) == 0 {
                    let wire_dur = if eff_inf { player::EFFECT_DURATION_INFINITE } else { eff_dur };
                    let java_flags: u8 = if eff_particles { 0x06 } else { 0x04 };
                    match pedition {
                        Java => {
                            if eff_id == player::EFFECT_ABSORPTION {
                                let abs_flags: u8 = if eff_particles { java_packets::COMMAND_EFFECT_FLAGS } else { java_packets::COMMAND_EFFECT_FLAGS & 0xFD };
                                java_proto::send_absorption_mob_effect_flags(jsrv, peid, eff_amp, wire_dur, false, abs_flags);
                                java_proto::send_absorption_grant_sync_by_idx_dim(jsrv, pmgr, pi);
                            } else {
                                let proto_id = player::effect_protocol_id(eff_id);
                                if proto_id >= 0 {
                                    java_proto::send_mob_effect_flags(jsrv, peid, proto_id, eff_amp, wire_dur, false, java_flags);
                                }
                            }
                        },
                        Bedrock => {
                            let proto_id = player::effect_protocol_id(eff_id);
                            let beff = java_effect_to_bedrock(proto_id);
                            if beff > 0 {
                                var b_dur = wire_dur;
                                if !eff_inf && b_dur < 1 { b_dur = 1; }
                                bedrock_proto::send_mob_effect_opts(bsrv, peid, BEDROCK_EFFECT_ACT_ADD, beff, eff_amp, eff_particles, b_dur, tick);
                            }
                        },
                    }
                } else {
                    let prev = g_effect_sync_entries[slot_idx];
                    let dur_extended = !eff_inf && !prev.infinite && eff_dur > prev.duration_ticks;
                    let needs_modify = prev.active
                        && (eff_amp != prev.amplifier
                            || eff_particles != prev.show_particles
                            || eff_inf != prev.infinite
                            || dur_extended);
                    if needs_modify {
                        let wire_dur = if eff_inf { player::EFFECT_DURATION_INFINITE } else { eff_dur };
                        let java_flags: u8 = if eff_particles { 0x06 } else { 0x04 };
                        match pedition {
                            Java => {
                                if eff_id == player::EFFECT_ABSORPTION {
                                    let abs_flags: u8 = if eff_particles { java_packets::COMMAND_EFFECT_FLAGS } else { java_packets::COMMAND_EFFECT_FLAGS & 0xFD };
                                    java_proto::send_absorption_mob_effect_flags(jsrv, peid, eff_amp, wire_dur, false, abs_flags);
                                    if pmgr.players[pi].absorption != pmgr.players[pi].synced_absorption {
                                        java_proto::send_absorption_metadata_by_idx_dim(jsrv, pmgr, pi);
                                    }
                                    if pmgr.players[pi].max_absorption != pmgr.players[pi].synced_max_absorption {
                                        java_proto::send_absorption_attribute_update_by_idx_dim(jsrv, pmgr, pi);
                                    }
                                } else {
                                    let proto_id = player::effect_protocol_id(eff_id);
                                    if proto_id >= 0 {
                                        java_proto::send_mob_effect_flags(jsrv, peid, proto_id, eff_amp, wire_dur, false, java_flags);
                                    }
                                }
                            },
                            Bedrock => {
                                let proto_id = player::effect_protocol_id(eff_id);
                                let beff = java_effect_to_bedrock(proto_id);
                                if beff > 0 {
                                    var b_dur = wire_dur;
                                    if !eff_inf && b_dur < 1 { b_dur = 1; }
                                    bedrock_proto::send_mob_effect_opts(bsrv, peid, BEDROCK_EFFECT_ACT_MODIFY, beff, eff_amp, eff_particles, b_dur, tick);
                                }
                                if eff_id == player::EFFECT_ABSORPTION {
                                    if pmgr.players[pi].absorption != pmgr.players[pi].synced_absorption
                                        || pmgr.players[pi].max_absorption != pmgr.players[pi].synced_max_absorption {
                                        send_bedrock_absorption_update(bsrv, pmgr, pi, tick);
                                    }
                                }
                            },
                        }
                    } else if eff_id == player::EFFECT_ABSORPTION {
                        match pedition {
                            Java => {
                                if pmgr.players[pi].absorption != pmgr.players[pi].synced_absorption {
                                    java_proto::send_absorption_metadata_by_idx_dim(jsrv, pmgr, pi);
                                }
                                if pmgr.players[pi].max_absorption != pmgr.players[pi].synced_max_absorption {
                                    java_proto::send_absorption_attribute_update_by_idx_dim(jsrv, pmgr, pi);
                                }
                            },
                            Bedrock => {
                                if pmgr.players[pi].absorption != pmgr.players[pi].synced_absorption
                                    || pmgr.players[pi].max_absorption != pmgr.players[pi].synced_max_absorption {
                                    send_bedrock_absorption_update(bsrv, pmgr, pi, tick);
                                }
                            },
                        }
                    }
                }
                g_effect_sync_entries[slot_idx] = EffectSyncEntry {
                    active:         true,
                    amplifier:      eff_amp,
                    duration_ticks: eff_dur,
                    show_particles: eff_particles,
                    infinite:       eff_inf,
                };
            }
        }
        let removed = synced_mask & (~cur_mask);
        if removed != 0 {
            var eid: u64 = 1;
            while eid <= player::EFFECT_MAX && eid < 64 {
                if (removed & ((1 as u64) << eid)) != 0 {
                    g_effect_sync_entries[base + (eid as! i64)] = EffectSyncEntry {};
                    match pedition {
                        Java => {
                            if (eid as u8) == player::EFFECT_ABSORPTION {
                                java_proto::send_absorption_mob_effect(jsrv, peid, 0, 0, true);
                                java_proto::send_absorption_clear_sync_by_idx_dim(jsrv, pmgr, pi);
                            } else {
                                let proto_id = player::effect_protocol_id(eid as u8);
                                if proto_id >= 0 {
                                    java_proto::send_mob_effect(jsrv, peid, proto_id, 0, 0, true);
                                }
                            }
                        },
                        Bedrock => {
                            let proto_id = player::effect_protocol_id(eid as u8);
                            let beff = java_effect_to_bedrock(proto_id);
                            if beff > 0 {
                                bedrock_proto::send_mob_effect(bsrv, peid, BEDROCK_EFFECT_ACT_REMOVE, beff, 0, 0, tick);
                            }
                        },
                    }
                }
                eid++;
            }
        }
        pmgr.players[pi].synced_effect_mask = cur_mask;
        match pedition {
            Java => {
                if pmgr.players[pi].absorption != pmgr.players[pi].synced_absorption {
                    java_proto::send_absorption_metadata_by_idx_dim(jsrv, pmgr, pi);
                }
                if pmgr.players[pi].max_absorption != pmgr.players[pi].synced_max_absorption {
                    java_proto::send_absorption_attribute_update_by_idx_dim(jsrv, pmgr, pi);
                }
            },
            Bedrock => {
                if pmgr.players[pi].absorption != pmgr.players[pi].synced_absorption
                    || pmgr.players[pi].max_absorption != pmgr.players[pi].synced_max_absorption {
                    send_bedrock_absorption_update(bsrv, pmgr, pi, tick);
                }
            },
        }
    }
}

// Include both editions as targets for Java locator bar receivers.
fn sync_locator_bar(jsrv: java_proto::Server&, pmgr: player::Manager&, enabled: bool) -> i32 {
    if !enabled || !has_active_java(jsrv) { return 0; }
    return java_proto::sync_player_waypoints(jsrv, pmgr);
}

// Drain pending per-player advancements, update persisted Player bitmasks, send Java delta
// packets / Bedrock ToastRequest popups, award XP rewards, and broadcast colored chat announcements.
fn flush_advancement_notifications(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) {
    let has_std = command::has_pending_notifications(command::g_advancements);
    let has_rev = command::has_pending_revokes(command::g_advancements);
    let has_recipe = command::has_pending_recipe_advancements();
    if !has_std && !has_rev && !has_recipe { return; }
    let j_active = has_active_java(jsrv);
    let b_active = has_active_bedrock(bsrv);
    let now_ms = clock_ns() / NS_PER_MS;

    if has_recipe {
        for &p in pmgr.players {
            if !p.online || p.username.len == 0 { continue; }
            command::take_pending_recipe_advancements(p.username, g_sync_recipe_advs);
            if g_sync_recipe_advs.len == 0 { continue; }
            match p.edition {
                Java => {
                    for &c in jsrv.conns {
                        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                            g_sync_jpkt.clear();
                            for ev in g_sync_recipe_advs {
                                java_packets::encode_update_advancements_recipe(g_sync_jpkt, ev.adv_id, ev.granted, now_ms);
                            }
                            if g_sync_jpkt.len > 0 {
                                java_proto::send_conn(c, g_sync_jpkt);
                            }
                            break;
                        }
                    }
                },
                Bedrock => {},
            }
            g_sync_recipe_advs.clear();
        }
    }

    if has_rev {
        for &p in pmgr.players {
            if !p.online || p.username.len == 0 { continue; }
            let rev_lo, rev_hi = command::adv_take_pending_revokes(command::g_advancements, p.username);
            if rev_lo == 0 && rev_hi == 0 { continue; }
            let cur_lo, cur_hi = command::adv_get_masks(command::g_advancements, p.username);
            p.adv_mask_lo = cur_lo;
            p.adv_mask_hi = cur_hi;
            match p.edition {
                Java => {
                    g_sync_jpkt.clear();
                    java_packets::encode_update_advancements_revoke(g_sync_jpkt, rev_lo, rev_hi);
                    if g_sync_jpkt.len > 0 {
                        for &c in jsrv.conns {
                            if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                                java_proto::send_conn(c, g_sync_jpkt);
                                break;
                            }
                        }
                    }
                },
                Bedrock => {},
            }
        }
    }

    if !has_std { return; }

    for &p in pmgr.players {
        if !p.online || p.username.len == 0 { continue; }
        let pend_lo, pend_hi = command::adv_take_pending(command::g_advancements, p.username);
        if pend_lo == 0 && pend_hi == 0 { continue; }

        let cur_lo, cur_hi = command::adv_get_masks(command::g_advancements, p.username);
        p.adv_mask_lo = cur_lo;
        p.adv_mask_hi = cur_hi;

        var any_toast = false;
        var total_xp: i32 = 0;
        for ai in command::ADV_COUNT {
            if !command::adv_has_bit(pend_lo, pend_hi, ai) { continue; }
            let sp = command::advancement_spec_at(ai);
            if sp.show_toast { any_toast = true; }
            if sp.xp_reward > 0 { total_xp += sp.xp_reward; }
        }

        // Send incremental Java UpdateAdvancements delta to the unlocking Java player.
        match p.edition {
            Java => {
                g_sync_jpkt.clear();
                java_packets::encode_update_advancements_delta(g_sync_jpkt, pend_lo, pend_hi, now_ms, any_toast);
                for &c in jsrv.conns {
                    if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                        java_proto::send_conn(c, g_sync_jpkt);
                        break;
                    }
                }
            },
            Bedrock => {},
        }

        // Per-advancement Bedrock ToastRequest + cross-edition colored chat announcements.
        for ai in command::ADV_COUNT {
            if !command::adv_has_bit(pend_lo, pend_hi, ai) { continue; }
            let sp = command::advancement_spec_at(ai);

            if sp.show_toast {
                match p.edition {
                    Bedrock => {
                        let toast_hdr: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                            "Challenge Complete!"
                        } else if sp.frame_type == command::ADV_FRAME_GOAL {
                            "Goal Reached!"
                        } else {
                            "Advancement Made!"
                        };
                        g_sync_bpkt.clear();
                        bedrock_packets::encode_toast_request(g_sync_bpkt, toast_hdr, sp.title);
                        for bi in bsrv.peers.len {
                            if bsrv.peers[bi].active && bsrv.peers[bi].spawned && bsrv.peers[bi].entity_id == p.entity_id {
                                bedrock_proto::send_reliable(bsrv, bi, g_sync_bpkt);
                                break;
                            }
                        }
                    },
                    Java => {},
                }
            }

            if command::g_gamerules.announce_advancements && sp.announce_to_chat {
                let verb: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                    " has completed the challenge "
                } else if sp.frame_type == command::ADV_FRAME_GOAL {
                    " has reached the goal "
                } else {
                    " has made the advancement "
                };
                if j_active {
                    let jcolor: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                        "dark_purple"
                    } else {
                        "green"
                    };
                    var jmsg: u8[>..] = [];
                    format(jmsg, p.username, verb, "[", sp.title, "]");
                    g_sync_jpkt.clear();
                    java_packets::encode_system_chat_colored(g_sync_jpkt, jmsg, jcolor, false);
                    java_proto::broadcast_play(jsrv, g_sync_jpkt);
                }
                if b_active {
                    let bcolor: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                        "§5"
                    } else {
                        "§a"
                    };
                    var bmsg: u8[>..] = [];
                    format(bmsg, p.username, verb, bcolor, "[", sp.title, "]§r");
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_text(g_sync_bpkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", bmsg);
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                }
            }
        }

        // Award challenge XP rewards and sync updated experience bar.
        if total_xp > 0 {
            p.xp_state = experience::add_points(p.xp_state, total_xp);
            match p.edition {
                Java => {
                    g_sync_jpkt.clear();
                    java_packets::encode_set_experience(g_sync_jpkt, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
                    for &c in jsrv.conns {
                        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                            java_proto::send_conn(c, g_sync_jpkt);
                            break;
                        }
                    }
                },
                Bedrock => {
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_update_xp_attributes(g_sync_bpkt, p.entity_id as! u64, p.xp_state.level, p.xp_state.progress, 0);
                    for bi in bsrv.peers.len {
                        if bsrv.peers[bi].active && bsrv.peers[bi].spawned && bsrv.peers[bi].entity_id == p.entity_id {
                            bedrock_proto::send_reliable(bsrv, bi, g_sync_bpkt);
                            break;
                        }
                    }
                },
            }
        }
    }
}
