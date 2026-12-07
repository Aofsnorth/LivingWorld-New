// Bedrock Edition 26.66 (Protocol 2225) ChangeDimension (0x3D) & Nether/End Portal Transition Handler.
// Bridges LivingWorld internal dimensions (world::DIM_*) with Bedrock wire dimensions
// (bedrock_packets::BEDROCK_DIM_*), coordinates 1:8 / 8:1 Nether portal scaling & arrival construction,
// End spawn platform arrival, ServerboundLoadingScreen (312), and PlayerAction(ChangeDimensionAck = 14).
namespace bedrock_proto;

import std;
import math;
import core.logging;
import gameplay.blocks;
import gameplay.permission;
import world.world;
import world.weather;
import world.chunk;
import world.dimension;
import entity.player;
import entity.mob;
import entity.drops;
import entity.boat;
import entity.vehicle.minecart;
import command.state.advancement;
import command.state.gamerule;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.nethernet.change_dimension;

// Vanilla portal search, delay, cooldown, and world-border clamping constants.
const NETHER_PORTAL_SEARCH_RADIUS_OVERWORLD: i32 = 128;
const NETHER_PORTAL_SEARCH_RADIUS_NETHER:    i32 = 16;
const NETHER_PORTAL_SURVIVAL_DELAY_TICKS:    i32 = 80;
const NETHER_PORTAL_CREATIVE_DELAY_TICKS:    i32 = 0;
const NETHER_PORTAL_COOLDOWN_TICKS:          i32 = 300;
const WORLD_BORDER_PORTAL_CLAMP:             f64 = 29999968.0; // 29,999,984 - 16-block margin
const PORTAL_SEARCH_MIN_Y_OVERWORLD:         i32 = -60;
const PORTAL_SEARCH_MAX_Y_OVERWORLD:         i32 = 316;
const PORTAL_SEARCH_MIN_Y_NETHER:            i32 = 4;
const PORTAL_SEARCH_MAX_Y_NETHER:            i32 = 124;

// Reusable scratch buffers for zero-allocation hot-path packet encoding & block name checks.
var g_bdim_pkt:   u8[>..] = [];
var g_bdim_ack:   u8[>..] = [];
var g_bdim_aux:   u8[>..] = [];
var g_bdim_bname: u8[>..] = [];

fn is_valid_world_dim(world_dim: i32) -> bool {
    return world_dim == world::DIM_OVERWORLD || world_dim == world::DIM_NETHER || world_dim == world::DIM_END;
}

fn is_valid_bedrock_dim(bedrock_dim: i32) -> bool {
    return bedrock_dim == bedrock_packets::BEDROCK_DIM_OVERWORLD
        || bedrock_dim == bedrock_packets::BEDROCK_DIM_NETHER
        || bedrock_dim == bedrock_packets::BEDROCK_DIM_END;
}

// Converts LivingWorld internal dimension IDs (0=Overworld, -1=Nether, 1=End)
// to Bedrock 26.66 wire IDs (0=Overworld, 1=Nether, 2=End).
fn world_dim_to_bedrock_dim(world_dim: i32) -> i32, bool {
    if world_dim == world::DIM_OVERWORLD { return bedrock_packets::BEDROCK_DIM_OVERWORLD, true; }
    if world_dim == world::DIM_NETHER { return bedrock_packets::BEDROCK_DIM_NETHER, true; }
    if world_dim == world::DIM_END { return bedrock_packets::BEDROCK_DIM_END, true; }
    return bedrock_packets::BEDROCK_DIM_OVERWORLD, false;
}

// Converts Bedrock 26.66 wire dimension IDs (0=Overworld, 1=Nether, 2=End)
// to LivingWorld internal dimension IDs (0=Overworld, -1=Nether, 1=End).
fn bedrock_dim_to_world_dim(bedrock_dim: i32) -> i32, bool {
    if bedrock_dim == bedrock_packets::BEDROCK_DIM_OVERWORLD { return world::DIM_OVERWORLD, true; }
    if bedrock_dim == bedrock_packets::BEDROCK_DIM_NETHER { return world::DIM_NETHER, true; }
    if bedrock_dim == bedrock_packets::BEDROCK_DIM_END { return world::DIM_END, true; }
    return world::DIM_OVERWORLD, false;
}

fn world_dim_to_kind(world_dim: i32) -> dimension::DimensionKind, bool {
    if world_dim == world::DIM_OVERWORLD { return dimension::DimensionKind.Overworld, true; }
    if world_dim == world::DIM_NETHER { return dimension::DimensionKind.Nether, true; }
    if world_dim == world::DIM_END { return dimension::DimensionKind.End, true; }
    return dimension::DimensionKind.Overworld, false;
}

fn is_nether_portal_block(state: u16) -> bool {
    if state == blocks::AIR { return false; }
    g_bdim_bname.clear();
    blocks::append_name(state, g_bdim_bname);
    return g_bdim_bname == "minecraft:nether_portal";
}

fn is_end_portal_block(state: u16) -> bool {
    if state == blocks::AIR { return false; }
    g_bdim_bname.clear();
    blocks::append_name(state, g_bdim_bname);
    return g_bdim_bname == "minecraft:end_portal";
}

fn bdim_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn clamp_portal_coord(v: f64) -> f64 {
    if !bdim_is_finite(v) { return 0.0; }
    if v < -WORLD_BORDER_PORTAL_CLAMP { return -WORLD_BORDER_PORTAL_CLAMP; }
    if v > WORLD_BORDER_PORTAL_CLAMP { return WORLD_BORDER_PORTAL_CLAMP; }
    return v;
}

fn clamp_dim_dest_y(world_dim: i32, y: f64) -> f64 {
    if !bdim_is_finite(y) {
        return if world_dim == world::DIM_END { 49.0 } else { 64.0 };
    }
    if world_dim == world::DIM_NETHER {
        if y < 0.0 { return 0.0; }
        if y > 127.0 { return 127.0; }
        return y;
    }
    if world_dim == world::DIM_END {
        if y < 0.0 { return 0.0; }
        if y > 255.0 { return 255.0; }
        return y;
    }
    if y < chunk::MIN_Y { return chunk::MIN_Y; }
    if y > chunk::MAX_Y { return chunk::MAX_Y; }
    return y;
}

fn clamp_arrival_portal_y(target_dim: i32, ay: i32) -> i32 {
    var y0 = ay;
    if target_dim == world::DIM_NETHER {
        if y0 < 34 { y0 = 34; }
        if y0 > 118 { y0 = 118; }
    } else {
        if y0 < chunk::MIN_Y + 4 { y0 = chunk::MIN_Y + 4; }
        if y0 > chunk::MAX_Y - 6 { y0 = chunk::MAX_Y - 6; }
    }
    return y0;
}

fn send_peer_dim_weather(s: Server&, peer_idx: i64, w: world::World&, target_world_dim: i32) {
    let raining = target_world_dim == world::DIM_OVERWORLD && w.weather_state.phase != weather::Phase.Clear;
    let thundering = raining && w.weather_state.phase == weather::Phase.Thunder;
    let rain_ev = if raining { bedrock_packets::LEVEL_EVENT_START_RAIN } else { bedrock_packets::LEVEL_EVENT_STOP_RAIN };
    let rain_data = if raining { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA } else { 0 };
    g_bdim_aux.clear();
    bedrock_packets::encode_level_event(g_bdim_aux, rain_ev, 0.0, 0.0, 0.0, rain_data);
    send_reliable(s, peer_idx, g_bdim_aux);
    let th_ev = if thundering { bedrock_packets::LEVEL_EVENT_START_THUNDER } else { bedrock_packets::LEVEL_EVENT_STOP_THUNDER };
    let th_data = if thundering { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA } else { 0 };
    g_bdim_aux.clear();
    bedrock_packets::encode_level_event(g_bdim_aux, th_ev, 0.0, 0.0, 0.0, th_data);
    send_reliable(s, peer_idx, g_bdim_aux);
}

// Computes target coordinates for a Nether (1:8 / 8:1 scaled & clamped) or End portal transition.
// Returns (tx, ty, tz, ok). Rejects invalid dimensions or same-dimension transitions.
fn compute_portal_destination(
    from_world_dim: i32,
    to_world_dim:   i32,
    x:              f64,
    y:              f64,
    z:              f64,
) -> f64, f64, f64, bool {
    if from_world_dim == to_world_dim { return x, y, z, false; }
    let from_kind, ok_f = world_dim_to_kind(from_world_dim);
    let to_kind, ok_t = world_dim_to_kind(to_world_dim);
    if !ok_f || !ok_t { return x, y, z, false; }

    let _, tx_raw, ty_raw, tz_raw = dimension::portal_transition(from_kind, to_kind, x, y, z);
    let tx = clamp_portal_coord(tx_raw);
    let tz = clamp_portal_coord(tz_raw);
    return tx, ty_raw, tz, true;
}

fn brdm_floor_div16_i64(v: i64) -> i64 {
    return if v >= 0 { v / 16 } else { (v - 15) / 16 };
}

// Searches already-loaded chunks in `target_dim` within `radius` blocks of `(center_x, center_z)`
// for the nearest existing `minecraft:nether_portal` block. Never triggers synchronous chunkgen.
fn find_existing_nether_portal(
    w:          world::World&,
    target_dim: i32,
    center_x:   i32,
    center_z:   i32,
    radius:     i32,
) -> i32, i32, i32, bool {
    if !is_valid_world_dim(target_dim) || radius < 0 { return 0, 0, 0, false; }
    let cx64 = center_x as i64;
    let cz64 = center_z as i64;
    let r64 = radius as i64;
    let min_cx = brdm_floor_div16_i64(cx64 - r64);
    let max_cx = brdm_floor_div16_i64(cx64 + r64);
    let min_cz = brdm_floor_div16_i64(cz64 - r64);
    let max_cz = brdm_floor_div16_i64(cz64 + r64);
    let min_y = if target_dim == world::DIM_NETHER { PORTAL_SEARCH_MIN_Y_NETHER } else { PORTAL_SEARCH_MIN_Y_OVERWORLD };
    let max_y = if target_dim == world::DIM_NETHER { PORTAL_SEARCH_MAX_Y_NETHER } else { PORTAL_SEARCH_MAX_Y_OVERWORLD };
    let r_sq: i64 = r64 * r64;

    var found = false;
    var best_dist_sq: i64 = 0x7FFFFFFFFFFFFFFF;
    var best_x:       i32 = 0;
    var best_y:       i32 = 0;
    var best_z:       i32 = 0;

    for &c in w.chunks {
        if c.dim != target_dim { continue; }
        let ccx = c.cx as i64;
        let ccz = c.cz as i64;
        if ccx < min_cx || ccx > max_cx || ccz < min_cz || ccz > max_cz { continue; }
        for sec in chunk::SECTIONS {
            let base_y = chunk::MIN_Y + sec * 16;
            if base_y + 15 < min_y || base_y > max_y { continue; }
            let is_uni, uni_blk = chunk::is_section_uniform_block(c, sec);
            if is_uni && !is_nether_portal_block(uni_blk) { continue; }
            for dy in 16 {
                let wy = base_y + (dy as i32);
                if wy < min_y || wy > max_y { continue; }
                for lz in 16 {
                    let wz = c.cz * 16 + (lz as i32);
                    let dz = wz - cz64;
                    if dz * dz > r_sq { continue; }
                    for lx in 16 {
                        let wx = c.cx * 16 + (lx as i32);
                        let dx = wx - cx64;
                        let dist_sq = dx * dx + dz * dz;
                        if dist_sq > r_sq || (found && (dist_sq > best_dist_sq || (dist_sq == best_dist_sq && wy >= best_y))) {
                            continue;
                        }
                        let bid = chunk::get_block(c, lx as i32, wy, lz as i32);
                        if is_nether_portal_block(bid) {
                            found = true;
                            best_dist_sq = dist_sq;
                            best_x = wx;
                            best_y = wy;
                            best_z = wz;
                        }
                    }
                }
            }
        }
    }
    return best_x, best_y, best_z, found;
}

// Ensures a safe arrival 2x3 obsidian Nether portal + landing pad exists at (ax, ay, az) in `target_dim`.
fn ensure_arrival_nether_portal(w: world::World&, target_dim: i32, ax: i32, ay: i32, az: i32) {
    if !is_valid_world_dim(target_dim) { return; }
    let portal_state = blocks::id_by_name("minecraft:nether_portal");
    let y0 = clamp_arrival_portal_y(target_dim, ay);

    // Build landing floor and clear head room on both sides (z-1..z+1).
    var dz: i32 = -1;
    while dz <= 1 {
        for dx in 2 {
            let wx = ax + (dx as i32);
            let wz = az + dz;
            let _ = world::set_block_dim_raw(w, target_dim, wx, y0 - 1, wz, blocks::OBSIDIAN);
            for dy in 3 {
                let fill = if dz == 0 && portal_state != blocks::AIR { portal_state } else { blocks::AIR };
                let _ = world::set_block_dim_raw(w, target_dim, wx, y0 + (dy as i32), wz, fill);
            }
        }
        dz++;
    }
    // Complete obsidian portal top bar and side pillars on z = az.
    for dx in 2 {
        let _ = world::set_block_dim_raw(w, target_dim, ax + (dx as i32), y0 + 3, az, blocks::OBSIDIAN);
    }
    for dy in 3 {
        let wy = y0 + (dy as i32);
        let _ = world::set_block_dim_raw(w, target_dim, ax - 1, wy, az, blocks::OBSIDIAN);
        let _ = world::set_block_dim_raw(w, target_dim, ax + 2, wy, az, blocks::OBSIDIAN);
    }
}

// Ensures the vanilla 5x5 End obsidian spawn platform at x=98..102, y=48, z=-2..2
// with 3 blocks of air clearance above (y=49..51) in `world::DIM_END`.
fn ensure_end_spawn_platform(w: world::World&) {
    var dx: i32 = -2;
    while dx <= 2 {
        var dz: i32 = -2;
        while dz <= 2 {
            let wx = 100 + dx;
            let wz = dz;
            let _ = world::set_block_dim_raw(w, world::DIM_END, wx, 48, wz, blocks::OBSIDIAN);
            let _ = world::set_block_dim_raw(w, world::DIM_END, wx, 49, wz, blocks::AIR);
            let _ = world::set_block_dim_raw(w, world::DIM_END, wx, 50, wz, blocks::AIR);
            let _ = world::set_block_dim_raw(w, world::DIM_END, wx, 51, wz, blocks::AIR);
            dz++;
        }
        dx++;
    }
}

// Enqueues and streams chunks around (cx, cz) in the peer's active dimension.
fn enqueue_dimension_chunks(s: Server&, peer_idx: i64, w: world::World&, cx: i32, cz: i32, y_block: i32, pump_now: i32) {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect {
        return;
    }
    s.peers[peer_idx].chunk_q_cx.clear();
    s.peers[peer_idx].chunk_q_cz.clear();
    s.peers[peer_idx].chunk_q_head = 0;
    s.peers[peer_idx].last_cx = cx;
    s.peers[peer_idx].last_cz = cz;

    let r = if s.peers[peer_idx].view_dist > 10 { 10 } else if s.peers[peer_idx].view_dist < 2 { 2 } else { s.peers[peer_idx].view_dist };
    g_bdim_pkt.clear();
    bedrock_packets::encode_network_chunk_publisher_update(
        g_bdim_pkt,
        cx * 16 + 8,
        y_block,
        cz * 16 + 8,
        ((r + 2) * 16) as u32,
    );
    send_reliable(s, peer_idx, g_bdim_pkt);

    var dz = -r;
    while dz <= r {
        var dx = -r;
        while dx <= r {
            enqueue_peer_chunk(s, peer_idx, cx + dx, cz + dz);
            dx++;
        }
        dz++;
    }
    if pump_now > 0 {
        pump_peer_chunks(s, peer_idx, w, pump_now);
    }
}

// Internal implementation for Bedrock 26.66 ChangeDimension (0x3D) transition.
// When `has_entities` is true, also clears any mounted mob's `rider_entity_id` and sends
// RemoveActor for live old-dimension mobs, item drops, and XP orbs (BH-R1-107).
fn initiate_bedrock_dimension_change_impl(
    s:                Server&,
    peer_idx:         i64,
    w:                world::World&,
    pmgr:             player::Manager&,
    mobs:             mob::Store&,
    drop_store:       drops::Store&,
    has_entities:     bool,
    target_world_dim: i32,
    tx:               f64,
    ty:               f64,
    tz:               f64,
    respawn:          bool,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect {
        return false;
    }
    if s.peers[peer_idx].dim_change.in_progress && !respawn { return false; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return false; }

    let bedrock_dim, ok_dim = world_dim_to_bedrock_dim(target_world_dim);
    if !ok_dim { return false; }

    let old_dim = s.peers[peer_idx].current_dim;
    if old_dim == target_world_dim { return false; }
    let cx_pos = clamp_portal_coord(tx);
    let cy_pos = clamp_dim_dest_y(target_world_dim, ty);
    let cz_pos = clamp_portal_coord(tz);
    g_bdim_pkt.clear();
    if !begin_bedrock_change_dimension(
        s.peers[peer_idx].dim_change,
        bedrock_dim,
        cx_pos as f32,
        cy_pos as f32,
        cz_pos as f32,
        respawn,
        g_bdim_pkt,
    ) {
        return false;
    }

    close_peer_open_container(s, peer_idx);

    let self_eid = pmgr.players[pidx].entity_id;
    let old_vid = pmgr.players[pidx].riding_entity_id;
    if old_vid > 0 {
        let _ = boat::dismount_player(self_eid, boat::ORIGIN_BEDROCK);
        let _ = minecart::dismount_player(minecart::g_minecarts, pmgr.players[pidx]);
        pmgr.players[pidx].riding_entity_id = -1;
        g_bdim_aux.clear();
        bedrock_packets::encode_set_actor_link(g_bdim_aux, old_vid, self_eid, 0);
        broadcast_game_packet_dim(s, old_dim, g_bdim_aux);
    }
    if has_entities {
        for mi in mobs.mobs.len {
            if mobs.mobs[mi].rider_entity_id == self_eid {
                let mid = mobs.mobs[mi].entity_id;
                mobs.mobs[mi].rider_entity_id = -1;
                if mid != old_vid {
                    g_bdim_aux.clear();
                    bedrock_packets::encode_set_actor_link(g_bdim_aux, mid, self_eid, 0);
                    broadcast_game_packet_dim(s, old_dim, g_bdim_aux);
                }
            }
        }
    }
    for ri in pmgr.players.len {
        if ri != pidx && pmgr.players[ri].riding_entity_id == self_eid {
            pmgr.players[ri].riding_entity_id = -1;
            g_bdim_aux.clear();
            bedrock_packets::encode_set_actor_link(g_bdim_aux, self_eid, pmgr.players[ri].entity_id, 0);
            broadcast_game_packet_dim(s, old_dim, g_bdim_aux);
        }
    }

    if old_dim != target_world_dim {
        g_bdim_aux.clear();
        bedrock_packets::encode_remove_actor(g_bdim_aux, self_eid);
        broadcast_game_packet_except_dim(s, old_dim, peer_idx, g_bdim_aux);
        for oi in pmgr.players.len {
            if oi != pidx && pmgr.players[oi].online && pmgr.players[oi].dim == old_dim {
                g_bdim_aux.clear();
                bedrock_packets::encode_remove_actor(g_bdim_aux, pmgr.players[oi].entity_id);
                send_reliable(s, peer_idx, g_bdim_aux);
            }
        }
        for &b in boat::g_boats {
            if b.alive && b.dim == old_dim {
                g_bdim_aux.clear();
                bedrock_packets::encode_remove_actor(g_bdim_aux, b.entity_id);
                send_reliable(s, peer_idx, g_bdim_aux);
            }
        }
        for &mc in minecart::g_minecarts.items {
            if mc.alive && mc.dim == old_dim {
                g_bdim_aux.clear();
                bedrock_packets::encode_remove_actor(g_bdim_aux, mc.id);
                send_reliable(s, peer_idx, g_bdim_aux);
            }
        }
        if has_entities {
            for &m in mobs.mobs {
                if m.alive && m.dim == old_dim {
                    g_bdim_aux.clear();
                    bedrock_packets::encode_remove_actor(g_bdim_aux, m.entity_id);
                    send_reliable(s, peer_idx, g_bdim_aux);
                }
            }
            for &d in drop_store.items {
                if d.alive && d.dim == old_dim {
                    g_bdim_aux.clear();
                    bedrock_packets::encode_remove_actor(g_bdim_aux, d.id);
                    send_reliable(s, peer_idx, g_bdim_aux);
                }
            }
            for &o in drop_store.orbs {
                if o.alive && o.dim == old_dim {
                    g_bdim_aux.clear();
                    bedrock_packets::encode_remove_actor(g_bdim_aux, o.id);
                    send_reliable(s, peer_idx, g_bdim_aux);
                }
            }
        }
    }

    s.peers[peer_idx].current_dim = target_world_dim;
    s.peers[peer_idx].has_auth_tick = false;
    s.peers[peer_idx].last_auth_tick = 0;
    s.peers[peer_idx].portal_ticks = 0;
    s.peers[peer_idx].breaking = false;
    s.peers[peer_idx].break_stage = -1;
    s.peers[peer_idx].break_elapsed = 0;

    pmgr.players[pidx].dim = target_world_dim;
    pmgr.players[pidx].x = cx_pos;
    pmgr.players[pidx].y = cy_pos;
    pmgr.players[pidx].z = cz_pos;
    pmgr.players[pidx].fall_distance = 0.0;
    pmgr.players[pidx].motion_x = 0.0;
    pmgr.players[pidx].motion_y = 0.0;
    pmgr.players[pidx].motion_z = 0.0;
    player::mark_server_teleport(pmgr.players[pidx], cx_pos, cy_pos, cz_pos, 1000000000);

    let _ = command::trigger_dimension_changed(command::g_advancements, pmgr.players[pidx].username, target_world_dim);
    send_reliable(s, peer_idx, g_bdim_pkt);
    send_peer_dim_weather(s, peer_idx, w, target_world_dim);

    let ncx = world::floor_div16(floor(cx_pos) as i32);
    let ncz = world::floor_div16(floor(cz_pos) as i32);
    enqueue_dimension_chunks(s, peer_idx, w, ncx, ncz, floor(cy_pos) as i32, 4);
    return true;
}

// Initiates a Bedrock 26.66 ChangeDimension (0x3D) transition with full mob dismount
// and old-dimension mob/drop/XP-orb RemoveActor cleanup (BH-R1-107).
fn initiate_bedrock_dimension_change_with_entities(
    s:                Server&,
    peer_idx:         i64,
    w:                world::World&,
    pmgr:             player::Manager&,
    mobs:             mob::Store&,
    drop_store:       drops::Store&,
    target_world_dim: i32,
    tx:               f64,
    ty:               f64,
    tz:               f64,
    respawn:          bool,
) -> bool {
    return initiate_bedrock_dimension_change_impl(
        s,
        peer_idx,
        w,
        pmgr,
        mobs,
        drop_store,
        true,
        target_world_dim,
        tx,
        ty,
        tz,
        respawn,
    );
}

// Initiates a Bedrock 26.66 ChangeDimension (0x3D) transition for a connected peer:
// validates `target_world_dim`, updates peer & player state, sends ChangeDimension (0x3D),
// triggers dimension-change advancements, and queues destination dimension chunks.
fn initiate_bedrock_dimension_change(
    s:                Server&,
    peer_idx:         i64,
    w:                world::World&,
    pmgr:             player::Manager&,
    target_world_dim: i32,
    tx:               f64,
    ty:               f64,
    tz:               f64,
    respawn:          bool,
) -> bool {
    var empty_mobs = mob::Store {};
    var empty_drops = drops::Store {};
    return initiate_bedrock_dimension_change_impl(
        s,
        peer_idx,
        w,
        pmgr,
        empty_mobs,
        empty_drops,
        false,
        target_world_dim,
        tx,
        ty,
        tz,
        respawn,
    );
}

fn trigger_bedrock_nether_portal_impl(
    s:            Server&,
    peer_idx:     i64,
    w:            world::World&,
    pmgr:         player::Manager&,
    mobs:         mob::Store&,
    drop_store:   drops::Store&,
    has_entities: bool,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect {
        return false;
    }
    if s.peers[peer_idx].dim_change.in_progress { return false; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return false; }

    let from_dim = s.peers[peer_idx].current_dim;
    let to_dim = if from_dim == world::DIM_NETHER { world::DIM_OVERWORLD } else { world::DIM_NETHER };
    let p = pmgr.players[pidx];
    let sx, sy, sz, ok_dst = compute_portal_destination(from_dim, to_dim, p.x, p.y, p.z);
    if !ok_dst { return false; }

    let search_r = if to_dim == world::DIM_NETHER { NETHER_PORTAL_SEARCH_RADIUS_NETHER } else { NETHER_PORTAL_SEARCH_RADIUS_OVERWORLD };
    let fx, fy, fz, found = find_existing_nether_portal(w, to_dim, floor(sx) as i32, floor(sz) as i32, search_r);
    var dest_x = sx;
    var dest_y = sy;
    var dest_z = sz;
    if found {
        dest_x = fx + 0.5;
        dest_y = fy;
        dest_z = fz + 0.5;
    } else {
        let ax = floor(sx) as i32;
        let ay = clamp_arrival_portal_y(to_dim, floor(clamp_dim_dest_y(to_dim, sy)) as i32);
        let az = floor(sz) as i32;
        ensure_arrival_nether_portal(w, to_dim, ax, ay, az);
        dest_x = ax + 0.5;
        dest_y = ay;
        dest_z = az + 0.5;
    }

    if !initiate_bedrock_dimension_change_impl(
        s,
        peer_idx,
        w,
        pmgr,
        mobs,
        drop_store,
        has_entities,
        to_dim,
        dest_x,
        dest_y,
        dest_z,
        false,
    ) {
        return false;
    }
    s.peers[peer_idx].portal_ticks = 0;
    s.peers[peer_idx].portal_cooldown = NETHER_PORTAL_COOLDOWN_TICKS;
    return true;
}

// Executes a Bedrock Nether portal transition with full mob dismount and old-dimension entity cleanup.
fn trigger_bedrock_nether_portal_with_entities(
    s:          Server&,
    peer_idx:   i64,
    w:          world::World&,
    pmgr:       player::Manager&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
) -> bool {
    return trigger_bedrock_nether_portal_impl(s, peer_idx, w, pmgr, mobs, drop_store, true);
}

// Executes a Bedrock Nether portal transition (Overworld <-> Nether) with 1:8 / 8:1 scaling,
// existing arrival portal search, fallback arrival portal construction, and ChangeDimension (0x3D).
fn trigger_bedrock_nether_portal(
    s:        Server&,
    peer_idx: i64,
    w:        world::World&,
    pmgr:     player::Manager&,
) -> bool {
    var empty_mobs = mob::Store {};
    var empty_drops = drops::Store {};
    return trigger_bedrock_nether_portal_impl(s, peer_idx, w, pmgr, empty_mobs, empty_drops, false);
}

fn trigger_bedrock_end_portal_impl(
    s:            Server&,
    peer_idx:     i64,
    w:            world::World&,
    pmgr:         player::Manager&,
    mobs:         mob::Store&,
    drop_store:   drops::Store&,
    has_entities: bool,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect {
        return false;
    }
    if s.peers[peer_idx].dim_change.in_progress { return false; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return false; }

    let from_dim = s.peers[peer_idx].current_dim;
    var to_dim = world::DIM_END;
    var dest_x: f64 = 0.0;
    var dest_y: f64 = 64.0;
    var dest_z: f64 = 0.0;
    var set_yaw = false;
    var new_yaw: f32 = pmgr.players[pidx].yaw;
    var set_pitch = false;
    var new_pitch: f32 = pmgr.players[pidx].pitch;

    if from_dim == world::DIM_END {
        // Validate bed/respawn anchor via player::resolve_respawn_point without consuming
        // a Nether respawn anchor charge on End exit (BH-R1-181).
        var has_pre_anchor = false;
        var pre_anchor_blk: u16 = 0;
        if pmgr.players[pidx].has_respawn_point
            && !pmgr.players[pidx].respawn_forced
            && pmgr.players[pidx].respawn_dim == world::DIM_NETHER
            && bdim_is_finite(pmgr.players[pidx].respawn_x)
            && bdim_is_finite(pmgr.players[pidx].respawn_y)
            && bdim_is_finite(pmgr.players[pidx].respawn_z)
        {
            let abx = floor(pmgr.players[pidx].respawn_x) as i32;
            let aby = (floor(pmgr.players[pidx].respawn_y) as i32) - 1;
            let abz = floor(pmgr.players[pidx].respawn_z) as i32;
            pre_anchor_blk = world::get_block_dim(w, world::DIM_NETHER, abx, aby, abz);
            has_pre_anchor = true;
        }
        let sx, sy, sz = world::find_safe_spawn(w);
        let rinfo = player::resolve_respawn_point(pmgr.players[pidx], w, sx, sy, sz);
        if rinfo.anchor_depleted && has_pre_anchor {
            world::set_block_dim(w, rinfo.dim, rinfo.anchor_x, rinfo.anchor_y, rinfo.anchor_z, pre_anchor_blk);
        }
        if rinfo.dim == world::DIM_END {
            to_dim = world::DIM_OVERWORLD;
            dest_x = sx + 0.5;
            dest_y = world::safe_respawn_y(w, sx, sz, sy);
            dest_z = sz + 0.5;
        } else {
            to_dim = rinfo.dim;
            dest_x = rinfo.x;
            dest_y = rinfo.y;
            dest_z = rinfo.z;
            set_yaw = true;
            new_yaw = rinfo.angle;
        }
    } else {
        to_dim = world::DIM_END;
        ensure_end_spawn_platform(w);
        let ex, ey, ez = dimension::end_spawn_platform();
        dest_x = ex;
        dest_y = ey;
        dest_z = ez;
        set_yaw = true;
        new_yaw = 90.0;
        set_pitch = true;
        new_pitch = 0.0;
    }

    if !initiate_bedrock_dimension_change_impl(
        s,
        peer_idx,
        w,
        pmgr,
        mobs,
        drop_store,
        has_entities,
        to_dim,
        dest_x,
        dest_y,
        dest_z,
        false,
    ) {
        return false;
    }
    if set_yaw { pmgr.players[pidx].yaw = new_yaw; }
    if set_pitch { pmgr.players[pidx].pitch = new_pitch; }
    s.peers[peer_idx].portal_ticks = 0;
    s.peers[peer_idx].portal_cooldown = NETHER_PORTAL_COOLDOWN_TICKS;
    return true;
}

// Executes a Bedrock End portal transition with full mob dismount and old-dimension entity cleanup.
fn trigger_bedrock_end_portal_with_entities(
    s:          Server&,
    peer_idx:   i64,
    w:          world::World&,
    pmgr:       player::Manager&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
) -> bool {
    return trigger_bedrock_end_portal_impl(s, peer_idx, w, pmgr, mobs, drop_store, true);
}

// Executes a Bedrock End portal transition (Overworld -> End platform, or End -> Overworld spawn).
fn trigger_bedrock_end_portal(
    s:        Server&,
    peer_idx: i64,
    w:        world::World&,
    pmgr:     player::Manager&,
) -> bool {
    var empty_mobs = mob::Store {};
    var empty_drops = drops::Store {};
    return trigger_bedrock_end_portal_impl(s, peer_idx, w, pmgr, empty_mobs, empty_drops, false);
}

fn tick_bedrock_portal_transition_impl(
    s:            Server&,
    peer_idx:     i64,
    w:            world::World&,
    pmgr:         player::Manager&,
    mobs:         mob::Store&,
    drop_store:   drops::Store&,
    has_entities: bool,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len { return false; }
    if !s.peers[peer_idx].active || !s.peers[peer_idx].spawned || s.peers[peer_idx].pending_disconnect {
        return false;
    }
    if s.peers[peer_idx].dim_change.in_progress { return false; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len || !pmgr.players[pidx].alive { return false; }

    let p = pmgr.players[pidx];
    if !bdim_is_finite(p.x) || !bdim_is_finite(p.y) || !bdim_is_finite(p.z) { return false; }
    if p.x < -30000000.0 || p.x > 30000000.0 || p.z < -30000000.0 || p.z > 30000000.0 || p.y < -1024.0 || p.y > 1024.0 {
        return false;
    }
    let dim = s.peers[peer_idx].current_dim;
    let bx = floor(p.x) as i32;
    let by = floor(p.y) as i32;
    let bz = floor(p.z) as i32;
    let blk, loaded = world::get_block_if_loaded_dim(w, dim, bx, by, bz);
    let blk_upper, loaded_upper = world::get_block_if_loaded_dim(w, dim, bx, by + 1, bz);

    let in_nether = (loaded && is_nether_portal_block(blk)) || (loaded_upper && is_nether_portal_block(blk_upper));
    let in_end = (loaded && is_end_portal_block(blk)) || (loaded_upper && is_end_portal_block(blk_upper));

    if !in_nether && !in_end {
        s.peers[peer_idx].portal_ticks = 0;
        if s.peers[peer_idx].portal_cooldown > 0 {
            s.peers[peer_idx].portal_cooldown--;
        }
        return false;
    }

    if s.peers[peer_idx].portal_cooldown > 0 {
        return false;
    }

    if in_end {
        return trigger_bedrock_end_portal_impl(s, peer_idx, w, pmgr, mobs, drop_store, has_entities);
    }

    // Nether portal dwell check: Creative = 0 ticks (instant),
    // Survival/Adventure honors `players_nether_portal_default_delay` gamerule (default 80 ticks).
    var delay = if p.gamemode == 1 {
        NETHER_PORTAL_CREATIVE_DELAY_TICKS
    } else {
        command::g_gamerules.players_nether_portal_default_delay
    };
    if delay < 0 { delay = 0; }
    if delay <= 0 {
        return trigger_bedrock_nether_portal_impl(s, peer_idx, w, pmgr, mobs, drop_store, has_entities);
    }
    if s.peers[peer_idx].portal_ticks < delay {
        s.peers[peer_idx].portal_ticks++;
    }
    if s.peers[peer_idx].portal_ticks >= delay {
        return trigger_bedrock_nether_portal_impl(s, peer_idx, w, pmgr, mobs, drop_store, has_entities);
    }
    return false;
}

// Per-tick portal check with full mob dismount and old-dimension mob/drop/XP-orb RemoveActor cleanup.
fn tick_bedrock_portal_transition_with_entities(
    s:          Server&,
    peer_idx:   i64,
    w:          world::World&,
    pmgr:       player::Manager&,
    mobs:       mob::Store&,
    drop_store: drops::Store&,
) -> bool {
    return tick_bedrock_portal_transition_impl(s, peer_idx, w, pmgr, mobs, drop_store, true);
}

// Per-tick portal check for a spawned Bedrock peer: tracks Survival 80-tick / Creative 0-tick
// Nether portal dwell time, 300-tick exit cooldown, and immediate End portal entry.
fn tick_bedrock_portal_transition(
    s:        Server&,
    peer_idx: i64,
    w:        world::World&,
    pmgr:     player::Manager&,
) -> bool {
    var empty_mobs = mob::Store {};
    var empty_drops = drops::Store {};
    return tick_bedrock_portal_transition_impl(s, peer_idx, w, pmgr, empty_mobs, empty_drops, false);
}

// Handles C->S ServerboundLoadingScreenPacket (312) safely with bounds & loadingScreenId validation.
// During initial world spawn (before SetLocalPlayerAsInitialized), Bedrock 26.66 sends
// START/END ServerboundLoadingScreen packets with no active dimension transition.
fn handle_bedrock_serverbound_loading_screen(s: Server&, peer_idx: i64, body: const u8[:]) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect {
        return false;
    }
    if !s.peers[peer_idx].dim_change.in_progress && !is_local_player_initialized(s, peer_idx) {
        let ls, dec_ok = decode_serverbound_loading_screen(body);
        if dec_ok && (ls.packet_type == LOADING_SCREEN_TYPE_START || ls.packet_type == LOADING_SCREEN_TYPE_END) {
            return true;
        }
        logging::warn("bedrock", "Rejected malformed initial-spawn ServerboundLoadingScreen packet");
        return false;
    }
    let ok = handle_bedrock_loading_screen(s.peers[peer_idx].dim_change, body);
    if !ok {
        logging::warn("bedrock", "Rejected malformed or unexpected ServerboundLoadingScreen packet");
    }
    return ok;
}

// Handles C->S PlayerAction(ChangeDimensionAck = 14): completes the dimension transition state,
// emits PlayStatus(PLAYER_SPAWN) + S->C PlayerAction(ChangeDimensionAck) + MovePlayer teleport
// + SetTime + UpdateAbilities, and pumps destination chunks.
fn handle_bedrock_dimension_change_ack(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    w:        world::World&,
    pmgr:     player::Manager&,
    perms:    permission::Engine&,
) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || !s.peers[peer_idx].active || s.peers[peer_idx].pending_disconnect {
        return false;
    }
    if pidx < 0 || pidx >= pmgr.players.len || s.peers[peer_idx].player_idx != pidx { return false; }

    let eid = pmgr.players[pidx].entity_id as! u64;
    g_bdim_pkt.clear();
    g_bdim_ack.clear();
    if !handle_bedrock_change_dimension_ack(s.peers[peer_idx].dim_change, eid, g_bdim_pkt, g_bdim_ack) {
        return false;
    }

    send_reliable(s, peer_idx, g_bdim_pkt);
    send_reliable(s, peer_idx, g_bdim_ack);

    let p = pmgr.players[pidx];
    player::mark_server_teleport(pmgr.players[pidx], p.x, p.y, p.z, 1000000000);
    let eye_y: f32 = (p.y + 1.62) as f32;
    g_bdim_pkt.clear();
    bedrock_packets::encode_move_player_teleport(g_bdim_pkt, eid, p.x as f32, eye_y, p.z as f32, p.pitch, p.yaw);
    send_reliable(s, peer_idx, g_bdim_pkt);

    g_bdim_pkt.clear();
    bedrock_packets::encode_set_time(g_bdim_pkt, w.daytime as i32);
    send_reliable(s, peer_idx, g_bdim_pkt);

    let is_op = permission::is_op(perms, p.username);
    g_bdim_pkt.clear();
    bedrock_packets::encode_update_abilities(g_bdim_pkt, p.entity_id, p.gamemode, is_op);
    send_reliable(s, peer_idx, g_bdim_pkt);

    pump_peer_chunks(s, peer_idx, w, 12);
    return true;
}

// ==================== Bedrock 26.66 Virtual-Sector Mapping & Per-Player Ambience ====================

const BEDROCK_SECTOR_STRIDE:        i32 = 4096;
const BEDROCK_SECTOR_HALF_EXTENT:   i32 = 1536;
const BEDROCK_SECTOR_OVERWORLD_Z:   i32 = 10000;
const BEDROCK_SECTOR_NETHER_Z:      i32 = 14096;
const BEDROCK_SECTOR_END_Z:         i32 = 18192;
const BEDROCK_SECTOR_CAP_OVERWORLD: i32 = 16;
const BEDROCK_SECTOR_CAP_NETHER:    i32 = 12;
const BEDROCK_SECTOR_CAP_END:       i32 = 12;
const BEDROCK_SECTOR_MAX_SLOT_IDX:  i32 = 4096;
const BEDROCK_SECTOR_MAX_SLOTS:     i64 = 64;
const BEDROCK_MAX_PEER_AMBIENCE:    i64 = 32;

struct BedrockDimensionAmbience {
    fog_id:         u8[..64] = "",
    sky_color_rgb:  u32      = 0x78A7FF,
    biome_tint_rgb: u32      = 0x79C05A,
    fixed_time:     i32      = 0,
    has_fixed_time: bool     = false,
    ambient_light:  f32      = 0.0,
    has_skylight:   bool     = true,
    has_ceiling:    bool     = false,
    rain_level:     f32      = 0.0,
    thunder_level:  f32      = 0.0,
}

struct BedrockSectorMapping {
    dim_id:      i32                      = 0,
    proxy_dim:   i32                      = 0,
    slot_idx:    i32                      = 0,
    bedrock_dim: i32                      = 0,
    offset_x:    i32                      = 0,
    offset_z:    i32                      = 0,
    ambience:    BedrockDimensionAmbience = BedrockDimensionAmbience {},
    active:      bool                     = false,
}

struct BedrockSectorTable {
    entries:      BedrockSectorMapping[..64] = [],
    ow_count:     i32                        = 0,
    nether_count: i32                        = 0,
    end_count:    i32                        = 0,
}

struct PeerDimensionAmbienceState {
    active:      bool                     = false,
    logical_dim: i32                      = 0,
    proxy_dim:   i32                      = 0,
    slot_idx:    i32                      = 0,
    bedrock_dim: i32                      = 0,
    offset_x:    i32                      = 0,
    offset_z:    i32                      = 0,
    ambience:    BedrockDimensionAmbience = BedrockDimensionAmbience {},
    dirty:       bool                     = false,
}

var g_peer_dim_ambience: PeerDimensionAmbienceState[32] = [PeerDimensionAmbienceState {}; 32];

fn bdim_copy_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn bdim_abs_f64(v: f64) -> f64 {
    return if v < 0.0 { -v } else { v };
}

fn is_valid_proxy_dim(proxy_dim: i32) -> bool {
    return proxy_dim == world::DIM_OVERWORLD || proxy_dim == world::DIM_NETHER || proxy_dim == world::DIM_END;
}

// Deterministic non-overlapping Bedrock virtual-sector mapping.
// Vanilla dimensions (0, -1, 1) stay untouched at (0, 0) offset.
// Custom dimensions map into 4096-block spaced sectors per proxy dimension:
// - Overworld proxy (0):  bedrock_dim = 0, offset_z = 10000, offset_x = slot_idx * 4096
// - Nether proxy (-1):    bedrock_dim = 1, offset_z = 14096, offset_x = slot_idx * 4096
// - End proxy (1):        bedrock_dim = 2, offset_z = 18192, offset_x = slot_idx * 4096
fn bedrock_sector_for_dim(dim_id: i32, proxy_dim: i32, slot_idx: i32) -> i32, i32, i32 {
    if dim_id == world::DIM_OVERWORLD { return bedrock_packets::BEDROCK_DIM_OVERWORLD, 0, 0; }
    if dim_id == world::DIM_NETHER { return bedrock_packets::BEDROCK_DIM_NETHER, 0, 0; }
    if dim_id == world::DIM_END { return bedrock_packets::BEDROCK_DIM_END, 0, 0; }
    var safe_slot = slot_idx;
    if safe_slot < 0 { safe_slot = 0; }
    if safe_slot > BEDROCK_SECTOR_MAX_SLOT_IDX { safe_slot = BEDROCK_SECTOR_MAX_SLOT_IDX; }
    let ox = safe_slot * BEDROCK_SECTOR_STRIDE;
    if proxy_dim == world::DIM_NETHER {
        return bedrock_packets::BEDROCK_DIM_NETHER, ox, BEDROCK_SECTOR_NETHER_Z;
    }
    if proxy_dim == world::DIM_END {
        return bedrock_packets::BEDROCK_DIM_END, ox, BEDROCK_SECTOR_END_Z;
    }
    return bedrock_packets::BEDROCK_DIM_OVERWORLD, ox, BEDROCK_SECTOR_OVERWORLD_Z;
}

// Translates a logical custom-dimension coordinate into its Bedrock wire dimension and offset sector position.
fn logical_to_bedrock_sector_pos(
    dim_id:    i32,
    proxy_dim: i32,
    slot_idx:  i32,
    x:         f64,
    y:         f64,
    z:         f64,
) -> i32, f64, f64, f64 {
    let bdim, ox, oz = bedrock_sector_for_dim(dim_id, proxy_dim, slot_idx);
    return bdim, x + ox, y, z + oz;
}

// Translates a Bedrock sector wire position back into exact logical dimension coordinates.
fn bedrock_sector_to_logical_pos(
    dim_id:    i32,
    proxy_dim: i32,
    slot_idx:  i32,
    bx:        f64,
    by:        f64,
    bz:        f64,
) -> f64, f64, f64 {
    let _, ox, oz = bedrock_sector_for_dim(dim_id, proxy_dim, slot_idx);
    return bx - ox, by, bz - oz;
}

fn default_ambience_for_proxy(
    proxy_dim:      i32,
    fog_id:         const u8[:],
    has_fixed_time: bool,
    fixed_time:     i32,
    ambient_light:  f32,
) -> BedrockDimensionAmbience {
    var amb = BedrockDimensionAmbience {};
    bdim_copy_64(amb.fog_id, fog_id);
    amb.has_fixed_time = has_fixed_time;
    amb.fixed_time = fixed_time;
    amb.ambient_light = ambient_light;
    if proxy_dim == world::DIM_NETHER {
        amb.sky_color_rgb = 0x330808;
        amb.biome_tint_rgb = 0x90814D;
        amb.has_skylight = false;
        amb.has_ceiling = true;
    } else if proxy_dim == world::DIM_END {
        amb.sky_color_rgb = 0x0B0814;
        amb.biome_tint_rgb = 0x8EB971;
        amb.has_skylight = false;
        amb.has_ceiling = false;
    }
    return amb;
}

fn reset_bedrock_sector_table(tbl: BedrockSectorTable&) {
    tbl.entries.clear();
    tbl.ow_count = 0;
    tbl.nether_count = 0;
    tbl.end_count = 0;
}

fn find_bedrock_sector_by_dim(tbl: const BedrockSectorTable&, dim_id: i32) -> i64 {
    for i in tbl.entries.len {
        if tbl.entries[i].active && tbl.entries[i].dim_id == dim_id { return i; }
    }
    return -1;
}

fn register_bedrock_sector(
    tbl:       BedrockSectorTable&,
    dim_id:    i32,
    proxy_dim: i32,
    amb:       const BedrockDimensionAmbience&,
) -> i32, bool {
    if is_valid_world_dim(dim_id) || !is_valid_proxy_dim(proxy_dim) { return -1, false; }
    if find_bedrock_sector_by_dim(tbl, dim_id) >= 0 { return -1, false; }
    if tbl.entries.len >= BEDROCK_SECTOR_MAX_SLOTS { return -1, false; }

    var slot: i32 = 0;
    if proxy_dim == world::DIM_OVERWORLD {
        if tbl.ow_count >= BEDROCK_SECTOR_CAP_OVERWORLD { return -1, false; }
        slot = tbl.ow_count;
        tbl.ow_count += 1;
    } else if proxy_dim == world::DIM_NETHER {
        if tbl.nether_count >= BEDROCK_SECTOR_CAP_NETHER { return -1, false; }
        slot = tbl.nether_count;
        tbl.nether_count += 1;
    } else {
        if tbl.end_count >= BEDROCK_SECTOR_CAP_END { return -1, false; }
        slot = tbl.end_count;
        tbl.end_count += 1;
    }

    let bdim, ox, oz = bedrock_sector_for_dim(dim_id, proxy_dim, slot);
    var entry = BedrockSectorMapping {};
    entry.dim_id = dim_id;
    entry.proxy_dim = proxy_dim;
    entry.slot_idx = slot;
    entry.bedrock_dim = bdim;
    entry.offset_x = ox;
    entry.offset_z = oz;
    entry.ambience = amb;
    entry.active = true;
    tbl.entries.push(entry);
    return slot, true;
}

fn detect_bedrock_sector_at(tbl: const BedrockSectorTable&, bedrock_dim: i32, bx: f64, bz: f64) -> i64 {
    if !is_valid_bedrock_dim(bedrock_dim) || !bdim_is_finite(bx) || !bdim_is_finite(bz) { return -1; }
    for i in tbl.entries.len {
        if !tbl.entries[i].active || tbl.entries[i].bedrock_dim != bedrock_dim { continue; }
        if bdim_abs_f64(bx - tbl.entries[i].offset_x) <= BEDROCK_SECTOR_HALF_EXTENT
            && bdim_abs_f64(bz - tbl.entries[i].offset_z) <= BEDROCK_SECTOR_HALF_EXTENT
        {
            return i;
        }
    }
    return -1;
}

fn reset_peer_dim_ambience(peer_idx: i64) {
    if peer_idx < 0 || peer_idx >= BEDROCK_MAX_PEER_AMBIENCE { return; }
    g_peer_dim_ambience[peer_idx] = PeerDimensionAmbienceState {};
}

fn set_peer_dim_ambience(peer_idx: i64, m: const BedrockSectorMapping&) -> bool {
    if peer_idx < 0 || peer_idx >= BEDROCK_MAX_PEER_AMBIENCE || !m.active { return false; }
    var st = PeerDimensionAmbienceState {};
    st.active = true;
    st.logical_dim = m.dim_id;
    st.proxy_dim = m.proxy_dim;
    st.slot_idx = m.slot_idx;
    st.bedrock_dim = m.bedrock_dim;
    st.offset_x = m.offset_x;
    st.offset_z = m.offset_z;
    st.ambience = m.ambience;
    st.dirty = true;
    g_peer_dim_ambience[peer_idx] = st;
    return true;
}

fn get_peer_dim_ambience(peer_idx: i64) -> PeerDimensionAmbienceState, bool {
    if peer_idx < 0 || peer_idx >= BEDROCK_MAX_PEER_AMBIENCE || !g_peer_dim_ambience[peer_idx].active {
        return PeerDimensionAmbienceState {}, false;
    }
    return g_peer_dim_ambience[peer_idx], true;
}

// Emits per-player time and weather packets matching the peer's active custom-sector ambience.
// Fog stack (`fog_id`) and sky/biome tint RGB stay stored on `g_peer_dim_ambience[peer_idx]`
// for callers once a canonical PlayerFog wire constant is registered in `bedrock_packets`.
fn sync_peer_dim_ambience(s: Server&, peer_idx: i64, w: world::World&) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len || peer_idx >= BEDROCK_MAX_PEER_AMBIENCE { return false; }
    if !s.peers[peer_idx].active || !g_peer_dim_ambience[peer_idx].active { return false; }
    let amb = g_peer_dim_ambience[peer_idx].ambience;

    let time_val = if amb.has_fixed_time { amb.fixed_time } else { w.daytime as i32 };
    g_bdim_aux.clear();
    bedrock_packets::encode_set_time(g_bdim_aux, time_val);
    send_reliable(s, peer_idx, g_bdim_aux);

    let max_w: f32 = bedrock_packets::LEVEL_EVENT_WEATHER_MAX_DATA;
    let do_rain = amb.has_skylight && amb.rain_level > 0.0;
    var rain_data: i32 = 0;
    if do_rain {
        var cr: f32 = amb.rain_level;
        if cr > 1.0 { cr = 1.0; }
        let sr = (cr * max_w) as i32;
        rain_data = if sr > 0 { sr } else { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA };
    }
    let rain_ev = if do_rain { bedrock_packets::LEVEL_EVENT_START_RAIN } else { bedrock_packets::LEVEL_EVENT_STOP_RAIN };
    g_bdim_aux.clear();
    bedrock_packets::encode_level_event(g_bdim_aux, rain_ev, 0.0, 0.0, 0.0, rain_data);
    send_reliable(s, peer_idx, g_bdim_aux);

    let do_thunder = do_rain && amb.thunder_level > 0.0;
    var th_data: i32 = 0;
    if do_thunder {
        var ct: f32 = amb.thunder_level;
        if ct > 1.0 { ct = 1.0; }
        let st = (ct * max_w) as i32;
        th_data = if st > 0 { st } else { bedrock_packets::LEVEL_EVENT_WEATHER_SMOOTH_DATA };
    }
    let th_ev = if do_thunder { bedrock_packets::LEVEL_EVENT_START_THUNDER } else { bedrock_packets::LEVEL_EVENT_STOP_THUNDER };
    g_bdim_aux.clear();
    bedrock_packets::encode_level_event(g_bdim_aux, th_ev, 0.0, 0.0, 0.0, th_data);
    send_reliable(s, peer_idx, g_bdim_aux);

    g_peer_dim_ambience[peer_idx].dirty = false;
    return true;
}
