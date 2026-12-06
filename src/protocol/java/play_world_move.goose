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

// Single-pass, zero-allocation movement broadcast that frames directly into g_pw_framed / g_pw_pkt
// once on the first Play observer instead of double-scanning s.conns and re-parsing VarInt headers.
fn broadcast_move_pos_sync_fast(
    s:          Server&,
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
    if g_move_batch_active && !g_damage_trace_enabled && (g_move_batch_thresh < 0 || g_move_batch_thresh > max_plen) {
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
    exclude_fd: i64,
    entity_id:  i32,
    yaw:        f32,
    pitch:      f32,
    on_ground:  bool,
) {
    let max_plen: i32 = (codec::varint_len_u32(java_packets::CB_PLAY_MOVE_ENTITY_ROT as! u32)
        + codec::varint_len_u32(entity_id as! u32)
        + 3) as i32;
    if g_move_batch_active && !g_damage_trace_enabled && (g_move_batch_thresh < 0 || g_move_batch_thresh > max_plen) {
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
    let p .= pmgr.players[pidx];
    let now_ns = clock_ns();
    var just_acked_tp = false;
    if p.tp_pending {
        let tdx = nx - p.tp_x;
        let tdy = ny - p.tp_y;
        let tdz = nz - p.tp_z;
        let near_tp = (tdx * tdx + tdy * tdy + tdz * tdz) <= 4.0;
        let ac_ex_tp = p.gamemode == GM_CREATIVE
            || p.gamemode == GM_SPECTATOR
            || p.ac_profile.exempt;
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
    // Vanilla Java 26.3 ServerGamePacketListenerImpl.handleMovePlayer "moved too quickly!"
    // snap-back: reject single-packet survival/adventure moves > 100 block^2/tick (> 300 when elytra flying).
    if !just_acked_tp && !p.ac_profile.exempt && (p.gamemode == GM_SURVIVAL || p.gamemode == GM_ADVENTURE) && !p.flying {
        let mdx = nx - p.x;
        let mdy = ny - p.y;
        let mdz = nz - p.z;
        let dist_sq = mdx * mdx + mdy * mdy + mdz * mdz;
        let max_dist_sq: f64 = if p.elytra_flying { 300.0 } else { 100.0 };
        if !(dist_sq <= max_dist_sq) {
            player::mark_server_teleport(p, p.x, p.y, p.z, TP_GRACE_NS_SNAPBACK);
            g_pw_pkt.clear();
            java_packets::encode_sync_player_pos(g_pw_pkt, p.x, p.y, p.z, p.yaw, p.pitch, TP_ID_SNAPBACK);
            c.pending_teleport_id = TP_ID_SNAPBACK;
            send_conn(c, g_pw_pkt);
            return false;
        }
    }
    let ac_exempt = p.gamemode == GM_CREATIVE || p.gamemode == GM_SPECTATOR || p.ac_profile.exempt;
    if !just_acked_tp && !ac_exempt {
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
            let ac_mult = player::movement_anticheat_mult(p, w);
            if !anticheat::check_player_move_dt_dim(p.username, p.dim, p.x, p.y, p.z, p.dim, nx, ny, nz, yaw, pitch, p.sprinting, ac_on_ground, false, move_dt, ac_mult) {
                player::mark_server_teleport(p, p.x, p.y, p.z, TP_GRACE_NS_SNAPBACK);
                g_pw_pkt.clear();
                java_packets::encode_sync_player_pos(g_pw_pkt, p.x, p.y, p.z, p.yaw, p.pitch, TP_ID_SNAPBACK);
                c.pending_teleport_id = TP_ID_SNAPBACK;
                send_conn(c, g_pw_pkt);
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
        let oz = floor(old_z) as i32;
        if ox != px || oy != py || oz != pz {
            let ob = world::get_block_or_air_dim(w, dim, ox, oy, oz);
            if ob != blocks::AIR && interact::is_big_dripleaf(ob) && count_java_players_on_dripleaf(pmgr, dim, ox, oy, oz) == 0 {
                let _ = interact::step_big_dripleaf_dim(w, dim, ox, oy, oz, false, g_pw_dripleaf_evs);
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
    let p .= pmgr.players[pidx];
    if !p.alive { return; }
    let old_x = p.x;
    let old_y = p.y;
    let old_z = p.z;
    let was_on_ground = p.on_ground;
    let pos_changed = nx != old_x || ny != old_y || nz != old_z;
    let fdmg = player::update_movement_in_world(p, w, nx, ny, nz, on_ground);
    // A positive vertical position delta from the grounded state produces the
    // measured Java jump velocity even when the PlayerInput jump bit is clear.
    if p.edition == version::Edition.Java && was_on_ground && !on_ground && ny > old_y && !p.flying {
        let jump_velocity: f32 = 0.42;
        p.motion_y = jump_velocity;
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
    broadcast_move_pos_sync_fast(s, c.fd, p.entity_id, nx, ny, nz, p.yaw, p.pitch, on_ground, with_head);
}
