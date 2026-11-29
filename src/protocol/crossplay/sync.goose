// Cross-edition world/environment broadcasts, event flushing, push physics, effects, and waypoints.
namespace crossplay;

import math;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.blockconv;
import entity.player;
import world.weather;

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

fn broadcast_tick_state(
    jsrv:       java_proto::Server&,
    tick_rate:  f32,
    is_frozen:  bool,
    step_ticks: i32,
) {
    var jpkt: u8[>..] = [];
    java_packets::encode_ticking_state(jpkt, tick_rate, is_frozen);
    java_packets::encode_ticking_step(jpkt, step_ticks);
    java_proto::broadcast_play(jsrv, jpkt);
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
        if jc.target_entity_id > 0 {
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].spawned && bsrv.peers[i].entity_id == jc.target_entity_id {
                    bedrock_proto::send_reliable(bsrv, i, bpkt);
                    break;
                }
            }
        } else {
            bedrock_proto::broadcast_game_packet(bsrv, bpkt);
        }
        relayed++;
    }
    jsrv.pending_chats.clear();

    for bc in bsrv.pending_chats {
        if bc.target_entity_id > 0 {
            var jp: u8[>..] = [];
            java_packets::encode_system_chat(jp, bc.text, false);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == bc.target_entity_id {
                    java_proto::send_conn(c, jp);
                    break;
                }
            }
        } else {
            java_proto::broadcast_system_chat(jsrv, bc.text);
        }
        relayed++;
    }
    bsrv.pending_chats.clear();

    // Relay Java block crack & destroy effects to Bedrock (LevelEvent 3600/3601/2001)
    for je in jsrv.pending_effects {
        var bpkt: u8[>..] = [];
        if je.kind == 1 {
            if je.data >= 10 {
                bedrock_packets::encode_level_event(bpkt, 3601, je.x, je.y, je.z, 0);
            } else {
                bedrock_packets::encode_level_event(bpkt, 3600, je.x, je.y, je.z, 2184);
            }
        } else if je.kind == 2 {
            let brid = blockconv::canonical_to_bedrock(je.data as u16) as! i32;
            bedrock_packets::encode_level_event(bpkt, 2001, je.x + 0.5, je.y + 0.5, je.z + 0.5, brid);
        }
        if bpkt.len > 0 {
            bedrock_proto::broadcast_game_packet(bsrv, bpkt);
            relayed++;
        }
    }
    jsrv.pending_effects.clear();

    // Relay Bedrock block crack & destroy effects to Java (BlockDestruction 0x05 + LevelEvent 2001)
    var jeff_wire: u8[>..] = [];
    for be in bsrv.pending_effects {
        if be.kind == 1 {
            java_packets::encode_block_destruction(jeff_wire, be.entity_id, be.x, be.y, be.z, be.data as u8);
            relayed++;
        } else if be.kind == 2 {
            java_packets::encode_level_event(jeff_wire, 2001, be.x, be.y, be.z, be.data, false);
            relayed++;
        }
    }
    if jeff_wire.len > 0 {
        java_proto::broadcast_play(jsrv, jeff_wire);
    }
    bsrv.pending_effects.clear();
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
    let push_radius: f64 = 0.9;
    let push_vert:   f64 = 1.8;
    let push_str:    f64 = 0.14;
    let push_max:    f64 = 0.15;
    for i in n {
        if !pmgr.players[i].online || !pmgr.players[i].alive || pmgr.players[i].gamemode == 3 { continue; }
        var j = i + 1;
        while j < n {
            if !pmgr.players[j].online || !pmgr.players[j].alive || pmgr.players[j].gamemode == 3 {
                j++;
                continue;
            }
            let dy = abs(pmgr.players[j].y - pmgr.players[i].y);
            if dy < push_vert {
                let dx = pmgr.players[j].x - pmgr.players[i].x;
                let dz = pmgr.players[j].z - pmgr.players[i].z;
                let dsq = dx * dx + dz * dz;
                if dsq < push_radius * push_radius && dsq >= 0.000001 {
                    let dist = sqrt(dsq);
                    let f = push_str * (1.0 - dist / push_radius);
                    if f > 0.0 {
                        var vx = (dx / dist) * f;
                        var vz = (dz / dist) * f;
                        if vx > push_max { vx = push_max; } else if vx < -push_max { vx = -push_max; }
                        if vz > push_max { vz = push_max; } else if vz < -push_max { vz = -push_max; }
                        if pmgr.players[i].on_ground {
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
        var cur_mask: u32 = 0;
        for eff in p.effects {
            if eff.effect_id >= 1 && eff.effect_id <= 27 && eff.duration_ticks > 0 {
                let bit: u32 = 1 << eff.effect_id;
                cur_mask = cur_mask | bit;
                if (p.synced_effect_mask & bit) == 0 {
                    match p.edition {
                        Java => {
                            java_proto::send_mob_effect(jsrv, p.entity_id, eff.effect_id, eff.amplifier, eff.duration_ticks, false);
                        },
                        Bedrock => {
                            var dur_sec = eff.duration_ticks / 20;
                            if dur_sec < 1 { dur_sec = 1; }
                            bedrock_proto::send_mob_effect(bsrv, p.entity_id, 1, eff.effect_id, eff.amplifier, dur_sec, tick);
                        },
                    }
                }
            }
        }
        let removed = p.synced_effect_mask & (~cur_mask);
        if removed != 0 {
            var eid: u32 = 1;
            while eid <= 27 {
                if (removed & (1 << eid)) != 0 {
                    match p.edition {
                        Java => {
                            java_proto::send_mob_effect(jsrv, p.entity_id, eid as i32, 0, 0, true);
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
    }
}

// Synchronize Java 26.3 Locator Bar waypoints (CB_PLAY_WAYPOINT 141) across all online players
// (Java + Bedrock targets visible to Java viewers; sneaking/spectator/offline targets untracked).
fn sync_locator_bar(
    jsrv:    java_proto::Server&,
    pmgr:    player::Manager&,
    enabled: bool,
) -> i32 {
    if !enabled { return 0; }
    var sent: i32 = 0;
    for &c in jsrv.conns {
        if c.state != java_proto::ConnState.Play || c.player_idx < 0 || c.player_idx >= pmgr.players.len {
            continue;
        }
        var wire: u8[>..] = [];
        for i in pmgr.players.len {
            if i == c.player_idx { continue; }
            let target = pmgr.players[i];
            if target.online && target.alive && !target.sneaking && target.gamemode != 3 {
                java_packets::encode_waypoint_track(wire, target.uuid, floor(target.x) as i32, floor(target.y) as i32, floor(target.z) as i32);
                sent++;
            } else {
                java_packets::encode_waypoint_untrack(wire, target.uuid);
            }
        }
        if wire.len > 0 {
            java_proto::send_conn(c, wire);
        }
    }
    return sent;
}
