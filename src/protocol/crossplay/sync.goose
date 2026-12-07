// Cross-edition event flushing (Java <-> Bedrock blocks, chat, effects, boats, shared containers, PL9).
//
// Invariants:
// - `flush_cross_edition_events` always drains `pending_blocks`, `pending_chats`, and
//   `pending_effects` on both servers even when the opposite edition has no active viewers,
//   preventing unbounded queue buildup.
// - Uses module-level scratch buffers (`g_sync_jpkt`, `g_sync_bpkt`) for allocation-free relay.
namespace crossplay;

import core.version;
import protocol.codec;
import protocol.java;
import protocol.java_packets;
import protocol.java_packets.damage_feedback;
import protocol.bedrock;
import protocol.bedrock_packets;
import protocol.blockconv;
import protocol.crossplay.common;
import protocol.crossplay.players_combat;
import protocol.crossplay.sync_world;
import protocol.crossplay.sync_containers;
import protocol.crossplay.sync_player_state;
import protocol.crossplay.chat_pl9;
import entity.boat;
import entity.player;
import entity.sound;
import gameplay.blocks;
import gameplay.item;
import world.redstone;

const RELAY_EFFECT_CRACK:           u8  = 1;
const RELAY_EFFECT_DESTROY:         u8  = 2;
const RELAY_EFFECT_STEP:            u8  = 3;
const RELAY_EFFECT_BELL:            u8  = 4;
const RELAY_EFFECT_DOOR:            u8  = 5;
const RELAY_EFFECT_ENTITY_HURT:     u8  = 6;
const RELAY_HURT_FLAG_FATAL:        i32 = 1;
const RELAY_HURT_FLAG_BIG_FALL:     i32 = 2;
const RELAY_HURT_FLAG_SMALL_FALL:   i32 = 4;
const RELAY_HURT_FLAG_CRIT:         i32 = 8;
const RELAY_HURT_FLAG_SYNC_BEDROCK: i32 = 16;
const RELAY_CRACK_CLEAR_STAGE:      i32 = 10;
const BEDROCK_CRACK_DEFAULT_RATE:   i32 = 2184;
const JAVA_LEVEL_EVENT_DESTROY:     i32 = 2001;
const JAVA_SOUND_CAT_PLAYER:        i32 = 7;
const JAVA_BLOCK_EVENT_BELL_RING:   u8  = 1;
const BEDROCK_BOAT_LINK_RIDER:      u8  = 1;
const BEDROCK_BOAT_LINK_REMOVE:     u8  = 0;

fn relay_java_hurt_to_bedrock(bsrv: bedrock_proto::Server&, je: java_proto::JavaEffectRelay) {
    let is_fatal = (je.data & RELAY_HURT_FLAG_FATAL) != 0;
    let is_big_fall = (je.data & RELAY_HURT_FLAG_BIG_FALL) != 0;
    let is_small_fall = (je.data & RELAY_HURT_FLAG_SMALL_FALL) != 0;
    let is_crit = (je.data & RELAY_HURT_FLAG_CRIT) != 0;
    g_sync_bpkt.clear();
    bedrock_packets::encode_actor_event(g_sync_bpkt, je.entity_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
    bedrock_proto::broadcast_game_packet_dim(bsrv, je.dim, g_sync_bpkt);
    if is_big_fall {
        g_sync_bpkt.clear();
        bedrock_packets::encode_play_sound(g_sync_bpkt, "damage.fallbig", je.x + 0.5, je.y, je.z + 0.5, 1.0, 1.0);
        bedrock_proto::broadcast_game_packet_dim(bsrv, je.dim, g_sync_bpkt);
    } else if is_small_fall {
        g_sync_bpkt.clear();
        bedrock_packets::encode_play_sound(g_sync_bpkt, "damage.fallsmall", je.x + 0.5, je.y, je.z + 0.5, 1.0, 1.0);
        bedrock_proto::broadcast_game_packet_dim(bsrv, je.dim, g_sync_bpkt);
    }
    if is_crit {
        g_sync_bpkt.clear();
        bedrock_packets::encode_animate(g_sync_bpkt, BEDROCK_ANIMATE_CRIT, je.entity_id as! u64, "");
        bedrock_proto::broadcast_game_packet_dim(bsrv, je.dim, g_sync_bpkt);
    }
    if is_fatal {
        g_sync_bpkt.clear();
        bedrock_packets::encode_actor_event(g_sync_bpkt, je.entity_id as! u64, bedrock_packets::ACTOR_EVENT_DEATH, 0);
        bedrock_proto::broadcast_game_packet_dim(bsrv, je.dim, g_sync_bpkt);
    }
    g_sync_bpkt.clear();
}

fn encode_bedrock_hurt_relay_to_java(out: u8[>..]&, be: bedrock_proto::BedrockEffectRelay) {
    let bx = be.x + 0.5;
    let by: f64 = be.y;
    let bz = be.z + 0.5;
    let is_fatal = (be.data & RELAY_HURT_FLAG_FATAL) != 0;
    let is_big_fall = (be.data & RELAY_HURT_FLAG_BIG_FALL) != 0;
    let is_small_fall = (be.data & RELAY_HURT_FLAG_SMALL_FALL) != 0;
    let is_crit = (be.data & RELAY_HURT_FLAG_CRIT) != 0;
    if is_big_fall {
        java_packets::encode_registered_player_sound(out, java_packets::SOUND_EVENT_PLAYER_BIG_FALL, bx, by, bz, 1.0, 1.0, 0);
    } else if is_small_fall {
        java_packets::encode_registered_player_sound(out, java_packets::SOUND_EVENT_PLAYER_SMALL_FALL, bx, by, bz, 1.0, 1.0, 0);
    }
    let dtype = if is_big_fall || is_small_fall { java_packets::DAMAGE_TYPE_FALL } else { java_packets::DAMAGE_TYPE_GENERIC };
    java_packets::encode_contact_damage_event(out, be.entity_id, dtype);
    let hurt_snd = if is_fatal { java_packets::SOUND_EVENT_PLAYER_DEATH } else { java_packets::SOUND_EVENT_PLAYER_HURT };
    java_packets::encode_registered_player_sound(out, hurt_snd, bx, by, bz, 1.0, 1.0, 0);
    if is_crit {
        java_packets::encode_animate_effect(out, be.entity_id, JAVA_ANIMATE_CRIT);
    }
    if is_fatal {
        java_packets::encode_entity_event(out, be.entity_id, java_packets::ENTITY_EVENT_DEATH);
    }
}

fn relay_boat_event_to_bedrock(bsrv: bedrock_proto::Server&, ev: boat::SyncEvent) {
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
        bedrock_packets::encode_set_actor_link(g_sync_bpkt, ev.entity_id, ev.passenger_id, BEDROCK_BOAT_LINK_RIDER);
    } else if ev.kind == boat::EV_DISMOUNT {
        if ev.passenger_id > 0 {
            bedrock_packets::encode_set_actor_link(g_sync_bpkt, ev.entity_id, ev.passenger_id, BEDROCK_BOAT_LINK_REMOVE);
        }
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
        bedrock_packets::encode_actor_event(g_sync_bpkt, ev.entity_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
        bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_sync_bpkt);
        g_sync_bpkt.clear();
        bedrock_packets::encode_play_sound(g_sync_bpkt, "hit.wood", ev.x as f32, ev.y as f32, ev.z as f32, 0.8, 1.0);
    } else if ev.kind == boat::EV_REMOVE {
        if ev.passenger_id > 0 {
            bedrock_packets::encode_set_actor_link(g_sync_bpkt, ev.entity_id, ev.passenger_id, BEDROCK_BOAT_LINK_REMOVE);
            bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_sync_bpkt);
            g_sync_bpkt.clear();
        }
        bedrock_packets::encode_remove_actor(g_sync_bpkt, ev.entity_id);
        bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_sync_bpkt);
        g_sync_bpkt.clear();
        bedrock_packets::encode_play_sound(g_sync_bpkt, "dig.wood", ev.x as f32, ev.y as f32, ev.z as f32, 0.8, 1.0);
    }
    if g_sync_bpkt.len > 0 {
        bedrock_proto::broadcast_game_packet_dim(bsrv, ev.dim, g_sync_bpkt);
    }
}

var g_sync_pass_body: u8[>..] = [];

// Clientbound SetPassengers with 2 active riders (Java 26.3 replaces the entire passenger list per packet).
fn encode_set_passengers_pair(out: u8[>..]&, vehicle_id: i32, p1: i32, p2: i32) {
    g_sync_pass_body.clear();
    codec::write_i32(g_sync_pass_body, vehicle_id);
    codec::write_i32(g_sync_pass_body, 2);
    codec::write_i32(g_sync_pass_body, p1);
    codec::write_i32(g_sync_pass_body, p2);
    codec::frame_java_packet(out, java_packets::CB_PLAY_SET_PASSENGERS, g_sync_pass_body);
}

fn encode_boat_event_to_java(ev: boat::SyncEvent) {
    g_sync_jpkt.clear();
    if ev.kind == boat::EV_SPAWN {
        g_sync_iname.clear();
        item::append_name(ev.item_id, g_sync_iname);
        let etype = java_packets::java_boat_entity_type(g_sync_iname);
        java_packets::encode_spawn_java_boat(g_sync_jpkt, ev.entity_id, etype, ev.x, ev.y, ev.z, ev.yaw);
    } else if ev.kind == boat::EV_MOUNT {
        let bidx = boat::find_by_entity_id_dim(ev.dim, ev.entity_id);
        if bidx >= 0 && bidx < boat::g_boats.len {
            let p1 = boat::g_boats[bidx].passenger_id;
            let p2 = boat::g_boats[bidx].second_passenger_id;
            if p1 > 0 && p2 > 0 && p1 != p2 {
                encode_set_passengers_pair(g_sync_jpkt, ev.entity_id, p1, p2);
            } else if p1 > 0 {
                java_packets::encode_set_passengers(g_sync_jpkt, ev.entity_id, p1);
            } else if p2 > 0 {
                java_packets::encode_set_passengers(g_sync_jpkt, ev.entity_id, p2);
            } else {
                java_packets::encode_set_passengers(g_sync_jpkt, ev.entity_id, ev.passenger_id);
            }
        } else {
            java_packets::encode_set_passengers(g_sync_jpkt, ev.entity_id, ev.passenger_id);
        }
    } else if ev.kind == boat::EV_DISMOUNT {
        var remaining: i32 = 0;
        let bidx = boat::find_by_entity_id_dim(ev.dim, ev.entity_id);
        if bidx >= 0 && bidx < boat::g_boats.len {
            let p1 = boat::g_boats[bidx].passenger_id;
            let p2 = boat::g_boats[bidx].second_passenger_id;
            if p1 > 0 && p1 != ev.passenger_id {
                remaining = p1;
            } else if p2 > 0 && p2 != ev.passenger_id {
                remaining = p2;
            }
        }
        java_packets::encode_set_passengers(g_sync_jpkt, ev.entity_id, remaining);
    } else if ev.kind == boat::EV_MOVE {
        java_packets::encode_entity_teleport(g_sync_jpkt, ev.entity_id, ev.x, ev.y, ev.z, ev.yaw, 0.0, true);
    } else if ev.kind == boat::EV_HURT {
        java_packets::encode_hurt_animation(g_sync_jpkt, ev.entity_id, 0.0);
        java_packets::encode_sound(g_sync_jpkt, "minecraft:block.wood.hit", JAVA_SOUND_CAT_PLAYER, ev.x, ev.y, ev.z, 0.8, 1.0, 0);
    } else if ev.kind == boat::EV_REMOVE {
        if ev.passenger_id > 0 {
            java_packets::encode_set_passengers(g_sync_jpkt, ev.entity_id, 0);
        }
        java_packets::encode_remove_entity(g_sync_jpkt, ev.entity_id);
        java_packets::encode_sound(g_sync_jpkt, "minecraft:block.wood.break", JAVA_SOUND_CAT_PLAYER, ev.x, ev.y, ev.z, 0.8, 1.0, 0);
    }
}

// Dimension-filtered cross-edition event flush (filters boat lifecycle and Bedrock->Java block/effect relays by dim).
fn flush_cross_edition_events_dim(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) -> i32 {
    let has_events = boat::g_sync_events.len > 0
        || bsrv.pending_blocks.len > 0
        || bsrv.pending_effects.len > 0
        || jsrv.pending_blocks.len > 0
        || jsrv.pending_chats.len > 0
        || bsrv.pending_chats.len > 0
        || jsrv.pending_effects.len > 0
        || java_proto::g_java_pending_chest_slots.len > 0
        || bsrv.pending_container_slots.len > 0;
    let j_active = has_active_java(jsrv);
    let b_active = has_active_bedrock(bsrv);
    if !has_events {
        if !j_active && !b_active { return 0; }
        return sync_pl9_domain_store_dim(jsrv, bsrv, pmgr);
    }

    var relayed: i32 = 0;
    if boat::g_sync_events.len > 0 {
        for ev in boat::g_sync_events {
            if ev.origin == boat::ORIGIN_JAVA {
                if b_active {
                    relay_boat_event_to_bedrock(bsrv, ev);
                    relayed++;
                }
            } else if ev.origin == boat::ORIGIN_BEDROCK {
                if j_active {
                    encode_boat_event_to_java(ev);
                    if g_sync_jpkt.len > 0 {
                        java_proto::broadcast_play_dim(jsrv, pmgr, ev.dim, g_sync_jpkt);
                    }
                    relayed++;
                }
            }
        }
        boat::g_sync_events.clear();
    }
    if bsrv.pending_blocks.len > 0 {
        if j_active {
            g_sync_jpkt.clear();
            var cur_dim: i32 = 0;
            for bb in bsrv.pending_blocks {
                if g_sync_jpkt.len > 0 && bb.dim != cur_dim {
                    java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jpkt);
                    g_sync_jpkt.clear();
                }
                cur_dim = bb.dim;
                java_packets::encode_block_update(g_sync_jpkt, bb.x, bb.y, bb.z, bb.state);
                relayed++;
            }
            if g_sync_jpkt.len > 0 {
                java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jpkt);
            }
        } else {
            relayed += bsrv.pending_blocks.len as i32;
        }
        bsrv.pending_blocks.clear();
    }
    if bsrv.pending_effects.len > 0 {
        if j_active {
            g_sync_jpkt.clear();
            var cur_dim: i32 = 0;
            for be in bsrv.pending_effects {
                if g_sync_jpkt.len > 0 && be.dim != cur_dim {
                    java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jpkt);
                    g_sync_jpkt.clear();
                }
                cur_dim = be.dim;
                if be.kind == RELAY_EFFECT_CRACK {
                    java_packets::encode_block_destruction(g_sync_jpkt, be.entity_id, be.x, be.y, be.z, be.data as u8);
                    relayed++;
                } else if be.kind == RELAY_EFFECT_DESTROY {
                    java_packets::encode_level_event(g_sync_jpkt, JAVA_LEVEL_EVENT_DESTROY, be.x, be.y, be.z, be.data, false);
                    relayed++;
                } else if be.kind == RELAY_EFFECT_STEP {
                    g_sync_iname.clear();
                    blocks::append_name(be.data as u16, g_sync_iname);
                    let jsnd = sound::block_step_sound(g_sync_iname);
                    java_packets::encode_sound(g_sync_jpkt, jsnd, JAVA_SOUND_CAT_PLAYER, be.x + 0.5, be.y, be.z + 0.5, 0.15, 1.0, 0);
                    relayed++;
                } else if be.kind == RELAY_EFFECT_BELL {
                    java_packets::encode_block_event(g_sync_jpkt, be.x, be.y, be.z, JAVA_BLOCK_EVENT_BELL_RING, be.data as u8, java_packets::JAVA_BLOCK_ID_BELL);
                    java_packets::encode_sound(g_sync_jpkt, "minecraft:block.bell.use", SYNC_SOUND_CAT_BLOCKS, be.x + 0.5, be.y + 0.5, be.z + 0.5, 2.0, 1.0, 0);
                    relayed++;
                } else if be.kind == RELAY_EFFECT_DOOR {
                    g_sync_iname.clear();
                    blocks::append_name(be.data as u16, g_sync_iname);
                    let is_open_j = redstone::get_prop_bool(be.data as u16, "open");
                    let jsnd_d = sound::door_toggle_sound(g_sync_iname, is_open_j);
                    if jsnd_d.len > 0 {
                        java_packets::encode_sound(g_sync_jpkt, jsnd_d, SYNC_SOUND_CAT_BLOCKS, be.x + 0.5, be.y + 0.5, be.z + 0.5, 1.0, 1.0, 0);
                        relayed++;
                    }
                } else if be.kind == RELAY_EFFECT_ENTITY_HURT {
                    encode_bedrock_hurt_relay_to_java(g_sync_jpkt, be);
                    relayed++;
                }
            }
            if g_sync_jpkt.len > 0 {
                java_proto::broadcast_play_dim(jsrv, pmgr, cur_dim, g_sync_jpkt);
            }
        } else {
            for be in bsrv.pending_effects {
                if be.kind == RELAY_EFFECT_CRACK || be.kind == RELAY_EFFECT_DESTROY || be.kind == RELAY_EFFECT_STEP || be.kind == RELAY_EFFECT_ENTITY_HURT {
                    relayed++;
                }
            }
        }
        bsrv.pending_effects.clear();
    }
    if jsrv.pending_effects.len > 0 && b_active {
        for je in jsrv.pending_effects {
            if je.kind == RELAY_EFFECT_ENTITY_HURT && (je.data & RELAY_HURT_FLAG_SYNC_BEDROCK) != 0 {
                for pi in pmgr.players.len {
                    if pmgr.players[pi].online && pmgr.players[pi].entity_id == je.entity_id
                        && pmgr.players[pi].edition == version::Edition.Bedrock {
                        let tp .= pmgr.players[pi];
                        let vitals_tick: u64 = if jsrv.tick_count > 0 { jsrv.tick_count as! u64 } else { 0 };
                        bedrock_proto::sync_player_vitals(bsrv, tp, vitals_tick, false, true);
                        if (je.data & RELAY_HURT_FLAG_FATAL) != 0 {
                            send_bedrock_death_info(bsrv, tp, tp.last_damage_cause);
                        }
                        break;
                    }
                }
            }
        }
    }
    if jsrv.pending_blocks.len > 0
        || jsrv.pending_chats.len > 0
        || bsrv.pending_chats.len > 0
        || jsrv.pending_effects.len > 0
        || java_proto::g_java_pending_chest_slots.len > 0
        || bsrv.pending_container_slots.len > 0 {
        relayed += flush_cross_edition_events_core(jsrv, bsrv);
    }
    if j_active || b_active {
        relayed += sync_pl9_domain_store_dim(jsrv, bsrv, pmgr);
    }
    return relayed;
}

// Drain pending Java <-> Bedrock block updates, chat, effects, boats, and containers (excluding PL9).
fn flush_cross_edition_events_core(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
) -> i32 {
    if jsrv.pending_blocks.len == 0
        && bsrv.pending_blocks.len == 0
        && jsrv.pending_chats.len == 0
        && bsrv.pending_chats.len == 0
        && jsrv.pending_effects.len == 0
        && bsrv.pending_effects.len == 0
        && boat::g_sync_events.len == 0
        && java_proto::g_java_pending_chest_slots.len == 0
        && bsrv.pending_container_slots.len == 0 {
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
                bedrock_proto::broadcast_game_packet_dim(bsrv, b.dim, g_sync_bpkt);
                g_sync_l1_bpkt.clear();
                bedrock_packets::encode_update_block_layer1(g_sync_l1_bpkt, b.x, b.y, b.z, b.state);
                bedrock_proto::broadcast_game_packet_dim(bsrv, b.dim, g_sync_l1_bpkt);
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
                bedrock_packets::encode_text(g_sync_bpkt, bedrock_packets::TEXT_MESSAGE_ONLY, "", jc.text);
                if jc.target_entity_id > 0 {
                    for i in bsrv.peers.len {
                        if bsrv.peers[i].active && !bsrv.peers[i].pending_disconnect && bsrv.peers[i].spawned && bsrv.peers[i].entity_id == jc.target_entity_id {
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
                        if c.fd >= 0 && c.state == java_proto::ConnState.Play && c.entity_id == target_eid {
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
                if je.kind == RELAY_EFFECT_CRACK {
                    if je.data < 0 || je.data >= RELAY_CRACK_CLEAR_STAGE {
                        bedrock_packets::encode_level_event(g_sync_bpkt, bedrock_packets::LEVEL_EVENT_STOP_CRACK, je.x, je.y, je.z, 0);
                    } else {
                        bedrock_packets::encode_level_event(g_sync_bpkt, bedrock_packets::LEVEL_EVENT_START_CRACK, je.x, je.y, je.z, BEDROCK_CRACK_DEFAULT_RATE);
                    }
                } else if je.kind == RELAY_EFFECT_DESTROY {
                    let brid = blockconv::canonical_to_bedrock(je.data as u16) as! i32;
                    bedrock_packets::encode_level_event(g_sync_bpkt, bedrock_packets::LEVEL_EVENT_DESTROY_BLOCK, je.x + 0.5, je.y + 0.5, je.z + 0.5, brid);
                } else if je.kind == RELAY_EFFECT_STEP {
                    g_sync_iname.clear();
                    blocks::append_name(je.data as u16, g_sync_iname);
                    let bsnd = sound::bedrock_block_step_sound(g_sync_iname);
                    bedrock_packets::encode_play_sound(g_sync_bpkt, bsnd, je.x + 0.5, je.y, je.z + 0.5, 0.25, 1.0);
                } else if je.kind == RELAY_EFFECT_BELL {
                    bedrock_packets::encode_block_event(g_sync_bpkt, je.x, je.y, je.z, bedrock_packets::BLOCK_EVENT_BELL_RING, je.data);
                    bedrock_proto::broadcast_game_packet_dim(bsrv, je.dim, g_sync_bpkt);
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_bell_block_actor_data(g_sync_bpkt, je.x, je.y, je.z, je.data);
                    bedrock_proto::broadcast_game_packet_dim(bsrv, je.dim, g_sync_bpkt);
                    g_sync_bpkt.clear();
                    bedrock_packets::encode_play_sound(g_sync_bpkt, "block.bell.hit", je.x + 0.5, je.y + 0.5, je.z + 0.5, 2.0, 1.0);
                } else if je.kind == RELAY_EFFECT_DOOR {
                    g_sync_iname.clear();
                    blocks::append_name(je.data as u16, g_sync_iname);
                    let is_open_b = redstone::get_prop_bool(je.data as u16, "open");
                    let bsnd_d = sound::bedrock_door_toggle_sound(g_sync_iname, is_open_b);
                    if bsnd_d.len > 0 {
                        bedrock_packets::encode_play_sound(g_sync_bpkt, bsnd_d, je.x + 0.5, je.y + 0.5, je.z + 0.5, 1.0, 1.0);
                    }
                } else if je.kind == RELAY_EFFECT_ENTITY_HURT {
                    relay_java_hurt_to_bedrock(bsrv, je);
                    relayed++;
                }
                if g_sync_bpkt.len > 0 {
                    bedrock_proto::broadcast_game_packet_dim(bsrv, je.dim, g_sync_bpkt);
                    relayed++;
                }
            }
        } else {
            for je in jsrv.pending_effects {
                if je.kind >= RELAY_EFFECT_CRACK && je.kind <= RELAY_EFFECT_ENTITY_HURT {
                    relayed++;
                }
            }
        }
        jsrv.pending_effects.clear();
    }

    // Relay Bedrock block crack, destroy, footstep, bell ring, door toggle, & hurt effects to Java
    if bsrv.pending_effects.len > 0 {
        if j_active {
            g_sync_jpkt.clear();
            for be in bsrv.pending_effects {
                if be.kind == RELAY_EFFECT_CRACK {
                    java_packets::encode_block_destruction(g_sync_jpkt, be.entity_id, be.x, be.y, be.z, be.data as u8);
                    relayed++;
                } else if be.kind == RELAY_EFFECT_DESTROY {
                    java_packets::encode_level_event(g_sync_jpkt, JAVA_LEVEL_EVENT_DESTROY, be.x, be.y, be.z, be.data, false);
                    relayed++;
                } else if be.kind == RELAY_EFFECT_STEP {
                    g_sync_iname.clear();
                    blocks::append_name(be.data as u16, g_sync_iname);
                    let jsnd = sound::block_step_sound(g_sync_iname);
                    java_packets::encode_sound(g_sync_jpkt, jsnd, JAVA_SOUND_CAT_PLAYER, be.x + 0.5, be.y, be.z + 0.5, 0.15, 1.0, 0);
                    relayed++;
                } else if be.kind == RELAY_EFFECT_BELL {
                    java_packets::encode_block_event(g_sync_jpkt, be.x, be.y, be.z, JAVA_BLOCK_EVENT_BELL_RING, be.data as u8, java_packets::JAVA_BLOCK_ID_BELL);
                    java_packets::encode_sound(g_sync_jpkt, "minecraft:block.bell.use", SYNC_SOUND_CAT_BLOCKS, be.x + 0.5, be.y + 0.5, be.z + 0.5, 2.0, 1.0, 0);
                    relayed++;
                } else if be.kind == RELAY_EFFECT_DOOR {
                    g_sync_iname.clear();
                    blocks::append_name(be.data as u16, g_sync_iname);
                    let is_open_j = redstone::get_prop_bool(be.data as u16, "open");
                    let jsnd_d = sound::door_toggle_sound(g_sync_iname, is_open_j);
                    if jsnd_d.len > 0 {
                        java_packets::encode_sound(g_sync_jpkt, jsnd_d, SYNC_SOUND_CAT_BLOCKS, be.x + 0.5, be.y + 0.5, be.z + 0.5, 1.0, 1.0, 0);
                        relayed++;
                    }
                } else if be.kind == RELAY_EFFECT_ENTITY_HURT {
                    encode_bedrock_hurt_relay_to_java(g_sync_jpkt, be);
                    relayed++;
                }
            }
            if g_sync_jpkt.len > 0 {
                java_proto::broadcast_play(jsrv, g_sync_jpkt);
            }
        } else {
            for be in bsrv.pending_effects {
                if be.kind == RELAY_EFFECT_CRACK || be.kind == RELAY_EFFECT_DESTROY || be.kind == RELAY_EFFECT_STEP || be.kind == RELAY_EFFECT_ENTITY_HURT {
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
                    relay_boat_event_to_bedrock(bsrv, ev);
                    relayed++;
                }
            } else if ev.origin == boat::ORIGIN_BEDROCK {
                if j_active {
                    encode_boat_event_to_java(ev);
                    if g_sync_jpkt.len > 0 {
                        java_proto::broadcast_play(jsrv, g_sync_jpkt);
                    }
                    relayed++;
                }
            }
        }
        boat::g_sync_events.clear();
    }
    // Drain shared cross-edition container slot updates (XT3 ICR-3), filtered by dimension.
    if java_proto::g_java_pending_chest_slots.len > 0 {
        for cs in java_proto::g_java_pending_chest_slots {
            relayed += broadcast_shared_chest_slot_dim(jsrv, bsrv, cs.dim, cs.bx, cs.by, cs.bz, cs.slot, cs.stack);
        }
        java_proto::g_java_pending_chest_slots.clear();
    }
    if bsrv.pending_container_slots.len > 0 {
        for cs in bsrv.pending_container_slots {
            relayed += broadcast_shared_chest_slot_dim(jsrv, bsrv, cs.dim, cs.bx, cs.by, cs.bz, cs.slot, cs.stack);
        }
        bsrv.pending_container_slots.clear();
    }
    return relayed;
}

// Legacy wrapper retained for callers without `player::Manager&` (prefer `flush_cross_edition_events_dim`).
fn flush_cross_edition_events(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
) -> i32 {
    return flush_cross_edition_events_core(jsrv, bsrv) + sync_pl9_domain_store(jsrv, bsrv);
}
