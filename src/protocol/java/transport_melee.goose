// Java Edition PvP melee hit feedback, attack sounds, and sweep particle math.
namespace java_proto;

import std;
import entity.player;
import protocol.java_packets;
import protocol.java_packets.damage_feedback;
import protocol.java.types;
import protocol.java.transport_io;
import protocol.java.transport_queue;
import protocol.java.transport_vitals;
import protocol.java.transport_damage;

// Sweep particles sample a 65536-point sine grid. Compute the sampled value
// on demand because this path only runs on an accepted sweep.
fn sweep_particle_direction(yaw: f32) -> f32, f32 {
    const SAMPLES:            i32 = 65536;
    const QUARTER_CYCLE:      f32 = 16384.0;
    const SAMPLES_PER_RADIAN: f32 = 10430.378;
    const RADIANS_PER_SAMPLE: f64 = (2.0 * PI_F64) / SAMPLES;
    let safe_yaw = if is_finite(yaw) { yaw } else { 0.0 };
    let phase:     f32 = radians(safe_yaw) * SAMPLES_PER_RADIAN;
    let cos_phase: f32 = phase + QUARTER_CYCLE;
    // The float-to-int cast saturates in Java.
    let s = clamp(phase as f64, I32_MIN_F64, I32_MAX_F64) as i32;
    let c = clamp(cos_phase as f64, I32_MIN_F64, I32_MAX_F64) as i32;
    let sin_sample = (s & (SAMPLES - 1)) * RADIANS_PER_SAMPLE;
    let cos_sample = (c & (SAMPLES - 1)) * RADIANS_PER_SAMPLE;
    return -(sin(sin_sample) as f32), sin(cos_sample) as f32;
}

fn jvtm_pos_finite(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

fn jvtm_finite_f64(v: f64) -> f64 {
    return if is_finite(v) { v } else { 0.0 };
}

fn jvtm_hurt_yaw(atk_x: f64, atk_z: f64, vt_x: f64, vt_z: f64, vt_yaw: f32) -> f32 {
    if !is_finite(atk_x) || !is_finite(atk_z) || !is_finite(vt_x) || !is_finite(vt_z) || !is_finite(vt_yaw) {
        return 0.0;
    }
    let hdx = atk_x - vt_x;
    let hdz = atk_z - vt_z;
    if !is_finite(hdx) || !is_finite(hdz) { return 0.0; }
    let yaw = (atan2(hdz, hdx) * 180.0 / PI_F64) as f32 - vt_yaw;
    return if is_finite(yaw) { yaw } else { 0.0 };
}

fn jvtm_damage_indicator_count(dealt: f64) -> i32 {
    if !is_finite(dealt) || dealt < 2.0 { return 0; }
    return clamp(floor(dealt / 2.0), 0.0, I32_MAX_F64) as i32;
}

fn jvtm_melee_cause(last_cause: const u8[:]) -> const u8[:] {
    if last_cause == "mace_smash" { return "mace_smash"; }
    return "player_attack";
}

fn jvtm_queue_melee_vitals(s: Server&, vt: player::Player&) {
    for i in s.pending_melee_vitals.len {
        if s.pending_melee_vitals[i].entity_id == vt.entity_id {
            s.pending_melee_vitals[i].health = vt.health;
            s.pending_melee_vitals[i].food = vt.hunger_state.food;
            s.pending_melee_vitals[i].saturation = vt.hunger_state.saturation;
            return;
        }
    }
    s.pending_melee_vitals.push(JavaMeleeVitals {
        entity_id:  vt.entity_id,
        health:     vt.health,
        food:       vt.hunger_state.food,
        saturation: vt.hunger_state.saturation,
    });
}

fn voice_pitch_random(base: f32) -> f32 {
    let safe_base: f32 = if is_finite(base) { base } else { 1.0 };
    let r1 = random_unit_f32();
    let r2 = random_unit_f32();
    return (r1 - r2) * 0.2 + safe_base;
}

fn select_player_attack_sound(dealt: bool, is_crit: bool, is_knockback: bool, is_sweep: bool, cd_strength: f64) -> i32 {
    if !dealt {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_NODAMAGE;
    }
    if is_crit {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_CRIT;
    }
    if is_knockback {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_KNOCKBACK;
    }
    if is_sweep {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_SWEEP;
    }
    if is_finite(cd_strength) && cd_strength > STRONG_ATTACK_COOLDOWN_THRESHOLD {
        return java_packets::SOUND_EVENT_PLAYER_ATTACK_STRONG;
    }
    return java_packets::SOUND_EVENT_PLAYER_ATTACK_WEAK;
}

fn broadcast_player_attack_sound(
    s:            Server&,
    pmgr:         player::Manager&,
    attacker_idx: i64,
    dealt:        bool,
    is_crit:      bool,
    is_knockback: bool,
    is_sweep:     bool,
    cd_strength:  f64,
) {
    if s.conns.len == 0 || attacker_idx < 0 || attacker_idx >= pmgr.players.len { return; }
    let atk .= pmgr.players[attacker_idx];
    if !jvtm_pos_finite(atk.x, atk.y, atk.z) { return; }
    let atk_snd = select_player_attack_sound(dealt, is_crit, is_knockback, is_sweep, cd_strength);
    g_contact_near.clear();
    java_packets::encode_registered_player_sound(
        g_contact_near, atk_snd, atk.x, atk.y, atk.z, 1.0, 1.0, random_seed() as! i64);
    let atk_dim = atk.dim;
    broadcast_play_nearby_dim(s, pmgr, atk_dim, -1, atk.x, atk.y, atk.z, SOUND_RADIUS_SQ, g_contact_near);
}

// Observed Java 26.3 PvP melee hit feedback order:
// observer+victim damage_event(player_attack, cause=attacker, direct=attacker) ->
// victim-only hurt_animation(yaw toward attacker) + victim-only set_entity_motion(kb) ->
// observer-only player.hurt/death sound at victim ->
// observer+victim attack sound (crit/knockback/sweep/strong/weak/nodamage) at attacker ->
// observer+victim level_particles (sweep_attack, damage_indicator) ->
// T+1: changed observer motion, observer+victim health metadata, then victim-only health HUD.
fn sync_player_melee_hit(
    s:            Server&,
    pmgr:         player::Manager&,
    attacker_idx: i64,
    victim_idx:   i64,
    dealt:        f64,
    cd_strength:  f64,
    is_crit:      bool,
    is_knockback: bool,
    is_sweep:     bool,
    kb_x:         f64,
    kb_y:         f64,
    kb_z:         f64,
) {
    if s.conns.len == 0 || attacker_idx < 0 || attacker_idx >= pmgr.players.len
        || victim_idx < 0 || victim_idx >= pmgr.players.len
        || attacker_idx == victim_idx { return; }
    let atk .= pmgr.players[attacker_idx];
    let vt .= pmgr.players[victim_idx];
    let vt_dim = vt.dim;
    let vt_eid = vt.entity_id;
    let atk_eid = atk.entity_id;
    if vt_eid <= 0 || atk_eid <= 0 { return; }
    let melee_cause = jvtm_melee_cause(vt.last_damage_cause);
    let safe_dealt = if is_finite(dealt) && dealt > 0.0 { dealt } else { 0.0 };

    // 1. damage_event (player_attack / mace_smash) to observers then victim
    g_transport_pkt.clear();
    java_packets::encode_damage_event(
        g_transport_pkt,
        vt_eid,
        damage_type_for_cause(melee_cause),
        atk_eid,
        atk_eid,
    );
    send_observers_then_owner_dim(s, pmgr, vt_dim, vt_eid, g_transport_pkt);

    // 2. victim-only hurt_animation (direction from victim toward attacker) + knockback motion
    let hurt_yaw = jvtm_hurt_yaw(atk.x, atk.z, vt.x, vt.z, vt.yaw);
    g_transport_pkt.clear();
    java_packets::encode_hurt_animation(g_transport_pkt, vt_eid, hurt_yaw);
    java_packets::encode_set_entity_motion(
        g_transport_pkt,
        vt_eid,
        jvtm_finite_f64(kb_x),
        jvtm_finite_f64(kb_y),
        jvtm_finite_f64(kb_z),
    );
    send_owner(s, vt_eid, g_transport_pkt);

    // 3. observer-only hurt/death sound at victim position
    if jvtm_pos_finite(vt.x, vt.y, vt.z) {
        let hurt_snd = if !vt.alive {
            java_packets::SOUND_EVENT_PLAYER_DEATH
        } else {
            java_packets::SOUND_EVENT_PLAYER_HURT
        };
        g_contact_near.clear();
        java_packets::encode_registered_player_sound(
            g_contact_near, hurt_snd, vt.x, vt.y, vt.z, 1.0, voice_pitch_random(1.0), random_seed() as! i64);
        broadcast_play_nearby_dim(s, pmgr, vt_dim, vt_eid, vt.x, vt.y, vt.z, SOUND_RADIUS_SQ, g_contact_near);
    }

    // 4. attack sound at attacker position to all nearby players (including victim & attacker)
    broadcast_player_attack_sound(s, pmgr, attacker_idx, safe_dealt > 0.0, is_crit, is_knockback, is_sweep, cd_strength);

    // 5. level_particles: sweep_attack + damage_indicator to all players
    let dmg_hearts = jvtm_damage_indicator_count(safe_dealt);
    let emit_sweep = is_sweep && jvtm_pos_finite(atk.x, atk.y, atk.z);
    let emit_dmg = dmg_hearts >= 1 && jvtm_pos_finite(vt.x, vt.y, vt.z);
    if emit_sweep || emit_dmg {
        g_transport_pkt.clear();
        if emit_sweep {
            let sx, sz = sweep_particle_direction(atk.yaw);
            java_packets::encode_level_particles_simple(
                g_transport_pkt,
                java_packets::PARTICLE_TYPE_SWEEP_ATTACK,
                atk.x + sx,
                atk.y + STANDING_PARTICLE_HEIGHT,
                atk.z + sz,
                sx,
                0.0,
                sz,
                0.0,
                0.0,
                0.0,
                0,
            );
        }
        if emit_dmg {
            java_packets::encode_level_particles_simple(
                g_transport_pkt,
                java_packets::PARTICLE_TYPE_DAMAGE_INDICATOR,
                vt.x,
                vt.y + STANDING_PARTICLE_HEIGHT,
                vt.z,
                0.1,
                0.0,
                0.1,
                0.2,
                0.2,
                0.2,
                dmg_hearts,
            );
        }
        send_observers_then_owner_dim(s, pmgr, vt_dim, vt_eid, g_transport_pkt);
    }

    queue_java_hurt_relay(s, vt, if is_crit { EFFECT_HURT_FLAG_CRIT } else { 0 });

    if !vt.alive {
        emit_fatal_player_death(s, pmgr, victim_idx, melee_cause);
        return;
    }

    queue_melee_observer_motion(s, vt);

    if vt.last_damage_absorbed_only {
        if vt.absorption != vt.synced_absorption {
            send_absorption_metadata_by_idx_dim(s, pmgr, victim_idx);
        }
    } else if vt.absorption != vt.synced_absorption {
        g_transport_pkt.clear();
        java_packets::encode_health_and_absorption_metadata(g_transport_pkt, vt_eid, vt.health, true, vt.absorption, true);
        send_observers_then_owner_dim(s, pmgr, vt_dim, vt_eid, g_transport_pkt);
        vt.synced_absorption = vt.absorption;
        g_transport_pkt.clear();
        java_packets::encode_set_health(g_transport_pkt, vt.health, vt.hunger_state.food, vt.hunger_state.saturation);
        send_owner(s, vt_eid, g_transport_pkt);
    } else {
        jvtm_queue_melee_vitals(s, vt);
    }
}
