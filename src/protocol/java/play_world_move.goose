// Java Edition Play-state movement validation, pressure plates, big dripleaf, and step/chunk sync.
namespace java_proto;

import math;
import binary;
import gameplay.blocks;
import gameplay.anticheat;
import world.chunk;
import world.world;
import world.redstone;
import world.interact;
import entity.player;
import entity.sound;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.damage_trace;
import protocol.java.chunks;
import protocol.java.play_actions_quickmove;

const TP_GRACE_NS_SNAPBACK:    i64 = 600000000;
const TP_ID_SNAPBACK:          i32 = 999;
const EFFECT_RELAY_STEP_SOUND: u8  = 3;
const JUMP_DEG2RAD_F32:        f32 = 0.017453292; // (float)(Math.PI / 180.0) in LivingEntity.jumpFromGround

// Module-level reusable scratch buffers for 20 Hz Java movement hot paths.
var g_pw_pkt:          u8[>..]                      = [];
var g_pw_framed:       u8[>..]                      = [];
var g_pw_str:          u8[>..]                      = [];
var g_pw_dripleaf_evs: interact::DripleafEvent[>..] = [];

fn append_entity_pos_sync_frame(
    out:               u8[>..]&,
    entity_id:         i32,
    x:                 f64,
    y:                 f64,
    z:                 f64,
    yaw:               f32,
    pitch:             f32,
    on_ground:         bool,
    compressed_uncomp: bool,
) {
    let pid_len = codec::varint_len_u32(java_packets::CB_PLAY_ENTITY_POS_SYNC as! u32);
    let eid_len = codec::varint_len_u32(entity_id as! u32);
    let plen = (pid_len + eid_len + 34) as i32;
    if compressed_uncomp {
        codec::write_i32(out, 1 + plen);
        out.push(0);
    } else {
        codec::write_i32(out, plen);
    }
    codec::write_i32(out, java_packets::CB_PLAY_ENTITY_POS_SYNC);
    codec::write_i32(out, entity_id);
    out.push(0); // PositionPath.Type.LINEAR
    binary::write_f64be(out, x);
    binary::write_f64be(out, y);
    binary::write_f64be(out, z);
    binary::write_f32be(out, yaw);
    binary::write_f32be(out, pitch);
    out.push(if on_ground { 1 } else { 0 });
}

fn append_rotate_head_frame(
    out:               u8[>..]&,
    entity_id:         i32,
    head_yaw:          f32,
    compressed_uncomp: bool,
) {
    let pid_len = codec::varint_len_u32(java_packets::CB_PLAY_ROTATE_HEAD as! u32);
    let eid_len = codec::varint_len_u32(entity_id as! u32);
    let plen = (pid_len + eid_len + 1) as i32;
    if compressed_uncomp {
        codec::write_i32(out, 1 + plen);
        out.push(0);
    } else {
        codec::write_i32(out, plen);
    }
    codec::write_i32(out, java_packets::CB_PLAY_ROTATE_HEAD);
    codec::write_i32(out, entity_id);
    out.push(java_packets::deg_to_angle(head_yaw));
}

fn append_move_entity_rot_frame(
    out:               u8[>..]&,
    entity_id:         i32,
    yaw:               f32,
    pitch:             f32,
    on_ground:         bool,
    compressed_uncomp: bool,
) {
    let pid_len = codec::varint_len_u32(java_packets::CB_PLAY_MOVE_ENTITY_ROT as! u32);
    let eid_len = codec::varint_len_u32(entity_id as! u32);
    let plen = (pid_len + eid_len + 3) as i32;
    if compressed_uncomp {
        codec::write_i32(out, 1 + plen);
        out.push(0);
    } else {
        codec::write_i32(out, plen);
    }
    codec::write_i32(out, java_packets::CB_PLAY_MOVE_ENTITY_ROT);
    codec::write_i32(out, entity_id);
    out.push(if on_ground { 1 } else { 0 });
    out.push(java_packets::deg_to_angle(yaw));
    out.push(java_packets::deg_to_angle(pitch));
}

fn all_play_conns_in_dim(s: Server&, pmgr: player::Manager&, dim: i32) -> bool {
    for i in s.conns.len {
        let oc .= s.conns[i];
        if oc.fd < 0 || oc.state != ConnState.Play { continue; }
        if oc.player_idx < 0 || oc.player_idx >= pmgr.players.len || pmgr.players[oc.player_idx].dim != dim {
            return false;
        }
    }
    return true;
}

// Single-pass, zero-allocation movement broadcast that frames directly into g_pw_framed / g_pw_pkt
// once on the first Play observer instead of double-scanning s.conns and re-parsing VarInt headers.
fn broadcast_move_pos_sync_fast(
    s:          Server&,
    pmgr:       player::Manager&,
    src_dim:    i32,
    exclude_fd: i64,
    entity_id:  i32,
    nx:         f64,
    ny:         f64,
    nz:         f64,
    yaw:        f32,
    pitch:      f32,
    on_ground:  bool,
    with_head:  bool,
) {
    let max_plen: i32 = (codec::varint_len_u32(java_packets::CB_PLAY_ENTITY_POS_SYNC as! u32)
        + codec::varint_len_u32(entity_id as! u32)
        + 34) as i32;
    if g_move_batch_active && !g_damage_trace_enabled && (g_move_batch_thresh < 0 || g_move_batch_thresh > max_plen)
        && all_play_conns_in_dim(s, pmgr, src_dim) {
        for k in g_move_batch_fds.len {
            if g_move_batch_fds[k] == exclude_fd {
                flush_move_batch(s);
                break;
            }
        }
        let start = g_move_batch_wire.len;
        let comp_uncomp = g_move_batch_thresh >= 0;
        append_entity_pos_sync_frame(g_move_batch_wire, entity_id, nx, ny, nz, yaw, pitch, on_ground, comp_uncomp);
        if with_head {
            append_rotate_head_frame(g_move_batch_wire, entity_id, yaw, comp_uncomp);
        }
        let end = g_move_batch_wire.len;
        g_move_batch_fds.push(exclude_fd);
        g_move_batch_starts.push(start);
        g_move_batch_ends.push(end);
        return;
    }
    var raw_ready = false;
    var comp_ready = false;
    var sent_cnt:   i32 = 0;
    var single_idx: i64 = -1;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd < 0 || c.fd == exclude_fd || c.state != ConnState.Play { continue; }
        if c.player_idx < 0 || c.player_idx >= pmgr.players.len || pmgr.players[c.player_idx].dim != src_dim { continue; }
        let thresh = c.compression_threshold;
        if thresh < 0 {
            if !raw_ready {
                g_pw_pkt.clear();
                append_entity_pos_sync_frame(g_pw_pkt, entity_id, nx, ny, nz, yaw, pitch, on_ground, false);
                if with_head {
                    append_rotate_head_frame(g_pw_pkt, entity_id, yaw, false);
                }
                raw_ready = true;
            }
            if g_damage_trace_enabled { damage_trace_frames(c, g_pw_pkt); }
            tx_append(c, g_pw_pkt);
            sent_cnt++;
            single_idx = i;
        } else if thresh > max_plen {
            if !comp_ready {
                g_pw_framed.clear();
                append_entity_pos_sync_frame(g_pw_framed, entity_id, nx, ny, nz, yaw, pitch, on_ground, true);
                if with_head {
                    append_rotate_head_frame(g_pw_framed, entity_id, yaw, true);
                }
                comp_ready = true;
            }
            if g_damage_trace_enabled {
                if !raw_ready {
                    g_pw_pkt.clear();
                    append_entity_pos_sync_frame(g_pw_pkt, entity_id, nx, ny, nz, yaw, pitch, on_ground, false);
                    if with_head {
                        append_rotate_head_frame(g_pw_pkt, entity_id, yaw, false);
                    }
                    raw_ready = true;
                }
                damage_trace_frames(c, g_pw_pkt);
            }
            tx_append(c, g_pw_framed);
            sent_cnt++;
            single_idx = i;
        } else {
            if !raw_ready {
                g_pw_pkt.clear();
                append_entity_pos_sync_frame(g_pw_pkt, entity_id, nx, ny, nz, yaw, pitch, on_ground, false);
                if with_head {
                    append_rotate_head_frame(g_pw_pkt, entity_id, yaw, false);
                }
                raw_ready = true;
            }
            send_conn(c, g_pw_pkt);
            sent_cnt++;
            single_idx = -1;
        }
    }
    if sent_cnt == 1 && single_idx >= 0 && single_idx < s.conns.len {
        flush_tx(s.conns[single_idx]);
    }
}

fn broadcast_move_rot_fast(
    s:          Server&,
    pmgr:       player::Manager&,
    src_dim:    i32,
    exclude_fd: i64,
    entity_id:  i32,
    yaw:        f32,
    pitch:      f32,
    on_ground:  bool,
) {
    let max_plen: i32 = (codec::varint_len_u32(java_packets::CB_PLAY_MOVE_ENTITY_ROT as! u32)
        + codec::varint_len_u32(entity_id as! u32)
        + 3) as i32;
    if g_move_batch_active && !g_damage_trace_enabled && (g_move_batch_thresh < 0 || g_move_batch_thresh > max_plen)
        && all_play_conns_in_dim(s, pmgr, src_dim) {
        for k in g_move_batch_fds.len {
            if g_move_batch_fds[k] == exclude_fd {
                flush_move_batch(s);
                break;
            }
        }
        let start = g_move_batch_wire.len;
        let comp_uncomp = g_move_batch_thresh >= 0;
        append_move_entity_rot_frame(g_move_batch_wire, entity_id, yaw, pitch, on_ground, comp_uncomp);
        append_rotate_head_frame(g_move_batch_wire, entity_id, yaw, comp_uncomp);
        let end = g_move_batch_wire.len;
        g_move_batch_fds.push(exclude_fd);
        g_move_batch_starts.push(start);
        g_move_batch_ends.push(end);
        return;
    }
    var raw_ready = false;
    var comp_ready = false;
    var sent_cnt:   i32 = 0;
    var single_idx: i64 = -1;
    for i in s.conns.len {
        let c .= s.conns[i];
        if c.fd < 0 || c.fd == exclude_fd || c.state != ConnState.Play { continue; }
        if c.player_idx < 0 || c.player_idx >= pmgr.players.len || pmgr.players[c.player_idx].dim != src_dim { continue; }
        let thresh = c.compression_threshold;
        if thresh < 0 {
            if !raw_ready {
                g_pw_pkt.clear();
                append_move_entity_rot_frame(g_pw_pkt, entity_id, yaw, pitch, on_ground, false);
                append_rotate_head_frame(g_pw_pkt, entity_id, yaw, false);
                raw_ready = true;
            }
            if g_damage_trace_enabled { damage_trace_frames(c, g_pw_pkt); }
            tx_append(c, g_pw_pkt);
            sent_cnt++;
            single_idx = i;
        } else if thresh > max_plen {
            if !comp_ready {
                g_pw_framed.clear();
                append_move_entity_rot_frame(g_pw_framed, entity_id, yaw, pitch, on_ground, true);
                append_rotate_head_frame(g_pw_framed, entity_id, yaw, true);
                comp_ready = true;
            }
            if g_damage_trace_enabled {
                if !raw_ready {
                    g_pw_pkt.clear();
                    append_move_entity_rot_frame(g_pw_pkt, entity_id, yaw, pitch, on_ground, false);
                    append_rotate_head_frame(g_pw_pkt, entity_id, yaw, false);
                    raw_ready = true;
                }
                damage_trace_frames(c, g_pw_pkt);
            }
            tx_append(c, g_pw_framed);
            sent_cnt++;
            single_idx = i;
        } else {
            if !raw_ready {
                g_pw_pkt.clear();
                append_move_entity_rot_frame(g_pw_pkt, entity_id, yaw, pitch, on_ground, false);
                append_rotate_head_frame(g_pw_pkt, entity_id, yaw, false);
                raw_ready = true;
            }
            send_conn(c, g_pw_pkt);
            sent_cnt++;
            single_idx = -1;
        }
    }
    if sent_cnt == 1 && single_idx >= 0 && single_idx < s.conns.len {
        flush_tx(s.conns[single_idx]);
    }
}

fn jvwm_valid_coords(x: f64, y: f64, z: f64) -> bool {
    return x >= -30000000.0 && x <= 30000000.0
        && y >= -20000000.0 && y <= 20000000.0
        && z >= -30000000.0 && z <= 30000000.0;
}

fn jvwm_snapback(c: JavaConn&, p: player::Player&) {
    player::mark_server_teleport(p, p.x, p.y, p.z, TP_GRACE_NS_SNAPBACK);
    g_pw_pkt.clear();
    java_packets::encode_sync_player_pos(g_pw_pkt, p.x, p.y, p.z, p.yaw, p.pitch, TP_ID_SNAPBACK);
    c.pending_teleport_id = TP_ID_SNAPBACK;
    send_conn(c, g_pw_pkt);
}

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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return false; }
    // Self-defending Vanilla containsInvalidValues guard (NaN/Inf/out-of-bounds).
    if !(jvwm_valid_coords(nx, ny, nz) && (yaw - yaw) == 0.0 && (pitch - pitch) == 0.0) {
        return false;
    }
    let p .= pmgr.players[pidx];
    if !p.alive { return false; }
    let now_ns = clock_ns();
    var just_acked_tp = false;
    if p.tp_pending {
        let tdx = nx - p.tp_x;
        let tdy = ny - p.tp_y;
        let tdz = nz - p.tp_z;
        let near_tp = (tdx * tdx + tdy * tdy + tdz * tdz) <= 4.0;
        let ac_ex_tp = p.ac_profile.exempt;
        if near_tp || ac_ex_tp {
            p.tp_pending = false;
            c.pending_teleport_id = 0;
            p.last_move_ns = now_ns;
            just_acked_tp = true;
        } else if now_ns < p.tp_grace_until_ns {
            return false;
        } else {
            p.tp_pending = false;
            c.pending_teleport_id = 0;
        }
    }
    // Vanilla Java 26.3 ServerGamePacketListenerImpl.handlePlayerPositionChange:
    // sleeping players cannot move (even after acking a snapback teleport); displacements > 1.0 block^2 snap back to bed.
    if p.sleeping {
        let sdx = nx - p.x;
        let sdy = ny - p.y;
        let sdz = nz - p.z;
        let sdist_sq = sdx * sdx + sdy * sdy + sdz * sdz;
        if !(sdist_sq <= 1.0) {
            jvwm_snapback(c, p);
        }
        p.last_move_ns = now_ns;
        return false;
    }
    // Vanilla Java 26.3 ServerGamePacketListenerImpl.handlePlayerPositionChange (offsets 243-251):
    // skips "moved too quickly!" and movement speed enforcement when level.tickRateManager().runsNormally()
    // is false (i.e. server is tick-frozen and not actively stepping a tick).
    let sim_running = !world::is_simulation_paused(w);
    // Vanilla Java 26.3 ServerGamePacketListenerImpl.handlePlayerPositionChange "moved too quickly!"
    // snap-back: on dedicated servers, applies across all gamemodes (including Creative/Spectator/flying)
    // whenever (dist_sq - deltaMovement.lengthSqr()) exceeds 100.0 block^2/packet (300.0 when elytra flying).
    if sim_running && !just_acked_tp && !p.ac_profile.exempt {
        let mdx = nx - p.x;
        let mdy = ny - p.y;
        let mdz = nz - p.z;
        let dist_sq = mdx * mdx + mdy * mdy + mdz * mdz;
        let motion_sq = p.motion_x * p.motion_x + p.motion_y * p.motion_y + p.motion_z * p.motion_z;
        let exp_sq: f64 = if motion_sq > 0.0 && motion_sq <= 1000000.0 { motion_sq } else { 0.0 };
        let diff_sq = dist_sq - exp_sq;
        let max_dist_sq: f64 = if p.elytra_flying { anticheat::MOVED_TOO_QUICKLY_ELYTRA_SQ } else { anticheat::MOVED_TOO_QUICKLY_MAX_SQ };
        if !(diff_sq <= max_dist_sq) {
            jvwm_snapback(c, p);
            return false;
        }
    }
    // Exempt creative/spectator/ability-flying and active elytra flight from the ground 13.5 b/s
    // horizontal speed gate (elytra is bounded by the Vanilla 300.0 block^2/packet cap above).
    let ac_exempt = p.gamemode == GM_CREATIVE
        || p.gamemode == GM_SPECTATOR
        || p.ac_profile.exempt
        || p.flying
        || p.elytra_flying;
    if sim_running && !just_acked_tp && !ac_exempt {
        var move_dt: f64 = 0.05;
        if p.last_move_ns > 0 && now_ns > p.last_move_ns {
            let real_dt = ((now_ns - p.last_move_ns) as f64) / 1000000000.0;
            if real_dt > move_dt { move_dt = real_dt; }
        }
        // Fast path: movement_anticheat_mult >= 1.0, so any move strictly within
        // the base legal speed envelope (1.0x) cannot trigger a Speed violation.
        // Skipping movement_anticheat_mult avoids per-packet status-effect scans
        // and ice-block chunk lookups on 20 Hz movement.
        let adx = nx - p.x;
        let adz = nz - p.z;
        let ady = ny - p.y;
        let ac_on_ground = p.on_ground && on_ground;
        var eff_dt = move_dt;
        if eff_dt > 1.00 { eff_dt = 1.00; }
        let base_limit = if p.sprinting || !ac_on_ground || ady > 0.05 { 13.5 } else { 8.5 };
        let base_dist = base_limit * eff_dt;
        if !(adx * adx + adz * adz < base_dist * base_dist) {
            var ac_mult = player::movement_anticheat_mult(p, w);
            // Dolphin's Grace sets water drag to 0.96f in Vanilla (reaching ~9.8-25+ b/s with Depth Strider III).
            if player::has_effect(p, player::EFFECT_DOLPHINS_GRACE) {
                let in_water_swim = p.swimming
                    || blocks::is_water(world::get_block_or_air_dim(w, p.dim, floor(nx) as i32, floor(ny) as i32, floor(nz) as i32))
                    || blocks::is_water(world::get_block_or_air_dim(w, p.dim, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32));
                if in_water_swim {
                    ac_mult *= 2.0;
                    if ac_mult < 2.5 { ac_mult = 2.5; }
                }
            }
            if !anticheat::check_player_move_dt_dim(p.username, p.dim, p.x, p.y, p.z, p.dim, nx, ny, nz, yaw, pitch, p.sprinting, ac_on_ground, false, move_dt, ac_mult) {
                jvwm_snapback(c, p);
                return false;
            }
        }
    }
    p.last_move_ns = now_ns;
    return true;
}

fn count_java_players_on_plate(pmgr: player::Manager&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR || p.dim != dim { continue; }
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
    let bname = blocks::props(blk).name;
    if bname == "minecraft:light_weighted_pressure_plate" || bname == "minecraft:heavy_weighted_pressure_plate" {
        return if on { "minecraft:block.metal_pressure_plate.click_on" } else { "minecraft:block.metal_pressure_plate.click_off" };
    }
    if bname == "minecraft:stone_pressure_plate" || bname == "minecraft:polished_blackstone_pressure_plate" {
        return if on { "minecraft:block.stone_pressure_plate.click_on" } else { "minecraft:block.stone_pressure_plate.click_off" };
    }
    return if on { "minecraft:block.wooden_pressure_plate.click_on" } else { "minecraft:block.wooden_pressure_plate.click_off" };
}

fn check_java_pressure_plate(
    s:           Server&,
    dim:         i32,
    old_x:       f64,
    old_y:       f64,
    old_z:       f64,
    ny:          f64,
    px:          i32,
    py:          i32,
    pz:          i32,
    feet_blk:    u16,
    can_trigger: bool,
    pos_changed: bool,
    w:           world::World&,
    pmgr:        player::Manager&,
) {
    let new_touch = (ny - py) < 0.25;

    // Step-off check: if the player left a pressure plate cell, schedule vanilla release when unoccupied.
    if pos_changed {
        let ox = floor(old_x) as i32;
        let oy = floor(old_y + 0.05) as i32;
        let oz = floor(old_z) as i32;
        let old_touch = (old_y - oy) < 0.25;
        if old_touch && (!new_touch || ox != px || oy != py || oz != pz) {
            let old_blk = world::get_block_or_air_dim(w, dim, ox, oy, oz);
            if old_blk != blocks::AIR && redstone::is_pressure_plate(old_blk) {
                let rem = count_java_players_on_plate(pmgr, dim, ox, oy, oz);
                if redstone::release_pressure_plate_dim(w, dim, ox, oy, oz, rem, true) {
                    broadcast_block_update_dim(s, pmgr, dim, ox, oy, oz, world::get_block_dim(w, dim, ox, oy, oz));
                    trigger_redstone_and_tnt_dim(s, w, pmgr, dim, ox, oy, oz);
                }
            }
        }
    }

    // Step-on check: spectators/dead players do not depress pressure plates.
    if !new_touch || !can_trigger || feet_blk == blocks::AIR || !redstone::is_pressure_plate(feet_blk) { return; }

    let cnt = count_java_players_on_plate(pmgr, dim, px, py, pz);
    let eff_cnt: i32 = if cnt > 0 { cnt } else { 1 };
    if redstone::press_pressure_plate_dim(w, dim, px, py, pz, eff_cnt, true) {
        let new_st = world::get_block_dim(w, dim, px, py, pz);
        broadcast_block_update_dim(s, pmgr, dim, px, py, pz, new_st);
        g_pw_pkt.clear();
        let sname = java_plate_sound(new_st, true);
        java_packets::encode_sound(g_pw_pkt, sname, SOUND_CAT_BLOCKS, px + 0.5, py + 0.5, pz + 0.5, 0.3, 1.0, 0);
        broadcast_play_dim(s, pmgr, dim, g_pw_pkt);
        trigger_redstone_and_tnt_dim(s, w, pmgr, dim, px, py, pz);
    }
}

fn count_java_players_on_dripleaf(pmgr: player::Manager&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    var count: i32 = 0;
    for &p in pmgr.players {
        if !p.online || !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR || p.dim != dim { continue; }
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
    s:           Server&,
    dim:         i32,
    old_x:       f64,
    old_y:       f64,
    old_z:       f64,
    px:          i32,
    py:          i32,
    py2:         i32,
    pz:          i32,
    feet_blk:    u16,
    below_blk:   u16,
    can_trigger: bool,
    pos_changed: bool,
    w:           world::World&,
    pmgr:        player::Manager&,
) {
    g_pw_dripleaf_evs.clear();
    // Step-off check on previous cell (skip world lookup when no tilted dripleafs are active)
    if pos_changed && interact::dripleaf_active_count() > 0 {
        let ox = floor(old_x) as i32;
        let oy = floor(old_y - 0.1) as i32;
        let oy2 = floor(old_y + 0.05) as i32;
        let oz = floor(old_z) as i32;
        if ox != px || oy != py || oz != pz {
            let ob = world::get_block_or_air_dim(w, dim, ox, oy, oz);
            if ob != blocks::AIR && interact::is_big_dripleaf(ob) && count_java_players_on_dripleaf(pmgr, dim, ox, oy, oz) == 0 {
                let _ = interact::step_big_dripleaf_dim(w, dim, ox, oy, oz, false, g_pw_dripleaf_evs);
            }
        }
        if oy2 != oy && (ox != px || oy2 != py2 || oz != pz) {
            let ob2 = world::get_block_or_air_dim(w, dim, ox, oy2, oz);
            if ob2 != blocks::AIR && interact::is_big_dripleaf(ob2) && count_java_players_on_dripleaf(pmgr, dim, ox, oy2, oz) == 0 {
                let _ = interact::step_big_dripleaf_dim(w, dim, ox, oy2, oz, false, g_pw_dripleaf_evs);
            }
        }
    }

    // Step-on check (skip spectators / dead players); reuse already-fetched below_blk and feet_blk.
    if can_trigger {
        if below_blk != blocks::AIR && interact::is_big_dripleaf(below_blk) {
            let _ = interact::step_big_dripleaf_dim(w, dim, px, py, pz, true, g_pw_dripleaf_evs);
        } else if py2 != py && feet_blk != blocks::AIR && interact::is_big_dripleaf(feet_blk) {
            let _ = interact::step_big_dripleaf_dim(w, dim, px, py2, pz, true, g_pw_dripleaf_evs);
        }
    }

    for &ev in g_pw_dripleaf_evs {
        broadcast_block_update_dim(s, pmgr, dim, ev.x, ev.y, ev.z, ev.new_state);
        if ev.has_sound && ev.java_sound.len > 0 {
            g_pw_pkt.clear();
            java_packets::encode_sound(g_pw_pkt, ev.java_sound, SOUND_CAT_BLOCKS, ev.x + 0.5, ev.y + 0.5, ev.z + 0.5, ev.volume, ev.pitch, 0);
            broadcast_play_dim(s, pmgr, dim, g_pw_pkt);
        }
    }
}

// Vanilla Java 26.3 Entity.getBlockJumpFactor(): checks blockPosition(), then
// getBlockPosBelowThatAffectsMyMovement() (y - 0.500001). Honey block returns 0.5f.
fn java_block_jump_factor(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> f32 {
    let bx = floor(x) as i32;
    let by = floor(y) as i32;
    let bz = floor(z) as i32;
    let at_blk = world::get_block_or_air_dim(w, dim, bx, by, bz);
    if at_blk != blocks::AIR && blocks::props(at_blk).name == "minecraft:honey_block" {
        return player::VANILLA_HONEY_JUMP_FACTOR;
    }
    let below_y = floor(y - 0.500001) as i32;
    if below_y != by {
        let below_blk = world::get_block_or_air_dim(w, dim, bx, below_y, bz);
        if below_blk != blocks::AIR && blocks::props(below_blk).name == "minecraft:honey_block" {
            return player::VANILLA_HONEY_JUMP_FACTOR;
        }
    }
    return 1.0;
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
    let pidx = c.player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if !jvwm_valid_coords(nx, ny, nz) { return; }
    let p .= pmgr.players[pidx];
    if !p.alive { return; }
    let old_x = p.x;
    let old_y = p.y;
    let old_z = p.z;
    let was_on_ground = p.on_ground;
    let pos_changed = nx != old_x || ny != old_y || nz != old_z;
    let fdmg = player::update_movement_in_world(p, w, nx, ny, nz, on_ground);
    if p.elytra_flying && on_ground {
        p.elytra_flying = false;
        p.meta_dirty = true;
    }
    // Vanilla Java 26.3 ServerGamePacketListenerImpl.handlePlayerPositionChange / LivingEntity.jumpFromGround:
    // grounded -> airborne with positive dy applies max(jumpPower, vy), honey block 0.5f jumpFactor,
    // Jump Boost +0.1f*(amp+1), sprint-jump horizontal boost (-sin(yaw)*0.2, +cos(yaw)*0.2), and jump exhaustion.
    if p.edition == version::Edition.Java && was_on_ground && !on_ground && ny > old_y && !p.flying && p.gamemode != GM_SPECTATOR {
        let jump_factor = java_block_jump_factor(w, p.dim, old_x, old_y, old_z);
        let jump_velocity: f64 = player::jump_velocity_for_player(p, jump_factor);
        if !(p.motion_y >= jump_velocity) {
            p.motion_y = jump_velocity;
        }
        if p.sprinting {
            let yaw_rad_f32: f32 = p.yaw * JUMP_DEG2RAD_F32;
            let yaw_rad:     f64 = yaw_rad_f32;
            p.motion_x += -sin(yaw_rad) * player::VANILLA_SPRINT_JUMP_BOOST;
            p.motion_z += cos(yaw_rad) * player::VANILLA_SPRINT_JUMP_BOOST;
        }
        player::exhaust_player_jump(p);
        queue_player_motion(s, p.entity_id, p.motion_x, p.motion_y, p.motion_z, false);
    }
    let px = floor(nx) as i32;
    let pz = floor(nz) as i32;
    let ncx = world::floor_div16(px);
    let ncz = world::floor_div16(pz);
    let feet_y = floor(ny + 0.05) as i32;
    let below_y = floor(ny - 0.1) as i32;
    let can_trigger = p.gamemode != GM_SPECTATOR && p.alive && p.health > 0.0;
    let col_cidx = if can_trigger { world::find_chunk_dim(w, p.dim, ncx, ncz) } else { -1 };
    let col_lx = px - ncx * 16;
    let col_lz = pz - ncz * 16;
    let feet_blk = if col_cidx >= 0 && col_cidx < w.chunks.len && feet_y >= chunk::MIN_Y && feet_y <= chunk::MAX_Y {
        chunk::get_block(w.chunks[col_cidx], col_lx, feet_y, col_lz)
    } else {
        blocks::AIR
    };
    let below_blk = if !can_trigger {
        blocks::AIR
    } else if below_y == feet_y {
        feet_blk
    } else if col_cidx >= 0 && col_cidx < w.chunks.len && below_y >= chunk::MIN_Y && below_y <= chunk::MAX_Y {
        chunk::get_block(w.chunks[col_cidx], col_lx, below_y, col_lz)
    } else {
        blocks::AIR
    };
    check_java_pressure_plate(s, p.dim, old_x, old_y, old_z, ny, px, feet_y, pz, feet_blk, can_trigger, pos_changed, w, pmgr);
    check_java_big_dripleaf(s, p.dim, old_x, old_y, old_z, px, below_y, feet_y, pz, feet_blk, below_blk, can_trigger, pos_changed, w, pmgr);
    if player::advance_step_distance(p, old_x, old_z, nx, nz, on_ground) {
        let step_y = floor(ny - 0.2) as i32;
        let step_blk = if can_trigger && step_y == below_y && below_blk != blocks::AIR {
            below_blk
        } else {
            player::step_block_under_feet_dim(w, p.dim, nx, ny, nz)
        };
        if step_blk != blocks::AIR {
            g_pw_str.clear();
            blocks::append_name(step_blk, g_pw_str);
            let step_snd = sound::block_step_sound(g_pw_str);
            g_pw_pkt.clear();
            java_packets::encode_sound(g_pw_pkt, step_snd, SOUND_CAT_PLAYERS, nx, ny, nz, 0.15, 1.0, 0);
            broadcast_play_except_dim(s, pmgr, p.dim, c.fd, g_pw_pkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(JavaEffectRelay {
                    kind:      EFFECT_RELAY_STEP_SOUND,
                    entity_id: p.entity_id,
                    x:         px,
                    y:         floor(ny) as i32,
                    z:         pz,
                    data:      step_blk,
                    dim:       p.dim,
                });
            }
        }
    }
    if fdmg > 0.0 {
        let fall_blk = player::step_block_under_feet_dim(w, p.dim, nx, ny, nz);
        sync_player_fall_damage(s, pmgr, pidx, fdmg, fall_blk);
    }
    if nx != old_x || nz != old_z {
        if ncx != c.last_cx || ncz != c.last_cz {
            c.last_cx = ncx;
            c.last_cz = ncz;
            prune_stale_async_chunks_dim(s, pmgr, c, w, p.dim, ncx, ncz);
            update_chunk_window(s, c, ncx, ncz);
            pump_chunk_queue_dim(c, w, p.dim, 4);
        }
    }
    if !pos_changed && on_ground == was_on_ground && !with_head { return; }
    broadcast_move_pos_sync_fast(s, pmgr, p.dim, c.fd, p.entity_id, nx, ny, nz, p.yaw, p.pitch, on_ground, with_head);
}
