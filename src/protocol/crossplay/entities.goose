// Cross-edition mob, mob sound, primed TNT, explosion, and minecart synchronization.
namespace crossplay;

import std;
import math;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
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

var g_sync_jmob_wire:     u8[>..] = [];
var g_sync_bmob_type:     u8[>..] = [];
var g_sync_bmob_pkt:      u8[>..] = [];
var g_sync_jsound:        u8[>..] = [];
var g_sync_bsound_pkt:    u8[>..] = [];
var g_sync_jtnt_new_wire: u8[>..] = [];
var g_sync_jtnt_wire:     u8[>..] = [];
var g_sync_btnt_pkt:      u8[>..] = [];

// Synchronize live mobs (spawn, teleport/head rotation, metadata transitions, despawn).
fn sync_mobs(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    mobs: mob::Store&,
) {
    let has_bedrock = bsrv.peers.len > 0;
    g_sync_jmob_wire.clear();
    for &m in mobs.mobs {
        if m.alive {
            if !m.spawned_net {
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
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bmob_pkt);
                }
                m.last_on_fire_net = on_fire;
                m.last_ignited_net = ignited;
                m.last_angry_net = angry;
                m.last_health_net = m.health;
                m.last_sync_x = m.x;
                m.last_sync_y = m.y;
                m.last_sync_z = m.z;
                m.last_sync_yaw = m.yaw;
                m.last_sync_head_yaw = m.head_yaw;
                m.last_sync_pitch = m.head_pitch;
                m.last_sync_ground = m.on_ground;
                m.spawned_net = true;
            } else {
                let dx = m.x - m.last_sync_x;
                let dy = m.y - m.last_sync_y;
                let dz = m.z - m.last_sync_z;
                let pos_changed = abs(dx) > 0.0005 || abs(dy) > 0.0005 || abs(dz) > 0.0005 || m.on_ground != m.last_sync_ground;
                let rot_changed = java_packets::deg_to_angle(m.yaw) != java_packets::deg_to_angle(m.last_sync_yaw)
                    || java_packets::deg_to_angle(m.head_pitch) != java_packets::deg_to_angle(m.last_sync_pitch);
                let head_changed = java_packets::deg_to_angle(m.head_yaw) != java_packets::deg_to_angle(m.last_sync_head_yaw);
                if pos_changed {
                    if abs(dx) < 7.9 && abs(dy) < 7.9 && abs(dz) < 7.9 {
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
                    } else {
                        java_packets::encode_entity_position_sync(g_sync_jmob_wire, m.entity_id, m.x, m.y, m.z, m.yaw, m.head_pitch, m.on_ground);
                        m.last_sync_yaw = m.yaw;
                        m.last_sync_pitch = m.head_pitch;
                    }
                    m.last_sync_x = m.x;
                    m.last_sync_y = m.y;
                    m.last_sync_z = m.z;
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
                if has_bedrock && (pos_changed || rot_changed || head_changed) {
                    g_sync_bmob_pkt.clear();
                    bedrock_packets::encode_move_actor_absolute_rot(
                        g_sync_bmob_pkt,
                        m.entity_id as! u64,
                        m.x as f32,
                        m.y as f32,
                        m.z as f32,
                        m.head_pitch,
                        m.yaw,
                        m.head_yaw,
                        m.on_ground,
                    );
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bmob_pkt);
                }
                let on_fire = m.fire_ticks > 0;
                let ignited = m.fuse_progress > 0;
                let angry = mob::is_mob_angry(m);
                if on_fire != m.last_on_fire_net || ignited != m.last_ignited_net || angry != m.last_angry_net {
                    if on_fire != m.last_on_fire_net || ignited != m.last_ignited_net {
                        java_packets::encode_mob_metadata(g_sync_jmob_wire, m);
                        m.last_health_net = m.health;
                    }
                    if m.species == mob::MOB_WOLF && angry != m.last_angry_net {
                        java_packets::encode_wolf_anger_metadata(g_sync_jmob_wire, m.entity_id, angry);
                    }
                    if has_bedrock {
                        g_sync_bmob_type.clear();
                        ensure_mc_prefix(mob::def_by_id(m.species).name, g_sync_bmob_type);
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
                        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bmob_pkt);
                    }
                    m.last_on_fire_net = on_fire;
                    m.last_ignited_net = ignited;
                    m.last_angry_net = angry;
                }
                if m.is_living && m.health != m.last_health_net {
                    java_packets::encode_mob_health_metadata(g_sync_jmob_wire, m.entity_id, m.health);
                    m.last_health_net = m.health;
                }
            }
        } else if m.spawned_net && !m.despawn_notified {
            if m.death_anim_ticks > 0 {
                if !m.death_notified {
                    java_packets::encode_mob_health_metadata(g_sync_jmob_wire, m.entity_id, 0.0);
                    java_packets::encode_entity_event(g_sync_jmob_wire, m.entity_id, java_packets::ENTITY_EVENT_DEATH);
                    if has_bedrock {
                        g_sync_bmob_pkt.clear();
                        bedrock_packets::encode_actor_event(g_sync_bmob_pkt, m.entity_id as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
                        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bmob_pkt);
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
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bmob_pkt);
                }
                m.despawn_notified = true;
            }
        }
    }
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
        let radius = if ev.volume > 1.0 { (ev.volume as f64) * 16.0 } else { 16.0 };
        let radius_sq = radius * radius;
        var mob_cat: i32 = sound::SOUND_CAT_HOSTILE;
        for &m in mobs.mobs {
            if m.entity_id == ev.mob_id {
                let def = mob::def_by_id(m.species);
                mob_cat = if def.hostile { sound::SOUND_CAT_HOSTILE } else { sound::SOUND_CAT_NEUTRAL };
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
        java_proto::broadcast_play_nearby(jsrv, pmgr, -1, ev.x, ev.y, ev.z, radius_sq, g_sync_jsound);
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

// Broadcast newly primed TNT entities (ignition sound + AddEntity/AddActor + fuse metadata + pop velocity)
// BEFORE their first physics tick so both Java and Bedrock immediately render the primed TNT & fuse flash.
fn sync_new_primed_tnt(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    tnt_store: combat_sim::PrimedTntStore&,
) {
    g_sync_jtnt_new_wire.clear();
    for &t in tnt_store.items {
        if !t.alive || t.spawned_net { continue; }
        // 1. Ignition fuse sound (entity.tnt.primed on Java, random.fuse + ignite on Bedrock)
        java_packets::encode_sound(g_sync_jtnt_new_wire, "minecraft:entity.tnt.primed", JAVA_SOUND_CAT_BLOCKS, t.x, t.y, t.z, 1.0, 1.0, 0);
        // 2. Java AddEntity (minecraft:tnt) + SetEntityData (fuse_ticks) + SetEntityMotion
        java_packets::encode_spawn_tnt(g_sync_jtnt_new_wire, t.id, t.x, t.y, t.z, t.fuse_ticks);
        java_packets::encode_set_entity_motion(g_sync_jtnt_new_wire, t.id, t.vx, t.vy, t.vz);

        // 3. Bedrock AddActor (minecraft:tnt, IGNITED + FuseTime) + ignition sound
        g_sync_btnt_pkt.clear();
        bedrock_packets::encode_add_actor_tnt(
            g_sync_btnt_pkt,
            t.id,
            t.x as f32,
            (t.y + BEDROCK_TNT_Y_OFFSET) as f32,
            t.z as f32,
            t.fuse_ticks,
        );
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_btnt_pkt);

        g_sync_btnt_pkt.clear();
        bedrock_packets::encode_play_sound(g_sync_btnt_pkt, "random.fuse", t.x as f32, t.y as f32, t.z as f32, 1.0, 1.0);
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_btnt_pkt);

        t.spawned_net = true;
    }
    if g_sync_jtnt_new_wire.len > 0 {
        java_proto::broadcast_play(jsrv, g_sync_jtnt_new_wire);
    }
}

// Synchronize active Primed TNT 20Hz motion, fuse countdown metadata, and detonation despawn
// across both Java 26.3 and Bedrock 26.66.
fn sync_primed_tnt(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    tnt_store: combat_sim::PrimedTntStore&,
    tick:      u64,
) {
    sync_new_primed_tnt(jsrv, bsrv, tnt_store);
    g_sync_jtnt_wire.clear();
    for &t in tnt_store.items {
        if t.alive {
            // Java: position sync + velocity + periodic fuse metadata sync
            java_packets::encode_entity_position_sync(g_sync_jtnt_wire, t.id, t.x, t.y, t.z, 0.0, 0.0, t.on_ground);
            java_packets::encode_set_entity_motion(g_sync_jtnt_wire, t.id, t.vx, t.vy, t.vz);
            if t.fuse_ticks <= TNT_FUSE_SYNC_THRESHOLD || (t.fuse_ticks % TNT_FUSE_SYNC_INTERVAL) == 0 {
                java_packets::encode_tnt_fuse_meta(g_sync_jtnt_wire, t.id, t.fuse_ticks);
            }
            // Bedrock: 20Hz MoveActorDelta (ticks=1) + SetActorData (FuseTime) for smooth flash animation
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
            bedrock_proto::broadcast_game_packet(bsrv, g_sync_btnt_pkt);
            g_sync_btnt_pkt.clear();
            bedrock_packets::encode_set_actor_data_tnt(g_sync_btnt_pkt, t.id as! u64, t.fuse_ticks, tick);
            bedrock_proto::broadcast_game_packet(bsrv, g_sync_btnt_pkt);
        } else if t.spawned_net && !t.despawn_notified {
            java_packets::encode_remove_entity(g_sync_jtnt_wire, t.id);
            g_sync_btnt_pkt.clear();
            bedrock_packets::encode_remove_actor(g_sync_btnt_pkt, t.id);
            bedrock_proto::broadcast_game_packet(bsrv, g_sync_btnt_pkt);
            t.despawn_notified = true;
        }
    }
    if g_sync_jtnt_wire.len > 0 {
        java_proto::broadcast_play(jsrv, g_sync_jtnt_wire);
    }
    combat_sim::compact_primed_tnt(tnt_store);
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
    var jpkt: u8[>..] = [];
    java_packets::encode_explode(jpkt, x, y, z, radius);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpart: u8[>..] = [];
    bedrock_packets::encode_spawn_particle_effect(
        bpart,
        0,
        -1,
        x as f32,
        y as f32,
        z as f32,
        "minecraft:huge_explosion_emitter",
    );
    bedrock_proto::broadcast_game_packet(bsrv, bpart);

    var bsnd: u8[>..] = [];
    bedrock_packets::encode_level_sound_event(
        bsnd,
        "explode",
        x as f32,
        y as f32,
        z as f32,
        -1,
        "",
        -1,
    );
    bedrock_proto::broadcast_game_packet(bsrv, bsnd);

    var bplay: u8[>..] = [];
    bedrock_packets::encode_play_sound(bplay, "random.explode", x as f32, y as f32, z as f32, 4.0, 0.7);
    bedrock_proto::broadcast_game_packet(bsrv, bplay);
}

// Broadcast newly placed minecarts (Java AddEntity + Bedrock AddActor) immediately.
fn sync_new_minecarts(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    store: minecart::Store&,
) {
    var jwire: u8[>..] = [];
    for &m in store.items {
        if !m.alive || m.spawned_net { continue; }
        java_packets::encode_spawn_minecart(jwire, m);
        var bsp: u8[>..] = [];
        bedrock_packets::encode_add_actor_minecart(
            bsp,
            m.id,
            minecart::kind_to_actor_id(m.kind),
            m.x as f32,
            m.y as f32,
            m.z as f32,
            m.yaw,
        );
        bedrock_proto::broadcast_game_packet(bsrv, bsp);
        m.spawned_net = true;
    }
    if jwire.len > 0 {
        java_proto::broadcast_play(jsrv, jwire);
    }
}

// Synchronize active minecart movement, passenger links (mount/dismount), and despawn across Java & Bedrock.
fn sync_minecarts(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    store: minecart::Store&,
) {
    sync_new_minecarts(jsrv, bsrv, store);
    var jwire: u8[>..] = [];
    for &m in store.items {
        if m.alive {
            if m.rider_dirty {
                var blnk: u8[>..] = [];
                if m.rider_entity_id > 0 {
                    encode_vehicle_link_crossplay(jwire, blnk, m.id, m.rider_entity_id, true);
                } else {
                    encode_vehicle_link_crossplay(jwire, blnk, m.id, m.last_rider_entity_id, false);
                }
                if blnk.len > 0 {
                    bedrock_proto::broadcast_game_packet(bsrv, blnk);
                }
                m.last_rider_entity_id = m.rider_entity_id;
                m.rider_dirty = false;
            }
            if m.moved_this_tick {
                java_packets::encode_entity_position_sync(jwire, m.id, m.x, m.y, m.z, m.yaw, m.pitch, m.on_ground);
                java_packets::encode_set_entity_motion(jwire, m.id, m.vx, m.vy, m.vz);
                var bmv: u8[>..] = [];
                bedrock_packets::encode_move_actor_absolute_rot(
                    bmv,
                    m.id as! u64,
                    m.x as f32,
                    m.y as f32,
                    m.z as f32,
                    m.pitch,
                    m.yaw,
                    m.yaw,
                    m.on_ground,
                );
                bedrock_proto::broadcast_game_packet(bsrv, bmv);
            }
        } else if m.spawned_net && !m.despawn_notified {
            if m.last_rider_entity_id > 0 {
                java_packets::encode_set_passengers(jwire, m.id, 0);
                var blnk: u8[>..] = [];
                bedrock_packets::encode_set_actor_link(blnk, m.id, m.last_rider_entity_id, BEDROCK_ACTOR_LINK_REMOVE);
                bedrock_proto::broadcast_game_packet(bsrv, blnk);
                m.last_rider_entity_id = -1;
            }
            java_packets::encode_remove_entity(jwire, m.id);
            var brem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(brem, m.id);
            bedrock_proto::broadcast_game_packet(bsrv, brem);
            m.despawn_notified = true;
        }
    }
    if jwire.len > 0 {
        java_proto::broadcast_play(jsrv, jwire);
    }
    minecart::compact(store);
}
