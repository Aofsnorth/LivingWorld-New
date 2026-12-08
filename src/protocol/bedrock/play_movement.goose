// Bedrock Edition Protocol 2225 PlayerAuthInput movement and respawn handlers.
namespace bedrock_proto;

import std;
import os;
import gameplay.blocks;
import entity.drops;
import gameplay.container;
import gameplay.permission;
import gameplay.anticheat;
import world.world;
import entity.player;
import entity.mob;
import entity.sound;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;
import protocol.bedrock.play_inventory_requests;
import protocol.bedrock.play_break;
import protocol.bedrock.play_blocks_items;
import protocol.bedrock.play_blocks;
import protocol.bedrock.play_movement_world;
import protocol.bedrock.play_movement_riding;
import protocol.bedrock.play_dimension;

// UseItem action types embedded in PlayerAuthInput / InventoryTransaction.
const USE_ITEM_ACTION_CLICK_BLOCK: i32 = 0;
const USE_ITEM_ACTION_CLICK_AIR:   i32 = 1;
const USE_ITEM_ACTION_BREAK_BLOCK: i32 = 2;
const EFFECT_RELAY_ENTITY_HURT:    u8  = 6;
const EFFECT_HURT_FLAG_FATAL:      i32 = 1;
const EFFECT_HURT_FLAG_BIG_FALL:   i32 = 2;
const EFFECT_HURT_FLAG_SMALL_FALL: i32 = 4;
const BIG_FALL_DAMAGE_THRESHOLD:   f64 = 4.0;
const MAX_AUTH_TICK_DELTA:         u64 = 20;

// Module-level reusable scratch buffers for 20 Hz Bedrock PlayerAuthInput movement hot paths.
var g_bmv_pkt: u8[>..] = [];
var g_bmv_str: u8[>..] = [];

fn bmv_is_finite(v: f64) -> bool {
    return v == v && (v - v) == 0.0;
}

fn bmv_clamp_view_dist(vd: i32) -> i32 {
    if vd > 10 { return 10; }
    if vd < 2 { return 2; }
    return vd;
}

fn brmv_clamp_pitch(p: f32) -> f32 {
    if p < -90.0 { return -90.0; }
    if p > 90.0 { return 90.0; }
    return p;
}

fn brmv_in_water(w: world::World&, dim: i32, x: f64, y: f64, z: f64) -> bool {
    let bx = floor(x) as i32;
    let bz = floor(z) as i32;
    if blocks::is_water(world::get_block_or_air_dim(w, dim, bx, floor(y) as i32, bz)) {
        return true;
    }
    return blocks::is_water(world::get_block_or_air_dim(w, dim, bx, floor(y + 0.8) as i32, bz));
}

fn handle_player_auth_input(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    var dummy_mobs = mob::Store {};
    handle_player_auth_input(s, peer_idx, body, w, pmgr, perms, drop_store, dummy_mobs, containers);
}

fn handle_player_auth_input(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if !pmgr.players[pidx].alive || pmgr.players[pidx].health <= 0.0 { return; }
    let ai, ok_ai = bedrock_packets::decode_player_auth_input(body);
    if !ok_ai { return; }
    if !bmv_is_finite(ai.x) || !bmv_is_finite(ai.y) || !bmv_is_finite(ai.z)
        || !bmv_is_finite(ai.yaw) || !bmv_is_finite(ai.pitch) || !bmv_is_finite(ai.head_yaw)
        || !bmv_is_finite(ai.move_x) || !bmv_is_finite(ai.move_z)
        || !(ai.x >= -30000000.0 && ai.x <= 30000000.0
            && ai.y >= -20000000.0 && ai.y <= 20000000.0
            && ai.z >= -30000000.0 && ai.z <= 30000000.0) {
            return;
        }
    let safe_pitch = brmv_clamp_pitch(ai.pitch);
    // Drop duplicate, zero-tick replay, or out-of-order RakNet retransmissions so stale packets
    // never roll back player coordinates or trigger false anticheat speed spikes.
    let had_auth_tick = s.peers[peer_idx].has_auth_tick;
    let prev_auth_tick = s.peers[peer_idx].last_auth_tick;
    if had_auth_tick && ai.tick <= prev_auth_tick {
        return;
    }
    s.peers[peer_idx].has_auth_tick = true;
    s.peers[peer_idx].last_auth_tick = ai.tick;
    let now_ns = clock_ns();
    // Bound movement tick_delta by authoritative server elapsed ticks / monotonic wall-clock time
    // so client-controlled ai.tick jumps cannot inflate speed or moved-too-quickly budgets.
    let cur_world_tick:  u64 = w.age as! u64;
    let prev_world_tick: u64 = pmgr.players[pidx].last_move_tick;
    let world_ticks: u64 = if prev_world_tick > 0 && cur_world_tick > prev_world_tick {
        cur_world_tick - prev_world_tick
    } else {
        0
    };
    let last_move_ns = pmgr.players[pidx].last_move_ns;
    var real_dt:    f64 = 0.0;
    var wall_ticks: u64 = 0;
    if last_move_ns > 0 && now_ns > last_move_ns {
        let elapsed_ns = now_ns - last_move_ns;
        real_dt = elapsed_ns / 1000000000.0;
        wall_ticks = (elapsed_ns / 50000000) as! u64;
    }
    var server_ticks: u64 = if world_ticks > wall_ticks { world_ticks } else { wall_ticks };
    if server_ticks < 1 { server_ticks = 1; }
    if server_ticks > MAX_AUTH_TICK_DELTA { server_ticks = MAX_AUTH_TICK_DELTA; }
    var tick_delta: u64 = 1;
    if had_auth_tick && ai.tick > prev_auth_tick {
        let client_delta = ai.tick - prev_auth_tick;
        tick_delta = if client_delta < server_ticks { client_delta } else { server_ticks };
        if tick_delta < 1 { tick_delta = 1; }
    }
    // Bedrock PlayerAuthInput.Position.Y is eye height (+1.62); convert to canonical feet Y.
    let ai_y64: f64 = ai.y;
    let feet_y = ai_y64 - 1.62;
    var dst_x: f64 = ai.x;
    var dst_y: f64 = feet_y;
    var dst_z: f64 = ai.z;
    let one: u64 = 1;
    let flag_jump_input = (ai.flags & (one << 3)) != 0 || (ai.flags & (one << 6)) != 0 || (ai.flags & (one << 31)) != 0;
    let flag_sprint_down = (ai.flags & (one << 4)) != 0;
    let flag_sneak = ((ai.flags & (one << 8)) != 0 || (ai.flags & (one << 27)) != 0) && (ai.flags & (one << 28)) == 0;
    let can_sprint_gm = pmgr.players[pidx].gamemode != 0 && pmgr.players[pidx].gamemode != 2;
    let can_sprint_now = (can_sprint_gm || pmgr.players[pidx].hunger_state.food > 6)
        && !player::has_effect(pmgr.players[pidx], player::EFFECT_BLINDNESS);
    let flag_sprint = ((ai.flags & (one << 20)) != 0 || (ai.flags & (one << 25)) != 0)
        && (ai.flags & (one << 26)) == 0
        && !flag_sneak
        && can_sprint_now;
    let flag_start_swim = (ai.flags & (one << 29)) != 0;
    let flag_stop_swim = (ai.flags & (one << 30)) != 0;
    let flag_start_jump = (ai.flags & (one << 31)) != 0;
    let flag_start_glide = (ai.flags & (one << 32)) != 0;
    let flag_stop_glide = (ai.flags & (one << 33)) != 0;
    let flag_handled_tp = (ai.flags & (one << 37)) != 0;
    let flag_missed_swing = (ai.flags & (one << 39)) != 0;
    let flag_start_fly = (ai.flags & (one << 42)) != 0;
    let flag_stop_fly = (ai.flags & (one << 43)) != 0;
    let flag_vert_coll = (ai.flags & (one << 50)) != 0;

    // Reconcile pending server-initiated teleports/setbacks before speed checks so
    // in-flight pre-teleport packets cannot trigger cascading rollbacks.
    var just_acked_tp = false;
    if pmgr.players[pidx].tp_pending {
        let tdx = ai.x - pmgr.players[pidx].tp_x;
        let tdy = feet_y - pmgr.players[pidx].tp_y;
        let tdz = ai.z - pmgr.players[pidx].tp_z;
        let dist_sq_tp = tdx * tdx + tdy * tdy + tdz * tdz;
        let exact_tp = dist_sq_tp <= 0.09;
        let near_tp = dist_sq_tp <= 4.0;
        let ac_ex_tp = pmgr.players[pidx].ac_profile.exempt;
        if (flag_handled_tp && near_tp) || exact_tp || ac_ex_tp {
            pmgr.players[pidx].tp_pending = false;
            pmgr.players[pidx].last_move_ns = now_ns;
            just_acked_tp = true;
            if !ac_ex_tp {
                dst_x = pmgr.players[pidx].tp_x;
                dst_y = pmgr.players[pidx].tp_y;
                dst_z = pmgr.players[pidx].tp_z;
            }
        } else if now_ns < pmgr.players[pidx].tp_grace_until_ns {
            return;
        } else {
            pmgr.players[pidx].tp_grace_until_ns = now_ns + 500000000;
            g_bmv_pkt.clear();
            bedrock_packets::encode_move_player_teleport(
                g_bmv_pkt,
                pmgr.players[pidx].entity_id as! u64,
                pmgr.players[pidx].tp_x as f32,
                (pmgr.players[pidx].tp_y + 1.62) as f32,
                pmgr.players[pidx].tp_z as f32,
                pmgr.players[pidx].pitch,
                pmgr.players[pidx].yaw,
            );
            send_reliable(s, peer_idx, g_bmv_pkt);
            return;
        }
    }

    if flag_missed_swing {
        handle_bedrock_missed_swing(s, peer_idx, pmgr, pidx);
    }

    // Boat, Minecart, and Horse riding: handle steering, jumping, and sneak-dismount before walking movement / anticheat.
    let riding_vid = pmgr.players[pidx].riding_entity_id;
    var riding_handled = false;
    if riding_vid > 0 {
        if handle_bedrock_riding_input(s, peer_idx, pidx, riding_vid, ai.move_x, ai.move_z, ai.yaw, safe_pitch, now_ns, flag_sneak, flag_jump_input, flag_start_jump, w, pmgr, mobs) {
            riding_handled = true;
            dst_x = pmgr.players[pidx].x;
            dst_y = pmgr.players[pidx].y;
            dst_z = pmgr.players[pidx].z;
        }
    }

    var moved = false;
    var on_ground = pmgr.players[pidx].on_ground;
    if !riding_handled {
        let prev_x = pmgr.players[pidx].x;
        let prev_y = pmgr.players[pidx].y;
        let prev_z = pmgr.players[pidx].z;
        let ac_dim = pmgr.players[pidx].dim;
        // Vanilla sleeping displacement guard: sleeping players cannot move > 1.0 block^2 from bed.
        if !just_acked_tp && pmgr.players[pidx].sleeping {
            let sdx = dst_x - prev_x;
            let sdy = dst_y - prev_y;
            let sdz = dst_z - prev_z;
            if !(sdx * sdx + sdy * sdy + sdz * sdz <= 1.0) {
                player::mark_server_teleport(pmgr.players[pidx], prev_x, prev_y, prev_z, 600000000);
                g_bmv_pkt.clear();
                bedrock_packets::encode_move_player_teleport(
                    g_bmv_pkt,
                    pmgr.players[pidx].entity_id as! u64,
                    prev_x as f32,
                    (prev_y + 1.62) as f32,
                    prev_z as f32,
                    pmgr.players[pidx].pitch,
                    pmgr.players[pidx].yaw,
                );
                send_reliable(s, peer_idx, g_bmv_pkt);
            }
            pmgr.players[pidx].last_move_ns = now_ns;
            return;
        }
        let ascending = (dst_y > prev_y + 0.02) || (pmgr.players[pidx].fall_distance == 0.0 && flag_start_jump);
        let _, dst_loaded = world::get_block_if_loaded_dim(w, ac_dim, floor(dst_x) as i32, floor(dst_y - 0.20) as i32, floor(dst_z) as i32);
        let solid_below = if dst_loaded { is_solid_ground_at_dim(w, ac_dim, dst_x, dst_y, dst_z) } else { false };
        on_ground = !ascending && solid_below && (flag_vert_coll || dst_y <= prev_y + 0.02);

        // Vanilla Java 26.3 ServerGamePacketListenerImpl.handlePlayerPositionChange (offsets 243-251):
        // skip "moved too quickly!" and speed setback while tick-frozen and not stepping.
        let sim_running = !world::is_simulation_paused(w);
        // Vanilla Java 26.3 "moved too quickly!" 3D cap across all gamemodes (100.0 block^2/tick,
        // 300.0 when elytra gliding, scaled by clamped server-bounded tick_delta in [1, 5]).
        if sim_running && !just_acked_tp && !pmgr.players[pidx].ac_profile.exempt {
            let mdx = dst_x - prev_x;
            let mdy = dst_y - prev_y;
            let mdz = dst_z - prev_z;
            let dist_sq = mdx * mdx + mdy * mdy + mdz * mdz;
            let mx = pmgr.players[pidx].motion_x;
            let my = pmgr.players[pidx].motion_y;
            let mz = pmgr.players[pidx].motion_z;
            let motion_sq = mx * mx + my * my + mz * mz;
            let exp_sq: f64 = if motion_sq > 0.0 && motion_sq <= 1000000.0 { motion_sq } else { 0.0 };
            let diff_sq = dist_sq - exp_sq;
            var td_clamp: i32 = if tick_delta > 0 { tick_delta as i32 } else { 1 };
            if td_clamp > anticheat::MOVED_TOO_QUICKLY_MAX_PACKETS {
                td_clamp = anticheat::MOVED_TOO_QUICKLY_MAX_PACKETS;
            }
            let per_tick_sq: f64 = if pmgr.players[pidx].elytra_flying {
                anticheat::MOVED_TOO_QUICKLY_ELYTRA_SQ
            } else {
                anticheat::MOVED_TOO_QUICKLY_MAX_SQ
            };
            if !(diff_sq <= per_tick_sq * td_clamp) {
                player::mark_server_teleport(pmgr.players[pidx], prev_x, prev_y, prev_z, 600000000);
                g_bmv_pkt.clear();
                bedrock_packets::encode_move_player_teleport(
                    g_bmv_pkt,
                    pmgr.players[pidx].entity_id as! u64,
                    prev_x as f32,
                    (prev_y + 1.62) as f32,
                    prev_z as f32,
                    pmgr.players[pidx].pitch,
                    pmgr.players[pidx].yaw,
                );
                send_reliable(s, peer_idx, g_bmv_pkt);
                return;
            }
        }

        var move_dt = (tick_delta as f64) * 0.05;
        if real_dt > move_dt { move_dt = real_dt; }
        if move_dt > 1.0 { move_dt = 1.0; }
        let ac_exempt = pmgr.players[pidx].gamemode == 1
            || pmgr.players[pidx].gamemode == 3
            || pmgr.players[pidx].ac_profile.exempt
            || pmgr.players[pidx].flying
            || pmgr.players[pidx].elytra_flying;
        let ac_sprinting = !flag_sneak && can_sprint_now && (flag_sprint || flag_sprint_down || pmgr.players[pidx].sprinting);
        let ac_grounded = pmgr.players[pidx].on_ground && on_ground && !flag_jump_input;
        var ac_mult = player::movement_anticheat_mult(pmgr.players[pidx], w);
        if player::has_effect(pmgr.players[pidx], player::EFFECT_DOLPHINS_GRACE) {
            let in_water_swim = pmgr.players[pidx].swimming
                || brmv_in_water(w, ac_dim, dst_x, dst_y, dst_z)
                || brmv_in_water(w, ac_dim, prev_x, prev_y, prev_z);
            if in_water_swim {
                ac_mult *= 2.0;
                if ac_mult < 2.5 { ac_mult = 2.5; }
            }
        }
        if sim_running && !just_acked_tp && !anticheat::check_player_move_dt_dim(
            pmgr.players[pidx].username,
            ac_dim,
            prev_x,
            prev_y,
            prev_z,
            ac_dim,
            dst_x,
            dst_y,
            dst_z,
            ai.yaw,
            safe_pitch,
            ac_sprinting,
            ac_grounded,
            ac_exempt,
            move_dt,
            ac_mult,
        ) {
            player::mark_server_teleport(pmgr.players[pidx], prev_x, prev_y, prev_z, 600000000);
            g_bmv_pkt.clear();
            bedrock_packets::encode_move_player_teleport(
                g_bmv_pkt,
                pmgr.players[pidx].entity_id as! u64,
                prev_x as f32,
                (prev_y + 1.62) as f32,
                prev_z as f32,
                pmgr.players[pidx].pitch,
                pmgr.players[pidx].yaw,
            );
            send_reliable(s, peer_idx, g_bmv_pkt);
            return;
        }
        pmgr.players[pidx].last_move_ns = now_ns;
        if just_acked_tp {
            pmgr.players[pidx].last_move_vx = 0.0;
            pmgr.players[pidx].last_move_vy = 0.0;
            pmgr.players[pidx].last_move_vz = 0.0;
        } else {
            let td = if tick_delta > 0 { tick_delta as f64 } else { 1.0 };
            pmgr.players[pidx].last_move_vx = (dst_x - prev_x) / td;
            pmgr.players[pidx].last_move_vy = (dst_y - prev_y) / td;
            pmgr.players[pidx].last_move_vz = (dst_z - prev_z) / td;
            if flag_start_jump && pmgr.players[pidx].last_move_vy < 0.05 {
                pmgr.players[pidx].last_move_vy = 0.42;
            }
        }
        pmgr.players[pidx].last_move_tick = w.age as! u64;
        moved = pmgr.players[pidx].x != dst_x
            || pmgr.players[pidx].y != dst_y
            || pmgr.players[pidx].z != dst_z
            || pmgr.players[pidx].yaw != ai.yaw
            || pmgr.players[pidx].pitch != safe_pitch;
        pmgr.players[pidx].yaw = ai.yaw;
        pmgr.players[pidx].pitch = safe_pitch;
        let fdmg = player::update_movement_in_world(pmgr.players[pidx], w, dst_x, dst_y, dst_z, on_ground);
        check_bedrock_pressure_plate(s, pidx, prev_x, prev_y, prev_z, dst_x, dst_y, dst_z, w, pmgr);
        check_bedrock_big_dripleaf(s, pidx, prev_x, prev_y, prev_z, dst_x, dst_y, dst_z, w, pmgr);
        if fdmg > 0.0 {
            sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, false, true);
            g_bmv_pkt.clear();
            bedrock_packets::encode_actor_event(g_bmv_pkt, pmgr.players[pidx].entity_id as! u64, bedrock_packets::ACTOR_EVENT_HURT, 0);
            broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_bmv_pkt);
            if s.pending_effects.len < 32 {
                var hflags: i32 = if fdmg > BIG_FALL_DAMAGE_THRESHOLD {
                    EFFECT_HURT_FLAG_BIG_FALL
                } else {
                    EFFECT_HURT_FLAG_SMALL_FALL
                };
                if !pmgr.players[pidx].alive || pmgr.players[pidx].health <= 0.0 {
                    hflags = hflags | EFFECT_HURT_FLAG_FATAL;
                }
                s.pending_effects.push(BedrockEffectRelay {
                    kind:      EFFECT_RELAY_ENTITY_HURT,
                    entity_id: pmgr.players[pidx].entity_id,
                    x:         floor(dst_x) as i32,
                    y:         floor(dst_y) as i32,
                    z:         floor(dst_z) as i32,
                    data:      hflags,
                    dim:       pmgr.players[pidx].dim,
                });
            }
        }
        if !pmgr.players[pidx].alive || pmgr.players[pidx].health <= 0.0 {
            return;
        }
        // Sync sneaking/sprinting/swimming state decoded from PlayerAuthInput flags above.
        var new_swim = pmgr.players[pidx].swimming;
        if flag_stop_swim {
            new_swim = false;
        } else if flag_start_swim
            && (brmv_in_water(w, ac_dim, dst_x, dst_y, dst_z) || brmv_in_water(w, ac_dim, prev_x, prev_y, prev_z))
        {
            new_swim = true;
        }
        if pmgr.players[pidx].sneaking != flag_sneak || pmgr.players[pidx].sprinting != flag_sprint || pmgr.players[pidx].swimming != new_swim {
            pmgr.players[pidx].sneaking = flag_sneak;
            pmgr.players[pidx].sprinting = flag_sprint;
            pmgr.players[pidx].swimming = new_swim;
            pmgr.players[pidx].meta_dirty = true;
            g_bmv_pkt.clear();
            bedrock_packets::encode_set_actor_data_player(
                g_bmv_pkt,
                pmgr.players[pidx].entity_id as! u64,
                pmgr.players[pidx].air_supply,
                pmgr.players[pidx].breathing,
                pmgr.players[pidx].sneaking,
                pmgr.players[pidx].sprinting,
                pmgr.players[pidx].swimming,
                pmgr.players[pidx].on_fire,
                w.age as! u64,
            );
            let dim = s.peers[peer_idx].current_dim;
            broadcast_game_packet_except_dim(s, dim, peer_idx, g_bmv_pkt);
        }
        if player::advance_step_distance(pmgr.players[pidx], prev_x, prev_z, dst_x, dst_z, on_ground) {
            let step_blk = player::step_block_under_feet_dim(w, pmgr.players[pidx].dim, dst_x, dst_y, dst_z);
            if step_blk != blocks::AIR {
                g_bmv_str.clear();
                blocks::append_name(step_blk, g_bmv_str);
                let bsnd = sound::bedrock_block_step_sound(g_bmv_str);
                g_bmv_pkt.clear();
                bedrock_packets::encode_play_sound(g_bmv_pkt, bsnd, dst_x as f32, dst_y as f32, dst_z as f32, 0.25, 1.0);
                broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_bmv_pkt);
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(BedrockEffectRelay {
                        kind:      3,
                        entity_id: pmgr.players[pidx].entity_id,
                        x:         floor(dst_x) as i32,
                        y:         floor(dst_y) as i32,
                        z:         floor(dst_z) as i32,
                        data:      step_blk,
                        dim:       pmgr.players[pidx].dim,
                    });
                }
            }
        }
        // Sync elytra gliding state from StartGliding (bit 32), StopGliding (bit 33), landing, and ongoing validity.
        if flag_stop_glide || on_ground || (pmgr.players[pidx].elytra_flying && !player::can_start_elytra_glide(pmgr.players[pidx], w)) {
            if pmgr.players[pidx].elytra_flying {
                pmgr.players[pidx].elytra_flying = false;
                pmgr.players[pidx].meta_dirty = true;
            }
        } else if flag_start_glide {
            if !pmgr.players[pidx].elytra_flying && player::can_start_elytra_glide(pmgr.players[pidx], w) {
                pmgr.players[pidx].elytra_flying = true;
                pmgr.players[pidx].meta_dirty = true;
            }
        }
        if flag_start_jump {
            player::exhaust_player_jump(pmgr.players[pidx]);
        }
        if flag_start_fly || flag_stop_fly {
            let gm = pmgr.players[pidx].gamemode;
            let was_flying = pmgr.players[pidx].flying;
            if gm == 1 {
                if flag_start_fly && !flag_stop_fly {
                    pmgr.players[pidx].flying = true;
                    pmgr.players[pidx].fall_distance = 0.0;
                    if pmgr.players[pidx].elytra_flying {
                        pmgr.players[pidx].elytra_flying = false;
                        pmgr.players[pidx].meta_dirty = true;
                    }
                } else if flag_stop_fly {
                    pmgr.players[pidx].flying = false;
                }
            } else if gm == 3 {
                pmgr.players[pidx].flying = true;
                pmgr.players[pidx].fall_distance = 0.0;
                if pmgr.players[pidx].elytra_flying {
                    pmgr.players[pidx].elytra_flying = false;
                    pmgr.players[pidx].meta_dirty = true;
                }
            } else {
                pmgr.players[pidx].flying = false;
                if flag_start_fly || was_flying {
                    send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
                }
            }
        }
    }
    let ncx = world::floor_div16(floor(dst_x) as i32);
    let ncz = world::floor_div16(floor(dst_z) as i32);
    if ncx != s.peers[peer_idx].last_cx || ncz != s.peers[peer_idx].last_cz {
        let old_cx = s.peers[peer_idx].last_cx;
        let old_cz = s.peers[peer_idx].last_cz;
        s.peers[peer_idx].last_cx = ncx;
        s.peers[peer_idx].last_cz = ncz;
        let r = bmv_clamp_view_dist(s.peers[peer_idx].view_dist);
        g_bmv_pkt.clear();
        bedrock_packets::encode_network_chunk_publisher_update(g_bmv_pkt, ncx * 16 + 8, floor(dst_y) as i32, ncz * 16 + 8, ((r + 2) * 16) as u32);
        send_reliable(s, peer_idx, g_bmv_pkt);
        var dz = -r;
        while dz <= r {
            var dx = -r;
            while dx <= r {
                let cx = ncx + dx;
                let cz = ncz + dz;
                if cx < old_cx - r || cx > old_cx + r || cz < old_cz - r || cz > old_cz + r {
                    enqueue_peer_chunk(s, peer_idx, cx, cz);
                }
                dx++;
            }
            dz++;
        }
        pump_peer_chunks(s, peer_idx, w, 2);
    }
    if moved {
        g_bmv_pkt.clear();
        bedrock_packets::encode_move_player_tick(g_bmv_pkt, pmgr.players[pidx].entity_id as! u64, dst_x as f32, (dst_y + 1.62) as f32, dst_z as f32, safe_pitch, ai.yaw, on_ground, w.age as! u64);
        let dim = s.peers[peer_idx].current_dim;
        broadcast_game_packet_except_dim(s, dim, peer_idx, g_bmv_pkt);
    }
    // Pre-decode embedded ItemStackRequest (InputFlagPerformItemStackRequest = bit 36) so
    // ServerAuthoritativeBlockBreaking coordinates tool durability wear with MineBlock ItemStackResponse.
    var has_emb_req = false;
    var emb_req = bedrock_packets::StackRequest {};
    var has_mine_block_req = false;
    var mine_block_slot: i64 = -1;
    if ai.stack_req_off >= 0 {
        let _, ok_sr = bedrock_packets::decode_single_item_stack_request_into(body, ai.stack_req_off, emb_req);
        if ok_sr {
            has_emb_req = true;
            for act in emb_req.actions {
                if act.kind == bedrock_packets::STACK_ACT_MINE_BLOCK && act.hotbar_slot >= 0 && act.hotbar_slot < 9 {
                    has_mine_block_req = true;
                    mine_block_slot = act.hotbar_slot;
                }
            }
        }
    }
    let sync_tool_slot = !(has_mine_block_req && mine_block_slot == pmgr.players[pidx].selected_slot);
    // Process ServerAuthoritativeBlockBreaking actions from PlayerAuthInput.BlockActions
    for ba in ai.block_actions {
        handle_bedrock_break_action_with_sync(s, peer_idx, pidx, ba.action, ba.x, ba.y, ba.z, ba.face, sync_tool_slot, w, pmgr, perms, drop_store, containers);
    }
    // Process embedded ItemInteractionData (InputFlagPerformItemInteraction = bit 34)
    if ai.has_item_tx {
        if ai.item_action_type == USE_ITEM_ACTION_BREAK_BLOCK {
            // UseItemActionBreakBlock
            if ai.item_hotbar_slot >= 0 && ai.item_hotbar_slot < 9 {
                pmgr.players[pidx].selected_slot = ai.item_hotbar_slot as u8;
            }
            broadcast_player_swing(s, peer_idx, pmgr, pidx);
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            break_block_bedrock(s, pidx, ai.item_bx, ai.item_by, ai.item_bz, w, pmgr, drop_store, containers);
        } else if ai.item_action_type == USE_ITEM_ACTION_CLICK_BLOCK {
            // UseItemActionClickBlock -> redstone interact / bucket / double-slab / block placement / food fallback
            handle_bedrock_click_block(s, peer_idx, pidx, ai.item_bx, ai.item_by, ai.item_bz, ai.item_face, ai.item_hotbar_slot, w, pmgr, drop_store, mobs, containers);
        } else if ai.item_action_type == USE_ITEM_ACTION_CLICK_AIR {
            // UseItemActionClickAir -> bucket fluid scoop or eating food
            let hslot: i64 = if ai.item_hotbar_slot >= 0 && ai.item_hotbar_slot < 9 { ai.item_hotbar_slot } else { pmgr.players[pidx].selected_slot };
            if !try_use_bedrock_bucket(s, peer_idx, pidx, hslot, false, 0, 0, 0, 1, w, pmgr, drop_store) {
                let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
            }
        }
    }
    // Process embedded ItemStackRequest (InputFlagPerformItemStackRequest = bit 36)
    if has_emb_req {
        let beacon_lvl = peer_beacon_pyramid_level(s, peer_idx, w, pmgr.players[pidx].dim);
        apply_item_stack_request_in_world_ex(s, peer_idx, pidx, emb_req, pmgr, drop_store, containers, w.rng_state, w.age as! u64, beacon_lvl);
        broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
    }
}

fn handle_bedrock_respawn(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    w:        world::World&,
    pmgr:     player::Manager&,
    perms:    permission::Engine&,
) {
    // Bedrock clients often send both Respawn(ClientReady) and PlayerAction(Respawn);
    // guard so the second packet is cleanly ignored once already respawned.
    if peer_idx < 0 || peer_idx >= s.peers.len || pidx < 0 || pidx >= pmgr.players.len {
        return;
    }
    if pmgr.players[pidx].alive && pmgr.players[pidx].health > 0.0 && !s.peers[peer_idx].death_sent {
        return;
    }
    let old_dim = s.peers[peer_idx].current_dim;
    let sx, sy, sz = world::find_safe_spawn(w);
    let rinfo = player::resolve_respawn_point(pmgr.players[pidx], w, sx, sy, sz);
    let target_dim = rinfo.dim;
    player::respawn(pmgr.players[pidx], rinfo.x, rinfo.y, rinfo.z);
    pmgr.players[pidx].yaw = rinfo.angle;
    pmgr.players[pidx].pitch = 0.0;
    s.peers[peer_idx].death_sent = false;
    pmgr.players[pidx].meta_dirty = true;
    pmgr.players[pidx].java_spawned = false;
    var rx = pmgr.players[pidx].x;
    var ry = pmgr.players[pidx].y;
    var rz = pmgr.players[pidx].z;
    if old_dim != target_dim && initiate_bedrock_dimension_change(s, peer_idx, w, pmgr, target_dim, rx, ry, rz, true) {
        rx = pmgr.players[pidx].x;
        ry = pmgr.players[pidx].y;
        rz = pmgr.players[pidx].z;
    } else {
        pmgr.players[pidx].dim = target_dim;
        s.peers[peer_idx].current_dim = target_dim;
        player::mark_server_teleport(pmgr.players[pidx], rx, ry, rz, 600000000);
        if old_dim != target_dim {
            s.peers[peer_idx].chunk_q_cx.clear();
            s.peers[peer_idx].chunk_q_cz.clear();
            s.peers[peer_idx].chunk_q_head = 0;
        }
        let ncx = world::floor_div16(floor(rx) as i32);
        let ncz = world::floor_div16(floor(rz) as i32);
        s.peers[peer_idx].last_cx = ncx;
        s.peers[peer_idx].last_cz = ncz;
        let r = bmv_clamp_view_dist(s.peers[peer_idx].view_dist);
        var pub: u8[>..] = [];
        bedrock_packets::encode_network_chunk_publisher_update(pub, ncx * 16 + 8, floor(ry) as i32, ncz * 16 + 8, ((r + 2) * 16) as u32);
        send_reliable(s, peer_idx, pub);
        var dz = -r;
        while dz <= r {
            var dx = -r;
            while dx <= r {
                enqueue_peer_chunk(s, peer_idx, ncx + dx, ncz + dz);
                dx++;
            }
            dz++;
        }
        pump_peer_chunks(s, peer_idx, w, 12);
    }
    if rinfo.anchor_depleted {
        emit_block_change_dim(s, rinfo.dim, rinfo.anchor_x, rinfo.anchor_y, rinfo.anchor_z, rinfo.anchor_state);
        g_bmv_pkt.clear();
        bedrock_packets::encode_play_sound(
            g_bmv_pkt,
            "respawn_anchor.deplete",
            rinfo.anchor_x + 0.5,
            rinfo.anchor_y + 0.5,
            rinfo.anchor_z + 0.5,
            1.0,
            1.0,
        );
        broadcast_game_packet_dim(s, rinfo.dim, g_bmv_pkt);
    }
    let eid = pmgr.players[pidx].entity_id as! u64;
    sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, true, true);
    var rsp: u8[>..] = [];
    bedrock_packets::encode_respawn(rsp, rx as f32, (ry + 1.62) as f32, rz as f32, bedrock_packets::RESPAWN_READY, eid);
    send_reliable(s, peer_idx, rsp);
    var tp: u8[>..] = [];
    bedrock_packets::encode_move_player_teleport(tp, eid, rx as f32, (ry + 1.62) as f32, rz as f32, pmgr.players[pidx].pitch, pmgr.players[pidx].yaw);
    send_reliable(s, peer_idx, tp);
    send_player_motion(s, pmgr.players[pidx].entity_id, 0.0, 0.0, 0.0, w.age as! u64);
    send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
    sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
    sync_player_held_equipment(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);

    // Re-spawn player entity for other online Bedrock players
    let new_dim = s.peers[peer_idx].current_dim;
    let p_uuid = if s.peers[peer_idx].has_client_uuid { s.peers[peer_idx].client_uuid } else { pmgr.players[pidx].uuid };
    var rem: u8[>..] = [];
    bedrock_packets::encode_remove_actor(rem, pmgr.players[pidx].entity_id);
    broadcast_game_packet_except_dim(s, old_dim, peer_idx, rem);
    var addp: u8[>..] = [];
    bedrock_packets::encode_add_player(addp, p_uuid, pmgr.players[pidx].username, pmgr.players[pidx].entity_id, rx as f32, ry as f32, rz as f32, pmgr.players[pidx].pitch, pmgr.players[pidx].yaw, pmgr.players[pidx].gamemode);
    broadcast_game_packet_except_dim(s, new_dim, peer_idx, addp);
    var ad: u8[>..] = [];
    bedrock_packets::encode_set_actor_data_player(ad, eid, pmgr.players[pidx].air_supply, pmgr.players[pidx].breathing, pmgr.players[pidx].sneaking, pmgr.players[pidx].sprinting, pmgr.players[pidx].swimming, pmgr.players[pidx].on_fire, w.age as! u64);
    broadcast_game_packet_except_dim(s, new_dim, peer_idx, ad);
}
