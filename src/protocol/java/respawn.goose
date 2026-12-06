// Java death-to-respawn transition and tracker packets.
namespace java_proto;

import std;
import math;
import binary;
import core.auth;
import gameplay.item;
import gameplay.permission;
import world.chunk;
import world.terrain;
import world.world;
import entity.player;
import entity.mob;
import entity.drops;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.waypoints;

fn respawn_seed_hash(seed: i64) -> i64 {
    var seed_bytes: u8[>..] = [];
    var digest:     u8[>..] = [];
    binary::write_i64le(seed_bytes, seed);
    auth::sha256_raw(seed_bytes, digest);
    let value, _ = binary::read_i64le(digest, 0);
    return value;
}

fn begin_player_respawn(
    s: Server&, c: JavaConn&, w: world::World&, pmgr: player::Manager&, perms: permission::Engine&,
) {
    let p .= pmgr.players[c.player_idx];
    let old_dim = p.dim;
    let remove_old_entity = p.death_ticks < 20;
    prepare_respawn_waypoints(s, pmgr, c.player_idx);
    let sx, sy, sz = world::find_safe_spawn(w);
    let landing_y = if p.has_respawn_point { sy } else { world::safe_respawn_y(w, sx, sz, sy) };
    let target_dim = player::respawn_target_dim(p);
    player::respawn_at_spawn_or_bed(p, sx + 0.5, landing_y, sz + 0.5);
    p.dim = target_dim;
    p.meta_dirty = true;
    p.bedrock_spawned = false;
    p.motion_y = 0.0;
    c.death_sent = false;
    c.pending_death_health = false;
    c.tracked_motion = [0.0; 3];
    c.respawn_tick = s.tick_count;
    c.last_cx = world::floor_div16(floor(p.x) as i32);
    c.last_cz = world::floor_div16(floor(p.z) as i32);
    c.loaded_chunks.clear();
    if old_dim != target_dim {
        c.chunk_queue.clear();
        c.chunk_q_head = 0;
        c.open_window_id = 0;
    }

    var owner: u8[>..] = [];
    java_packets::encode_player_abilities(owner, p.gamemode);
    let respawn_sea_level = if target_dim == world::DIM_OVERWORLD {
        if w.is_superflat { chunk::MIN_Y + 1 } else { terrain::SEA_LEVEL }
    } else {
        java_packets::java_dimension_sea_level(target_dim)
    };
    java_packets::encode_respawn_dim(owner, java_packets::RespawnInfo {
        hashed_seed:       respawn_seed_hash(w.seed),
        gamemode:          p.gamemode,
        previous_gamemode: p.previous_gamemode,
        is_flat:           target_dim == world::DIM_OVERWORLD && w.is_superflat,
        has_death_pos:     p.has_last_death,
        death_pos:         p.last_death_pos,
        death_dim:         p.last_death_dim,
        sea_level:         respawn_sea_level,
    }, target_dim);
    java_packets::encode_sync_player_pos(owner, p.x, p.y, p.z, p.yaw, p.pitch, 3);
    c.pending_teleport_id = 3;
    let spawn_y = floor(sy) as i32;
    java_packets::encode_set_default_spawn_dim(owner, sx, spawn_y, sz, 0.0, world::DIM_OVERWORLD);
    java_packets::encode_change_difficulty(owner, s.difficulty, false);
    java_packets::encode_set_experience(owner, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
    java_packets::encode_empty_post_effects(owner);
    java_packets::encode_default_border(owner);
    java_packets::encode_respawn_world_clocks(owner, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
    java_packets::encode_set_default_spawn_dim(owner, sx, spawn_y, sz, 0.0, world::DIM_OVERWORLD);
    java_packets::encode_game_event(owner, 13, 0.0); // start waiting for level chunks
    java_packets::encode_ticking_state(owner, w.tick_rate, w.tick_frozen);
    java_packets::encode_ticking_step(owner, w.tick_step_remaining);
    let op_level = permission::op_level_of(perms, p.username);
    java_packets::encode_entity_event(owner, p.entity_id, 24 + op_level);
    java_packets::encode_commands_for_level(owner, op_level);
    send_conn(c, owner);

    update_chunk_window(s, c, c.last_cx, c.last_cz);
    owner.clear();
    let _ = enable_waypoint_receiver(s, pmgr, c);
    java_packets::encode_set_container_content_player(owner, c.state_id, p, c.cursor);
    send_conn(c, owner);
    let new_dim = p.dim;
    pump_chunk_queue_dim(c, w, new_dim, 9);

    var observers: u8[>..] = [];
    if remove_old_entity && old_dim != new_dim {
        java_packets::encode_remove_entity(observers, p.entity_id);
        broadcast_play_except_dim(s, pmgr, old_dim, c.fd, observers);
        observers.clear();
    } else if remove_old_entity {
        java_packets::encode_remove_entity(observers, p.entity_id);
    }
    encode_respawn_pairing(observers, p);
    broadcast_play_except_dim(s, pmgr, new_dim, c.fd, observers);
}

// Bracket each newly tracked player's spawn data as one client update.
fn encode_respawn_pairing(out: u8[>..]&, p: player::Player&) {
    java_packets::encode_bundle_delimiter(out);
    java_packets::encode_spawn_player_entity(out, p);
    java_packets::encode_respawn_player_metadata(out, p);
    java_packets::encode_respawn_player_attributes(out, p, true);
    let held = player::held_item(p);
    if !item::is_empty(held) {
        java_packets::encode_set_equipment(out, p.entity_id, 0, held);
    }
    java_packets::encode_bundle_delimiter(out);
}

fn sync_player_respawn(s: Server&, c: JavaConn&, pmgr: player::Manager&, mobs: mob::Store&, drop_store: drops::Store&) {
    let p .= pmgr.players[c.player_idx];
    if !p.alive {
        c.respawn_tick = -1;
        return;
    }
    let pdim = p.dim;
    let ticks_seen = s.tick_count - c.respawn_tick;
    var pkt: u8[>..] = [];
    if ticks_seen == 1 {
        java_packets::encode_spawn_position_delta(pkt, p.entity_id, false);
        broadcast_play_except_dim(s, pmgr, pdim, c.fd, pkt);
        pkt.clear();
        java_packets::encode_respawn_player_metadata(pkt, p);
        java_packets::encode_respawn_player_attributes(pkt, p, false);
        let peid = p.entity_id;
        send_observers_then_owner_dim(s, pmgr, pdim, peid, pkt);
        let _ = publish_player_waypoint(s, pmgr, c.player_idx);
        pkt.clear();
        java_packets::encode_set_health(pkt, p.health, p.hunger_state.food, p.hunger_state.saturation);
        java_packets::encode_set_experience(pkt, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
    } else if ticks_seen == 2 {
        java_packets::encode_respawn_position_sync(pkt, p);
        java_packets::encode_rotate_head(pkt, p.entity_id, p.yaw);
        broadcast_play_except_dim(s, pmgr, pdim, c.fd, pkt);
        return;
    } else if ticks_seen >= 4 {
        c.respawn_tick = -1;
        for i in pmgr.players.len {
            if i == c.player_idx || !pmgr.players[i].online || !pmgr.players[i].alive || pmgr.players[i].dim != pdim { continue; }
            let other .= pmgr.players[i];
            encode_respawn_pairing(pkt, other);
        }
        for &m in mobs.mobs {
            if m.alive && m.dim == pdim {
                java_packets::encode_spawn_mob(pkt, m);
                if m.species == mob::MOB_WOLF && mob::is_mob_angry(m) {
                    java_packets::encode_wolf_anger_metadata(pkt, m.entity_id, true);
                }
            }
        }
        for &d in drop_store.items {
            if d.alive && d.dim == pdim { java_packets::encode_spawn_item_entity(pkt, d.id as i32, d.x, d.y, d.z, d.stack); }
        }
    }
    if pkt.len > 0 { send_conn(c, pkt); }
}
