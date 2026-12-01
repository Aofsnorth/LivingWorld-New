// Java Edition Play-state container slot helpers, drag-painting, close, enchant, and creative slots.
namespace java_proto;

import std;
import gameplay.item;
import entity.drops;
import gameplay.crafting;
import gameplay.container;
import gameplay.enchant;
import gameplay.experience;
import world.world;
import entity.player;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;

// Java 26.3 (Protocol 777) minecraft:menu registry IDs used by container slot handlers.
const MENU_TYPE_GENERIC_9X3:   i32 = 2;
const MENU_TYPE_BLAST_FURNACE: i32 = 10;
const MENU_TYPE_CRAFTING:      i32 = 12;
const MENU_TYPE_ENCHANTMENT:   i32 = 13;
const MENU_TYPE_FURNACE:       i32 = 14;
const MENU_TYPE_SHULKER_BOX:   i32 = 20;
const MENU_TYPE_SMOKER:        i32 = 22;

// Java 26.3 EnchantmentMenu ContainerSetData (Protocol 777 CB ID 19) property IDs.
// 0..2: slot XP level costs; 3: enchantment seed (low 16 bits);
// 4..6: enchantment clue IDs (-1 = none); 7..9: enchantment clue levels (-1 = none).
const ENCHANT_PROP_COST_BASE:     i16 = 0;
const ENCHANT_PROP_SEED:          i16 = 3;
const ENCHANT_PROP_CLUE_ID_BASE:  i16 = 4;
const ENCHANT_PROP_CLUE_LVL_BASE: i16 = 7;
const ENCHANT_CLUE_NONE:          i16 = -1;

// Per-player enchantment_seed table (keyed by player entity_id; persists across slot edits,
// re-rolls on successful enchant matching vanilla Player.onEnchantmentPerformed).
const MAX_ENCHANT_SEEDS: i64 = 256;

struct PlayerEnchantSeed {
    entity_id: i32  = 0,
    seed:      i32  = 0,
    active:    bool = false,
}

var g_player_enchant_seeds: PlayerEnchantSeed[256] = [PlayerEnchantSeed {}; 256];
var g_enchant_seed_cursor:  i64                    = 0;

fn next_positive_enchant_seed(w: world::World&) -> i32 {
    return (w.rng_state.rand_int(2147483646) as i32) + 1;
}

fn clear_player_enchantment_seeds() {
    for i in MAX_ENCHANT_SEEDS {
        g_player_enchant_seeds[i] = PlayerEnchantSeed {};
    }
    g_enchant_seed_cursor = 0;
}

fn set_player_enchantment_seed(entity_id: i32, seed: i32) {
    let masked = seed & 0x7FFFFFFF;
    let normalized = if masked == 0 { 1 } else { masked };
    for &entry in g_player_enchant_seeds {
        if entry.active && entry.entity_id == entity_id {
            entry.seed = normalized;
            return;
        }
    }
    for &entry in g_player_enchant_seeds {
        if !entry.active {
            entry = PlayerEnchantSeed { entity_id: entity_id, seed: normalized, active: true };
            return;
        }
    }
    let idx = g_enchant_seed_cursor % MAX_ENCHANT_SEEDS;
    g_enchant_seed_cursor++;
    g_player_enchant_seeds[idx] = PlayerEnchantSeed { entity_id: entity_id, seed: normalized, active: true };
}

fn get_or_init_enchantment_seed(entity_id: i32, w: world::World&) -> i32 {
    for entry in g_player_enchant_seeds {
        if entry.active && entry.entity_id == entity_id {
            return entry.seed;
        }
    }
    let fresh = next_positive_enchant_seed(w);
    set_player_enchantment_seed(entity_id, fresh);
    return fresh;
}

fn reroll_player_enchantment_seed(entity_id: i32, w: world::World&) -> i32 {
    let prev = get_or_init_enchantment_seed(entity_id, w);
    var fresh = next_positive_enchant_seed(w);
    if fresh == prev {
        fresh = if prev < 2147483647 { prev + 1 } else { 1 };
    }
    set_player_enchantment_seed(entity_id, fresh);
    return fresh;
}

// Broadcast mainhand, offhand, and armor equipment updates immediately to all other Java players.
fn broadcast_player_equipment(s: Server&, c: JavaConn&, p: player::Player&) {
    let slot = if p.selected_slot < 9 { p.selected_slot as i64 } else { 0 };
    var eq: u8[>..] = [];
    java_packets::encode_set_equipment(eq, p.entity_id, 0, p.inventory[slot]);
    java_packets::encode_set_equipment(eq, p.entity_id, 1, p.inventory[40]);
    java_packets::encode_set_equipment(eq, p.entity_id, 2, p.inventory[36]);
    java_packets::encode_set_equipment(eq, p.entity_id, 3, p.inventory[37]);
    java_packets::encode_set_equipment(eq, p.entity_id, 4, p.inventory[38]);
    java_packets::encode_set_equipment(eq, p.entity_id, 5, p.inventory[39]);
    broadcast_play_except(s, c.fd, eq);
}

// Apply vanilla left-click (merge/swap) and right-click (split-half / place-1) container slot click.
fn apply_slot_click(slot_st: item::ItemStack&, cursor: item::ItemStack&, button: i8) {
    if button == 1 {
        // Right-click: split stack if cursor empty, or place 1 item from cursor
        if item::is_empty(cursor) {
            if !item::is_empty(slot_st) {
                let take = (slot_st.count + 1) / 2;
                let rem = slot_st.count - take;
                cursor = item::ItemStack { item_id: slot_st.item_id, count: take, durability: slot_st.durability };
                if rem <= 0 {
                    slot_st = item::empty_stack();
                } else {
                    slot_st.count = rem;
                }
            }
        } else if item::is_empty(slot_st) {
            slot_st = item::ItemStack { item_id: cursor.item_id, count: 1, durability: cursor.durability };
            if cursor.count <= 1 {
                cursor = item::empty_stack();
            } else {
                cursor.count--;
            }
        } else if slot_st.item_id == cursor.item_id && slot_st.durability == cursor.durability {
            let max_st = item::props(slot_st.item_id).max_stack;
            if slot_st.count < max_st {
                slot_st.count++;
                if cursor.count <= 1 {
                    cursor = item::empty_stack();
                } else {
                    cursor.count--;
                }
            }
        } else {
            let tmp = slot_st;
            slot_st = cursor;
            cursor = tmp;
        }
        return;
    }
    // Left-click: merge same item stack (matching durability) up to max_stack, otherwise swap
    if !item::is_empty(cursor) && !item::is_empty(slot_st)
        && slot_st.item_id == cursor.item_id && slot_st.durability == cursor.durability {
        let max_st = item::props(slot_st.item_id).max_stack as i32;
        let space = max_st - slot_st.count;
        if space > 0 {
            let move_cnt = if cursor.count < space { cursor.count as i32 } else { space };
            slot_st.count = (slot_st.count + (move_cnt as u8));
            if cursor.count <= move_cnt {
                cursor = item::empty_stack();
            } else {
                cursor.count = (cursor.count - (move_cnt as u8));
            }
            return;
        }
    }
    let tmp = slot_st;
    slot_st = cursor;
    cursor = tmp;
}

// Helper: add `add_cnt` of `cursor` into `dst` (respecting max_stack) for QUICK_CRAFT drag distribution.
fn apply_drag_add(dst: item::ItemStack&, cursor: item::ItemStack&, add_cnt: i32) -> bool {
    if add_cnt <= 0 || item::is_empty(cursor) { return false; }
    let max_st: i32 = item::props(cursor.item_id).max_stack;
    if item::is_empty(dst) {
        let take = min(add_cnt, min(cursor.count as i32, max_st));
        if take <= 0 { return false; }
        dst = item::ItemStack { item_id: cursor.item_id, count: take as u8, durability: cursor.durability };
        if take >= cursor.count {
            cursor = item::empty_stack();
        } else {
            cursor.count -= take as u8;
        }
        return true;
    }
    if dst.item_id == cursor.item_id && dst.durability == cursor.durability {
        let space = max_st - dst.count;
        let take = min(add_cnt, min(cursor.count as i32, space));
        if take <= 0 { return false; }
        dst.count += take as u8;
        if take >= cursor.count {
            cursor = item::empty_stack();
        } else {
            cursor.count -= take as u8;
        }
        return true;
    }
    return false;
}

// Helper: handle Java ContainerClick mode 5 (QUICK_CRAFT drag-painting: left/right/middle drag).
fn handle_quick_craft_drag(
    c:          JavaConn&,
    win_id:     i32,
    slot:       i16,
    button:     i8,
    pmgr:       player::Manager&,
    containers: container::Store&,
) {
    let stage = button % 4;
    let dmode = button / 4; // 0=left (even split), 1=right (1 each), 2=middle (creative full)
    if stage == 0 {
        c.drag_active = true;
        c.drag_mode = dmode;
        c.drag_win_id = win_id;
        c.drag_slots.clear();
        return;
    }
    if stage == 1 {
        if !c.drag_active || c.drag_win_id != win_id || slot < 0 { return; }
        for existing in c.drag_slots {
            if existing == slot { return; }
        }
        if c.drag_slots.len < 64 {
            c.drag_slots.push(slot);
        }
        return;
    }
    if stage != 2 {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    if !c.drag_active || c.drag_win_id != win_id || c.drag_slots.len == 0 || item::is_empty(c.cursor) {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    let has_open_win = c.open_window_id > 0 && win_id == c.open_window_id;
    let is_table = has_open_win && c.open_window_type == MENU_TYPE_CRAFTING;
    let is_chest = has_open_win && (c.open_window_type == MENU_TYPE_GENERIC_9X3 || c.open_window_type == MENU_TYPE_SHULKER_BOX);
    let is_furnace = has_open_win && (c.open_window_type == MENU_TYPE_FURNACE || c.open_window_type == MENU_TYPE_BLAST_FURNACE || c.open_window_type == MENU_TYPE_SMOKER);
    let is_player_win = win_id == 0;
    let nslots = c.drag_slots.len as i32;
    let per_slot: i32 = if c.drag_mode == 1 {
        1
    } else if c.drag_mode == 2 && pmgr.players[c.player_idx].gamemode == 1 {
        item::props(c.cursor.item_id).max_stack
    } else {
        c.cursor.count / nslots
    };
    var spkt: u8[>..] = [];
    if per_slot > 0 {
        for s_raw in c.drag_slots {
            if item::is_empty(c.cursor) { break; }
            let sl = s_raw;
            if is_chest {
                let cidx = container::ensure_chest(containers, c.open_bx, c.open_by, c.open_bz);
                if sl >= 0 && sl < 27 {
                    if apply_drag_add(containers.chests[cidx].slots[sl], c.cursor, per_slot) {
                        containers.dirty = true;
                        let st = containers.chests[cidx].slots[sl];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if sl >= 54 && sl <= 62 { inv_idx = sl - 54; }
                    else if sl >= 27 && sl <= 53 { inv_idx = sl - 18; }
                    if inv_idx >= 0 && inv_idx < 41 {
                        let armor_ok = inv_idx < 36 || inv_idx > 39 || can_place_in_armor_slot(inv_idx, c.cursor.item_id);
                        if armor_ok && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                            let st = pmgr.players[c.player_idx].inventory[inv_idx];
                            java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                        }
                    }
                }
            } else if is_furnace {
                let fidx = container::ensure_furnace(containers, c.open_bx, c.open_by, c.open_bz);
                if sl == 0 {
                    if apply_drag_add(containers.furnaces[fidx].input, c.cursor, per_slot) {
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].input;
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, st.item_id, st.count);
                    }
                } else if sl == 1 {
                    if apply_drag_add(containers.furnaces[fidx].fuel, c.cursor, per_slot) {
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].fuel;
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 1, st.item_id, st.count);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if sl >= 30 && sl <= 38 { inv_idx = sl - 30; }
                    else if sl >= 3 && sl <= 29 { inv_idx = sl + 6; }
                    if inv_idx >= 0 && inv_idx < 41 && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                }
            } else if is_player_win || is_table {
                let grid_cnt: i16 = if is_table { 9 } else { 4 };
                if sl >= 1 && sl <= grid_cnt {
                    let gidx = (sl - 1) as i64;
                    if apply_drag_add(c.craft_grid[gidx], c.cursor, per_slot) {
                        let st = c.craft_grid[gidx];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if is_player_win {
                        if sl >= 36 && sl <= 44 { inv_idx = sl - 36; }
                        else if sl >= 9 && sl <= 35 { inv_idx = sl; }
                        else if sl >= 5 && sl <= 8 { inv_idx = 39 - (sl - 5); }
                        else if sl == 45 { inv_idx = 40; }
                    } else {
                        if sl >= 37 && sl <= 45 { inv_idx = sl - 37; }
                        else if sl >= 10 && sl <= 36 { inv_idx = sl - 1; }
                    }
                    if inv_idx >= 0 && inv_idx < 41 && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, sl, st.item_id, st.count);
                    }
                }
            }
        }
    }
    if is_player_win || is_table {
        let grid_w:   i32 = if is_table { 3 } else { 2 };
        let grid_h:   i32 = if is_table { 3 } else { 2 };
        let grid_cnt: i64 = if is_table { 9 } else { 4 };
        let preview = crafting::preview_stacks(c.craft_grid[..grid_cnt], grid_w, grid_h);
        java_packets::encode_set_container_slot(spkt, win_id, c.state_id, 0, preview.item_id, preview.count);
    }
    java_packets::encode_set_cursor_item(spkt, c.cursor);
    send_conn(c, spkt);
    c.drag_active = false;
    c.drag_slots.clear();
}

// Recompute Enchanting Table tier costs, enchantment seed, and clues, writing ContainerSetData packets into `pkt`.
fn encode_refresh_enchant_offers(c: JavaConn&, w: world::World&, pkt: u8[>..]&) {
    let wid = c.open_window_id;
    if wid <= 0 { return; }
    let seed = get_or_init_enchantment_seed(c.entity_id, w);
    let wire_seed = (seed & 0xFFFF) as! i16;
    if item::is_empty(c.enchant_slots[0]) {
        for t in 3 {
            c.enchant_costs[t] = 0;
            c.enchant_ids[t] = 0;
            c.enchant_lvls[t] = 0;
            java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_COST_BASE + (t as i16), 0);
        }
        java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_SEED, wire_seed);
        for t in 3 {
            java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_CLUE_ID_BASE + (t as i16), ENCHANT_CLUE_NONE);
            java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_CLUE_LVL_BASE + (t as i16), ENCHANT_CLUE_NONE);
        }
        return;
    }
    let costs = enchant::enchant_table_costs_java(seed, c.enchant_bookshelves, c.enchant_slots[0].item_id);
    for t in 3 {
        c.enchant_costs[t] = costs[t];
        java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_COST_BASE + (t as i16), costs[t] as i16);
    }
    java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_SEED, wire_seed);
    for t in 3 {
        if costs[t] <= 0 {
            c.enchant_ids[t] = 0;
            c.enchant_lvls[t] = 0;
            java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_CLUE_ID_BASE + (t as i16), ENCHANT_CLUE_NONE);
            java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_CLUE_LVL_BASE + (t as i16), ENCHANT_CLUE_NONE);
        } else {
            var slot_rng = rng { (seed as u64) + ((t as u64) + 1) * 31 };
            let eid, elvl = enchant::roll_enchant(c.enchant_slots[0].item_id, t as i32, slot_rng);
            c.enchant_ids[t] = eid;
            c.enchant_lvls[t] = elvl;
            java_packets::encode_set_container_data(
                pkt,
                wid,
                ENCHANT_PROP_CLUE_ID_BASE + (t as i16),
                if eid > 0 { eid as i16 } else { ENCHANT_CLUE_NONE },
            );
            java_packets::encode_set_container_data(
                pkt,
                wid,
                ENCHANT_PROP_CLUE_LVL_BASE + (t as i16),
                if elvl > 0 { elvl as i16 } else { ENCHANT_CLUE_NONE },
            );
        }
    }
}

// Recompute and send Enchanting Table tier costs, enchantment seed, and clues when slot 0 changes.
fn refresh_enchant_offers(c: JavaConn&, w: world::World&) {
    if c.open_window_id <= 0 { return; }
    var pkt: u8[>..] = [];
    encode_refresh_enchant_offers(c, w, pkt);
    send_conn(c, pkt);
}

fn handle_container_close(
    c:          JavaConn&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    // Return any held cursor, crafting grid, or enchanting table items back to player inventory,
    // dropping exact leftovers into the world when full, and explicitly clear client cursor/crafting slots.
    let p_cl = pmgr.players[c.player_idx];
    if !item::is_empty(c.cursor) {
        let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.cursor);
        if rem > 0 {
            let dstack = item::ItemStack { item_id: c.cursor.item_id, count: rem, durability: c.cursor.durability };
            let _ = drops::spawn_from_player(drop_store, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
        }
        c.cursor = item::empty_stack();
    }
    for i in 9 {
        if !item::is_empty(c.craft_grid[i]) {
            let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.craft_grid[i]);
            if rem > 0 {
                let dstack = item::ItemStack { item_id: c.craft_grid[i].item_id, count: rem, durability: c.craft_grid[i].durability };
                let _ = drops::spawn_from_player(drop_store, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
            }
            c.craft_grid[i] = item::empty_stack();
        }
    }
    for ei in 2 {
        if !item::is_empty(c.enchant_slots[ei]) {
            let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.enchant_slots[ei]);
            if rem > 0 {
                let dstack = item::ItemStack { item_id: c.enchant_slots[ei].item_id, count: rem, durability: c.enchant_slots[ei].durability };
                let _ = drops::spawn_from_player(drop_store, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
            }
            c.enchant_slots[ei] = item::empty_stack();
        }
    }
    c.drag_active = false;
    c.drag_slots.clear();
    c.open_window_id = 0;
    c.open_window_type = 0;
    c.state_id++;
    var clpkt: u8[>..] = [];
    // Always send SetCursorItem(empty) (Protocol 777 ID 98) and clear crafting slots 0..4 on
    // container close so the client never retains a ghost carried or crafting item.
    java_packets::encode_set_cursor_item(clpkt, item::empty_stack());
    for gi in 5 {
        java_packets::encode_set_container_slot(clpkt, 0, c.state_id, gi as i16, 0, 0);
    }
    send_conn(c, clpkt);
    sync_hotbar(c, pmgr.players[c.player_idx]);
}

fn handle_container_btn_click(
    c:       JavaConn&,
    payload: const u8[:],
    w:       world::World&,
    pmgr:    player::Manager&,
) {
    let win_id, n1, ok1 = codec::read_i32(payload, 0);
    let btn_id, _, ok2 = codec::read_i32(payload, n1);
    if ok1 && ok2 && c.open_window_id > 0 && win_id == c.open_window_id && c.open_window_type == MENU_TYPE_ENCHANTMENT && btn_id >= 0 && btn_id < 3 {
        let cost_lvl = c.enchant_costs[btn_id];
        let lapis_need = (btn_id + 1) as u8;
        let lapis_id = item::id_by_name("minecraft:lapis_lazuli");
        let is_creative = pmgr.players[c.player_idx].gamemode == 1;
        let has_item = !item::is_empty(c.enchant_slots[0]);
        let has_xp = is_creative || pmgr.players[c.player_idx].xp_state.level >= cost_lvl;
        let has_lapis = is_creative
            || (!item::is_empty(c.enchant_slots[1])
                && c.enchant_slots[1].item_id == lapis_id
                && c.enchant_slots[1].count >= lapis_need);
        if has_item && cost_lvl > 0 && has_xp && has_lapis {
            if !is_creative {
                pmgr.players[c.player_idx].xp_state = experience::add_levels(pmgr.players[c.player_idx].xp_state, -(btn_id + 1));
                if c.enchant_slots[1].count <= lapis_need {
                    c.enchant_slots[1] = item::empty_stack();
                } else {
                    c.enchant_slots[1].count -= lapis_need;
                }
            }
            let _ = reroll_player_enchantment_seed(c.entity_id, w);
            c.state_id++;
            var epkt: u8[>..] = [];
            let xs = pmgr.players[c.player_idx].xp_state;
            java_packets::encode_set_experience(epkt, xs.progress, xs.level, xs.total_xp);
            java_packets::encode_set_container_slot(epkt, win_id, c.state_id, 0, c.enchant_slots[0].item_id, c.enchant_slots[0].count);
            java_packets::encode_set_container_slot(epkt, win_id, c.state_id, 1, c.enchant_slots[1].item_id, c.enchant_slots[1].count);
            send_conn(c, epkt);
            refresh_enchant_offers(c, w);
        }
    }
}

fn handle_set_creative_slot(
    c:          JavaConn&,
    payload:    const u8[:],
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if pmgr.players[c.player_idx].gamemode != 1 { return; }
    let wslot, iid, cnt, ok = java_packets::decode_set_creative_slot(payload);
    if !ok { return; }
    let stack = if iid > 0 && cnt > 0 {
        item::ItemStack { item_id: iid as u16, count: cnt as u8 }
    } else {
        item::empty_stack()
    };
    if wslot == -1 {
        if !item::is_empty(stack) {
            let p = pmgr.players[c.player_idx];
            let _ = drops::spawn_from_player(drop_store, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, stack);
        }
    } else {
        var idx: i64 = -1;
        if wslot >= 36 && wslot <= 44 {
            idx = wslot - 36;
        } else if wslot >= 9 && wslot <= 35 {
            idx = wslot;
        } else if wslot >= 5 && wslot <= 8 {
            idx = 39 - (wslot - 5);
        } else if wslot == 45 {
            idx = player::SLOT_OFFHAND_LEGACY;
        }
        if idx >= 0 && idx < player::INVENTORY_SIZE {
            pmgr.players[c.player_idx].inventory[idx] = stack;
        }
    }
}
