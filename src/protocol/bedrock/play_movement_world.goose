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
    if !blocks::is_solid(blk) || blocks::is_air_like(blk) || blocks::is_liquid(blk) {
        return false;
    }
    if interact::is_big_dripleaf_full_tilt(blk) {
        return false;
    }
    return true;
}

fn bmvw_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn brmw_finite_f32(v: f32) -> f32 {
    if v == v && (v - v) == 0.0 {
        return v;
    }
    return 0.0;
}

fn brmw_clamp_xz(v: f64) -> f64 {
    if v < -30000000.0 { return -30000000.0; }
    if v > 30000000.0 { return 30000000.0; }
    return v;
}

fn brmw_coord_in_bounds(x: f64, y: f64, z: f64) -> bool {
    if !bmvw_is_finite(x) || !bmvw_is_finite(y) || !bmvw_is_finite(z) {
        return false;
    }
    return x >= -30000000.0 && x <= 30000000.0
        && z >= -30000000.0 && z <= 30000000.0
        && y >= -2000000.0 && y <= 2000000.0;
}

fn bmvw_dim_min_y(dim: i32) -> i32 {
    if dim == world::DIM_NETHER || dim == world::DIM_END {
        return 0;
    }
    return -64;
}

fn bmvw_dim_max_y(dim: i32) -> i32 {
    if dim == world::DIM_NETHER {
        return 127;
    }
    if dim == world::DIM_END {
        return 255;
    }
    return 319;
}

fn bmvw_has_headroom(w: world::World&, dim: i32, bx: i32, feet_y: i32, bz: i32, max_y: i32) -> bool {
    if feet_y + 1 > max_y {
        return false;
    }
    let b0, ok0 = world::get_block_if_loaded_dim(w, dim, bx, feet_y, bz);
    if ok0 && is_solid_support_block(b0) {
        return false;
    }
    let b1, ok1 = world::get_block_if_loaded_dim(w, dim, bx, feet_y + 1, bz);
    if ok1 && is_solid_support_block(b1) {
        return false;
    }
    return true;
}

// Compute a safe solid floor Y for vehicle/horse dismount so Bedrock players never fall 1 block through the floor.
fn compute_safe_dismount_y_dim(w: world::World&, dim: i32, vx: f64, vy: f64, vz: f64) -> f64 {
    let min_y = bmvw_dim_min_y(dim);
    let max_y = bmvw_dim_max_y(dim);
    let min_yf = min_y + 0.0;
    let max_yf = max_y + 0.0;
    let fallback_y: f64 = if dim == world::DIM_END { 49.0 } else { 64.0 };
    if !bmvw_is_finite(vx) || !bmvw_is_finite(vy) || !bmvw_is_finite(vz) {
        return fallback_y;
    }
    let cx: f64 = brmw_clamp_xz(vx);
    let cz: f64 = brmw_clamp_xz(vz);
    var cy: f64 = vy;
    if cy < min_yf { cy = min_yf; }
    if cy > max_yf { cy = max_yf; }
    let bx = floor(cx) as i32;
    let by = floor(cy) as i32;
    let bz = floor(cz) as i32;

    let b_at, ok_at = world::get_block_if_loaded_dim(w, dim, bx, by, bz);
    if ok_at && is_solid_support_block(b_at) && bmvw_has_headroom(w, dim, bx, by + 1, bz, max_y) {
        return by + 1.0;
    }
    let b_below, ok_below = world::get_block_if_loaded_dim(w, dim, bx, by - 1, bz);
    if ok_below && is_solid_support_block(b_below) && bmvw_has_headroom(w, dim, bx, by, bz, max_y) {
        return by;
    }
    if (ok_at && is_solid_support_block(b_at)) || (ok_below && is_solid_support_block(b_below)) {
        var step: i32 = 1;
        while step <= 3 {
            let cand = by + step;
            if bmvw_has_headroom(w, dim, bx, cand, bz, max_y) {
                return cand;
            }
            step++;
        }
    }
    var out_y: f64 = cy + 0.5;
    if out_y < min_yf { out_y = min_yf; }
    let max_feet_f = (max_y - 1) + 0.0;
    if out_y > max_feet_f { out_y = max_feet_f; }
    let out_by = floor(out_y) as i32;
    if !bmvw_has_headroom(w, dim, bx, out_by, bz, max_y) && bmvw_has_headroom(w, dim, bx, by, bz, max_y) {
        var safe_cy: f64 = cy;
        if safe_cy > max_feet_f { safe_cy = max_feet_f; }
        return safe_cy;
    }
    return out_y;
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
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let pdim = pmgr.players[pidx].dim;
    let raw_x = if bmvw_is_finite(vx) { vx } else if bmvw_is_finite(pmgr.players[pidx].x) { pmgr.players[pidx].x } else { 0.0 };
    let raw_z = if bmvw_is_finite(vz) { vz } else if bmvw_is_finite(pmgr.players[pidx].z) { pmgr.players[pidx].z } else { 0.0 };
    let sx = brmw_clamp_xz(raw_x);
    let sz = brmw_clamp_xz(raw_z);
    let safe_y = compute_safe_dismount_y_dim(w, pdim, sx, vy, sz);
    let grounded = is_solid_ground_at_dim(w, pdim, sx, safe_y, sz);
    pmgr.players[pidx].riding_entity_id = -1;
    pmgr.players[pidx].x = sx;
    pmgr.players[pidx].y = safe_y;
    pmgr.players[pidx].z = sz;
    pmgr.players[pidx].on_ground = grounded;
    pmgr.players[pidx].fall_distance = 0.0;
    player::mark_server_teleport(pmgr.players[pidx], sx, safe_y, sz, 600000000);
    var ulnk: u8[>..] = [];
    bedrock_packets::encode_set_actor_link(ulnk, vehicle_id, pmgr.players[pidx].entity_id, 0);
    broadcast_game_packet_dim(s, pdim, ulnk);
    if peer_idx >= 0 && peer_idx < s.peers.len {
        var tp_pkt: u8[>..] = [];
        bedrock_packets::encode_move_player_teleport(
            tp_pkt,
            pmgr.players[pidx].entity_id as! u64,
            sx as f32,
            (safe_y + 1.62) as f32,
            sz as f32,
            brmw_finite_f32(pmgr.players[pidx].pitch),
            brmw_finite_f32(pmgr.players[pidx].yaw),
        );
        send_reliable(s, peer_idx, tp_pkt);
    }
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
    let fb_x = if rider_pidx >= 0 && bmvw_is_finite(pmgr.players[rider_pidx].x) { pmgr.players[rider_pidx].x } else { 0.0 };
    let fb_z = if rider_pidx >= 0 && bmvw_is_finite(pmgr.players[rider_pidx].z) { pmgr.players[rider_pidx].z } else { 0.0 };
    let sx = brmw_clamp_xz(if bmvw_is_finite(vx) { vx } else { fb_x });
    let sz = brmw_clamp_xz(if bmvw_is_finite(vz) { vz } else { fb_z });
    let safe_y = compute_safe_dismount_y_dim(w, rdim, sx, vy, sz);
    let grounded = is_solid_ground_at_dim(w, rdim, sx, safe_y, sz);
    if rider_pidx >= 0 {
        pmgr.players[rider_pidx].riding_entity_id = -1;
        pmgr.players[rider_pidx].x = sx;
        pmgr.players[rider_pidx].y = safe_y;
        pmgr.players[rider_pidx].z = sz;
        pmgr.players[rider_pidx].on_ground = grounded;
        pmgr.players[rider_pidx].fall_distance = 0.0;
        player::mark_server_teleport(pmgr.players[rider_pidx], sx, safe_y, sz, 600000000);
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
                    sx as f32,
                    (safe_y + 1.62) as f32,
                    sz as f32,
                    brmw_finite_f32(pmgr.players[rider_pidx].pitch),
                    brmw_finite_f32(pmgr.players[rider_pidx].yaw),
                );
                send_reliable(s, pi, tp_pkt);
                break;
            }
        }
    }
}

fn is_solid_ground_at_dim(w: world::World&, dim: i32, x: f64, feet_y: f64, z: f64) -> bool {
    if !brmw_coord_in_bounds(x, feet_y, z) {
        return false;
    }
    let min_y = bmvw_dim_min_y(dim);
    let max_y = bmvw_dim_max_y(dim);
    if feet_y < (min_y - 64) + 0.0 || feet_y > (max_y + 64) + 0.0 {
        return false;
    }
    let ox: f64[5] = [0.0, -0.29, -0.29, 0.29, 0.29];
    let oz: f64[5] = [0.0, -0.29, 0.29, -0.29, 0.29];

    // Full-block top surface check (also covers 14/16-height blocks like soul sand, chest, mud)
    let by = floor(feet_y - 0.20) as i32;
    let top_diff = feet_y - (by + 1);
    if top_diff >= -0.14 && top_diff <= 0.22 {
        for i in 5 {
            let bx = floor(x + ox[i]) as i32;
            let bz = floor(z + oz[i]) as i32;
            let blk, ok = world::get_block_if_loaded_dim(w, dim, bx, by, bz);
            if !ok || !is_solid_support_block(blk) {
                continue;
            }
            let abv, abv_ok = world::get_block_if_loaded_dim(w, dim, bx, by + 1, bz);
            if abv_ok && is_solid_support_block(abv) {
                continue;
            }
            return true;
        }
    }

    // Half-slab / stair / bed / campfire mid-block surface check around Y + 0.5
    let by_slab = floor(feet_y - 0.05) as i32;
    let slab_frac = feet_y - by_slab;
    let slab_diff = if slab_frac >= 0.5 { slab_frac - 0.5 } else { 0.5 - slab_frac };
    if slab_diff <= 0.15 {
        for i in 5 {
            let bx = floor(x + ox[i]) as i32;
            let bz = floor(z + oz[i]) as i32;
            let blk, ok = world::get_block_if_loaded_dim(w, dim, bx, by_slab, bz);
            if !ok || !is_solid_support_block(blk) { continue; }
            let abv, abv_ok = world::get_block_if_loaded_dim(w, dim, bx, by_slab + 1, bz);
            if abv_ok && is_solid_support_block(abv) { continue; }
            g_bmvw_str.clear();
            blocks::append_name(blk, g_bmvw_str);
            if name_contains(g_bmvw_str, "slab")
                || name_contains(g_bmvw_str, "stairs")
                || name_contains(g_bmvw_str, "_bed")
                || name_contains(g_bmvw_str, "campfire")
            {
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
        if !brmw_coord_in_bounds(p.x, p.y, p.z) { continue; }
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
    if w.tick_frozen { return; }
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if !brmw_coord_in_bounds(old_x, old_y, old_z) || !brmw_coord_in_bounds(nx, ny, nz) {
        return;
    }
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
        let old_blk, old_ok = world::get_block_if_loaded_dim(w, pdim, ox, oy, oz);
        if old_ok && redstone::is_pressure_plate(old_blk) {
            let rem = count_bedrock_players_on_plate(pmgr, pdim, ox, oy, oz);
            if redstone::release_pressure_plate_dim(w, pdim, ox, oy, oz, rem, true) {
                emit_block_change_dim(s, pdim, ox, oy, oz, world::get_block_dim(w, pdim, ox, oy, oz));
                trigger_redstone_and_tnt_dim(s, w, pmgr, pdim, ox, oy, oz);
            }
        }
    }

    // Step-on check: spectators/dead players do not depress pressure plates.
    if !new_touch
        || pmgr.players[pidx].gamemode == 3
        || !pmgr.players[pidx].alive
        || pmgr.players[pidx].health <= 0.0
    {
        return;
    }
    let new_blk, new_ok = world::get_block_if_loaded_dim(w, pdim, px, py, pz);
    if !new_ok || !redstone::is_pressure_plate(new_blk) { return; }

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
        if !brmw_coord_in_bounds(p.x, p.y, p.z) { continue; }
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
    if w.tick_frozen { return; }
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if !brmw_coord_in_bounds(old_x, old_y, old_z) || !brmw_coord_in_bounds(nx, ny, nz) {
        return;
    }
    let pdim = pmgr.players[pidx].dim;
    let ox = floor(old_x) as i32;
    let oy = floor(old_y - 0.1) as i32;
    let oy2 = floor(old_y + 0.05) as i32;
    let oz = floor(old_z) as i32;
    let px = floor(nx) as i32;
    let py = floor(ny - 0.1) as i32;
    let py2 = floor(ny + 0.05) as i32;
    let pz = floor(nz) as i32;

    g_bmvw_dripleaf_evs.clear();
    if (ox != px || oy != py || oz != pz) && (ox != px || oy != py2 || oz != pz) {
        let old_dl, old_dl_ok = world::get_block_if_loaded_dim(w, pdim, ox, oy, oz);
        if old_dl_ok && interact::is_big_dripleaf(old_dl) && count_bedrock_players_on_dripleaf(pmgr, pdim, ox, oy, oz) == 0 {
            let _ = interact::step_big_dripleaf_dim(w, pdim, ox, oy, oz, false, g_bmvw_dripleaf_evs);
        }
    }
    if oy2 != oy && (ox != px || oy2 != py || oz != pz) && (ox != px || oy2 != py2 || oz != pz) {
        let old_dl2, old_dl2_ok = world::get_block_if_loaded_dim(w, pdim, ox, oy2, oz);
        if old_dl2_ok && interact::is_big_dripleaf(old_dl2) && count_bedrock_players_on_dripleaf(pmgr, pdim, ox, oy2, oz) == 0 {
            let _ = interact::step_big_dripleaf_dim(w, pdim, ox, oy2, oz, false, g_bmvw_dripleaf_evs);
        }
    }

    if pmgr.players[pidx].gamemode != 3 && pmgr.players[pidx].alive && pmgr.players[pidx].health > 0.0 {
        let new_dl, new_dl_ok = world::get_block_if_loaded_dim(w, pdim, px, py, pz);
        if new_dl_ok && interact::is_big_dripleaf(new_dl) {
            let _ = interact::step_big_dripleaf_dim(w, pdim, px, py, pz, true, g_bmvw_dripleaf_evs);
        } else if py2 != py {
            let new_dl2, new_dl2_ok = world::get_block_if_loaded_dim(w, pdim, px, py2, pz);
            if new_dl2_ok && interact::is_big_dripleaf(new_dl2) {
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
