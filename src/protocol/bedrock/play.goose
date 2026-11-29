// Bedrock Edition Protocol 2225 in-game play handlers and batch dispatcher.
namespace bedrock_proto;

import std;
import os;
import core.net;
import core.logging;
import gameplay.blocks;
import gameplay.item;
import gameplay.combat;
import gameplay.loot;
import gameplay.experience;
import entity.drops;
import gameplay.container;
import gameplay.permission;
import gameplay.anticheat;
import plugin.plugin;
import command.command;
import world.world;
import world.hunger;
import world.redstone;
import world.fluid;
import world.crack;
import entity.player;
import entity.mob;
import protocol.codec;
import protocol.blockconv;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.handshake;

fn is_double_plant(block_id: u16) -> bool {
    return blocks::is_double_plant(block_id);
}

fn bedrock_break_ticks(w: world::World&, p: player::Player&, block_id: u16) -> i32 {
    let h = blocks::hardness(block_id);
    if h < 0.0 { return -1; }
    if h == 0.0 { return 1; }
    let held = p.inventory[p.selected_slot];
    var tk = blocks::ToolKind.None;
    var tier: u8  = 0;
    var spd:  f32 = 1.0;
    if !item::is_empty(held) {
        let ip = item::props(held.item_id);
        tk = ip.tool_kind;
        tier = ip.tool_tier;
        spd = ip.mine_speed;
    }
    var bt = blocks::break_ticks(block_id, tk, tier, spd);
    if bt < 1 { return bt; }
    let eye_off = if p.swimming { 0.4 } else { 1.62 };
    let eye_blk = world::get_block(w, floor(p.x) as i32, floor(p.y + eye_off) as i32, floor(p.z) as i32);
    if blocks::is_water(eye_blk) { bt *= 5; }
    if !p.on_ground { bt *= 5; }
    return bt;
}

fn broadcast_player_swing(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64) {
    pmgr.players[pidx].pending_swing = true;
    var an_pkt: u8[>..] = [];
    bedrock_packets::encode_animate(an_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "attack");
    broadcast_game_packet_except(s, peer_idx, an_pkt);
}

fn resync_block_to_peer(s: Server&, peer_idx: i64, w: world::World&, bx: i32, by: i32, bz: i32) {
    let cur = world::get_block(w, bx, by, bz);
    var ub: u8[>..] = [];
    bedrock_packets::encode_update_block(ub, bx, by, bz, cur);
    send_reliable(s, peer_idx, ub);
}

fn resync_hotbar_slot_to_peer(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, hslot: i64) {
    if hslot < 0 || hslot >= 9 { return; }
    let st = pmgr.players[pidx].inventory[hslot];
    var spkt: u8[>..] = [];
    bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, st.item_id, st.count);
    send_reliable(s, peer_idx, spkt);
}

fn send_authoritative_gamemode(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, perms: permission::Engine&) {
    let gm = pmgr.players[pidx].gamemode;
    var gt: u8[>..] = [];
    bedrock_packets::encode_set_player_game_type(gt, gm);
    send_reliable(s, peer_idx, gt);
    var ab: u8[>..] = [];
    bedrock_packets::encode_update_abilities(ab, pmgr.players[pidx].entity_id, gm, permission::is_op(perms, pmgr.players[pidx].username));
    send_reliable(s, peer_idx, ab);
}

fn clear_peer_crack(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64) {
    if !s.peers[peer_idx].breaking { return; }
    let ox = s.peers[peer_idx].break_x;
    let oy = s.peers[peer_idx].break_y;
    let oz = s.peers[peer_idx].break_z;
    s.peers[peer_idx].breaking = false;
    s.peers[peer_idx].break_elapsed = 0;
    s.peers[peer_idx].break_stage = -1;
    var stop_ev: u8[>..] = [];
    bedrock_packets::encode_level_event(stop_ev, bedrock_packets::LEVEL_EVENT_STOP_CRACK, ox, oy, oz, 0);
    broadcast_game_packet(s, stop_ev);
    if s.pending_effects.len < 32 {
        s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: ox, y: oy, z: oz, data: 10 });
    }
}

fn break_block_bedrock(
    s:          Server&,
    pidx:       i64,
    bx:         i32,
    by:         i32,
    bz:         i32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    let cur_blk = world::get_block(w, bx, by, bz);
    if cur_blk == blocks::AIR { return; }
    if pmgr.players[pidx].gamemode != 1 && blocks::hardness(cur_blk) < 0.0 { return; }
    let reach_ok = anticheat::check_player_block_reach(
        pmgr.players[pidx].x,
        pmgr.players[pidx].y,
        pmgr.players[pidx].z,
        bx,
        by,
        bz,
        pmgr.players[pidx].gamemode == 1,
        pmgr.players[pidx].ac_profile,
    );
    if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockBreak, pmgr.players[pidx].username, bx, by, bz, cur_blk) {
        emit_block_change(s, bx, by, bz, cur_blk);
        return;
    }
    world::set_block(w, bx, by, bz, blocks::AIR);
    emit_block_change(s, bx, by, bz, blocks::AIR);
    // Clear crack overlay and play native Bedrock break particles + break sound (LevelEvent 2001)
    var stop_ev: u8[>..] = [];
    bedrock_packets::encode_level_event(stop_ev, bedrock_packets::LEVEL_EVENT_STOP_CRACK, bx, by, bz, 0);
    broadcast_game_packet(s, stop_ev);
    var brk_ev: u8[>..] = [];
    let brid = blockconv::canonical_to_bedrock(cur_blk) as! i32;
    bedrock_packets::encode_level_event(brk_ev, bedrock_packets::LEVEL_EVENT_DESTROY_BLOCK, bx + 0.5, by + 0.5, bz + 0.5, brid);
    broadcast_game_packet(s, brk_ev);
    if s.pending_effects.len < 32 {
        s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: 10 });
    }
    if s.pending_effects.len < 32 {
        s.pending_effects.push(BedrockEffectRelay { kind: 2, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: cur_blk });
    }

    // Clear paired upper/lower half of 2-block-tall plants.
    if blocks::is_double_plant(cur_blk) {
        var cur_name: u8[>..] = [];
        blocks::append_name(cur_blk, cur_name);
        let dys: i32[2] = [1, -1];
        for di in 2 {
            let oy = by + dys[di];
            if oy < -64 || oy > 319 { continue; }
            let ob = world::get_block(w, bx, oy, bz);
            if ob == blocks::AIR { continue; }
            var oname: u8[>..] = [];
            blocks::append_name(ob, oname);
            if oname == cur_name {
                world::set_block(w, bx, oy, bz, blocks::AIR);
                emit_block_change(s, bx, oy, bz, blocks::AIR);
                var obrk: u8[>..] = [];
                let obrid = blockconv::canonical_to_bedrock(ob) as! i32;
                bedrock_packets::encode_level_event(obrk, bedrock_packets::LEVEL_EVENT_DESTROY_BLOCK, bx + 0.5, oy + 0.5, bz + 0.5, obrid);
                broadcast_game_packet(s, obrk);
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(BedrockEffectRelay { kind: 2, entity_id: pmgr.players[pidx].entity_id, x: bx, y: oy, z: bz, data: ob });
                }
            }
        }
    }

    var popped_list: crack::PoppedBlock[>..] = [];
    let _ = crack::cascade_support_break_collect(w, bx, by, bz, popped_list);
    for pb in popped_list {
        emit_block_change(s, pb.x, pb.y, pb.z, blocks::AIR);
        if pb.drop_loot {
            let pld = loot::eval_block_loot(pb.old_state, false, 0, w.rng_state);
            if !item::is_empty(pld.stack) {
                let _ = drops::spawn(drop_store, pb.x + 0.5, pb.y + 0.5, pb.z + 0.5, pld.stack);
            }
        }
    }
    if redstone::is_redstone_block(cur_blk) {
        trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
    }
    if cur_blk == blocks::CHEST {
        let cidx = container::find_chest(containers, bx, by, bz);
        if cidx >= 0 {
            for si in 27 {
                let st = containers.chests[cidx].slots[si];
                if !item::is_empty(st) {
                    let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, st);
                }
            }
            let _ = container::remove_chest(containers, bx, by, bz);
        }
    } else if cur_blk == blocks::FURNACE || cur_blk == blocks::FURNACE_LIT {
        let fidx = container::find_furnace(containers, bx, by, bz);
        if fidx >= 0 {
            if !item::is_empty(containers.furnaces[fidx].input) {
                let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].input);
            }
            if !item::is_empty(containers.furnaces[fidx].fuel) {
                let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].fuel);
            }
            if !item::is_empty(containers.furnaces[fidx].output) {
                let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].output);
            }
            let _ = container::remove_furnace(containers, bx, by, bz);
        }
    }
    if pmgr.players[pidx].gamemode != 1 {
        hunger::exhaust_break_block(pmgr.players[pidx].hunger_state);
        let held = pmgr.players[pidx].inventory[pmgr.players[pidx].selected_slot];
        var tk = blocks::ToolKind.None;
        var tier: u8 = 0;
        var with_shears = false;
        if !item::is_empty(held) {
            let ip = item::props(held.item_id);
            tk = ip.tool_kind;
            tier = ip.tool_tier;
            with_shears = match tk { Shears => true, _ => false };
        }
        if blocks::can_harvest(cur_blk, tk, tier) {
            var out_drops: item::ItemStack[>..] = [];
            let xp = loot::eval_block_loot_with_tool(cur_blk, with_shears, false, 0, w.rng_state, out_drops);
            for ds in out_drops {
                if !item::is_empty(ds) {
                    let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, ds);
                }
            }
            if xp > 0 {
                pmgr.players[pidx].xp_state = experience::add_points(pmgr.players[pidx].xp_state, xp);
            }
        }
    }
}

fn handle_bedrock_break_action(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    act:        i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    if act == bedrock_packets::PLAYER_ACTION_START_BREAK {
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        let cur_blk = world::get_block(w, bx, by, bz);
        if cur_blk == blocks::AIR { return; }
        let h = blocks::hardness(cur_blk);
        if pmgr.players[pidx].gamemode == 1 || h == 0.0 {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            break_block_bedrock(s, pidx, bx, by, bz, w, pmgr, drop_store, containers);
            return;
        }
        let bt = bedrock_break_ticks(w, pmgr.players[pidx], cur_blk);
        if bt <= 0 { return; }
        if s.peers[peer_idx].breaking && (s.peers[peer_idx].break_x != bx || s.peers[peer_idx].break_y != by || s.peers[peer_idx].break_z != bz) {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
        }
        s.peers[peer_idx].breaking = true;
        s.peers[peer_idx].break_x = bx;
        s.peers[peer_idx].break_y = by;
        s.peers[peer_idx].break_z = bz;
        s.peers[peer_idx].break_ticks = bt;
        s.peers[peer_idx].break_elapsed = 0;
        s.peers[peer_idx].break_stage = 0;
        var speed: i32 = 65535 / bt;
        if speed < 1 { speed = 1; }
        var crack_ev: u8[>..] = [];
        bedrock_packets::encode_level_event(crack_ev, bedrock_packets::LEVEL_EVENT_START_CRACK, bx, by, bz, speed);
        broadcast_game_packet(s, crack_ev);
        if s.pending_effects.len < 32 {
            s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: 0 });
        }
    } else if act == bedrock_packets::PLAYER_ACTION_CONTINUE_DESTROY {
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        let cur_blk = world::get_block(w, bx, by, bz);
        if cur_blk == blocks::AIR { return; }
        let bt = bedrock_break_ticks(w, pmgr.players[pidx], cur_blk);
        if bt <= 0 { return; }
        var speed: i32 = 65535 / bt;
        if speed < 1 { speed = 1; }
        let switched = !s.peers[peer_idx].breaking
            || s.peers[peer_idx].break_x != bx
            || s.peers[peer_idx].break_y != by
            || s.peers[peer_idx].break_z != bz;
        if switched {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            s.peers[peer_idx].breaking = true;
            s.peers[peer_idx].break_x = bx;
            s.peers[peer_idx].break_y = by;
            s.peers[peer_idx].break_z = bz;
            s.peers[peer_idx].break_ticks = bt;
            s.peers[peer_idx].break_elapsed = 0;
            s.peers[peer_idx].break_stage = 0;
            var crack_ev: u8[>..] = [];
            bedrock_packets::encode_level_event(crack_ev, bedrock_packets::LEVEL_EVENT_START_CRACK, bx, by, bz, speed);
            broadcast_game_packet(s, crack_ev);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: 0 });
            }
        } else {
            s.peers[peer_idx].break_ticks = bt;
            s.peers[peer_idx].break_elapsed++;
            var upd_ev: u8[>..] = [];
            bedrock_packets::encode_level_event(upd_ev, bedrock_packets::LEVEL_EVENT_UPDATE_CRACK, bx, by, bz, speed);
            broadcast_game_packet(s, upd_ev);
            var st: i32 = (s.peers[peer_idx].break_elapsed * 10) / bt;
            if st < 0 { st = 0; }
            if st > 9 { st = 9; }
            if st != s.peers[peer_idx].break_stage {
                s.peers[peer_idx].break_stage = st;
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: st });
                }
            }
        }
    } else if act == bedrock_packets::PLAYER_ACTION_CRACK_BREAK {
        let cur_blk = world::get_block(w, bx, by, bz);
        if cur_blk != blocks::AIR {
            let f = if face >= 0 && face <= 5 { face } else { 1 };
            let brid = blockconv::canonical_to_bedrock(cur_blk) as! i32;
            var chip_ev: u8[>..] = [];
            bedrock_packets::encode_level_event(chip_ev, 3603 + f, bx + 0.5, by + 0.5, bz + 0.5, brid);
            broadcast_game_packet(s, chip_ev);
            if s.peers[peer_idx].breaking && s.peers[peer_idx].break_ticks > 0 {
                s.peers[peer_idx].break_elapsed++;
                var st: i32 = (s.peers[peer_idx].break_elapsed * 10) / s.peers[peer_idx].break_ticks;
                if st < 0 { st = 0; }
                if st > 9 { st = 9; }
                if st != s.peers[peer_idx].break_stage {
                    s.peers[peer_idx].break_stage = st;
                    if s.pending_effects.len < 32 {
                        s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: st });
                    }
                }
            }
        }
    } else if act == bedrock_packets::PLAYER_ACTION_ABORT_BREAK {
        clear_peer_crack(s, peer_idx, pmgr, pidx);
        var stop_ev: u8[>..] = [];
        bedrock_packets::encode_level_event(stop_ev, bedrock_packets::LEVEL_EVENT_STOP_CRACK, bx, by, bz, 0);
        broadcast_game_packet(s, stop_ev);
        if s.pending_effects.len < 32 {
            s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: 10 });
        }
        resync_block_to_peer(s, peer_idx, w, bx, by, bz);
    } else if act == bedrock_packets::PLAYER_ACTION_STOP_BREAK {
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        if s.peers[peer_idx].breaking {
            var tx = bx;
            var ty = by;
            var tz = bz;
            if tx == 0 && ty == 0 && tz == 0 {
                tx = s.peers[peer_idx].break_x;
                ty = s.peers[peer_idx].break_y;
                tz = s.peers[peer_idx].break_z;
            }
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            break_block_bedrock(s, pidx, tx, ty, tz, w, pmgr, drop_store, containers);
        }
    } else if act == bedrock_packets::PLAYER_ACTION_PREDICT_DESTROY || act == bedrock_packets::PLAYER_ACTION_CREATIVE_DESTROY {
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        clear_peer_crack(s, peer_idx, pmgr, pidx);
        break_block_bedrock(s, pidx, bx, by, bz, w, pmgr, drop_store, containers);
    } else if act == bedrock_packets::PLAYER_ACTION_DROP_ITEM {
        drop_held_bedrock_item(s, peer_idx, pidx, pmgr, drop_store);
    } else if act == bedrock_packets::PLAYER_ACTION_MISSED_SWING {
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
    } else if act == bedrock_packets::PLAYER_ACTION_JUMP {
        hunger::exhaust_jump(pmgr.players[pidx].hunger_state, pmgr.players[pidx].sprinting);
    } else if act == bedrock_packets::PLAYER_ACTION_START_FLYING || act == bedrock_packets::PLAYER_ACTION_STOP_FLYING {
        let gm = pmgr.players[pidx].gamemode;
        if gm != 1 && gm != 3 && !permission::is_op(perms, pmgr.players[pidx].username) {
            send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
        }
    }
}

fn is_solid_support_block(blk: u16) -> bool {
    if blk == blocks::AIR || blocks::is_replaceable(blk) || blocks::is_fluid(blk) || blocks::is_fall_reset(blk) {
        return false;
    }
    return true;
}

fn name_contains(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

fn is_solid_ground_at(w: world::World&, x: f64, feet_y: f64, z: f64) -> bool {
    let ox: f64[5] = [0.0, -0.29, -0.29, 0.29, 0.29];
    let oz: f64[5] = [0.0, -0.29, 0.29, -0.29, 0.29];

    // Full-block top surface check (mirrors Go isSolidGroundAt)
    let by = floor(feet_y - 0.20) as i32;
    let top_diff = feet_y - (by + 1);
    if top_diff >= -0.12 && top_diff <= 0.22 {
        for i in 5 {
            let bx = floor(x + ox[i]) as i32;
            let bz = floor(z + oz[i]) as i32;
            if !is_solid_support_block(world::get_block(w, bx, by, bz)) {
                continue;
            }
            if is_solid_support_block(world::get_block(w, bx, by + 1, bz)) {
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
            let blk = world::get_block(w, bx, by_slab, bz);
            if !is_solid_support_block(blk) { continue; }
            var bname: u8[>..] = [];
            blocks::append_name(blk, bname);
            if name_contains(bname, "slab") || name_contains(bname, "stairs") {
                return true;
            }
        }
    }
    return false;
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
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    if !pmgr.players[pidx].alive || pmgr.players[pidx].health <= 0.0 { return; }
    let ai, ok_ai = bedrock_packets::decode_player_auth_input(body);
    if !ok_ai { return; }
    // Drop duplicate or out-of-order RakNet retransmissions so stale packets never roll
    // back player coordinates or trigger false anticheat speed spikes.
    if s.peers[peer_idx].has_auth_tick && ai.tick > 0 && ai.tick <= s.peers[peer_idx].last_auth_tick {
        return;
    }
    var tick_delta: u64 = 1;
    if s.peers[peer_idx].has_auth_tick && ai.tick > s.peers[peer_idx].last_auth_tick {
        tick_delta = ai.tick - s.peers[peer_idx].last_auth_tick;
    }
    if ai.tick > 0 {
        s.peers[peer_idx].has_auth_tick = true;
        s.peers[peer_idx].last_auth_tick = ai.tick;
    }
    let now_ns = clock_ns();
    // Bedrock PlayerAuthInput.Position.Y is eye height (+1.62); convert to canonical feet Y.
    let feet_y = (ai.y as f64) - 1.62;
    let one: u64 = 1;
    let flag_jump_input = (ai.flags & (one << 3)) != 0 || (ai.flags & (one << 6)) != 0 || (ai.flags & (one << 31)) != 0;
    let flag_sprint_down = (ai.flags & (one << 4)) != 0;
    let flag_sneak = ((ai.flags & (one << 8)) != 0 || (ai.flags & (one << 27)) != 0) && (ai.flags & (one << 28)) == 0;
    let flag_sprint = ((ai.flags & (one << 20)) != 0 || (ai.flags & (one << 25)) != 0) && (ai.flags & (one << 26)) == 0 && !flag_sneak;
    let flag_start_swim = (ai.flags & (one << 29)) != 0;
    let flag_stop_swim = (ai.flags & (one << 30)) != 0;
    let flag_start_jump = (ai.flags & (one << 31)) != 0;
    let flag_handled_tp = (ai.flags & (one << 37)) != 0;
    let flag_missed_swing = (ai.flags & (one << 39)) != 0;
    let flag_fly_toggle = (ai.flags & (one << 42)) != 0 || (ai.flags & (one << 43)) != 0;
    let flag_vert_coll = (ai.flags & (one << 50)) != 0;

    // Reconcile pending server-initiated teleports/setbacks before speed checks so
    // in-flight pre-teleport packets cannot trigger cascading rollbacks.
    var just_acked_tp = false;
    if pmgr.players[pidx].tp_pending {
        let tdx = ai.x - pmgr.players[pidx].tp_x;
        let tdy = feet_y - pmgr.players[pidx].tp_y;
        let tdz = ai.z - pmgr.players[pidx].tp_z;
        let near_tp = (tdx * tdx + tdy * tdy + tdz * tdz) <= 4.0;
        let ac_ex_tp = pmgr.players[pidx].gamemode == 1 || pmgr.players[pidx].gamemode == 3 || pmgr.players[pidx].ac_profile.exempt;
        if flag_handled_tp || near_tp || ac_ex_tp {
            pmgr.players[pidx].tp_pending = false;
            pmgr.players[pidx].last_move_ns = now_ns;
            just_acked_tp = true;
        } else if now_ns < pmgr.players[pidx].tp_grace_until_ns {
            return;
        } else {
            pmgr.players[pidx].tp_grace_until_ns = now_ns + 500000000;
            var sb_re: u8[>..] = [];
            bedrock_packets::encode_move_player_teleport(
                sb_re,
                pmgr.players[pidx].entity_id as! u64,
                pmgr.players[pidx].tp_x as f32,
                (pmgr.players[pidx].tp_y + 1.62) as f32,
                pmgr.players[pidx].tp_z as f32,
                pmgr.players[pidx].pitch,
                pmgr.players[pidx].yaw,
            );
            send_reliable(s, peer_idx, sb_re);
            return;
        }
    }

    let p0 = pmgr.players[pidx];
    let ascending = (feet_y > p0.y + 0.02) || (p0.fall_distance == 0.0 && flag_start_jump);
    let solid_below = is_solid_ground_at(w, ai.x, feet_y, ai.z);
    let on_ground = !ascending && solid_below && (flag_vert_coll || feet_y <= p0.y + 0.02);

    var move_dt = (tick_delta as f64) * 0.05;
    if p0.last_move_ns > 0 && now_ns > p0.last_move_ns {
        let real_dt = ((now_ns - p0.last_move_ns) as f64) / 1000000000.0;
        if real_dt > move_dt { move_dt = real_dt; }
    }
    let ac_exempt = p0.gamemode == 1 || p0.gamemode == 3 || p0.ac_profile.exempt;
    let ac_sprinting = flag_sprint || flag_sprint_down || p0.sprinting;
    let ac_grounded = p0.on_ground && on_ground && !flag_jump_input;
    let ac_mult = player::movement_anticheat_mult(pmgr.players[pidx], w);
    if !just_acked_tp && !anticheat::check_player_move_dt(
        p0.username,
        p0.x,
        p0.y,
        p0.z,
        ai.x,
        feet_y,
        ai.z,
        ai.yaw,
        ai.pitch,
        ac_sprinting,
        ac_grounded,
        ac_exempt,
        move_dt,
        ac_mult,
    ) {
        player::mark_server_teleport(pmgr.players[pidx], p0.x, p0.y, p0.z, 600000000);
        var sb: u8[>..] = [];
        bedrock_packets::encode_move_player_teleport(
            sb,
            p0.entity_id as! u64,
            p0.x as f32,
            (p0.y + 1.62) as f32,
            p0.z as f32,
            p0.pitch,
            p0.yaw,
        );
        send_reliable(s, peer_idx, sb);
        return;
    }
    pmgr.players[pidx].last_move_ns = now_ns;
    let moved = pmgr.players[pidx].x != ai.x
        || pmgr.players[pidx].y != feet_y
        || pmgr.players[pidx].z != ai.z
        || pmgr.players[pidx].yaw != ai.yaw
        || pmgr.players[pidx].pitch != ai.pitch;
    pmgr.players[pidx].yaw = ai.yaw;
    pmgr.players[pidx].pitch = ai.pitch;
    let fdmg = player::update_movement_in_world(pmgr.players[pidx], w, ai.x, feet_y, ai.z, on_ground);
    if fdmg > 0.0 {
        sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, false, true);
        var hurt_ev: u8[>..] = [];
        bedrock_packets::encode_actor_event(hurt_ev, pmgr.players[pidx].entity_id as! u64, 2, 0);
        broadcast_game_packet(s, hurt_ev);
    }
    // Sync sneaking/sprinting/swimming state decoded from PlayerAuthInput flags above.
    var new_swim = pmgr.players[pidx].swimming;
    if flag_start_swim { new_swim = true; } else if flag_stop_swim { new_swim = false; }
    if pmgr.players[pidx].sneaking != flag_sneak || pmgr.players[pidx].sprinting != flag_sprint || pmgr.players[pidx].swimming != new_swim {
        pmgr.players[pidx].sneaking = flag_sneak;
        pmgr.players[pidx].sprinting = flag_sprint;
        pmgr.players[pidx].swimming = new_swim;
        pmgr.players[pidx].meta_dirty = true;
        var ad: u8[>..] = [];
        let p = pmgr.players[pidx];
        bedrock_packets::encode_set_actor_data_player(
            ad,
            p.entity_id as! u64,
            p.air_supply,
            p.breathing,
            p.sneaking,
            p.sprinting,
            p.swimming,
            p.on_fire,
            w.age as! u64,
        );
        broadcast_game_packet_except(s, peer_idx, ad);
    }
    if flag_start_jump {
        hunger::exhaust_jump(pmgr.players[pidx].hunger_state, pmgr.players[pidx].sprinting);
    }
    if flag_missed_swing {
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
    }
    if flag_fly_toggle {
        let gm = pmgr.players[pidx].gamemode;
        if gm != 1 && gm != 3 && !permission::is_op(perms, pmgr.players[pidx].username) {
            send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
        }
    }
    let ncx = world::floor_div16(floor(ai.x as f64) as i32);
    let ncz = world::floor_div16(floor(ai.z as f64) as i32);
    if ncx != s.peers[peer_idx].last_cx || ncz != s.peers[peer_idx].last_cz {
        let old_cx = s.peers[peer_idx].last_cx;
        let old_cz = s.peers[peer_idx].last_cz;
        s.peers[peer_idx].last_cx = ncx;
        s.peers[peer_idx].last_cz = ncz;
        let r = if s.peers[peer_idx].view_dist > 10 { 10 } else { s.peers[peer_idx].view_dist };
        var pub: u8[>..] = [];
        bedrock_packets::encode_network_chunk_publisher_update(pub, ncx * 16 + 8, floor(feet_y) as i32, ncz * 16 + 8, ((r + 2) * 16) as u32);
        send_reliable(s, peer_idx, pub);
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
        var mv: u8[>..] = [];
        bedrock_packets::encode_move_player_tick(mv, pmgr.players[pidx].entity_id as! u64, ai.x, ai.y, ai.z, ai.pitch, ai.yaw, on_ground, w.age as! u64);
        broadcast_game_packet_except(s, peer_idx, mv);
    }
    // Process ServerAuthoritativeBlockBreaking actions from PlayerAuthInput.BlockActions
    for ba in ai.block_actions {
        handle_bedrock_break_action(s, peer_idx, pidx, ba.action, ba.x, ba.y, ba.z, ba.face, w, pmgr, perms, drop_store, containers);
    }
    // Process embedded ItemInteractionData (InputFlagPerformItemInteraction = bit 34)
    if ai.has_item_tx {
        if ai.item_action_type == 2 {
            // UseItemActionBreakBlock
            broadcast_player_swing(s, peer_idx, pmgr, pidx);
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            break_block_bedrock(s, pidx, ai.item_bx, ai.item_by, ai.item_bz, w, pmgr, drop_store, containers);
        } else if ai.item_action_type == 0 {
            // UseItemActionClickBlock -> redstone interact / bucket / double-slab / block placement / food fallback
            handle_bedrock_click_block(s, peer_idx, pidx, ai.item_bx, ai.item_by, ai.item_bz, ai.item_face, ai.item_hotbar_slot, w, pmgr, drop_store, containers);
        } else if ai.item_action_type == 1 {
            // UseItemActionClickAir -> bucket fluid scoop or eating food
            let hslot: i64 = if ai.item_hotbar_slot >= 0 && ai.item_hotbar_slot < 9 { ai.item_hotbar_slot } else { pmgr.players[pidx].selected_slot };
            if !try_use_bedrock_bucket(s, peer_idx, pidx, hslot, false, 0, 0, 0, 1, w, pmgr, drop_store) {
                let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
            }
        }
    }
    // Process embedded ItemStackRequest (InputFlagPerformItemStackRequest = bit 36)
    if ai.stack_req_off >= 0 {
        let req, _, ok_sr = bedrock_packets::decode_single_item_stack_request(body, ai.stack_req_off);
        if ok_sr {
            apply_item_stack_request(s, peer_idx, pidx, req, pmgr, drop_store);
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
    }
}

fn drop_held_bedrock_item(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    let hslot = pmgr.players[pidx].selected_slot;
    if hslot >= 9 { return; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return; }
    var drop_st = held;
    drop_st.count = 1;
    let p = pmgr.players[pidx];
    let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        var spkt: u8[>..] = [];
        let rem = pmgr.players[pidx].inventory[hslot];
        bedrock_packets::encode_inventory_slot(spkt, 0, hslot, rem.item_id, rem.count);
        send_reliable(s, peer_idx, spkt);
    }
}

fn bedrock_internal_slot(cid: u8, slot: u8) -> i64 {
    if cid == bedrock_packets::CONTAINER_HOTBAR
        || cid == bedrock_packets::CONTAINER_INVENTORY
        || cid == bedrock_packets::CONTAINER_COMBINED {
        if slot < 36 { return slot; }
    } else if cid == bedrock_packets::CONTAINER_ARMOR {
        if slot < 4 { return 39 - slot; }
    } else if cid == bedrock_packets::CONTAINER_OFFHAND {
        return player::SLOT_OFFHAND_LEGACY;
    } else if cid == bedrock_packets::CONTAINER_CURSOR {
        return 50;
    }
    return -1;
}

fn get_bedrock_slot(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, islot: i64) -> item::ItemStack {
    if islot == 50 { return s.peers[peer_idx].cursor_item; }
    if islot >= 0 && islot < player::INVENTORY_SIZE { return pmgr.players[pidx].inventory[islot]; }
    return item::empty_stack();
}

fn set_bedrock_slot(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64, islot: i64, st: item::ItemStack) {
    let clean = if st.item_id == 0 || st.count == 0 { item::empty_stack() } else { st };
    if islot == 50 {
        s.peers[peer_idx].cursor_item = clean;
    } else if islot >= 0 && islot < player::INVENTORY_SIZE {
        pmgr.players[pidx].inventory[islot] = clean;
    }
}

fn move_bedrock_stacks(
    s:        Server&,
    peer_idx: i64,
    pmgr:     player::Manager&,
    pidx:     i64,
    src_slot: i64,
    dst_slot: i64,
    req_cnt:  u8,
) {
    if src_slot < 0 || dst_slot < 0 || src_slot == dst_slot || req_cnt == 0 { return; }
    var src = get_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot);
    if item::is_empty(src) { return; }
    let cnt = if req_cnt > src.count { src.count } else { req_cnt };
    var dst = get_bedrock_slot(s, peer_idx, pmgr, pidx, dst_slot);
    if item::is_empty(dst) {
        var moved = src;
        moved.count = cnt;
        set_bedrock_slot(s, peer_idx, pmgr, pidx, dst_slot, moved);
        if cnt == src.count {
            set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, item::empty_stack());
        } else {
            src.count -= cnt;
            set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, src);
        }
        return;
    }
    if dst.item_id == src.item_id {
        let max_st = item::props(src.item_id).max_stack;
        if dst.count < max_st {
            let space = max_st - dst.count;
            let mv = if cnt > space { space } else { cnt };
            dst.count += mv;
            set_bedrock_slot(s, peer_idx, pmgr, pidx, dst_slot, dst);
            if mv == src.count {
                set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, item::empty_stack());
            } else {
                src.count -= mv;
                set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, src);
            }
        }
        return;
    }
    if cnt == src.count {
        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_slot, dst);
        set_bedrock_slot(s, peer_idx, pmgr, pidx, dst_slot, src);
    }
}

fn apply_item_stack_request(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    req:        bedrock_packets::StackRequest,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    var touched_cid:  u8[..16] = [];
    var touched_slot: u8[..16] = [];
    for act in req.actions {
        let src_i = bedrock_internal_slot(act.src.container_id, act.src.slot);
        let dst_i = bedrock_internal_slot(act.dst.container_id, act.dst.slot);
        if act.kind == bedrock_packets::STACK_ACT_TAKE || act.kind == bedrock_packets::STACK_ACT_PLACE {
            move_bedrock_stacks(s, peer_idx, pmgr, pidx, src_i, dst_i, act.count);
            if touched_cid.len < 16 {
                touched_cid.push(act.src.container_id);
                touched_slot.push(act.src.slot);
            }
            if touched_cid.len < 16 {
                touched_cid.push(act.dst.container_id);
                touched_slot.push(act.dst.slot);
            }
        } else if act.kind == bedrock_packets::STACK_ACT_SWAP {
            if src_i >= 0 && dst_i >= 0 && src_i != dst_i {
                let s_st = get_bedrock_slot(s, peer_idx, pmgr, pidx, src_i);
                let d_st = get_bedrock_slot(s, peer_idx, pmgr, pidx, dst_i);
                set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, d_st);
                set_bedrock_slot(s, peer_idx, pmgr, pidx, dst_i, s_st);
            }
            if touched_cid.len < 16 {
                touched_cid.push(act.src.container_id);
                touched_slot.push(act.src.slot);
            }
            if touched_cid.len < 16 {
                touched_cid.push(act.dst.container_id);
                touched_slot.push(act.dst.slot);
            }
        } else if act.kind == bedrock_packets::STACK_ACT_DROP {
            if src_i >= 0 && act.count > 0 {
                var st = get_bedrock_slot(s, peer_idx, pmgr, pidx, src_i);
                if !item::is_empty(st) {
                    let dcnt = if act.count > st.count { st.count } else { act.count };
                    var drop_st = st;
                    drop_st.count = dcnt;
                    let p = pmgr.players[pidx];
                    let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
                    if dcnt >= st.count {
                        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, item::empty_stack());
                    } else {
                        st.count -= dcnt;
                        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, st);
                    }
                }
                if touched_cid.len < 16 {
                    touched_cid.push(act.src.container_id);
                    touched_slot.push(act.src.slot);
                }
            }
        } else if act.kind == bedrock_packets::STACK_ACT_DESTROY || act.kind == bedrock_packets::STACK_ACT_CONSUME {
            if src_i >= 0 && act.count > 0 {
                var st = get_bedrock_slot(s, peer_idx, pmgr, pidx, src_i);
                if !item::is_empty(st) {
                    if act.count >= st.count {
                        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, item::empty_stack());
                    } else {
                        st.count -= act.count;
                        set_bedrock_slot(s, peer_idx, pmgr, pidx, src_i, st);
                    }
                }
                if touched_cid.len < 16 {
                    touched_cid.push(act.src.container_id);
                    touched_slot.push(act.src.slot);
                }
            }
        }
    }
    var rslots: bedrock_packets::StackRespSlot[>..] = [];
    for ti in touched_cid.len {
        let cid = touched_cid[ti];
        let sl = touched_slot[ti];
        let islot = bedrock_internal_slot(cid, sl);
        let st = get_bedrock_slot(s, peer_idx, pmgr, pidx, islot);
        let nid: i32 = if !item::is_empty(st) && islot >= 0 { (islot as i32) + 1 } else { 0 };
        rslots.push(bedrock_packets::StackRespSlot { container_id: cid, slot: sl, count: st.count, stack_net_id: nid });
    }
    var resp: u8[>..] = [];
    bedrock_packets::encode_item_stack_response_ok(resp, req.request_id, rslots);
    send_reliable(s, peer_idx, resp);
}

fn handle_item_stack_request(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    var reqs: bedrock_packets::StackRequest[>..] = [];
    if !bedrock_packets::decode_item_stack_requests(body, reqs) { return; }
    for req in reqs {
        apply_item_stack_request(s, peer_idx, pidx, req, pmgr, drop_store);
    }
    sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
}

fn try_eat_bedrock_food(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    hslot:    i64,
    w:        world::World&,
    pmgr:     player::Manager&,
) -> bool {
    if hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }
    let pr = item::props(held.item_id);
    if pr.food_points <= 0 { return false; }
    let always = item::always_edible(held.item_id);
    if pmgr.players[pidx].gamemode != 1 && !always && pmgr.players[pidx].hunger_state.food >= 20 { return false; }
    hunger::eat(pmgr.players[pidx].hunger_state, pr.food_points, pr.food_saturation);
    if held.item_id == item::id_by_name("golden_apple") || held.item_id == item::id_by_name("enchanted_golden_apple") {
        let _ = player::apply_effect(pmgr.players[pidx], player::EFFECT_REGENERATION, 1, 100);
    }
    if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
        pmgr.players[pidx].inventory[hslot].count--;
        if pmgr.players[pidx].inventory[hslot].count == 0 {
            pmgr.players[pidx].inventory[hslot] = item::empty_stack();
        }
        var spkt: u8[>..] = [];
        let rem = pmgr.players[pidx].inventory[hslot];
        bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, rem.item_id, rem.count);
        send_reliable(s, peer_idx, spkt);
    }
    var attrs: u8[>..] = [];
    let ep = pmgr.players[pidx];
    bedrock_packets::encode_update_attributes(
        attrs,
        ep.entity_id as! u64,
        ep.health,
        ep.max_health,
        ep.hunger_state.food,
        ep.hunger_state.saturation,
        w.age as! u64,
    );
    send_reliable(s, peer_idx, attrs);
    return true;
}

fn drop_bedrock_slot(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    islot:      i64,
    req_cnt:    i32,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if islot < 0 || req_cnt <= 0 { return; }
    var st = get_bedrock_slot(s, peer_idx, pmgr, pidx, islot);
    if item::is_empty(st) { return; }
    let dcnt: u8 = if req_cnt >= st.count { st.count } else { req_cnt as u8 };
    if dcnt == 0 { return; }
    var drop_st = st;
    drop_st.count = dcnt;
    let p = pmgr.players[pidx];
    let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
    if pmgr.players[pidx].gamemode != 1 {
        if dcnt >= st.count {
            set_bedrock_slot(s, peer_idx, pmgr, pidx, islot, item::empty_stack());
        } else {
            st.count -= dcnt;
            set_bedrock_slot(s, peer_idx, pmgr, pidx, islot, st);
        }
        sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
    }
}

fn handle_bedrock_tx_actions(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    tx:         bedrock_packets::InvTx,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    var has_world_throw = false;
    var world_drop_total: i32 = 0;
    for act in tx.actions {
        if act.source_type == bedrock_packets::INV_ACT_SRC_WORLD {
            has_world_throw = true;
            let diff = (act.new_count as i32) - act.old_count;
            if diff > 0 { world_drop_total += diff; }
        }
    }
    if !has_world_throw {
        // Non-drop container transfers (offhand, armor, inventory, cursor via InventoryTransaction)
        var changed = false;
        for act in tx.actions {
            if act.source_type != bedrock_packets::INV_ACT_SRC_CONTAINER || !act.has_window {
                continue;
            }
            var target_slot: i64 = -1;
            if act.window_id == 0 {
                if act.slot >= 0 && act.slot < 36 { target_slot = act.slot; }
            } else if act.window_id == 119 {
                target_slot = player::SLOT_OFFHAND_LEGACY;
            } else if act.window_id == 120 {
                if act.slot >= 0 && act.slot < 4 { target_slot = 39 - act.slot; }
            } else if act.window_id == 124 {
                if act.slot == 0 { target_slot = 50; }
            }
            if target_slot < 0 { continue; }
            var new_stack = item::empty_stack();
            if act.new_count > 0 && act.new_net_id != 0 {
                let jid = blockconv::bedrock_item_to_java(act.new_net_id);
                if jid != 0 {
                    let cnt8: u8 = if act.new_count > 255 { 255 } else { act.new_count as u8 };
                    new_stack = item::ItemStack { item_id: jid, count: cnt8 };
                }
            }
            set_bedrock_slot(s, peer_idx, pmgr, pidx, target_slot, new_stack);
            if target_slot != 50 { changed = true; }
        }
        if changed {
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
        return;
    }

    var handled_from_container = false;
    for act in tx.actions {
        if act.source_type == bedrock_packets::INV_ACT_SRC_CONTAINER
            && (!act.has_window || act.window_id == 0 || act.window_id == 119 || act.window_id == 124) {
            let drop_cnt = (act.old_count as i32) - act.new_count;
            if drop_cnt > 0 {
                var drop_slot: i64 = act.slot;
                if act.has_window && act.window_id == 119 {
                    drop_slot = player::SLOT_OFFHAND_LEGACY;
                } else if act.has_window && act.window_id == 124 {
                    drop_slot = 50;
                }
                drop_bedrock_slot(s, peer_idx, pidx, drop_slot, drop_cnt, pmgr, drop_store);
                handled_from_container = true;
            }
        }
    }
    if handled_from_container { return; }

    for act in tx.actions {
        if act.source_type == bedrock_packets::INV_ACT_SRC_WORLD {
            let drop_cnt = (act.old_count as i32) - act.new_count;
            if drop_cnt > 0 {
                drop_bedrock_slot(s, peer_idx, pidx, act.slot, drop_cnt, pmgr, drop_store);
                return;
            }
        }
    }
    if world_drop_total > 0 {
        drop_bedrock_slot(s, peer_idx, pidx, pmgr.players[pidx].selected_slot, world_drop_total, pmgr, drop_store);
    }
}

fn offset_block_by_face(bx: i32, by: i32, bz: i32, face: i32) -> i32, i32, i32 {
    if face == 0 { return bx, by - 1, bz; }
    if face == 1 { return bx, by + 1, bz; }
    if face == 2 { return bx, by, bz - 1; }
    if face == 3 { return bx, by, bz + 1; }
    if face == 4 { return bx - 1, by, bz; }
    if face == 5 { return bx + 1, by, bz; }
    return bx, by, bz;
}

fn try_use_bedrock_bucket(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    hslot:      i64,
    has_block:  bool,
    bx:         i32,
    by:         i32,
    bz:         i32,
    face:       i32,
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) -> bool {
    if hslot < 0 || hslot >= 9 { return false; }
    let held = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(held) { return false; }
    var iname: u8[>..] = [];
    item::append_name(held.item_id, iname);

    let is_water_b = iname == "minecraft:water_bucket";
    let is_lava_b = iname == "minecraft:lava_bucket";
    let is_empty_b = iname == "minecraft:bucket";
    if !is_water_b && !is_lava_b && !is_empty_b { return false; }

    if is_water_b || is_lava_b {
        if !has_block { return false; }
        let target_blk = world::get_block(w, bx, by, bz);
        var px = bx;
        var py = by;
        var pz = bz;
        if !blocks::is_replaceable(target_blk) {
            let ox, oy, oz = offset_block_by_face(bx, by, bz, face);
            px = ox;
            py = oy;
            pz = oz;
        }
        let existing = world::get_block(w, px, py, pz);
        if !blocks::is_replaceable(existing) && !blocks::is_air_like(existing) {
            emit_block_change(s, px, py, pz, existing);
            return true;
        }
        let place_blk = if is_lava_b { blocks::LAVA } else { blocks::WATER };
        let reach_ok = anticheat::check_player_block_reach(
            pmgr.players[pidx].x,
            pmgr.players[pidx].y,
            pmgr.players[pidx].z,
            px,
            py,
            pz,
            pmgr.players[pidx].gamemode == 1,
            pmgr.players[pidx].ac_profile,
        );
        if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, px, py, pz, place_blk) {
            emit_block_change(s, px, py, pz, existing);
            return true;
        }
        world::set_block(w, px, py, pz, place_blk);
        emit_block_change(s, px, py, pz, place_blk);
        var psnd: u8[>..] = [];
        let sname: const u8[:] = if is_lava_b { "bucket.empty_lava" } else { "bucket.empty_water" };
        bedrock_packets::encode_play_sound(psnd, sname, px + 0.5, py + 0.5, pz + 0.5, 1.0, 1.0);
        send_reliable(s, peer_idx, psnd);
        var sw: u8[>..] = [];
        bedrock_packets::encode_animate(sw, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
        broadcast_game_packet(s, sw);
        if pmgr.players[pidx].gamemode != 1 {
            let empty_id = item::id_by_name("minecraft:bucket");
            pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: empty_id, count: 1 };
            var spkt: u8[>..] = [];
            bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, empty_id, 1);
            send_reliable(s, peer_idx, spkt);
        }
        return true;
    }

    // Empty bucket: scoop water or lava source via eye raycast or clicked cell.
    let p = pmgr.players[pidx];
    let eye_off = if p.swimming { 0.4 } else if p.sneaking { 1.27 } else { 1.62 };
    var fx, fy, fz, fblk, found = fluid::raycast_source(w, p.x, p.y + eye_off, p.z, p.yaw, p.pitch, 5.0);
    if !found && has_block {
        let cb = world::get_block(w, bx, by, bz);
        if cb == blocks::WATER || cb == blocks::LAVA {
            fx = bx; fy = by; fz = bz; fblk = cb; found = true;
        } else {
            let ox, oy, oz = offset_block_by_face(bx, by, bz, face);
            let ab = world::get_block(w, ox, oy, oz);
            if ab == blocks::WATER || ab == blocks::LAVA {
                fx = ox; fy = oy; fz = oz; fblk = ab; found = true;
            }
        }
    }
    if !found { return false; }
    let reach_ok = anticheat::check_player_block_reach(
        p.x, p.y, p.z, fx, fy, fz, p.gamemode == 1, pmgr.players[pidx].ac_profile,
    );
    if !reach_ok || !plugin::emit_block(plugin::EventKind.BlockBreak, p.username, fx, fy, fz, fblk) {
        emit_block_change(s, fx, fy, fz, fblk);
        return true;
    }
    world::set_block(w, fx, fy, fz, blocks::AIR);
    emit_block_change(s, fx, fy, fz, blocks::AIR);
    var fsnd: u8[>..] = [];
    let fsname: const u8[:] = if fblk == blocks::LAVA { "bucket.fill_lava" } else { "bucket.fill_water" };
    bedrock_packets::encode_play_sound(fsnd, fsname, fx + 0.5, fy + 0.5, fz + 0.5, 1.0, 1.0);
    send_reliable(s, peer_idx, fsnd);
    var sw2: u8[>..] = [];
    bedrock_packets::encode_animate(sw2, bedrock_packets::ANIMATE_SWING_ARM, p.entity_id as! u64, "build");
    broadcast_game_packet(s, sw2);
    if pmgr.players[pidx].gamemode != 1 {
        let filled_id = item::id_by_name(if fblk == blocks::LAVA { "minecraft:lava_bucket" } else { "minecraft:water_bucket" });
        if pmgr.players[pidx].inventory[hslot].count <= 1 {
            pmgr.players[pidx].inventory[hslot] = item::ItemStack { item_id: filled_id, count: 1 };
            var spkt: u8[>..] = [];
            bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, filled_id, 1);
            send_reliable(s, peer_idx, spkt);
        } else {
            pmgr.players[pidx].inventory[hslot].count--;
            let filled_st = item::ItemStack { item_id: filled_id, count: 1 };
            if !player::give_item(pmgr.players[pidx], filled_st) {
                let _ = drops::spawn(drop_store, p.x, p.y + 0.5, p.z, filled_st);
            }
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
    }
    return true;
}

fn handle_bedrock_click_block(
    s:           Server&,
    peer_idx:    i64,
    pidx:        i64,
    bx:          i32,
    by:          i32,
    bz:          i32,
    face:        i32,
    hotbar_slot: i32,
    w:           world::World&,
    pmgr:        player::Manager&,
    drop_store:  drops::Store&,
    containers:  container::Store&,
) {
    // Open containers (chest / furnace) when not sneaking
    let target_blk = world::get_block(w, bx, by, bz);
    if !pmgr.players[pidx].sneaking {
        if target_blk == blocks::CHEST {
            let _ = container::ensure_chest(containers, bx, by, bz);
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 1, 0, bx, by, bz, -1);
            send_reliable(s, peer_idx, cop);
            return;
        }
        if target_blk == blocks::FURNACE || target_blk == blocks::FURNACE_LIT {
            let _ = container::ensure_furnace(containers, bx, by, bz);
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 2, 2, bx, by, bz, -1);
            send_reliable(s, peer_idx, cop);
            return;
        }
        if player::is_bed_block(target_blk) {
            let tod = w.daytime % world::DAY_LENGTH_TICKS;
            let is_night = (tod >= 12541 && tod <= 23458) || w.weather_state.phase == weather::Phase.Thunder;
            let _ = player::start_sleep(pmgr.players[pidx], bx, by, bz, target_blk, is_night);
            var sp_msg: u8[>..] = [];
            bedrock_packets::encode_text(sp_msg, 0, "", "Respawn point set");
            send_reliable(s, peer_idx, sp_msg);
            return;
        }
    }
    // Interact with redstone/doors/levers when not sneaking (matches Java play_world.goose & Go handler_packets.go)
    if !pmgr.players[pidx].sneaking && redstone::interact_block(w, bx, by, bz) {
        let new_st = world::get_block(w, bx, by, bz);
        emit_block_change(s, bx, by, bz, new_st);
        trigger_redstone_and_tnt(s, w, pmgr, bx, by, bz);
        return;
    }
    let hslot: i64 = if hotbar_slot >= 0 && hotbar_slot < 9 { hotbar_slot } else { pmgr.players[pidx].selected_slot };
    if try_use_bedrock_bucket(s, peer_idx, pidx, hslot, true, bx, by, bz, face, w, pmgr, drop_store) {
        return;
    }
    let held = pmgr.players[pidx].inventory[hslot];
    let base_place = if !item::is_empty(held) { item::props(held.item_id).places_block } else { blocks::AIR };
    if base_place != blocks::AIR {
        var bname: u8[>..] = [];
        blocks::append_name(base_place, bname);
        // 1. Try double-slab merge on clicked block first
        let merged = blocks::try_merge_double_slab(target_blk, bname, face, 0.5);
        if merged >= 0 {
            if !player::can_place_block_at(pmgr, bx, by, bz, merged as u16) {
                resync_block_to_peer(s, peer_idx, w, bx, by, bz);
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            world::set_block(w, bx, by, bz, merged as u16);
            emit_block_change(s, bx, by, bz, merged as u16);
            var psnd_m: u8[>..] = [];
            bedrock_packets::encode_play_sound(psnd_m, bedrock_packets::place_sound_for_block(bname), bx + 0.5, by + 0.5, bz + 0.5, 1.0, 0.79);
            send_reliable(s, peer_idx, psnd_m);
            var sw_m: u8[>..] = [];
            bedrock_packets::encode_animate(sw_m, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
            broadcast_game_packet(s, sw_m);
            if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
            }
            return;
        }
        // 2. Resolve target cell (replace clicked block if replaceable, else offset by face)
        var px = bx;
        var py = by;
        var pz = bz;
        if !blocks::is_replaceable(target_blk) {
            if face == 0 { py--; }
            else if face == 1 { py++; }
            else if face == 2 { pz--; }
            else if face == 3 { pz++; }
            else if face == 4 { px--; }
            else if face == 5 { px++; }
        }
        let existing = world::get_block(w, px, py, pz);
        if blocks::is_replaceable(existing) {
            let resolved = blocks::resolve_placement_state(
                bname,
                pmgr.players[pidx].yaw,
                pmgr.players[pidx].pitch,
                face,
                0.5,
                0.5,
                0.5,
            );
            let place_id = if resolved != blocks::AIR { resolved } else { base_place };
            let place_reach_ok = anticheat::check_player_block_reach(
                pmgr.players[pidx].x,
                pmgr.players[pidx].y,
                pmgr.players[pidx].z,
                px,
                py,
                pz,
                pmgr.players[pidx].gamemode == 1,
                pmgr.players[pidx].ac_profile,
            );
            if !place_reach_ok
                || !player::can_place_block_at(pmgr, px, py, pz, place_id)
                || !plugin::emit_block(plugin::EventKind.BlockPlace, pmgr.players[pidx].username, px, py, pz, place_id) {
                resync_block_to_peer(s, peer_idx, w, px, py, pz);
                resync_hotbar_slot_to_peer(s, peer_idx, pmgr, pidx, hslot);
                return;
            }
            world::set_block(w, px, py, pz, place_id);
            emit_block_change(s, px, py, pz, place_id);
            // Guaranteed place-sound + local/foreign arm swing (mirrors Go handler_packets.go)
            var psnd: u8[>..] = [];
            bedrock_packets::encode_play_sound(
                psnd,
                bedrock_packets::place_sound_for_block(bname),
                px + 0.5,
                py + 0.5,
                pz + 0.5,
                1.0,
                0.79,
            );
            send_reliable(s, peer_idx, psnd);
            var sw_pkt: u8[>..] = [];
            bedrock_packets::encode_animate(sw_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "build");
            broadcast_game_packet(s, sw_pkt);
            if redstone::is_redstone_block(place_id) {
                trigger_redstone_and_tnt(s, w, pmgr, px, py, pz);
            }
            if pmgr.players[pidx].gamemode != 1 && pmgr.players[pidx].inventory[hslot].count > 0 {
                pmgr.players[pidx].inventory[hslot].count--;
                if pmgr.players[pidx].inventory[hslot].count == 0 {
                    pmgr.players[pidx].inventory[hslot] = item::empty_stack();
                }
                var spkt: u8[>..] = [];
                let rem = pmgr.players[pidx].inventory[hslot];
                bedrock_packets::encode_inventory_slot(spkt, 0, hslot as! u32, rem.item_id, rem.count);
                send_reliable(s, peer_idx, spkt);
            }
        } else {
            emit_block_change(s, px, py, pz, existing);
        }
    } else {
        let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
    }
}

fn handle_inventory_transaction(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let tx, ok_tx = bedrock_packets::decode_inventory_transaction(body);
    if !ok_tx { return; }
    if tx.tx_type == 0 || tx.tx_type == 1 {
        handle_bedrock_tx_actions(s, peer_idx, pidx, tx, pmgr, drop_store);
        return;
    }
    if tx.tx_type == 4 {
        let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { pmgr.players[pidx].selected_slot };
        let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
        return;
    }
    if tx.tx_type == 2 {
        if tx.action_type == 2 {
            // Break block (legacy InventoryTransaction path)
            break_block_bedrock(s, pidx, tx.bx, tx.by, tx.bz, w, pmgr, drop_store, containers);
        } else if tx.action_type == 0 {
            handle_bedrock_click_block(s, peer_idx, pidx, tx.bx, tx.by, tx.bz, tx.face, tx.hotbar_slot, w, pmgr, drop_store, containers);
        } else if tx.action_type == 1 {
            // UseItemActionClickAir: bucket scoop or consume held food item
            let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { pmgr.players[pidx].selected_slot };
            if !try_use_bedrock_bucket(s, peer_idx, pidx, hslot, false, 0, 0, 0, 1, w, pmgr, drop_store) {
                let _ = try_eat_bedrock_food(s, peer_idx, pidx, hslot, w, pmgr);
            }
        }
    } else if tx.tx_type == 3 && tx.action_type == 1 {
        // Attack mob or player
        let p_atk = pmgr.players[pidx];
        if p_atk.health <= 0.0 || p_atk.gamemode == 3 { return; }
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        let hslot: i64 = if tx.hotbar_slot >= 0 && tx.hotbar_slot < 9 { tx.hotbar_slot } else { p_atk.selected_slot };
        let held = p_atk.inventory[hslot];
        let held_id = if !item::is_empty(held) { held.item_id } else { item::ITEM_AIR };
        let base_dmg = combat::weapon_damage(held_id);
        let is_crit = combat::is_critical_hit(p_atk.fall_distance > 0.0, p_atk.on_ground, p_atk.sprinting, false);
        let final_dmg = if is_crit { combat::critical(base_dmg) } else { base_dmg };
        let kb = combat::knockback_vector(p_atk.yaw, p_atk.sprinting, 0);
        let target_id = tx.target_runtime as i32;
        let midx = mob::find_by_entity_id(mobs, target_id);
        let atk_exempt = p_atk.gamemode == 1 || p_atk.ac_profile.exempt;
        if midx >= 0 {
            let m = mobs.mobs[midx];
            if !anticheat::check_player_attack(p_atk.username, p_atk.x, p_atk.y, p_atk.z, p_atk.yaw, p_atk.pitch, m.x, m.y + 0.9, m.z, atk_exempt) {
                return;
            }
            if !plugin::emit_attack(p_atk.username, "mob", final_dmg as f32) {
                return;
            }
            if pmgr.players[pidx].gamemode != 1 {
                hunger::exhaust_attack(pmgr.players[pidx].hunger_state);
            }
            if pmgr.players[pidx].sprinting {
                pmgr.players[pidx].sprinting = false;
                pmgr.players[pidx].meta_dirty = true;
            }
            let _, dealt, killed = mob::damage_mob_by_attacker(mobs, midx, p_atk.entity_id, final_dmg as f32, kb.x, kb.z);
            if dealt {
                var hurt: u8[>..] = [];
                bedrock_packets::encode_actor_event(hurt, target_id as! u64, 2, 0);
                broadcast_game_packet(s, hurt);
                if is_crit {
                    var crit_pkt: u8[>..] = [];
                    bedrock_packets::encode_animate(crit_pkt, 4, target_id as! u64, "");
                    broadcast_game_packet(s, crit_pkt);
                }
                if killed {
                    var mdrops: item::ItemStack[>..] = [];
                    let xp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[midx].kind), w.rng_state, mdrops);
                    for ds in mdrops {
                        if !item::is_empty(ds) {
                            let _ = drops::spawn(drop_store, mobs.mobs[midx].x, mobs.mobs[midx].y + 0.5, mobs.mobs[midx].z, ds);
                        }
                    }
                    if xp > 0 {
                        pmgr.players[pidx].xp_state = experience::add_points(pmgr.players[pidx].xp_state, xp);
                    }
                }
                if combat::is_sword_item(held_id) {
                    let sw_dmg = combat::sweep_damage(base_dmg);
                    if sw_dmg > 0.0 {
                        let cx = m.x;
                        let cy = m.y;
                        let cz = m.z;
                        for si in mobs.mobs.len {
                            if si == midx || !mobs.mobs[si].alive { continue; }
                            let dy = mobs.mobs[si].y - cy;
                            if dy > 1.0 || dy < -1.0 { continue; }
                            let sdx = mobs.mobs[si].x - cx;
                            let sdz = mobs.mobs[si].z - cz;
                            if sdx * sdx + sdz * sdz > 1.0 { continue; }
                            let _, sdealt, skilled = mob::damage_mob_by_attacker(mobs, si, p_atk.entity_id, sw_dmg as f32, 0.0, 0.0);
                            if sdealt {
                                var shurt: u8[>..] = [];
                                bedrock_packets::encode_actor_event(shurt, mobs.mobs[si].entity_id as! u64, 2, 0);
                                broadcast_game_packet(s, shurt);
                                if skilled {
                                    var sdrops: item::ItemStack[>..] = [];
                                    let sxp = loot::eval_mob_loot_all(mob::kind_to_id(mobs.mobs[si].kind), w.rng_state, sdrops);
                                    for ds in sdrops {
                                        if !item::is_empty(ds) {
                                            let _ = drops::spawn(drop_store, mobs.mobs[si].x, mobs.mobs[si].y + 0.5, mobs.mobs[si].z, ds);
                                        }
                                    }
                                    if sxp > 0 {
                                        pmgr.players[pidx].xp_state = experience::add_points(pmgr.players[pidx].xp_state, sxp);
                                    }
                                }
                            }
                        }
                    }
                }
            }
        } else {
            for ti in pmgr.players.len {
                if ti != pidx && pmgr.players[ti].online && pmgr.players[ti].entity_id == target_id {
                    let vt = pmgr.players[ti];
                    if !anticheat::check_player_attack(p_atk.username, p_atk.x, p_atk.y, p_atk.z, p_atk.yaw, p_atk.pitch, vt.x, vt.y + 1.0, vt.z, atk_exempt) {
                        break;
                    }
                    if !plugin::emit_attack(p_atk.username, vt.username, final_dmg as f32) {
                        break;
                    }
                    if pmgr.players[pidx].gamemode != 1 {
                        hunger::exhaust_attack(pmgr.players[pidx].hunger_state);
                    }
                    if pmgr.players[pidx].sprinting {
                        pmgr.players[pidx].sprinting = false;
                        pmgr.players[pidx].meta_dirty = true;
                    }
                    player::record_damage_cause(pmgr.players[ti], "player", p_atk.username);
                    let dealt, _ = player::apply_melee_damage(pmgr.players[ti], base_dmg, is_crit, held_id);
                    if dealt > 0.0 {
                        pmgr.players[ti].pending_kb = true;
                        pmgr.players[ti].pending_kb_x = kb.x;
                        pmgr.players[ti].pending_kb_y = kb.y;
                        pmgr.players[ti].pending_kb_z = kb.z;
                        pmgr.players[ti].pending_hurt = true;
                        pmgr.players[ti].pending_hurt_yaw = pmgr.players[pidx].yaw;
                        if is_crit { pmgr.players[ti].pending_crit = true; }
                    }
                    break;
                }
            }
        }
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
    let sx, sy, sz = world::find_safe_spawn(w);
    player::respawn_at_spawn_or_bed(pmgr.players[pidx], sx + 0.5, sy, sz + 0.5);
    let rx = pmgr.players[pidx].x;
    let ry = pmgr.players[pidx].y;
    let rz = pmgr.players[pidx].z;
    s.peers[peer_idx].has_auth_tick = false;
    s.peers[peer_idx].last_auth_tick = 0;
    let ncx = world::floor_div16(floor(rx) as i32);
    let ncz = world::floor_div16(floor(rz) as i32);
    s.peers[peer_idx].last_cx = ncx;
    s.peers[peer_idx].last_cz = ncz;
    let r = if s.peers[peer_idx].view_dist > 10 { 10 } else { s.peers[peer_idx].view_dist };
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
    let eid = pmgr.players[pidx].entity_id as! u64;
    var rsp: u8[>..] = [];
    bedrock_packets::encode_respawn(rsp, rx as f32, (ry + 1.62) as f32, rz as f32, bedrock_packets::RESPAWN_READY, eid);
    send_reliable(s, peer_idx, rsp);
    var tp: u8[>..] = [];
    bedrock_packets::encode_move_player_teleport(tp, eid, rx as f32, (ry + 1.62) as f32, rz as f32, 0.0, 0.0);
    send_reliable(s, peer_idx, tp);
    send_player_motion(s, pmgr.players[pidx].entity_id, 0.0, 0.0, 0.0, w.age as! u64);
    sync_player_vitals(s, pmgr.players[pidx], w.age as! u64, true, true);
    send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
    sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
}

fn handle_single_game_packet(
    s:          Server&,
    peer_idx:   i64,
    pk_id:      i32,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    if pk_id == bedrock_packets::PK_REQUEST_NETWORK_SETTINGS {
        handle_request_network_settings(s, peer_idx, body);
    } else if pk_id == bedrock_packets::PK_LOGIN {
        handle_login(s, peer_idx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_CLIENT_TO_SERVER_HANDSHAKE || pk_id == bedrock_packets::PK_CLIENT_CACHE_STATUS {
        // Accepted cleanly
    } else if pk_id == bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP {
        handle_resource_pack_client_resp(s, peer_idx, body, w, pmgr);
    } else if pk_id == bedrock_packets::PK_RESOURCE_PACK_CHUNK_REQUEST {
        handle_resource_pack_chunk_request(s, peer_idx, body);
    } else if pk_id == bedrock_packets::PK_SUB_CHUNK_REQUEST {
        handle_sub_chunk_request(s, peer_idx, body, w);
    } else if pk_id == bedrock_packets::PK_REQUEST_CHUNK_RADIUS {
        handle_request_chunk_radius(s, peer_idx, body, w, pmgr, perms, drop_store, mobs);
    } else if pk_id == bedrock_packets::PK_SET_LOCAL_PLAYER_INIT {
        logging::info("bedrock", "Bedrock client finished spawn initialization");
    } else if pk_id == bedrock_packets::PK_PLAYER_AUTH_INPUT {
        handle_player_auth_input(s, peer_idx, body, w, pmgr, perms, drop_store, containers);
    } else if pk_id == bedrock_packets::PK_TEXT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len || body.len < 3 { return; }
        let msg, ok_m = bedrock_packets::decode_text(body);
        if ok_m && msg.len > 0 {
            if !plugin::emit_message(plugin::EventKind.Chat, pmgr.players[pidx].username, msg) { return; }
            var line: u8[>..] = [];
            format(line, "<", pmgr.players[pidx].username, "> ", msg);
            logging::info("chat", line);
            var txt: u8[>..] = [];
            bedrock_packets::encode_text(txt, 0, "", line);
            broadcast_game_packet(s, txt);
            if s.pending_chats.len < 16 {
                var relay = BedrockChatRelay {};
                let n = if line.len < 160 { line.len } else { 160 };
                for i in n { relay.text.push(line[i]); }
                s.pending_chats.push(relay);
            }
        }
    } else if pk_id == bedrock_packets::PK_COMMAND_REQUEST {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let cmd_str, ok_c = bedrock_packets::decode_command_request(body);
        if ok_c && cmd_str.len > 0 {
            if !plugin::emit_message(plugin::EventKind.PlayerCommand, pmgr.players[pidx].username, cmd_str) { return; }
            let res = command::dispatch(pmgr.players[pidx].username, false, cmd_str, w, pmgr, perms);
            if res.output.len > 0 {
                var txt: u8[>..] = [];
                bedrock_packets::encode_text(txt, 5, "", res.output);
                send_reliable(s, peer_idx, txt);
            }
            if res.ok {
                match res.action {
                    SetGamemode => {
                        let gm = pmgr.players[pidx].gamemode;
                        var gt: u8[>..] = [];
                        bedrock_packets::encode_set_player_game_type(gt, gm);
                        send_reliable(s, peer_idx, gt);
                        var ab: u8[>..] = [];
                        bedrock_packets::encode_update_abilities(ab, pmgr.players[pidx].entity_id, gm, permission::is_op(perms, pmgr.players[pidx].username));
                        send_reliable(s, peer_idx, ab);
                    },
                    Teleport => {
                        player::mark_server_teleport(pmgr.players[pidx], res.fx, res.fy, res.fz, 1000000000);
                        var tp: u8[>..] = [];
                        bedrock_packets::encode_move_player_teleport(
                            tp,
                            pmgr.players[pidx].entity_id as! u64,
                            res.fx as f32,
                            (res.fy + 1.62) as f32,
                            res.fz as f32,
                            pmgr.players[pidx].pitch,
                            pmgr.players[pidx].yaw,
                        );
                        send_reliable(s, peer_idx, tp);
                    },
                    SetTime => {
                        var tm: u8[>..] = [];
                        bedrock_packets::encode_set_time(tm, w.daytime as i32);
                        broadcast_game_packet(s, tm);
                    },
                    SetWeather => {
                        w.weather_changed = true;
                    },
                    SetBlock => {
                        emit_block_change(s, res.x1, res.y1, res.z1, res.block_id);
                    },
                    FillRegion => {
                        var bz = res.z1;
                        while bz <= res.z2 {
                            var by = res.y1;
                            while by <= res.y2 {
                                var bx = res.x1;
                                while bx <= res.x2 {
                                    emit_block_change(s, bx, by, bz, res.block_id);
                                    bx++;
                                }
                                by++;
                            }
                            bz++;
                        }
                    },
                    GiveItem => {
                        sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
                    },
                    SummonMob => {
                        let _ = mob::spawn_by_name(mobs, res.target_name, res.fx, res.fy, res.fz);
                    },
                    BroadcastChat => {
                        var bc: u8[>..] = [];
                        bedrock_packets::encode_text(bc, 0, "", res.extra_text);
                        broadcast_game_packet(s, bc);
                        if s.pending_chats.len < 16 {
                            var relay = BedrockChatRelay {};
                            let n = if res.extra_text.len < 160 { res.extra_text.len } else { 160 };
                            for i in n { relay.text.push(res.extra_text[i]); }
                            s.pending_chats.push(relay);
                        }
                    },
                    PrivateMessage => {
                        let tidx = player::find_by_name(pmgr, res.target_name);
                        if tidx >= 0 && pmgr.players[tidx].online {
                            let tp = pmgr.players[tidx];
                            match tp.edition {
                                Bedrock => {
                                    var pm_pkt: u8[>..] = [];
                                    bedrock_packets::encode_text(pm_pkt, 0, "", res.extra_text);
                                    for i in s.peers.len {
                                        if s.peers[i].active && s.peers[i].player_idx == tidx {
                                            send_reliable(s, i, pm_pkt);
                                            break;
                                        }
                                    }
                                },
                                Java => {
                                    if s.pending_chats.len < 16 {
                                        var relay = BedrockChatRelay { target_entity_id: tp.entity_id };
                                        let n = if res.extra_text.len < 160 { res.extra_text.len } else { 160 };
                                        for i in n { relay.text.push(res.extra_text[i]); }
                                        s.pending_chats.push(relay);
                                    }
                                },
                            }
                        }
                    },
                    KickPlayer => {
                        let _ = kick_player(s, pmgr, res.target_name, res.extra_text);
                    },
                    _ => {},
                }
            }
            if res.request_stop {
                net::request_stop();
            }
        }
    } else if pk_id == bedrock_packets::PK_INVENTORY_TRANSACTION {
        handle_inventory_transaction(s, peer_idx, body, w, pmgr, drop_store, mobs, containers);
    } else if pk_id == bedrock_packets::PK_INTERACT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let act, ok_i = bedrock_packets::decode_interact_action(body);
        if ok_i && act == bedrock_packets::INTERACT_OPEN_INVENTORY && !s.peers[peer_idx].inv_opened {
            s.peers[peer_idx].inv_opened = true;
            let p = pmgr.players[pidx];
            var cop: u8[>..] = [];
            bedrock_packets::encode_container_open(cop, 0, 0xFF, floor(p.x) as i32, floor(p.y) as i32, floor(p.z) as i32, -1);
            send_reliable(s, peer_idx, cop);
        }
    } else if pk_id == bedrock_packets::PK_CONTAINER_CLOSE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let wid, ctype, ok_cc = bedrock_packets::decode_container_close(body);
        if ok_cc {
            s.peers[peer_idx].inv_opened = false;
            if !item::is_empty(s.peers[peer_idx].cursor_item) {
                let cur = s.peers[peer_idx].cursor_item;
                s.peers[peer_idx].cursor_item = item::empty_stack();
                let added = player::give_item(pmgr.players[pidx], cur);
                if !added {
                    let p = pmgr.players[pidx];
                    let _ = drops::spawn(drop_store, p.x, p.y + 1.3, p.z, cur);
                }
            }
            var ccl: u8[>..] = [];
            bedrock_packets::encode_container_close(ccl, wid, ctype, false);
            send_reliable(s, peer_idx, ccl);
            sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        }
    } else if pk_id == bedrock_packets::PK_ITEM_STACK_REQUEST {
        handle_item_stack_request(s, peer_idx, body, pmgr, drop_store);
    } else if pk_id == bedrock_packets::PK_MOB_EQUIPMENT {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let hslot, wid, ok_me = bedrock_packets::decode_mob_equipment_slot(body);
        if ok_me && wid == 0 && hslot < 9 {
            pmgr.players[pidx].selected_slot = hslot;
            let st = pmgr.players[pidx].inventory[hslot];
            var eq_pkt: u8[>..] = [];
            bedrock_packets::encode_mob_equipment(eq_pkt, pmgr.players[pidx].entity_id as! u64, st.item_id, st.count, hslot, hslot, 0);
            broadcast_game_packet_except(s, peer_idx, eq_pkt);
        }
    } else if pk_id == bedrock_packets::PK_ANIMATE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let act, ok_an = bedrock_packets::decode_animate_action(body);
        if ok_an && act == bedrock_packets::ANIMATE_SWING_ARM {
            pmgr.players[pidx].pending_swing = true;
            var an_pkt: u8[>..] = [];
            bedrock_packets::encode_animate(an_pkt, bedrock_packets::ANIMATE_SWING_ARM, pmgr.players[pidx].entity_id as! u64, "attack");
            broadcast_game_packet_except(s, peer_idx, an_pkt);
        }
    } else if pk_id == bedrock_packets::PK_PLAYER_ACTION {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let act, bx, by, bz, ok_pa = bedrock_packets::decode_player_action(body);
        if !ok_pa { return; }
        if act == bedrock_packets::PLAYER_ACTION_RESPAWN {
            handle_bedrock_respawn(s, peer_idx, pidx, w, pmgr, perms);
        } else if act == bedrock_packets::PLAYER_ACTION_START_SNEAK || act == bedrock_packets::PLAYER_ACTION_STOP_SNEAK
            || act == bedrock_packets::PLAYER_ACTION_START_SPRINT || act == bedrock_packets::PLAYER_ACTION_STOP_SPRINT
            || act == bedrock_packets::PLAYER_ACTION_START_SWIM || act == bedrock_packets::PLAYER_ACTION_STOP_SWIM {
            if act == bedrock_packets::PLAYER_ACTION_START_SNEAK { pmgr.players[pidx].sneaking = true; }
            else if act == bedrock_packets::PLAYER_ACTION_STOP_SNEAK { pmgr.players[pidx].sneaking = false; }
            else if act == bedrock_packets::PLAYER_ACTION_START_SPRINT { pmgr.players[pidx].sprinting = true; }
            else if act == bedrock_packets::PLAYER_ACTION_STOP_SPRINT { pmgr.players[pidx].sprinting = false; }
            else if act == bedrock_packets::PLAYER_ACTION_START_SWIM { pmgr.players[pidx].swimming = true; }
            else if act == bedrock_packets::PLAYER_ACTION_STOP_SWIM { pmgr.players[pidx].swimming = false; }
            pmgr.players[pidx].meta_dirty = true;
            let p = pmgr.players[pidx];
            var ad: u8[>..] = [];
            bedrock_packets::encode_set_actor_data_player(ad, p.entity_id as! u64, p.air_supply, p.breathing, p.sneaking, p.sprinting, p.swimming, p.on_fire, w.age as! u64);
            broadcast_game_packet_except(s, peer_idx, ad);
        } else {
            handle_bedrock_break_action(s, peer_idx, pidx, act, bx, by, bz, 1, w, pmgr, perms, drop_store, containers);
        }
    } else if pk_id == bedrock_packets::PK_REQUEST_ABILITY || pk_id == bedrock_packets::PK_SET_PLAYER_GAME_TYPE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        if !permission::is_op(perms, pmgr.players[pidx].username) {
            send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
        }
    } else if pk_id == bedrock_packets::PK_SET_DEFAULT_GAME_TYPE {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
    } else if pk_id == bedrock_packets::PK_PLAYER_SKIN {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        var rgba: u8[>..] = [];
        let sw, sh, slim, ok_sk = bedrock_packets::decode_player_skin(body, rgba);
        if ok_sk && sw > 0 && sh > 0 && rgba.len > 0 {
            pmgr.players[pidx].skin_rgba.clear();
            for b in rgba { pmgr.players[pidx].skin_rgba.push(b); }
            pmgr.players[pidx].skin_width = sw;
            pmgr.players[pidx].skin_height = sh;
            pmgr.players[pidx].skin_slim = slim;
            pmgr.players[pidx].skin_java_pending = true;
            var spkt: u8[>..] = [];
            bedrock_packets::encode_player_skin(
                spkt,
                pmgr.players[pidx].uuid,
                pmgr.players[pidx].entity_id,
                rgba,
                sw,
                sh,
                slim,
            );
            broadcast_game_packet_except(s, peer_idx, spkt);
        }
    } else if pk_id == bedrock_packets::PK_RESPAWN {
        let pidx = s.peers[peer_idx].player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        if body.len >= 13 && body[12] == bedrock_packets::RESPAWN_SEARCHING {
            let p_r = pmgr.players[pidx];
            var rx: f64 = 0.0;
            var ry: f64 = 64.0;
            var rz: f64 = 0.0;
            if p_r.has_respawn_point {
                rx = p_r.respawn_x;
                ry = p_r.respawn_y;
                rz = p_r.respawn_z;
            } else {
                let sx, sy, sz = world::find_safe_spawn(w);
                rx = sx + 0.5;
                ry = sy;
                rz = sz + 0.5;
            }
            let ncx = world::floor_div16(floor(rx) as i32);
            let ncz = world::floor_div16(floor(rz) as i32);
            enqueue_peer_chunk(s, peer_idx, ncx, ncz);
            pump_peer_chunks(s, peer_idx, w, 4);
            var rsp: u8[>..] = [];
            bedrock_packets::encode_respawn(rsp, rx as f32, (ry + 1.62) as f32, rz as f32, bedrock_packets::RESPAWN_READY, pmgr.players[pidx].entity_id as! u64);
            send_reliable(s, peer_idx, rsp);
        } else if body.len >= 13 && body[12] == bedrock_packets::RESPAWN_CLIENT_READY {
            handle_bedrock_respawn(s, peer_idx, pidx, w, pmgr, perms);
        }
    } else if pk_id == bedrock_packets::PK_PACKET_VIOLATION_WARNING {
        let vtype, n1, ok1 = codec::read_zigzag32(body, 0);
        let sev, n2, ok2 = codec::read_zigzag32(body, n1);
        let bad_id, n3, ok3 = codec::read_zigzag32(body, n1 + n2);
        let vmsg, _, ok4 = codec::read_string(body, n1 + n2 + n3, 256);
        var vlog: u8[>..] = [];
        if ok1 && ok2 && ok3 && ok4 {
            format(vlog, "Packet violation: type=", vtype, " severity=", sev, " packet_id=", bad_id, " msg=", vmsg);
        } else {
            format(vlog, "Packet violation warning received (len=", body.len, ")");
        }
        logging::warn("bedrock", vlog);
    } else if pk_id >= bedrock_packets::PK_MATCHMAKING_STATE && pk_id <= bedrock_packets::PK_SB_REGISTER_AUDIO_CONTENT {
        // Optional Bedrock 26.66 (Protocol 2225) packets (353..360): ignore gracefully without disconnect.
    } else if !s.peers[peer_idx].spawned {
        var ulog: u8[>..] = [];
        format(ulog, "Unhandled pre-spawn Bedrock packet id=", pk_id, " len=", body.len);
        logging::debug("bedrock", ulog);
    }
}

fn handle_game_packet(
    s:          Server&,
    peer_idx:   i64,
    batch:      const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    perms:      permission::Engine&,
    drop_store: drops::Store&,
    mobs:       mob::Store&,
    containers: container::Store&,
) {
    var inner: u8[>..] = [];
    if !bedrock_packets::decompress_game_batch(batch, inner) {
        var elog: u8[>..] = [];
        format(elog, "Failed to decompress 0xFE batch (len=", batch.len, ", alg=", if batch.len > 1 { batch[1] as i32 } else { -1 }, ")");
        logging::warn("bedrock", elog);
        return;
    }
    var off: i64 = 0;
    var n_pkts = 0;
    while off < inner.len && n_pkts < 64 {
        let pk_id, boff, blen, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner, off);
        if !ok { break; }
        handle_single_game_packet(s, peer_idx, pk_id, inner[boff..boff + blen], w, pmgr, perms, drop_store, mobs, containers);
        if next_off <= off { break; }
        off = next_off;
        n_pkts++;
    }
}
