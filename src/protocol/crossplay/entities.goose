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
import entity.combat_sim;
import entity.vehicle.minecart;

// Bedrock MoveActorDelta/MoveActorAbsolute position item entities at their AABB center (feet_y + 0.125),
// whereas AddItemActor uses feet_y (matches Dragonfly/PocketMine ItemEntity NetworkOffset).
const BEDROCK_ITEM_Y_OFFSET: f64 = 0.125;
// Bedrock Primed TNT entity uses center_y = feet_y + 0.49 (matching 0.98x0.98x0.98 hitbox).
const BEDROCK_TNT_Y_OFFSET: f64 = 0.49;

fn ensure_mc_prefix(name: const u8[:], out: u8[>..]&) {
    if name.len >= 10 && name[0..10] == "minecraft:" {
        out.append(name);
    } else {
        format(out, "minecraft:", name);
    }
}

// Map Java 26.3 0-based mob_effect registry ID to Bedrock 26.66 1-based MobEffect ID, or 0 if unsupported.
fn java_effect_to_bedrock(java_id: i32) -> i32 {
    if java_id < 0 { return 0; }
    if java_id <= 22 { return java_id + 1; } // speed(0)->1 .. saturation(22)->23
    if java_id == 24 { return 24; }          // levitation
    if java_id == 27 { return 27; }          // slow_falling
    if java_id == 28 { return 26; }          // conduit_power
    if java_id == 30 { return 28; }          // bad_omen
    if java_id == 31 { return 29; }          // hero_of_the_village
    if java_id == 32 { return 30; }          // darkness
    return 0;                                // glowing(23), luck(25), unluck(26), dolphins_grace(29), etc.
}

// Encode symmetric Java UpdateMobEffect + Bedrock MobEffect(Add=1) packets.
fn encode_mob_effect_crossplay(
    jout:           u8[>..]&,
    bout:           u8[>..]&,
    entity_id:      i32,
    java_effect_id: i32,
    amplifier:      i32,
    duration_ticks: i32,
    flags:          u8,
    tick:           u64,
) {
    java_packets::encode_update_mob_effect(jout, entity_id, java_effect_id, amplifier, duration_ticks, flags);
    let beff = java_effect_to_bedrock(java_effect_id);
    if beff > 0 {
        let particles = (flags & 0x02) != 0;
        bedrock_packets::encode_mob_effect(bout, entity_id as! u64, 1, beff, amplifier, particles, duration_ticks, tick);
    }
}

// Encode symmetric Java RemoveMobEffect + Bedrock MobEffect(Remove=3) packets.
fn encode_remove_mob_effect_crossplay(
    jout:           u8[>..]&,
    bout:           u8[>..]&,
    entity_id:      i32,
    java_effect_id: i32,
    tick:           u64,
) {
    java_packets::encode_remove_mob_effect(jout, entity_id, java_effect_id);
    let beff = java_effect_to_bedrock(java_effect_id);
    if beff > 0 {
        bedrock_packets::encode_mob_effect(bout, entity_id as! u64, 3, beff, 0, false, 0, tick);
    }
}

// Encode symmetric Java SetEntityMotion + Bedrock SetActorMotion (0x28) packets.
fn encode_entity_motion_crossplay(
    jout:      u8[>..]&,
    bout:      u8[>..]&,
    entity_id: i32,
    vx:        f64,
    vy:        f64,
    vz:        f64,
    tick:      u64,
) {
    java_packets::encode_set_entity_motion(jout, entity_id, vx, vy, vz);
    bedrock_packets::encode_set_actor_motion(bout, entity_id as! u64, vx as f32, vy as f32, vz as f32, tick);
}

// Encode symmetric Java SetPassengers + Bedrock SetActorLink (0x29) mount/dismount packets.
fn encode_vehicle_link_crossplay(
    jout:       u8[>..]&,
    bout:       u8[>..]&,
    vehicle_id: i32,
    rider_id:   i32,
    mounted:    bool,
) {
    if mounted {
        java_packets::encode_set_passengers(jout, vehicle_id, rider_id);
        bedrock_packets::encode_set_actor_link(bout, vehicle_id, rider_id, 1);
    } else {
        java_packets::encode_set_passengers(jout, vehicle_id, 0);
        if rider_id > 0 {
            bedrock_packets::encode_set_actor_link(bout, vehicle_id, rider_id, 0);
        }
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

fn broadcast_mob_effect_crossplay(
    jsrv:           java_proto::Server&,
    bsrv:           bedrock_proto::Server&,
    entity_id:      i32,
    java_effect_id: i32,
    amplifier:      i32,
    duration_ticks: i32,
    flags:          u8,
    tick:           u64,
) {
    var jpkt: u8[>..] = [];
    var bpkt: u8[>..] = [];
    encode_mob_effect_crossplay(jpkt, bpkt, entity_id, java_effect_id, amplifier, duration_ticks, flags, tick);
    if jpkt.len > 0 { java_proto::broadcast_play(jsrv, jpkt); }
    if bpkt.len > 0 { bedrock_proto::broadcast_game_packet(bsrv, bpkt); }
}

fn broadcast_remove_mob_effect_crossplay(
    jsrv:           java_proto::Server&,
    bsrv:           bedrock_proto::Server&,
    entity_id:      i32,
    java_effect_id: i32,
    tick:           u64,
) {
    var jpkt: u8[>..] = [];
    var bpkt: u8[>..] = [];
    encode_remove_mob_effect_crossplay(jpkt, bpkt, entity_id, java_effect_id, tick);
    if jpkt.len > 0 { java_proto::broadcast_play(jsrv, jpkt); }
    if bpkt.len > 0 { bedrock_proto::broadcast_game_packet(bsrv, bpkt); }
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
                let on_fire = m.fire_ticks > 0;
                let ignited = m.fuse_progress > 0;
                let angry = mob::is_mob_angry(m);
                if m.species == mob::MOB_WOLF && angry {
                    java_packets::encode_wolf_anger_metadata(jmob_wire, m.entity_id, true);
                }
                var btype: u8[>..] = [];
                ensure_mc_prefix(mob::def_by_id(m.species).name, btype);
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
                    angry,
                );
                bedrock_proto::broadcast_game_packet(bsrv, bsp);
                m.last_on_fire_net = on_fire;
                m.last_ignited_net = ignited;
                m.last_angry_net = angry;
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
                let angry = mob::is_mob_angry(m);
                if on_fire != m.last_on_fire_net || ignited != m.last_ignited_net || angry != m.last_angry_net {
                    if on_fire != m.last_on_fire_net || ignited != m.last_ignited_net {
                        java_packets::encode_mob_metadata(jmob_wire, m);
                    }
                    if m.species == mob::MOB_WOLF && angry != m.last_angry_net {
                        java_packets::encode_wolf_anger_metadata(jmob_wire, m.entity_id, angry);
                    }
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
                        angry,
                    );
                    bedrock_proto::broadcast_game_packet(bsrv, bmd);
                    m.last_on_fire_net = on_fire;
                    m.last_ignited_net = ignited;
                    m.last_angry_net = angry;
                }
            }
        } else if m.spawned_net && !m.despawn_notified {
            if m.death_anim_ticks > 0 {
                if !m.death_notified {
                    java_packets::encode_mob_health_metadata(jmob_wire, m.entity_id, 0.0);
                    java_packets::encode_entity_event(jmob_wire, m.entity_id, java_packets::ENTITY_EVENT_DEATH);
                    var bdie: u8[>..] = [];
                    bedrock_packets::encode_actor_event(bdie, m.entity_id as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
                    bedrock_proto::broadcast_game_packet(bsrv, bdie);
                    m.death_notified = true;
                }
            } else {
                if m.death_notified {
                    java_packets::encode_entity_event(jmob_wire, m.entity_id, java_packets::ENTITY_EVENT_DEATH_POOF);
                }
                java_packets::encode_remove_entity(jmob_wire, m.entity_id);
                var brem: u8[>..] = [];
                bedrock_packets::encode_remove_actor(brem, m.entity_id);
                bedrock_proto::broadcast_game_packet(bsrv, brem);
                m.despawn_notified = true;
            }
        }
    }
    if jmob_wire.len > 0 {
        java_proto::broadcast_play(jsrv, jmob_wire);
    }
}

// Reusable scratch buffers for zero-allocation drop sync across ticks.
var g_jdrop_wire: u8[>..] = [];
var g_bdrop_pkt:  u8[>..] = [];

fn has_java_play(jsrv: java_proto::Server&) -> bool {
    for &c in jsrv.conns {
        if c.fd >= 0 {
            match c.state {
                Play => { return true; },
                _ => {},
            }
        }
    }
    return false;
}

fn has_bedrock_spawned(bsrv: bedrock_proto::Server&) -> bool {
    if bsrv.udp_fd < 0 { return false; }
    for &peer in bsrv.peers {
        if peer.active && peer.spawned && peer.port > 0 {
            return true;
        }
    }
    return false;
}

// Broadcast newly created item drops immediately (O(1) no-op when none pending) so both
// Java (AddEntity + SetEntityData + SetEntityMotion) and Bedrock (AddItemActor) receive
// the drop at its exact origin on the very tick it spawns with zero perceived latency.
fn sync_new_drops(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    drop_store: drops::Store&,
) {
    if !drop_store.has_new_drops { return; }
    let has_java = has_java_play(jsrv);
    let has_bedrock = has_bedrock_spawned(bsrv);
    if !has_java && !has_bedrock { return; }

    g_jdrop_wire.clear();
    for &d in drop_store.items {
        if !d.alive || d.spawned_net { continue; }
        if has_java {
            java_packets::encode_spawn_item_entity(g_jdrop_wire, d.id as i32, d.x, d.y, d.z, d.stack);
            java_packets::encode_set_entity_motion(g_jdrop_wire, d.id as i32, d.vx, d.vy, d.vz);
        }
        if has_bedrock {
            g_bdrop_pkt.clear();
            // Zero AddItemActor velocity on Bedrock so client-side linear extrapolation never fights
            // server-authoritative 20Hz MoveActorDelta (ticks=1) interpolation.
            bedrock_packets::encode_add_item_actor(
                g_bdrop_pkt,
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
            bedrock_proto::broadcast_game_packet(bsrv, g_bdrop_pkt);
        }
        d.spawned_net = true;
        d.last_sync_ground = d.on_ground;
        d.settled_synced = false;
        d.last_sync_x = d.x;
        d.last_sync_y = d.y;
        d.last_sync_z = d.z;
    }
    drop_store.has_new_drops = false;
    if g_jdrop_wire.len > 0 {
        java_proto::broadcast_play(jsrv, g_jdrop_wire);
    }
}

// Synchronize item drops (automatic player pickup with TakeItemEntity/TakeItemActor,
// immediate 20Hz spawn, Bedrock server-driven smooth 1-tick MoveActorDelta interpolation,
// sleeping/stationary motion suppression, and despawn) plus XP orb pickup across both editions.
fn sync_drops(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    drop_store: drops::Store&,
    pmgr:       player::Manager&,
) {
    let has_java = has_java_play(jsrv);
    let has_bedrock = has_bedrock_spawned(bsrv);

    // 1. Automatic drop & XP orb pickup FIRST so a drop claimed on this tick never gets
    //    a stale MoveActorDelta broadcast before TakeItemActor (prevents Bedrock ghost drops).
    g_jdrop_wire.clear();
    for &p in pmgr.players {
        if !p.online || !p.alive { continue; }
        let pidx = drops::find_pickup_index(drop_store, p.x, p.y, p.z);
        if pidx >= 0 {
            let drop_id = drop_store.items[pidx].id;
            let picked = drop_store.items[pidx].stack;
            var before_ids: u16[36] = [0; 36];
            var before_cnt: u8[36]  = [0; 36];
            var before_dmg: i16[36] = [0; 36];
            let is_bedrock_picker = match p.edition {
                Bedrock => true,
                _ => false,
            };
            if is_bedrock_picker {
                for si in 36 {
                    before_ids[si] = p.inventory[si].item_id;
                    before_cnt[si] = p.inventory[si].count;
                    before_dmg[si] = p.inventory[si].durability;
                }
            }
            if player::give_item(p, picked) {
                drops::claim_drop_at(drop_store, pidx);
                if has_java {
                    java_packets::encode_take_item_entity(g_jdrop_wire, drop_id as i32, p.entity_id, picked.count);
                }
                if has_bedrock {
                    g_bdrop_pkt.clear();
                    bedrock_packets::encode_take_item_actor(g_bdrop_pkt, drop_id as! u64, p.entity_id as! u64);
                    bedrock_proto::broadcast_game_packet(bsrv, g_bdrop_pkt);
                    // Immediately remove the actor on Bedrock so no unpickable ghost item lingers.
                    g_bdrop_pkt.clear();
                    bedrock_packets::encode_remove_actor(g_bdrop_pkt, drop_id);
                    bedrock_proto::broadcast_game_packet(bsrv, g_bdrop_pkt);
                }
                match p.edition {
                    Java => { java_proto::sync_player_hotbar(jsrv, p.entity_id, p); },
                    Bedrock => {
                        for si in 36 {
                            let st = p.inventory[si];
                            if st.item_id != before_ids[si] || st.count != before_cnt[si] || st.durability != before_dmg[si] {
                                bedrock_proto::sync_player_inventory_slot(bsrv, p.entity_id, si, p);
                            }
                        }
                    },
                }
            } else {
                // Inventory full: keep existing drop alive with a short retry cooldown (no ghost re-spawn).
                drop_store.items[pidx].pickup_delay = 10;
            }
        }
        let xp_got = drops::tick_orbs_for_player(drop_store, p.x, p.y, p.z);
        if xp_got > 0 {
            p.xp_state = experience::add_points(p.xp_state, xp_got);
            match p.edition {
                Java => {
                    var jxp: u8[>..] = [];
                    java_packets::encode_set_experience(jxp, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
                    for &c in jsrv.conns {
                        if c.fd >= 0 && c.entity_id == p.entity_id {
                            java_proto::send_conn(c, jxp);
                            break;
                        }
                    }
                },
                Bedrock => {
                    g_bdrop_pkt.clear();
                    bedrock_packets::encode_update_xp_attributes(
                        g_bdrop_pkt,
                        p.entity_id as! u64,
                        p.xp_state.level,
                        p.xp_state.progress,
                        0,
                    );
                    bedrock_proto::sync_player_xp_packet(bsrv, p.entity_id, g_bdrop_pkt);
                },
            }
        }
    }

    if !has_java && !has_bedrock { return; }

    // 2. Item Drops:
    //    - Java clients run local 60-144 FPS ballistic gravity from SpawnEntity + SetEntityMotion,
    //      so Java only syncs on spawn, fall-off-ground, and final ground settle (no mid-air snap stutter).
    //    - Bedrock clients do NOT simulate client-side gravity for AddItemActor; Bedrock receives
    //      20Hz Protocol 2225 MoveActorDelta (0x6F, Ticks=1) updates while airborne/moving and skips
    //      redundant broadcasts for sleeping or stationary on-ground drops.
    for &d in drop_store.items {
        if d.alive {
            if !d.spawned_net {
                if has_java {
                    java_packets::encode_spawn_item_entity(g_jdrop_wire, d.id as i32, d.x, d.y, d.z, d.stack);
                    java_packets::encode_set_entity_motion(g_jdrop_wire, d.id as i32, d.vx, d.vy, d.vz);
                }
                if has_bedrock {
                    g_bdrop_pkt.clear();
                    bedrock_packets::encode_add_item_actor(
                        g_bdrop_pkt,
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
                    bedrock_proto::broadcast_game_packet(bsrv, g_bdrop_pkt);
                }
                d.spawned_net = true;
                d.last_sync_ground = d.on_ground;
                d.settled_synced = false;
                d.last_sync_x = d.x;
                d.last_sync_y = d.y;
                d.last_sync_z = d.z;
            } else {
                let fell_off_ground = !d.on_ground && d.settled_synced;
                if fell_off_ground {
                    d.settled_synced = false;
                    if has_java {
                        java_packets::encode_set_entity_motion(g_jdrop_wire, d.id as i32, d.vx, d.vy, d.vz);
                    }
                }
                if d.settled_synced {
                    // Sleeping on-ground drop: skip all redundant motion/position network broadcasts.
                    continue;
                }
                let speed_sq = d.vx * d.vx + d.vy * d.vy + d.vz * d.vz;
                let settled = d.on_ground && speed_sq <= 0.0001;
                if settled {
                    d.settled_synced = true;
                    d.last_sync_ground = true;
                    d.last_sync_x = d.x;
                    d.last_sync_y = d.y;
                    d.last_sync_z = d.z;
                    if has_java {
                        java_packets::encode_entity_position_sync(g_jdrop_wire, d.id as i32, d.x, d.y, d.z, 0.0, 0.0, true);
                        java_packets::encode_set_entity_motion(g_jdrop_wire, d.id as i32, 0.0, 0.0, 0.0);
                    }
                    if has_bedrock {
                        g_bdrop_pkt.clear();
                        bedrock_packets::encode_move_actor_delta_pos(
                            g_bdrop_pkt,
                            d.id as! u64,
                            d.x as f32,
                            (d.y + BEDROCK_ITEM_Y_OFFSET) as f32,
                            d.z as f32,
                            true,
                            false,
                            1,
                        );
                        bedrock_proto::broadcast_game_packet(bsrv, g_bdrop_pkt);
                        g_bdrop_pkt.clear();
                        bedrock_packets::encode_set_actor_motion(g_bdrop_pkt, d.id as! u64, 0.0, 0.0, 0.0, 0);
                        bedrock_proto::broadcast_game_packet(bsrv, g_bdrop_pkt);
                    }
                } else {
                    let dx = d.x - d.last_sync_x;
                    let dy = d.y - d.last_sync_y;
                    let dz = d.z - d.last_sync_z;
                    let moved_sq = dx * dx + dy * dy + dz * dz;
                    let ground_changed = d.on_ground != d.last_sync_ground;
                    if has_bedrock && (moved_sq > 0.000001 || ground_changed) {
                        g_bdrop_pkt.clear();
                        bedrock_packets::encode_move_actor_delta_pos(
                            g_bdrop_pkt,
                            d.id as! u64,
                            d.x as f32,
                            (d.y + BEDROCK_ITEM_Y_OFFSET) as f32,
                            d.z as f32,
                            d.on_ground,
                            false,
                            1,
                        );
                        bedrock_proto::broadcast_game_packet(bsrv, g_bdrop_pkt);
                        d.last_sync_x = d.x;
                        d.last_sync_y = d.y;
                        d.last_sync_z = d.z;
                        d.last_sync_ground = d.on_ground;
                    }
                }
            }
        } else if d.spawned_net && !d.despawn_notified {
            if has_java {
                java_packets::encode_remove_entity(g_jdrop_wire, d.id as i32);
            }
            if has_bedrock {
                g_bdrop_pkt.clear();
                bedrock_packets::encode_remove_actor(g_bdrop_pkt, d.id);
                bedrock_proto::broadcast_game_packet(bsrv, g_bdrop_pkt);
            }
            d.despawn_notified = true;
        }
    }
    drop_store.has_new_drops = false;

    if g_jdrop_wire.len > 0 {
        java_proto::broadcast_play(jsrv, g_jdrop_wire);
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
        var mob_cat: i32 = sound::SOUND_CAT_HOSTILE;
        for m in mobs.mobs {
            if m.entity_id == ev.mob_id {
                let def = mob::def_by_id(m.species);
                mob_cat = if def.hostile { sound::SOUND_CAT_HOSTILE } else { sound::SOUND_CAT_NEUTRAL };
                break;
            }
        }
        let jcat: i32 = match ev.kind {
            Ambient => mob_cat,
            Hurt => mob_cat,
            Death => mob_cat,
            Shoot => sound::SOUND_CAT_HOSTILE,
            Fuse => sound::SOUND_CAT_HOSTILE,
            _ => mob_cat,
        };
        java_packets::encode_sound(jsound, ev.sound_id, jcat, ev.x, ev.y, ev.z, ev.volume, ev.pitch, random_seed() as! i64);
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

// Broadcast newly primed TNT entities (ignition sound + AddEntity/AddActor + fuse metadata + pop velocity)
// BEFORE their first physics tick so both Java and Bedrock immediately render the primed TNT & fuse flash.
fn sync_new_primed_tnt(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    tnt_store: combat_sim::PrimedTntStore&,
) {
    var jwire: u8[>..] = [];
    for &t in tnt_store.items {
        if !t.alive || t.spawned_net { continue; }
        // 1. Ignition fuse sound (entity.tnt.primed on Java, random.fuse + ignite on Bedrock)
        java_packets::encode_sound(jwire, "minecraft:entity.tnt.primed", 4, t.x, t.y, t.z, 1.0, 1.0, 0);
        // 2. Java AddEntity (minecraft:tnt) + SetEntityData (fuse_ticks) + SetEntityMotion
        java_packets::encode_spawn_tnt(jwire, t.id, t.x, t.y, t.z, t.fuse_ticks);
        java_packets::encode_set_entity_motion(jwire, t.id, t.vx, t.vy, t.vz);

        // 3. Bedrock AddActor (minecraft:tnt, IGNITED + FuseTime) + ignition sound
        var bsp: u8[>..] = [];
        bedrock_packets::encode_add_actor_tnt(
            bsp,
            t.id,
            t.x as f32,
            (t.y + BEDROCK_TNT_Y_OFFSET) as f32,
            t.z as f32,
            t.fuse_ticks,
        );
        bedrock_proto::broadcast_game_packet(bsrv, bsp);

        var bsnd: u8[>..] = [];
        bedrock_packets::encode_play_sound(bsnd, "random.fuse", t.x as f32, t.y as f32, t.z as f32, 1.0, 1.0);
        bedrock_proto::broadcast_game_packet(bsrv, bsnd);

        t.spawned_net = true;
    }
    if jwire.len > 0 {
        java_proto::broadcast_play(jsrv, jwire);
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
    var jwire: u8[>..] = [];
    for &t in tnt_store.items {
        if t.alive {
            // Java: position sync + velocity + periodic fuse metadata sync
            java_packets::encode_entity_position_sync(jwire, t.id, t.x, t.y, t.z, 0.0, 0.0, t.on_ground);
            java_packets::encode_set_entity_motion(jwire, t.id, t.vx, t.vy, t.vz);
            if t.fuse_ticks <= 10 || (t.fuse_ticks % 5) == 0 {
                java_packets::encode_tnt_fuse_meta(jwire, t.id, t.fuse_ticks);
            }
            // Bedrock: 20Hz MoveActorDelta (ticks=1) + SetActorData (FuseTime) for smooth flash animation
            var bmv: u8[>..] = [];
            bedrock_packets::encode_move_actor_delta_pos(
                bmv,
                t.id as! u64,
                t.x as f32,
                (t.y + BEDROCK_TNT_Y_OFFSET) as f32,
                t.z as f32,
                t.on_ground,
                false,
                1,
            );
            bedrock_proto::broadcast_game_packet(bsrv, bmv);
            var bmd: u8[>..] = [];
            bedrock_packets::encode_set_actor_data_tnt(bmd, t.id as! u64, t.fuse_ticks, tick);
            bedrock_proto::broadcast_game_packet(bsrv, bmd);
        } else if t.spawned_net && !t.despawn_notified {
            java_packets::encode_remove_entity(jwire, t.id);
            var brem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(brem, t.id);
            bedrock_proto::broadcast_game_packet(bsrv, brem);
            t.despawn_notified = true;
        }
    }
    if jwire.len > 0 {
        java_proto::broadcast_play(jsrv, jwire);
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
                bedrock_packets::encode_set_actor_link(blnk, m.id, m.last_rider_entity_id, 0);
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
