// Bedrock Edition Protocol 2225 block cracking and breaking handlers.
namespace bedrock_proto;

import std;
import core.access;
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
import world.randomticks;
import world.interact;
import entity.player;
import entity.mob;
import protocol.blockconv;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;

// Module-level reusable scratch buffers for Bedrock cracking and block-breaking paths.
const BBRK_DEFAULT_SPAWN_PROTECTION: i32 = 16;

var g_bbrk_pkt:            u8[>..]                          = [];
var g_bbrk_str:            u8[>..]                          = [];
var g_bbrk_str2:           u8[>..]                          = [];
var g_bbrk_campfire_drops: container::CampfireCookDrop[>..] = [];
var g_bbrk_spawn_perms = permission::Engine {};

fn bbrk_sync_spawn_perms_from_ops() {
    g_bbrk_spawn_perms.users.clear();
    for entry in access::g_ops.entries {
        if entry.len > 0 {
            permission::set_op(g_bbrk_spawn_perms, entry, true);
        }
    }
}

// Vanilla DedicatedServer.isUnderSpawnProtection via shared permission::Engine SSoT
// (Overworld only; disabled when radius <= 0, no ops exist, or player has op_level >= 1).
fn bbrk_is_spawn_protected(
    w:        world::World&,
    perms:    permission::Engine&,
    dim:      i32,
    username: const u8[:],
    bx:       i32,
    bz:       i32,
    radius:   i32,
) -> bool {
    return permission::is_protected_spawn_block_in_dim(
        perms,
        username,
        dim,
        bx,
        bz,
        w.spawn_x,
        w.spawn_z,
        radius,
    );
}

// Per-peer active break dimension & per-tick progress side-table (grows dynamically past 32 peers).
var g_bbrk_dim:       i32[>..]  = [];
var g_bbrk_dim_set:   bool[>..] = [];
var g_bbrk_eid:       i32[>..]  = [];
var g_bbrk_last_tick: i64[>..]  = [];
var g_bbrk_tick_set:  bool[>..] = [];

fn ensure_peer_break_slot(peer_idx: i64) {
    while g_bbrk_dim.len <= peer_idx {
        g_bbrk_dim.push(0);
        g_bbrk_dim_set.push(false);
        g_bbrk_eid.push(0);
        g_bbrk_last_tick.push(0);
        g_bbrk_tick_set.push(false);
    }
}

fn clear_peer_break_slot(peer_idx: i64) {
    if peer_idx >= 0 && peer_idx < g_bbrk_dim.len {
        g_bbrk_dim_set[peer_idx] = false;
        g_bbrk_dim[peer_idx] = 0;
        g_bbrk_eid[peer_idx] = 0;
        g_bbrk_last_tick[peer_idx] = 0;
        g_bbrk_tick_set[peer_idx] = false;
    }
}

fn record_peer_break_dim(s: Server&, peer_idx: i64, dim: i32) {
    if peer_idx < 0 || peer_idx >= s.peers.len { return; }
    ensure_peer_break_slot(peer_idx);
    g_bbrk_dim[peer_idx] = dim;
    g_bbrk_dim_set[peer_idx] = true;
    g_bbrk_eid[peer_idx] = s.peers[peer_idx].entity_id;
    g_bbrk_last_tick[peer_idx] = 0;
    g_bbrk_tick_set[peer_idx] = false;
}

fn peer_break_dim(s: Server&, peer_idx: i64, fallback_dim: i32) -> i32 {
    if peer_idx >= 0 && peer_idx < g_bbrk_dim.len && peer_idx < s.peers.len
        && g_bbrk_dim_set[peer_idx]
        && g_bbrk_eid[peer_idx] == s.peers[peer_idx].entity_id {
        return g_bbrk_dim[peer_idx];
    }
    return fallback_dim;
}

fn can_advance_peer_break_tick(s: Server&, peer_idx: i64, cur_tick: i64) -> bool {
    if peer_idx < 0 || peer_idx >= s.peers.len { return false; }
    ensure_peer_break_slot(peer_idx);
    let eid = s.peers[peer_idx].entity_id;
    if g_bbrk_eid[peer_idx] != eid {
        g_bbrk_dim_set[peer_idx] = false;
        g_bbrk_dim[peer_idx] = 0;
        g_bbrk_eid[peer_idx] = eid;
        g_bbrk_last_tick[peer_idx] = cur_tick;
        g_bbrk_tick_set[peer_idx] = true;
        return true;
    }
    if g_bbrk_tick_set[peer_idx] && g_bbrk_last_tick[peer_idx] == cur_tick {
        return false;
    }
    g_bbrk_last_tick[peer_idx] = cur_tick;
    g_bbrk_tick_set[peer_idx] = true;
    return true;
}

fn bbrk_y_in_bounds(dim: i32, y: i32) -> bool {
    if dim == world::DIM_NETHER { return y >= 0 && y <= 127; }
    if dim == world::DIM_END { return y >= 0 && y <= 255; }
    return y >= -64 && y <= 319;
}

fn bbrk_player_reach_ok(pmgr: player::Manager&, pidx: i64, bx: i32, by: i32, bz: i32) -> bool {
    let pdim = pmgr.players[pidx].dim;
    if !bbrk_y_in_bounds(pdim, by) { return false; }
    return anticheat::check_player_block_reach_dim_eye(
        pdim,
        pmgr.players[pidx].x,
        pmgr.players[pidx].y,
        pmgr.players[pidx].z,
        anticheat::player_eye_height(
            pmgr.players[pidx].sneaking,
            pmgr.players[pidx].swimming,
            pmgr.players[pidx].elytra_flying,
            pmgr.players[pidx].sleeping,
        ),
        pdim,
        bx,
        by,
        bz,
        pmgr.players[pidx].gamemode == 1,
        pmgr.players[pidx].ac_profile,
    );
}

fn bbrk_rescale_elapsed(elapsed: i32, new_bt: i32, old_bt: i32) -> i32 {
    if old_bt <= 0 || new_bt <= 0 { return 0; }
    var scaled: i64 = ((elapsed as i64) * new_bt) / old_bt;
    if scaled < 0 { scaled = 0; }
    if scaled > 2147483647 { scaled = 2147483647; }
    return scaled as i32;
}

fn bbrk_calc_stage(elapsed: i32, bt: i32) -> i32 {
    if bt <= 0 { return 0; }
    var st: i64 = ((elapsed as i64) * 10) / bt;
    if st < 0 { st = 0; }
    if st > 9 { st = 9; }
    return st as i32;
}

fn is_double_plant(block_id: u16) -> bool {
    return blocks::is_double_plant(block_id);
}

// Apply survival durability wear to a Bedrock player's hotbar tool slot, optionally sync the updated slot
// (skipped when an embedded MineBlock ItemStackResponse on the same tick carries DurabilityCorrection),
// and play random.break + broadcast equipment on break.
fn apply_bedrock_tool_wear_ex(
    s:              Server&,
    peer_idx:       i64,
    pidx:           i64,
    hslot:          i64,
    wear:           i32,
    send_slot_sync: bool,
    w:              world::World&,
    pmgr:           player::Manager&,
) {
    if wear <= 0 || hslot < 0 || hslot >= 9 { return; }
    if pmgr.players[pidx].gamemode == 1 { return; }
    let cur = pmgr.players[pidx].inventory[hslot];
    if item::is_empty(cur) || !item::is_damageable(cur.item_id) || item::armor_slot(cur.item_id) > 0 {
        return;
    }
    let broke = item::damage_stack(pmgr.players[pidx].inventory[hslot], wear, 0, w.rng_state);
    let upd = pmgr.players[pidx].inventory[hslot];
    let net_id: i32 = if !item::is_empty(upd) { (hslot as i32) + 1 } else { 0 };
    var target_peer = peer_idx;
    if target_peer < 0 || target_peer >= s.peers.len {
        for pi in s.peers.len {
            if s.peers[pi].active && s.peers[pi].spawned && s.peers[pi].entity_id == pmgr.players[pidx].entity_id {
                target_peer = pi;
                break;
            }
        }
    }
    if send_slot_sync && target_peer >= 0 && target_peer < s.peers.len {
        g_bbrk_pkt.clear();
        bedrock_packets::encode_inventory_slot_damaged(
            g_bbrk_pkt,
            0,
            hslot as! u32,
            upd.item_id,
            upd.count,
            net_id,
            upd.durability,
        );
        send_reliable(s, target_peer, g_bbrk_pkt);
    }
    if broke {
        if hslot == pmgr.players[pidx].selected_slot {
            pmgr.players[pidx].attack_ticks = 0;
        }
        g_bbrk_pkt.clear();
        bedrock_packets::encode_play_sound(
            g_bbrk_pkt,
            "random.break",
            pmgr.players[pidx].x as f32,
            (pmgr.players[pidx].y + 1.0) as f32,
            pmgr.players[pidx].z as f32,
            1.0,
            0.9,
        );
        broadcast_game_packet_dim(s, pmgr.players[pidx].dim, g_bbrk_pkt);
        if target_peer >= 0 && target_peer < s.peers.len {
            broadcast_bedrock_equipment(s, target_peer, pmgr.players[pidx]);
        }
    }
}

fn apply_bedrock_tool_wear(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    hslot:    i64,
    wear:     i32,
    w:        world::World&,
    pmgr:     player::Manager&,
) {
    apply_bedrock_tool_wear_ex(s, peer_idx, pidx, hslot, wear, true, w, pmgr);
}

fn bedrock_break_ticks(w: world::World&, p: player::Player&, block_id: u16) -> i32 {
    let h = blocks::hardness(block_id);
    if h < 0.0 { return -1; }
    if h == 0.0 { return 1; }
    let held = if p.selected_slot < 9 { p.inventory[p.selected_slot] } else { item::empty_stack() };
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
    let eye_blk = world::get_block_dim(w, p.dim, floor(p.x) as i32, floor(p.y + eye_off) as i32, floor(p.z) as i32);
    if blocks::is_water(eye_blk) { bt *= 5; }
    if !p.on_ground { bt *= 5; }
    let eff_mult = player::mining_speed_multiplier(p);
    if eff_mult <= 0.0 { return -1; }
    if eff_mult != 1.0 {
        let scaled = bt / eff_mult;
        if scaled >= 2000000000.0 {
            bt = 2000000000;
        } else {
            let fl = scaled as i32;
            bt = if scaled - fl > 0.000001 { fl + 1 } else { fl };
            if bt < 1 { bt = 1; }
        }
    }
    return bt;
}

fn clear_peer_crack(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64) {
    if !s.peers[peer_idx].breaking { return; }
    let ox = s.peers[peer_idx].break_x;
    let oy = s.peers[peer_idx].break_y;
    let oz = s.peers[peer_idx].break_z;
    let cdim = peer_break_dim(s, peer_idx, pmgr.players[pidx].dim);
    clear_peer_break_slot(peer_idx);
    s.peers[peer_idx].breaking = false;
    s.peers[peer_idx].break_elapsed = 0;
    s.peers[peer_idx].break_stage = -1;
    g_bbrk_pkt.clear();
    bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_STOP_CRACK, ox, oy, oz, 0);
    broadcast_game_packet_dim(s, cdim, g_bbrk_pkt);
    if s.pending_effects.len < 32 {
        s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: ox, y: oy, z: oz, data: 10, dim: cdim });
    }
}

fn refresh_peer_crack_on_tool_change(s: Server&, peer_idx: i64, pidx: i64, w: world::World&, pmgr: player::Manager&) {
    if !s.peers[peer_idx].breaking { return; }
    let pdim = pmgr.players[pidx].dim;
    if peer_break_dim(s, peer_idx, pdim) != pdim {
        clear_peer_crack(s, peer_idx, pmgr, pidx);
        return;
    }
    let bx = s.peers[peer_idx].break_x;
    let by = s.peers[peer_idx].break_y;
    let bz = s.peers[peer_idx].break_z;
    let cur_blk = world::get_block_dim(w, pdim, bx, by, bz);
    if cur_blk == blocks::AIR {
        clear_peer_crack(s, peer_idx, pmgr, pidx);
        return;
    }
    let bt = bedrock_break_ticks(w, pmgr.players[pidx], cur_blk);
    if bt <= 0 {
        clear_peer_crack(s, peer_idx, pmgr, pidx);
        return;
    }
    s.peers[peer_idx].break_ticks = bt;
    s.peers[peer_idx].break_elapsed = 0;
    s.peers[peer_idx].break_stage = 0;
    if peer_idx >= 0 && peer_idx < g_bbrk_tick_set.len {
        g_bbrk_tick_set[peer_idx] = false;
    }
    var speed: i32 = 65535 / bt;
    if speed < 1 { speed = 1; }
    g_bbrk_pkt.clear();
    bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_STOP_CRACK, bx, by, bz, 0);
    broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
    g_bbrk_pkt.clear();
    bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_START_CRACK, bx, by, bz, speed);
    broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
    if s.pending_effects.len < 32 {
        s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: 0, dim: pdim });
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
    break_block_bedrock_with_sync(s, pidx, bx, by, bz, true, w, pmgr, drop_store, containers);
}

fn break_block_bedrock_with_sync(
    s:              Server&,
    pidx:           i64,
    bx:             i32,
    by:             i32,
    bz:             i32,
    sync_tool_slot: bool,
    w:              world::World&,
    pmgr:           player::Manager&,
    drop_store:     drops::Store&,
    containers:     container::Store&,
) {
    bbrk_sync_spawn_perms_from_ops();
    break_block_bedrock_with_perms(
        s,
        pidx,
        bx,
        by,
        bz,
        sync_tool_slot,
        w,
        pmgr,
        g_bbrk_spawn_perms,
        BBRK_DEFAULT_SPAWN_PROTECTION,
        drop_store,
        containers,
    );
}

fn break_block_bedrock_with_perms(
    s:                Server&,
    pidx:             i64,
    bx:               i32,
    by:               i32,
    bz:               i32,
    sync_tool_slot:   bool,
    w:                world::World&,
    pmgr:             player::Manager&,
    perms:            permission::Engine&,
    spawn_protection: i32,
    drop_store:       drops::Store&,
    containers:       container::Store&,
) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let pdim = pmgr.players[pidx].dim;
    if !bbrk_y_in_bounds(pdim, by) { return; }
    let cur_blk = world::get_block_dim(w, pdim, bx, by, bz);
    if cur_blk == blocks::AIR { return; }
    if !pmgr.players[pidx].alive || pmgr.players[pidx].gamemode == 2 || pmgr.players[pidx].gamemode == 3 {
        emit_block_change_dim(s, pdim, bx, by, bz, cur_blk);
        return;
    }
    if pmgr.players[pidx].gamemode != 1 && blocks::hardness(cur_blk) < 0.0 {
        emit_block_change_dim(s, pdim, bx, by, bz, cur_blk);
        return;
    }
    let reach_ok = bbrk_player_reach_ok(pmgr, pidx, bx, by, bz);
    if !reach_ok
        || bbrk_is_spawn_protected(w, perms, pdim, pmgr.players[pidx].username, bx, bz, spawn_protection)
        || !plugin::emit_block(plugin::EventKind.BlockBreak, pmgr.players[pidx].username, bx, by, bz, cur_blk) {
        emit_block_change_dim(s, pdim, bx, by, bz, cur_blk);
        return;
    }
    world::set_block_dim(w, pdim, bx, by, bz, blocks::AIR);
    emit_block_change_dim(s, pdim, bx, by, bz, blocks::AIR);
    // Clear crack overlay and play native Bedrock break particles + break sound (LevelEvent 2001)
    g_bbrk_pkt.clear();
    bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_STOP_CRACK, bx, by, bz, 0);
    broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
    g_bbrk_pkt.clear();
    let brid = blockconv::canonical_to_bedrock(cur_blk) as! i32;
    bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_DESTROY_BLOCK, bx + 0.5, by + 0.5, bz + 0.5, brid);
    broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
    if s.pending_effects.len < 32 {
        s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: 10, dim: pdim });
    }
    if s.pending_effects.len < 32 {
        s.pending_effects.push(BedrockEffectRelay { kind: 2, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: cur_blk, dim: pdim });
    }

    // Queue nearby leaves for vanilla decay when a log/wood/stem is chopped.
    if randomticks::is_log_block(cur_blk) {
        randomticks::notify_log_broken(w, pdim, bx, by, bz);
    }

    // Clear paired upper/lower half of 2-block-tall plants.
    if blocks::is_double_plant(cur_blk) {
        g_bbrk_str.clear();
        blocks::append_name(cur_blk, g_bbrk_str);
        let dys: i32[2] = [1, -1];
        for di in 2 {
            let oy = by + dys[di];
            if !bbrk_y_in_bounds(pdim, oy) { continue; }
            let ob = world::get_block_dim(w, pdim, bx, oy, bz);
            if ob == blocks::AIR { continue; }
            g_bbrk_str2.clear();
            blocks::append_name(ob, g_bbrk_str2);
            if g_bbrk_str2 == g_bbrk_str {
                world::set_block_dim(w, pdim, bx, oy, bz, blocks::AIR);
                emit_block_change_dim(s, pdim, bx, oy, bz, blocks::AIR);
                g_bbrk_pkt.clear();
                let obrid = blockconv::canonical_to_bedrock(ob) as! i32;
                bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_DESTROY_BLOCK, bx + 0.5, oy + 0.5, bz + 0.5, obrid);
                broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(BedrockEffectRelay { kind: 2, entity_id: pmgr.players[pidx].entity_id, x: bx, y: oy, z: bz, data: ob, dim: pdim });
                }
            }
        }
    }

    var popped_list: crack::PoppedBlock[>..] = [];
    let _ = crack::cascade_support_break_collect_dim(w, pdim, bx, by, bz, popped_list);
    for pb in popped_list {
        let pb_dim = pb.dim;
        emit_block_change_dim(s, pb_dim, pb.x, pb.y, pb.z, blocks::AIR);
        if pb.drop_loot {
            let pld = loot::eval_block_loot(pb.old_state, false, 0, w.rng_state);
            if !item::is_empty(pld.stack) {
                let _ = drops::spawn_dim(drop_store, pb_dim, pb.x + 0.5, pb.y + 0.5, pb.z + 0.5, pld.stack);
            }
        }
    }
    if redstone::is_redstone_block(cur_blk) {
        trigger_redstone_and_tnt_dim(s, w, pmgr, pdim, bx, by, bz);
    }
    if pmgr.players[pidx].gamemode != 1 {
        g_bbrk_str.clear();
        blocks::append_name(cur_blk, g_bbrk_str);
        if g_bbrk_str == "minecraft:bee_nest" || g_bbrk_str == "minecraft:beehive" {
            mob::queue_bee_hive_anger_dim(pdim, bx, by, bz, pmgr.players[pidx].entity_id, 2);
        }
    }
    if cur_blk == blocks::CHEST || container::find_chest_dim(containers, pdim, bx, by, bz) >= 0 {
        let cidx = container::find_chest_dim(containers, pdim, bx, by, bz);
        if cidx >= 0 {
            for si in 27 {
                let st = containers.chests[cidx].slots[si];
                if !item::is_empty(st) {
                    let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, st);
                }
            }
            let _ = container::remove_chest_dim(containers, pdim, bx, by, bz);
        }
    } else if cur_blk == blocks::FURNACE || cur_blk == blocks::FURNACE_LIT || container::find_furnace_dim(containers, pdim, bx, by, bz) >= 0 {
        let fidx = container::find_furnace_dim(containers, pdim, bx, by, bz);
        if fidx >= 0 {
            if !item::is_empty(containers.furnaces[fidx].input) {
                let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].input);
            }
            if !item::is_empty(containers.furnaces[fidx].fuel) {
                let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].fuel);
            }
            if !item::is_empty(containers.furnaces[fidx].output) {
                let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, containers.furnaces[fidx].output);
            }
            let fxp = container::extract_furnace_xp(containers, fidx, w.rng_state);
            if fxp > 0 {
                let prev_lvl = pmgr.players[pidx].xp_state.level;
                pmgr.players[pidx].xp_state = experience::add_points(pmgr.players[pidx].xp_state, fxp);
                let xs = pmgr.players[pidx].xp_state;
                let xp_p .= pmgr.players[pidx];
                g_bbrk_pkt.clear();
                bedrock_packets::encode_update_xp_attributes(g_bbrk_pkt, xp_p.entity_id as! u64, xs.level, xs.progress, w.age as! u64);
                sync_player_xp_packet(s, xp_p.entity_id, g_bbrk_pkt);
                let sname: const u8[:] = if xs.level > prev_lvl { "random.levelup" } else { "random.orb" };
                let svol:  f32         = if xs.level > prev_lvl { 0.75 } else { 0.2 };
                g_bbrk_pkt.clear();
                bedrock_packets::encode_play_sound(g_bbrk_pkt, sname, xp_p.x as f32, xp_p.y as f32, xp_p.z as f32, svol, 1.0);
                sync_player_xp_packet(s, xp_p.entity_id, g_bbrk_pkt);
            }
            let _ = container::remove_furnace_dim(containers, pdim, bx, by, bz);
        }
    } else if container::find_campfire_dim(containers, pdim, bx, by, bz) >= 0 {
        g_bbrk_campfire_drops.clear();
        let _ = container::campfire_pop_all_dim(containers, pdim, bx, by, bz, g_bbrk_campfire_drops);
        for &cd in g_bbrk_campfire_drops {
            if !item::is_empty(cd.item) {
                let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, cd.item);
            }
        }
        let _ = container::remove_campfire_dim(containers, pdim, bx, by, bz);
    } else if container::find_hopper_dim(containers, pdim, bx, by, bz) >= 0 {
        let hidx = container::find_hopper_dim(containers, pdim, bx, by, bz);
        if hidx >= 0 && hidx < containers.hoppers.len {
            for si in container::HOPPER_SLOTS {
                let st = containers.hoppers[hidx].slots[si];
                if !item::is_empty(st) {
                    let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, st);
                }
            }
            let _ = container::remove_hopper_dim(containers, pdim, bx, by, bz);
        }
    } else if container::find_dispenser_dim(containers, pdim, bx, by, bz) >= 0 {
        let didx = container::find_dispenser_dim(containers, pdim, bx, by, bz);
        if didx >= 0 && didx < containers.dispensers.len {
            for si in container::DISPENSER_SLOTS {
                let st = containers.dispensers[didx].slots[si];
                if !item::is_empty(st) {
                    let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, st);
                }
            }
            let _ = container::remove_dispenser_dim(containers, pdim, bx, by, bz);
        }
    } else if container::find_bookshelf_dim(containers, pdim, bx, by, bz) >= 0 {
        let bsidx = container::find_bookshelf_dim(containers, pdim, bx, by, bz);
        if bsidx >= 0 && bsidx < containers.bookshelves.len {
            for si in 6 {
                let st = containers.bookshelves[bsidx].slots[si];
                if !item::is_empty(st) {
                    let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, st);
                }
            }
            let _ = container::remove_bookshelf_dim(containers, pdim, bx, by, bz);
        }
    } else if container::find_decorated_pot_dim(containers, pdim, bx, by, bz) >= 0 {
        let ptidx = container::find_decorated_pot_dim(containers, pdim, bx, by, bz);
        if ptidx >= 0 && ptidx < containers.pots.len {
            let st = containers.pots[ptidx].item;
            if !item::is_empty(st) {
                let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, st);
            }
            let _ = container::remove_decorated_pot_dim(containers, pdim, bx, by, bz);
        }
    } else {
        g_bbrk_str.clear();
        blocks::append_name(cur_blk, g_bbrk_str);
        if g_bbrk_str == "minecraft:jukebox" && redstone::get_prop_bool(cur_blk, "has_record") {
            let disc_id = interact::take_jukebox_disc_dim(pmgr.players[pidx].dim, bx, by, bz);
            if disc_id != item::ITEM_AIR {
                let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, item::ItemStack { item_id: disc_id, count: 1 });
            }
        } else if g_bbrk_str == "minecraft:lectern" && redstone::get_prop_bool(cur_blk, "has_book") {
            let book_id = interact::take_lectern_book_dim(pmgr.players[pidx].dim, bx, by, bz);
            if book_id != item::ITEM_AIR {
                let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, item::ItemStack { item_id: book_id, count: 1 });
            }
        }
    }
    if pmgr.players[pidx].gamemode != 1 {
        hunger::exhaust_break_block(pmgr.players[pidx].hunger_state);
        let hslot: i64 = pmgr.players[pidx].selected_slot;
        let held = if hslot >= 0 && hslot < 9 { pmgr.players[pidx].inventory[hslot] } else { item::empty_stack() };
        var tk = blocks::ToolKind.None;
        var tier: u8 = 0;
        var with_shears = false;
        var atk_dmg: f64 = 0.0;
        if !item::is_empty(held) {
            let ip = item::props(held.item_id);
            tk = ip.tool_kind;
            tier = ip.tool_tier;
            atk_dmg = ip.attack_damage;
            with_shears = match tk { Shears => true, _ => false };
        }
        if blocks::can_harvest(cur_blk, tk, tier) {
            var out_drops: item::ItemStack[>..] = [];
            let xp = loot::eval_block_loot_with_tool(cur_blk, with_shears, false, 0, w.rng_state, out_drops);
            for ds in out_drops {
                if !item::is_empty(ds) {
                    let _ = drops::spawn_dim(drop_store, pdim, bx + 0.5, by + 0.5, bz + 0.5, ds);
                }
            }
            if xp > 0 {
                let prev_lvl = pmgr.players[pidx].xp_state.level;
                pmgr.players[pidx].xp_state = experience::add_points(pmgr.players[pidx].xp_state, xp);
                let xs = pmgr.players[pidx].xp_state;
                let xp_p .= pmgr.players[pidx];
                g_bbrk_pkt.clear();
                bedrock_packets::encode_update_xp_attributes(g_bbrk_pkt, xp_p.entity_id as! u64, xs.level, xs.progress, w.age as! u64);
                sync_player_xp_packet(s, xp_p.entity_id, g_bbrk_pkt);
                let sname: const u8[:] = if xs.level > prev_lvl { "random.levelup" } else { "random.orb" };
                let svol:  f32         = if xs.level > prev_lvl { 0.75 } else { 0.2 };
                g_bbrk_pkt.clear();
                bedrock_packets::encode_play_sound(g_bbrk_pkt, sname, xp_p.x as f32, xp_p.y as f32, xp_p.z as f32, svol, 1.0);
                sync_player_xp_packet(s, xp_p.entity_id, g_bbrk_pkt);
            }
        }
        var tool_wear: i32 = 0;
        if !item::is_empty(held) && item::is_damageable(held.item_id) && item::armor_slot(held.item_id) == 0 {
            if with_shears {
                tool_wear = 1;
            } else if blocks::hardness(cur_blk) > 0.0 {
                let is_tool_or_weapon = match tk {
                    Pickaxe => true,
                    Axe => true,
                    Shovel => true,
                    Sword => true,
                    _ => item::is_hoe(held.item_id) || atk_dmg > 1.0,
                };
                if is_tool_or_weapon {
                    tool_wear = match tk {
                        Sword => 2,
                        _ => 1,
                    };
                }
            }
        }
        if tool_wear > 0 {
            apply_bedrock_tool_wear_ex(s, -1, pidx, hslot, tool_wear, sync_tool_slot, w, pmgr);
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
    handle_bedrock_break_action_with_sync(s, peer_idx, pidx, act, bx, by, bz, face, true, w, pmgr, perms, drop_store, containers);
}

fn handle_bedrock_break_action_with_sync(
    s:              Server&,
    peer_idx:       i64,
    pidx:           i64,
    act:            i32,
    bx:             i32,
    by:             i32,
    bz:             i32,
    face:           i32,
    sync_tool_slot: bool,
    w:              world::World&,
    pmgr:           player::Manager&,
    perms:          permission::Engine&,
    drop_store:     drops::Store&,
    containers:     container::Store&,
) {
    handle_bedrock_break_action_with_spawn_protection(
        s,
        peer_idx,
        pidx,
        act,
        bx,
        by,
        bz,
        face,
        sync_tool_slot,
        w,
        pmgr,
        perms,
        BBRK_DEFAULT_SPAWN_PROTECTION,
        drop_store,
        containers,
    );
}

fn handle_bedrock_break_action_with_spawn_protection(
    s:                Server&,
    peer_idx:         i64,
    pidx:             i64,
    act:              i32,
    bx:               i32,
    by:               i32,
    bz:               i32,
    face:             i32,
    sync_tool_slot:   bool,
    w:                world::World&,
    pmgr:             player::Manager&,
    perms:            permission::Engine&,
    spawn_protection: i32,
    drop_store:       drops::Store&,
    containers:       container::Store&,
) {
    if pidx < 0 || pidx >= pmgr.players.len || peer_idx < 0 || peer_idx >= s.peers.len { return; }
    let pdim = pmgr.players[pidx].dim;
    if act == bedrock_packets::PLAYER_ACTION_START_BREAK {
        if !pmgr.players[pidx].alive {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            return;
        }
        if !bbrk_player_reach_ok(pmgr, pidx, bx, by, bz) {
            if bbrk_y_in_bounds(pdim, by) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
            }
            return;
        }
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        let cur_blk = world::get_block_dim(w, pdim, bx, by, bz);
        if cur_blk == blocks::AIR { return; }
        if pmgr.players[pidx].gamemode == 2
            || pmgr.players[pidx].gamemode == 3
            || bbrk_is_spawn_protected(w, perms, pdim, pmgr.players[pidx].username, bx, bz, spawn_protection) {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            emit_block_change_dim(s, pdim, bx, by, bz, cur_blk);
            return;
        }
        let h = blocks::hardness(cur_blk);
        if pmgr.players[pidx].gamemode == 1 || h == 0.0 {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            break_block_bedrock_with_perms(s, pidx, bx, by, bz, sync_tool_slot, w, pmgr, perms, spawn_protection, drop_store, containers);
            return;
        }
        let bt = bedrock_break_ticks(w, pmgr.players[pidx], cur_blk);
        if bt <= 0 { return; }
        if s.peers[peer_idx].breaking && (peer_break_dim(s, peer_idx, pdim) != pdim || s.peers[peer_idx].break_x != bx || s.peers[peer_idx].break_y != by || s.peers[peer_idx].break_z != bz) {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
        }
        s.peers[peer_idx].breaking = true;
        s.peers[peer_idx].break_x = bx;
        s.peers[peer_idx].break_y = by;
        s.peers[peer_idx].break_z = bz;
        s.peers[peer_idx].break_ticks = bt;
        s.peers[peer_idx].break_elapsed = 0;
        s.peers[peer_idx].break_stage = 0;
        record_peer_break_dim(s, peer_idx, pdim);
        var speed: i32 = 65535 / bt;
        if speed < 1 { speed = 1; }
        g_bbrk_pkt.clear();
        bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_START_CRACK, bx, by, bz, speed);
        broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
        if s.pending_effects.len < 32 {
            s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: 0, dim: pdim });
        }
    } else if act == bedrock_packets::PLAYER_ACTION_CONTINUE_DESTROY {
        if !pmgr.players[pidx].alive {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            return;
        }
        if !bbrk_player_reach_ok(pmgr, pidx, bx, by, bz) {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            if bbrk_y_in_bounds(pdim, by) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
            }
            return;
        }
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        let cur_blk = world::get_block_dim(w, pdim, bx, by, bz);
        if cur_blk == blocks::AIR { return; }
        if pmgr.players[pidx].gamemode == 2
            || pmgr.players[pidx].gamemode == 3
            || bbrk_is_spawn_protected(w, perms, pdim, pmgr.players[pidx].username, bx, bz, spawn_protection) {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            emit_block_change_dim(s, pdim, bx, by, bz, cur_blk);
            return;
        }
        let bt = bedrock_break_ticks(w, pmgr.players[pidx], cur_blk);
        if bt <= 0 { return; }
        var speed: i32 = 65535 / bt;
        if speed < 1 { speed = 1; }
        let switched = !s.peers[peer_idx].breaking
            || peer_break_dim(s, peer_idx, pdim) != pdim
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
            record_peer_break_dim(s, peer_idx, pdim);
            g_bbrk_pkt.clear();
            bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_START_CRACK, bx, by, bz, speed);
            broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
            if s.pending_effects.len < 32 {
                s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: 0, dim: pdim });
            }
        } else {
            if s.peers[peer_idx].break_ticks > 0 && bt != s.peers[peer_idx].break_ticks {
                s.peers[peer_idx].break_elapsed = bbrk_rescale_elapsed(s.peers[peer_idx].break_elapsed, bt, s.peers[peer_idx].break_ticks);
            }
            s.peers[peer_idx].break_ticks = bt;
            if can_advance_peer_break_tick(s, peer_idx, w.age) && s.peers[peer_idx].break_elapsed < 2147483647 {
                s.peers[peer_idx].break_elapsed++;
            }
            g_bbrk_pkt.clear();
            bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_UPDATE_CRACK, bx, by, bz, speed);
            broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
            let st = bbrk_calc_stage(s.peers[peer_idx].break_elapsed, bt);
            if st != s.peers[peer_idx].break_stage {
                s.peers[peer_idx].break_stage = st;
                if s.pending_effects.len < 32 {
                    s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: st, dim: pdim });
                }
            }
        }
    } else if act == bedrock_packets::PLAYER_ACTION_CRACK_BREAK {
        if !pmgr.players[pidx].alive {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            return;
        }
        if pmgr.players[pidx].gamemode == 2
            || pmgr.players[pidx].gamemode == 3
            || bbrk_is_spawn_protected(w, perms, pdim, pmgr.players[pidx].username, bx, bz, spawn_protection) {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            return;
        }
        if !bbrk_player_reach_ok(pmgr, pidx, bx, by, bz) {
            return;
        }
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        let cur_blk = world::get_block_dim(w, pdim, bx, by, bz);
        if cur_blk != blocks::AIR {
            let f = if face >= 0 && face <= 5 { face } else { 1 };
            let brid = blockconv::canonical_to_bedrock(cur_blk) as! i32;
            g_bbrk_pkt.clear();
            bedrock_packets::encode_level_event(g_bbrk_pkt, 3603 + f, bx + 0.5, by + 0.5, bz + 0.5, brid);
            broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
            if s.peers[peer_idx].breaking
                && (peer_break_dim(s, peer_idx, pdim) != pdim
                    || s.peers[peer_idx].break_x != bx
                    || s.peers[peer_idx].break_y != by
                    || s.peers[peer_idx].break_z != bz) {
                    clear_peer_crack(s, peer_idx, pmgr, pidx);
                }
            if s.peers[peer_idx].breaking {
                let bt = bedrock_break_ticks(w, pmgr.players[pidx], cur_blk);
                if bt > 0 && bt != s.peers[peer_idx].break_ticks {
                    if s.peers[peer_idx].break_ticks > 0 {
                        s.peers[peer_idx].break_elapsed = bbrk_rescale_elapsed(s.peers[peer_idx].break_elapsed, bt, s.peers[peer_idx].break_ticks);
                    }
                    s.peers[peer_idx].break_ticks = bt;
                    var speed: i32 = 65535 / bt;
                    if speed < 1 { speed = 1; }
                    g_bbrk_pkt.clear();
                    bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_UPDATE_CRACK, bx, by, bz, speed);
                    broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
                }
                if s.peers[peer_idx].break_ticks > 0 {
                    if can_advance_peer_break_tick(s, peer_idx, w.age) && s.peers[peer_idx].break_elapsed < 2147483647 {
                        s.peers[peer_idx].break_elapsed++;
                    }
                    let st = bbrk_calc_stage(s.peers[peer_idx].break_elapsed, s.peers[peer_idx].break_ticks);
                    if st != s.peers[peer_idx].break_stage {
                        s.peers[peer_idx].break_stage = st;
                        if s.pending_effects.len < 32 {
                            s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: st, dim: pdim });
                        }
                    }
                }
            }
        }
    } else if act == bedrock_packets::PLAYER_ACTION_ABORT_BREAK {
        clear_peer_crack(s, peer_idx, pmgr, pidx);
        if !pmgr.players[pidx].alive || !bbrk_player_reach_ok(pmgr, pidx, bx, by, bz) {
            return;
        }
        g_bbrk_pkt.clear();
        bedrock_packets::encode_level_event(g_bbrk_pkt, bedrock_packets::LEVEL_EVENT_STOP_CRACK, bx, by, bz, 0);
        broadcast_game_packet_dim(s, pdim, g_bbrk_pkt);
        if s.pending_effects.len < 32 {
            s.pending_effects.push(BedrockEffectRelay { kind: 1, entity_id: pmgr.players[pidx].entity_id, x: bx, y: by, z: bz, data: 10, dim: pdim });
        }
        resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
    } else if act == bedrock_packets::PLAYER_ACTION_STOP_BREAK {
        if !pmgr.players[pidx].alive {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            return;
        }
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        if s.peers[peer_idx].breaking {
            let ox = s.peers[peer_idx].break_x;
            let oy = s.peers[peer_idx].break_y;
            let oz = s.peers[peer_idx].break_z;
            let is_zero_pos = bx == 0 && by == 0 && bz == 0;
            let same_pos = is_zero_pos || (bx == ox && by == oy && bz == oz);
            let same_dim = peer_break_dim(s, peer_idx, pdim) == pdim;
            let ready_to_break = same_dim
                && same_pos
                && s.peers[peer_idx].break_ticks > 0
                && ((s.peers[peer_idx].break_elapsed as i64) + 1) >= s.peers[peer_idx].break_ticks;
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            if ready_to_break {
                break_block_bedrock_with_perms(s, pidx, ox, oy, oz, sync_tool_slot, w, pmgr, perms, spawn_protection, drop_store, containers);
            } else if !same_pos && bbrk_player_reach_ok(pmgr, pidx, bx, by, bz) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
            }
        }
    } else if act == bedrock_packets::PLAYER_ACTION_CREATIVE_DESTROY {
        if !pmgr.players[pidx].alive || pmgr.players[pidx].gamemode != 1 {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            if bbrk_player_reach_ok(pmgr, pidx, bx, by, bz) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
            }
            return;
        }
        if !bbrk_player_reach_ok(pmgr, pidx, bx, by, bz) {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            return;
        }
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        clear_peer_crack(s, peer_idx, pmgr, pidx);
        break_block_bedrock_with_perms(s, pidx, bx, by, bz, sync_tool_slot, w, pmgr, perms, spawn_protection, drop_store, containers);
    } else if act == bedrock_packets::PLAYER_ACTION_PREDICT_DESTROY {
        if !pmgr.players[pidx].alive {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            return;
        }
        if pmgr.players[pidx].gamemode == 2 || pmgr.players[pidx].gamemode == 3 {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            if bbrk_player_reach_ok(pmgr, pidx, bx, by, bz) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
            }
            return;
        }
        if !bbrk_player_reach_ok(pmgr, pidx, bx, by, bz) {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            if bbrk_y_in_bounds(pdim, by) {
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
            }
            return;
        }
        let pred_blk = world::get_block_dim(w, pdim, bx, by, bz);
        if pred_blk == blocks::AIR {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            return;
        }
        if bbrk_is_spawn_protected(w, perms, pdim, pmgr.players[pidx].username, bx, bz, spawn_protection) {
            clear_peer_crack(s, peer_idx, pmgr, pidx);
            emit_block_change_dim(s, pdim, bx, by, bz, pred_blk);
            return;
        }
        let pred_bt = bedrock_break_ticks(w, pmgr.players[pidx], pred_blk);
        let pred_instant = pmgr.players[pidx].gamemode == 1
            || pmgr.players[pidx].ac_profile.exempt
            || blocks::hardness(pred_blk) == 0.0
            || pred_bt == 1;
        if !pred_instant {
            let same_dim = peer_break_dim(s, peer_idx, pdim) == pdim;
            let same_pos = s.peers[peer_idx].break_x == bx
                && s.peers[peer_idx].break_y == by
                && s.peers[peer_idx].break_z == bz;
            let req_ticks = if pred_bt > s.peers[peer_idx].break_ticks {
                pred_bt
            } else {
                s.peers[peer_idx].break_ticks
            };
            let ready_to_break = s.peers[peer_idx].breaking
                && same_dim
                && same_pos
                && pred_bt > 0
                && s.peers[peer_idx].break_ticks > 0
                && ((s.peers[peer_idx].break_elapsed as i64) + 1) >= req_ticks;
            if !ready_to_break {
                clear_peer_crack(s, peer_idx, pmgr, pidx);
                resync_block_to_peer_dim(s, peer_idx, w, pdim, bx, by, bz);
                return;
            }
        }
        broadcast_player_swing(s, peer_idx, pmgr, pidx);
        clear_peer_crack(s, peer_idx, pmgr, pidx);
        break_block_bedrock_with_perms(s, pidx, bx, by, bz, sync_tool_slot, w, pmgr, perms, spawn_protection, drop_store, containers);
    } else if act == bedrock_packets::PLAYER_ACTION_MISSED_SWING {
        handle_bedrock_missed_swing(s, peer_idx, pmgr, pidx);
    } else if act == bedrock_packets::PLAYER_ACTION_JUMP {
        hunger::exhaust_jump(pmgr.players[pidx].hunger_state, pmgr.players[pidx].sprinting);
    } else if act == bedrock_packets::PLAYER_ACTION_START_FLYING || act == bedrock_packets::PLAYER_ACTION_STOP_FLYING {
        let gm = pmgr.players[pidx].gamemode;
        if gm != 1 && gm != 3 && !permission::is_op(perms, pmgr.players[pidx].username) {
            send_authoritative_gamemode(s, peer_idx, pmgr, pidx, perms);
        }
    }
}

fn handle_bedrock_missed_swing(s: Server&, peer_idx: i64, pmgr: player::Manager&, pidx: i64) {
    if pmgr.players[pidx].alive && pmgr.players[pidx].gamemode != 3 {
        pmgr.players[pidx].attack_ticks = 0;
    }
    broadcast_player_swing(s, peer_idx, pmgr, pidx);
}
