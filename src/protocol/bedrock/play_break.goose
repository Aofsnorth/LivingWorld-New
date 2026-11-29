// Bedrock Edition Protocol 2225 block cracking and breaking handlers.
namespace bedrock_proto;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import gameplay.experience;
import entity.drops;
import gameplay.container;
import gameplay.permission;
import gameplay.anticheat;
import plugin.plugin;
import world.world;
import world.hunger;
import world.redstone;
import world.crack;
import entity.player;
import protocol.blockconv;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;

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
