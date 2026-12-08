// Cross-edition mob, mob sound, primed TNT, explosion, and minecart synchronization.
namespace crossplay;

import std;
import math;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.common;
import protocol.crossplay.entities_effects;
import protocol.crossplay.entities_drops;
import entity.mob;
import entity.player;
import entity.sound;
import entity.combat_sim;
import entity.vehicle.minecart;

// Bedrock Primed TNT entity uses center_y = feet_y + 0.49 (matching 0.98x0.98x0.98 hitbox).
const BEDROCK_TNT_Y_OFFSET:    f64 = 0.49;
const TNT_FUSE_SYNC_THRESHOLD: i32 = 10;
const TNT_FUSE_SYNC_INTERVAL:  i32 = 5;
const JAVA_SOUND_CAT_BLOCKS:   i32 = 4;

var g_sync_jmob_wire:          u8[>..] = [];
var g_sync_bmob_type:          u8[>..] = [];
var g_sync_bmob_pkt:           u8[>..] = [];
var g_sync_jsound:             u8[>..] = [];
var g_sync_bsound_pkt:         u8[>..] = [];
var g_sync_jtnt_new_wire:      u8[>..] = [];
var g_sync_jtnt_wire:          u8[>..] = [];
var g_sync_btnt_pkt:           u8[>..] = [];
var g_exp_jpkt:                u8[>..] = [];
var g_exp_bpkt:                u8[>..] = [];
var g_sync_jminecart_new_wire: u8[>..] = [];
var g_sync_jminecart_wire:     u8[>..] = [];
var g_sync_bminecart_pkt:      u8[>..] = [];

fn xpen_finite_f64(v: f64) -> f64 {
    return if is_finite(v) { v } else { 0.0 };
}

fn xpen_finite_f32(v: f32) -> f32 {
    return if is_finite(v) { v } else { 0.0 };
}

fn xpen_pos_finite(x: f64, y: f64, z: f64) -> bool {
    return is_finite(x) && is_finite(y) && is_finite(z);
}

// Encode a single mob's Java wire updates into g_sync_jmob_wire and send dimension-filtered
// Bedrock packets directly to peers in m.dim.
fn sync_mob_entry(
    bsrv:        bedrock_proto::Server&,
    has_bedrock: bool,
    m:           mob::MobEntity&,
) {
    if m.alive {
        if !m.spawned_net {
            if !is_finite(m.x) || !is_finite(m.y) || !is_finite(m.z) || !is_finite(m.yaw) || !is_finite(m.head_yaw) || !is_finite(m.head_pitch) {
                return;
            }
            java_packets::encode_spawn_mob(g_sync_jmob_wire, m);
            if m.is_living {
                java_packets::encode_mob_attributes(g_sync_jmob_wire, m);
                java_packets::encode_rotate_head(g_sync_jmob_wire, m.entity_id, m.head_yaw);
                let _ = java_packets::encode_mob_equipment(g_sync_jmob_wire, m);
            }
            let on_fire = m.fire_ticks > 0;
            let ignited = m.fuse_progress > 0;
            let angry = mob::is_mob_angry(m);
            java_packets::encode_mob_metadata(g_sync_jmob_wire, m);
            if m.species == mob::MOB_WOLF && angry {
                java_packets::encode_wolf_anger_metadata(g_sync_jmob_wire, m.entity_id, true);
            }
            if has_bedrock {
                g_sync_bmob_type.clear();
                if m.vanilla_entity_id >= 0 {
                    ensure_mc_prefix(mob::vanilla_entity_short_name(m.vanilla_entity_id), g_sync_bmob_type);
                } else {
                    ensure_mc_prefix(mob::def_by_id(m.species).name, g_sync_bmob_type);
                }
                g_sync_bmob_pkt.clear();
                bedrock_packets::encode_add_actor_mob(
                    g_sync_bmob_pkt,
                    m.entity_id,
                    g_sync_bmob_type,
                    m.x as f32,
                    m.y as f32,
                    m.z as f32,
                    m.head_pitch,
                    m.yaw,
                    m.head_yaw,
                    m.baby,
                    m.size,
                    on_fire,
                    ignited,
                    angry,
                );
                bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bmob_pkt);
            }
            m.last_on_fire_net = on_fire;
            m.last_ignited_net = ignited;
            m.last_angry_net = angry;
            m.last_health_net = if is_finite(m.health) { m.health } else { 0.0 };
            m.last_sync_x = m.x;
            m.last_sync_y = m.y;
            m.last_sync_z = m.z;
            m.last_sync_yaw = m.yaw;
            m.last_sync_head_yaw = m.head_yaw;
            m.last_sync_pitch = m.head_pitch;
            m.last_sync_ground = m.on_ground;
            m.spawned_net = true;
        } else {
            let pos_finite = is_finite(m.x) && is_finite(m.y) && is_finite(m.z);
            let rot_finite = is_finite(m.yaw) && is_finite(m.head_pitch);
            let head_finite = is_finite(m.head_yaw);
            let dx = if pos_finite { m.x - m.last_sync_x } else { 0.0 };
            let dy = if pos_finite { m.y - m.last_sync_y } else { 0.0 };
            let dz = if pos_finite { m.z - m.last_sync_z } else { 0.0 };
            let delta_finite = is_finite(dx) && is_finite(dy) && is_finite(dz);
            let pos_changed = pos_finite && (!delta_finite || abs(dx) > 0.0005 || abs(dy) > 0.0005 || abs(dz) > 0.0005 || m.on_ground != m.last_sync_ground);
            let rot_changed = rot_finite && (
                !is_finite(m.last_sync_yaw) || !is_finite(m.last_sync_pitch)
                || java_packets::deg_to_angle(m.yaw) != java_packets::deg_to_angle(m.last_sync_yaw)
                || java_packets::deg_to_angle(m.head_pitch) != java_packets::deg_to_angle(m.last_sync_pitch)
            );
            let head_changed = head_finite && (
                !is_finite(m.last_sync_head_yaw)
                || java_packets::deg_to_angle(m.head_yaw) != java_packets::deg_to_angle(m.last_sync_head_yaw)
            );
            let safe_yaw:   f32 = if is_finite(m.yaw) { m.yaw } else if is_finite(m.last_sync_yaw) { m.last_sync_yaw } else { 0.0 };
            let safe_pitch: f32 = if is_finite(m.head_pitch) { m.head_pitch } else if is_finite(m.last_sync_pitch) { m.last_sync_pitch } else { 0.0 };
            let safe_head:  f32 = if head_finite { m.head_yaw } else if is_finite(m.last_sync_head_yaw) { m.last_sync_head_yaw } else { 0.0 };
            if pos_changed {
                if delta_finite && abs(dx) < 7.9 && abs(dy) < 7.9 && abs(dz) < 7.9 {
                    let dxi = floor(dx * 4096.0 + 0.5) as i16;
                    let dyi = floor(dy * 4096.0 + 0.5) as i16;
                    let dzi = floor(dz * 4096.0 + 0.5) as i16;
                    if rot_changed {
                        java_packets::encode_move_entity_pos_rot(g_sync_jmob_wire, m.entity_id, dxi, dyi, dzi, m.yaw, m.head_pitch, m.on_ground);
                        m.last_sync_yaw = m.yaw;
                        m.last_sync_pitch = m.head_pitch;
                    } else {
                        java_packets::encode_move_entity_pos(g_sync_jmob_wire, m.entity_id, dxi, dyi, dzi, m.on_ground);
                    }
                    // Track decoded quantized base like Vanilla VecDeltaCodec so rounding residuals self-correct.
                    m.last_sync_x += dxi / 4096.0;
                    m.last_sync_y += dyi / 4096.0;
                    m.last_sync_z += dzi / 4096.0;
                } else {
                    java_packets::encode_entity_position_sync(g_sync_jmob_wire, m.entity_id, m.x, m.y, m.z, safe_yaw, safe_pitch, m.on_ground);
                    if rot_finite {
                        m.last_sync_yaw = m.yaw;
                        m.last_sync_pitch = m.head_pitch;
                    }
                    m.last_sync_x = m.x;
                    m.last_sync_y = m.y;
                    m.last_sync_z = m.z;
                }
                m.last_sync_ground = m.on_ground;
            } else if rot_changed {
                java_packets::encode_move_entity_rot(g_sync_jmob_wire, m.entity_id, m.yaw, m.head_pitch, m.on_ground);
                m.last_sync_yaw = m.yaw;
                m.last_sync_pitch = m.head_pitch;
                m.last_sync_ground = m.on_ground;
            }
            if head_changed {
                java_packets::encode_rotate_head(g_sync_jmob_wire, m.entity_id, m.head_yaw);
                m.last_sync_head_yaw = m.head_yaw;
            }
            if has_bedrock && pos_finite && (pos_changed || rot_changed || head_changed) {
                g_sync_bmob_pkt.clear();
                bedrock_packets::encode_move_actor_absolute_rot(
                    g_sync_bmob_pkt,
                    m.entity_id as! u64,
                    m.x as f32,
                    m.y as f32,
                    m.z as f32,
                    safe_pitch,
                    safe_yaw,
                    safe_head,
                    m.on_ground,
                );
                bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bmob_pkt);
            }
            let on_fire = m.fire_ticks > 0;
            let ignited = m.fuse_progress > 0;
            let angry = mob::is_mob_angry(m);
            if on_fire != m.last_on_fire_net || ignited != m.last_ignited_net || angry != m.last_angry_net {
                if on_fire != m.last_on_fire_net || ignited != m.last_ignited_net {
                    java_packets::encode_mob_metadata(g_sync_jmob_wire, m);
                    if is_finite(m.health) { m.last_health_net = m.health; }
                }
                if m.species == mob::MOB_WOLF && angry != m.last_angry_net {
                    java_packets::encode_wolf_anger_metadata(g_sync_jmob_wire, m.entity_id, angry);
                }
                if has_bedrock {
                    g_sync_bmob_type.clear();
                    if m.vanilla_entity_id >= 0 {
                        ensure_mc_prefix(mob::vanilla_entity_short_name(m.vanilla_entity_id), g_sync_bmob_type);
                    } else {
                        ensure_mc_prefix(mob::def_by_id(m.species).name, g_sync_bmob_type);
                    }
                    g_sync_bmob_pkt.clear();
                    bedrock_packets::encode_set_actor_data_mob(
                        g_sync_bmob_pkt,
                        m.entity_id as! u64,
                        g_sync_bmob_type,
                        m.baby,
                        m.size,
                        on_fire,
                        ignited,
                        m.ai_tick as! u64,
                        angry,
                    );
                    bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bmob_pkt);
                }
                m.last_on_fire_net = on_fire;
                m.last_ignited_net = ignited;
                m.last_angry_net = angry;
            }
            if m.is_living && is_finite(m.health) && m.health != m.last_health_net {
                java_packets::encode_mob_health_metadata(g_sync_jmob_wire, m.entity_id, m.health);
                m.last_health_net = m.health;
            }
        }
    } else if m.spawned_net && !m.despawn_notified {
        if m.death_anim_ticks > 0 {
            if !m.death_notified {
                if m.is_living {
                    java_packets::encode_mob_health_metadata(g_sync_jmob_wire, m.entity_id, 0.0);
                    m.last_health_net = 0.0;
                }
                java_packets::encode_entity_event(g_sync_jmob_wire, m.entity_id, java_packets::ENTITY_EVENT_DEATH);
                if has_bedrock {
                    g_sync_bmob_pkt.clear();
                    bedrock_packets::encode_actor_event(g_sync_bmob_pkt, m.entity_id as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
                    bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bmob_pkt);
                }
                m.death_notified = true;
            }
        } else {
            if m.death_notified {
                java_packets::encode_entity_event(g_sync_jmob_wire, m.entity_id, java_packets::ENTITY_EVENT_DEATH_POOF);
            }
            java_packets::encode_remove_entity(g_sync_jmob_wire, m.entity_id);
            if has_bedrock {
                g_sync_bmob_pkt.clear();
                bedrock_packets::encode_remove_actor(g_sync_bmob_pkt, m.entity_id);
                bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bmob_pkt);
            }
            m.despawn_notified = true;
        }
    }
}

// Broadcast newly spawned mobs immediately (O(1) no-op when none pending) so Java (AddEntity)
// and Bedrock (AddActor) observe exact spawn coordinates before physics ticks run.
fn sync_new_mobs_dim(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    mobs: mob::Store&,
) {
    if !mobs.has_new_mobs { return; }
    let has_java = has_active_java(jsrv);
    let has_bedrock = has_active_bedrock(bsrv);
    if !has_java && !has_bedrock { return; }
    g_sync_jmob_wire.clear();
    var has_cur_dim: bool = false;
    var cur_dim:     i32  = 0;
    for &m in mobs.mobs {
        if !m.alive || m.spawned_net { continue; }
        if has_cur_dim && m.dim != cur_dim && g_sync_jmob_wire.len > 0 {
            if has_java {
                java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jmob_wire);
            }
            g_sync_jmob_wire.clear();
        }
        cur_dim = m.dim;
        has_cur_dim = true;
        sync_mob_entry(bsrv, has_bedrock, m);
    }
    mobs.has_new_mobs = false;
    if has_java && has_cur_dim && g_sync_jmob_wire.len > 0 {
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jmob_wire);
    }
    g_sync_jmob_wire.clear();
}

// Synchronize live mobs with per-dimension filtering on both Java and Bedrock viewers.
fn sync_mobs_dim(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    mobs: mob::Store&,
) {
    let has_bedrock = bsrv.peers.len > 0;
    g_sync_jmob_wire.clear();
    var has_cur_dim: bool = false;
    var cur_dim:     i32  = 0;
    for &m in mobs.mobs {
        if !m.alive && (!m.spawned_net || m.despawn_notified) { continue; }
        if has_cur_dim && m.dim != cur_dim && g_sync_jmob_wire.len > 0 {
            java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jmob_wire);
            g_sync_jmob_wire.clear();
        }
        cur_dim = m.dim;
        has_cur_dim = true;
        sync_mob_entry(bsrv, has_bedrock, m);
    }
    mobs.has_new_mobs = false;
    if has_cur_dim && g_sync_jmob_wire.len > 0 {
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jmob_wire);
    }
}

// Legacy 3-argument wrapper retained for existing callers/tests without player::Manager.
// Bedrock packets are filtered via m.dim; Java broadcasts to all Play connections.
fn sync_mobs(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    mobs: mob::Store&,
) {
    let has_bedrock = bsrv.peers.len > 0;
    g_sync_jmob_wire.clear();
    for &m in mobs.mobs {
        sync_mob_entry(bsrv, has_bedrock, m);
    }
    mobs.has_new_mobs = false;
    if g_sync_jmob_wire.len > 0 {
        java_proto::broadcast_play(jsrv, g_sync_jmob_wire);
    }
}

// Drain mobs.pending_sounds each tick and broadcast distance-culled mob sounds to Java and Bedrock.
fn publish_mob_sounds(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    mobs: mob::Store&,
    pmgr: player::Manager&,
) -> i32 {
    if mobs.pending_sounds.len == 0 { return 0; }
    let has_bedrock = bsrv.peers.len > 0 && bsrv.udp_fd >= 0;
    var sent: i32 = 0;
    for &ev in mobs.pending_sounds {
        if ev.sound_id.len == 0 { continue; }
        if !xpen_pos_finite(ev.x, ev.y, ev.z) || !is_finite(ev.volume) || !is_finite(ev.pitch) {
            continue;
        }
        let radius = if ev.volume > 1.0 { ev.volume * 16.0 } else { 16.0 };
        let radius_sq = radius * radius;
        if !is_finite(radius_sq) { continue; }
        var mob_cat: i32 = sound::SOUND_CAT_HOSTILE;
        var mob_dim: i32 = ev.dim;
        for &m in mobs.mobs {
            if m.entity_id == ev.mob_id {
                let def = mob::def_by_id(m.species);
                mob_cat = if def.hostile { sound::SOUND_CAT_HOSTILE } else { sound::SOUND_CAT_NEUTRAL };
                mob_dim = m.dim;
                break;
            }
        }
        let jcat: i32 = match ev.kind {
            Shoot => sound::SOUND_CAT_HOSTILE,
            Fuse => sound::SOUND_CAT_HOSTILE,
            _ => mob_cat,
        };
        g_sync_jsound.clear();
        java_packets::encode_sound(g_sync_jsound, ev.sound_id, jcat, ev.x, ev.y, ev.z, ev.volume, ev.pitch, random_seed() as! i64);
        var ci: i64 = 0;
        while ci < jsrv.conns.len {
            let c .= jsrv.conns[ci];
            if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.player_idx >= 0 && c.player_idx < pmgr.players.len {
                let viewer .= pmgr.players[c.player_idx];
                if viewer.dim == mob_dim {
                    let dx = viewer.x - ev.x;
                    let dy = viewer.y - ev.y;
                    let dz = viewer.z - ev.z;
                    if dx * dx + dy * dy + dz * dz < radius_sq {
                        java_proto::send_conn(c, g_sync_jsound);
                    }
                }
            }
            ci++;
        }
        if has_bedrock {
            let btype: const u8[:] = match ev.kind {
                Shoot => "bow",
                Hurt => "hurt",
                Death => "death",
                Fuse => "mob.warning",
                _ => "ambient",
            };
            g_sync_bsound_pkt.clear();
            bedrock_packets::encode_level_sound_event(
                g_sync_bsound_pkt,
                btype,
                ev.x as f32,
                ev.y as f32,
                ev.z as f32,
                -1,
                if ev.mob_type.len > 0 { ev.mob_type } else { "minecraft:zombie" },
                ev.mob_id,
            );
            for pi in bsrv.peers.len {
                let peer .= bsrv.peers[pi];
                if !peer.active || !peer.spawned || peer.port <= 0 || peer.player_idx < 0 || peer.player_idx >= pmgr.players.len { continue; }
                let viewer .= pmgr.players[peer.player_idx];
                if viewer.dim != mob_dim || peer.current_dim != mob_dim { continue; }
                let dx = viewer.x - ev.x;
                let dy = viewer.y - ev.y;
                let dz = viewer.z - ev.z;
                if dx * dx + dy * dy + dz * dz < radius_sq {
                    bedrock_proto::send_reliable(bsrv, pi, g_sync_bsound_pkt);
                }
            }
        }
        sent++;
    }
    mobs.pending_sounds.clear();
    return sent;
}

fn sync_new_primed_tnt_entry(
    bsrv:  bedrock_proto::Server&,
    t:     combat_sim::PrimedTnt&,
    t_dim: i32,
) {
    if !xpen_pos_finite(t.x, t.y, t.z) { return; }
    let vx = xpen_finite_f64(t.vx);
    let vy = xpen_finite_f64(t.vy);
    let vz = xpen_finite_f64(t.vz);
    // 1. Ignition fuse sound (entity.tnt.primed on Java, random.fuse + ignite on Bedrock)
    java_packets::encode_sound(g_sync_jtnt_new_wire, "minecraft:entity.tnt.primed", JAVA_SOUND_CAT_BLOCKS, t.x, t.y, t.z, 1.0, 1.0, 0);
    // 2. Java AddEntity (minecraft:tnt) + SetEntityData (fuse_ticks) + SetEntityMotion
    java_packets::encode_spawn_tnt(g_sync_jtnt_new_wire, t.id, t.x, t.y, t.z, t.fuse_ticks);
    java_packets::encode_set_entity_motion(g_sync_jtnt_new_wire, t.id, vx, vy, vz);

    // 3. Bedrock AddActor (minecraft:tnt, IGNITED + FuseTime) + ignition sound
    if bsrv.peers.len > 0 {
        g_sync_btnt_pkt.clear();
        bedrock_packets::encode_add_actor_tnt(
            g_sync_btnt_pkt,
            t.id,
            t.x as f32,
            (t.y + BEDROCK_TNT_Y_OFFSET) as f32,
            t.z as f32,
            t.fuse_ticks,
        );
        bedrock_proto::broadcast_game_packet_dim(bsrv, t_dim, g_sync_btnt_pkt);

        g_sync_btnt_pkt.clear();
        bedrock_packets::encode_play_sound(g_sync_btnt_pkt, "random.fuse", t.x as f32, t.y as f32, t.z as f32, 1.0, 1.0);
        bedrock_proto::broadcast_game_packet_dim(bsrv, t_dim, g_sync_btnt_pkt);
    }

    t.spawned_net = true;
}

// Broadcast newly primed TNT entities (ignition sound + AddEntity/AddActor + fuse metadata + pop velocity)
// BEFORE their first physics tick, filtered by each TNT's authoritative dimension (`t.dim`).
fn sync_new_primed_tnt_dim(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    pmgr:      player::Manager&,
    tnt_store: combat_sim::PrimedTntStore&,
) {
    g_sync_jtnt_new_wire.clear();
    var has_cur_dim: bool = false;
    var cur_dim:     i32  = 0;
    for &t in tnt_store.items {
        if !t.alive || t.spawned_net { continue; }
        let t_dim = t.dim;
        if has_cur_dim && t_dim != cur_dim && g_sync_jtnt_new_wire.len > 0 {
            java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jtnt_new_wire);
            g_sync_jtnt_new_wire.clear();
        }
        cur_dim = t_dim;
        has_cur_dim = true;
        sync_new_primed_tnt_entry(bsrv, t, t_dim);
    }
    if has_cur_dim && g_sync_jtnt_new_wire.len > 0 {
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jtnt_new_wire);
    }
}

// Legacy 3-argument wrapper retained for existing callers/tests without player::Manager.
fn sync_new_primed_tnt(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    tnt_store: combat_sim::PrimedTntStore&,
) {
    g_sync_jtnt_new_wire.clear();
    for &t in tnt_store.items {
        if !t.alive || t.spawned_net { continue; }
        sync_new_primed_tnt_entry(bsrv, t, t.dim);
    }
    if g_sync_jtnt_new_wire.len > 0 {
        java_proto::broadcast_play(jsrv, g_sync_jtnt_new_wire);
    }
}

fn sync_primed_tnt_entry(
    bsrv:  bedrock_proto::Server&,
    t:     combat_sim::PrimedTnt&,
    t_dim: i32,
    tick:  u64,
) {
    if t.alive {
        if !t.spawned_net || !xpen_pos_finite(t.x, t.y, t.z) { return; }
        let vx = xpen_finite_f64(t.vx);
        let vy = xpen_finite_f64(t.vy);
        let vz = xpen_finite_f64(t.vz);
        // Java: position sync + velocity + periodic fuse metadata sync
        java_packets::encode_entity_position_sync(g_sync_jtnt_wire, t.id, t.x, t.y, t.z, 0.0, 0.0, t.on_ground);
        java_packets::encode_set_entity_motion(g_sync_jtnt_wire, t.id, vx, vy, vz);
        if t.fuse_ticks <= TNT_FUSE_SYNC_THRESHOLD || (t.fuse_ticks % TNT_FUSE_SYNC_INTERVAL) == 0 {
            java_packets::encode_tnt_fuse_meta(g_sync_jtnt_wire, t.id, t.fuse_ticks);
        }
        // Bedrock: 20Hz MoveActorDelta (ticks=1) + SetActorData (FuseTime) for smooth flash animation
        if bsrv.peers.len > 0 {
            g_sync_btnt_pkt.clear();
            bedrock_packets::encode_move_actor_delta_pos(
                g_sync_btnt_pkt,
                t.id as! u64,
                t.x as f32,
                (t.y + BEDROCK_TNT_Y_OFFSET) as f32,
                t.z as f32,
                t.on_ground,
                false,
                1,
            );
            bedrock_proto::broadcast_game_packet_dim(bsrv, t_dim, g_sync_btnt_pkt);
            g_sync_btnt_pkt.clear();
            bedrock_packets::encode_set_actor_data_tnt(g_sync_btnt_pkt, t.id as! u64, t.fuse_ticks, tick);
            bedrock_proto::broadcast_game_packet_dim(bsrv, t_dim, g_sync_btnt_pkt);
        }
    } else if t.spawned_net && !t.despawn_notified {
        java_packets::encode_remove_entity(g_sync_jtnt_wire, t.id);
        if bsrv.peers.len > 0 {
            g_sync_btnt_pkt.clear();
            bedrock_packets::encode_remove_actor(g_sync_btnt_pkt, t.id);
            bedrock_proto::broadcast_game_packet_dim(bsrv, t_dim, g_sync_btnt_pkt);
        }
        t.despawn_notified = true;
    }
}

// Synchronize active Primed TNT 20Hz motion, fuse countdown metadata, and detonation despawn
// across both Java 26.3 and Bedrock 26.66, filtered by each TNT's dimension.
fn sync_primed_tnt_dim(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    pmgr:      player::Manager&,
    tnt_store: combat_sim::PrimedTntStore&,
    tick:      u64,
) {
    sync_new_primed_tnt_dim(jsrv, bsrv, pmgr, tnt_store);
    g_sync_jtnt_wire.clear();
    var has_cur_dim: bool = false;
    var cur_dim:     i32  = 0;
    for &t in tnt_store.items {
        if !t.alive && (!t.spawned_net || t.despawn_notified) { continue; }
        let t_dim = t.dim;
        if has_cur_dim && t_dim != cur_dim && g_sync_jtnt_wire.len > 0 {
            java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jtnt_wire);
            g_sync_jtnt_wire.clear();
        }
        cur_dim = t_dim;
        has_cur_dim = true;
        sync_primed_tnt_entry(bsrv, t, t_dim, tick);
    }
    if has_cur_dim && g_sync_jtnt_wire.len > 0 {
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jtnt_wire);
    }
    combat_sim::compact_primed_tnt(tnt_store);
}

// Legacy 4-argument wrapper retained for existing callers/tests without player::Manager.
fn sync_primed_tnt(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    tnt_store: combat_sim::PrimedTntStore&,
    tick:      u64,
) {
    sync_new_primed_tnt(jsrv, bsrv, tnt_store);
    g_sync_jtnt_wire.clear();
    for &t in tnt_store.items {
        if !t.alive && (!t.spawned_net || t.despawn_notified) { continue; }
        sync_primed_tnt_entry(bsrv, t, t.dim, tick);
    }
    if g_sync_jtnt_wire.len > 0 {
        java_proto::broadcast_play(jsrv, g_sync_jtnt_wire);
    }
    combat_sim::compact_primed_tnt(tnt_store);
}

// Dimension-filtered explosion visuals & sound for BOTH editions.
fn broadcast_tnt_explosion_dim(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    pmgr:   player::Manager&,
    dim:    i32,
    x:      f64,
    y:      f64,
    z:      f64,
    radius: f32,
) {
    if !xpen_pos_finite(x, y, z) { return; }
    let safe_radius: f32 = if is_finite(radius) && radius >= 0.0 { radius } else { 0.0 };
    g_exp_jpkt.clear();
    java_packets::encode_explode(g_exp_jpkt, x, y, z, safe_radius);
    java_proto::broadcast_play_dim(jsrv, pmgr, dim, g_exp_jpkt);

    if bsrv.peers.len > 0 {
        let bdim_i32, _ = bedrock_proto::world_dim_to_bedrock_dim(dim);
        g_exp_bpkt.clear();
        bedrock_packets::encode_spawn_particle_effect(
            g_exp_bpkt,
            bdim_i32 as u8,
            -1,
            x as f32,
            y as f32,
            z as f32,
            "minecraft:huge_explosion_emitter",
        );
        bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_exp_bpkt);

        g_exp_bpkt.clear();
        bedrock_packets::encode_level_sound_event(
            g_exp_bpkt,
            "explode",
            x as f32,
            y as f32,
            z as f32,
            -1,
            "",
            -1,
        );
        bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_exp_bpkt);

        g_exp_bpkt.clear();
        bedrock_packets::encode_play_sound(g_exp_bpkt, "random.explode", x as f32, y as f32, z as f32, 4.0, 0.7);
        bedrock_proto::broadcast_game_packet_dim(bsrv, dim, g_exp_bpkt);
    }
}

// Broadcast full explosion visuals & sound to BOTH editions:
// - Java: Explode packet (center, radius, particle 29=explosion_emitter, sound minecraft:entity.generic.explode)
// - Bedrock: SpawnParticleEffect (minecraft:huge_explosion_emitter) + LevelSoundEvent ("explode") + PlaySound ("random.explode")
fn broadcast_tnt_explosion(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    x:      f64,
    y:      f64,
    z:      f64,
    radius: f32,
) {
    if !xpen_pos_finite(x, y, z) { return; }
    let safe_radius: f32 = if is_finite(radius) && radius >= 0.0 { radius } else { 0.0 };
    g_exp_jpkt.clear();
    java_packets::encode_explode(g_exp_jpkt, x, y, z, safe_radius);
    java_proto::broadcast_play(jsrv, g_exp_jpkt);

    if bsrv.peers.len > 0 {
        g_exp_bpkt.clear();
        bedrock_packets::encode_spawn_particle_effect(
            g_exp_bpkt,
            0,
            -1,
            x as f32,
            y as f32,
            z as f32,
            "minecraft:huge_explosion_emitter",
        );
        bedrock_proto::broadcast_game_packet(bsrv, g_exp_bpkt);

        g_exp_bpkt.clear();
        bedrock_packets::encode_level_sound_event(
            g_exp_bpkt,
            "explode",
            x as f32,
            y as f32,
            z as f32,
            -1,
            "",
            -1,
        );
        bedrock_proto::broadcast_game_packet(bsrv, g_exp_bpkt);

        g_exp_bpkt.clear();
        bedrock_packets::encode_play_sound(g_exp_bpkt, "random.explode", x as f32, y as f32, z as f32, 4.0, 0.7);
        bedrock_proto::broadcast_game_packet(bsrv, g_exp_bpkt);
    }
}

fn sync_new_minecart_entry(
    bsrv:  bedrock_proto::Server&,
    jwire: u8[>..]&,
    m:     minecart::Minecart&,
) {
    if !xpen_pos_finite(m.x, m.y, m.z) || !is_finite(m.yaw) || !is_finite(m.pitch) {
        return;
    }
    java_packets::encode_spawn_minecart(jwire, m);
    if bsrv.peers.len > 0 {
        g_sync_bminecart_pkt.clear();
        bedrock_packets::encode_add_actor_minecart(
            g_sync_bminecart_pkt,
            m.id,
            minecart::kind_to_actor_id(m.kind),
            m.x as f32,
            m.y as f32,
            m.z as f32,
            m.yaw,
        );
        bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bminecart_pkt);
    }
    m.spawned_net = true;
}

// Broadcast newly placed minecarts (Java AddEntity + Bedrock AddActor) immediately, filtered by m.dim.
fn sync_new_minecarts_dim(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    pmgr:  player::Manager&,
    store: minecart::Store&,
) {
    g_sync_jminecart_new_wire.clear();
    var has_cur_dim: bool = false;
    var cur_dim:     i32  = 0;
    for &m in store.items {
        if !m.alive || m.spawned_net { continue; }
        if has_cur_dim && m.dim != cur_dim && g_sync_jminecart_new_wire.len > 0 {
            java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jminecart_new_wire);
            g_sync_jminecart_new_wire.clear();
        }
        cur_dim = m.dim;
        has_cur_dim = true;
        sync_new_minecart_entry(bsrv, g_sync_jminecart_new_wire, m);
    }
    if has_cur_dim && g_sync_jminecart_new_wire.len > 0 {
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jminecart_new_wire);
    }
}

// Legacy 3-argument wrapper retained for existing callers/tests without player::Manager.
fn sync_new_minecarts(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    store: minecart::Store&,
) {
    g_sync_jminecart_new_wire.clear();
    for &m in store.items {
        if !m.alive || m.spawned_net { continue; }
        sync_new_minecart_entry(bsrv, g_sync_jminecart_new_wire, m);
    }
    if g_sync_jminecart_new_wire.len > 0 {
        java_proto::broadcast_play(jsrv, g_sync_jminecart_new_wire);
    }
}

fn sync_minecart_entry(
    bsrv:  bedrock_proto::Server&,
    jwire: u8[>..]&,
    m:     minecart::Minecart&,
) {
    if m.alive {
        if !m.spawned_net { return; }
        if m.rider_dirty {
            if bsrv.peers.len > 0 && m.rider_entity_id > 0 && m.last_rider_entity_id > 0 && m.last_rider_entity_id != m.rider_entity_id {
                g_sync_bminecart_pkt.clear();
                bedrock_packets::encode_set_actor_link(g_sync_bminecart_pkt, m.id, m.last_rider_entity_id, BEDROCK_ACTOR_LINK_REMOVE);
                bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bminecart_pkt);
            }
            g_sync_bminecart_pkt.clear();
            if m.rider_entity_id > 0 {
                encode_vehicle_link_crossplay(jwire, g_sync_bminecart_pkt, m.id, m.rider_entity_id, true);
            } else if m.last_rider_entity_id > 0 {
                encode_vehicle_link_crossplay(jwire, g_sync_bminecart_pkt, m.id, m.last_rider_entity_id, false);
            }
            if bsrv.peers.len > 0 && g_sync_bminecart_pkt.len > 0 {
                bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bminecart_pkt);
            }
            m.last_rider_entity_id = m.rider_entity_id;
            m.rider_dirty = false;
        }
        if m.moved_this_tick && xpen_pos_finite(m.x, m.y, m.z) {
            let safe_yaw = xpen_finite_f32(m.yaw);
            let safe_pitch = xpen_finite_f32(m.pitch);
            let vx = xpen_finite_f64(m.vx);
            let vy = xpen_finite_f64(m.vy);
            let vz = xpen_finite_f64(m.vz);
            java_packets::encode_entity_position_sync(jwire, m.id, m.x, m.y, m.z, safe_yaw, safe_pitch, m.on_ground);
            java_packets::encode_set_entity_motion(jwire, m.id, vx, vy, vz);
            if bsrv.peers.len > 0 {
                g_sync_bminecart_pkt.clear();
                bedrock_packets::encode_move_actor_absolute_rot(
                    g_sync_bminecart_pkt,
                    m.id as! u64,
                    m.x as f32,
                    m.y as f32,
                    m.z as f32,
                    safe_pitch,
                    safe_yaw,
                    safe_yaw,
                    m.on_ground,
                );
                bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bminecart_pkt);
            }
        }
    } else if m.spawned_net && !m.despawn_notified {
        if m.last_rider_entity_id > 0 {
            java_packets::encode_set_passengers(jwire, m.id, 0);
            if bsrv.peers.len > 0 {
                g_sync_bminecart_pkt.clear();
                bedrock_packets::encode_set_actor_link(g_sync_bminecart_pkt, m.id, m.last_rider_entity_id, BEDROCK_ACTOR_LINK_REMOVE);
                bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bminecart_pkt);
            }
            m.last_rider_entity_id = -1;
        }
        java_packets::encode_remove_entity(jwire, m.id);
        if bsrv.peers.len > 0 {
            g_sync_bminecart_pkt.clear();
            bedrock_packets::encode_remove_actor(g_sync_bminecart_pkt, m.id);
            bedrock_proto::broadcast_game_packet_dim(bsrv, m.dim, g_sync_bminecart_pkt);
        }
        m.despawn_notified = true;
    }
}

// Synchronize active minecart movement, passenger links (mount/dismount), and despawn across
// Java & Bedrock, filtered by each minecart's dimension.
fn sync_minecarts_dim(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    pmgr:  player::Manager&,
    store: minecart::Store&,
) {
    sync_new_minecarts_dim(jsrv, bsrv, pmgr, store);
    g_sync_jminecart_wire.clear();
    var has_cur_dim: bool = false;
    var cur_dim:     i32  = 0;
    for &m in store.items {
        if !m.alive && (!m.spawned_net || m.despawn_notified) { continue; }
        if has_cur_dim && m.dim != cur_dim && g_sync_jminecart_wire.len > 0 {
            java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jminecart_wire);
            g_sync_jminecart_wire.clear();
        }
        cur_dim = m.dim;
        has_cur_dim = true;
        sync_minecart_entry(bsrv, g_sync_jminecart_wire, m);
    }
    if has_cur_dim && g_sync_jminecart_wire.len > 0 {
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jminecart_wire);
    }
    minecart::compact(store);
}

// Legacy 3-argument wrapper retained for existing callers/tests without player::Manager.
fn sync_minecarts(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    store: minecart::Store&,
) {
    sync_new_minecarts(jsrv, bsrv, store);
    g_sync_jminecart_wire.clear();
    for &m in store.items {
        sync_minecart_entry(bsrv, g_sync_jminecart_wire, m);
    }
    if g_sync_jminecart_wire.len > 0 {
        java_proto::broadcast_play(jsrv, g_sync_jminecart_wire);
    }
    minecart::compact(store);
}
