// Cross-edition mob, item drop, XP orb, mob effect, and mob sound synchronization.
namespace crossplay;

import std;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import entity.drops;
import gameplay.experience;
import entity.player;
import entity.mob;
import entity.sound;

// Bedrock MoveActorDelta/MoveActorAbsolute position item entities at their AABB center (feet_y + 0.125),
// whereas AddItemActor uses feet_y (matches Dragonfly/PocketMine ItemEntity NetworkOffset).
const BEDROCK_ITEM_Y_OFFSET: f64 = 0.125;

fn ensure_mc_prefix(name: const u8[:], out: u8[>..]&) {
    if name.len >= 10 && name[0..10] == "minecraft:" {
        out.append(name);
    } else {
        format(out, "minecraft:", name);
    }
}

fn broadcast_mob_effect(
    jsrv:      java_proto::Server&,
    entity_id: i32,
    effect_id: i32,
    amplifier: i32,
    duration:  i32,
    flags:     u8,
) {
    var jpkt: u8[>..] = [];
    java_packets::encode_update_mob_effect(jpkt, entity_id, effect_id, amplifier, duration, flags);
    java_proto::broadcast_play(jsrv, jpkt);
}

// Synchronize live mobs (spawn, teleport/head rotation, metadata transitions, despawn).
fn sync_mobs(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    mobs: mob::Store&,
) {
    var jmob_wire: u8[>..] = [];
    for &m in mobs.mobs {
        if m.alive {
            if !m.spawned_net {
                java_packets::encode_spawn_mob(jmob_wire, m);
                var btype: u8[>..] = [];
                ensure_mc_prefix(mob::def_by_id(m.species).name, btype);
                let on_fire = m.fire_ticks > 0;
                let ignited = m.fuse_progress > 0;
                var bsp: u8[>..] = [];
                bedrock_packets::encode_add_actor_mob(
                    bsp,
                    m.entity_id,
                    btype,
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
                );
                bedrock_proto::broadcast_game_packet(bsrv, bsp);
                m.last_on_fire_net = on_fire;
                m.last_ignited_net = ignited;
                m.spawned_net = true;
            } else {
                java_packets::encode_entity_position_sync(jmob_wire, m.entity_id, m.x, m.y, m.z, m.yaw, m.head_pitch, m.on_ground);
                java_packets::encode_rotate_head(jmob_wire, m.entity_id, m.head_yaw);
                var bmv: u8[>..] = [];
                bedrock_packets::encode_move_actor_absolute_rot(
                    bmv,
                    m.entity_id as! u64,
                    m.x as f32,
                    m.y as f32,
                    m.z as f32,
                    m.head_pitch,
                    m.yaw,
                    m.head_yaw,
                    m.on_ground,
                );
                bedrock_proto::broadcast_game_packet(bsrv, bmv);
                let on_fire = m.fire_ticks > 0;
                let ignited = m.fuse_progress > 0;
                if on_fire != m.last_on_fire_net || ignited != m.last_ignited_net {
                    var btype: u8[>..] = [];
                    ensure_mc_prefix(mob::def_by_id(m.species).name, btype);
                    var bmd: u8[>..] = [];
                    bedrock_packets::encode_set_actor_data_mob(
                        bmd,
                        m.entity_id as! u64,
                        btype,
                        m.baby,
                        m.size,
                        on_fire,
                        ignited,
                        m.ai_tick as! u64,
                    );
                    bedrock_proto::broadcast_game_packet(bsrv, bmd);
                    m.last_on_fire_net = on_fire;
                    m.last_ignited_net = ignited;
                }
            }
        } else if m.spawned_net && !m.despawn_notified {
            java_packets::encode_remove_entity(jmob_wire, m.entity_id);
            var brem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(brem, m.entity_id);
            bedrock_proto::broadcast_game_packet(bsrv, brem);
            m.despawn_notified = true;
        }
    }
    if jmob_wire.len > 0 {
        java_proto::broadcast_play(jsrv, jmob_wire);
    }
}

// Broadcast newly created item drops BEFORE the first physics tick so Bedrock clients
// receive AddItemActor at the exact break origin and immediately begin smooth 1-tick
// MoveActorDelta interpolation on the same tick (0ms initial stall).
fn sync_new_drops(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    drop_store: drops::Store&,
) {
    var jdrop_wire: u8[>..] = [];
    for &d in drop_store.items {
        if !d.alive || d.spawned_net { continue; }
        java_packets::encode_spawn_item_entity(jdrop_wire, d.id as i32, d.x, d.y, d.z, d.stack);
        java_packets::encode_set_entity_motion(jdrop_wire, d.id as i32, d.vx, d.vy, d.vz);
        var bdrop: u8[>..] = [];
        // Zero AddItemActor velocity on Bedrock so client-side linear extrapolation never fights
        // server-authoritative 20Hz MoveActorDelta (ticks=1) interpolation.
        bedrock_packets::encode_add_item_actor(
            bdrop,
            d.id,
            d.stack.item_id,
            d.stack.count,
            d.x as f32,
            d.y as f32,
            d.z as f32,
            0.0,
            0.0,
            0.0,
        );
        bedrock_proto::broadcast_game_packet(bsrv, bdrop);
        d.spawned_net = true;
        d.last_sync_ground = d.on_ground;
        d.settled_synced = false;
    }
    if jdrop_wire.len > 0 {
        java_proto::broadcast_play(jsrv, jdrop_wire);
    }
}

// Synchronize item drops (automatic player pickup with TakeItemEntity/TakeItemActor,
// immediate 20Hz spawn, Bedrock server-driven smooth 1-tick MoveActorDelta interpolation,
// and despawn) plus XP orb pickup across both editions.
fn sync_drops(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    drop_store: drops::Store&,
    pmgr:       player::Manager&,
) {
    // 1. Automatic drop & XP orb pickup FIRST so a drop claimed on this tick never gets
    //    a stale MoveActorDelta broadcast before TakeItemActor (prevents Bedrock ghost drops).
    var jdrop_wire: u8[>..] = [];
    for &p in pmgr.players {
        if !p.online || !p.alive { continue; }
        let drop_id, picked, ok = drops::try_pickup_with_id(drop_store, p.x, p.y, p.z);
        if ok {
            if player::give_item(p, picked) {
                java_packets::encode_take_item_entity(jdrop_wire, drop_id as i32, p.entity_id, picked.count);
                var btake: u8[>..] = [];
                bedrock_packets::encode_take_item_actor(btake, drop_id as! u64, p.entity_id as! u64);
                bedrock_proto::broadcast_game_packet(bsrv, btake);
                // Immediately remove the actor on Bedrock so no unpickable ghost item lingers (1:1 drops.go:210-234).
                var brem_pick: u8[>..] = [];
                bedrock_packets::encode_remove_actor(brem_pick, drop_id);
                bedrock_proto::broadcast_game_packet(bsrv, brem_pick);
                match p.edition {
                    Java => { java_proto::sync_player_hotbar(jsrv, p.entity_id, p); },
                    Bedrock => { bedrock_proto::sync_player_inventory(bsrv, p.entity_id, p); },
                }
            } else {
                // Inventory full: re-spawn drop at player feet
                let _ = drops::spawn(drop_store, p.x, p.y, p.z, picked);
            }
        }
        let xp_got = drops::tick_orbs_for_player(drop_store, p.x, p.y, p.z);
        if xp_got > 0 {
            p.xp_state = experience::add_points(p.xp_state, xp_got);
        }
    }

    // 2. Item Drops:
    //    - Java clients run local 60-144 FPS ballistic gravity from SpawnEntity + SetEntityMotion,
    //      so Java only syncs on spawn, fall-off-ground, and final ground settle (no mid-air snap stutter).
    //    - Bedrock clients do NOT simulate client-side gravity for AddItemActor; Bedrock receives
    //      20Hz Protocol 2225 MoveActorDelta (0x6F, Ticks=1) updates while airborne/moving so the
    //      client interpolates each 50ms segment smoothly without freezing or snapping.
    for &d in drop_store.items {
        if d.alive {
            if !d.spawned_net {
                java_packets::encode_spawn_item_entity(jdrop_wire, d.id as i32, d.x, d.y, d.z, d.stack);
                java_packets::encode_set_entity_motion(jdrop_wire, d.id as i32, d.vx, d.vy, d.vz);
                var bdrop: u8[>..] = [];
                bedrock_packets::encode_add_item_actor(
                    bdrop,
                    d.id,
                    d.stack.item_id,
                    d.stack.count,
                    d.x as f32,
                    d.y as f32,
                    d.z as f32,
                    0.0,
                    0.0,
                    0.0,
                );
                bedrock_proto::broadcast_game_packet(bsrv, bdrop);
                d.spawned_net = true;
                d.last_sync_ground = d.on_ground;
                d.settled_synced = false;
            } else {
                let fell_off_ground = !d.on_ground && d.settled_synced;
                if fell_off_ground {
                    d.settled_synced = false;
                    java_packets::encode_set_entity_motion(jdrop_wire, d.id as i32, d.vx, d.vy, d.vz);
                }
                let speed_sq = d.vx * d.vx + d.vy * d.vy + d.vz * d.vz;
                let settled = d.on_ground && !d.settled_synced && speed_sq <= 0.0001;
                d.last_sync_ground = d.on_ground;
                if settled {
                    d.settled_synced = true;
                    java_packets::encode_entity_position_sync(jdrop_wire, d.id as i32, d.x, d.y, d.z, 0.0, 0.0, true);
                    java_packets::encode_set_entity_motion(jdrop_wire, d.id as i32, 0.0, 0.0, 0.0);
                    var bmv: u8[>..] = [];
                    bedrock_packets::encode_move_actor_delta_pos(
                        bmv,
                        d.id as! u64,
                        d.x as f32,
                        (d.y + BEDROCK_ITEM_Y_OFFSET) as f32,
                        d.z as f32,
                        true,
                        false,
                        1,
                    );
                    bedrock_proto::broadcast_game_packet(bsrv, bmv);
                    var bstop: u8[>..] = [];
                    bedrock_packets::encode_set_actor_motion(bstop, d.id as! u64, 0.0, 0.0, 0.0, 0);
                    bedrock_proto::broadcast_game_packet(bsrv, bstop);
                } else if !d.settled_synced {
                    var bmv_air: u8[>..] = [];
                    bedrock_packets::encode_move_actor_delta_pos(
                        bmv_air,
                        d.id as! u64,
                        d.x as f32,
                        (d.y + BEDROCK_ITEM_Y_OFFSET) as f32,
                        d.z as f32,
                        d.on_ground,
                        false,
                        1,
                    );
                    bedrock_proto::broadcast_game_packet(bsrv, bmv_air);
                }
            }
        } else if d.spawned_net && !d.despawn_notified {
            java_packets::encode_remove_entity(jdrop_wire, d.id as i32);
            var brem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(brem, d.id);
            bedrock_proto::broadcast_game_packet(bsrv, brem);
            d.despawn_notified = true;
        }
    }

    if jdrop_wire.len > 0 {
        java_proto::broadcast_play(jsrv, jdrop_wire);
    }
}

// Synchronize live mobs, item drops, and XP orbs across editions.
fn sync_mobs_and_drops(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
    pmgr:       player::Manager&,
) {
    sync_mobs(jsrv, bsrv, mobs);
    sync_drops(jsrv, bsrv, drop_store, pmgr);
}

// 1:1 port of Go internal/java/server/sound.go & internal/bedrock/server/sound.go:
// drains mobs.pending_sounds each tick and broadcasts spatial mob sounds to both Java and Bedrock.
fn publish_mob_sounds(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    mobs: mob::Store&,
) -> i32 {
    if mobs.pending_sounds.len == 0 { return 0; }
    var jsound: u8[>..] = [];
    var sent:   i32     = 0;
    for ev in mobs.pending_sounds {
        if ev.sound_id.len == 0 { continue; }
        let jcat: i32 = match ev.kind {
            Ambient => 8, // AMBIENT
            Hurt => 0, // MASTER
            Death => 0, // MASTER
            Shoot => 5, // HOSTILE
            Fuse => 5, // HOSTILE
            _ => 5,
        };
        java_packets::encode_sound(jsound, ev.sound_id, jcat, ev.x, ev.y, ev.z, ev.volume, ev.pitch, 0);
        // Bedrock Protocol 2225 LevelSoundEvent string identifiers
        let btype: const u8[:] = match ev.kind {
            Shoot => "bow",
            Hurt => "hurt",
            Death => "death",
            Fuse => "mob.warning",
            _ => "ambient",
        };
        var bpkt: u8[>..] = [];
        bedrock_packets::encode_level_sound_event(
            bpkt,
            btype,
            ev.x as f32,
            ev.y as f32,
            ev.z as f32,
            -1,
            if ev.mob_type.len > 0 { ev.mob_type } else { "minecraft:zombie" },
            ev.mob_id,
        );
        bedrock_proto::broadcast_game_packet(bsrv, bpkt);
        sent++;
    }
    if jsound.len > 0 {
        java_proto::broadcast_play(jsrv, jsound);
    }
    mobs.pending_sounds.clear();
    return sent;
}
