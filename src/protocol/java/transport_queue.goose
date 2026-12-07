// Java Edition T+1 tracker queues (motion, melee vitals, air metadata, fire/contact metadata).
namespace java_proto;

import entity.player;
import protocol.java_packets;
import protocol.java_packets.damage_feedback;
import protocol.java.types;
import protocol.java.transport_io;

fn jvtq_finite_f64(v: f64) -> f64 {
    return if v == v && (v - v) == 0.0 { v } else { 0.0 };
}

fn jvtq_finite_f32(v: f32) -> f32 {
    return if v == v && (v - v) == 0.0 { v } else { 0.0 };
}

// Snapshot velocity at the authoritative event tick; tracker delivery is T+1.
fn queue_player_motion(s: Server&, entity_id: i32, vx: f64, vy: f64, vz: f64, include_owner: bool) {
    if entity_id <= 0 { return; }
    let svx = jvtq_finite_f64(vx);
    let svy = jvtq_finite_f64(vy);
    let svz = jvtq_finite_f64(vz);
    for i in s.pending_motion.len {
        if s.pending_motion[i].entity_id == entity_id {
            s.pending_motion[i].motion_x = svx;
            s.pending_motion[i].motion_y = svy;
            s.pending_motion[i].motion_z = svz;
            s.pending_motion[i].include_owner = s.pending_motion[i].include_owner || include_owner;
            return;
        }
    }
    s.pending_motion.push(JavaMotionUpdate {
        entity_id:     entity_id,
        motion_x:      svx,
        motion_y:      svy,
        motion_z:      svz,
        include_owner: include_owner,
    });
}

fn flush_player_motion(s: Server&) {
    for &motion in s.pending_motion {
        g_transport_pkt.clear();
        java_packets::encode_set_entity_motion(g_transport_pkt, motion.entity_id,
            motion.motion_x, motion.motion_y, motion.motion_z);
        if motion.include_owner { send_observers_then_owner(s, motion.entity_id, g_transport_pkt); }
        else { send_observers_only(s, motion.entity_id, g_transport_pkt); }
        for &c in s.conns {
            if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == motion.entity_id {
                c.tracked_motion = [motion.motion_x, motion.motion_y, motion.motion_z];
                break;
            }
        }
    }
    s.pending_motion.clear();
}

fn flush_player_motion_dim(s: Server&, pmgr: player::Manager&) {
    for &motion in s.pending_motion {
        g_transport_pkt.clear();
        java_packets::encode_set_entity_motion(g_transport_pkt, motion.entity_id,
            motion.motion_x, motion.motion_y, motion.motion_z);
        var has_dim: bool = false;
        var dim:     i32  = 0;
        for i in pmgr.players.len {
            if pmgr.players[i].entity_id == motion.entity_id {
                dim = pmgr.players[i].dim;
                has_dim = true;
                break;
            }
        }
        if has_dim {
            if motion.include_owner { send_observers_then_owner_dim(s, pmgr, dim, motion.entity_id, g_transport_pkt); }
            else { send_observers_only_dim(s, pmgr, dim, motion.entity_id, g_transport_pkt); }
        } else {
            if motion.include_owner { send_observers_then_owner(s, motion.entity_id, g_transport_pkt); }
            else { send_observers_only(s, motion.entity_id, g_transport_pkt); }
        }
        for &c in s.conns {
            if c.fd >= 0 && c.state == ConnState.Play && c.entity_id == motion.entity_id {
                c.tracked_motion = [motion.motion_x, motion.motion_y, motion.motion_z];
                break;
            }
        }
    }
    s.pending_motion.clear();
}

// The owner gets transient knockback at the hit. The tracker compares the
// victim's retained velocity for the observer update on the following tick.
fn queue_melee_observer_motion(s: Server&, p: player::Player&) {
    for &c in s.conns {
        if c.fd < 0 || c.state != ConnState.Play || c.entity_id != p.entity_id { continue; }
        let velocity: f64[3] = [p.motion_x, p.motion_y, p.motion_z];
        if velocity != c.tracked_motion {
            queue_player_motion(s, p.entity_id, p.motion_x, p.motion_y, p.motion_z, false);
        }
        return;
    }
}

fn queue_send_observers_then_owner_dim(s: Server&, pmgr: player::Manager&, entity_id: i32, pkt: const u8[:]) {
    var has_dim: bool = false;
    var dim:     i32  = 0;
    for i in pmgr.players.len {
        if pmgr.players[i].entity_id == entity_id {
            dim = pmgr.players[i].dim;
            has_dim = true;
            break;
        }
    }
    if has_dim {
        send_observers_then_owner_dim(s, pmgr, dim, entity_id, pkt);
    } else {
        send_observers_then_owner(s, entity_id, pkt);
    }
}

fn flush_player_melee_vitals(s: Server&) {
    for &entry in s.pending_melee_vitals {
        g_transport_pkt.clear();
        java_packets::encode_living_health_metadata(g_transport_pkt, entry.entity_id, entry.health);
        send_observers_then_owner(s, entry.entity_id, g_transport_pkt);
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, entry.health, entry.food, entry.saturation);
        send_owner(s, entry.entity_id, g_transport_pkt);
    }
    s.pending_melee_vitals.clear();
}

fn flush_player_melee_vitals_dim(s: Server&, pmgr: player::Manager&) {
    for &entry in s.pending_melee_vitals {
        g_transport_pkt.clear();
        java_packets::encode_living_health_metadata(g_transport_pkt, entry.entity_id, entry.health);
        queue_send_observers_then_owner_dim(s, pmgr, entry.entity_id, g_transport_pkt);
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, entry.health, entry.food, entry.saturation);
        send_owner(s, entry.entity_id, g_transport_pkt);
    }
    s.pending_melee_vitals.clear();
}

fn queue_player_air_metadata(s: Server&, p: player::Player&, include_health: bool) {
    if p.entity_id <= 0 { return; }
    let health = jvtq_finite_f32(p.health);
    // Do not retain tracker work when there is no Java play recipient.
    var has_recipient = false;
    for &c in s.conns {
        if c.fd >= 0 && c.state == ConnState.Play {
            has_recipient = true;
            break;
        }
    }
    if !has_recipient { return; }
    for i in s.pending_air_metadata.len {
        if s.pending_air_metadata[i].entity_id == p.entity_id {
            s.pending_air_metadata[i].air = p.air_supply;
            s.pending_air_metadata[i].health = health;
            s.pending_air_metadata[i].include_health = s.pending_air_metadata[i].include_health || include_health;
            return;
        }
    }
    s.pending_air_metadata.push(JavaAirMetadata {
        entity_id:      p.entity_id,
        air:            p.air_supply,
        health:         health,
        include_health: include_health,
    });
}

fn flush_player_air_metadata(s: Server&) {
    for &entry in s.pending_air_metadata {
        g_transport_pkt.clear();
        java_packets::encode_living_air_metadata(g_transport_pkt, entry.entity_id, entry.air, entry.health, entry.include_health);
        send_observers_then_owner(s, entry.entity_id, g_transport_pkt);
    }
    s.pending_air_metadata.clear();
}

fn flush_player_air_metadata_dim(s: Server&, pmgr: player::Manager&) {
    for &entry in s.pending_air_metadata {
        g_transport_pkt.clear();
        java_packets::encode_living_air_metadata(g_transport_pkt, entry.entity_id, entry.air, entry.health, entry.include_health);
        queue_send_observers_then_owner_dim(s, pmgr, entry.entity_id, g_transport_pkt);
    }
    s.pending_air_metadata.clear();
}

// Environmental fire visual flags become dirty one tick after the burn
// transition in the lava oracle, then are published by the next tracker tick.
fn queue_player_fire_flags(s: Server&, p: player::Player&) {
    if p.entity_id <= 0 { return; }
    var flags = java_packets::player_metadata_flags(p);
    var idx: i64 = -1;
    for i in s.pending_fire_flags.len {
        if s.pending_fire_flags[i].entity_id == p.entity_id { idx = i; break; }
    }
    if idx < 0 {
        s.pending_fire_flags.push(JavaContactMetadata {
            entity_id:     p.entity_id,
            flags:         flags,
            include_flags: true,
        });
    } else {
        s.pending_fire_flags[idx].flags = flags;
        s.pending_fire_flags[idx].include_flags = true;
    }
}

fn queue_player_health_metadata(s: Server&, p: player::Player&) {
    if p.entity_id <= 0 { return; }
    let health = jvtq_finite_f32(p.health);
    var idx: i64 = -1;
    for i in s.pending_contact_metadata.len {
        if s.pending_contact_metadata[i].entity_id == p.entity_id { idx = i; break; }
    }
    if idx < 0 {
        s.pending_contact_metadata.push(JavaContactMetadata {
            entity_id:      p.entity_id,
            health:         health,
            include_health: true,
        });
    } else {
        s.pending_contact_metadata[idx].health = health;
        s.pending_contact_metadata[idx].include_health = true;
    }
}

fn flush_contact_metadata(s: Server&) {
    // Flush already-due metadata first. Fire flag transitions are delayed one
    // tracker tick, then merged with health dirtiness accumulated this tick.
    for &entry in s.pending_contact_metadata {
        g_transport_pkt.clear();
        java_packets::encode_living_contact_metadata(g_transport_pkt, entry.entity_id, entry.flags,
            entry.health, entry.include_flags, entry.include_health);
        send_observers_then_owner(s, entry.entity_id, g_transport_pkt);
    }
    s.pending_contact_metadata.clear();
    for &flags in s.pending_fire_flags {
        var idx: i64 = -1;
        for i in s.pending_contact_metadata.len {
            if s.pending_contact_metadata[i].entity_id == flags.entity_id { idx = i; break; }
        }
        if idx < 0 {
            s.pending_contact_metadata.push(flags);
        } else {
            s.pending_contact_metadata[idx].flags = flags.flags;
            s.pending_contact_metadata[idx].include_flags = flags.include_flags;
        }
    }
    s.pending_fire_flags.clear();
}

fn flush_contact_metadata_dim(s: Server&, pmgr: player::Manager&) {
    // Flush already-due metadata first. Fire flag transitions are delayed one
    // tracker tick, then merged with health dirtiness accumulated this tick.
    for &entry in s.pending_contact_metadata {
        g_transport_pkt.clear();
        java_packets::encode_living_contact_metadata(g_transport_pkt, entry.entity_id, entry.flags,
            entry.health, entry.include_flags, entry.include_health);
        queue_send_observers_then_owner_dim(s, pmgr, entry.entity_id, g_transport_pkt);
    }
    s.pending_contact_metadata.clear();
    for &flags in s.pending_fire_flags {
        var idx: i64 = -1;
        for i in s.pending_contact_metadata.len {
            if s.pending_contact_metadata[i].entity_id == flags.entity_id { idx = i; break; }
        }
        if idx < 0 {
            s.pending_contact_metadata.push(flags);
        } else {
            s.pending_contact_metadata[idx].flags = flags.flags;
            s.pending_contact_metadata[idx].include_flags = flags.include_flags;
        }
    }
    s.pending_fire_flags.clear();
}
