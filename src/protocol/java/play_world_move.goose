// Java Edition Play-state movement validation, pressure plates, big dripleaf, and step/chunk sync.
namespace java_proto;

import math;
import gameplay.blocks;
import gameplay.anticheat;
import world.world;
import world.redstone;
import world.interact;
import entity.player;
import entity.sound;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.chunks;
import protocol.java.play_actions_quickmove;

const TP_GRACE_NS_SNAPBACK:    i64 = 600000000;
const TP_ID_SNAPBACK:          i32 = 999;
const EFFECT_RELAY_STEP_SOUND: u8  = 3;

// Module-level reusable scratch buffers for 20 Hz Java movement hot paths.
var g_pw_pkt:          u8[>..]                      = [];
var g_pw_str:          u8[>..]                      = [];
var g_pw_dripleaf_evs: interact::DripleafEvent[>..] = [];

fn validate_java_move(
    c:         JavaConn&,
    nx:        f64,
    ny:        f64,
    nz:        f64,
    yaw:       f32,
    pitch:     f32,
    on_ground: bool,
    w:         world::World&,
    pmgr:      player::Manager&,
) -> bool {
    let now_ns = clock_ns();
    var just_acked_tp = false;
    if pmgr.players[c.player_idx].tp_pending {
        let tdx = nx - pmgr.players[c.player_idx].tp_x;
        let tdy = ny - pmgr.players[c.player_idx].tp_y;
        let tdz = nz - pmgr.players[c.player_idx].tp_z;
        let near_tp = (tdx * tdx + tdy * tdy + tdz * tdz) <= 4.0;
        let ac_ex_tp = pmgr.players[c.player_idx].gamemode == GM_CREATIVE
            || pmgr.players[c.player_idx].gamemode == GM_SPECTATOR
            || pmgr.players[c.player_idx].ac_profile.exempt;
        if near_tp || ac_ex_tp {
            pmgr.players[c.player_idx].tp_pending = false;
            pmgr.players[c.player_idx].last_move_ns = now_ns;
            just_acked_tp = true;
        } else if now_ns < pmgr.players[c.player_idx].tp_grace_until_ns {
            return false;
        } else {
            pmgr.players[c.player_idx].tp_pending = false;
        }
    }
    let p0 = pmgr.players[c.player_idx];
    // Vanilla Java 26.3 ServerGamePacketListenerImpl.handleMovePlayer "moved too quickly!"
    // snap-back: reject single-packet survival/adventure moves > 100 block^2/tick (> 300 when elytra flying).
    if !just_acked_tp && !p0.ac_profile.exempt && (p0.gamemode == GM_SURVIVAL || p0.gamemode == GM_ADVENTURE) && !p0.flying {
        let mdx = nx - p0.x;
        let mdy = ny - p0.y;
        let mdz = nz - p0.z;
        let dist_sq = mdx * mdx + mdy * mdy + mdz * mdz;
        let max_dist_sq: f64 = if p0.elytra_flying { 300.0 } else { 100.0 };
        if !(dist_sq <= max_dist_sq) {
            player::mark_server_teleport(pmgr.players[c.player_idx], p0.x, p0.y, p0.z, TP_GRACE_NS_SNAPBACK);
            g_pw_pkt.clear();
            java_packets::encode_sync_player_pos(g_pw_pkt, p0.x, p0.y, p0.z, p0.yaw, p0.pitch, TP_ID_SNAPBACK);
            send_conn(c, g_pw_pkt);
            return false;
        }
    }
    var move_dt: f64 = 0.05;
    if p0.last_move_ns > 0 && now_ns > p0.last_move_ns {
        let real_dt = ((now_ns - p0.last_move_ns) as f64) / 1000000000.0;
        if real_dt > move_dt { move_dt = real_dt; }
    }
    let ac_exempt = p0.gamemode == GM_CREATIVE || p0.gamemode == GM_SPECTATOR || p0.ac_profile.exempt;
    let ac_mult = player::movement_anticheat_mult(pmgr.players[c.player_idx], w);
    if !just_acked_tp && !anticheat::check_player_move_dt(p0.username, p0.x, p0.y, p0.z, nx, ny, nz, yaw, pitch, p0.sprinting, p0.on_ground && on_ground, ac_exempt, move_dt, ac_mult) {
        player::mark_server_teleport(pmgr.players[c.player_idx], p0.x, p0.y, p0.z, TP_GRACE_NS_SNAPBACK);
        g_pw_pkt.clear();
        java_packets::encode_sync_player_pos(g_pw_pkt, p0.x, p0.y, p0.z, p0.yaw, p0.pitch, TP_ID_SNAPBACK);
        send_conn(c, g_pw_pkt);
        return false;
    }
    pmgr.players[c.player_idx].last_move_ns = now_ns;
    return true;
}

fn count_java_players_on_plate(pmgr: player::Manager&, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { continue; }
        let px = floor(p.x) as i32;
        let py = floor(p.y + 0.05) as i32;
        let pz = floor(p.z) as i32;
        if px == bx && py == by && pz == bz && (p.y - py) < 0.25 {
            count++;
        }
    }
    return count;
}

fn java_plate_sound(blk: u16, on: bool) -> const u8[:] {
    g_pw_str.clear();
    blocks::append_name(blk, g_pw_str);
    if g_pw_str == "minecraft:light_weighted_pressure_plate" || g_pw_str == "minecraft:heavy_weighted_pressure_plate" {
        return if on { "minecraft:block.metal_pressure_plate.click_on" } else { "minecraft:block.metal_pressure_plate.click_off" };
    }
    if g_pw_str == "minecraft:stone_pressure_plate" || g_pw_str == "minecraft:polished_blackstone_pressure_plate" {
        return if on { "minecraft:block.stone_pressure_plate.click_on" } else { "minecraft:block.stone_pressure_plate.click_off" };
    }
    return if on { "minecraft:block.wooden_pressure_plate.click_on" } else { "minecraft:block.wooden_pressure_plate.click_off" };
}

fn check_java_pressure_plate(
    s:     Server&,
    c:     JavaConn&,
    old_x: f64,
    old_y: f64,
    old_z: f64,
    nx:    f64,
    ny:    f64,
    nz:    f64,
    w:     world::World&,
    pmgr:  player::Manager&,
) {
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
        let old_blk = world::get_block(w, ox, oy, oz);
        if redstone::is_pressure_plate(old_blk) {
            let rem = count_java_players_on_plate(pmgr, ox, oy, oz);
            if redstone::release_pressure_plate(w, ox, oy, oz, rem, true) {
                broadcast_block_update(s, ox, oy, oz, world::get_block(w, ox, oy, oz));
                trigger_redstone_and_tnt(s, w, pmgr, ox, oy, oz);
            }
        }
    }

    // Step-on check: spectators/dead players do not depress pressure plates.
    let p_cur = pmgr.players[c.player_idx];
    if !new_touch || p_cur.gamemode == GM_SPECTATOR || !p_cur.alive || p_cur.health <= 0.0 { return; }
    let new_blk = world::get_block(w, px, py, pz);
    if !redstone::is_pressure_plate(new_blk) { return; }

    let cnt = count_java_players_on_plate(pmgr, px, py, pz);
    let eff_cnt: i32 = if cnt > 0 { cnt } else { 1 };
    if redstone::press_pressure_plate(w, px, py, pz, eff_cnt, true) {
        let new_st = world::get_block(w, px, py, pz);
        broadcast_block_update(s, px, py, pz, new_st);
        g_pw_pkt.clear();
        let sname = java_plate_sound(new_st, true);
        java_packets::encode_sound(g_pw_pkt, sname, SOUND_CAT_BLOCKS, px + 0.5, py + 0.5, pz + 0.5, 0.3, 1.0, 0);
        broadcast_play(s, g_pw_pkt);
        trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
    }
}

fn count_java_players_on_dripleaf(pmgr: player::Manager&, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { continue; }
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

fn check_java_big_dripleaf(
    s:     Server&,
    c:     JavaConn&,
    old_x: f64,
    old_y: f64,
    old_z: f64,
    nx:    f64,
    ny:    f64,
    nz:    f64,
    w:     world::World&,
    pmgr:  player::Manager&,
) {
    let ox = floor(old_x) as i32;
    let oy = floor(old_y - 0.1) as i32;
    let oz = floor(old_z) as i32;
    let px = floor(nx) as i32;
    let py = floor(ny - 0.1) as i32;
    let pz = floor(nz) as i32;

    g_pw_dripleaf_evs.clear();
    // Step-off check on previous cell (and exact feet cell)
    if ox != px || oy != py || oz != pz {
        if interact::is_big_dripleaf(world::get_block(w, ox, oy, oz)) && count_java_players_on_dripleaf(pmgr, ox, oy, oz) == 0 {
            let _ = interact::step_big_dripleaf(w, ox, oy, oz, false, g_pw_dripleaf_evs);
        }
    }

    // Step-on check (skip spectators / dead players)
    let p_cur = pmgr.players[c.player_idx];
    if p_cur.gamemode != GM_SPECTATOR && p_cur.alive && p_cur.health > 0.0 {
        if interact::is_big_dripleaf(world::get_block(w, px, py, pz)) {
            let _ = interact::step_big_dripleaf(w, px, py, pz, true, g_pw_dripleaf_evs);
        } else {
            let py2 = floor(ny + 0.05) as i32;
            if py2 != py && interact::is_big_dripleaf(world::get_block(w, px, py2, pz)) {
                let _ = interact::step_big_dripleaf(w, px, py2, pz, true, g_pw_dripleaf_evs);
            }
        }
    }

    for &ev in g_pw_dripleaf_evs {
        broadcast_block_update(s, ev.x, ev.y, ev.z, ev.new_state);
        if ev.has_sound && ev.java_sound.len > 0 {
            g_pw_pkt.clear();
            java_packets::encode_sound(g_pw_pkt, ev.java_sound, SOUND_CAT_BLOCKS, ev.x + 0.5, ev.y + 0.5, ev.z + 0.5, ev.volume, ev.pitch, 0);
            broadcast_play(s, g_pw_pkt);
        }
    }
}

fn finish_java_move(
    s:         Server&,
    c:         JavaConn&,
    nx:        f64,
    ny:        f64,
    nz:        f64,
    on_ground: bool,
    with_head: bool,
    w:         world::World&,
    pmgr:      player::Manager&,
) {
    if !pmgr.players[c.player_idx].alive { return; }
    let old_x = pmgr.players[c.player_idx].x;
    let old_y = pmgr.players[c.player_idx].y;
    let old_z = pmgr.players[c.player_idx].z;
    let was_on_ground = pmgr.players[c.player_idx].on_ground;
    let fdmg = player::update_movement_in_world(pmgr.players[c.player_idx], w, nx, ny, nz, on_ground);
    let p .= pmgr.players[c.player_idx];
    // A positive vertical position delta from the grounded state produces the
    // measured Java jump velocity even when the PlayerInput jump bit is clear.
    if p.edition == version::Edition.Java && was_on_ground && !on_ground && ny > old_y && !p.flying {
        let jump_velocity: f32 = 0.42;
        p.motion_y = jump_velocity;
        queue_player_motion(s, p.entity_id, p.motion_x, p.motion_y, p.motion_z, false);
    }
    check_java_pressure_plate(s, c, old_x, old_y, old_z, nx, ny, nz, w, pmgr);
    check_java_big_dripleaf(s, c, old_x, old_y, old_z, nx, ny, nz, w, pmgr);
    if player::advance_step_distance(pmgr.players[c.player_idx], old_x, old_z, nx, nz, on_ground) {
        let step_blk = player::step_block_under_feet(w, nx, ny, nz);
        if step_blk != blocks::AIR {
            g_pw_str.clear();
            blocks::append_name(step_blk, g_pw_str);
            let step_snd = sound::block_step_sound(g_pw_str);
            g_pw_pkt.clear();
            java_packets::encode_sound(g_pw_pkt, step_snd, SOUND_CAT_PLAYERS, nx, ny, nz, 0.15, 1.0, 0);
            broadcast_play_except(s, c.fd, g_pw_pkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(JavaEffectRelay {
                    kind:      EFFECT_RELAY_STEP_SOUND,
                    entity_id: pmgr.players[c.player_idx].entity_id,
                    x:         floor(nx) as i32,
                    y:         floor(ny) as i32,
                    z:         floor(nz) as i32,
                    data:      step_blk,
                });
            }
        }
    }
    if fdmg > 0.0 {
        let fall_blk = player::step_block_under_feet(w, nx, ny, nz);
        sync_player_fall_damage(s, pmgr, c.player_idx, fdmg, fall_blk);
    }
    let ncx = world::floor_div16(floor(nx) as i32);
    let ncz = world::floor_div16(floor(nz) as i32);
    if ncx != c.last_cx || ncz != c.last_cz {
        c.last_cx = ncx;
        c.last_cz = ncz;
        update_chunk_window(s, c, ncx, ncz);
        pump_chunk_queue(c, w, 4);
    }
    if nx == old_x && ny == old_y && nz == old_z && on_ground == was_on_ground && !with_head { return; }
    g_pw_pkt.clear();
    let p_end = pmgr.players[c.player_idx];
    java_packets::encode_entity_position_sync(g_pw_pkt, p_end.entity_id, nx, ny, nz, p_end.yaw, p_end.pitch, on_ground);
    if with_head {
        java_packets::encode_rotate_head(g_pw_pkt, p_end.entity_id, p_end.yaw);
    }
    broadcast_play_except(s, c.fd, g_pw_pkt);
}
