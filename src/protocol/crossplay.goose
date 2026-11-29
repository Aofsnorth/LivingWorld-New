// Cross-edition synchronization bridge: fans out block updates, chat, time,
// weather, relit chunks, sounds, cracks, explosions, mobs, drops, XP, and player
// movement natively across both Java TCP (777) and Bedrock UDP/RakNet (2225) sessions.
namespace crossplay;

import std;
import math;
import core.version;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.blockconv;
import protocol.skinbridge;
import gameplay.blocks;
import entity.drops;
import entity.falling;
import gameplay.container;
import gameplay.experience;
import entity.player;
import entity.mob;
import entity.sound;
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

fn armor_sig(p: player::Player&) -> u64 {
    let b: u64 = p.inventory[36].item_id;
    let l: u64 = p.inventory[37].item_id;
    let c: u64 = p.inventory[38].item_id;
    let h: u64 = p.inventory[39].item_id;
    return b | (l << 16) | (c << 32) | (h << 48);
}

// Synchronize cross-edition player visibility (join/leave), smooth 20Hz positions,
// and pose/metadata flags (sneaking, sprinting, swimming, on_fire):
// Java clients see Bedrock players, Bedrock clients see Java players.
fn has_java_viewer(jsrv: java_proto::Server&) -> bool {
    for c in jsrv.conns {
        if c.fd >= 0 && c.state == java_proto::ConnState.Play { return true; }
    }
    return false;
}

fn sync_player_positions(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
    tick: u64,
) {
    let keepalive_sync = (tick % 20) == 0;
    let java_present = has_java_viewer(jsrv);
    for &p in pmgr.players {
        match p.edition {
            Bedrock => {
                if p.online {
                    if p.skin_java_pending && p.skin_rgba.len > 0 && p.skin_width > 0 && p.skin_height > 0 && java_present && jsrv.port != 39255 && jsrv.port != 39355 {
                        p.skin_java_pending = false;
                        var tval: u8[>..] = [];
                        var tsig: u8[>..] = [];
                        if skinbridge::upload_mineskin_png(
                            skinbridge::g_cache,
                            p.skin_rgba,
                            p.skin_width as i32,
                            p.skin_height as i32,
                            p.skin_slim,
                            jsrv.mineskin_api_key,
                            tval,
                            tsig,
                        ) && tval.len > 0 && tval.len <= 1024 && tsig.len <= 1024 {
                            p.skin_tex_val.clear();
                            for i in tval.len { p.skin_tex_val.push(tval[i]); }
                            p.skin_tex_sig.clear();
                            for i in tsig.len { p.skin_tex_sig.push(tsig[i]); }
                            if p.java_spawned {
                                var jref: u8[>..] = [];
                                java_packets::encode_remove_entity(jref, p.entity_id);
                                java_packets::encode_player_info_remove(jref, p.uuid);
                                java_packets::encode_player_info_add(jref, p);
                                java_packets::encode_spawn_player_entity(jref, p);
                                java_packets::encode_player_metadata(jref, p);
                                let hs_r = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                                java_packets::encode_set_equipment(jref, p.entity_id, 0, p.inventory[hs_r]);
                                java_packets::encode_set_equipment(jref, p.entity_id, 1, player::offhand_item(p));
                                java_packets::encode_set_equipment(jref, p.entity_id, 2, p.inventory[36]);
                                java_packets::encode_set_equipment(jref, p.entity_id, 3, p.inventory[37]);
                                java_packets::encode_set_equipment(jref, p.entity_id, 4, p.inventory[38]);
                                java_packets::encode_set_equipment(jref, p.entity_id, 5, p.inventory[39]);
                                java_proto::broadcast_play(jsrv, jref);
                            }
                        }
                    }
                    if !p.java_spawned {
                        var jjoin: u8[>..] = [];
                        java_packets::encode_player_info_add(jjoin, p);
                        java_packets::encode_spawn_player_entity(jjoin, p);
                        java_packets::encode_player_metadata(jjoin, p);
                        let hs0 = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                        let hst0 = p.inventory[hs0];
                        let off0 = player::offhand_item(p);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 0, hst0);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 1, off0);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 2, p.inventory[36]);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 3, p.inventory[37]);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 4, p.inventory[38]);
                        java_packets::encode_set_equipment(jjoin, p.entity_id, 5, p.inventory[39]);
                        java_proto::broadcast_play(jsrv, jjoin);
                        var jmsg: u8[>..] = [];
                        format(jmsg, p.username, " joined the game");
                        java_proto::broadcast_system_chat_colored(jsrv, jmsg, "yellow");
                        p.java_spawned = true;
                        p.meta_dirty = false;
                        p.last_sync_held_id = hst0.item_id;
                        p.last_sync_held_cnt = hst0.count;
                        p.last_sync_off_id = off0.item_id;
                        p.last_sync_off_cnt = off0.count;
                        p.last_sync_armor_sig = armor_sig(p);
                        p.last_sync_x = p.x;
                        p.last_sync_y = p.y;
                        p.last_sync_z = p.z;
                        p.last_sync_yaw = p.yaw;
                        p.last_sync_pitch = p.pitch;
                        p.last_sync_ground = p.on_ground;
                    } else {
                        let moved = p.x != p.last_sync_x || p.y != p.last_sync_y || p.z != p.last_sync_z;
                        let rotated = p.yaw != p.last_sync_yaw || p.pitch != p.last_sync_pitch || p.on_ground != p.last_sync_ground;
                        if moved || keepalive_sync {
                            var jmv: u8[>..] = [];
                            java_packets::encode_entity_position_sync(jmv, p.entity_id, p.x, p.y, p.z, p.yaw, p.pitch, p.on_ground);
                            java_packets::encode_rotate_head(jmv, p.entity_id, p.yaw);
                            java_proto::broadcast_play(jsrv, jmv);
                        } else if rotated {
                            var jrot: u8[>..] = [];
                            java_packets::encode_move_entity_rot(jrot, p.entity_id, p.yaw, p.pitch, p.on_ground);
                            java_packets::encode_rotate_head(jrot, p.entity_id, p.yaw);
                            java_proto::broadcast_play(jsrv, jrot);
                        }
                        if moved || rotated {
                            p.last_sync_x = p.x;
                            p.last_sync_y = p.y;
                            p.last_sync_z = p.z;
                            p.last_sync_yaw = p.yaw;
                            p.last_sync_pitch = p.pitch;
                            p.last_sync_ground = p.on_ground;
                        }
                        if p.meta_dirty {
                            var jmeta: u8[>..] = [];
                            java_packets::encode_player_metadata(jmeta, p);
                            java_proto::broadcast_play(jsrv, jmeta);
                            p.meta_dirty = false;
                        }
                        let hsb = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                        let hstb = p.inventory[hsb];
                        if hstb.item_id != p.last_sync_held_id || hstb.count != p.last_sync_held_cnt {
                            var jeq: u8[>..] = [];
                            java_packets::encode_set_equipment(jeq, p.entity_id, 0, hstb);
                            java_proto::broadcast_play(jsrv, jeq);
                            p.last_sync_held_id = hstb.item_id;
                            p.last_sync_held_cnt = hstb.count;
                        }
                        let offb = player::offhand_item(p);
                        if offb.item_id != p.last_sync_off_id || offb.count != p.last_sync_off_cnt {
                            var joff: u8[>..] = [];
                            java_packets::encode_set_equipment(joff, p.entity_id, 1, offb);
                            java_proto::broadcast_play(jsrv, joff);
                            p.last_sync_off_id = offb.item_id;
                            p.last_sync_off_cnt = offb.count;
                        }
                        let asig_b = armor_sig(p);
                        if asig_b != p.last_sync_armor_sig {
                            var jarm: u8[>..] = [];
                            java_packets::encode_set_equipment(jarm, p.entity_id, 2, p.inventory[36]);
                            java_packets::encode_set_equipment(jarm, p.entity_id, 3, p.inventory[37]);
                            java_packets::encode_set_equipment(jarm, p.entity_id, 4, p.inventory[38]);
                            java_packets::encode_set_equipment(jarm, p.entity_id, 5, p.inventory[39]);
                            java_proto::broadcast_play(jsrv, jarm);
                            p.last_sync_armor_sig = asig_b;
                        }
                        if p.pending_swing {
                            var jsw: u8[>..] = [];
                            java_packets::encode_entity_animation(jsw, p.entity_id, 0);
                            java_proto::broadcast_play(jsrv, jsw);
                            p.pending_swing = false;
                        }
                    }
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
                        var bad: u8[>..] = [];
                        bedrock_packets::encode_set_actor_data_player(
                            bad,
                            p.entity_id as! u64,
                            p.air_supply,
                            p.breathing,
                            p.sneaking,
                            p.sprinting,
                            p.swimming,
                            p.on_fire,
                            tick,
                        );
                        bedrock_proto::broadcast_game_packet(bsrv, bad);
                        let hsj0 = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                        let hstj0 = p.inventory[hsj0];
                        let offj0 = player::offhand_item(p);
                        var beq0: u8[>..] = [];
                        bedrock_packets::encode_mob_equipment(beq0, p.entity_id as! u64, hstj0.item_id, hstj0.count, hsj0, hsj0, 0);
                        bedrock_proto::broadcast_game_packet(bsrv, beq0);
                        var boff0: u8[>..] = [];
                        bedrock_packets::encode_mob_equipment(boff0, p.entity_id as! u64, offj0.item_id, offj0.count, 0, 0, 119);
                        bedrock_proto::broadcast_game_packet(bsrv, boff0);
                        var barm0: u8[>..] = [];
                        bedrock_packets::encode_mob_armour_equipment(
                            barm0,
                            p.entity_id as! u64,
                            p.inventory[39].item_id,
                            p.inventory[38].item_id,
                            p.inventory[37].item_id,
                            p.inventory[36].item_id,
                        );
                        bedrock_proto::broadcast_game_packet(bsrv, barm0);
                        p.bedrock_spawned = true;
                        p.meta_dirty = false;
                        p.last_sync_held_id = hstj0.item_id;
                        p.last_sync_held_cnt = hstj0.count;
                        p.last_sync_off_id = offj0.item_id;
                        p.last_sync_off_cnt = offj0.count;
                        p.last_sync_armor_sig = armor_sig(p);
                        p.last_sync_x = p.x;
                        p.last_sync_y = p.y;
                        p.last_sync_z = p.z;
                        p.last_sync_yaw = p.yaw;
                        p.last_sync_pitch = p.pitch;
                        p.last_sync_ground = p.on_ground;
                    } else {
                        let changed = p.x != p.last_sync_x
                            || p.y != p.last_sync_y
                            || p.z != p.last_sync_z
                            || p.yaw != p.last_sync_yaw
                            || p.pitch != p.last_sync_pitch
                            || p.on_ground != p.last_sync_ground;
                        if changed || keepalive_sync {
                            var bmv: u8[>..] = [];
                            bedrock_packets::encode_move_player_tick(
                                bmv,
                                p.entity_id as! u64,
                                p.x as f32,
                                (p.y + 1.62) as f32,
                                p.z as f32,
                                p.pitch,
                                p.yaw,
                                p.on_ground,
                                tick,
                            );
                            bedrock_proto::broadcast_game_packet(bsrv, bmv);
                            p.last_sync_x = p.x;
                            p.last_sync_y = p.y;
                            p.last_sync_z = p.z;
                            p.last_sync_yaw = p.yaw;
                            p.last_sync_pitch = p.pitch;
                            p.last_sync_ground = p.on_ground;
                        }
                        if p.meta_dirty {
                            var bad: u8[>..] = [];
                            bedrock_packets::encode_set_actor_data_player(
                                bad,
                                p.entity_id as! u64,
                                p.air_supply,
                                p.breathing,
                                p.sneaking,
                                p.sprinting,
                                p.swimming,
                                p.on_fire,
                                tick,
                            );
                            bedrock_proto::broadcast_game_packet(bsrv, bad);
                            p.meta_dirty = false;
                        }
                        let hsj = if p.selected_slot < 9 { p.selected_slot } else { 0 };
                        let hstj = p.inventory[hsj];
                        if hstj.item_id != p.last_sync_held_id || hstj.count != p.last_sync_held_cnt {
                            var beq: u8[>..] = [];
                            bedrock_packets::encode_mob_equipment(beq, p.entity_id as! u64, hstj.item_id, hstj.count, hsj, hsj, 0);
                            bedrock_proto::broadcast_game_packet(bsrv, beq);
                            p.last_sync_held_id = hstj.item_id;
                            p.last_sync_held_cnt = hstj.count;
                        }
                        let offj = player::offhand_item(p);
                        if offj.item_id != p.last_sync_off_id || offj.count != p.last_sync_off_cnt {
                            var boff: u8[>..] = [];
                            bedrock_packets::encode_mob_equipment(boff, p.entity_id as! u64, offj.item_id, offj.count, 0, 0, 119);
                            bedrock_proto::broadcast_game_packet(bsrv, boff);
                            p.last_sync_off_id = offj.item_id;
                            p.last_sync_off_cnt = offj.count;
                        }
                        let asig_j = armor_sig(p);
                        if asig_j != p.last_sync_armor_sig {
                            var barm: u8[>..] = [];
                            bedrock_packets::encode_mob_armour_equipment(
                                barm,
                                p.entity_id as! u64,
                                p.inventory[39].item_id,
                                p.inventory[38].item_id,
                                p.inventory[37].item_id,
                                p.inventory[36].item_id,
                            );
                            bedrock_proto::broadcast_game_packet(bsrv, barm);
                            p.last_sync_armor_sig = asig_j;
                        }
                        if p.pending_swing {
                            var bsw: u8[>..] = [];
                            bedrock_packets::encode_animate(bsw, bedrock_packets::ANIMATE_SWING_ARM, p.entity_id as! u64, "attack");
                            bedrock_proto::broadcast_game_packet(bsrv, bsw);
                            p.pending_swing = false;
                        }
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
        if !p.pending_kb && !p.pending_hurt && !p.pending_crit && !p.pending_shield_block { continue; }
        if p.pending_hurt {
            var jhurt: u8[>..] = [];
            java_packets::encode_hurt_animation(jhurt, p.entity_id, p.pending_hurt_yaw);
            java_proto::broadcast_play(jsrv, jhurt);
            var bhurt: u8[>..] = [];
            bedrock_packets::encode_actor_event(bhurt, p.entity_id as! u64, 2, 0);
            bedrock_proto::broadcast_game_packet(bsrv, bhurt);
            if !p.alive || p.health <= 0.0 {
                var jdie: u8[>..] = [];
                java_packets::encode_entity_event(jdie, p.entity_id, 3);
                java_proto::broadcast_play(jsrv, jdie);
                var bdie: u8[>..] = [];
                bedrock_packets::encode_actor_event(bdie, p.entity_id as! u64, 3, 0);
                bedrock_proto::broadcast_game_packet(bsrv, bdie);
            }
        }
        if p.pending_crit {
            var jcrit: u8[>..] = [];
            java_packets::encode_animate_effect(jcrit, p.entity_id, 4);
            java_proto::broadcast_play(jsrv, jcrit);
            var bcrit: u8[>..] = [];
            bedrock_packets::encode_animate(bcrit, 4, p.entity_id as! u64, "");
            bedrock_proto::broadcast_game_packet(bsrv, bcrit);
        }
        if p.pending_shield_block {
            var jblk: u8[>..] = [];
            java_packets::encode_entity_event(jblk, p.entity_id, 29);
            java_proto::broadcast_play(jsrv, jblk);
            var bblk: u8[>..] = [];
            bedrock_packets::encode_play_sound(bblk, "item.shield.block", p.x as f32, p.y as f32, p.z as f32, 1.0, 1.0);
            bedrock_proto::broadcast_game_packet(bsrv, bblk);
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
        if p.pending_hurt {
            match p.edition {
                Java => {
                    java_proto::sync_player_health(jsrv, p.entity_id, p);
                },
                Bedrock => {
                    bedrock_proto::sync_player_vitals(bsrv, p, tick, false, true);
                },
            }
        }
        p.pending_kb = false;
        p.pending_hurt = false;
        p.pending_crit = false;
        p.pending_shield_block = false;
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

// Bedrock MoveActorDelta/MoveActorAbsolute position item entities at their AABB center (feet_y + 0.125),
// whereas AddItemActor uses feet_y (matches Dragonfly/PocketMine ItemEntity NetworkOffset).
// Bedrock falling blocks use center_y = feet_y + 0.49 on both AddActor and MoveActorDelta.
const BEDROCK_ITEM_Y_OFFSET:    f64 = 0.125;
const BEDROCK_FALLING_Y_OFFSET: f64 = 0.49;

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

// Broadcast newly spawned FallingBlock entities (sand, gravel, concrete powder, anvil)
// right after their source block becomes AIR and before their first physics tick.
fn sync_new_falling_blocks(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    fstore: falling::Store&,
) {
    var jwire: u8[>..] = [];
    for &fb in fstore.blocks {
        if !fb.alive || fb.spawned_net { continue; }
        let jstate = blockconv::canonical_to_java(fb.block_state);
        java_packets::encode_spawn_falling_block(jwire, fb.id as i32, fb.x, fb.y, fb.z, jstate);
        var bpkt: u8[>..] = [];
        bedrock_packets::encode_add_actor_falling_block(
            bpkt,
            fb.id,
            fb.block_state,
            fb.x as f32,
            (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
            fb.z as f32,
        );
        bedrock_proto::broadcast_game_packet(bsrv, bpkt);
        fb.spawned_net = true;
    }
    if jwire.len > 0 {
        java_proto::broadcast_play(jsrv, jwire);
    }
}

// Synchronize active FallingBlock 20Hz motion (Bedrock MoveActorDelta ticks=1) and removal
// after landing/breaking (Java simulates falling-block gravity locally from SpawnEntity).
fn sync_falling_blocks(
    jsrv:   java_proto::Server&,
    bsrv:   bedrock_proto::Server&,
    fstore: falling::Store&,
) {
    var jwire: u8[>..] = [];
    for &fb in fstore.blocks {
        if fb.alive {
            if !fb.spawned_net {
                let jstate = blockconv::canonical_to_java(fb.block_state);
                java_packets::encode_spawn_falling_block(jwire, fb.id as i32, fb.x, fb.y, fb.z, jstate);
                var bpkt: u8[>..] = [];
                bedrock_packets::encode_add_actor_falling_block(
                    bpkt,
                    fb.id,
                    fb.block_state,
                    fb.x as f32,
                    (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
                    fb.z as f32,
                );
                bedrock_proto::broadcast_game_packet(bsrv, bpkt);
                fb.spawned_net = true;
            } else {
                var bmv: u8[>..] = [];
                bedrock_packets::encode_move_actor_delta_pos(
                    bmv,
                    fb.id as! u64,
                    fb.x as f32,
                    (fb.y + BEDROCK_FALLING_Y_OFFSET) as f32,
                    fb.z as f32,
                    false,
                    false,
                    1,
                );
                bedrock_proto::broadcast_game_packet(bsrv, bmv);
            }
        } else if fb.spawned_net && !fb.despawn_notified {
            java_packets::encode_remove_entity(jwire, fb.id as i32);
            var brem: u8[>..] = [];
            bedrock_packets::encode_remove_actor(brem, fb.id);
            bedrock_proto::broadcast_game_packet(bsrv, brem);
            fb.despawn_notified = true;
        }
    }
    if jwire.len > 0 {
        java_proto::broadcast_play(jsrv, jwire);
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

fn broadcast_system_message(jsrv: java_proto::Server&, bsrv: bedrock_proto::Server&, message: const u8[:]) {
    java_proto::broadcast_system_chat(jsrv, message);
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_text(bpkt, 0, "", message);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn kick_player(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    reason:   const u8[:],
) -> bool {
    if java_proto::kick_player(jsrv, pmgr, username, reason) { return true; }
    return bedrock_proto::kick_player(bsrv, pmgr, username, reason);
}

fn sync_player_gamemode(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    is_op:    bool,
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            var pkt: u8[>..] = [];
            java_packets::encode_game_event(pkt, 3, p.gamemode);
            java_packets::encode_player_abilities(pkt, p.gamemode);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, pkt);
                    break;
                }
            }
        },
        Bedrock => {
            var gt: u8[>..] = [];
            bedrock_packets::encode_set_player_game_type(gt, p.gamemode);
            var ab: u8[>..] = [];
            bedrock_packets::encode_update_abilities(ab, p.entity_id, p.gamemode, is_op);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, gt);
                    bedrock_proto::send_reliable(bsrv, i, ab);
                    break;
                }
            }
        },
    }
}

fn sync_player_teleport(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    player::mark_server_teleport(pmgr.players[pidx], p.x, p.y, p.z, 1000000000);
    match p.edition {
        Java => {
            var tp: u8[>..] = [];
            java_packets::encode_sync_player_pos(tp, p.x, p.y, p.z, p.yaw, p.pitch, 998);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, tp);
                    break;
                }
            }
        },
        Bedrock => {
            var tp: u8[>..] = [];
            bedrock_packets::encode_move_player_teleport(
                tp,
                p.entity_id as! u64,
                p.x as f32,
                (p.y + 1.62) as f32,
                p.z as f32,
                p.pitch,
                p.yaw,
            );
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, tp);
                    break;
                }
            }
        },
    }
}

fn sync_player_inventory_by_name(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 || !pmgr.players[pidx].online { return; }
    match pmgr.players[pidx].edition {
        Java => { java_proto::sync_player_hotbar(jsrv, pmgr.players[pidx].entity_id, pmgr.players[pidx]); },
        Bedrock => { bedrock_proto::sync_player_inventory(bsrv, pmgr.players[pidx].entity_id, pmgr.players[pidx]); },
    }
}

fn sync_player_xp(
    jsrv:     java_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            var xp: u8[>..] = [];
            java_packets::encode_set_experience(xp, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, xp);
                    break;
                }
            }
        },
        Bedrock => {},
    }
}

fn send_private_message(
    jsrv:     java_proto::Server&,
    bsrv:     bedrock_proto::Server&,
    pmgr:     player::Manager&,
    username: const u8[:],
    message:  const u8[:],
) {
    let pidx = player::find_by_name(pmgr, username);
    if pidx < 0 { return; }
    let p = pmgr.players[pidx];
    if !p.online { return; }
    match p.edition {
        Java => {
            var pkt: u8[>..] = [];
            java_packets::encode_system_chat(pkt, message, false);
            for &c in jsrv.conns {
                if c.fd >= 0 && c.entity_id == p.entity_id {
                    java_proto::send_conn(c, pkt);
                    break;
                }
            }
        },
        Bedrock => {
            var pkt: u8[>..] = [];
            bedrock_packets::encode_text(pkt, 0, "", message);
            for i in bsrv.peers.len {
                if bsrv.peers[i].active && bsrv.peers[i].player_idx == pidx {
                    bedrock_proto::send_reliable(bsrv, i, pkt);
                    break;
                }
            }
        },
    }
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
