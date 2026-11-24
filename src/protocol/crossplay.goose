// Cross-edition synchronization bridge: fans out block updates, chat, time,
// weather, and player movement natively across both Java TCP and Bedrock UDP/RakNet sessions.
namespace crossplay;

import std;
import core.version;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import gameplay.blocks;
import gameplay.drops;
import gameplay.container;
import entity.player;
import entity.mob;
import world.world;
import world.weather;

fn broadcast_block_change(
    jsrv:            java_proto::Server&,
    bsrv:            bedrock_proto::Server&,
    x:               i32,
    y:               i32,
    z:               i32,
    canonical_state: u16,
) {
    java_proto::broadcast_block_update(jsrv, x, y, z, canonical_state);
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_update_block(bpkt, x, y, z, canonical_state);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_chat(
    jsrv:    java_proto::Server&,
    bsrv:    bedrock_proto::Server&,
    sender:  const u8[:],
    message: const u8[:],
) {
    var line: u8[>..] = [];
    format(line, "<", sender, "> ", message);
    java_proto::broadcast_system_chat(jsrv, line);
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_text(bpkt, 0, "", line);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_time(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    world_age: i64,
    daytime:   i64,
    advance:   bool,
) {
    var jpkt: u8[>..] = [];
    java_packets::encode_update_time(jpkt, world_age, daytime, advance);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    bedrock_packets::encode_set_time(bpkt, daytime as i32);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

// Synchronize cross-edition player positions: Java clients see Bedrock players, Bedrock clients see Java players.
fn sync_player_positions(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) {
    for p in pmgr.players {
        if !p.online { continue; }
        match p.edition {
            Bedrock => {
                var jtp: u8[>..] = [];
                java_packets::encode_entity_teleport(jtp, p.entity_id, p.x, p.y, p.z, p.yaw, p.pitch, p.on_ground);
                java_proto::broadcast_play(jsrv, jtp);
            },
            Java => {
                var bmv: u8[>..] = [];
                bedrock_packets::encode_move_player(bmv, p.entity_id as! u64, p.x as f32, p.y as f32, p.z as f32, p.pitch, p.yaw, p.on_ground);
                bedrock_proto::broadcast_game_packet(bsrv, bmv);
            },
        }
    }
}

fn broadcast_weather(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    phase: weather::Phase,
) {
    var jpkt: u8[>..] = [];
    var bpkt: u8[>..] = [];
    match phase {
        Clear => {
            java_packets::encode_game_event(jpkt, 1, 0.0);
            java_packets::encode_game_event(jpkt, 7, 0.0);
            java_packets::encode_game_event(jpkt, 8, 0.0);
            bedrock_packets::encode_level_event(bpkt, 3003, 0.0, 0.0, 0.0, 0);
            bedrock_packets::encode_level_event(bpkt, 3004, 0.0, 0.0, 0.0, 0);
        },
        Rain => {
            java_packets::encode_game_event(jpkt, 2, 0.0);
            java_packets::encode_game_event(jpkt, 7, 1.0);
            java_packets::encode_game_event(jpkt, 8, 0.0);
            bedrock_packets::encode_level_event(bpkt, 3001, 0.0, 0.0, 0.0, 10000);
            bedrock_packets::encode_level_event(bpkt, 3004, 0.0, 0.0, 0.0, 0);
        },
        Thunder => {
            java_packets::encode_game_event(jpkt, 2, 0.0);
            java_packets::encode_game_event(jpkt, 7, 1.0);
            java_packets::encode_game_event(jpkt, 8, 1.0);
            bedrock_packets::encode_level_event(bpkt, 3001, 0.0, 0.0, 0.0, 10000);
            bedrock_packets::encode_level_event(bpkt, 3002, 0.0, 0.0, 0.0, 10000);
        },
    }
    java_proto::broadcast_play(jsrv, jpkt);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

// Drain pending Java <-> Bedrock block updates and chat lines so both editions stay in sync.
fn flush_cross_edition_events(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
) -> i32 {
    var relayed: i32 = 0;
    for b in jsrv.pending_blocks {
        var bpkt: u8[>..] = [];
        bedrock_packets::encode_update_block(bpkt, b.x, b.y, b.z, b.state);
        bedrock_proto::broadcast_game_packet(bsrv, bpkt);
        relayed++;
    }
    jsrv.pending_blocks.clear();

    for bb in bsrv.pending_blocks {
        var jpkt: u8[>..] = [];
        java_packets::encode_block_update(jpkt, bb.x, bb.y, bb.z, bb.state);
        java_proto::broadcast_play(jsrv, jpkt);
        relayed++;
    }
    bsrv.pending_blocks.clear();

    for jc in jsrv.pending_chats {
        var bpkt: u8[>..] = [];
        bedrock_packets::encode_text(bpkt, 0, "", jc.text);
        bedrock_proto::broadcast_game_packet(bsrv, bpkt);
        relayed++;
    }
    jsrv.pending_chats.clear();

    for bc in bsrv.pending_chats {
        java_proto::broadcast_system_chat(jsrv, bc.text);
        relayed++;
    }
    bsrv.pending_chats.clear();
    return relayed;
}

// Synchronize live mobs (spawn, teleport/head rotation, despawn) and item drops
// (spawn, automatic player pickup with TakeItemEntity animation, despawn) across editions.
fn sync_mobs_and_drops(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
    pmgr:       player::Manager&,
) {
    // 1. Mobs
    var jmob_wire: u8[>..] = [];
    for &m in mobs.mobs {
        if m.alive {
            if !m.spawned_net {
                java_packets::encode_spawn_mob(jmob_wire, m);
                var btype: u8[>..] = [];
                format(btype, "minecraft:", mob::mob_def(m.kind).name);
                var bsp: u8[>..] = [];
                bedrock_packets::encode_add_actor(bsp, m.entity_id, btype, m.x as f32, m.y as f32, m.z as f32, m.yaw);
                bedrock_proto::broadcast_game_packet(bsrv, bsp);
                m.spawned_net = true;
            } else {
                java_packets::encode_entity_teleport(jmob_wire, m.entity_id, m.x, m.y, m.z, m.yaw, 0.0, true);
                java_packets::encode_rotate_head(jmob_wire, m.entity_id, m.yaw);
                var bmv: u8[>..] = [];
                bedrock_packets::encode_move_actor_absolute(bmv, m.entity_id as! u64, m.x as f32, m.y as f32, m.z as f32, 0.0, m.yaw, true);
                bedrock_proto::broadcast_game_packet(bsrv, bmv);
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

    // 2. Item Drops: spawn new drops and remove expired/collected drops
    var jdrop_wire: u8[>..] = [];
    for &d in drop_store.items {
        if d.alive {
            if !d.spawned_net {
                java_packets::encode_spawn_item_entity(jdrop_wire, d.id as i32, d.x, d.y, d.z, d.stack);
                d.spawned_net = true;
            }
        } else if d.spawned_net && !d.despawn_notified {
            java_packets::encode_remove_entity(jdrop_wire, d.id as i32);
            d.despawn_notified = true;
        }
    }

    // 3. Automatic drop pickup for online alive players
    for &p in pmgr.players {
        if !p.online || !p.alive { continue; }
        let drop_id, picked, ok = drops::try_pickup_with_id(drop_store, p.x, p.y, p.z);
        if ok {
            if player::give_item(p, picked) {
                java_packets::encode_take_item_entity(jdrop_wire, drop_id as i32, p.entity_id, picked.count);
                java_packets::encode_remove_entity(jdrop_wire, drop_id as i32);
                java_proto::sync_player_hotbar(jsrv, p.entity_id, p);
            } else {
                // Inventory full: re-spawn drop at player feet
                let _ = drops::spawn(drop_store, p.x, p.y, p.z, picked);
            }
        }
    }

    if jdrop_wire.len > 0 {
        java_proto::broadcast_play(jsrv, jdrop_wire);
    }
}

// Keep Furnace lit/unlit visual block states synchronized across both Java and Bedrock editions.
fn sync_furnace_block_states(
    containers: container::Store&,
    w:          world::World&,
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
) -> i32 {
    var transitions: i32 = 0;
    for f in containers.furnaces {
        if !f.active { continue; }
        let cur = world::get_block(w, f.x, f.y, f.z);
        if f.burn_ticks > 0 && cur == blocks::FURNACE {
            world::set_block(w, f.x, f.y, f.z, blocks::FURNACE_LIT);
            broadcast_block_change(jsrv, bsrv, f.x, f.y, f.z, blocks::FURNACE_LIT);
            transitions++;
        } else if f.burn_ticks == 0 && cur == blocks::FURNACE_LIT {
            world::set_block(w, f.x, f.y, f.z, blocks::FURNACE);
            broadcast_block_change(jsrv, bsrv, f.x, f.y, f.z, blocks::FURNACE);
            transitions++;
        }
    }
    return transitions;
}
