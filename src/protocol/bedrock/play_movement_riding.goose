// Bedrock Edition Protocol 2225 boat, minecart, and horse riding input handlers.
namespace bedrock_proto;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.player;
import entity.mob;
import entity.boat;
import entity.vehicle.minecart;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.play_movement_world;

var g_bride_pkt: u8[>..] = [];

fn horse_can_occupy(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    let bx = floor(x) as i32;
    let by = floor(y) as i32;
    let bz = floor(z) as i32;
    if is_solid_support_block(world::get_block_dim(w, dim, bx, by, bz)) { return false; }
    if is_solid_support_block(world::get_block_dim(w, dim, bx, by + 1, bz)) { return false; }
    return true;
}

fn handle_bedrock_riding_input(
    s:               Server&,
    peer_idx:        i64,
    pidx:            i64,
    riding_vid:      i32,
    move_x:          f32, move_z: f32, yaw: f32, pitch: f32,
    now_ns:          i64,
    flag_sneak:      bool,
    flag_jump_input: bool,
    flag_start_jump: bool,
    w:               world::World&,
    pmgr:            player::Manager&,
    mobs:            mob::Store&,
) -> bool {
    let pdim = pmgr.players[pidx].dim;
    let bidx = boat::find_by_entity_id_dim(pdim, riding_vid);
    if bidx >= 0 {
        pmgr.players[pidx].last_move_ns = now_ns;
        if flag_sneak {
            let bx = boat::g_boats[bidx].x;
            let by = boat::g_boats[bidx].y;
            let bz = boat::g_boats[bidx].z;
            let _ = boat::dismount(bidx, pmgr.players[pidx].entity_id, boat::ORIGIN_BEDROCK);
            send_bedrock_dismount_sync(s, peer_idx, pmgr, pidx, riding_vid, bx, by, bz, w);
            return true;
        }
        let bt = boat::g_boats[bidx];
        var nyaw = bt.yaw;
        if move_x > 0.05 || move_x < -0.05 {
            nyaw -= move_x * 4.5;
            if nyaw > 180.0 { nyaw -= 360.0; }
            else if nyaw < -180.0 { nyaw += 360.0; }
        }
        var nx = bt.x;
        let ny = bt.y;
        var nz = bt.z;
        if move_z > 0.05 || move_z < -0.05 {
            let bdim = pmgr.players[pidx].dim;
            let b_under = world::get_block_dim(w, bdim, floor(bt.x) as i32, floor(bt.y - 0.5) as i32, floor(bt.z) as i32);
            let b_here = world::get_block_dim(w, bdim, floor(bt.x) as i32, floor(bt.y) as i32, floor(bt.z) as i32);
            let in_water = b_under == blocks::WATER || b_here == blocks::WATER;
            let speed: f64 = if in_water { 0.35 } else { 0.12 };
            let rad:   f64 = nyaw * 0.017453292519943295;
            let cand_x = bt.x - sin(rad) * move_z * speed;
            let cand_z = bt.z + cos(rad) * move_z * speed;
            let dst_blk = world::get_block_dim(w, bdim, floor(cand_x) as i32, floor(bt.y + 0.2) as i32, floor(cand_z) as i32);
            if !is_solid_support_block(dst_blk) {
                nx = cand_x;
                nz = cand_z;
            }
        }
        if nx != bt.x || ny != bt.y || nz != bt.z || nyaw != bt.yaw {
            boat::move_to_dim(bidx, pdim, nx, ny, nz, nyaw, boat::ORIGIN_BEDROCK);
            g_bride_pkt.clear();
            bedrock_packets::encode_move_actor_absolute(g_bride_pkt, riding_vid as! u64, nx as f32, ny as f32, nz as f32, 0.0, nyaw, true);
            broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_bride_pkt);
        }
        pmgr.players[pidx].x = nx;
        pmgr.players[pidx].y = ny;
        pmgr.players[pidx].z = nz;
        pmgr.players[pidx].yaw = yaw;
        pmgr.players[pidx].pitch = pitch;
        return true;
    }

    let mc_idx = minecart::find_by_id_dim(minecart::g_minecarts, pdim, riding_vid);
    if mc_idx >= 0 {
        pmgr.players[pidx].last_move_ns = now_ns;
        let mx = minecart::g_minecarts.items[mc_idx].x;
        let my = minecart::g_minecarts.items[mc_idx].y;
        let mz = minecart::g_minecarts.items[mc_idx].z;
        if flag_sneak {
            let _ = minecart::dismount_player(minecart::g_minecarts, pmgr.players[pidx]);
            send_bedrock_dismount_sync(s, peer_idx, pmgr, pidx, riding_vid, mx, my, mz, w);
            return true;
        }
        minecart::nudge_from_rider_dim(minecart::g_minecarts, pdim, riding_vid, yaw, move_z > 0.05, move_z < -0.05);
        pmgr.players[pidx].x = mx;
        pmgr.players[pidx].y = my;
        pmgr.players[pidx].z = mz;
        pmgr.players[pidx].yaw = yaw;
        pmgr.players[pidx].pitch = pitch;
        pmgr.players[pidx].fall_distance = 0.0;
        return true;
    }

    let midx = mob::find_by_entity_id(mobs, riding_vid);
    if midx >= 0 && mobs.mobs[midx].alive && mobs.mobs[midx].species == mob::MOB_HORSE {
        pmgr.players[pidx].last_move_ns = now_ns;
        let hx = mobs.mobs[midx].x;
        let hy = mobs.mobs[midx].y;
        let hz = mobs.mobs[midx].z;
        if flag_sneak {
            mobs.mobs[midx].rider_entity_id = -1;
            mobs.mobs[midx].jump_charge = 0.0;
            send_bedrock_dismount_sync(s, peer_idx, pmgr, pidx, riding_vid, hx, hy, hz, w);
            return true;
        }

        // Orient horse to rider look direction.
        mobs.mobs[midx].yaw = yaw;
        mobs.mobs[midx].head_yaw = yaw;
        mobs.mobs[midx].head_pitch = pitch * 0.5;

        var nx = hx;
        var ny = hy;
        var nz = hz;

        // WASD steering at vanilla horse speed (~0.28 b/t forward, slower reverse/strafe).
        var fwd: f64 = 0.0;
        if move_z > 0.05 {
            fwd = (move_z as f64) * 0.28;
        } else if move_z < -0.05 {
            fwd = (move_z as f64) * 0.14;
        }
        var strafe: f64 = 0.0;
        if move_x > 0.05 || move_x < -0.05 {
            strafe = (move_x as f64) * 0.16;
        }

        if fwd != 0.0 || strafe != 0.0 {
            let rad: f64 = (yaw as f64) * 0.017453292519943295;
            let dx = -sin(rad) * fwd + cos(rad) * strafe;
            let dz = cos(rad) * fwd + sin(rad) * strafe;
            let cand_x = hx + dx;
            let cand_z = hz + dz;
            let step_y = floor(hy) + 1.0;

            let hdim = pmgr.players[pidx].dim;
            if horse_can_occupy(w, hdim, cand_x, hy, cand_z) {
                nx = cand_x;
                nz = cand_z;
            } else if mobs.mobs[midx].on_ground && horse_can_occupy(w, hdim, cand_x, step_y, cand_z) {
                // Vanilla horse 1.0 full-block auto step-up.
                nx = cand_x;
                ny = step_y;
                nz = cand_z;
            } else {
                // Slide smoothly along individual axes when brushing against a wall.
                if horse_can_occupy(w, hdim, cand_x, hy, hz) {
                    nx = cand_x;
                } else if mobs.mobs[midx].on_ground && horse_can_occupy(w, hdim, cand_x, step_y, hz) {
                    nx = cand_x;
                    ny = step_y;
                }
                if horse_can_occupy(w, hdim, nx, ny, cand_z) {
                    nz = cand_z;
                } else if mobs.mobs[midx].on_ground && horse_can_occupy(w, hdim, nx, step_y, cand_z) {
                    nz = cand_z;
                    ny = step_y;
                }
            }
        }

        // Horse jump when jump input is pressed on ground.
        if (flag_jump_input || flag_start_jump) && mobs.mobs[midx].on_ground && mobs.mobs[midx].jump_cooldown <= 0 {
            mobs.mobs[midx].vy = 0.72;
            mobs.mobs[midx].on_ground = false;
            mobs.mobs[midx].jump_cooldown = 10;
            mobs.mobs[midx].jump_charge = 1.0;
        }

        mobs.mobs[midx].x = nx;
        mobs.mobs[midx].y = ny;
        mobs.mobs[midx].z = nz;

        // Sync rider position to horse + seat offset.
        pmgr.players[pidx].x = nx;
        pmgr.players[pidx].y = ny + 0.85;
        pmgr.players[pidx].z = nz;
        pmgr.players[pidx].yaw = yaw;
        pmgr.players[pidx].pitch = pitch;
        pmgr.players[pidx].fall_distance = 0.0;

        g_bride_pkt.clear();
        bedrock_packets::encode_move_actor_absolute_rot(
            g_bride_pkt,
            riding_vid as! u64,
            nx as f32,
            ny as f32,
            nz as f32,
            mobs.mobs[midx].head_pitch,
            mobs.mobs[midx].yaw,
            mobs.mobs[midx].head_yaw,
            mobs.mobs[midx].on_ground,
        );
        broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_bride_pkt);
        return true;
    }

    return false;
}
