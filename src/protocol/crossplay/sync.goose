// Cross-edition world/environment broadcasts, event flushing, push physics, effects, and waypoints.
namespace crossplay;

import math;
import protocol.codec;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.blockconv;
import entity.player;
import entity.boat;
import entity.sound;
import gameplay.blocks;
import gameplay.item;
import gameplay.experience;
import command.advancement;
import command.advancement_data;
import command.gamerule;
import gameplay.container;
import world.weather;
import world.world;
import world.redstone;

var g_sync_jpkt:  u8[>..] = [];
var g_sync_bpkt:  u8[>..] = [];
var g_sync_iname: u8[>..] = [];

fn has_active_java(jsrv: java_proto::Server&) -> bool {
    for i in jsrv.conns.len {
        if jsrv.conns[i].fd >= 0 && jsrv.conns[i].state == java_proto::ConnState.Play { return true; }
    }
    return false;
}

fn has_active_bedrock(bsrv: bedrock_proto::Server&) -> bool {
    for i in bsrv.peers.len {
        if bsrv.peers[i].active && bsrv.peers[i].spawned { return true; }
    }
    return false;
}

// Batched Overworld block-change broadcast: encodes all Java block updates into a single
// wire buffer (one TCP flush per player) and skips editions with zero active viewers.
fn broadcast_block_changes(
    jsrv:    java_proto::Server&,
    bsrv:    bedrock_proto::Server&,
    changes: const world::BlockChange[:],
) {
    if changes.len == 0 { return; }
    let j_active = has_active_java(jsrv);
    let b_active = has_active_bedrock(bsrv);
    if !j_active && !b_active { return; }

    if j_active {
        g_sync_jpkt.clear();
        for bc in changes {
            if bc.dim == world::DIM_OVERWORLD {
                java_packets::encode_block_update(g_sync_jpkt, bc.x, bc.y, bc.z, bc.new_state);
            }
        }
        if g_sync_jpkt.len > 0 {
            java_proto::broadcast_play(jsrv, g_sync_jpkt);
        }
    }
    if b_active {
        for bc in changes {
            if bc.dim == world::DIM_OVERWORLD {
                g_sync_bpkt.clear();
                bedrock_packets::encode_update_block(g_sync_bpkt, bc.x, bc.y, bc.z, bc.new_state);
                bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
            }
        }
    }
}

fn broadcast_time(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    world_age: i64,
    daytime:   i64,
    advance:   bool,
) {
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_update_time(g_sync_jpkt, world_age, daytime, advance);
        java_proto::broadcast_play(jsrv, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        g_sync_bpkt.clear();
        bedrock_packets::encode_set_time(g_sync_bpkt, daytime as i32);
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
    }
}

fn broadcast_tick_state(
    jsrv:       java_proto::Server&,
    tick_rate:  f32,
    is_frozen:  bool,
    step_ticks: i32,
) {
    if !has_active_java(jsrv) { return; }
    g_sync_jpkt.clear();
    java_packets::encode_ticking_state(g_sync_jpkt, tick_rate, is_frozen);
    java_packets::encode_ticking_step(g_sync_jpkt, step_ticks);
    java_proto::broadcast_play(jsrv, g_sync_jpkt);
}

fn broadcast_weather(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    ws:   weather::WeatherState&,
) {
    let raining = match ws.phase {
        Clear => false,
        Rain => true,
        Thunder => true,
    };
    let thundering = match ws.phase {
        Clear => false,
        Rain => false,
        Thunder => true,
    };
    if has_active_java(jsrv) {
        java_proto::broadcast_weather(jsrv, raining, ws.rain_level, ws.thunder_level);
    }
    if has_active_bedrock(bsrv) {
        bedrock_proto::broadcast_weather(bsrv, raining, thundering);
    }
}

fn broadcast_weather_levels(
    jsrv: java_proto::Server&,
    ws:   weather::WeatherState&,
) {
    if !ws.rain_level_changed && !ws.thunder_level_changed { return; }
    if has_active_java(jsrv) {
        java_proto::broadcast_weather_levels(jsrv, ws.rain_level_changed, ws.rain_level, ws.thunder_level_changed, ws.thunder_level);
    }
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
    if has_active_java(jsrv) {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, sound_name, 0, x, y, z, volume, pitch, 0);
        java_proto::broadcast_play(jsrv, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) {
        g_sync_bpkt.clear();
        bedrock_packets::encode_level_event(g_sync_bpkt, 1000, x as f32, y as f32, z as f32, 0);
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
    }
}

fn broadcast_named_sound(
    jsrv:          java_proto::Server&,
    bsrv:          bedrock_proto::Server&,
    java_sound:    const u8[:],
    bedrock_sound: const u8[:],
    x:             f64,
    y:             f64,
    z:             f64,
    volume:        f32,
    pitch:         f32,
) {
    if has_active_java(jsrv) && java_sound.len > 0 {
        g_sync_jpkt.clear();
        java_packets::encode_sound(g_sync_jpkt, java_sound, 4, x, y, z, volume, pitch, 0);
        java_proto::broadcast_play(jsrv, g_sync_jpkt);
    }
    if has_active_bedrock(bsrv) && bedrock_sound.len > 0 {
        g_sync_bpkt.clear();
        bedrock_packets::encode_play_sound(g_sync_bpkt, bedrock_sound, x as f32, y as f32, z as f32, volume, pitch);
        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
    }
}

fn broadcast_explosion(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    x:      f64,
    y:      f64,
    z:      f64,
    radius: f32,
) {
    broadcast_tnt_explosion(jsrv, bsrv, x, y, z, radius);
}

// Drain pending Java <-> Bedrock block updates and chat lines so both editions stay in sync.
fn flush_cross_edition_events(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
) -> i32 {
    if jsrv.pending_blocks.len == 0
        && bsrv.pending_blocks.len == 0
        && jsrv.pending_chats.len == 0
        && bsrv.pending_chats.len == 0
        && jsrv.pending_effects.len == 0
        && bsrv.pending_effects.len == 0
        && boat::g_sync_events.len == 0 {
        return 0;
    }

    let j_active = has_active_java(jsrv);
    let b_active = has_active_bedrock(bsrv);
    var relayed: i32 = 0;

    if jsrv.pending_blocks.len > 0 {
        if b_active {
            for b in jsrv.pending_blocks {
                g_sync_bpkt.clear();
                bedrock_packets::encode_update_block(g_sync_bpkt, b.x, b.y, b.z, b.state);
                bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                relayed++;
            }
        } else {
            relayed += jsrv.pending_blocks.len as i32;
        }
        jsrv.pending_blocks.clear();
    }

    if bsrv.pending_blocks.len > 0 {
        if j_active {
            g_sync_jpkt.clear();
            for bb in bsrv.pending_blocks {
                java_packets::encode_block_update(g_sync_jpkt, bb.x, bb.y, bb.z, bb.state);
                relayed++;
            }
            if g_sync_jpkt.len > 0 {
                java_proto::broadcast_play(jsrv, g_sync_jpkt);
            }
        } else {
            relayed += bsrv.pending_blocks.len as i32;
        }
        bsrv.pending_blocks.clear();
    }

    if jsrv.pending_chats.len > 0 {
        if b_active {
            for jc in jsrv.pending_chats {
                g_sync_bpkt.clear();
                bedrock_packets::encode_text(g_sync_bpkt, 0, "", jc.text);
                if jc.target_entity_id > 0 {
                    for i in bsrv.peers.len {
                        if bsrv.peers[i].active && bsrv.peers[i].spawned && bsrv.peers[i].entity_id == jc.target_entity_id {
                            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
                            break;
                        }
                    }
                } else {
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                }
                relayed++;
            }
        } else {
            relayed += jsrv.pending_chats.len as i32;
        }
        jsrv.pending_chats.clear();
    }

    if bsrv.pending_chats.len > 0 {
        if j_active {
            g_sync_jpkt.clear();
            for bi in bsrv.pending_chats.len {
                if bsrv.pending_chats[bi].target_entity_id > 0 {
                    var target_eid = bsrv.pending_chats[bi].target_entity_id;
                    g_sync_bpkt.clear();
                    java_packets::encode_system_chat(g_sync_bpkt, bsrv.pending_chats[bi].text, false);
                    for &c in jsrv.conns {
                        if c.fd >= 0 && c.entity_id == target_eid {
                            java_proto::send_conn(c, g_sync_bpkt);
                            break;
                        }
                    }
                } else {
                    java_packets::encode_system_chat_colored(g_sync_jpkt, bsrv.pending_chats[bi].text, "", false);
                }
                relayed++;
            }
            if g_sync_jpkt.len > 0 {
                java_proto::broadcast_play(jsrv, g_sync_jpkt);
            }
        } else {
            relayed += bsrv.pending_chats.len as i32;
        }
        bsrv.pending_chats.clear();
    }

    // Relay Java block crack, destroy, & footstep effects to Bedrock (LevelEvent 3600/3601/2001, PlaySound)
    if jsrv.pending_effects.len > 0 {
        if b_active {
            for je in jsrv.pending_effects {
                g_sync_bpkt.clear();
                if je.kind == 1 {
                    if je.data >= 10 {
                        bedrock_packets::encode_level_event(g_sync_bpkt, 3601, je.x, je.y, je.z, 0);
                    } else {
                        bedrock_packets::encode_level_event(g_sync_bpkt, 3600, je.x, je.y, je.z, 2184);
                    }
                } else if je.kind == 2 {
                    let brid = blockconv::canonical_to_bedrock(je.data as u16) as! i32;
                    bedrock_packets::encode_level_event(g_sync_bpkt, 2001, je.x + 0.5, je.y + 0.5, je.z + 0.5, brid);
                } else if je.kind == 3 {
                    g_sync_iname.clear();
                    blocks::append_name(je.data as u16, g_sync_iname);
                    let bsnd = sound::bedrock_block_step_sound(g_sync_iname);
                    bedrock_packets::encode_play_sound(g_sync_bpkt, bsnd, je.x + 0.5, je.y, je.z + 0.5, 0.25, 1.0);
                } else if je.kind == 4 {
                    bedrock_packets::encode_block_event(g_sync_bpkt, je.x, je.y, je.z, bedrock_packets::BLOCK_EVENT_BELL_RING, je.data);
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_bell_block_actor_data(g_sync_bpkt, je.x, je.y, je.z, je.data);
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_play_sound(g_sync_bpkt, "block.bell.hit", je.x + 0.5, je.y + 0.5, je.z + 0.5, 2.0, 1.0);
                } else if je.kind == 5 {
                    g_sync_iname.clear();
                    blocks::append_name(je.data as u16, g_sync_iname);
                    let is_open_b = redstone::get_prop_bool(je.data as u16, "open");
                    let bsnd_d = sound::bedrock_door_toggle_sound(g_sync_iname, is_open_b);
                    if bsnd_d.len > 0 {
                        bedrock_packets::encode_play_sound(g_sync_bpkt, bsnd_d, je.x + 0.5, je.y + 0.5, je.z + 0.5, 1.0, 1.0);
                    }
                }
                if g_sync_bpkt.len > 0 {
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                    relayed++;
                }
            }
        } else {
            for je in jsrv.pending_effects {
                if je.kind >= 1 && je.kind <= 5 {
                    relayed++;
                }
            }
        }
        jsrv.pending_effects.clear();
    }

    // Relay Bedrock block crack, destroy, footstep, bell ring, & door toggle effects to Java
    if bsrv.pending_effects.len > 0 {
        if j_active {
            g_sync_jpkt.clear();
            for be in bsrv.pending_effects {
                if be.kind == 1 {
                    java_packets::encode_block_destruction(g_sync_jpkt, be.entity_id, be.x, be.y, be.z, be.data as u8);
                    relayed++;
                } else if be.kind == 2 {
                    java_packets::encode_level_event(g_sync_jpkt, 2001, be.x, be.y, be.z, be.data, false);
                    relayed++;
                } else if be.kind == 3 {
                    g_sync_iname.clear();
                    blocks::append_name(be.data as u16, g_sync_iname);
                    let jsnd = sound::block_step_sound(g_sync_iname);
                    java_packets::encode_sound(g_sync_jpkt, jsnd, 7, be.x + 0.5, be.y, be.z + 0.5, 0.15, 1.0, 0);
                    relayed++;
                } else if be.kind == 4 {
                    java_packets::encode_block_event(g_sync_jpkt, be.x, be.y, be.z, 1, be.data as u8, java_packets::JAVA_BLOCK_ID_BELL);
                    java_packets::encode_sound(g_sync_jpkt, "minecraft:block.bell.use", 4, be.x + 0.5, be.y + 0.5, be.z + 0.5, 2.0, 1.0, 0);
                    relayed++;
                } else if be.kind == 5 {
                    g_sync_iname.clear();
                    blocks::append_name(be.data as u16, g_sync_iname);
                    let is_open_j = redstone::get_prop_bool(be.data as u16, "open");
                    let jsnd_d = sound::door_toggle_sound(g_sync_iname, is_open_j);
                    if jsnd_d.len > 0 {
                        java_packets::encode_sound(g_sync_jpkt, jsnd_d, 4, be.x + 0.5, be.y + 0.5, be.z + 0.5, 1.0, 1.0, 0);
                        relayed++;
                    }
                }
            }
            if g_sync_jpkt.len > 0 {
                java_proto::broadcast_play(jsrv, g_sync_jpkt);
            }
        } else {
            for be in bsrv.pending_effects {
                if be.kind == 1 || be.kind == 2 || be.kind == 3 {
                    relayed++;
                }
            }
        }
        bsrv.pending_effects.clear();
    }

    // Relay Java <-> Bedrock boat lifecycle events (spawn, mount, dismount, move, hurt, remove)
    if boat::g_sync_events.len > 0 {
        for ev in boat::g_sync_events {
            if ev.origin == boat::ORIGIN_JAVA {
                if b_active {
                    g_sync_bpkt.clear();
                    if ev.kind == boat::EV_SPAWN {
                        bedrock_packets::encode_add_actor_boat(
                            g_sync_bpkt,
                            ev.entity_id,
                            ev.is_chest_boat,
                            ev.wood_variant,
                            ev.x as f32,
                            ev.y as f32,
                            ev.z as f32,
                            ev.yaw,
                        );
                    } else if ev.kind == boat::EV_MOUNT {
                        bedrock_packets::encode_set_actor_link(g_sync_bpkt, ev.entity_id, ev.passenger_id, 1);
                    } else if ev.kind == boat::EV_DISMOUNT {
                        bedrock_packets::encode_set_actor_link(g_sync_bpkt, ev.entity_id, ev.passenger_id, 0);
                    } else if ev.kind == boat::EV_MOVE {
                        bedrock_packets::encode_move_actor_absolute(
                            g_sync_bpkt,
                            ev.entity_id as! u64,
                            ev.x as f32,
                            ev.y as f32,
                            ev.z as f32,
                            0.0,
                            ev.yaw,
                            true,
                        );
                    } else if ev.kind == boat::EV_HURT {
                        bedrock_packets::encode_actor_event(g_sync_bpkt, ev.entity_id as! u64, 2, 0);
                        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                        g_sync_bpkt.clear();
                        bedrock_packets::encode_play_sound(g_sync_bpkt, "hit.wood", ev.x as f32, ev.y as f32, ev.z as f32, 0.8, 1.0);
                    } else if ev.kind == boat::EV_REMOVE {
                        if ev.passenger_id > 0 {
                            bedrock_packets::encode_set_actor_link(g_sync_bpkt, ev.entity_id, ev.passenger_id, 0);
                            bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                            g_sync_bpkt.clear();
                        }
                        bedrock_packets::encode_remove_actor(g_sync_bpkt, ev.entity_id);
                        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                        g_sync_bpkt.clear();
                        bedrock_packets::encode_play_sound(g_sync_bpkt, "dig.wood", ev.x as f32, ev.y as f32, ev.z as f32, 0.8, 1.0);
                    }
                    if g_sync_bpkt.len > 0 {
                        bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                    }
                    relayed++;
                }
            } else if ev.origin == boat::ORIGIN_BEDROCK {
                if j_active {
                    g_sync_jpkt.clear();
                    if ev.kind == boat::EV_SPAWN {
                        g_sync_iname.clear();
                        item::append_name(ev.item_id, g_sync_iname);
                        let etype = java_packets::java_boat_entity_type(g_sync_iname);
                        java_packets::encode_spawn_java_boat(g_sync_jpkt, ev.entity_id, etype, ev.x, ev.y, ev.z, ev.yaw);
                    } else if ev.kind == boat::EV_MOUNT {
                        java_packets::encode_set_passengers(g_sync_jpkt, ev.entity_id, ev.passenger_id);
                    } else if ev.kind == boat::EV_DISMOUNT {
                        java_packets::encode_set_passengers(g_sync_jpkt, ev.entity_id, 0);
                    } else if ev.kind == boat::EV_MOVE {
                        java_packets::encode_entity_teleport(g_sync_jpkt, ev.entity_id, ev.x, ev.y, ev.z, ev.yaw, 0.0, true);
                    } else if ev.kind == boat::EV_HURT {
                        java_packets::encode_hurt_animation(g_sync_jpkt, ev.entity_id, 0.0);
                        java_packets::encode_sound(g_sync_jpkt, "minecraft:block.wood.hit", 7, ev.x, ev.y, ev.z, 0.8, 1.0, 0);
                    } else if ev.kind == boat::EV_REMOVE {
                        if ev.passenger_id > 0 {
                            java_packets::encode_set_passengers(g_sync_jpkt, ev.entity_id, 0);
                        }
                        java_packets::encode_remove_entity(g_sync_jpkt, ev.entity_id);
                        java_packets::encode_sound(g_sync_jpkt, "minecraft:block.wood.break", 7, ev.x, ev.y, ev.z, 0.8, 1.0, 0);
                    }
                    if g_sync_jpkt.len > 0 {
                        java_proto::broadcast_play(jsrv, g_sync_jpkt);
                    }
                    relayed++;
                }
            }
        }
        boat::g_sync_events.clear();
    }
    // Drain shared cross-edition container slot updates (XT3 ICR-3)
    if java_proto::g_java_pending_chest_slots.len > 0 {
        for cs in java_proto::g_java_pending_chest_slots {
            relayed += broadcast_shared_chest_slot(jsrv, bsrv, cs.bx, cs.by, cs.bz, cs.slot, cs.stack);
        }
        java_proto::g_java_pending_chest_slots.clear();
    }
    if bsrv.pending_container_slots.len > 0 {
        for cs in bsrv.pending_container_slots {
            relayed += broadcast_shared_chest_slot(jsrv, bsrv, cs.bx, cs.by, cs.bz, cs.slot, cs.stack);
        }
        bsrv.pending_container_slots.clear();
    }
    // Sync PL9 domain store (/title, /playsound, /stopsound, /particle, /scoreboard, /bossbar, /worldborder)
    relayed += sync_pl9_domain_store(jsrv, bsrv);
    return relayed;
}

// 1:1 port of Go internal/player/push.go: server-authoritative cross-edition player-vs-player
// horizontal push (20Hz, radius=0.9, vertical=1.8, strength=0.14, max=0.15, grounded players only).
fn tick_player_push(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    let n = pmgr.players.len;
    if n < 2 { return; }
    var active_cnt: i32 = 0;
    for i in n {
        if pmgr.players[i].online && pmgr.players[i].alive && pmgr.players[i].gamemode != 3 {
            active_cnt++;
            if active_cnt >= 2 { break; }
        }
    }
    if active_cnt < 2 { return; }
    let push_radius: f64 = 0.9;
    let push_rad_sq: f64 = push_radius * push_radius;
    let push_vert:   f64 = 1.8;
    let push_str:    f64 = 0.14;
    let push_max:    f64 = 0.15;
    for i in n {
        if !pmgr.players[i].online || !pmgr.players[i].alive || pmgr.players[i].gamemode == 3 { continue; }
        let pi_ground = pmgr.players[i].on_ground;
        var j = i + 1;
        while j < n {
            if !pmgr.players[j].online || !pmgr.players[j].alive || pmgr.players[j].gamemode == 3 {
                j++;
                continue;
            }
            if !pi_ground && !pmgr.players[j].on_ground {
                j++;
                continue;
            }
            let dy = abs(pmgr.players[j].y - pmgr.players[i].y);
            if dy < push_vert {
                let dx = pmgr.players[j].x - pmgr.players[i].x;
                let dz = pmgr.players[j].z - pmgr.players[i].z;
                if abs(dx) < push_radius && abs(dz) < push_radius {
                    let dsq = dx * dx + dz * dz;
                    if dsq < push_rad_sq && dsq >= 0.000001 {
                        let dist = sqrt(dsq);
                        let f = push_str * (1.0 - dist / push_radius);
                        if f > 0.0 {
                            var vx = (dx / dist) * f;
                            var vz = (dz / dist) * f;
                            if vx > push_max { vx = push_max; } else if vx < -push_max { vx = -push_max; }
                            if vz > push_max { vz = push_max; } else if vz < -push_max { vz = -push_max; }
                            if pi_ground {
                                match pmgr.players[i].edition {
                                    Java => { java_proto::send_player_motion(jsrv, pmgr.players[i].entity_id, -vx, 0.0, -vz); },
                                    Bedrock => { bedrock_proto::send_player_motion(bsrv, pmgr.players[i].entity_id, (-vx) as f32, 0.0, (-vz) as f32, tick); },
                                }
                            }
                            if pmgr.players[j].on_ground {
                                match pmgr.players[j].edition {
                                    Java => { java_proto::send_player_motion(jsrv, pmgr.players[j].entity_id, vx, 0.0, vz); },
                                    Bedrock => { bedrock_proto::send_player_motion(bsrv, pmgr.players[j].entity_id, vx as f32, 0.0, vz as f32, tick); },
                                }
                            }
                        }
                    }
                }
            }
            j++;
        }
    }
}

// 1:1 port of Go internal/java/server/effect_sync.go & internal/bedrock/server/effect_sync.go:
// diffs active status effects per player and sends UpdateMobEffect/RemoveMobEffect (Java)
// or MobEffect (Bedrock) whenever effects are added or expire.
fn sync_player_effects(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    for &p in pmgr.players {
        if !p.online { continue; }
        if p.effects.len == 0 && p.synced_effect_mask == 0
            && p.absorption == p.synced_absorption && p.max_absorption == p.synced_max_absorption {
            continue;
        }
        var cur_mask: u64 = 0;
        for eff in p.effects {
            if eff.effect_id >= 1 && eff.effect_id <= player::EFFECT_MAX && eff.duration_ticks > 0 {
                let bit: u64 = (1 as u64) << eff.effect_id;
                cur_mask = cur_mask | bit;
                if (p.synced_effect_mask & bit) == 0 {
                    match p.edition {
                        Java => {
                            if eff.effect_id == player::EFFECT_ABSORPTION {
                                java_proto::send_absorption_mob_effect(jsrv, p.entity_id, eff.amplifier, eff.duration_ticks, false);
                                java_proto::send_absorption_grant_sync(jsrv, p);
                            } else {
                                let proto_id = player::effect_protocol_id(eff.effect_id);
                                if proto_id >= 0 {
                                    java_proto::send_mob_effect(jsrv, p.entity_id, proto_id, eff.amplifier, eff.duration_ticks, false);
                                }
                            }
                        },
                        Bedrock => {
                            var dur_sec = eff.duration_ticks / 20;
                            if dur_sec < 1 { dur_sec = 1; }
                            bedrock_proto::send_mob_effect(bsrv, p.entity_id, 1, eff.effect_id, eff.amplifier, dur_sec, tick);
                        },
                    }
                } else if eff.effect_id == player::EFFECT_ABSORPTION {
                    match p.edition {
                        Java => {
                            if p.absorption != p.synced_absorption {
                                java_proto::send_absorption_metadata(jsrv, p);
                            }
                            if p.max_absorption != p.synced_max_absorption {
                                java_proto::send_absorption_attribute_update(jsrv, p);
                            }
                        },
                        Bedrock => {},
                    }
                }
            }
        }
        let removed = p.synced_effect_mask & (~cur_mask);
        if removed != 0 {
            var eid: u64 = 1;
            while eid <= player::EFFECT_MAX {
                if (removed & ((1 as u64) << eid)) != 0 {
                    match p.edition {
                        Java => {
                            if (eid as u8) == player::EFFECT_ABSORPTION {
                                java_proto::send_absorption_mob_effect(jsrv, p.entity_id, 0, 0, true);
                                java_proto::send_absorption_clear_sync(jsrv, p);
                            } else {
                                let proto_id = player::effect_protocol_id(eid as u8);
                                if proto_id >= 0 {
                                    java_proto::send_mob_effect(jsrv, p.entity_id, proto_id, 0, 0, true);
                                }
                            }
                        },
                        Bedrock => {
                            bedrock_proto::send_mob_effect(bsrv, p.entity_id, 3, eid as i32, 0, 0, tick);
                        },
                    }
                }
                eid++;
            }
        }
        p.synced_effect_mask = cur_mask;
        match p.edition {
            Java => {
                if p.absorption != p.synced_absorption {
                    java_proto::send_absorption_metadata(jsrv, p);
                }
                if p.max_absorption != p.synced_max_absorption {
                    java_proto::send_absorption_attribute_update(jsrv, p);
                }
            },
            Bedrock => {},
        }
    }
}

// Include both editions as targets for Java locator bar receivers.
fn sync_locator_bar(jsrv: java_proto::Server&, pmgr: player::Manager&, enabled: bool) -> i32 {
    if !enabled || !has_active_java(jsrv) { return 0; }
    return java_proto::sync_player_waypoints(jsrv, pmgr);
}

// Drain pending per-player advancements, update persisted Player bitmasks, send Java delta
// packets / Bedrock ToastRequest popups, award XP rewards, and broadcast colored chat announcements.
fn flush_advancement_notifications(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) {
    if !command::has_pending_notifications(command::g_advancements) { return; }
    let j_active = has_active_java(jsrv);
    let b_active = has_active_bedrock(bsrv);
    let now_ms = clock_ns() / 1000000;

    for &p in pmgr.players {
        if !p.online || p.username.len == 0 { continue; }
        let pend_lo, pend_hi = command::adv_take_pending(command::g_advancements, p.username);
        if pend_lo == 0 && pend_hi == 0 { continue; }

        let cur_lo, cur_hi = command::adv_get_masks(command::g_advancements, p.username);
        p.adv_mask_lo = cur_lo;
        p.adv_mask_hi = cur_hi;

        var any_toast = false;
        var total_xp: i32 = 0;
        for ai in command::ADV_COUNT {
            if !command::adv_has_bit(pend_lo, pend_hi, ai) { continue; }
            let sp = command::advancement_spec_at(ai);
            if sp.show_toast { any_toast = true; }
            if sp.xp_reward > 0 { total_xp += sp.xp_reward; }
        }

        // Send incremental Java UpdateAdvancements delta to the unlocking Java player.
        match p.edition {
            Java => {
                g_sync_jpkt.clear();
                java_packets::encode_update_advancements_delta(g_sync_jpkt, pend_lo, pend_hi, now_ms, any_toast);
                for &c in jsrv.conns {
                    if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                        java_proto::send_conn(c, g_sync_jpkt);
                        break;
                    }
                }
            },
            Bedrock => {},
        }

        // Per-advancement Bedrock ToastRequest + cross-edition colored chat announcements.
        for ai in command::ADV_COUNT {
            if !command::adv_has_bit(pend_lo, pend_hi, ai) { continue; }
            let sp = command::advancement_spec_at(ai);

            if sp.show_toast {
                match p.edition {
                    Bedrock => {
                        let toast_hdr: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                            "Challenge Complete!"
                        } else if sp.frame_type == command::ADV_FRAME_GOAL {
                            "Goal Reached!"
                        } else {
                            "Advancement Made!"
                        };
                        g_sync_bpkt.clear();
                        bedrock_packets::encode_toast_request(g_sync_bpkt, toast_hdr, sp.title);
                        for bi in bsrv.peers.len {
                            if bsrv.peers[bi].active && bsrv.peers[bi].spawned && bsrv.peers[bi].entity_id == p.entity_id {
                                bedrock_proto::send_reliable(bsrv, bi, g_sync_bpkt);
                                break;
                            }
                        }
                    },
                    Java => {},
                }
            }

            if command::g_gamerules.announce_advancements && sp.announce_to_chat {
                let verb: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                    " has completed the challenge "
                } else if sp.frame_type == command::ADV_FRAME_GOAL {
                    " has reached the goal "
                } else {
                    " has made the advancement "
                };
                if j_active {
                    let jcolor: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                        "dark_purple"
                    } else {
                        "green"
                    };
                    var jmsg: u8[>..] = [];
                    format(jmsg, p.username, verb, "[", sp.title, "]");
                    g_sync_jpkt.clear();
                    java_packets::encode_system_chat_colored(g_sync_jpkt, jmsg, jcolor, false);
                    java_proto::broadcast_play(jsrv, g_sync_jpkt);
                }
                if b_active {
                    let bcolor: const u8[:] = if sp.frame_type == command::ADV_FRAME_CHALLENGE {
                        "§5"
                    } else {
                        "§a"
                    };
                    var bmsg: u8[>..] = [];
                    format(bmsg, p.username, verb, bcolor, "[", sp.title, "]§r");
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_text(g_sync_bpkt, 0, "", bmsg);
                    bedrock_proto::broadcast_game_packet(bsrv, g_sync_bpkt);
                }
            }
        }

        // Award challenge XP rewards and sync updated experience bar.
        if total_xp > 0 {
            p.xp_state = experience::add_points(p.xp_state, total_xp);
            match p.edition {
                Java => {
                    g_sync_jpkt.clear();
                    java_packets::encode_set_experience(g_sync_jpkt, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
                    for &c in jsrv.conns {
                        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == p.entity_id {
                            java_proto::send_conn(c, g_sync_jpkt);
                            break;
                        }
                    }
                },
                Bedrock => {
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_update_xp_attributes(g_sync_bpkt, p.entity_id as! u64, p.xp_state.level, p.xp_state.progress, 0);
                    for bi in bsrv.peers.len {
                        if bsrv.peers[bi].active && bsrv.peers[bi].spawned && bsrv.peers[bi].entity_id == p.entity_id {
                            bedrock_proto::send_reliable(bsrv, bi, g_sync_bpkt);
                            break;
                        }
                    }
                },
            }
        }
    }
}

// --- XT3: Cross-Edition Inventory & UI Translation (Java 26.3/777 <-> Bedrock 26.66/2225) ---

// Official Bedrock 26.66 (Protocol 2225) ContainerEnumName IDs (ContainerEnumName.json).
const BR_ENUM_ANVIL_INPUT:         u8 = 0;
const BR_ENUM_ANVIL_MATERIAL:      u8 = 1;
const BR_ENUM_SMITHING_INPUT:      u8 = 3;
const BR_ENUM_SMITHING_MATERIAL:   u8 = 4;
const BR_ENUM_ARMOR:               u8 = 6;
const BR_ENUM_LEVEL_ENTITY:        u8 = 7;
const BR_ENUM_BEACON_PAYMENT:      u8 = 8;
const BR_ENUM_BREWING_INPUT:       u8 = 9;
const BR_ENUM_BREWING_RESULT:      u8 = 10;
const BR_ENUM_BREWING_FUEL:        u8 = 11;
const BR_ENUM_CRAFTING_INPUT:      u8 = 13;
const BR_ENUM_ENCHANTING_INPUT:    u8 = 21;
const BR_ENUM_ENCHANTING_MATERIAL: u8 = 22;
const BR_ENUM_FURNACE_FUEL:        u8 = 24;
const BR_ENUM_FURNACE_INGREDIENT:  u8 = 25;
const BR_ENUM_FURNACE_RESULT:      u8 = 26;
const BR_ENUM_HOTBAR:              u8 = 28;
const BR_ENUM_INVENTORY:           u8 = 29;
const BR_ENUM_SHULKER_BOX:         u8 = 30;
const BR_ENUM_OFFHAND:             u8 = 34;
const BR_ENUM_LOOM_INPUT:          u8 = 40;
const BR_ENUM_LOOM_DYE:            u8 = 41;
const BR_ENUM_LOOM_MATERIAL:       u8 = 42;
const BR_ENUM_BLAST_FURNACE_INPUT: u8 = 45;
const BR_ENUM_SMOKER_INPUT:        u8 = 46;
const BR_ENUM_GRINDSTONE_INPUT:    u8 = 50;
const BR_ENUM_GRINDSTONE_ADD:      u8 = 51;
const BR_ENUM_STONECUTTER_INPUT:   u8 = 53;
const BR_ENUM_CARTOGRAPHY_INPUT:   u8 = 55;
const BR_ENUM_CARTOGRAPHY_ADD:     u8 = 56;
const BR_ENUM_BARREL:              u8 = 58;
const BR_ENUM_CURSOR:              u8 = 59;
const BR_ENUM_CREATED_OUTPUT:      u8 = 60;
const BR_ENUM_SMITHING_TEMPLATE:   u8 = 61;
const BR_ENUM_CRAFTER:             u8 = 62;

// Translate Java 26.3 minecraft:menu protocol ID (0..24, or -1 for player inventory)
// to Bedrock 26.66 ContainerType int8 value (ContainerType.json, Protocol 2225).
fn java_menu_to_bedrock_container_type(java_menu: i32) -> i32 {
    if java_menu == -1 { return -1; } // INVENTORY
    if java_menu >= 0 && java_menu <= 5 { return 0; } // generic_9x1..9x6 -> CONTAINER
    if java_menu == 6 { return 6; }   // generic_3x3 -> DISPENSER
    if java_menu == 7 { return 36; }  // crafter_3x3 -> CRAFTER
    if java_menu == 8 { return 5; }   // anvil -> ANVIL
    if java_menu == 9 { return 13; }  // beacon -> BEACON
    if java_menu == 10 { return 27; } // blast_furnace -> BLAST_FURNACE
    if java_menu == 11 { return 4; }  // brewing_stand -> BREWING_STAND
    if java_menu == 12 { return 1; }  // crafting -> WORKBENCH
    if java_menu == 13 { return 3; }  // enchantment -> ENCHANTMENT
    if java_menu == 14 { return 2; }  // furnace -> FURNACE
    if java_menu == 15 { return 26; } // grindstone -> GRINDSTONE
    if java_menu == 16 { return 8; }  // hopper -> HOPPER
    if java_menu == 17 { return 25; } // lectern -> LECTERN
    if java_menu == 18 { return 24; } // loom -> LOOM
    if java_menu == 19 { return 15; } // merchant -> TRADE
    if java_menu == 20 { return 0; }  // shulker_box -> CONTAINER
    if java_menu == 21 { return 33; } // smithing -> SMITHING_TABLE
    if java_menu == 22 { return 28; } // smoker -> SMOKER
    if java_menu == 23 { return 30; } // cartography_table -> CARTOGRAPHY
    if java_menu == 24 { return 29; } // stonecutter -> STONECUTTER
    return -9; // NONE
}

// Translate Bedrock 26.66 ContainerType int8 value to Java 26.3 minecraft:menu protocol ID.
fn bedrock_container_type_to_java_menu(br_type: i32) -> i32 {
    if br_type == -1 { return -1; } // INVENTORY
    if br_type == 0 { return 2; }   // CONTAINER -> generic_9x3
    if br_type == 1 { return 12; }  // WORKBENCH -> crafting
    if br_type == 2 { return 14; }  // FURNACE -> furnace
    if br_type == 3 { return 13; }  // ENCHANTMENT -> enchantment
    if br_type == 4 { return 11; }  // BREWING_STAND -> brewing_stand
    if br_type == 5 { return 8; }   // ANVIL -> anvil
    if br_type == 6 || br_type == 7 { return 6; } // DISPENSER / DROPPER -> generic_3x3
    if br_type == 8 { return 16; }  // HOPPER -> hopper
    if br_type == 13 { return 9; }  // BEACON -> beacon
    if br_type == 15 { return 19; } // TRADE -> merchant
    if br_type == 24 { return 18; } // LOOM -> loom
    if br_type == 25 { return 17; } // LECTERN -> lectern
    if br_type == 26 { return 15; } // GRINDSTONE -> grindstone
    if br_type == 27 { return 10; } // BLAST_FURNACE -> blast_furnace
    if br_type == 28 { return 22; } // SMOKER -> smoker
    if br_type == 29 { return 24; } // STONECUTTER -> stonecutter
    if br_type == 30 { return 23; } // CARTOGRAPHY -> cartography_table
    if br_type == 33 { return 21; } // SMITHING_TABLE -> smithing
    if br_type == 36 { return 7; }  // CRAFTER -> crafter_3x3
    return -2; // unsupported
}

// Translate Furnace ContainerSetData property IDs between Java 26.3 and Bedrock 26.66:
// Java:    0=burn_ticks, 1=burn_max, 2=cook_ticks, 3=cook_total
// Bedrock: 0=cook_ticks, 1=burn_ticks, 2=burn_max
fn java_furnace_prop_to_bedrock(java_prop: i32) -> i32 {
    if java_prop == 0 { return 1; }
    if java_prop == 1 { return 2; }
    if java_prop == 2 { return 0; }
    return -1;
}

fn bedrock_furnace_prop_to_java(br_prop: i32) -> i32 {
    if br_prop == 0 { return 2; }
    if br_prop == 1 { return 0; }
    if br_prop == 2 { return 1; }
    return -1;
}

fn map_java_player_tail_to_bedrock(java_slot: i32, inv_start: i32) -> u8, u8, bool {
    let rel = java_slot - inv_start;
    if rel >= 0 && rel < 27 {
        return BR_ENUM_INVENTORY, (9 + rel) as u8, true;
    }
    if rel >= 27 && rel < 36 {
        return BR_ENUM_HOTBAR, (rel - 27) as u8, true;
    }
    return 0, 0, false;
}

fn map_bedrock_player_tail_to_java(br_cid: u8, br_slot: u8, inv_start: i32) -> i32, bool {
    if br_cid == BR_ENUM_INVENTORY && br_slot >= 9 && br_slot < 36 {
        return inv_start + ((br_slot as i32) - 9), true;
    }
    if br_cid == BR_ENUM_HOTBAR && br_slot < 9 {
        return inv_start + 27 + br_slot, true;
    }
    return -1, false;
}

// Translate a Java 26.3 menu slot index into Bedrock 26.66 (ContainerEnumName, slot, ok).
// Covers Player (-1), Chest/Barrel (2), Shulker (20), Crafting 3x3 (12),
// Furnace/BlastFurnace/Smoker (14/10/22), Enchanting (13), Anvil (8),
// Grindstone (15), Smithing (21), Stonecutter (24), Loom (18), Cartography (23),
// Brewing Stand (11), Beacon (9), Hopper (16), Dispenser/Dropper (6), Crafter (7).
fn java_slot_to_bedrock(java_menu: i32, java_slot: i32) -> u8, u8, bool {
    if java_slot < 0 { return 0, 0, false; }
    if java_menu == -1 {
        if java_slot == 0 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        if java_slot >= 1 && java_slot <= 4 { return BR_ENUM_CRAFTING_INPUT, (28 + (java_slot - 1)) as u8, true; }
        if java_slot >= 5 && java_slot <= 8 { return BR_ENUM_ARMOR, (java_slot - 5) as u8, true; }
        if java_slot >= 9 && java_slot <= 35 { return BR_ENUM_INVENTORY, java_slot as u8, true; }
        if java_slot >= 36 && java_slot <= 44 { return BR_ENUM_HOTBAR, (java_slot - 36) as u8, true; }
        if java_slot == 45 { return BR_ENUM_OFFHAND, 0, true; }
        return 0, 0, false;
    }
    if java_menu == 2 || java_menu == 20 {
        if java_slot < 27 {
            let cid: u8 = if java_menu == 20 { BR_ENUM_SHULKER_BOX } else { BR_ENUM_LEVEL_ENTITY };
            return cid, java_slot as u8, true;
        }
        return map_java_player_tail_to_bedrock(java_slot, 27);
    }
    if java_menu == 12 {
        if java_slot == 0 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        if java_slot >= 1 && java_slot <= 9 { return BR_ENUM_CRAFTING_INPUT, (32 + (java_slot - 1)) as u8, true; }
        return map_java_player_tail_to_bedrock(java_slot, 10);
    }
    if java_menu == 14 || java_menu == 10 || java_menu == 22 {
        if java_slot == 0 {
            let cid: u8 = if java_menu == 10 {
                BR_ENUM_BLAST_FURNACE_INPUT
            } else if java_menu == 22 {
                BR_ENUM_SMOKER_INPUT
            } else {
                BR_ENUM_FURNACE_INGREDIENT
            };
            return cid, 0, true;
        }
        if java_slot == 1 { return BR_ENUM_FURNACE_FUEL, 1, true; }
        if java_slot == 2 { return BR_ENUM_FURNACE_RESULT, 2, true; }
        return map_java_player_tail_to_bedrock(java_slot, 3);
    }
    if java_menu == 13 {
        if java_slot == 0 { return BR_ENUM_ENCHANTING_INPUT, 14, true; }
        if java_slot == 1 { return BR_ENUM_ENCHANTING_MATERIAL, 15, true; }
        return map_java_player_tail_to_bedrock(java_slot, 2);
    }
    if java_menu == 8 {
        if java_slot == 0 { return BR_ENUM_ANVIL_INPUT, 1, true; }
        if java_slot == 1 { return BR_ENUM_ANVIL_MATERIAL, 2, true; }
        if java_slot == 2 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 3);
    }
    if java_menu == 15 {
        if java_slot == 0 { return BR_ENUM_GRINDSTONE_INPUT, 16, true; }
        if java_slot == 1 { return BR_ENUM_GRINDSTONE_ADD, 17, true; }
        if java_slot == 2 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 3);
    }
    if java_menu == 21 {
        if java_slot == 0 { return BR_ENUM_SMITHING_TEMPLATE, 53, true; }
        if java_slot == 1 { return BR_ENUM_SMITHING_INPUT, 51, true; }
        if java_slot == 2 { return BR_ENUM_SMITHING_MATERIAL, 52, true; }
        if java_slot == 3 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 4);
    }
    if java_menu == 24 {
        if java_slot == 0 { return BR_ENUM_STONECUTTER_INPUT, 3, true; }
        if java_slot == 1 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 2);
    }
    if java_menu == 18 {
        if java_slot == 0 { return BR_ENUM_LOOM_INPUT, 9, true; }
        if java_slot == 1 { return BR_ENUM_LOOM_DYE, 10, true; }
        if java_slot == 2 { return BR_ENUM_LOOM_MATERIAL, 11, true; }
        if java_slot == 3 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 4);
    }
    if java_menu == 23 {
        if java_slot == 0 { return BR_ENUM_CARTOGRAPHY_INPUT, 12, true; }
        if java_slot == 1 { return BR_ENUM_CARTOGRAPHY_ADD, 13, true; }
        if java_slot == 2 { return BR_ENUM_CREATED_OUTPUT, 50, true; }
        return map_java_player_tail_to_bedrock(java_slot, 3);
    }
    if java_menu == 11 {
        if java_slot >= 0 && java_slot <= 2 { return BR_ENUM_BREWING_RESULT, (1 + java_slot) as u8, true; }
        if java_slot == 3 { return BR_ENUM_BREWING_INPUT, 0, true; }
        if java_slot == 4 { return BR_ENUM_BREWING_FUEL, 4, true; }
        return map_java_player_tail_to_bedrock(java_slot, 5);
    }
    if java_menu == 9 {
        if java_slot == 0 { return BR_ENUM_BEACON_PAYMENT, 27, true; }
        return map_java_player_tail_to_bedrock(java_slot, 1);
    }
    if java_menu == 16 {
        if java_slot < 5 { return BR_ENUM_LEVEL_ENTITY, java_slot as u8, true; }
        return map_java_player_tail_to_bedrock(java_slot, 5);
    }
    if java_menu == 6 || java_menu == 7 {
        if java_slot < 9 {
            let cid: u8 = if java_menu == 7 { BR_ENUM_CRAFTER } else { BR_ENUM_LEVEL_ENTITY };
            return cid, java_slot as u8, true;
        }
        return map_java_player_tail_to_bedrock(java_slot, 9);
    }
    return 0, 0, false;
}

// Translate a Bedrock 26.66 (ContainerEnumName, slot) into a Java 26.3 menu slot index.
fn bedrock_slot_to_java(java_menu: i32, br_cid: u8, br_slot: u8) -> i32, bool {
    if java_menu == -1 {
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 0, true; }
        if br_cid == BR_ENUM_CRAFTING_INPUT && br_slot >= 28 && br_slot <= 31 { return 1 + ((br_slot as i32) - 28), true; }
        if br_cid == BR_ENUM_ARMOR && br_slot < 4 { return 5 + (br_slot as i32), true; }
        if br_cid == BR_ENUM_INVENTORY && br_slot >= 9 && br_slot <= 35 { return br_slot, true; }
        if br_cid == BR_ENUM_HOTBAR && br_slot < 9 { return 36 + (br_slot as i32), true; }
        if br_cid == BR_ENUM_OFFHAND && br_slot == 0 { return 45, true; }
        return -1, false;
    }
    if java_menu == 2 || java_menu == 20 {
        if (br_cid == BR_ENUM_LEVEL_ENTITY || br_cid == BR_ENUM_BARREL || br_cid == BR_ENUM_SHULKER_BOX) && br_slot < 27 {
            return br_slot, true;
        }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 27);
    }
    if java_menu == 12 {
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 0, true; }
        if br_cid == BR_ENUM_CRAFTING_INPUT && br_slot >= 32 && br_slot <= 40 { return 1 + ((br_slot as i32) - 32), true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 10);
    }
    if java_menu == 14 || java_menu == 10 || java_menu == 22 {
        if (br_cid == BR_ENUM_FURNACE_INGREDIENT || br_cid == BR_ENUM_BLAST_FURNACE_INPUT || br_cid == BR_ENUM_SMOKER_INPUT) && br_slot == 0 {
            return 0, true;
        }
        if br_cid == BR_ENUM_FURNACE_FUEL && br_slot == 1 { return 1, true; }
        if br_cid == BR_ENUM_FURNACE_RESULT && br_slot == 2 { return 2, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 3);
    }
    if java_menu == 13 {
        if br_cid == BR_ENUM_ENCHANTING_INPUT && br_slot == 14 { return 0, true; }
        if br_cid == BR_ENUM_ENCHANTING_MATERIAL && br_slot == 15 { return 1, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 2);
    }
    if java_menu == 8 {
        if br_cid == BR_ENUM_ANVIL_INPUT && br_slot == 1 { return 0, true; }
        if br_cid == BR_ENUM_ANVIL_MATERIAL && br_slot == 2 { return 1, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 2, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 3);
    }
    if java_menu == 15 {
        if br_cid == BR_ENUM_GRINDSTONE_INPUT && br_slot == 16 { return 0, true; }
        if br_cid == BR_ENUM_GRINDSTONE_ADD && br_slot == 17 { return 1, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 2, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 3);
    }
    if java_menu == 21 {
        if br_cid == BR_ENUM_SMITHING_TEMPLATE && br_slot == 53 { return 0, true; }
        if br_cid == BR_ENUM_SMITHING_INPUT && br_slot == 51 { return 1, true; }
        if br_cid == BR_ENUM_SMITHING_MATERIAL && br_slot == 52 { return 2, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 3, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 4);
    }
    if java_menu == 24 {
        if br_cid == BR_ENUM_STONECUTTER_INPUT && br_slot == 3 { return 0, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 1, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 2);
    }
    if java_menu == 18 {
        if br_cid == BR_ENUM_LOOM_INPUT && br_slot == 9 { return 0, true; }
        if br_cid == BR_ENUM_LOOM_DYE && br_slot == 10 { return 1, true; }
        if br_cid == BR_ENUM_LOOM_MATERIAL && br_slot == 11 { return 2, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 3, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 4);
    }
    if java_menu == 23 {
        if br_cid == BR_ENUM_CARTOGRAPHY_INPUT && br_slot == 12 { return 0, true; }
        if br_cid == BR_ENUM_CARTOGRAPHY_ADD && br_slot == 13 { return 1, true; }
        if br_cid == BR_ENUM_CREATED_OUTPUT && br_slot == 50 { return 2, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 3);
    }
    if java_menu == 11 {
        if br_cid == BR_ENUM_BREWING_RESULT && br_slot >= 1 && br_slot <= 3 { return (br_slot as i32) - 1, true; }
        if br_cid == BR_ENUM_BREWING_INPUT && br_slot == 0 { return 3, true; }
        if br_cid == BR_ENUM_BREWING_FUEL && br_slot == 4 { return 4, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 5);
    }
    if java_menu == 9 {
        if br_cid == BR_ENUM_BEACON_PAYMENT && br_slot == 27 { return 0, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 1);
    }
    if java_menu == 16 {
        if br_cid == BR_ENUM_LEVEL_ENTITY && br_slot < 5 { return br_slot, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 5);
    }
    if java_menu == 6 || java_menu == 7 {
        if (br_cid == BR_ENUM_LEVEL_ENTITY || br_cid == BR_ENUM_CRAFTER) && br_slot < 9 { return br_slot, true; }
        return map_bedrock_player_tail_to_java(br_cid, br_slot, 9);
    }
    return -1, false;
}

// Live cross-edition shared chest/barrel/shulker slot broadcast to all open Java & Bedrock viewers.
fn broadcast_shared_chest_slot(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    bx:       i32,
    by:       i32,
    bz:       i32,
    slot_idx: i32,
    stack:    item::ItemStack,
) -> i32 {
    if slot_idx < 0 || slot_idx >= 27 { return 0; }
    var synced: i32 = 0;
    for &c in jsrv.conns {
        let is_chest_win = c.open_window_type == 2 || c.open_window_type == 20;
        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.open_window_id > 0 && is_chest_win
            && c.open_bx == bx && c.open_by == by && c.open_bz == bz {
            c.state_id++;
            g_sync_jpkt.clear();
            java_packets::encode_set_container_slot_stack(g_sync_jpkt, c.open_window_id, c.state_id, slot_idx as i16, stack);
            java_proto::send_conn(c, g_sync_jpkt);
            synced++;
        }
    }
    for i in bsrv.peers.len {
        if bsrv.peers[i].active && bsrv.peers[i].spawned && bsrv.peers[i].open_window_id == 1
            && bsrv.peers[i].open_bx == bx && bsrv.peers[i].open_by == by && bsrv.peers[i].open_bz == bz {
            g_sync_bpkt.clear();
            bedrock_packets::encode_inventory_slot(g_sync_bpkt, 1, slot_idx as u32, stack.item_id, stack.count);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            synced++;
        }
    }
    return synced;
}

// Live cross-edition shared furnace/blast_furnace/smoker progress + slot broadcast to all open viewers.
fn broadcast_shared_furnace_state(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    f:    container::FurnaceData&,
) -> i32 {
    var synced: i32 = 0;
    let cook_total = container::cook_time_for(f.kind);
    for &c in jsrv.conns {
        let is_furn_win = c.open_window_type == 14 || c.open_window_type == 10 || c.open_window_type == 22;
        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.open_window_id > 0 && is_furn_win
            && c.open_bx == f.x && c.open_by == f.y && c.open_bz == f.z {
            let wid = c.open_window_id;
            c.state_id++;
            g_sync_jpkt.clear();
            java_packets::encode_set_container_data(g_sync_jpkt, wid, 0, f.burn_ticks as i16);
            java_packets::encode_set_container_data(g_sync_jpkt, wid, 1, f.burn_max as i16);
            java_packets::encode_set_container_data(g_sync_jpkt, wid, 2, f.cook_ticks as i16);
            java_packets::encode_set_container_data(g_sync_jpkt, wid, 3, cook_total as i16);
            java_packets::encode_set_container_slot_stack(g_sync_jpkt, wid, c.state_id, 0, f.input);
            java_packets::encode_set_container_slot_stack(g_sync_jpkt, wid, c.state_id, 1, f.fuel);
            java_packets::encode_set_container_slot_stack(g_sync_jpkt, wid, c.state_id, 2, f.output);
            java_proto::send_conn(c, g_sync_jpkt);
            synced++;
        }
    }
    for i in bsrv.peers.len {
        if bsrv.peers[i].active && bsrv.peers[i].spawned && bsrv.peers[i].open_window_id == 2
            && bsrv.peers[i].open_bx == f.x && bsrv.peers[i].open_by == f.y && bsrv.peers[i].open_bz == f.z {
            g_sync_bpkt.clear();
            bedrock_packets::encode_container_set_data(g_sync_bpkt, 2, java_furnace_prop_to_bedrock(2), f.cook_ticks);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            bedrock_packets::encode_container_set_data(g_sync_bpkt, 2, java_furnace_prop_to_bedrock(0), f.burn_ticks);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            bedrock_packets::encode_container_set_data(g_sync_bpkt, 2, java_furnace_prop_to_bedrock(1), f.burn_max);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            bedrock_packets::encode_inventory_slot(g_sync_bpkt, 2, 0, f.input.item_id, f.input.count);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            bedrock_packets::encode_inventory_slot(g_sync_bpkt, 2, 1, f.fuel.item_id, f.fuel.count);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            g_sync_bpkt.clear();
            bedrock_packets::encode_inventory_slot(g_sync_bpkt, 2, 2, f.output.item_id, f.output.count);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            synced++;
        }
    }
    return synced;
}

// Force-close shared container UI on all Java & Bedrock viewers when a container block is broken.
fn broadcast_shared_container_close(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    bx:   i32,
    by:   i32,
    bz:   i32,
) -> i32 {
    var closed: i32 = 0;
    for &c in jsrv.conns {
        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.open_window_id > 0
            && c.open_bx == bx && c.open_by == by && c.open_bz == bz {
            g_sync_jpkt.clear();
            var cbody: u8[>..] = [];
            codec::write_i32(cbody, c.open_window_id);
            codec::frame_java_packet(g_sync_jpkt, 17, cbody); // CB 17 = minecraft:container_close
            java_proto::send_conn(c, g_sync_jpkt);
            c.open_window_id = 0;
            c.open_window_type = 0;
            closed++;
        }
    }
    for i in bsrv.peers.len {
        if bsrv.peers[i].active && bsrv.peers[i].spawned && bsrv.peers[i].open_window_id > 0
            && bsrv.peers[i].open_bx == bx && bsrv.peers[i].open_by == by && bsrv.peers[i].open_bz == bz {
            let wid = bsrv.peers[i].open_window_id;
            let ctype = bsrv.peers[i].open_container_type;
            g_sync_bpkt.clear();
            bedrock_packets::encode_container_close(g_sync_bpkt, wid, ctype, true);
            bedrock_proto::send_reliable(bsrv, i, g_sync_bpkt);
            bsrv.peers[i].open_window_id = 0;
            bsrv.peers[i].open_container_type = 0;
            closed++;
        }
    }
    return closed;
}
