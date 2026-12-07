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
import world.weather;
import world.world;
import entity.player;
import entity.mob;
import entity.drops;
import entity.falling;
import command.command;
import protocol.blockconv;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.waypoints;

const RESPAWN_FALLING_EID_MAX: i64 = 2147483647;

fn respawn_falling_java_eid(id: i64) -> i32 {
    if id > 0 && id <= RESPAWN_FALLING_EID_MAX {
        return id as i32;
    }
    var wrapped = id % RESPAWN_FALLING_EID_MAX;
    if wrapped < 0 { wrapped += RESPAWN_FALLING_EID_MAX; }
    if wrapped == 0 { return 1; }
    return wrapped as i32;
}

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
    if c.state != ConnState.Play || c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    let p .= pmgr.players[c.player_idx];
    // Reject duplicate respawn trigger if the player is already alive (prevents double-respawn under immediate_respawn).
    if p.alive && p.health > 0.0 { return; }
    let old_dim = p.dim;
    let remove_old_entity = p.death_ticks < 20;
    prepare_respawn_waypoints(s, pmgr, c.player_idx);
    let sx, sy, sz = world::find_safe_spawn(w);
    let rinfo = player::resolve_respawn_point(p, w, sx, sy, sz);
    let target_dim = rinfo.dim;
    player::respawn(p, rinfo.x, rinfo.y, rinfo.z);
    p.dim = target_dim;
    p.yaw = rinfo.angle;
    p.pitch = 0.0;
    p.synced_effect_mask = 0;
    p.synced_absorption = 0.0;
    p.synced_max_absorption = 0.0;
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
    c.open_window_id = 0;
    c.open_window_type = 0;
    c.open_is_ender_chest = false;
    c.open_bx = 0;
    c.open_by = 0;
    c.open_bz = 0;
    c.open_dim = 0;
    c.drag_active = false;
    c.drag_mode = 0;
    c.drag_win_id = 0;
    c.drag_slots.clear();
    if old_dim != target_dim {
        c.chunk_queue.clear();
        c.chunk_q_head = 0;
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
    let spawn_y = if is_finite(sy) { floor(sy) as i32 } else { 64 };
    java_packets::encode_set_default_spawn_dim(owner, sx, spawn_y, sz, 0.0, world::DIM_OVERWORLD);
    java_packets::encode_change_difficulty(owner, s.difficulty, false);
    java_packets::encode_set_experience(owner, p.xp_state.progress, p.xp_state.level, p.xp_state.total_xp);
    java_packets::encode_empty_post_effects(owner);
    let wb = command::g_worldborder;
    let is_default_border = wb.center_x == 0.0
        && wb.center_z == 0.0
        && wb.diameter == 59999968.0
        && wb.warning_dist == 5
        && wb.warning_time == 15;
    let valid_border = is_finite(wb.center_x) && is_finite(wb.center_z) && is_finite(wb.diameter) && wb.diameter > 0.0;
    if !is_default_border && valid_border {
        let scale = if target_dim == world::DIM_NETHER { 0.125 } else { 1.0 };
        let warn_dist = if wb.warning_dist < 0 { 0 } else { wb.warning_dist };
        let warn_ticks = if wb.warning_time <= 0 {
            0
        } else if wb.warning_time > 107374182 {
            2147483647
        } else {
            wb.warning_time * 20
        };
        java_packets::encode_initialize_border(
            owner,
            wb.center_x * scale,
            wb.center_z * scale,
            wb.diameter,
            warn_dist,
            warn_ticks,
        );
    } else {
        java_packets::encode_default_border(owner);
    }
    java_packets::encode_respawn_world_clocks(owner, w.age, w.daytime, w.day_night_cycle && !w.always_day && !w.tick_frozen);
    java_packets::encode_set_default_spawn_dim(owner, sx, spawn_y, sz, 0.0, world::DIM_OVERWORLD);
    if target_dim == world::DIM_OVERWORLD && w.weather_state.phase != weather::Phase.Clear {
        java_packets::encode_weather(owner, true, w.weather_state.rain_level, w.weather_state.thunder_level);
    }
    if rinfo.missing_block {
        java_packets::encode_game_event(owner, 0, 0.0); // no respawn block available
    }
    // Keep client respawn-screen flag synced when immediate_respawn is active (ICR-VP-PL06-02).
    // Omitted when false so default respawn matches Vanilla 26.3 GameEvent timeline (runtime true -> false
    // transitions broadcast GameEvent(11, 0.0) in poll.goose).
    if command::g_gamerules.immediate_respawn {
        java_packets::encode_immediate_respawn_event(owner, true);
    }
    java_packets::encode_game_event(owner, 13, 0.0); // start waiting for level chunks
    java_packets::encode_ticking_state(owner, w.tick_rate, w.tick_frozen);
    java_packets::encode_ticking_step(owner, w.tick_step_remaining);
    let raw_op = permission::op_level_of(perms, p.username);
    let op_level: u8 = if raw_op > 4 { 4 } else { raw_op };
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
    if rinfo.anchor_depleted {
        var abuf: u8[>..] = [];
        java_packets::encode_block_update(abuf, rinfo.anchor_x, rinfo.anchor_y, rinfo.anchor_z, rinfo.anchor_state);
        java_packets::encode_sound(
            abuf,
            "minecraft:block.respawn_anchor.deplete",
            4, // SoundSource.BLOCKS
            rinfo.anchor_x + 0.5,
            rinfo.anchor_y + 0.5,
            rinfo.anchor_z + 0.5,
            1.0,
            1.0,
            0,
        );
        broadcast_play_dim(s, pmgr, rinfo.dim, abuf);
    }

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
    let off = player::offhand_item(p);
    if !item::is_empty(off) {
        java_packets::encode_set_equipment(out, p.entity_id, 1, off);
    }
    if !item::is_empty(p.inventory[player::SLOT_BOOTS]) {
        java_packets::encode_set_equipment(out, p.entity_id, 2, p.inventory[player::SLOT_BOOTS]);
    }
    if !item::is_empty(p.inventory[player::SLOT_LEGGINGS]) {
        java_packets::encode_set_equipment(out, p.entity_id, 3, p.inventory[player::SLOT_LEGGINGS]);
    }
    if !item::is_empty(p.inventory[player::SLOT_CHESTPLATE]) {
        java_packets::encode_set_equipment(out, p.entity_id, 4, p.inventory[player::SLOT_CHESTPLATE]);
    }
    if !item::is_empty(p.inventory[player::SLOT_HELMET]) {
        java_packets::encode_set_equipment(out, p.entity_id, 5, p.inventory[player::SLOT_HELMET]);
    }
    java_packets::encode_bundle_delimiter(out);
}

fn sync_player_respawn(s: Server&, c: JavaConn&, pmgr: player::Manager&, mobs: mob::Store&, drop_store: drops::Store&) {
    if c.respawn_tick < 0 { return; }
    if c.state != ConnState.Play || c.player_idx < 0 || c.player_idx >= pmgr.players.len {
        c.respawn_tick = -1;
        return;
    }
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
                java_packets::encode_mob_metadata(pkt, m);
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

// Encode active, already-broadcast falling-block entities in `dim` for a respawned or
// dimension-changed Java client (ICR-W11-03-A). Skips `spawned_net == false` blocks because
// `sync_new_falling_blocks_dim` broadcasts them later in the same tick.
fn encode_respawn_falling_blocks_dim(out: u8[>..]&, fstore: falling::Store&, dim: i32) -> i32 {
    var count: i32 = 0;
    for &fb in fstore.blocks {
        if !fb.alive || !fb.spawned_net || fb.dim != dim { continue; }
        let jstate = blockconv::canonical_to_java(fb.block_state);
        java_packets::encode_spawn_falling_block(out, respawn_falling_java_eid(fb.id), fb.x, fb.y, fb.z, jstate);
        count++;
    }
    return count;
}

// Companion to `sync_player_respawn` that also re-syncs active falling blocks in the destination
// dimension at `ticks_seen >= 4` (server::g_falling lives in src/server/tick_state.goose above the
// protocol DAG layer, so server_loop must pass it in; see ICR-W11-03-A-WIRE).
fn sync_player_respawn_with_falling(
    s:          Server&,
    c:          JavaConn&,
    pmgr:       player::Manager&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
    fstore:     falling::Store&,
) {
    let was_ready = c.respawn_tick >= 0 && (s.tick_count - c.respawn_tick) >= 4;
    sync_player_respawn(s, c, pmgr, mobs, drop_store);
    if !was_ready || c.state != ConnState.Play || c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    let p .= pmgr.players[c.player_idx];
    if !p.alive { return; }
    var fpkt: u8[>..] = [];
    if encode_respawn_falling_blocks_dim(fpkt, fstore, p.dim) > 0 {
        send_conn(c, fpkt);
    }
}
