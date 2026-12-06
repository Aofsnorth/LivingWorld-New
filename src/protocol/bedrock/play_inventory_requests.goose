// Bedrock Edition Protocol 2225 ItemStackRequest and BlockPickRequest handlers.
namespace bedrock_proto;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import gameplay.crafting;
import gameplay.enchant;
import gameplay.container;
import entity.drops;
import world.world;
import entity.player;
import protocol.bedrock_packets;
import protocol.bedrock.types;
import protocol.bedrock.raknet;
import protocol.bedrock.session;
import protocol.bedrock.play_inventory;

// Bedrock ContainerOpen (0x2E) types matching interact::workstation_menu_info.
const BEDROCK_WS_TYPE_BEACON:     u8 = 13;
const BEDROCK_WS_TYPE_LOOM:       u8 = 24;
const BEDROCK_WS_TYPE_GRINDSTONE: u8 = 26;

// Reusable non-aliasing per-request scratch buffers (cleared before reuse).
var g_br_inv_req_pkt:    u8[>..]                             = [];
var g_br_inv_req_rslots: bedrock_packets::StackRespSlot[>..] = [];
var g_br_inv_reqs:       bedrock_packets::StackRequest[>..]  = [];
var g_br_inv_item_name:  u8[>..]                             = [];
var g_br_pick_bname:     u8[>..]                             = [];
var g_br_pick_pkt:       u8[>..]                             = [];

// Map a vanilla Bedrock/Java status effect ID to container::BeaconEffect.
// Returns (effect, true) for valid beacon effect IDs (including 0 = None), else (None, false).
fn bedrock_beacon_effect_from_id(eff_id: i32) -> container::BeaconEffect, bool {
    if eff_id == player::EFFECT_NONE { return container::BeaconEffect.None, true; }
    if eff_id == player::EFFECT_SPEED { return container::BeaconEffect.Speed, true; }
    if eff_id == player::EFFECT_HASTE { return container::BeaconEffect.Haste, true; }
    if eff_id == player::EFFECT_RESISTANCE { return container::BeaconEffect.Resistance, true; }
    if eff_id == player::EFFECT_JUMP_BOOST { return container::BeaconEffect.JumpBoost, true; }
    if eff_id == player::EFFECT_STRENGTH { return container::BeaconEffect.Strength, true; }
    if eff_id == player::EFFECT_REGENERATION { return container::BeaconEffect.Regeneration, true; }
    return container::BeaconEffect.None, false;
}

// Validate beacon primary/secondary status effect IDs and mineral payment item via container::beacon_configure.
fn validate_bedrock_beacon_payment(
    pyramid_level: i32,
    primary_id:    i32,
    secondary_id:  i32,
    payment_id:    u16,
) -> bool {
    let pri, ok_pri = bedrock_beacon_effect_from_id(primary_id);
    let sec, ok_sec = bedrock_beacon_effect_from_id(secondary_id);
    if !ok_pri || !ok_sec { return false; }
    if pri == container::BeaconEffect.None { return false; }
    if sec != container::BeaconEffect.None && sec != container::BeaconEffect.Regeneration && sec != pri {
        return false;
    }
    var probe = container::BeaconData { pyramid_level: pyramid_level };
    return container::beacon_configure(probe, pri, sec, payment_id);
}

fn bedrock_item_has_suffix(item_id: u16, suffix: const u8[:]) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    g_br_inv_item_name.clear();
    item::append_name(item_id, g_br_inv_item_name);
    return item::has_suffix(g_br_inv_item_name, suffix);
}

fn is_bedrock_banner_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    g_br_inv_item_name.clear();
    item::append_name(item_id, g_br_inv_item_name);
    return item::has_suffix(g_br_inv_item_name, "_banner")
        && !item::has_suffix(g_br_inv_item_name, "_wall_banner");
}

// Scan 1..4 solid mineral pyramid layers (3x3 through 9x9) beneath a beacon in `dim`.
fn compute_beacon_pyramid_level(w: world::World&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    var level: i32 = 0;
    var layer: i32 = 1;
    while layer <= 4 {
        let ly = by - layer;
        var ok = true;
        var dx = -layer;
        while dx <= layer && ok {
            var dz = -layer;
            while dz <= layer {
                if !container::is_beacon_base_block(world::get_block_dim(w, dim, bx + dx, ly, bz + dz)) {
                    ok = false;
                    break;
                }
                dz++;
            }
            dx++;
        }
        if !ok { break; }
        level = layer;
        layer++;
    }
    return level;
}

fn peer_beacon_pyramid_level(s: Server&, peer_idx: i64, w: world::World&, dim: i32) -> i32 {
    if peer_idx < 0 || peer_idx >= s.peers.len { return 0; }
    let open_dim = peer_open_dim(s, peer_idx);
    if dim != open_dim || s.peers[peer_idx].current_dim != open_dim { return 0; }
    if s.peers[peer_idx].open_window_id == WINDOW_ID_WORKSTATION
        && s.peers[peer_idx].open_container_type == BEDROCK_WS_TYPE_BEACON {
        return compute_beacon_pyramid_level(
            w,
            open_dim,
            s.peers[peer_idx].open_bx,
            s.peers[peer_idx].open_by,
            s.peers[peer_idx].open_bz,
        );
    }
    return 0;
}

fn apply_item_stack_request_in_world_ex(
    s:            Server&,
    peer_idx:     i64,
    pidx:         i64,
    req:          bedrock_packets::StackRequest,
    pmgr:         player::Manager&,
    drop_store:   drops::Store&,
    containers:   container::Store&,
    r:            rng&,
    tick:         u64,
    beacon_level: i32,
) {
    var touched_cid:       u8[..32] = [];
    var touched_slot:      u8[..32] = [];
    var pre_consumed_grid: u8[9]    = [0; 9];
    var pre_consumed_slot: i64      = -1;
    var pre_consumed_cnt:  u8       = 0;
    var took_furnace_output = false;
    var req_failed = false;
    for act in req.actions {
        let src_i = bedrock_internal_slot(act.src.container_id, act.src.slot);
        let dst_i = bedrock_internal_slot(act.dst.container_id, act.dst.slot);
        if act.kind == bedrock_packets::STACK_ACT_CRAFT_CREATIVE {
            if pmgr.players[pidx].gamemode == 1 {
                let cid_item = bedrock_packets::creative_item_id_by_net_id(act.recipe_net_id);
                if cid_item != item::ITEM_AIR {
                    let max_st = item::max_stack(cid_item);
                    let cnt: u8 = if max_st > 0 { max_st } else { 1 };
                    s.peers[peer_idx].created_output = item::ItemStack { item_id: cid_item, count: cnt };
                }
            }
        } else if act.kind == bedrock_packets::STACK_ACT_CREATE {
            // Materializes results_slot into CONTAINER_CREATED_OUTPUT (already populated by CraftRecipe / CraftCreative).
        } else if act.kind == bedrock_packets::STACK_ACT_CRAFT_RECIPE
            || act.kind == bedrock_packets::STACK_ACT_CRAFT_RECIPE_AUTO {
            if !item::is_empty(s.peers[peer_idx].created_output) {
                req_failed = true;
                break;
            }
            let times: u8 = if act.times_crafted > 0 { act.times_crafted } else { 1 };
            var has_3x3_items = false;
            var gi: i64 = 4;
            while gi < 9 {
                if !item::is_empty(s.peers[peer_idx].craft_grid[gi]) {
                    has_3x3_items = true;
                    break;
                }
                gi++;
            }
            let out_id, out_cnt, ok_rec = bedrock_packets::lookup_bedrock_recipe(act.recipe_net_id);
            var grid_len: i64 = 0;
            var matched = item::empty_stack();
            let m3 = crafting::preview_stacks(s.peers[peer_idx].craft_grid[..9], 3, 3);
            if !item::is_empty(m3) && (!ok_rec || (m3.item_id == out_id && m3.count == out_cnt)) {
                matched = m3;
                grid_len = 9;
            } else if !has_3x3_items {
                let m2 = crafting::preview_stacks(s.peers[peer_idx].craft_grid[..4], 2, 2);
                if !item::is_empty(m2) && (!ok_rec || (m2.item_id == out_id && m2.count == out_cnt)) {
                    matched = m2;
                    grid_len = 4;
                }
            }
            if item::is_empty(matched) {
                s.peers[peer_idx].created_output = item::empty_stack();
                req_failed = true;
                break;
            }
            let raw_max = item::max_stack(matched.item_id);
            let max_st:  i32 = if raw_max > 0 { raw_max } else { 1 };
            let total_i: i32 = (matched.count as i32) * times;
            if total_i <= 0 || (times > 1 && total_i > max_st) {
                s.peers[peer_idx].created_output = item::empty_stack();
                req_failed = true;
                break;
            }
            var enough = true;
            for i in grid_len {
                let gst = s.peers[peer_idx].craft_grid[i];
                if !item::is_empty(gst) && gst.count < times {
                    enough = false;
                    break;
                }
            }
            if !enough {
                s.peers[peer_idx].created_output = item::empty_stack();
                req_failed = true;
                break;
            }
            for i in grid_len {
                let gst = s.peers[peer_idx].craft_grid[i];
                if !item::is_empty(gst) {
                    let prev_pre: i32 = (pre_consumed_grid[i] as i32) + times;
                    pre_consumed_grid[i] = if prev_pre > 255 { 255 } else { prev_pre as u8 };
                    if gst.count <= times {
                        s.peers[peer_idx].craft_grid[i] = item::empty_stack();
                    } else {
                        s.peers[peer_idx].craft_grid[i].count -= times;
                    }
                }
            }
            matched.count = if total_i > max_st { max_st as u8 } else { total_i as u8 };
            s.peers[peer_idx].created_output = matched;
        } else if act.kind == bedrock_packets::STACK_ACT_CRAFT_GRINDSTONE {
            // Require an explicitly open, in-reach grindstone workstation window.
            let win_ok = s.peers[peer_idx].open_window_id == WINDOW_ID_WORKSTATION
                && s.peers[peer_idx].open_container_type == BEDROCK_WS_TYPE_GRINDSTONE
                && bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx);
            let times: u8 = if act.times_crafted > 0 { act.times_crafted } else { 1 };
            if !win_ok || times != 1 || !item::is_empty(s.peers[peer_idx].created_output) {
                s.peers[peer_idx].created_output = item::empty_stack();
                req_failed = true;
                break;
            }
            // Delegate repair (vanilla 5% durability bonus) & disenchant (preserve curses, strip normal
            // enchants) verbatim to container::grindstone_process over shared craft_grid[0..1].
            // Note: ItemStack has no EnchantSet field yet, so single-item disenchant returns ok=false.
            let top = s.peers[peer_idx].craft_grid[0];
            let bot = s.peers[peer_idx].craft_grid[1];
            let gs = container::grindstone_process(top, enchant::EnchantSet {}, bot, enchant::EnchantSet {}, r);
            if !gs.ok || item::is_empty(gs.output) {
                s.peers[peer_idx].created_output = item::empty_stack();
                req_failed = true;
                break;
            }
            if !item::is_empty(top) {
                if top.count <= 1 {
                    s.peers[peer_idx].craft_grid[0] = item::empty_stack();
                } else {
                    s.peers[peer_idx].craft_grid[0].count--;
                }
                if pre_consumed_grid[0] < 255 { pre_consumed_grid[0]++; }
            }
            if !item::is_empty(bot) {
                if bot.count <= 1 {
                    s.peers[peer_idx].craft_grid[1] = item::empty_stack();
                } else {
                    s.peers[peer_idx].craft_grid[1].count--;
                }
                if pre_consumed_grid[1] < 255 { pre_consumed_grid[1]++; }
            }
            s.peers[peer_idx].created_output = gs.output;
        } else if act.kind == bedrock_packets::STACK_ACT_BEACON_PAYMENT {
            // Require an explicitly open, in-reach beacon workstation window, a valid mineral payment item,
            // and valid primary/secondary beacon effect IDs decoded on bedrock_packets::StackAction.
            let is_beacon_open = s.peers[peer_idx].open_window_id == WINDOW_ID_WORKSTATION
                && s.peers[peer_idx].open_container_type == BEDROCK_WS_TYPE_BEACON
                && bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx);
            let pay_slot: i64 = if src_i >= 0 { src_i } else { BEDROCK_SLOT_CRAFT_BASE };
            let pay_slot_ok = pay_slot != BEDROCK_SLOT_CREATED_OUTPUT
                && pay_slot != BEDROCK_SLOT_FURNACE_OUTPUT
                && is_valid_bedrock_chest_slot(s, peer_idx, pay_slot, containers)
                && is_valid_bedrock_furnace_slot(s, peer_idx, pay_slot, containers);
            var pay_stack = if pay_slot_ok {
                get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, pay_slot, containers)
            } else {
                item::empty_stack()
            };
            let pay_id:       u16 = if !item::is_empty(pay_stack) { pay_stack.item_id } else { item::ITEM_AIR };
            let primary_id:   i32 = act.primary_effect;
            let secondary_id: i32 = act.secondary_effect;
            if !is_beacon_open
                || !pay_slot_ok
                || item::is_empty(pay_stack)
                || !container::is_beacon_payment_item(pay_id)
                || !validate_bedrock_beacon_payment(beacon_level, primary_id, secondary_id, pay_id) {
                s.peers[peer_idx].created_output = item::empty_stack();
                req_failed = true;
                break;
            }
            if pay_stack.count <= 1 {
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, pay_slot, item::empty_stack(), containers);
            } else {
                pay_stack.count--;
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, pay_slot, pay_stack, containers);
            }
            if pay_slot >= BEDROCK_SLOT_CRAFT_BASE && pay_slot < BEDROCK_SLOT_CRAFT_BASE + 9 {
                let gi = pay_slot - BEDROCK_SLOT_CRAFT_BASE;
                if pre_consumed_grid[gi] < 255 { pre_consumed_grid[gi]++; }
            } else if pre_consumed_slot == pay_slot {
                if pre_consumed_cnt < 255 { pre_consumed_cnt++; }
            } else {
                pre_consumed_slot = pay_slot;
                pre_consumed_cnt = 1;
            }
            if src_i >= 0 {
                record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
            }
        } else if act.kind == bedrock_packets::STACK_ACT_CRAFT_LOOM {
            // Require an explicitly open, in-reach loom workstation window.
            let win_ok = s.peers[peer_idx].open_window_id == WINDOW_ID_WORKSTATION
                && s.peers[peer_idx].open_container_type == BEDROCK_WS_TYPE_LOOM
                && bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx);
            let banner = s.peers[peer_idx].craft_grid[0];
            let dye = s.peers[peer_idx].craft_grid[1];
            let pat = s.peers[peer_idx].craft_grid[2];
            let times: u8 = if act.times_crafted > 0 { act.times_crafted } else { 1 };
            let pat_ok = item::is_empty(pat) || bedrock_item_has_suffix(pat.item_id, "_banner_pattern");
            if !win_ok
                || !item::is_empty(s.peers[peer_idx].created_output)
                || item::is_empty(banner)
                || item::is_empty(dye)
                || !is_bedrock_banner_item(banner.item_id)
                || !bedrock_item_has_suffix(dye.item_id, "_dye")
                || !pat_ok
                || banner.count < times
                || dye.count < times {
                s.peers[peer_idx].created_output = item::empty_stack();
                req_failed = true;
                break;
            }
            let max_st = item::max_stack(banner.item_id);
            let cap: u8 = if max_st > 0 { max_st } else { 1 };
            if times > cap {
                s.peers[peer_idx].created_output = item::empty_stack();
                req_failed = true;
                break;
            }
            // Deduct consumed banner and dye (banner pattern item is reusable in vanilla).
            if banner.count <= times {
                s.peers[peer_idx].craft_grid[0] = item::empty_stack();
            } else {
                s.peers[peer_idx].craft_grid[0].count -= times;
            }
            if dye.count <= times {
                s.peers[peer_idx].craft_grid[1] = item::empty_stack();
            } else {
                s.peers[peer_idx].craft_grid[1].count -= times;
            }
            let pre0: i32 = (pre_consumed_grid[0] as i32) + times;
            pre_consumed_grid[0] = if pre0 > 255 { 255 } else { pre0 as u8 };
            let pre1: i32 = (pre_consumed_grid[1] as i32) + times;
            pre_consumed_grid[1] = if pre1 > 255 { 255 } else { pre1 as u8 };
            // Note: No container:: loom helper, StackAction pattern string, or ItemStack banner-layer
            // storage exists yet; emit the validated base banner stack once inputs pass.
            s.peers[peer_idx].created_output = item::ItemStack { item_id: banner.item_id, count: times };
        } else if act.kind == bedrock_packets::STACK_ACT_TAKE || act.kind == bedrock_packets::STACK_ACT_PLACE {
            let moved = move_bedrock_stacks_ext(s, peer_idx, pmgr, pidx, src_i, dst_i, act.count, containers);
            if !moved {
                req_failed = true;
                break;
            }
            if src_i == BEDROCK_SLOT_FURNACE_OUTPUT {
                took_furnace_output = true;
            }
            record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
            record_touched_slot(touched_cid, touched_slot, act.dst.container_id, act.dst.slot);
        } else if act.kind == bedrock_packets::STACK_ACT_SWAP {
            if src_i < 0 || dst_i < 0 || src_i == dst_i {
                req_failed = true;
                break;
            }
            if !is_valid_bedrock_chest_slot(s, peer_idx, src_i, containers)
                || !is_valid_bedrock_chest_slot(s, peer_idx, dst_i, containers)
                || !is_valid_bedrock_furnace_slot(s, peer_idx, src_i, containers)
                || !is_valid_bedrock_furnace_slot(s, peer_idx, dst_i, containers) {
                req_failed = true;
                break;
            }
            if (is_bedrock_world_container_slot(src_i) || is_bedrock_world_container_slot(dst_i))
                && !bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx) {
                req_failed = true;
                break;
            }
            let s_st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, containers);
            let d_st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, containers);
            if src_i == BEDROCK_SLOT_CREATED_OUTPUT {
                if !item::is_empty(s_st)
                    && item::is_empty(d_st)
                    && dst_i != BEDROCK_SLOT_FURNACE_OUTPUT
                    && bedrock_can_place_in_armor_slot(dst_i, s_st.item_id) {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, s_st, containers);
                } else {
                    req_failed = true;
                    break;
                }
            } else if dst_i == BEDROCK_SLOT_CREATED_OUTPUT {
                if !item::is_empty(d_st)
                    && item::is_empty(s_st)
                    && src_i != BEDROCK_SLOT_FURNACE_OUTPUT
                    && bedrock_can_place_in_armor_slot(src_i, d_st.item_id) {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, d_st, containers);
                } else {
                    req_failed = true;
                    break;
                }
            } else if src_i == BEDROCK_SLOT_FURNACE_OUTPUT {
                if !item::is_empty(s_st)
                    && item::is_empty(d_st)
                    && bedrock_can_place_in_armor_slot(dst_i, s_st.item_id) {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, s_st, containers);
                    took_furnace_output = true;
                } else {
                    req_failed = true;
                    break;
                }
            } else if dst_i == BEDROCK_SLOT_FURNACE_OUTPUT {
                if !item::is_empty(d_st)
                    && item::is_empty(s_st)
                    && bedrock_can_place_in_armor_slot(src_i, d_st.item_id) {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, item::empty_stack(), containers);
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, d_st, containers);
                    took_furnace_output = true;
                } else {
                    req_failed = true;
                    break;
                }
            } else {
                if !bedrock_can_place_in_armor_slot(dst_i, s_st.item_id)
                    || !bedrock_can_place_in_armor_slot(src_i, d_st.item_id) {
                    req_failed = true;
                    break;
                }
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, d_st, containers);
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, dst_i, s_st, containers);
            }
            record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
            record_touched_slot(touched_cid, touched_slot, act.dst.container_id, act.dst.slot);
        } else if act.kind == bedrock_packets::STACK_ACT_DROP {
            if src_i < 0 || act.count == 0 {
                req_failed = true;
                break;
            }
            var st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, containers);
            if item::is_empty(st) {
                req_failed = true;
                break;
            }
            let dcnt = if act.count > st.count { st.count } else { act.count };
            var drop_st = st;
            drop_st.count = dcnt;
            let p = pmgr.players[pidx];
            let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, drop_st);
            if dcnt >= st.count {
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
            } else {
                st.count -= dcnt;
                set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, st, containers);
            }
            if src_i == BEDROCK_SLOT_FURNACE_OUTPUT {
                took_furnace_output = true;
            }
            record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
        } else if act.kind == bedrock_packets::STACK_ACT_MINE_BLOCK {
            if act.hotbar_slot < 0 || act.hotbar_slot >= 9 {
                req_failed = true;
                break;
            }
            record_touched_slot(touched_cid, touched_slot, bedrock_packets::CONTAINER_HOTBAR, act.hotbar_slot as u8);
        } else if act.kind == bedrock_packets::STACK_ACT_DESTROY || act.kind == bedrock_packets::STACK_ACT_CONSUME {
            if src_i < 0 || act.count == 0 {
                req_failed = true;
                break;
            }
            var rem_cnt: u8 = act.count;
            if act.kind == bedrock_packets::STACK_ACT_CONSUME {
                if src_i >= BEDROCK_SLOT_CRAFT_BASE && src_i < BEDROCK_SLOT_CRAFT_BASE + 9 {
                    let gi = src_i - BEDROCK_SLOT_CRAFT_BASE;
                    let used = if rem_cnt > pre_consumed_grid[gi] { pre_consumed_grid[gi] } else { rem_cnt };
                    pre_consumed_grid[gi] -= used;
                    rem_cnt -= used;
                } else if pre_consumed_cnt > 0 && src_i == pre_consumed_slot {
                    let used = if rem_cnt > pre_consumed_cnt { pre_consumed_cnt } else { rem_cnt };
                    pre_consumed_cnt -= used;
                    rem_cnt -= used;
                }
            }
            if rem_cnt > 0 {
                if !is_valid_bedrock_chest_slot(s, peer_idx, src_i, containers)
                    || !is_valid_bedrock_furnace_slot(s, peer_idx, src_i, containers)
                    || (is_bedrock_world_container_slot(src_i) && !bedrock_open_container_in_reach(s, peer_idx, pmgr, pidx)) {
                    req_failed = true;
                    break;
                }
                var st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, containers);
                if item::is_empty(st) {
                    req_failed = true;
                    break;
                }
                if rem_cnt >= st.count {
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, item::empty_stack(), containers);
                } else {
                    st.count -= rem_cnt;
                    set_bedrock_slot_ext(s, peer_idx, pmgr, pidx, src_i, st, containers);
                }
            }
            record_touched_slot(touched_cid, touched_slot, act.src.container_id, act.src.slot);
        }
    }
    s.peers[peer_idx].created_output = item::empty_stack();
    if req_failed {
        g_br_inv_req_pkt.clear();
        bedrock_packets::encode_item_stack_response_err(g_br_inv_req_pkt, req.request_id);
        send_reliable(s, peer_idx, g_br_inv_req_pkt);
        sync_player_inventory(s, pmgr.players[pidx].entity_id, pmgr.players[pidx]);
        return;
    }
    if took_furnace_output {
        let fidx = open_bedrock_furnace_idx(s, peer_idx, containers);
        if fidx >= 0 {
            award_bedrock_furnace_xp(s, peer_idx, pmgr.players[pidx], containers, fidx, r, tick);
        }
    }
    g_br_inv_req_rslots.clear();
    for ti in touched_cid.len {
        let cid = touched_cid[ti];
        let sl = touched_slot[ti];
        let islot = bedrock_internal_slot(cid, sl);
        let st = get_bedrock_slot_ext(s, peer_idx, pmgr, pidx, islot, containers);
        let nid:      i32 = if !item::is_empty(st) && islot >= 0 { (islot as i32) + 1 } else { 0 };
        let dur_corr: i32 = if !item::is_empty(st) && st.durability > 0 { st.durability } else { 0 };
        g_br_inv_req_rslots.push(bedrock_packets::StackRespSlot {
            container_id:          cid,
            slot:                  sl,
            count:                 st.count,
            stack_net_id:          nid,
            durability_correction: dur_corr,
        });
    }
    g_br_inv_req_pkt.clear();
    bedrock_packets::encode_item_stack_response_ok(g_br_inv_req_pkt, req.request_id, g_br_inv_req_rslots);
    send_reliable(s, peer_idx, g_br_inv_req_pkt);
}

fn apply_item_stack_request_in_world(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    req:        bedrock_packets::StackRequest,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
    r:          rng&,
    tick:       u64,
) {
    apply_item_stack_request_in_world_ex(s, peer_idx, pidx, req, pmgr, drop_store, containers, r, tick, 4);
}

fn apply_item_stack_request(
    s:          Server&,
    peer_idx:   i64,
    pidx:       i64,
    req:        bedrock_packets::StackRequest,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    var empty_c = container::Store {};
    var r = rng { 1 };
    apply_item_stack_request_in_world(s, peer_idx, pidx, req, pmgr, drop_store, empty_c, r, 0);
}

fn handle_item_stack_request(
    s:          Server&,
    peer_idx:   i64,
    body:       const u8[:],
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    let pidx = s.peers[peer_idx].player_idx;
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    g_br_inv_reqs.clear();
    if !bedrock_packets::decode_item_stack_requests(body, g_br_inv_reqs) { return; }
    let beacon_lvl = peer_beacon_pyramid_level(s, peer_idx, w, pmgr.players[pidx].dim);
    for req in g_br_inv_reqs {
        apply_item_stack_request_in_world_ex(s, peer_idx, pidx, req, pmgr, drop_store, containers, w.rng_state, w.age as! u64, beacon_lvl);
    }
    // Sync held/offhand/armor items visually without sending full InventoryContent (which resets crafting/cursor state).
    broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
}

// Convert a canonical block state ID into the canonical item ID yielded by vanilla Middle-Click Pick Block.
fn bedrock_pick_block_item(block_state: u16) -> u16 {
    if blocks::is_air_like(block_state) || blocks::is_liquid(block_state) {
        return item::ITEM_AIR;
    }
    let self_item = loot::c_block_self_item(block_state);
    if self_item != item::ITEM_AIR {
        return self_item;
    }
    g_br_pick_bname.clear();
    blocks::append_name(block_state, g_br_pick_bname);
    let direct = item::id_by_name(g_br_pick_bname);
    if direct != item::ITEM_AIR {
        return direct;
    }
    // Common vanilla wall/crop/redstone block -> item mappings where block name differs from item name.
    if g_br_pick_bname == "minecraft:wall_torch" { return item::id_by_name("minecraft:torch"); }
    if g_br_pick_bname == "minecraft:soul_wall_torch" { return item::id_by_name("minecraft:soul_torch"); }
    if g_br_pick_bname == "minecraft:redstone_wall_torch" { return item::id_by_name("minecraft:redstone_torch"); }
    if g_br_pick_bname == "minecraft:redstone_wire" { return item::id_by_name("minecraft:redstone"); }
    if g_br_pick_bname == "minecraft:tripwire" { return item::id_by_name("minecraft:string"); }
    if g_br_pick_bname == "minecraft:wheat" { return item::id_by_name("minecraft:wheat_seeds"); }
    if g_br_pick_bname == "minecraft:carrots" { return item::id_by_name("minecraft:carrot"); }
    if g_br_pick_bname == "minecraft:potatoes" { return item::id_by_name("minecraft:potato"); }
    if g_br_pick_bname == "minecraft:beetroots" { return item::id_by_name("minecraft:beetroot_seeds"); }
    if g_br_pick_bname == "minecraft:sweet_berry_bush" { return item::id_by_name("minecraft:sweet_berries"); }
    if g_br_pick_bname == "minecraft:cocoa" { return item::id_by_name("minecraft:cocoa_beans"); }
    if g_br_pick_bname == "minecraft:bamboo_sapling" { return item::id_by_name("minecraft:bamboo"); }
    if g_br_pick_bname == "minecraft:kelp_plant" { return item::id_by_name("minecraft:kelp"); }
    if g_br_pick_bname == "minecraft:powder_snow" { return item::id_by_name("minecraft:powder_snow_bucket"); }
    return item::ITEM_AIR;
}

// Handle Bedrock Protocol 2225 BlockPickRequest (0x22) for both Creative and Survival modes.
fn handle_bedrock_block_pick_request(
    s:        Server&,
    peer_idx: i64,
    pidx:     i64,
    body:     const u8[:],
    w:        world::World&,
    pmgr:     player::Manager&,
) {
    if pidx < 0 || pidx >= pmgr.players.len { return; }
    let p = pmgr.players[pidx];
    if !p.alive || p.health <= 0.0 || p.gamemode == 3 { return; }
    let bx, by, bz, _add_user_data, req_hotbar_slot, ok = bedrock_packets::decode_block_pick_request(body);
    if !ok { return; }

    let min_y = if p.dim == world::DIM_NETHER || p.dim == world::DIM_END { 0 } else { -64 };
    let max_y = if p.dim == world::DIM_NETHER { 127 } else if p.dim == world::DIM_END { 255 } else { 319 };
    if by < min_y || by > max_y { return; }
    if !bedrock_block_in_reach(pmgr.players[pidx], bx, by, bz, 1.0) { return; }

    let block_state, loaded = world::get_block_if_loaded_dim(w, p.dim, bx, by, bz);
    if !loaded { return; }
    let picked_id = bedrock_pick_block_item(block_state);
    if picked_id == item::ITEM_AIR { return; }

    // 1. If the item is already in the hotbar (0..9), switch to that hotbar slot.
    for hi in 9 {
        let st = pmgr.players[pidx].inventory[hi];
        if !item::is_empty(st) && st.item_id == picked_id {
            if pmgr.players[pidx].selected_slot != (hi as u8) {
                pmgr.players[pidx].attack_ticks = 0;
            }
            pmgr.players[pidx].selected_slot = hi as u8;
            g_br_pick_pkt.clear();
            bedrock_packets::encode_mob_equipment_damaged(
                g_br_pick_pkt,
                pmgr.players[pidx].entity_id as! u64,
                st.item_id,
                st.count,
                if st.durability > 0 { st.durability } else { 0 },
                hi as u8,
                hi as u8,
                WINDOW_ID_INVENTORY,
            );
            send_reliable(s, peer_idx, g_br_pick_pkt);
            broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
            return;
        }
    }

    // Choose target hotbar slot: prefer requested hotbar_slot if valid (0..8), else player's selected_slot.
    let cur_sel: i64 = if pmgr.players[pidx].selected_slot < 9 { pmgr.players[pidx].selected_slot } else { 0 };
    var target_slot: i64 = if req_hotbar_slot < 9 { req_hotbar_slot } else { cur_sel };

    // 2. If the item is in the main inventory (9..36), swap it into the target hotbar slot (both Survival & Creative).
    var inv_i: i64 = 9;
    while inv_i < 36 {
        let st = pmgr.players[pidx].inventory[inv_i];
        if !item::is_empty(st) && st.item_id == picked_id {
            // Prefer an empty hotbar slot if the requested/selected slot is occupied.
            if !item::is_empty(pmgr.players[pidx].inventory[target_slot]) {
                for eh in 9 {
                    if item::is_empty(pmgr.players[pidx].inventory[eh]) {
                        target_slot = eh;
                        break;
                    }
                }
            }
            let prev_hotbar = pmgr.players[pidx].inventory[target_slot];
            pmgr.players[pidx].inventory[target_slot] = st;
            pmgr.players[pidx].inventory[inv_i] = prev_hotbar;
            pmgr.players[pidx].selected_slot = target_slot as u8;
            pmgr.players[pidx].attack_ticks = 0;
            sync_inv_slot_to_peer(s, peer_idx, pmgr, pidx, target_slot);
            sync_inv_slot_to_peer(s, peer_idx, pmgr, pidx, inv_i);
            g_br_pick_pkt.clear();
            bedrock_packets::encode_mob_equipment_damaged(
                g_br_pick_pkt,
                pmgr.players[pidx].entity_id as! u64,
                st.item_id,
                st.count,
                if st.durability > 0 { st.durability } else { 0 },
                target_slot as u8,
                target_slot as u8,
                WINDOW_ID_INVENTORY,
            );
            send_reliable(s, peer_idx, g_br_pick_pkt);
            broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
            return;
        }
        inv_i++;
    }

    // 3. In Survival/Adventure/Spectator, cannot create new items not in inventory.
    if pmgr.players[pidx].gamemode != 1 { return; }

    // 4. Creative mode: place 1 of the picked item into an empty hotbar slot (or requested/selected slot).
    if !item::is_empty(pmgr.players[pidx].inventory[target_slot]) {
        for eh in 9 {
            if item::is_empty(pmgr.players[pidx].inventory[eh]) {
                target_slot = eh;
                break;
            }
        }
    }
    pmgr.players[pidx].inventory[target_slot] = item::ItemStack { item_id: picked_id, count: 1 };
    pmgr.players[pidx].selected_slot = target_slot as u8;
    pmgr.players[pidx].attack_ticks = 0;
    sync_inv_slot_to_peer(s, peer_idx, pmgr, pidx, target_slot);
    g_br_pick_pkt.clear();
    bedrock_packets::encode_mob_equipment(
        g_br_pick_pkt,
        pmgr.players[pidx].entity_id as! u64,
        picked_id,
        1,
        target_slot as u8,
        target_slot as u8,
        WINDOW_ID_INVENTORY,
    );
    send_reliable(s, peer_idx, g_br_pick_pkt);
    broadcast_bedrock_equipment(s, peer_idx, pmgr.players[pidx]);
}
