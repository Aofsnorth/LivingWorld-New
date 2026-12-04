// Java Edition world broadcasts, player inventory/vitals/absorption/effect sync, and kick.
namespace java_proto;

import std;
import core.net;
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
const PLAYER_WINDOW_ID:          i32 = 0;
const HOTBAR_SLOT_COUNT:         i64 = 9;
const MAIN_INVENTORY_END:        i64 = 36;
const WINDOW_HOTBAR_BASE:        i64 = 36;
const ARMOR_SLOT_COUNT:          i64 = 4;
const INVENTORY_HELMET_IDX:      i64 = 39;
const WINDOW_ARMOR_BASE:         i64 = 5;
const INVENTORY_OFFHAND_IDX:     i64 = 40;
const WINDOW_OFFHAND_SLOT:       i16 = 45;
const DEFAULT_MOB_EFFECT_FLAGS:  u8  = 0x06;

var g_rs_changed: redstone::ChangedBlock[>..] = [];
var g_rs_tnt:     redstone::ChangedBlock[>..] = [];

fn broadcast_weather(s: Server&, raining: bool, rain_level: f32, thunder_level: f32) {
    g_transport_pkt.clear();
    java_packets::encode_weather(g_transport_pkt, raining, rain_level, thunder_level);
    broadcast_play(s, g_transport_pkt);
}

fn broadcast_weather_levels(s: Server&, rain_changed: bool, rain_level: f32, thunder_changed: bool, thunder_level: f32) {
    if !rain_changed && !thunder_changed { return; }
    g_transport_pkt.clear();
    java_packets::encode_weather_levels(g_transport_pkt, rain_changed, rain_level, thunder_changed, thunder_level);
    broadcast_play(s, g_transport_pkt);
}

fn broadcast_block_update(s: Server&, x: i32, y: i32, z: i32, state: u16) {
    g_transport_pkt.clear();
    java_packets::encode_block_update(g_transport_pkt, x, y, z, state);
    broadcast_play(s, g_transport_pkt);
    if s.pending_blocks.len < MAX_PENDING_RELAYS {
        s.pending_blocks.push(JavaBlockRelay { x: x, y: y, z: z, state: state });
    }
}

fn trigger_redstone_and_tnt(s: Server&, w: world::World&, pmgr: player::Manager&, x: i32, y: i32, z: i32) {
    g_rs_changed.clear();
    g_rs_tnt.clear();
    let _ = redstone::propagate_collect(w, x, y, z, g_rs_changed, g_rs_tnt);
    for ch in g_rs_changed {
        broadcast_block_update(s, ch.x, ch.y, ch.z, ch.state);
        if redstone::is_bell(ch.state) && redstone::get_prop_bool(ch.state, "powered") {
            g_transport_pkt.clear();
            java_packets::encode_block_event(
                g_transport_pkt, ch.x, ch.y, ch.z, BELL_RING_ACTION, BELL_RING_DIRECTION_NORTH, java_packets::JAVA_BLOCK_ID_BELL);
            java_packets::encode_sound(
                g_transport_pkt, "minecraft:block.bell.use", SOUND_SOURCE_BLOCKS, ch.x + 0.5, ch.y + 0.5, ch.z + 0.5, 2.0, 1.0, 0);
            broadcast_play(s, g_transport_pkt);
            if s.pending_effects.len < MAX_PENDING_RELAYS {
                s.pending_effects.push(JavaEffectRelay {
                    kind:      EFFECT_RELAY_BELL_RING,
                    entity_id: 0,
                    x:         ch.x,
                    y:         ch.y,
                    z:         ch.z,
                    data:      BELL_RING_DIRECTION_NORTH,
                });
            }
        }
    }
    for tnt in g_rs_tnt {
        let _ = combat_sim::spawn_primed_tnt_default(combat_sim::g_primed_tnt, w, tnt.x, tnt.y, tnt.z);
        broadcast_block_update(s, tnt.x, tnt.y, tnt.z, blocks::AIR);
    }
}

fn sync_hotbar(c: JavaConn&, p: player::Player&) {
    g_transport_pkt.clear();
    for i in HOTBAR_SLOT_COUNT {
        let st = p.inventory[i];
        java_packets::encode_set_container_slot_stack(
            g_transport_pkt, PLAYER_WINDOW_ID, c.state_id, (WINDOW_HOTBAR_BASE + i) as i16, st);
    }
    var m: i64 = HOTBAR_SLOT_COUNT;
    while m < MAIN_INVENTORY_END {
        let st = p.inventory[m];
        java_packets::encode_set_container_slot_stack(g_transport_pkt, PLAYER_WINDOW_ID, c.state_id, m as i16, st);
        m++;
    }
    for a in ARMOR_SLOT_COUNT {
        let st = p.inventory[INVENTORY_HELMET_IDX - a];
        java_packets::encode_set_container_slot_stack(
            g_transport_pkt, PLAYER_WINDOW_ID, c.state_id, (WINDOW_ARMOR_BASE + a) as i16, st);
    }
    let off = p.inventory[INVENTORY_OFFHAND_IDX];
    java_packets::encode_set_container_slot_stack(
        g_transport_pkt, PLAYER_WINDOW_ID, c.state_id, WINDOW_OFFHAND_SLOT, off);
    send_conn(c, g_transport_pkt);
}

fn broadcast_system_chat_colored(s: Server&, message: const u8[:], color: const u8[:]) {
    g_transport_pkt.clear();
    java_packets::encode_system_chat_colored(g_transport_pkt, message, color, false);
    broadcast_play(s, g_transport_pkt);
}

fn broadcast_system_chat(s: Server&, message: const u8[:]) {
    broadcast_system_chat_colored(s, message, "");
}

fn sync_player_hotbar(s: Server&, entity_id: i32, p: player::Player&) {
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

fn send_absorption_metadata(s: Server&, p: player::Player&) {
    g_transport_pkt.clear();
    java_packets::encode_absorption_metadata(g_transport_pkt, p.entity_id, p.absorption);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.synced_absorption = p.absorption;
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

fn send_absorption_attribute_update(s: Server&, p: player::Player&) {
    g_transport_pkt.clear();
    java_packets::encode_update_max_absorption_attribute(g_transport_pkt, p.entity_id, p.max_absorption, p.max_absorption > 0.0);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
    p.synced_max_absorption = p.max_absorption;
}

// Current Java player tracker broadcasts to all play connections. Publish to
// observers first, then owner, as in the isolated command-effect oracle.
fn send_command_health_metadata(s: Server&, p: player::Player&, health: bool, particles: bool, include_particles: bool) {
    g_transport_pkt.clear();
    java_packets::encode_command_health_metadata(g_transport_pkt, p.entity_id, p.health, health, particles, include_particles);
    send_observers_then_owner(s, p.entity_id, g_transport_pkt);
}

fn send_command_instant_health_effect(s: Server&, entity_id: i32, amplifier: u8, duration_ticks: i32, remove: bool) {
    send_mob_effect_flags(
        s, entity_id, java_packets::MOB_EFFECT_INSTANT_HEALTH, amplifier, duration_ticks, remove, java_packets::COMMAND_EFFECT_FLAGS);
}

fn sync_player_vitals(s: Server&, p: player::Player&, send_meta: bool, send_health: bool, send_hurt: bool) {
    if p.last_damage_absorbed_only && p.absorption != p.synced_absorption {
        send_absorption_metadata(s, p);
    }
    let emit_health = send_health && !p.last_damage_absorbed_only;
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
    if g_transport_pkt.len == 0 { return; }
    var owner_fd: i64 = -1;
    for &c in s.conns {
        if c.fd >= 0 && c.player_idx >= 0 && c.entity_id == p.entity_id {
            match c.state {
                Play => {
                    owner_fd = c.fd;
                    send_conn(c, g_transport_pkt);
                    break;
                },
                _ => {},
            }
        }
    }
    if send_hurt {
        g_transport_pkt.clear();
        java_packets::encode_hurt_animation(g_transport_pkt, p.entity_id, 0.0);
        broadcast_play_except(s, owner_fd, g_transport_pkt);
    }
}

fn send_player_motion(s: Server&, entity_id: i32, vx: f64, vy: f64, vz: f64) {
    g_transport_pkt.clear();
    java_packets::encode_set_entity_motion(g_transport_pkt, entity_id, vx, vy, vz);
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
        if c.fd >= 0 && config::eq_ignore_case(c.username, username) {
            g_transport_str.clear();
            format(g_transport_str, "Kicked: ", reason);
            g_transport_pkt.clear();
            java_packets::encode_system_chat_colored(g_transport_pkt, g_transport_str, "red", false);
            send_conn(c, g_transport_pkt);
            if c.player_idx >= 0 && c.player_idx < pmgr.players.len {
                pmgr.players[c.player_idx].online = false;
                player::release_skin_slot(pmgr, c.player_idx);
            }
            net::close(c.fd);
            c.fd = -1;
            c.state = ConnState.Closed;
            return true;
        }
    }
    return false;
}
