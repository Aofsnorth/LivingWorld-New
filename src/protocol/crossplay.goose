// Cross-edition synchronization bridge: fans out block updates, chat, time,
// weather, relit chunks, sounds, cracks, explosions, mobs, drops, XP, and player
// movement natively across both Java TCP (777) and Bedrock UDP/RakNet (2193) sessions.
namespace crossplay;

import std;
import core.version;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import gameplay.blocks;
import entity.drops;
import gameplay.container;
import gameplay.experience;
import entity.player;
import entity.mob;
import world.world;
import world.weather;

fn ensure_mc_prefix(name: const u8[:], out: u8[>..]&) {
    if name.len >= 10 && name[0..10] == "minecraft:" {
        out.append(name);
    } else {
        format(out, "minecraft:", name);
    }
}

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

// Synchronize cross-edition player visibility (join/leave) and positions:
// Java clients see Bedrock players, Bedrock clients see Java players.
fn sync_player_positions(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) {
    for &p in pmgr.players {
        match p.edition {
            Bedrock => {
                if p.online {
                    if !p.java_spawned {
                        var jjoin: u8[>..] = [];
                        java_packets::encode_player_info_add(jjoin, p);
                        java_packets::encode_spawn_player_entity(jjoin, p);
                        java_packets::encode_player_metadata(jjoin, p);
                        java_proto::broadcast_play(jsrv, jjoin);
                        var jmsg: u8[>..] = [];
                        format(jmsg, p.username, " joined the game");
                        java_proto::broadcast_system_chat_colored(jsrv, jmsg, "yellow");
                        p.java_spawned = true;
                    }
                    var jtp: u8[>..] = [];
                    java_packets::encode_entity_teleport(jtp, p.entity_id, p.x, p.y, p.z, p.yaw, p.pitch, p.on_ground);
                    java_packets::encode_rotate_head(jtp, p.entity_id, p.yaw);
                    java_proto::broadcast_play(jsrv, jtp);
                } else if p.java_spawned {
                    var jrem: u8[>..] = [];
                    java_packets::encode_remove_entity(jrem, p.entity_id);
                    java_packets::encode_player_info_remove(jrem, p.uuid);
                    java_proto::broadcast_play(jsrv, jrem);
                    p.java_spawned = false;
                }
            },
            Java => {
                if p.online {
                    if !p.bedrock_spawned {
                        var bpl: u8[>..] = [];
                        bedrock_packets::encode_player_list_add_skin(
                            bpl,
                            p.uuid,
                            p.entity_id,
                            p.username,
                            p.skin_rgba,
                            p.skin_width,
                            p.skin_height,
                            p.skin_slim,
                        );
                        bedrock_proto::broadcast_game_packet(bsrv, bpl);
                        var bap: u8[>..] = [];
                        bedrock_packets::encode_add_player(bap, p.uuid, p.username, p.entity_id, p.x as f32, p.y as f32, p.z as f32, p.pitch, p.yaw, p.gamemode);
                        bedrock_proto::broadcast_game_packet(bsrv, bap);
                        p.bedrock_spawned = true;
                    } else {
                        var bmv: u8[>..] = [];
                        bedrock_packets::encode_move_player(
                            bmv,
                            p.entity_id as! u64,
                            p.x as f32,
                            (p.y + 1.62) as f32,
                            p.z as f32,
                            p.pitch,
                            p.yaw,
                            p.on_ground,
                        );
                        bedrock_proto::broadcast_game_packet(bsrv, bmv);
                    }
                } else if p.bedrock_spawned {
                    var brem: u8[>..] = [];
                    bedrock_packets::encode_remove_actor(brem, p.entity_id);
                    bedrock_proto::broadcast_game_packet(bsrv, brem);
                    var bplr: u8[>..] = [];
                    bedrock_packets::encode_player_list_remove(bplr, p.uuid);
                    bedrock_proto::broadcast_game_packet(bsrv, bplr);
                    p.bedrock_spawned = false;
                }
            },
        }
    }
}

// Relay pending PvP hurt animations, knockback velocity, and updated health across both Java and Bedrock.
fn sync_player_combat(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    for &p in pmgr.players {
        if !p.online { continue; }
        if !p.pending_kb && !p.pending_hurt { continue; }
        if p.pending_hurt {
            var jhurt: u8[>..] = [];
            java_packets::encode_hurt_animation(jhurt, p.entity_id, p.pending_hurt_yaw);
            java_proto::broadcast_play(jsrv, jhurt);
            var bhurt: u8[>..] = [];
            bedrock_packets::encode_actor_event(bhurt, p.entity_id as! u64, 2, 0);
            bedrock_proto::broadcast_game_packet(bsrv, bhurt);
        }
        if p.pending_kb {
            var jkb: u8[>..] = [];
            java_packets::encode_set_entity_motion(jkb, p.entity_id, p.pending_kb_x, p.pending_kb_y, p.pending_kb_z);
            java_proto::broadcast_play(jsrv, jkb);
            var bkb: u8[>..] = [];
            bedrock_packets::encode_set_actor_motion(
                bkb,
                p.entity_id as! u64,
                p.pending_kb_x as f32,
                p.pending_kb_y as f32,
                p.pending_kb_z as f32,
                tick,
            );
            bedrock_proto::broadcast_game_packet(bsrv, bkb);
        }
        match p.edition {
            Java => {
                java_proto::sync_player_health(jsrv, p.entity_id, p);
            },
            Bedrock => {
                bedrock_proto::sync_player_vitals(bsrv, p, tick, false, true);
            },
        }
        p.pending_kb = false;
        p.pending_hurt = false;
    }
}

fn broadcast_weather(
    jsrv:  java_proto::Server&,
    bsrv:  bedrock_proto::Server&,
    phase: weather::Phase,
) {
    let raining = match phase {
        Clear => false,
        Rain => true,
        Thunder => true,
    };
    let thundering = match phase {
        Clear => false,
        Rain => false,
        Thunder => true,
    };
    java_proto::broadcast_weather(jsrv, raining, thundering);
    bedrock_proto::broadcast_weather(bsrv, raining, thundering);
}

// Drain relit chunks from Starlight 3x3 lighting and push refreshed chunks to Java clients.
fn sync_relit_chunks(jsrv: java_proto::Server&, w: world::World&) -> i32 {
    var relit: world::DirtyChunk[>..] = [];
    world::drain_relit_chunks(w, relit);
    for dc in relit {
        java_proto::broadcast_chunk_update(jsrv, w, dc.cx, dc.cz);
    }
    return relit.len as i32;
}

fn broadcast_block_crack(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    breaker_id: i32,
    x:          i32,
    y:          i32,
    z:          i32,
    stage:      u8,
) {
    var jpkt: u8[>..] = [];
    java_packets::encode_block_destruction(jpkt, breaker_id, x, y, z, stage);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    let ev_id: i32 = if stage >= 10 { 3601 } else { 3600 };
    let data:  i32 = if stage >= 10 { 0 } else { (stage as i32 + 1) * 6553 };
    bedrock_packets::encode_level_event(bpkt, ev_id, x, y, z, data);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_sound(
    jsrv:       java_proto::Server&,
    bsrv:       bedrock_proto::Server&,
    sound_name: const u8[:],
    x:          f64,
    y:          f64,
    z:          f64,
    volume:     f32,
    pitch:      f32,
) {
    var jpkt: u8[>..] = [];
    java_packets::encode_sound(jpkt, sound_name, 0, x, y, z, volume, pitch, 0);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    bedrock_packets::encode_level_event(bpkt, 1000, x as f32, y as f32, z as f32, 0);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_explosion(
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

    var bpkt: u8[>..] = [];
    bedrock_packets::encode_level_event(bpkt, 2000, x as f32, y as f32, z as f32, 0);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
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

// Synchronize live mobs (spawn, teleport/head rotation, despawn), item drops
// (spawn, automatic player pickup with TakeItemEntity animation, despawn), and XP orbs across editions.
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
                ensure_mc_prefix(mob::mob_def(m.kind).name, btype);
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

    // 2. Item Drops: spawn new drops with velocity, sync moving drops, and remove expired drops on both editions
    var jdrop_wire: u8[>..] = [];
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
                    d.vx as f32,
                    d.vy as f32,
                    d.vz as f32,
                );
                bedrock_proto::broadcast_game_packet(bsrv, bdrop);
                d.spawned_net = true;
            } else if !d.on_ground || d.vx != 0.0 || d.vy != 0.0 || d.vz != 0.0 {
                java_packets::encode_entity_teleport(jdrop_wire, d.id as i32, d.x, d.y, d.z, 0.0, 0.0, d.on_ground);
                var bmv: u8[>..] = [];
                bedrock_packets::encode_move_actor_absolute(bmv, d.id as! u64, d.x as f32, d.y as f32, d.z as f32, 0.0, 0.0, d.on_ground);
                bedrock_proto::broadcast_game_packet(bsrv, bmv);
            }
        } else if d.spawned_net && !d.despawn_notified {
            java_packets::encode_remove_entity(jdrop_wire, d.id as i32);
            var brem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(brem, d.id);
            bedrock_proto::broadcast_game_packet(bsrv, brem);
            d.despawn_notified = true;
        }
    }

    // 3. Automatic drop & XP orb pickup for online alive players
    // NOTE: Do NOT send RemoveEntity right after TakeItemEntity so both Java & Bedrock play the fly-to-player animation.
    for &p in pmgr.players {
        if !p.online || !p.alive { continue; }
        let drop_id, picked, ok = drops::try_pickup_with_id(drop_store, p.x, p.y, p.z);
        if ok {
            if player::give_item(p, picked) {
                java_packets::encode_take_item_entity(jdrop_wire, drop_id as i32, p.entity_id, picked.count);
                var btake: u8[>..] = [];
                bedrock_packets::encode_take_item_actor(btake, drop_id as! u64, p.entity_id as! u64);
                bedrock_proto::broadcast_game_packet(bsrv, btake);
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
