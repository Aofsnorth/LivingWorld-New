// Cross-edition item drop and XP orb synchronization (spawn, pickup, 20Hz motion, despawn).
namespace crossplay;

import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.crossplay.common;
import entity.drops;
import entity.player;
import gameplay.experience;

// Bedrock MoveActorDelta/MoveActorAbsolute position item entities at their AABB center (feet_y + 0.125),
// whereas AddItemActor uses feet_y (matches Dragonfly/PocketMine ItemEntity NetworkOffset).
const BEDROCK_ITEM_Y_OFFSET: f64 = 0.125;
const DROP_SETTLED_SPEED_SQ: f64 = 0.0001;
const DROP_MOVED_SQ_EPS:     f64 = 0.000001;
const DROP_FULL_RETRY_TICKS: i32 = 10;
const PLAYER_MAIN_INV_SLOTS: i64 = 36;

// Reusable scratch buffers for zero-allocation drop sync across ticks.
var g_jdrop_wire: u8[>..] = [];
var g_bdrop_pkt:  u8[>..] = [];

// Broadcast newly created item drops immediately (O(1) no-op when none pending) so both
// Java (AddEntity + SetEntityData + SetEntityMotion) and Bedrock (AddItemActor) receive
// the drop at its exact origin on the very tick it spawns with zero perceived latency.
fn sync_new_drops(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    drop_store: drops::Store&,
) {
    if !drop_store.has_new_drops { return; }
    let has_java = has_active_java(jsrv);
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
            bedrock_proto::broadcast_game_packet_dim(bsrv, d.dim, g_bdrop_pkt);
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

// Dimension-scoped sibling of sync_new_drops: flushes Java wire packets per dimension so
// simultaneous drops across dimensions never coalesce into a single broadcast.
fn sync_new_drops_dim(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if !drop_store.has_new_drops { return; }
    let has_java = has_active_java(jsrv);
    let has_bedrock = has_bedrock_spawned(bsrv);
    if !has_java && !has_bedrock { return; }

    g_jdrop_wire.clear();
    var cur_dim: i32 = 0;
    for &d in drop_store.items {
        if !d.alive || d.spawned_net { continue; }
        if has_java {
            if g_jdrop_wire.len > 0 && d.dim != cur_dim {
                java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_jdrop_wire);
                g_jdrop_wire.clear();
            }
            cur_dim = d.dim;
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
            bedrock_proto::broadcast_game_packet_dim(bsrv, d.dim, g_bdrop_pkt);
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
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_jdrop_wire);
        g_jdrop_wire.clear();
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
    let has_java = has_active_java(jsrv);
    let has_bedrock = has_bedrock_spawned(bsrv);

    // 1. Automatic drop & XP orb pickup FIRST so a drop claimed on this tick never gets
    //    a stale MoveActorDelta broadcast before TakeItemActor (prevents Bedrock ghost drops).
    g_jdrop_wire.clear();
    for &p in pmgr.players {
        if !p.online || !p.alive { continue; }
        let pidx = drops::find_pickup_index_dim(drop_store, p.dim, p.x, p.y, p.z);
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
                for si in PLAYER_MAIN_INV_SLOTS {
                    before_ids[si] = p.inventory[si].item_id;
                    before_cnt[si] = p.inventory[si].count;
                    before_dmg[si] = p.inventory[si].durability;
                }
            }
            let sel_slot = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot as i64 } else { 0 };
            let before_held = p.inventory[sel_slot];
            if player::give_item(p, picked) {
                drops::claim_drop_at(drop_store, pidx);
                if has_java {
                    // Vanilla Java order: TakeItemEntity + RemoveEntities FIRST, then SetContainerSlot
                    // and SetEquipment, so the pickup particle & ground entity removal never lag behind
                    // the inventory slot update.
                    java_packets::encode_take_item_entity(g_jdrop_wire, drop_id as i32, p.entity_id, picked.count);
                    java_packets::encode_remove_entity(g_jdrop_wire, drop_id as i32);
                    java_proto::broadcast_play_dim(jsrv, pmgr, p.dim, g_jdrop_wire);
                    g_jdrop_wire.clear();
                }
                if has_bedrock {
                    g_bdrop_pkt.clear();
                    bedrock_packets::encode_take_item_actor(g_bdrop_pkt, drop_id as! u64, p.entity_id as! u64);
                    bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_bdrop_pkt);
                    // Immediately remove the actor on Bedrock so no unpickable ghost item lingers.
                    g_bdrop_pkt.clear();
                    bedrock_packets::encode_remove_actor(g_bdrop_pkt, drop_id);
                    bedrock_proto::broadcast_game_packet_dim(bsrv, p.dim, g_bdrop_pkt);
                }
                match p.edition {
                    Java => {
                        java_proto::sync_player_hotbar(jsrv, p.entity_id, p);
                        let after_held = p.inventory[sel_slot];
                        if after_held.item_id != before_held.item_id || after_held.count != before_held.count || after_held.durability != before_held.durability {
                            java_packets::encode_set_equipment(g_jdrop_wire, p.entity_id, 0, after_held);
                            java_proto::broadcast_play_dim(jsrv, pmgr, p.dim, g_jdrop_wire);
                            g_jdrop_wire.clear();
                        }
                    },
                    Bedrock => {
                        for si in PLAYER_MAIN_INV_SLOTS {
                            let st = p.inventory[si];
                            if st.item_id != before_ids[si] || st.count != before_cnt[si] || st.durability != before_dmg[si] {
                                bedrock_proto::sync_player_inventory_slot(bsrv, p.entity_id, si, p);
                            }
                        }
                    },
                }
            } else {
                // Inventory full: keep existing drop alive with a short retry cooldown (no ghost re-spawn).
                drop_store.items[pidx].pickup_delay = DROP_FULL_RETRY_TICKS;
            }
        }
        let xp_got = drops::tick_orbs_for_player_dim(drop_store, p.dim, p.x, p.y, p.z);
        if xp_got > 0 {
            p.xp_state = experience::add_points(p.xp_state, xp_got);
            match p.edition {
                Java => {
                    var jxp: u8[>..] = [];
                    java_packets::encode_set_experience(jxp, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
                    for &c in jsrv.conns {
                        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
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
    var cur_dim: i32 = 0;
    for &d in drop_store.items {
        if d.alive {
            if !d.spawned_net {
                if has_java {
                    if g_jdrop_wire.len > 0 && d.dim != cur_dim {
                        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_jdrop_wire);
                        g_jdrop_wire.clear();
                    }
                    cur_dim = d.dim;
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
                    bedrock_proto::broadcast_game_packet_dim(bsrv, d.dim, g_bdrop_pkt);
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
                        if g_jdrop_wire.len > 0 && d.dim != cur_dim {
                            java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_jdrop_wire);
                            g_jdrop_wire.clear();
                        }
                        cur_dim = d.dim;
                        java_packets::encode_set_entity_motion(g_jdrop_wire, d.id as i32, d.vx, d.vy, d.vz);
                    }
                }
                if d.settled_synced {
                    // Sleeping on-ground drop: skip all redundant motion/position network broadcasts.
                    continue;
                }
                let speed_sq = d.vx * d.vx + d.vy * d.vy + d.vz * d.vz;
                let settled = d.on_ground && speed_sq <= DROP_SETTLED_SPEED_SQ;
                if settled {
                    d.settled_synced = true;
                    d.last_sync_ground = true;
                    d.last_sync_x = d.x;
                    d.last_sync_y = d.y;
                    d.last_sync_z = d.z;
                    if has_java {
                        if g_jdrop_wire.len > 0 && d.dim != cur_dim {
                            java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_jdrop_wire);
                            g_jdrop_wire.clear();
                        }
                        cur_dim = d.dim;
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
                        bedrock_proto::broadcast_game_packet_dim(bsrv, d.dim, g_bdrop_pkt);
                        g_bdrop_pkt.clear();
                        bedrock_packets::encode_set_actor_motion(g_bdrop_pkt, d.id as! u64, 0.0, 0.0, 0.0, 0);
                        bedrock_proto::broadcast_game_packet_dim(bsrv, d.dim, g_bdrop_pkt);
                    }
                } else {
                    let dx = d.x - d.last_sync_x;
                    let dy = d.y - d.last_sync_y;
                    let dz = d.z - d.last_sync_z;
                    let moved_sq = dx * dx + dy * dy + dz * dz;
                    let ground_changed = d.on_ground != d.last_sync_ground;
                    if has_bedrock && (moved_sq > DROP_MOVED_SQ_EPS || ground_changed) {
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
                        bedrock_proto::broadcast_game_packet_dim(bsrv, d.dim, g_bdrop_pkt);
                        d.last_sync_x = d.x;
                        d.last_sync_y = d.y;
                        d.last_sync_z = d.z;
                        d.last_sync_ground = d.on_ground;
                    }
                }
            }
        } else if d.spawned_net && !d.despawn_notified {
            if has_java {
                if g_jdrop_wire.len > 0 && d.dim != cur_dim {
                    java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_jdrop_wire);
                    g_jdrop_wire.clear();
                }
                cur_dim = d.dim;
                java_packets::encode_remove_entity(g_jdrop_wire, d.id as i32);
            }
            if has_bedrock {
                g_bdrop_pkt.clear();
                bedrock_packets::encode_remove_actor(g_bdrop_pkt, d.id);
                bedrock_proto::broadcast_game_packet_dim(bsrv, d.dim, g_bdrop_pkt);
            }
            d.despawn_notified = true;
        }
    }
    drop_store.has_new_drops = false;

    if g_jdrop_wire.len > 0 {
        java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_jdrop_wire);
        g_jdrop_wire.clear();
    }
}
