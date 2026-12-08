// Java Edition world broadcasts, player inventory/vitals/absorption/effect sync, and kick.
namespace java_proto;

import std;
import core.config;
import gameplay.blocks;
import world.world;
import world.redstone;
import entity.player;
import entity.combat_sim;
import protocol.java_packets;
import protocol.java_packets.damage_feedback;
import protocol.java.types;
import protocol.java.transport_io;

const MAX_PENDING_RELAYS:        i64 = 32;
const BELL_RING_ACTION:          u8  = 1;
const BELL_RING_DIRECTION_NORTH: u8  = 2;
const SOUND_SOURCE_BLOCKS:       i32 = 4;
const EFFECT_RELAY_BELL_RING:    u8  = 4;
const DEFAULT_MOB_EFFECT_FLAGS:  u8  = 0x06;

var g_rs_changed: redstone::ChangedBlock[>..] = [];
var g_rs_tnt:     redstone::ChangedBlock[>..] = [];

fn jvtv_finite_f32(v: f32) -> f32 {
    return if v == v && (v - v) == 0.0 { v } else { 0.0 };
}

fn jvtv_finite_f64(v: f64) -> f64 {
    return if v == v && (v - v) == 0.0 { v } else { 0.0 };
}

// Legacy non-_dim wrapper (no pmgr; JavaConn lacks cached dim) — prefer broadcast_weather_dim.
fn broadcast_weather(s: Server&, raining: bool, rain_level: f32, thunder_level: f32) {
    if s.conns.len == 0 { return; }
    g_transport_pkt.clear();
    java_packets::encode_weather(g_transport_pkt, raining, jvtv_finite_f32(rain_level), jvtv_finite_f32(thunder_level));
    broadcast_play(s, g_transport_pkt);
}

// Dimension-scoped weather broadcast (Vanilla rain/thunder applies only in Overworld).
fn broadcast_weather_dim(s: Server&, pmgr: player::Manager&, dim: i32, raining: bool, rain_level: f32, thunder_level: f32) {
    if dim != world::DIM_OVERWORLD || s.conns.len == 0 { return; }
    g_transport_pkt.clear();
    java_packets::encode_weather(g_transport_pkt, raining, jvtv_finite_f32(rain_level), jvtv_finite_f32(thunder_level));
    broadcast_play_dim(s, pmgr, dim, g_transport_pkt);
}

// Legacy non-_dim wrapper (no pmgr; JavaConn lacks cached dim) — prefer broadcast_weather_levels_dim.
fn broadcast_weather_levels(s: Server&, rain_changed: bool, rain_level: f32, thunder_changed: bool, thunder_level: f32) {
    if s.conns.len == 0 || (!rain_changed && !thunder_changed) { return; }
    g_transport_pkt.clear();
    java_packets::encode_weather_levels(g_transport_pkt, rain_changed, jvtv_finite_f32(rain_level), thunder_changed, jvtv_finite_f32(thunder_level));
    broadcast_play(s, g_transport_pkt);
}

// Dimension-scoped weather level interpolation broadcast (Vanilla rain/thunder applies only in Overworld).
fn broadcast_weather_levels_dim(s: Server&, pmgr: player::Manager&, dim: i32, rain_changed: bool, rain_level: f32, thunder_changed: bool, thunder_level: f32) {
    if dim != world::DIM_OVERWORLD || s.conns.len == 0 || (!rain_changed && !thunder_changed) { return; }
    g_transport_pkt.clear();
    java_packets::encode_weather_levels(g_transport_pkt, rain_changed, jvtv_finite_f32(rain_level), thunder_changed, jvtv_finite_f32(thunder_level));
    broadcast_play_dim(s, pmgr, dim, g_transport_pkt);
}

// Legacy non-_dim wrapper (no pmgr; JavaConn lacks cached dim) — prefer broadcast_block_update_dim.
fn broadcast_block_update(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    if s.conns.len > 0 {
        g_transport_pkt.clear();
        java_packets::encode_block_update(g_transport_pkt, x, y, z, state);
        broadcast_play(s, g_transport_pkt);
    }
    if s.pending_blocks.len < MAX_PENDING_RELAYS {
        s.pending_blocks.push(JavaBlockRelay { x: x, y: y, z: z, state: state, dim: world::DIM_OVERWORLD });
    }
}

fn broadcast_block_update_dim(s: Server&, pmgr: player::Manager&, dim: i32, x: i32, y: i32, z: i32, state: u16) {
    if s.conns.len > 0 {
        g_transport_pkt.clear();
        java_packets::encode_block_update(g_transport_pkt, x, y, z, state);
        broadcast_play_dim(s, pmgr, dim, g_transport_pkt);
    }
    if s.pending_blocks.len < MAX_PENDING_RELAYS {
        s.pending_blocks.push(JavaBlockRelay { x: x, y: y, z: z, state: state, dim: dim });
    }
}

fn trigger_redstone_and_tnt_dim(s: Server&, w: world::World&, pmgr: player::Manager&, dim: i32, x: i32, y: i32, z: i32) {
    g_rs_changed.clear();
    g_rs_tnt.clear();
    let _ = redstone::propagate_collect_dim(w, dim, x, y, z, g_rs_changed, g_rs_tnt);
    for ch in g_rs_changed {
        broadcast_block_update_dim(s, pmgr, dim, ch.x, ch.y, ch.z, ch.state);
        if redstone::is_bell(ch.state) && redstone::get_prop_bool(ch.state, "powered") {
            if s.conns.len > 0 {
                g_transport_pkt.clear();
                java_packets::encode_block_event(
                    g_transport_pkt, ch.x, ch.y, ch.z, BELL_RING_ACTION, BELL_RING_DIRECTION_NORTH, java_packets::JAVA_BLOCK_ID_BELL);
                java_packets::encode_sound(
                    g_transport_pkt, "minecraft:block.bell.use", SOUND_SOURCE_BLOCKS, ch.x + 0.5, ch.y + 0.5, ch.z + 0.5, 2.0, 1.0, 0);
                broadcast_play_dim(s, pmgr, dim, g_transport_pkt);
            }
            if s.pending_effects.len < MAX_PENDING_RELAYS {
                s.pending_effects.push(JavaEffectRelay {
                    kind:      EFFECT_RELAY_BELL_RING,
                    entity_id: 0,
                    x:         ch.x,
                    y:         ch.y,
                    z:         ch.z,
                    data:      BELL_RING_DIRECTION_NORTH,
                    dim:       dim,
                });
            }
        }
    }
    for tnt in g_rs_tnt {
        let _ = combat_sim::spawn_primed_tnt_default_dim(combat_sim::g_primed_tnt, w, dim, tnt.x, tnt.y, tnt.z);
        broadcast_block_update_dim(s, pmgr, dim, tnt.x, tnt.y, tnt.z, blocks::AIR);
    }
}

fn trigger_redstone_and_tnt(s: Server&, w: world::World&, pmgr: player::Manager&, x: i32, y: i32, z: i32) {
    trigger_redstone_and_tnt_dim(s, w, pmgr, world::DIM_OVERWORLD, x, y, z);
}

// Single-packet full player inventory sync (ContainerSetContent, ID 18) instead of 41 per-slot packets/allocations.
fn sync_hotbar(c: JavaConn&, p: player::Player&) {
    if c.fd < 0 { return; }
    g_transport_pkt.clear();
    java_packets::encode_set_container_content_player(g_transport_pkt, c.state_id, p, c.cursor);
    send_conn(c, g_transport_pkt);
}

fn broadcast_system_chat_colored_except(s: Server&, exclude_fd: i64, message: const u8[:], color: const u8[:]) {
    if s.conns.len == 0 { return; }
    g_transport_pkt.clear();
    java_packets::encode_system_chat_colored(g_transport_pkt, message, color, false);
    broadcast_play_except(s, exclude_fd, g_transport_pkt);
}

fn broadcast_system_chat_colored(s: Server&, message: const u8[:], color: const u8[:]) {
    broadcast_system_chat_colored_except(s, -1, message, color);
}

fn broadcast_system_chat(s: Server&, message: const u8[:]) {
    broadcast_system_chat_colored(s, message, "");
}

fn sync_player_hotbar(s: Server&, entity_id: i32, p: player::Player&) {
    if s.conns.len == 0 { return; }
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    c.state_id++;
                    sync_hotbar(c, p);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn sync_player_health(s: Server&, entity_id: i32, p: player::Player&) {
    if s.conns.len == 0 {
        if p.absorption != p.synced_absorption { p.synced_absorption = p.absorption; }
        return;
    }
    if p.last_damage_absorbed_only {
        if p.absorption != p.synced_absorption {
            send_absorption_metadata(s, p);
        }
        return;
    }
    if p.absorption != p.synced_absorption {
        g_transport_pkt.clear();
        java_packets::encode_health_and_absorption_metadata(g_transport_pkt, p.entity_id, p.health, true, p.absorption, true);
        send_observers_then_owner(s, p.entity_id, g_transport_pkt);
        p.synced_absorption = p.absorption;
    }
    g_transport_pkt.clear();
    java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, g_transport_pkt);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn sync_player_health_by_idx_dim(s: Server&, pmgr: player::Manager&, pidx: i64) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let absorption = pmgr.players[pidx].absorption;
    let synced_absorption = pmgr.players[pidx].synced_absorption;
    if s.conns.len == 0 {
        if absorption != synced_absorption { pmgr.players[pidx].synced_absorption = absorption; }
        return;
    }
    if pmgr.players[pidx].last_damage_absorbed_only {
        if absorption != synced_absorption {
            send_absorption_metadata_by_idx_dim(s, pmgr, pidx);
        }
        return;
    }
    let entity_id = pmgr.players[pidx].entity_id;
    let pdim = pmgr.players[pidx].dim;
    let health = pmgr.players[pidx].health;
    if absorption != synced_absorption {
        g_transport_pkt.clear();
        java_packets::encode_health_and_absorption_metadata(g_transport_pkt, entity_id, health, true, absorption, true);
        send_observers_then_owner_dim(s, pmgr, pdim, entity_id, g_transport_pkt);
        pmgr.players[pidx].synced_absorption = absorption;
    }
    g_transport_pkt.clear();
    java_packets::encode_set_health(g_transport_pkt, health, pmgr.players[pidx].hunger_state.food, pmgr.players[pidx].hunger_state.saturation);
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, g_transport_pkt);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn send_absorption_metadata(s: Server&, p: player::Player&) {
    if s.conns.len > 0 {
        g_transport_pkt.clear();
        java_packets::encode_absorption_metadata(g_transport_pkt, p.entity_id, p.absorption);
        send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    }
    p.synced_absorption = p.absorption;
}

fn send_absorption_metadata_dim(s: Server&, pmgr: player::Manager&, p: player::Player&) {
    if s.conns.len > 0 {
        g_transport_pkt.clear();
        java_packets::encode_absorption_metadata(g_transport_pkt, p.entity_id, p.absorption);
        send_observers_then_owner_dim(s, pmgr, p.dim, p.entity_id, g_transport_pkt);
    }
    p.synced_absorption = p.absorption;
}

fn send_absorption_metadata_by_idx_dim(s: Server&, pmgr: player::Manager&, pidx: i64) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let entity_id = pmgr.players[pidx].entity_id;
    let pdim = pmgr.players[pidx].dim;
    let absorption = pmgr.players[pidx].absorption;
    if s.conns.len > 0 {
        g_transport_pkt.clear();
        java_packets::encode_absorption_metadata(g_transport_pkt, entity_id, absorption);
        send_observers_then_owner_dim(s, pmgr, pdim, entity_id, g_transport_pkt);
    }
    pmgr.players[pidx].synced_absorption = absorption;
}

fn send_absorption_mob_effect(s: Server&, entity_id: i32, amplifier: i32, duration_ticks: i32, remove: bool) {
    send_absorption_mob_effect_flags(s, entity_id, amplifier, duration_ticks, remove, java_packets::COMMAND_EFFECT_FLAGS);
}

fn send_absorption_mob_effect_flags(s: Server&, entity_id: i32, amplifier: i32, duration_ticks: i32, remove: bool, flags: u8) {
    send_mob_effect_flags(s, entity_id, java_packets::MOB_EFFECT_ABSORPTION, amplifier, duration_ticks, remove, flags);
}

fn send_absorption_grant_sync(s: Server&, p: player::Player&) {
    g_transport_pkt.clear();
    java_packets::encode_absorption_effect_metadata(g_transport_pkt, p.entity_id, true, true, true, p.absorption);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, p.entity_id, p.max_absorption, true);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.synced_absorption = p.absorption;
    p.synced_max_absorption = p.max_absorption;
}

fn send_absorption_grant_sync_by_idx_dim(s: Server&, pmgr: player::Manager&, pidx: i64) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let entity_id = pmgr.players[pidx].entity_id;
    let pdim = pmgr.players[pidx].dim;
    let absorption = pmgr.players[pidx].absorption;
    let max_absorption = pmgr.players[pidx].max_absorption;
    g_transport_pkt.clear();
    java_packets::encode_absorption_effect_metadata(g_transport_pkt, entity_id, true, true, true, absorption);
    send_observers_then_owner_dim(s, pmgr, pdim, entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, entity_id, max_absorption, true);
    send_observers_then_owner_dim(s, pmgr, pdim, entity_id, g_transport_pkt);
    pmgr.players[pidx].synced_absorption = absorption;
    pmgr.players[pidx].synced_max_absorption = max_absorption;
}

fn send_absorption_clear_sync(s: Server&, p: player::Player&) {
    let include_abs = p.absorption != p.synced_absorption;
    g_transport_pkt.clear();
    java_packets::encode_absorption_effect_metadata(g_transport_pkt, p.entity_id, true, false, include_abs, p.absorption);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, p.entity_id, 0.0, false);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.synced_absorption = p.absorption;
    p.synced_max_absorption = p.max_absorption;
}

fn send_absorption_clear_sync_by_idx_dim(s: Server&, pmgr: player::Manager&, pidx: i64) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let entity_id = pmgr.players[pidx].entity_id;
    let pdim = pmgr.players[pidx].dim;
    let absorption = pmgr.players[pidx].absorption;
    let max_absorption = pmgr.players[pidx].max_absorption;
    let include_abs = absorption != pmgr.players[pidx].synced_absorption;
    g_transport_pkt.clear();
    java_packets::encode_absorption_effect_metadata(g_transport_pkt, entity_id, true, false, include_abs, absorption);
    send_observers_then_owner_dim(s, pmgr, pdim, entity_id, g_transport_pkt);
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, entity_id, 0.0, false);
    send_observers_then_owner_dim(s, pmgr, pdim, entity_id, g_transport_pkt);
    pmgr.players[pidx].synced_absorption = absorption;
    pmgr.players[pidx].synced_max_absorption = max_absorption;
}

fn send_absorption_attribute_update(s: Server&, p: player::Player&) {
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, p.entity_id, p.max_absorption, p.max_absorption > 0.0);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.synced_max_absorption = p.max_absorption;
}

fn send_absorption_attribute_update_by_idx_dim(s: Server&, pmgr: player::Manager&, pidx: i64) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let entity_id = pmgr.players[pidx].entity_id;
    let pdim = pmgr.players[pidx].dim;
    let max_absorption = pmgr.players[pidx].max_absorption;
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, entity_id, max_absorption, max_absorption > 0.0);
    send_observers_then_owner_dim(s, pmgr, pdim, entity_id, g_transport_pkt);
    pmgr.players[pidx].synced_max_absorption = max_absorption;
}

// Current Java player tracker broadcasts to all play connections. Publish to
// observers first, then owner, as in the isolated command-effect oracle.
fn send_command_health_metadata(s: Server&, p: player::Player&, health: bool, particles: bool, include_particles: bool) {
    g_transport_pkt.clear();
    java_packets::encode_command_health_metadata(g_transport_pkt, p.entity_id, p.health, health, particles, include_particles);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
}

fn send_command_health_metadata_by_idx_dim(s: Server&, pmgr: player::Manager&, pidx: i64, health: bool, particles: bool, include_particles: bool) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let entity_id = pmgr.players[pidx].entity_id;
    let pdim = pmgr.players[pidx].dim;
    let cur_health = pmgr.players[pidx].health;
    g_transport_pkt.clear();
    java_packets::encode_command_health_metadata(g_transport_pkt, entity_id, cur_health, health, particles, include_particles);
    send_observers_then_owner_dim(s, pmgr, pdim, entity_id, g_transport_pkt);
}

fn send_command_instant_health_effect(s: Server&, entity_id: i32, amplifier: u8, duration_ticks: i32, remove: bool) {
    send_mob_effect_flags(
        s, entity_id, java_packets::MOB_EFFECT_INSTANT_HEALTH, amplifier, duration_ticks, remove, java_packets::COMMAND_EFFECT_FLAGS);
}

fn sync_player_vitals(s: Server&, p: player::Player&, send_meta: bool, send_health: bool, send_hurt: bool) {
    if p.last_damage_absorbed_only && p.absorption != p.synced_absorption {
        send_absorption_metadata(s, p);
    }
    if s.conns.len == 0 { return; }
    let emit_health = send_health && !p.last_damage_absorbed_only;
    if !send_meta && !emit_health && !send_hurt { return; }

    var owner_idx: i64 = -1;
    var owner_fd:  i64 = -1;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == p.entity_id {
            match c.state {
                Play => {
                    owner_idx = i;
                    owner_fd = c.fd;
                    break;
                },
                _ => {},
            }
        }
    }

    if owner_idx >= 0 {
        g_transport_pkt.clear();
        if send_meta {
            java_packets::encode_player_metadata(g_transport_pkt, p);
        }
        if emit_health {
            java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
        }
        if send_hurt {
            java_packets::encode_hurt_animation(g_transport_pkt, p.entity_id, 0.0);
        }
        if g_transport_pkt.len > 0 {
            send_conn(s.conns[owner_idx], g_transport_pkt);
        }
    }

    // Observer-visible updates (entity metadata flags/pose/health + hurt animation) must reach all other Play clients.
    if (send_meta || send_hurt) && (owner_idx < 0 || s.conns.len > 1) {
        g_transport_pkt.clear();
        if send_meta {
            java_packets::encode_player_metadata(g_transport_pkt, p);
        }
        if send_hurt {
            java_packets::encode_hurt_animation(g_transport_pkt, p.entity_id, 0.0);
        }
        if g_transport_pkt.len > 0 {
            broadcast_play_except(s, owner_fd, g_transport_pkt);
        }
    }
}

fn sync_player_vitals_dim(s: Server&, pmgr: player::Manager&, p: player::Player&, send_meta: bool, send_health: bool, send_hurt: bool) {
    if p.last_damage_absorbed_only && p.absorption != p.synced_absorption {
        send_absorption_metadata_dim(s, pmgr, p);
    }
    if s.conns.len == 0 { return; }
    let emit_health = send_health && !p.last_damage_absorbed_only;
    if !send_meta && !emit_health && !send_hurt { return; }

    var owner_idx: i64 = -1;
    var owner_fd:  i64 = -1;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == p.entity_id {
            match c.state {
                Play => {
                    owner_idx = i;
                    owner_fd = c.fd;
                    break;
                },
                _ => {},
            }
        }
    }

    if owner_idx >= 0 {
        g_transport_pkt.clear();
        if send_meta {
            java_packets::encode_player_metadata(g_transport_pkt, p);
        }
        if emit_health {
            java_packets::encode_set_health(g_transport_pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
        }
        if send_hurt {
            java_packets::encode_hurt_animation(g_transport_pkt, p.entity_id, 0.0);
        }
        if g_transport_pkt.len > 0 {
            send_conn(s.conns[owner_idx], g_transport_pkt);
        }
    }

    // Observer-visible updates (entity metadata flags/pose/health + hurt animation) must reach same-dim Play clients.
    if (send_meta || send_hurt) && (owner_idx < 0 || s.conns.len > 1) {
        g_transport_pkt.clear();
        if send_meta {
            java_packets::encode_player_metadata(g_transport_pkt, p);
        }
        if send_hurt {
            java_packets::encode_hurt_animation(g_transport_pkt, p.entity_id, 0.0);
        }
        if g_transport_pkt.len > 0 {
            broadcast_play_except_dim(s, pmgr, p.dim, owner_fd, g_transport_pkt);
        }
    }
}

// Borrow-safe sibling of sync_player_vitals_dim for callers indexing into pmgr.players.
fn sync_player_vitals_by_idx_dim(s: Server&, pmgr: player::Manager&, pidx: i64, send_meta: bool, send_health: bool, send_hurt: bool) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let absorbed_only = pmgr.players[pidx].last_damage_absorbed_only;
    let absorption = pmgr.players[pidx].absorption;
    let synced_absorption = pmgr.players[pidx].synced_absorption;
    if absorbed_only && absorption != synced_absorption {
        send_absorption_metadata_by_idx_dim(s, pmgr, pidx);
    }
    if s.conns.len == 0 { return; }
    let emit_health = send_health && !absorbed_only;
    if !send_meta && !emit_health && !send_hurt { return; }

    let entity_id = pmgr.players[pidx].entity_id;
    let pdim = pmgr.players[pidx].dim;
    let health = pmgr.players[pidx].health;
    let food = pmgr.players[pidx].hunger_state.food;
    let saturation = pmgr.players[pidx].hunger_state.saturation;

    var owner_idx: i64 = -1;
    var owner_fd:  i64 = -1;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    owner_idx = i;
                    owner_fd = c.fd;
                    break;
                },
                _ => {},
            }
        }
    }

    if owner_idx >= 0 {
        g_transport_pkt.clear();
        if send_meta {
            java_packets::encode_player_metadata(g_transport_pkt, pmgr.players[pidx]);
        }
        if emit_health {
            java_packets::encode_set_health(g_transport_pkt, health, food, saturation);
        }
        if send_hurt {
            java_packets::encode_hurt_animation(g_transport_pkt, entity_id, 0.0);
        }
        if g_transport_pkt.len > 0 {
            send_conn(s.conns[owner_idx], g_transport_pkt);
        }
    }

    // Observer-visible updates (entity metadata flags/pose/health + hurt animation) must reach same-dim Play clients.
    if (send_meta || send_hurt) && (owner_idx < 0 || s.conns.len > 1) {
        g_transport_pkt.clear();
        if send_meta {
            java_packets::encode_player_metadata(g_transport_pkt, pmgr.players[pidx]);
        }
        if send_hurt {
            java_packets::encode_hurt_animation(g_transport_pkt, entity_id, 0.0);
        }
        if g_transport_pkt.len > 0 {
            broadcast_play_except_dim(s, pmgr, pdim, owner_fd, g_transport_pkt);
        }
    }
}

fn send_player_motion(s: Server&, entity_id: i32, vx: f64, vy: f64, vz: f64) {
    if entity_id <= 0 || s.conns.len == 0 { return; }
    g_transport_pkt.clear();
    java_packets::encode_set_entity_motion(g_transport_pkt, entity_id, jvtv_finite_f64(vx), jvtv_finite_f64(vy), jvtv_finite_f64(vz));
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, g_transport_pkt);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn send_mob_effect(s: Server&, entity_id: i32, effect_id: i32, amplifier: i32, duration_ticks: i32, remove: bool) {
    send_mob_effect_flags(s, entity_id, effect_id, amplifier, duration_ticks, remove, DEFAULT_MOB_EFFECT_FLAGS);
}

fn send_mob_effect_flags(s: Server&, entity_id: i32, effect_id: i32, amplifier: i32, duration_ticks: i32, remove: bool, flags: u8) {
    if s.conns.len == 0 { return; }
    g_transport_pkt.clear();
    if remove {
        java_packets::encode_remove_mob_effect(g_transport_pkt, entity_id, effect_id);
    } else {
        java_packets::encode_update_mob_effect(g_transport_pkt, entity_id, effect_id, amplifier, duration_ticks, flags);
    }
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == entity_id {
            match c.state {
                Play => {
                    send_conn(c, g_transport_pkt);
                    return;
                },
                _ => {},
            }
        }
    }
}

fn kick_player(s: Server&, pmgr: player::Manager&, username: const u8[:], reason: const u8[:]) -> bool {
    for &c in s.conns {
        if c.fd >= 0 && !c.tx_error && config::eq_ignore_case(c.username, username) {
            if c.state == ConnState.Play {
                g_transport_str.clear();
                format(g_transport_str, "Kicked: ", reason);
                g_transport_pkt.clear();
                java_packets::encode_system_chat_colored(g_transport_pkt, g_transport_str, "red", false);
                send_conn(c, g_transport_pkt);
                flush_tx(c);
            }
            // Keep c.fd >= 0 with c.tx_error = true and ConnState.Closed so poll() routes through
            // disconnect_java_conn() on the next tick (cleaning online-auth/pack state, tx/rx/chunk
            // buffers, cursor/craft/enchant items, barrel close, persistence, boat dismount,
            // anticheat::forget, PlayerInfoRemove/RemoveEntity, and PlayerLeave).
            c.state = ConnState.Closed;
            c.tx_error = true;
            return true;
        }
    }
    return false;
}
