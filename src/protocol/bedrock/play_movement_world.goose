// Bedrock Edition Protocol 2225 ground support, dismount sync, pressure plate, and big dripleaf helpers.
namespace bedrock_proto;

import std;
import gameplay.blocks;
import world.world;
import world.redstone;
import world.interact;
import entity.player;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;

// Module-level reusable scratch buffers for 20 Hz Bedrock movement world checks.
var g_bmvw_pkt:          u8[>..]                      = [];
var g_bmvw_str:          u8[>..]                      = [];
var g_bmvw_dripleaf_evs: interact::DripleafEvent[>..] = [];

fn is_solid_support_block(blk: u16) -> bool {
    if blk == blocks::AIR || blocks::is_replaceable(blk) || blocks::is_fluid(blk) || blocks::is_fall_reset(blk) {
        return false;
    }
    if interact::is_big_dripleaf_full_tilt(blk) {
        return false;
    }
    return true;
}

// Compute a safe solid floor Y for vehicle/horse dismount so Bedrock players never fall 1 block through the floor.
fn compute_safe_dismount_y_dim(w: world::World&, dim: i32, vx: f64, vy: f64, vz: f64) -> f64 {
    let bx = floor(vx) as i32;
    let by = floor(vy) as i32;
    let bz = floor(vz) as i32;
    if is_solid_support_block(world::get_block_dim(w, dim, bx, by, bz)) {
        return by + 1.0;
    }
    if is_solid_support_block(world::get_block_dim(w, dim, bx, by - 1, bz)) {
        return by;
    }
    return vy + 0.5;
}

fn compute_safe_dismount_y(w: world::World&, vx: f64, vy: f64, vz: f64) -> f64 {
    return compute_safe_dismount_y_dim(w, world::DIM_OVERWORLD, vx, vy, vz);
}

fn send_bedrock_dismount_sync(
    s:          Server&,
    peer_idx:   i64,
    pmgr:       player::Manager&,
    pidx:       i64,
    vehicle_id: i32,
    vx:         f64,
    vy:         f64,
    vz:         f64,
    w:          world::World&,
) {
    let safe_y = compute_safe_dismount_y_dim(w, pmgr.players[pidx].dim, vx, vy, vz);
    pmgr.players[pidx].riding_entity_id = -1;
    pmgr.players[pidx].x = vx;
    pmgr.players[pidx].y = safe_y;
    pmgr.players[pidx].z = vz;
    pmgr.players[pidx].on_ground = true;
    pmgr.players[pidx].fall_distance = 0.0;
    player::mark_server_teleport(pmgr.players[pidx], vx, safe_y, vz, 600000000);
    var ulnk: u8[>..] = [];
    bedrock_packets::encode_set_actor_link(ulnk, vehicle_id, pmgr.players[pidx].entity_id, 0);
    broadcast_game_packet_dim(s, pmgr.players[pidx].dim, ulnk);
    var tp_pkt: u8[>..] = [];
    bedrock_packets::encode_move_player_teleport(
        tp_pkt,
        pmgr.players[pidx].entity_id as! u64,
        vx as f32,
        (safe_y + 1.62) as f32,
        vz as f32,
        pmgr.players[pidx].pitch,
        pmgr.players[pidx].yaw,
    );
    send_reliable(s, peer_idx, tp_pkt);
}

fn dismount_bedrock_rider_by_entity_id(
    s:          Server&,
    pmgr:       player::Manager&,
    rider_eid:  i32,
    vehicle_id: i32,
    vx:         f64,
    vy:         f64,
    vz:         f64,
    w:          world::World&,
) {
    if rider_eid <= 0 { return; }
    var rider_pidx: i64 = -1;
    for ri in pmgr.players.len {
        if pmgr.players[ri].entity_id == rider_eid {
            rider_pidx = ri;
            break;
        }
    }
    let rdim = if rider_pidx >= 0 { pmgr.players[rider_pidx].dim } else { world::DIM_OVERWORLD };
    let safe_y = compute_safe_dismount_y_dim(w, rdim, vx, vy, vz);
    if rider_pidx >= 0 {
        pmgr.players[rider_pidx].riding_entity_id = -1;
        pmgr.players[rider_pidx].x = vx;
        pmgr.players[rider_pidx].y = safe_y;
        pmgr.players[rider_pidx].z = vz;
        pmgr.players[rider_pidx].on_ground = true;
        pmgr.players[rider_pidx].fall_distance = 0.0;
        player::mark_server_teleport(pmgr.players[rider_pidx], vx, safe_y, vz, 600000000);
    }
    var ulnk: u8[>..] = [];
    bedrock_packets::encode_set_actor_link(ulnk, vehicle_id, rider_eid, 0);
    broadcast_game_packet_dim(s, rdim, ulnk);
    if rider_pidx >= 0 {
        for pi in s.peers.len {
            if s.peers[pi].active && s.peers[pi].spawned && s.peers[pi].player_idx == rider_pidx {
                var tp_pkt: u8[>..] = [];
                bedrock_packets::encode_move_player_teleport(
                    tp_pkt,
                    rider_eid as! u64,
                    vx as f32,
                    (safe_y + 1.62) as f32,
                    vz as f32,
                    pmgr.players[rider_pidx].pitch,
                    pmgr.players[rider_pidx].yaw,
                );
                send_reliable(s, pi, tp_pkt);
                break;
            }
        }
    }
}

fn is_solid_ground_at_dim(w: world::World&, dim: i32, x: f64, feet_y: f64, z: f64) -> bool {
    let ox: f64[5] = [0.0, -0.29, -0.29, 0.29, 0.29];
    let oz: f64[5] = [0.0, -0.29, 0.29, -0.29, 0.29];

    // Full-block top surface check (mirrors Go isSolidGroundAt)
    let by = floor(feet_y - 0.20) as i32;
    let top_diff = feet_y - (by + 1);
    if top_diff >= -0.12 && top_diff <= 0.22 {
        for i in 5 {
            let bx = floor(x + ox[i]) as i32;
            let bz = floor(z + oz[i]) as i32;
            if !is_solid_support_block(world::get_block_dim(w, dim, bx, by, bz)) {
                continue;
            }
            if is_solid_support_block(world::get_block_dim(w, dim, bx, by + 1, bz)) {
                continue;
            }
            return true;
        }
    }

    // Half-slab / stair mid-block surface check around Y + 0.5
    let by_slab = floor(feet_y - 0.05) as i32;
    let slab_frac = feet_y - by_slab;
    let slab_diff = if slab_frac >= 0.5 { slab_frac - 0.5 } else { 0.5 - slab_frac };
    if slab_diff <= 0.15 {
        for i in 5 {
            let bx = floor(x + ox[i]) as i32;
            let bz = floor(z + oz[i]) as i32;
            let blk = world::get_block_dim(w, dim, bx, by_slab, bz);
            if !is_solid_support_block(blk) { continue; }
            g_bmvw_str.clear();
            blocks::append_name(blk, g_bmvw_str);
            if name_contains(g_bmvw_str, "slab") || name_contains(g_bmvw_str, "stairs") {
                return true;
            }
        }
    }
    return false;
}

fn is_solid_ground_at(w: world::World&, x: f64, feet_y: f64, z: f64) -> bool {
    return is_solid_ground_at_dim(w, world::DIM_OVERWORLD, x, feet_y, z);
}

fn count_bedrock_players_on_plate(pmgr: player::Manager&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == 3 || p.dim != dim { continue; }
        let px = floor(p.x) as i32;
        let py = floor(p.y + 0.05) as i32;
        let pz = floor(p.z) as i32;
        if px == bx && py == by && pz == bz && (p.y - py) < 0.25 {
            count++;
        }
    }
    return count;
}

fn check_bedrock_pressure_plate(
    s:     Server&,
    pidx:  i64,
    old_x: f64,
    old_y: f64,
    old_z: f64,
    nx:    f64,
    ny:    f64,
    nz:    f64,
    w:     world::World&,
    pmgr:  player::Manager&,
) {
    let pdim = pmgr.players[pidx].dim;
    let ox = floor(old_x) as i32;
    let oy = floor(old_y + 0.05) as i32;
    let oz = floor(old_z) as i32;
    let old_touch = (old_y - oy) < 0.25;

    let px = floor(nx) as i32;
    let py = floor(ny + 0.05) as i32;
    let pz = floor(nz) as i32;
    let new_touch = (ny - py) < 0.25;

    // Step-off check: if the player left a pressure plate cell, schedule vanilla release when unoccupied.
    if old_touch && (!new_touch || ox != px || oy != py || oz != pz) {
        let old_blk = world::get_block_dim(w, pdim, ox, oy, oz);
        if redstone::is_pressure_plate(old_blk) {
            let rem = count_bedrock_players_on_plate(pmgr, pdim, ox, oy, oz);
            if redstone::release_pressure_plate_dim(w, pdim, ox, oy, oz, rem, true) {
                emit_block_change_dim(s, pdim, ox, oy, oz, world::get_block_dim(w, pdim, ox, oy, oz));
                trigger_redstone_and_tnt_dim(s, w, pmgr, pdim, ox, oy, oz);
            }
        }
    }

    // Step-on check: spectators/dead players do not depress pressure plates.
    let p_cur = pmgr.players[pidx];
    if !new_touch || p_cur.gamemode == 3 || !p_cur.alive || p_cur.health <= 0.0 { return; }
    let new_blk = world::get_block_dim(w, pdim, px, py, pz);
    if !redstone::is_pressure_plate(new_blk) { return; }

    let cnt = count_bedrock_players_on_plate(pmgr, pdim, px, py, pz);
    let eff_cnt: i32 = if cnt > 0 { cnt } else { 1 };
    if redstone::press_pressure_plate_dim(w, pdim, px, py, pz, eff_cnt, true) {
        let new_st = world::get_block_dim(w, pdim, px, py, pz);
        emit_block_change_dim(s, pdim, px, py, pz, new_st);
        g_bmvw_pkt.clear();
        bedrock_packets::encode_play_sound(g_bmvw_pkt, "random.click", px + 0.5, py + 0.5, pz + 0.5, 0.3, 0.6);
        broadcast_game_packet_dim(s, pdim, g_bmvw_pkt);
        trigger_redstone_and_tnt_dim(s, w, pmgr, pdim, px, py, pz);
    }
}

fn count_bedrock_players_on_dripleaf(pmgr: player::Manager&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == 3 || p.dim != dim { continue; }
        let px = floor(p.x) as i32;
        let py = floor(p.y - 0.1) as i32;
        let py2 = floor(p.y + 0.05) as i32;
        let pz = floor(p.z) as i32;
        if px == bx && pz == bz && (py == by || py2 == by) {
            count++;
        }
    }
    return count;
}

fn check_bedrock_big_dripleaf(
    s:     Server&,
    pidx:  i64,
    old_x: f64,
    old_y: f64,
    old_z: f64,
    nx:    f64,
    ny:    f64,
    nz:    f64,
    w:     world::World&,
    pmgr:  player::Manager&,
) {
    let pdim = pmgr.players[pidx].dim;
    let ox = floor(old_x) as i32;
    let oy = floor(old_y - 0.1) as i32;
    let oz = floor(old_z) as i32;
    let px = floor(nx) as i32;
    let py = floor(ny - 0.1) as i32;
    let pz = floor(nz) as i32;

    g_bmvw_dripleaf_evs.clear();
    if ox != px || oy != py || oz != pz {
        if interact::is_big_dripleaf(world::get_block_dim(w, pdim, ox, oy, oz)) && count_bedrock_players_on_dripleaf(pmgr, pdim, ox, oy, oz) == 0 {
            let _ = interact::step_big_dripleaf_dim(w, pdim, ox, oy, oz, false, g_bmvw_dripleaf_evs);
        }
    }

    let p_cur = pmgr.players[pidx];
    if p_cur.gamemode != 3 && p_cur.alive && p_cur.health > 0.0 {
        if interact::is_big_dripleaf(world::get_block_dim(w, pdim, px, py, pz)) {
            let _ = interact::step_big_dripleaf_dim(w, pdim, px, py, pz, true, g_bmvw_dripleaf_evs);
        } else {
            let py2 = floor(ny + 0.05) as i32;
            if py2 != py && interact::is_big_dripleaf(world::get_block_dim(w, pdim, px, py2, pz)) {
                let _ = interact::step_big_dripleaf_dim(w, pdim, px, py2, pz, true, g_bmvw_dripleaf_evs);
            }
        }
    }

    for &ev in g_bmvw_dripleaf_evs {
        emit_block_change_dim(s, pdim, ev.x, ev.y, ev.z, ev.new_state);
        if ev.has_sound && ev.bedrock_sound.len > 0 {
            g_bmvw_pkt.clear();
            bedrock_packets::encode_play_sound(g_bmvw_pkt, ev.bedrock_sound, ev.x + 0.5, ev.y + 0.5, ev.z + 0.5, ev.volume, ev.pitch);
            broadcast_game_packet_dim(s, pdim, g_bmvw_pkt);
        }
    }
}
